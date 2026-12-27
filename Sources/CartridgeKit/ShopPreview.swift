import Darwin
import Foundation

/// A read-only package description. Even a fresh preview is never installation
/// consent. The installer independently reviews its source, access and revision.
public struct ShopPreview: Sendable {
    public let package: ShopPackage
    public let release: GitHubRelease
    public let cover: Data?
    public let screenshots: [Data]
    public let captions: [String]
    public let log: String?
    /// Last successful check of the developer's cover, separate from the pin.
    public let date: Date
    public let detailsDate: Date?
    private let key: String

    private static let invalid = CartridgeError("The package or preview changed. Check the original source again.")

    private struct Card: Codable {
        let key: String
        let packageID: String
        let receipt: InstallReceipt
        let manifest: Data
        let icon: Data?
        var validator: Data?
        var cover: Data?
        var head: String?
        var date = Date.distantPast
    }

    private struct Details: Codable {
        let key: String
        let receipt: InstallReceipt
        let images: [Data]
        let log: String?
        let date: Date
    }

    // An entry may start without an expected ID. Restoring a subscription
    // fills in the first verified ID. Both spellings refer to the same card.
    static func boundKey(_ entry: ShopEntry, id: String) -> String {
        var bound = entry
        bound.expectedID = entry.expectedID ?? id
        return bound.previewKey
    }

    /// A shelf refresh need not discard open screenshots, their costs or
    /// their original loading date. It may only change the cover of this pin.
    public func refreshingCover(_ newer: Self) throws -> Self {
        guard key == newer.key, release == newer.release else { throw Self.invalid }
        if newer.date < date { return self }
        if detailsDate == nil || newer.detailsDate != nil { return newer }
        return Self(
            package: try package.replacingBranchCover(from: newer.package),
            release: release, cover: newer.cover, screenshots: screenshots, captions: captions,
            log: log, date: newer.date, detailsDate: detailsDate, key: key)
    }

    private static func check(_ release: GitHubRelease, for entry: ShopEntry) throws {
        guard case .repository(let source) = entry.source, entry.kind != .system,
            release.info.kind == entry.kind, source.matches(release.revision.source),
            release.repositoryID > 0, release.ownerID > 0, entry.identity?.matches(release) != false,
            entry.expectedID == nil || entry.expectedID == release.info.id,
            entry.packageID == nil || entry.packageID == release.info.id,
            entry.commit == nil || entry.commit == release.revision.commit,
            release.revision.commit.contains(where: { $0 != "0" }),
            (release.info.updatePolicy == .release) == (release.tag != nil),
            release.tag == nil
                || (release.tag?.commit == release.revision.commit
                    && release.tag?.matches(version: release.info.version) == true)
        else { throw invalid }
        if let prior = entry.release {
            guard InstallReceipt(prior).accepts(release), prior.info.id == release.info.id,
                prior.revision.commit != release.revision.commit || prior.info.digest == release.info.digest
            else { throw invalid }
        }
    }

    public static func cached(_ entry: ShopEntry, in cache: URL, details: Bool) throws -> ShopPreview? {
        try Task.checkCancellation()
        guard case .repository = entry.source,
            let store = try PreviewCache(cache, entry: entry, create: false),
            let card = try store.read(Card.self), card.key == boundKey(entry, id: card.packageID)
        else { return nil }
        var more: Details?
        if details {
            guard let saved = try store.read(Details.self, detailsFor: card.receipt),
                saved.key == card.key, saved.receipt == card.receipt
            else { return nil }
            more = saved
        }
        return try render(entry, card, more)
    }

