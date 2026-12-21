import CryptoKit
import Foundation

extension ShopRevision {
    /// An opaque validator belongs to one checked branch response. Reusing a
    /// newer tip's ETag with a retained older catalog could hide a real update.
    fileprivate func scopedETag(_ value: String?) -> String? {
        guard tag == nil, let value, value.utf8.count <= 256 else { return nil }
        let quoted = value.dropFirst(value.hasPrefix("W/") ? 2 : 0)
        guard quoted.count >= 3, quoted.first == "\"", quoted.last == "\"",
            quoted.dropFirst().dropLast().allSatisfy({
                $0.isASCII && ($0.isLetter || $0.isNumber || "-._:+/=".contains($0))
            })
        else { return nil }
        let context = [
            revision.source.slug.lowercased(), String(ownerID), String(repositoryID),
            revision.branch, revision.commit, value,
        ].joined(separator: "\n")
        return ReleaseInfo.hash(Data(context.utf8)) + ":" + value
    }

    func validator(_ stored: String?) -> String? {
        guard let stored, stored.utf8.count <= 321 else { return nil }
        let value = String(stored.dropFirst(65))
        return scopedETag(value) == stored ? value : nil
    }
}

/// Client-local, bounded evidence for a preview. No credentials, cookies or
/// manifests are persisted here. A new review checks its branch and pin again.
actor ShopTreeCache {
    struct Object: Decodable, Sendable {
        let path: String
        let mode: String
        let type: String
        let sha: String
        let size: Int?
    }
    private typealias Index = [String: Object]
    private struct Load {
        let id: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<Index, Error>]
    }
    private var loaded: [(key: String, index: Index)] = []
    private var loading: [String: Load] = [:]
    private var selections: [(revision: GitRevision, branch: GitHubClient.Branch)] = []
    private var manifests: [(revision: GitRevision, path: String, bytes: Data)] = []

    func remember(_ branch: GitHubClient.Branch, for revision: GitRevision) {
        selections.removeAll {
            $0.revision == revision
                || ($0.revision.source.matches(revision.source)
                    && ($0.branch.ownerID != branch.ownerID || $0.branch.repositoryID != branch.repositoryID
                        || $0.branch.isPublic != branch.isPublic))
        }
        if selections.count == 32 { selections.removeFirst() }
        selections.append((revision, branch))
    }

    func head(_ release: GitHubRelease) -> GitRevision? {
        selections.last {
            $0.revision == release.revision && $0.branch.ownerID == release.ownerID
                && $0.branch.repositoryID == release.repositoryID
        }?.branch.tip
    }

    func isPublic(_ revision: GitRevision) -> Bool {
        selections.last { $0.revision == revision || $0.branch.tip == revision }?.branch.isPublic == true
    }

    func remember(_ data: Data, for revision: GitRevision, path: String) {
        guard data.count <= 8 * 1_048_576 else { return }
        manifests.removeAll { $0.revision == revision && $0.path == path }
        while manifests.count >= 8 || manifests.reduce(data.count, { $0 + $1.bytes.count }) > 8 * 1_048_576 {
            manifests.removeFirst()
        }
        manifests.append((revision, path, data))
    }

    func manifest(_ revision: GitRevision, path: String) -> Data? {
        manifests.last { $0.revision == revision && $0.path.utf8.elementsEqual(path.utf8) }?.bytes
    }

    private static func read(_ revision: GitRevision, client: GitHubClient) async throws -> Index {
        struct Commit: Decodable {
            struct Root: Decodable { let sha: String }
            let sha: String
            let tree: Root
        }
        struct Tree: Decodable {
            let sha: String
            let truncated: Bool
            let tree: [Object]
        }
        let invalid = CartridgeError("Check the Git commit and tree. Use up to 30,000 uniquely named entries.")
        let commit = try await client.json(Commit.self, revision.source, "/git/commits/" + revision.commit)
        let root = commit.tree.sha
        guard commit.sha == revision.commit, GitRevision.validCommit(root), root.contains(where: { $0 != "0" })
        else { throw invalid }
        let result = try await client.json(
            Tree.self, revision.source, "/git/trees/\(root)?recursive=1", limit: 8 * 1_048_576)
        guard result.sha == root, !result.truncated, result.tree.count <= 30_000 else { throw invalid }
        var index: Index = [:]
        for item in result.tree {
            try Task.checkCancellation()
            guard (1...1024).contains(item.path.utf8.count), GitRevision.validCommit(item.sha),
                item.sha.contains(where: { $0 != "0" }),
                index.updateValue(item, forKey: item.path.lowercased()) == nil
            else { throw invalid }
        }
        return index
    }

    private func tree(_ revision: GitRevision, client: GitHubClient) async throws -> Index {
        try Task.checkCancellation()
        guard revision.commit.contains(where: { $0 != "0" }) else {
            throw CartridgeError("Choose a nonzero Git commit.")
        }
        let key = revision.source.slug.lowercased() + "/" + revision.commit
        if let hit = loaded.first(where: { $0.key == key }) { return hit.index }
        guard loading[key] != nil || loading.count < 4 else {
            throw CartridgeError("Other previews are loading. Try again shortly.")
        }
        // Several visible covers can come from one repository. Dropping one
        // offscreen cover must not cancel a different cover's only tree read.
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiter in
                if loading[key] != nil {
                    loading[key]?.waiters[id] = waiter
                    return
                }
                let task = Task {
                    do {
                        let index = try await Self.read(revision, client: client)
                        finish(key, id, .success(index))
                    } catch { finish(key, id, .failure(error)) }
                }
                loading[key] = Load(id: id, task: task, waiters: [id: waiter])
            }
        } onCancel: {
            Task { await self.cancel(key, id) }
        }
    }

    private func cancel(_ key: String, _ id: UUID) {
        guard let waiter = loading[key]?.waiters.removeValue(forKey: id) else { return }
        if loading[key]?.waiters.isEmpty == true { loading.removeValue(forKey: key)?.task.cancel() }
        waiter.resume(throwing: CancellationError())
    }

    private func finish(_ key: String, _ id: UUID, _ result: Result<Index, Error>) {
        guard loading[key]?.id == id, let load = loading.removeValue(forKey: key) else { return }
        if case .success(let index) = result {
            while loaded.count >= 8 || loaded.reduce(index.count, { $0 + $1.index.count }) > 30_000 {
                loaded.removeFirst()
            }
            loaded.append((key, index))
        }
        for waiter in load.waiters.values { waiter.resume(with: result) }
    }

    func listing(_ revision: GitRevision, client: GitHubClient) async throws -> [Object] {
        let index = try await tree(revision, client: client)
        try Task.checkCancellation()
        return Array(index.values)
    }

    /// The GitHub contents endpoint can follow links. Require an exact,
    /// regular blob and directory ancestors in the same immutable Git tree.
    func file(_ revision: GitRevision, path: String, client: GitHubClient) async throws -> (id: String, size: Int) {
        try Task.checkCancellation()
        try ShopResources.validate(path)
        let invalid = CartridgeError("Check the file name, capitalization and commit. Use files without links.")
        let index = try await tree(revision, client: client)
        try Task.checkCancellation()
        var prefix = ""
        for part in path.unicodeScalars.split(separator: "/").dropLast() {
            prefix += (prefix.isEmpty ? "" : "/") + String(part)
            guard let directory = index[prefix.lowercased()], directory.path.utf8.elementsEqual(prefix.utf8),
                directory.mode == "040000", directory.type == "tree"
            else { throw invalid }
        }
        guard let blob = index[path.lowercased()], blob.path.utf8.elementsEqual(path.utf8), blob.type == "blob",
            blob.mode == "100644" || blob.mode == "100755", let size = blob.size,
            (1...512 * 1_048_576).contains(size)
        else { throw invalid }
        return (blob.sha, size)
    }
}

