import CryptoKit
import Darwin
import Foundation

/// Only stages catalogs. The subscription owner decides whether to adopt a
/// candidate and when an old revision is no longer needed by any subscription.
public struct ShopTransfer: Sendable {
    private let cache: URL
    private let client: GitHubClient
    var transfer: @Sendable (GitCheckout, GitRevision, GitHubClient) throws -> Void = {
        try $0.fetch($1, client: $2, shallow: true)
    }

    public init(cache: URL, client: GitHubClient) {
        self.cache = cache
        self.client = client
    }

    public func fetch(
        source: GitHubSource, previous: ShopRevision? = nil, policy: UpdatePolicy = .version, etag: String? = nil,
        reusing accepted: ShopSubscription? = nil, recovering record: ShopSubscription.Record? = nil
    ) async throws -> (catalog: ShopCatalog, revision: ShopRevision, etag: String?) {
        try Task.checkCancellation()
        if let record {
            try record.validate()
            guard accepted == nil, previous != nil, record.reviewed == previous, record.policy == policy else {
                throw CartridgeError("Check the original shop subscription before recovering its catalog.")
            }
        }
        let first = try await client.shopRevision(source: source, previous: previous, policy: policy, etag: etag)
        guard source.matches(first.revision.revision.source), previous?.accepts(first.revision) != false else {
            throw CartridgeError("The shop source changed. Review the owner and repository again.")
        }
        // The public identity and branch have just been checked. The
        // included Gallery has no disk cache on first launch. Keep the
        // validated in-memory snapshot instead of fetching the same theme.
        if let accepted, accepted.reviewed == first.revision, previous == first.revision,
            accepted.catalog.updatePolicy == policy
        {
            return (accepted.catalog, first.revision, first.etag)
        }
        return try await Self.worker.stage(
            self, first, discover: previous == nil && policy != .release, recovering: record)
    }

    /// Recover verified constraints for a legacy subscription. Fetch only
    /// the original immutable tree, after the ordinary forward-history check.
    public func priorRecord(_ record: ShopSubscription.Record) async throws -> ShopSubscription.Record {
        try record.validate()
        guard let previous = record.reviewed else { throw ShopSourceError.evidence }
        _ = try await client.shopRevision(
            source: previous.revision.source, previous: previous, policy: record.policy)
        let restored = try await Self.worker.stage(
            self, (previous, nil), discover: false, recovering: record)
        return try record.restoring(restored.catalog, verified: previous).record
    }

    public static func cached(_ revision: ShopRevision, in cache: URL) throws -> ShopCatalog {
        do {
            let box = try location(revision, cache: cache, create: false)
            let catalog = try ShopSnapshot.verify(box, revision: revision, sealing: false)
            _ = try ShopSubscription(catalog, reviewed: revision)
            return catalog
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CartridgeError("This shop snapshot is missing or damaged. Refresh the shop when online.")
        }
    }

    /// Remove only the exact, independently verified snapshot named by the caller.
    public static func prune(_ revision: ShopRevision, in cache: URL) throws {
        let box = try location(revision, cache: cache, create: false)
        var info = stat()
        if lstat(box.path, &info) != 0 && errno == ENOENT { return }
        _ = try cached(revision, in: cache)
        try FileManager.default.removeItem(at: box)
    }

    // Serialize Git and decoding work across subscriptions. GitHub requests
    // can still overlap while the worker awaits a response.
    private static let worker = Worker()