    private static func render(_ entry: ShopEntry, _ card: Card, _ details: Details?) throws -> ShopPreview {
        let manifest = try Manifest(entry, bytes: card.manifest)
        let receipt = card.receipt
        let release = GitHubRelease(
            repositoryID: receipt.repositoryID, ownerID: receipt.ownerID, revision: receipt.revision,
            info: manifest.info, tag: receipt.tag)
        try check(release, for: entry)
        guard card.packageID == release.info.id, card.key == boundKey(entry, id: release.info.id),
            InstallReceipt(release) == receipt,
            (card.icon == nil) == (manifest.icon == nil), card.date <= Date().addingTimeInterval(300),
            card.head.map({ GitRevision.validCommit($0) && $0.contains(where: { $0 != "0" }) }) != false
        else { throw invalid }
        var input = ShopResources.Preview(
            blobs: [entry.kind.manifest: card.manifest], html: Set(manifest.html), branchCover: card.cover)
        if let path = manifest.icon { input.blobs[path] = card.icon }
        guard (manifest.validator == nil) == (card.validator == nil) else { throw invalid }
        if let path = manifest.validator { input.blobs[path] = card.validator }
        if let details {
            guard details.receipt == receipt, details.key == card.key,
                details.images.count == manifest.images.count,
                details.date <= Date().addingTimeInterval(300)
            else { throw invalid }
            for (image, data) in zip(manifest.images, details.images) {
                if manifest.useRepositoryPaths {
                    input.extraScreenshots.append((image.src, data))
                } else {
                    guard input.blobs[image.src].map({ $0 == data }) != false else { throw invalid }
                    input.blobs[image.src] = data
                }
            }
            if let text = details.log {
                guard manifest.log != nil else { throw invalid }
                _ = try ShopXML.display(text, field: "developer log", limit: 4000)
            }
        }
        let package = try ShopPackage(
            kind: entry.kind, in: ShopResources(preview: input),
            loadScreenshots: details != nil && entry.presentation.screenshots?.source != .shop,
            repositoryFrames: entry.repositoryFrames)
        guard package.info == release.info else { throw invalid }
        return ShopPreview(
            package: package, release: release, cover: card.cover ?? package.icon, screenshots: package.screenshots,
            captions: details == nil ? [] : manifest.images.map(\.caption), log: details?.log,
            date: card.date, detailsDate: details?.date, key: card.key)
    }

    public static func load(
        _ entry: ShopEntry, in cache: URL, client: GitHubClient, details: Bool
    ) async throws -> ShopPreview {
        try Task.checkCancellation()
        guard case .repository(let source) = entry.source, entry.kind != .system,
            let store = try PreviewCache(cache, entry: entry, create: true)
        else { throw invalid }
        let release: GitHubRelease
        if let pin = entry.commit {
            release = try await client.pinnedPackage(
                source: source, commit: pin, kind: entry.kind, subdirectory: entry.subdirectory)
        } else {
            guard entry.subdirectory == nil else { throw invalid }
            release = try await client.newPackage(source: source, kind: entry.kind)
        }
        try check(release, for: entry)
        let prior = try? store.read(Card.self)
        let previous = try? prior.map { try render(entry, $0, nil) }
        if let previous {
            guard InstallReceipt(previous.release).accepts(release), previous.package.info.id == release.info.id
            else { throw invalid }
        }

        let revision = release.revision
        let prefix = entry.subdirectory.map { $0 + "/" } ?? ""
        let path = prefix + entry.kind.manifest
        let limit = entry.kind == .game ? 8 * 1_048_576 : 65_536
        let data = try await client.shopFile(revision, path: path, limit: limit)
        let manifest = try Manifest(entry, bytes: data)
        guard manifest.info == release.info else { throw invalid }
        for path in manifest.html + manifest.checkOnly {
            try await client.checkShopFile(revision, path: prefix + path)
        }
        let receipt = InstallReceipt(release)
        let icon: Data?
        if let name = manifest.icon {
            icon = try await image(revision, path: prefix + name, client: client, cached: previous?.package.icon)
        } else {
            icon = nil
        }
        var card = Card(
            key: boundKey(entry, id: release.info.id), packageID: release.info.id, receipt: receipt,
            manifest: data, icon: icon)
        if let path = manifest.validator {
            card.validator = try await client.shopFile(revision, path: prefix + path, limit: SaveDeclaration.limit)
        }
        // Only artwork can advance past a reviewed pin or a published release.
        // A different ID, broken image or offline branch retains the last cover.
        if entry.presentation.cover?.mode != .override {
            do {
                let head = try await client.shopHead(for: release)
                guard head.source.matches(revision.source), head.branch == revision.branch else { throw invalid }
                if head != revision {
                    if let prior, previous != nil, prior.head == head.commit, let image = prior.cover {
                        card.cover = image
                    } else {
                        let latest = try await client.shopFile(head, path: path, limit: limit)
                        let current = try Manifest(entry, bytes: latest, forCover: true)
                        guard current.info.id == release.info.id else { throw invalid }
                        card.cover = try await current.cover(
                            at: head, prefix: prefix, client: client, cached: previous?.cover ?? icon)
                    }
                }
                card.head = head.commit
                card.date = Date()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                card.cover = previous?.cover
                card.date = previous?.date ?? .distantPast
            }
        } else {
            card.date = Date()
        }

        var more: Details?
        if details {
            var images: [Data] = []
            var text: String?
            let saved = try? store.read(Details.self, detailsFor: receipt)
            let known =
                saved?.key == card.key && saved?.receipt == receipt
                && saved?.images.count == manifest.images.count
            for (index, photo) in manifest.images.enumerated() {
                let file = manifest.useRepositoryPaths ? photo.src : prefix + photo.src
                let cached = known ? saved?.images[index] : nil
                images.append(try await image(revision, path: file, client: client, cached: cached))
            }
            if known { text = saved?.log }
            if text == nil, let log = manifest.log {
                do {
                    text = plainLog(try await client.shopFile(revision, path: prefix + log, limit: 131_072))
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    // A long or inaccessible log is optional. Keep the stills.
                }
            }
            more = Details(key: card.key, receipt: receipt, images: images, log: text, date: Date())
        }
        try Task.checkCancellation()
        let result = try render(entry, card, more)
        try Task.checkCancellation()
        try store.save(card, details: more, for: receipt)
        return result
    }