extension GitHubClient {
    /// The validator is opaque. Keep it only alongside the exact accepted
    /// revision. Publication can change without a branch push, so release
    /// subscriptions always recheck both the prior tag and the release list.
    public func shopRevision(
        source: GitHubSource, previous: ShopRevision? = nil, policy: UpdatePolicy = .version, etag: String? = nil
    ) async throws -> (revision: ShopRevision, etag: String?) {
        if let previous, (previous.tag != nil) != (policy == .release) {
            throw CartridgeError("Review the shop’s changed update policy before switching.")
        }
        // Even after removal and re-addition the console's own source must
        // still be public and descend from the last shipped catalog.
        let gallery = GameGallery.recognizes(source)
        let baseline = previous ?? (gallery ? GameGallery.seed : nil)
        let branch = try await checkedBranch(source, branch: nil, previous: baseline, etag: etag)
        if gallery {
            guard policy == .version, branch.isPublic, GameGallery.recognizes(baseline) else {
                throw CartridgeError("Verify the public Game Gallery source and branch before continuing.")
            }
        }
        let tag = policy == .release ? try await publishedTag(on: branch.tip, approved: previous?.tag) : nil
        let next = try GitRevision(
            source: branch.tip.source, branch: branch.tip.branch, commit: tag?.commit ?? branch.tip.commit)
        if let baseline, try await !contains(commit: baseline.revision.commit, on: next) {
            throw CartridgeError("The shop’s history changed. Review the source before switching revisions.")
        }
        let checked = try ShopRevision(
            ownerID: branch.ownerID, repositoryID: branch.repositoryID, revision: next, tag: tag)
        try Task.checkCancellation()
        await shopTrees.remember(branch, for: next)
        return (checked, checked.scopedETag(branch.etag))
    }