    private actor Worker {
        func stage(
            _ transfer: ShopTransfer, _ first: (revision: ShopRevision, etag: String?), discover: Bool,
            recovering record: ShopSubscription.Record?
        ) async throws -> (catalog: ShopCatalog, revision: ShopRevision, etag: String?) {
            let changed = CartridgeError("The published shop differs from the reviewed source or identity.")
            var selected = first
            var expectedID: String?
            // At most the current tip and one published or previously accepted revision.
            for _ in 0..<2 {
                try Task.checkCancellation()
                let reviewed = selected.revision
                let catalog: ShopCatalog
                var work: URL?
                defer { if let work { try? FileManager.default.removeItem(at: work) } }
                if let existing = try? ShopTransfer.cached(reviewed, in: transfer.cache) {
                    catalog = existing
                } else {
                    try Task.checkCancellation()
                    try ShopSnapshot.preflight(await transfer.client.shopTree(reviewed.revision))
                    try Task.checkCancellation()
                    let box = try ShopTransfer.location(reviewed, cache: transfer.cache, create: true)
                    let folder = box.deletingLastPathComponent().appendingPathComponent(
                        UUID().uuidString, isDirectory: true)
                    guard mkdir(folder.path, 0o700) == 0 else { throw ShopSnapshot.invalid }
                    work = folder
                    let staged = folder.appendingPathComponent("snapshot", isDirectory: true)
                    catalog = try transfer.export(reviewed, under: folder, to: staged)
                }
                guard expectedID == nil || expectedID == catalog.id else { throw changed }
                if let record, record.policy == .version, let approved = record.reviewed {
                    if reviewed == approved {
                        _ = try record.restoring(catalog, verified: reviewed)
                    } else if try !record.offers(catalog, reviewed: reviewed) {
                        // shopRevision already verified ownership, visibility and
                        // ancestry. A README-only tip cannot replace an evicted
                        // snapshot. Rebuild the exact accepted tree without the tip's ETag.
                        selected = (approved, nil)
                        continue
                    }
                }
                if discover && reviewed.tag == nil && catalog.updatePolicy == .release {
                    // Never substitute a development tip or its ETag for a
                    // release. Reuse these files only if the exact commit agrees.
                    expectedID = catalog.id
                    selected = try await transfer.client.shopRevision(
                        source: reviewed.revision.source, policy: .release)
                    guard reviewed.accepts(selected.revision), selected.revision.tag != nil else { throw changed }
                    if reviewed.revision.commit != selected.revision.revision.commit { continue }
                }
                guard let work else { return (catalog, reviewed, selected.etag) }
                _ = try ShopSubscription(catalog, reviewed: selected.revision)
                let result = try transfer.store(
                    work.appendingPathComponent("snapshot", isDirectory: true), as: selected.revision)
                return (result, selected.revision, selected.etag)
            }
            throw changed
        }
    }

    private func export(_ reviewed: ShopRevision, under work: URL, to staged: URL) throws -> ShopCatalog {
        let revision = reviewed.revision
        do {
            let repo = try GitCheckout.initialize(work, revision: revision)
            try transfer(repo, revision, client)
            try Task.checkCancellation()
            let commit = try repo.git(["cat-file", "commit", revision.commit], limit: ShopSnapshot.commitLimit)
            let tree = try repo.git(["ls-tree", "-r", "-l", "-z", revision.commit], limit: ShopSnapshot.treeLimit)
            try ShopSnapshot.check(commit: commit, tree: tree, revision: revision)
            guard mkdir(staged.path, 0o700) == 0 else { throw ShopSnapshot.invalid }
            let source = try repo.export(revision, under: work)
            try FileManager.default.moveItem(at: source, to: staged.appendingPathComponent("source"))
            try commit.write(to: staged.appendingPathComponent("commit"), options: .withoutOverwriting)
            try tree.write(to: staged.appendingPathComponent("tree"), options: .withoutOverwriting)
            return try ShopSnapshot.verify(staged, revision: reviewed, sealing: true)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CartridgeError("Check the shop’s files and revision. Existing subscriptions are unchanged.")
        }
    }

    private func store(_ staged: URL, as reviewed: ShopRevision) throws -> ShopCatalog {
        let box = try Self.location(reviewed, cache: cache, create: false)
        try Task.checkCancellation()
        // Never replace another revision. A concurrent fetch may already
        // have stored this exact commit. Repair damaged snapshots only
        // inside our own private, dedicated cache namespace.
        if renamex_np(staged.path, box.path, UInt32(RENAME_EXCL)) != 0 {
            guard errno == EEXIST else { throw ShopSnapshot.invalid }
            if let winner = try? Self.cached(reviewed, in: cache) { return winner }
            try ShopSnapshot.directory(box, sealing: false, contents: ["source", "commit", "tree"])
            try Task.checkCancellation()
            guard renamex_np(staged.path, box.path, UInt32(RENAME_SWAP)) == 0 else {
                throw ShopSnapshot.invalid
            }
        }
        return try Self.cached(reviewed, in: cache)
    }