    /// Even after a commit changes, a developer's art often remains identical.
    /// The checked tree's exact blob ID can save another full image transfer.
    private static func image(
        _ revision: GitRevision, path: String, client: GitHubClient, cached: Data?
    ) async throws -> Data {
        if let cached {
            let blob = try await client.shopTrees.file(revision, path: path, client: client)
            if blob.size == cached.count, blob.id == GitHubClient.blobID(cached) { return cached }
        }
        return try await client.shopFile(revision, path: path, limit: 4 * 1_048_576)
    }

    /// Extract paths before fetching media. Runtime and log paths use the
    /// game's own site root. A shop-supplied preview belongs to the repo root.
    private struct Manifest {
        let info: ReleaseInfo
        let icon: String?
        let checkOnly: [String]
        let html: [String]
        let validator: String?
        var log: String? { html.count == 2 ? html.last : nil }
        let images: [PackageListing.Screenshot]
        let useRepositoryPaths: Bool
        let embedded: Data?

        init(_ entry: ShopEntry, bytes: Data, forCover: Bool = false) throws {
            try ShopXML.check(bytes)
            info = try ReleaseInfo(kind: entry.kind, data: bytes)
            let listing = info.shopListing
            if let curated = entry.presentation.screenshots {
                useRepositoryPaths = curated.source == .repository
                images = useRepositoryPaths ? curated.frames : []
            } else {
                useRepositoryPaths = listing?.screenshots.isEmpty != false
                images = useRepositoryPaths ? entry.previews : (listing?.screenshots ?? [])
            }
            guard images.count <= 8 else { throw invalid }
            var paths: [String] = []
            var web: [String] = []
            var validatorPath: String?
            var inline: Data?
            if entry.kind == .game {
                let document = try XMLDocument(data: bytes, options: [.nodeLoadExternalEntitiesNever])
                guard let root = document.rootElement(), let runtime = try root.single("runtime") else {
                    throw invalid
                }
                let folder = runtime.attribute(forName: "root")?.stringValue ?? "."
                let site = folder == "." ? "" : folder + "/"
                if let node = try root.single("portableSaves") {
                    guard let name = node.attribute(forName: "validator")?.stringValue else { throw invalid }
                    try ShopResources.validate(site + name)
                    validatorPath = site + name
                }
                web.append(site + (runtime.attribute(forName: "entry")?.stringValue ?? "index.html"))
                if let log = try root.single("developerLog") {
                    guard let path = log.attribute(forName: "src")?.stringValue else { throw invalid }
                    web.append(site + path)
                }
                if let icon = try root.single("icon") {
                    if let src = icon.attribute(forName: "src")?.stringValue {
                        guard icon.value("encoding") == nil else { throw invalid }
                        paths.append(src)
                    } else if forCover, listing?.icon == nil {
                        let files = ShopResources(preview: .init(blobs: [:], html: []))
                        inline = try Cartridge.previewIcon(icon, in: files)
                    }
                }
            }
            if let icon = listing?.icon, !paths.contains(where: { $0.utf8.elementsEqual(icon.utf8) }) {
                paths.append(icon)
            }
            for name in paths {
                try ShopResources.validate(name)
                _ = try ShopResources.imageType(name)
            }
            for name in web {
                try ShopResources.validate(name)
                guard ["html", "htm"].contains((name as NSString).pathExtension.lowercased()) else { throw invalid }
            }
            validator = validatorPath
            let all = paths + web + [entry.kind.manifest] + [validatorPath].compactMap { $0 }
            guard Set(all.map { $0.lowercased() }).count == all.count else { throw invalid }
            icon = paths.last
            checkOnly = Array(paths.dropLast())
            html = web
            embedded = inline
        }

