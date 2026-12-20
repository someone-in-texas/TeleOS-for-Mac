import Foundation

/// A release receipt pins the commit after peeling all annotated tag objects.
/// Validate persisted names just as strictly as names returned by GitHub.
public struct PublishedTag: Codable, Equatable, Sendable {
    public let name: String
    public let commit: String

    fileprivate static func version(_ name: String) -> PackageVersion? {
        guard GitRevision.validBranch(name),
            let version = try? PackageVersion(name.hasPrefix("v") ? String(name.dropFirst()) : name),
            !version.isPrerelease
        else { return nil }
        return version
    }

    public init(name: String, commit: String) throws {
        guard Self.version(name) != nil, GitRevision.validCommit(commit), commit.contains(where: { $0 != "0" })
        else {
            throw CartridgeError("Use a stable version tag like v1.4.0 and a full Git commit ID.")
        }
        self.name = name
        self.commit = commit
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            name: values.decode(String.self, forKey: .name), commit: values.decode(String.self, forKey: .commit))
    }

    /// Build metadata does not affect version ordering, but must identify the
    /// same build in the manifest and on the tag.
    public func matches(version: String?) -> Bool {
        Self.matches(name, version: version)
    }

    fileprivate static func matches(_ name: String, version: String?) -> Bool {
        guard let version, let candidate = try? PackageVersion(version), let tag = Self.version(name) else {
            return false
        }
        func build(_ text: String) -> Substring? {
            text.firstIndex(of: "+").map { text[$0...] }
        }
        return tag == candidate && build(name) == build(version)
    }
}

extension GitHubClient {
    private struct Listing: Decodable {
        let tagName: String
        let draft: Bool
        let prerelease: Bool
        let publishedAt: Date?
    }

    private struct Annotation: Decodable {
        let tag: String
        let sha: String
        let object: Reference.Object
    }

    private struct Comparison: Decodable {
        struct Commit: Decodable { let sha: String }
        let baseCommit: Commit
        let mergeBaseCommit: Commit
        let status: String
        let aheadBy: Int
        let behindBy: Int
    }

    // GitHub's latest release can belong to a different branch or have a
    // lower version. Bound both pagination and the number of tags followed.
    private func candidates(_ source: GitHubSource, matching requested: String? = nil) async throws -> [String] {
        var entries = [(name: String, version: PackageVersion)]()
        var seen = Set<String>()
        for page in 1...4 {
            let batch = try await json([Listing].self, source, "/releases?per_page=30&page=\(page)")
            guard batch.count <= 30 else {
                throw CartridgeError("GitHub returned too many releases. Check again later.")
            }
            for item in batch where !item.draft && !item.prerelease && item.publishedAt != nil {
                guard let version = PublishedTag.version(item.tagName), seen.insert(item.tagName).inserted,
                    requested == nil || PublishedTag.matches(item.tagName, version: requested)
                else { continue }
                entries.append((item.tagName, version))
            }
            if batch.count < 30 { break }
        }
        return entries.sorted { $0.version > $1.version }.prefix(6).map(\.name)
    }

    // Callers pass only names validated by PublishedTag.version. Never use
    // target_commitish, release asset links or URLs embedded in API responses.
    private func resolve(_ name: String, in source: GitHubSource) async throws -> PublishedTag {
        let invalid = CartridgeError("Check that release tag \(name) points to a Git commit.")
        do {
            let ref = try await json(Reference.self, source, "/git/ref/tags/" + name)
            guard ref.ref == "refs/tags/" + name else { throw invalid }
            var object = ref.object
            var visited = Set<String>()
            while object.type == "tag" {
                guard GitRevision.validCommit(object.sha), visited.count < 4, visited.insert(object.sha).inserted
                else { throw invalid }
                let annotation = try await json(Annotation.self, source, "/git/tags/" + object.sha)
                guard annotation.sha == object.sha, visited.count > 1 || annotation.tag == name else {
                    throw invalid
                }
                object = annotation.object
            }
            guard object.type == "commit", GitRevision.validCommit(object.sha) else { throw invalid }
            return try PublishedTag(name: name, commit: object.sha)
        } catch is GitHubUnavailable {
            throw CartridgeError("Can’t read tag \(name). Check whether it was removed and verify GitHub access.")
        }
    }

    func contains(commit: String, on tip: GitRevision) async throws -> Bool {
        guard GitRevision.validCommit(commit), commit.contains(where: { $0 != "0" }) else {
            throw CartridgeError("Check the full Git commit ID.")
        }
        if tip.commit == commit { return true }
        // A tag in this branch's history is behind its tip, with the tagged
        // commit itself as merge base. Comparing this way avoids downloading
        // patches from newer, unreleased commits on the branch.
        let path = "/compare/\(tip.commit)...\(commit)?per_page=1"
        let result = try await json(Comparison.self, tip.source, path)
        let invalid = CartridgeError("GitHub returned an inconsistent branch comparison. Check again.")
        guard result.baseCommit.sha == tip.commit, GitRevision.validCommit(result.mergeBaseCommit.sha)
        else { throw invalid }
        if result.status == "ahead" || result.status == "diverged" { return false }
        guard result.status == "behind", result.behindBy > 0, result.aheadBy == 0,
            result.mergeBaseCommit.sha == commit
        else { throw invalid }
        return true
    }

    func verifyTag(_ approved: PublishedTag, source: GitHubSource) async throws {
        if try await resolve(approved.name, in: source) != approved {
            throw CartridgeError("The approved tag \(approved.name) moved. Review its source before updating.")
        }
    }

    /// The caller already verified the pin is reachable from its selected
    /// branch. A curated release can predate the developer's newest release.
    func publishedPin(_ revision: GitRevision, version: String) async throws -> PublishedTag {
        for name in try await candidates(revision.source, matching: version) {
            let tag = try await resolve(name, in: revision.source)
            if tag.commit == revision.commit { return tag }
        }
        throw CartridgeError("Check the pin and the published release tag for the package version.")
    }

    /// Resolve against the player's actual branch. Always recheck a previously
    /// approved tag, even when a newer release now heads the list.
    func publishedTag(on tip: GitRevision, approved: PublishedTag?) async throws -> PublishedTag {
        if let approved { try await verifyTag(approved, source: tip.source) }
        for name in try await candidates(tip.source) {
            let tag: PublishedTag
            if let approved, approved.name == name {
                tag = approved
            } else {
                tag = try await resolve(name, in: tip.source)
            }
            if try await contains(commit: tag.commit, on: tip) { return tag }
        }
        throw CartridgeError(
            "No recent stable release was found on \(tip.branch). Check for a published tag like v1.4.0."
        )
    }

    public func publishedRelease(
        source: GitHubSource, branch: String? = nil, kind: PackageKind, approved: PublishedTag? = nil
    ) async throws -> GitHubRelease {
        guard kind != .system else { throw CartridgeError("TeleOS updates follow the installed branch.") }
        let selected = try await checkedBranch(source, branch: branch)
        let tag = try await publishedTag(on: selected.tip, approved: approved)
        return try await inspect(selected, kind: kind, tag: tag)
    }
}