    private static func location(_ item: ShopRevision, cache: URL, create: Bool) throws -> URL {
        let rev = item.revision
        let key = [
            String(item.ownerID), String(item.repositoryID), rev.source.slug.lowercased(),
            rev.branch, rev.commit, item.tag?.name ?? "",
        ].joined(separator: "\n")
        guard cache.isFileURL, !cache.path.utf8.contains(0) else { throw ShopSnapshot.invalid }
        if create, !FileManager.default.fileExists(atPath: cache.path) {
            _ = try ShopResources(root: cache.deletingLastPathComponent())
            guard mkdir(cache.path, 0o700) == 0 || errno == EEXIST else { throw ShopSnapshot.invalid }
        }
        let parent = try ShopResources(root: cache).root
        var info = stat()
        guard lstat(parent.path, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o022 == 0
        else { throw ShopSnapshot.invalid }
        let root = parent.appendingPathComponent("Catalogs-v1", isDirectory: true)
        if create, mkdir(root.path, 0o700) != 0 && errno != EEXIST { throw ShopSnapshot.invalid }
        try ShopSnapshot.directory(root, sealing: false)
        return root.appendingPathComponent(ReleaseInfo.hash(Data(key.utf8)), isDirectory: true)
    }
}

/// A bounded Git commit record and file listing are verification evidence,
/// never a working repository. Recompute the Git object IDs from the actual
/// offline files, including every nested package, without Git or a network.
private enum ShopSnapshot {
    static let invalid = CartridgeError("Invalid shop snapshot.")
    static let commitLimit = 128 * 1024
    static let treeLimit = 2 * 1024 * 1024

    static func preflight(_ tree: [ShopTreeCache.Object]) throws {
        guard tree.count <= 4096 else { throw invalid }
        var budget = Budget()
        for item in tree {
            if item.type == "tree", item.mode == "040000" { continue }
            guard item.type == "blob", ["100644", "100755"].contains(item.mode), let size = item.size else {
                throw invalid
            }
            try budget.charge(item.path, size: size)
        }
        guard budget.hasManifest else { throw CartridgeError("The shop needs a root TeleOS-Shop.xml.") }
    }

    private struct Budget {
        var remaining = 64 * 1_048_576
        var hasManifest = false

        mutating func charge(_ path: String, size: Int) throws {
            guard (0...16 * 1_048_576).contains(size), size <= remaining else {
                throw CartridgeError("Use up to 64 MiB per shop repository and 16 MiB per file.")
            }
            if path.lowercased() == ShopSourceMoves.filename.lowercased() {
                guard path == ShopSourceMoves.filename, (1...ShopSourceMoves.limit).contains(size) else {
                    throw ShopSourceError.invalid
                }
            }
            if path == ShopCatalog.manifest {
                guard (1...262_144).contains(size) else { throw invalid }
                hasManifest = true
            }
            remaining -= size
        }
    }

    struct File {
        let parts: [String]
        let mode: String
        let blob: String
        let size: Int

        init(_ record: Data) throws {
            let sides = record.split(separator: 9, maxSplits: 1)
            guard sides.count == 2, let path = String(data: sides[1], encoding: .utf8) else { throw invalid }
            let meta = String(decoding: sides[0], as: UTF8.self).split(separator: " ")
            guard meta.count == 4, let size = Int(meta[3]) else { throw invalid }
            parts = path.components(separatedBy: "/")
            guard parts.count <= 64,
                parts.allSatisfy({
                    !["", ".", "..", ".git"].contains($0.lowercased()) && $0.utf8.count <= 255
                })
            else { throw invalid }
            mode = String(meta[0])
            blob = String(meta[2])
            self.size = size
        }
    }

    @discardableResult
    static func check(commit: Data, tree: Data, revision: GitRevision) throws -> [File] {
        guard hex(objectID("commit", commit)) == revision.commit, tree.last == 0 else { throw invalid }
        let records = tree.split(separator: 0, maxSplits: 4097)
        guard records.count <= 4096 else { throw invalid }
        try GitCheckout.validateTree(tree, kind: .game, rootManifest: ShopCatalog.manifest)
        var budget = Budget()
        let files = try records.map { record in
            let file = try File(record)
            try budget.charge(file.parts.joined(separator: "/"), size: file.size)
            return file
        }
        guard budget.hasManifest else { throw invalid }
        return files
    }