        func cover(at head: GitRevision, prefix: String, client: GitHubClient, cached: Data?) async throws -> Data?
        {
            if let embedded { return embedded }
            guard let path = icon else { return cached }
            let bytes = try await image(head, path: prefix + path, client: client, cached: cached)
            _ = try ShopResources.validateImage(bytes, expected: ShopResources.imageType(path))
            return bytes
        }
    }

    /// Static text only. No renderer, scripts, URL loading or source imports.
    private static func plainLog(_ bytes: Data) -> String? {
        guard var html = String(data: bytes, encoding: .utf8), !html.contains("\0") else { return nil }
        html = html.replacingOccurrences(of: "<!doctype html>", with: "", options: .caseInsensitive)
        guard !html.contains("<?"), html.range(of: "<!DOCTYPE", options: .caseInsensitive) == nil,
            html.range(of: "<!ENTITY", options: .caseInsensitive) == nil,
            let doc = try? XMLDocument(
                xmlString: html, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]),
            let root = doc.rootElement()
        else { return nil }
        let skip = ["head", "script", "style", "template", "object", "iframe", "svg", "canvas"]
        var words = [String]()
        var remaining = 4000
        func collect(_ node: XMLNode, depth: Int) {
            guard depth < 48, remaining > 0 else { return }
            if node.kind == .text, let text = node.stringValue {
                for word in text.split(whereSeparator: \.isWhitespace) where remaining > 0 {
                    let safe = word.unicodeScalars.filter {
                        !CharacterSet.controlCharacters.contains($0) && !$0.properties.isBidiControl
                    }
                    let piece = String(String(safe).prefix(remaining))
                    guard !piece.isEmpty else { continue }
                    words.append(piece)
                    remaining -= piece.count + 1
                }
            } else if node.kind == .element && !skip.contains(node.localName?.lowercased() ?? "") {
                for child in node.children ?? [] { collect(child, depth: depth + 1) }
            }
        }
        collect(root, depth: 0)
        return try? ShopXML.display(words.joined(separator: " "), field: "developer log", limit: 4000)
    }
}

/// Publish the card last. Separate media keys keep a superseded request
/// from replacing the previews for a different revision or pin.
/// These bounded, private records contain no checkout or playable HTML.
private struct PreviewCache {
    private static let invalid = CartridgeError("The local preview cache is unavailable. Refresh the shop.")
    private let directory: FileHandle
    private let key: String

    init?(_ cache: URL, entry: ShopEntry, create: Bool) throws {
        let root = try ShopResources(root: cache).root
        let flags = O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW_ANY
        let base = open(root.path, flags)
        guard base >= 0 else { throw Self.invalid }
        defer { close(base) }
        let name = "Previews-v1"
        if create, mkdirat(base, name, 0o700) != 0, errno != EEXIST { throw Self.invalid }
        let fd = openat(base, name, flags)
        if !create, fd < 0, errno == ENOENT { return nil }
        guard fd >= 0 else { throw Self.invalid }
        directory = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o7777 == 0o700 else {
            throw Self.invalid
        }
        // A pending catalog refresh must not overwrite an accepted pin.
        // The ID is separately bound and rechecked inside the card.
        var slot = entry
        slot.expectedID = nil
        key = slot.previewKey
    }

    private static let publication = NSLock()

    private func name(_ receipt: InstallReceipt?) -> String {
        guard let receipt else { return key + ".card" }
        let parts = [
            key, receipt.revision.commit, receipt.digest, String(receipt.ownerID), String(receipt.repositoryID),
        ]
        return ReleaseInfo.hash(Data(parts.joined(separator: "\n").utf8)) + ".media"
    }
    private func limit(_ details: Bool) -> Int { (details ? 33 : 21) * 1_048_576 }

    private func allowed(_ info: stat) -> Bool {
        info.st_uid == geteuid() && info.st_nlink == 1 && info.st_mode & S_IFMT == S_IFREG
            && info.st_mode & 0o7777 == 0o600
    }

