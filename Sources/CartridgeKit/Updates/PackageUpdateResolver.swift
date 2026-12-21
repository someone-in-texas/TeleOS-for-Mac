import Foundation

/// Only the *installed* declaration selects the notification rule. The next
/// manifest may propose a new one, which takes effect after installation.
public struct PackageUpdateResolver: Sendable {
    public let policy: UpdatePolicy?
    public let version: String?
    public let commit: String?
    public let digest: String

    public init(policy: UpdatePolicy?, version: String?, commit: String?, digest: String) {
        self.policy = policy
        self.version = version
        self.commit = commit
        self.digest = digest
    }

    /// Call after validating source identity and the package ID. A tag here
    /// must come from the verified published-release lookup, never the XML.
    public func offers(
        version next: String?, commit candidate: String?, digest bytes: String, tag: PublishedTag? = nil
    )
        throws -> Bool
    {
        if policy == .release {
            guard let tag, tag.commit == candidate, tag.matches(version: next) else {
                throw CartridgeError(
                    "Check for a published release with a stable tag matching the manifest version.")
            }
        } else if tag != nil {
            throw CartridgeError("This installation follows a branch. Check its update policy again.")
        }
        switch policy {
        case .release, .version:
            let current = try PackageVersion(version ?? "")
            let newer = try PackageVersion(next ?? "")
            return current < newer && (candidate == nil || commit != candidate)
        case .commit:
            // A shared copy has no commit until a matching manifest has
            // been observed. Thereafter even non-manifest edits count.
            if let commit, let candidate { return commit != candidate }
            return digest != bytes
        case nil:
            if let commit, let candidate { return commit != candidate }
            if let version, !version.isEmpty, let next, !next.isEmpty {
                // Preserve natural ordering for pre-policy display labels.
                return version.compare(next, options: [.numeric, .caseInsensitive]) == .orderedAscending
            }
            return digest != bytes
        }
    }

    public func reminder(version next: String?, commit candidate: String) -> String {
        switch policy {
        case .release, .version:
            if let next, let parsed = try? PackageVersion(next) { return parsed.normalized }
        case .commit: break
        case nil:
            if let next, !next.isEmpty, next != version { return next }
        }
        return candidate
    }
}

extension GitHubClient {
    /// New installs may discover release distribution on the default branch.
    /// The tag must belong to the very same repository, branch and package.
    public func newPackage(source: GitHubSource, kind: PackageKind) async throws -> GitHubRelease {
        let head = try await release(source: source, kind: kind)
        guard head.info.updatePolicy == .release else { return head }
        let published = try await publishedRelease(source: source, branch: head.revision.branch, kind: kind)
        guard InstallReceipt(head).accepts(published), head.info.id == published.info.id else {
            throw CartridgeError("The published package and the selected repository have different identities.")
        }
        guard published.info.updatePolicy == .release else {
            throw CartridgeError(
                "The tagged package uses a different update policy. Ask the author to publish a release with updatePolicy set to release."
            )
        }
        return published
    }

    public func candidate(for item: InstalledPackage, pin: ShopPin? = nil) async throws -> GitHubRelease {
        try item.checkChannel(pin)
        let result: GitHubRelease
        if let pin {
            if let tag = item.receipt?.tag { try await verifyTag(tag, source: item.source) }
            result = try await scoped(to: pin).pinnedPackage(
                source: item.source, branch: item.branch, commit: pin.commit, kind: item.kind,
                subdirectory: pin.subdirectory, requiringRelease: item.updatePolicy == .release)
            try pin.verify(result)
            guard try item.hasUpdate(result) else {
                throw CartridgeError("The reviewed pin must provide a higher package version.")
            }
            // XML imports and subtree copies have no checkout in which to
            // check a fast-forward. Compare only the previously reviewed SHA.
            if item.checkout == nil, let previous = item.pin,
                try await !contains(commit: previous.commit, on: result.revision)
            {
                throw CartridgeError("The pinned package’s history changed. Review the source again.")
            }
            return result
        } else if item.updatePolicy == .release {
            result = try await publishedRelease(
                source: item.source, branch: item.branch, kind: item.kind, approved: item.receipt?.tag)
        } else {
            result = try await release(source: item.source, branch: item.branch, kind: item.kind)
        }
        try item.verify(result)
        return result
    }
}