    static func verify(_ folder: URL, revision: ShopRevision, sealing: Bool) throws -> ShopCatalog {
        try directory(folder, sealing: sealing, contents: ["source", "commit", "tree"])
        let source = folder.appendingPathComponent("source", isDirectory: true)
        let commit = try read(folder.appendingPathComponent("commit"), limit: commitLimit, sealing: sealing)
        let tree = try read(folder.appendingPathComponent("tree"), limit: treeLimit, sealing: sealing)
        let files = try check(commit: commit, tree: tree, revision: revision.revision)
        let root = try digest(files[...], at: source, depth: 0, sealing: sealing)
        guard commit.starts(with: "tree \(hex(root))\n".utf8) else { throw invalid }
        try Task.checkCancellation()
        let catalog = try ShopCatalog(at: source)
        try Task.checkCancellation()
        return catalog
    }

    // Git ls-tree -r emits files in tree order. Fold each consecutive group
    // into its directory entry and preserve the original Git filename bytes.
    private static func digest(_ files: ArraySlice<File>, at url: URL, depth: Int, sealing: Bool) throws -> Data {
        let names = Set(files.map { $0.parts[depth] })
        try directory(url, sealing: sealing, contents: names)
        var payload = Data()
        var rest = files
        while let file = rest.first {
            try Task.checkCancellation()
            let name = file.parts[depth]
            let directory = file.parts.count > depth + 1
            let child = url.appendingPathComponent(name, isDirectory: directory)
            payload.append(contentsOf: ((directory ? "40000" : file.mode) + " " + name).utf8)
            payload.append(0)
            if directory {
                let group = rest.prefix { $0.parts.count > depth + 1 && $0.parts[depth] == name }
                payload.append(try digest(group, at: child, depth: depth + 1, sealing: sealing))
                rest = rest.dropFirst(group.count)
            } else {
                let bytes = try read(child, limit: file.size, sealing: sealing)
                guard bytes.count == file.size else { throw invalid }
                let id = objectID("blob", bytes)
                guard hex(id) == file.blob else { throw invalid }
                payload.append(id)
                rest = rest.dropFirst()
            }
        }
        return objectID("tree", payload)
    }

    private static func objectID(_ type: String, _ bytes: Data) -> Data {
        // GitHub's 40-digit object format uses the Git SHA-1 framing.
        var hash = Insecure.SHA1()
        hash.update(data: Data("\(type) \(bytes.count)\0".utf8))
        hash.update(data: bytes)
        return Data(hash.finalize())
    }

    private static func hex(_ bytes: Data) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    // Strip executable bits only on fresh exports. Never chmod existing
    // cache entries or follow links when reading, verifying or pruning.
    private static func openItem(_ url: URL, directory: Bool, sealing: Bool) throws -> (FileHandle, Int64) {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw invalid }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let permissions: mode_t = directory ? 0o700 : 0o600
        var info = stat()
        var path = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(),
            fcntl(fd, F_GETPATH, &path) == 0,
            String(bytes: path.prefix(while: { $0 != 0 }), encoding: .utf8) == url.path,
            info.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG), directory || info.st_nlink == 1,
            sealing ? fchmod(fd, permissions) == 0 : info.st_mode & 0o7777 == permissions
        else { throw invalid }
        return (handle, info.st_size)
    }

    static func directory(_ url: URL, sealing: Bool, contents: Set<String>? = nil) throws {
        let (handle, _) = try openItem(url, directory: true, sealing: sealing)
        defer { try? handle.close() }
        guard var expected = contents else { return }
        let copy = fcntl(handle.fileDescriptor, F_DUPFD_CLOEXEC, 0)
        guard copy >= 0 else { throw invalid }
        guard let stream = fdopendir(copy) else {
            close(copy)
            throw invalid
        }
        defer { closedir(stream) }
        // Stop on the first unexpected entry instead of materializing an
        // unbounded list of names from a damaged cache directory.
        while true {
            errno = 0
            guard let item = readdir(stream) else {
                guard errno == 0, expected.isEmpty else { throw invalid }
                break
            }
            let length = Int(item.pointee.d_namlen)
            let raw = withUnsafeBytes(of: &item.pointee.d_name) {
                String(bytes: $0.prefix(length), encoding: .utf8)
            }
            guard let name = raw else { throw invalid }
            if name == "." || name == ".." { continue }
            guard expected.remove(name) != nil else { throw invalid }
        }
    }

    private static func read(_ url: URL, limit: Int, sealing: Bool) throws -> Data {
        let (handle, size) = try openItem(url, directory: false, sealing: sealing)
        defer { try? handle.close() }
        guard size >= 0, size <= limit else { throw invalid }
        let data = try handle.read(upToCount: Int(size) + 1) ?? Data()
        guard data.count == size else { throw invalid }
        return data
    }
}