    func read<T: Decodable>(_ type: T.Type, detailsFor receipt: InstallReceipt? = nil) throws -> T? {
        let fd = openat(directory.fileDescriptor, name(receipt), O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
        if fd < 0, errno == ENOENT { return nil }
        guard fd >= 0 else { throw Self.invalid }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, allowed(info), info.st_size > 64, info.st_size <= limit(receipt != nil),
            let data = try? handle.read(upToCount: Int(info.st_size) + 1), data.count == info.st_size,
            data.starts(with: "bplist00".utf8)
        else { throw Self.invalid }
        let bytes = data.dropLast(64)
        guard data.suffix(64).elementsEqual(ReleaseInfo.hash(bytes).utf8),
            let result = try? PropertyListDecoder().decode(type, from: bytes)
        else { throw Self.invalid }
        return result
    }

    private func stage<T: Encodable>(_ value: T, details: Bool) throws -> String {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        var data = try encoder.encode(value)
        data.append(contentsOf: ReleaseInfo.hash(data).utf8)
        guard data.count <= limit(details) else { throw Self.invalid }
        let temporary = UUID().uuidString
        let fd = openat(
            directory.fileDescriptor, temporary, O_WRONLY | O_CLOEXEC | O_CREAT | O_EXCL | O_NOFOLLOW_ANY, 0o600)
        guard fd >= 0 else { throw Self.invalid }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.close()
            return temporary
        } catch {
            unlinkat(directory.fileDescriptor, temporary, 0)
            throw Self.invalid
        }
    }

    func save<Card: Encodable, Details: Encodable>(_ card: Card, details: Details?, for receipt: InstallReceipt)
        throws
    {
        let dir = directory.fileDescriptor
        let primary = name(nil)
        let media = name(receipt)
        var pending = [(file: String, destination: String)]()
        defer { for item in pending { unlinkat(dir, item.file, 0) } }
        if let details { pending.append((try stage(details, details: true), media)) }
        pending.append((try stage(card, details: false), primary))
        try Self.publication.withLock {
            try Task.checkCancellation()
            for item in pending {
                var info = stat()
                if fstatat(dir, item.destination, &info, AT_SYMLINK_NOFOLLOW) == 0 {
                    guard allowed(info) else { throw Self.invalid }
                } else if errno != ENOENT {
                    throw Self.invalid
                }
            }
            for item in pending {
                guard renameat(dir, item.file, dir, item.destination) == 0 else { throw Self.invalid }
            }
            trim(protecting: [primary, media])
        }
    }

    /// Only our opaque names and private single-link files qualify. Never
    /// enumerate another subscription, follow links or traverse subfolders.
    private func trim(protecting current: Set<String>) {
        let fd = directory.fileDescriptor
        let copy = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard copy >= 0 else { return }
        guard let stream = fdopendir(copy) else {
            close(copy)
            return
        }
        defer { closedir(stream) }
        var items: [(name: String, info: stat)] = []
        var bytes: Int64 = 0
        while let item = readdir(stream) {
            let count = Int(item.pointee.d_namlen)
            guard count == 69 || count == 70 else { continue }
            let name = withUnsafeBytes(of: item.pointee.d_name) {
                String(decoding: $0.prefix(count), as: UTF8.self)
            }
            guard name.dropFirst(64) == ".card" || name.dropFirst(64) == ".media",
                name.prefix(64).allSatisfy({ $0.isASCII && $0.isHexDigit && !$0.isUppercase })
            else { continue }
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0, allowed(info),
                (65...Int64(limit(name.hasSuffix(".media")))).contains(info.st_size)
            else { continue }
            bytes += info.st_size
            items.append((name, info))
        }
        var count = items.count
        guard count > 256 || bytes > 128 * 1_048_576 else { return }
        items.sort {
            let a = $0.info.st_mtimespec
            let b = $1.info.st_mtimespec
            return (a.tv_sec, a.tv_nsec) < (b.tv_sec, b.tv_nsec)
        }
        for item in items where !current.contains(item.name) {
            guard count > 256 || bytes > 128 * 1_048_576 else { break }
            var info = stat()
            guard fstatat(fd, item.name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                allowed(info), info.st_ino == item.info.st_ino, unlinkat(fd, item.name, 0) == 0
            else { continue }
            count -= 1
            bytes -= item.info.st_size
        }
    }
}