    /// The installed policy can require release evidence even when the
    /// incoming package changes its policy. Every pin needs a numeric version.
    public func pinnedPackage(
        source: GitHubSource, branch: String? = nil, commit: String, kind: PackageKind, subdirectory: String? = nil,
        requiringRelease: Bool = false
    ) async throws -> GitHubRelease {
        guard kind != .system, GitRevision.validCommit(commit), commit.contains(where: { $0 != "0" })
        else { throw CartridgeError("Use a game or controller pinned to a full Git commit ID.") }
        let path = (subdirectory.map { $0 + "/" } ?? "") + kind.manifest
        try ShopResources.validate(path)
        let selected = try await checkedBranch(source, branch: branch)
        guard try await contains(commit: commit, on: selected.tip) else {
            throw CartridgeError("The pinned package isn’t on the selected GitHub branch.")
        }
        let revision = try GitRevision(source: selected.tip.source, branch: selected.tip.branch, commit: commit)
        let bytes = try await readShopFile(
            revision, path: path, limit: kind == .controller ? 65_536 : 8 * 1_048_576,
            isPublic: selected.isPublic, reuseManifest: false)
        try ShopXML.check(bytes)
        let info = try ReleaseInfo(kind: kind, data: bytes)
        let version = try ShopPin.version(of: info)
        let tag: PublishedTag?
        if requiringRelease || info.updatePolicy == .release {
            tag = try await publishedPin(revision, version: version)
        } else {
            tag = nil
        }
        try Task.checkCancellation()
        await shopTrees.remember(selected, for: revision)
        await shopTrees.remember(bytes, for: revision, path: path)
        return GitHubRelease(
            repositoryID: selected.repositoryID, ownerID: selected.ownerID, revision: revision, info: info, tag: tag
        )
    }

    /// Cover art may follow the developer's branch independently of an older
    /// pin. Its tip is never installation or package identity evidence.
    func shopHead(for release: GitHubRelease) async throws -> GitRevision {
        try Task.checkCancellation()
        guard release.info.kind != .system else { throw CartridgeError("Choose a game or controller.") }
        if let tip = await shopTrees.head(release) { return tip }
        let old = release.revision
        let branch = try await checkedBranch(old.source, branch: old.branch)
        guard release.repositoryID == branch.repositoryID, release.ownerID == branch.ownerID,
            try await contains(commit: old.commit, on: branch.tip)
        else { throw CartridgeError("The package source or branch changed. Review the source again.") }
        await shopTrees.remember(branch, for: old)
        return branch.tip
    }

    public func checkShopFile(_ revision: GitRevision, path: String) async throws {
        _ = try await shopTrees.file(revision, path: path, client: self)
    }

    func shopTree(_ revision: GitRevision) async throws -> [ShopTreeCache.Object] {
        try await shopTrees.listing(revision, client: self)
    }

    public func shopFile(_ revision: GitRevision, path: String, limit: Int) async throws -> Data {
        try Task.checkCancellation()
        return try await readShopFile(revision, path: path, limit: limit, isPublic: shopTrees.isPublic(revision))
    }

    /// Git blob object ID, including the type and length prefix used by Git.
    static func blobID(_ data: Data) -> String {
        var hash = Insecure.SHA1()
        hash.update(data: Data("blob \(data.count)\0".utf8))
        hash.update(data: data)
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func readShopFile(
        _ revision: GitRevision, path: String, limit: Int, isPublic: Bool, reuseManifest: Bool = true
    ) async throws -> Data {
        guard limit > 0 else { throw CartridgeError("Check the shop file size limit.") }
        let file = try await shopTrees.file(revision, path: path, client: self)
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/")
        guard file.size <= min(limit, 12 * 1_048_576),
            let escaped = path.addingPercentEncoding(withAllowedCharacters: safe)
        else { throw CartridgeError("Check the shop file path and size limit.") }
        let bytes: Data
        if reuseManifest, let manifest = await shopTrees.manifest(revision, path: path) {
            bytes = manifest
        } else if isPublic && token == nil {
            bytes = try await publicFile(revision, escaped: escaped, limit: file.size)
        } else {
            bytes = try await request(
                revision.source, "/contents/\(escaped)?ref=\(revision.commit)", raw: true, limit: file.size)
        }
        guard bytes.count == file.size, Self.blobID(bytes) == file.id else {
            throw CartridgeError("The downloaded file differs from the reviewed Git commit. Check again.")
        }
        try Task.checkCancellation()
        return bytes
    }
}
