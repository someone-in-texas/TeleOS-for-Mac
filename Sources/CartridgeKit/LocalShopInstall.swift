import CryptoKit
import Darwin
import Foundation

/// A desktop review of one folder listing. It never uses the optional upstream
/// repository as a download source. Nothing in the author's working tree moves.
public struct LocalShopInstall: Sendable {
    public let digest: String
    private let shop: URL
    private let catalogDigest: String
    private let folder: String
    private let presentation: ShopPresentation
    private let info: ReleaseInfo
    private static let activation = NSLock()
    private static let changed = CartridgeError("The local shop or package changed. Refresh it and review again.")
    private static let duplicate = CartridgeError(
        "A package already uses this ID. Keep the installed copy and its saves separate.")

    public init(catalog: ShopCatalog, entry: ShopEntry, teleOSVersion: String? = nil) throws {
        try Task.checkCancellation()
        guard case .folder(let path) = entry.source, let package = entry.package,
            let accepted = catalog.entries.first(where: { $0.id == entry.id }),
            accepted.presentation == entry.presentation, let listed = accepted.package,
            package.info == listed.info, package.icon == listed.icon, package.screenshots == listed.screenshots
        else { throw CartridgeError("Review a local package from this shop.") }
        shop = catalog.root
        catalogDigest = catalog.manifestDigest
        folder = path
        presentation = accepted.presentation
        info = listed.info
        try info.checkCompatibility(with: teleOSVersion)
        let source = try Self.source(
            in: catalog.root, manifest: catalog.manifestDigest, path: path, presentation: presentation)
        let current = try ShopPackage(kind: entry.kind, in: source)
        guard current.info == listed.info, current.icon == listed.icon, current.screenshots == listed.screenshots
        else { throw Self.changed }
        digest = try PackageTree(reading: source).digest
    }

    private static func source(in shop: URL, manifest: String, path: String, presentation: ShopPresentation) throws
        -> ShopResources
    {
        let files = try ShopResources(root: shop)
        guard try ReleaseInfo.hash(files.read(ShopCatalog.manifest, limit: 262_144)) == manifest,
            try presentation.matches(files)
        else {
            throw changed
        }
        return try ShopResources(root: files.file(path, directory: true))
    }

    /// The caller supplies a live guard for desktop input, session and shop
    /// state. Check it before copying and again after staging, outside the lock.
    public func install(
        personal: URL, games: [Cartridge], controllers: ControllerCatalog,
        authorize: @Sendable () async throws -> Void = {}
    ) async throws -> URL {
        try Task.checkCancellation()
        try await authorize()
        try Task.checkCancellation()
        guard !games.contains(where: { $0.id == info.id }),
            !controllers.profiles.contains(where: { $0.id == info.id })
        else { throw Self.duplicate }
        let source = try Self.source(in: shop, manifest: catalogDigest, path: folder, presentation: presentation)
        let mapping = info.kind == .controller
        let library = personal.appendingPathComponent(mapping ? "MyControllers" : "MyCartridges", isDirectory: true)
        guard !mapping || library.standardizedFileURL.path == controllers.personal.standardizedFileURL.path else {
            throw CartridgeError("Select the active personal controller library.")
        }
        let target = try libraryFolder(library)
        let stage = try GitHubInstaller.temporary(in: target, prefix: "Shop")
        var original = stat()
        guard lstat(stage.path, &original) == 0 else { throw Self.changed }
        defer {
            // Only remove the same staging directory we created.
            var now = stat()
            if (try? ShopResources(root: stage)) != nil, lstat(stage.path, &now) == 0,
                now.st_dev == original.st_dev, now.st_ino == original.st_ino
            {
                try? FileManager.default.removeItem(at: stage)
            }
        }
        let copied = try PackageTree(reading: source, staging: stage, xmlOnly: mapping)
        guard copied.digest == digest else { throw Self.changed }
        let staged = try ShopResources(root: stage)
        let copy = try PackageTree(reading: staged, strict: true)
        if mapping {
            let bytes = try staged.read(info.kind.manifest, limit: 65_536)
            guard try ReleaseInfo(kind: .controller, data: bytes) == info else { throw Self.changed }
            try controllers.check(ControllerProfile(data: bytes, bundled: false))
        } else {
            guard copy.digest == digest, try ShopPackage(kind: .game, in: staged).info == info else {
                throw Self.changed
            }
        }

        try Task.checkCancellation()
        try await authorize()
        try Task.checkCancellation()
        return try Self.withCheckedID(info.id, in: target.deletingLastPathComponent()) {
            let current = try ShopResources(root: target)
            let fresh = try Self.source(in: shop, manifest: catalogDigest, path: folder, presentation: presentation)
            let bytes = try fresh.read(info.kind.manifest, limit: mapping ? 65_536 : 8 * 1_048_576)
            guard ReleaseInfo.hash(bytes) == info.digest else { throw Self.changed }
            try copied.recheck()
            try copy.recheck()
            try Task.checkCancellation()
            let destination = current.root.appendingPathComponent(mapping ? info.title : info.id, isDirectory: true)
            var status = stat()
            guard lstat(destination.path, &status) != 0, errno == ENOENT else {
                throw CartridgeError("This folder is already in use. No files were replaced.")
            }
            if mapping {
                // ControllerCatalog checks the current library and hardware
                // matches again, then publishes only the validated XML.
                _ = try controllers.install(stage)
            } else {
                guard renameatx_np(AT_FDCWD, stage.path, AT_FDCWD, destination.path, UInt32(RENAME_EXCL)) == 0
                else { throw CartridgeError("Couldn’t install the game into an unused personal folder.") }
            }
            return destination
        }
    }

    /// Portable installations may have no library yet. Check the nearest
    /// existing ancestor before creating directories, never following a link.
    private func libraryFolder(_ url: URL) throws -> URL {
        var existing = url
        var missing: [String] = []
        let fm = FileManager.default
        while !fm.fileExists(atPath: existing.path) {
            guard existing.isFileURL, existing.path != "/", missing.count < 64 else {
                throw CartridgeError("Choose a local personal library.")
            }
            missing.append(existing.lastPathComponent)
            existing.deleteLastPathComponent()
        }
        var directory = try ShopResources(root: existing).root
        let target = missing.reversed().reduce(directory) { $0.appendingPathComponent($1, isDirectory: true) }
        let sourcePath = shop.path.lowercased() + "/"
        let targetPath = target.path.lowercased() + "/"
        guard !targetPath.hasPrefix(sourcePath), !sourcePath.hasPrefix(targetPath) else {
            throw CartridgeError("Keep the shop and the personal library in separate folders.")
        }
        for name in missing.reversed() {
            directory.appendPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: directory, withIntermediateDirectories: false)
            _ = try ShopResources(root: directory)
        }
        return directory
    }

    /// Serialize local and GitHub activation so two downloads cannot both
    /// claim an unused ID. Only an update may keep its original folder.
    static func withCheckedID<T>(
        _ id: String, in personal: URL, excluding previous: URL? = nil, _ publish: () throws -> T
    ) throws -> T {
        try activation.withLock {
            try checkPersonalIDs(id, in: personal, excluding: previous)
            return try publish()
        }
    }

    /// The Home snapshot may have gone stale. Recheck identities against local
    /// manifests without launching games or following links out of the library.
    private static func checkPersonalIDs(_ id: String, in personal: URL, excluding previous: URL?) throws {
        let fm = FileManager.default
        let previousPath = previous?.standardizedFileURL.path
        for (kind, folder) in [(PackageKind.game, "MyCartridges"), (.controller, "MyControllers")] {
            let directory = personal.appendingPathComponent(folder, isDirectory: true)
            guard fm.fileExists(atPath: directory.path) else { continue }
            let library = try ShopResources(root: directory)
            guard !fm.fileExists(atPath: library.root.appendingPathComponent(kind.manifest).path) else {
                throw CartridgeError("Keep each package in its own folder inside \(folder).")
            }
            let limit = kind == .controller ? 65_536 : 8 * 1_048_576
            for child in try fm.contentsOfDirectory(
                at: library.root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            {
                try Task.checkCancellation()
                guard child.standardizedFileURL.path != previousPath,
                    let files = try? ShopResources(root: child),
                    let data = try? files.read(kind.manifest, limit: limit),
                    let existing = try? ReleaseInfo(kind: kind, data: data)
                else { continue }
                if existing.id == id { throw Self.duplicate }
            }
        }
    }
}

/// Hash the same bytes we copy. Include type, name and size to distinguish
/// empty files, empty directories and different splits of the same bytes.
private struct PackageTree {
    private let source: ShopResources
    private let stage: URL?
    private let xmlOnly: Bool
    private let strict: Bool
    private var hash = SHA256()
    private var records: [(URL, stat)] = []
    private var remaining = 30_000
    private var bytes: Int64 = 2 * 1024 * 1_048_576
    private static let invalid = CartridgeError(
        "Use ordinary package files and folders without links or name conflicts.")
    private static let oversized = CartridgeError(
        "Use up to 30,000 entries, 512 MiB per file and 2 GiB per local package.")

    var digest: String { hash.finalize().map { String(format: "%02x", $0) }.joined() }

    init(reading source: ShopResources, staging: URL? = nil, xmlOnly: Bool = false, strict: Bool = false) throws {
        self.source = source
        stage = staging
        self.xmlOnly = xmlOnly
        self.strict = strict
        do {
            try visit(source.root, prefix: "")
        } catch {
            try Task.checkCancellation()
            throw error
        }
    }

    /// Both trees have been read in full. Recheck identities and kernel change
    /// times after the last async guard, including directories for new entries.
    func recheck() throws {
        _ = try ShopResources(root: source.root)
        for (url, prior) in records {
            try Task.checkCancellation()
            var current = stat()
            guard lstat(url.path, &current) == 0, prior.st_dev == current.st_dev, prior.st_ino == current.st_ino,
                prior.st_size == current.st_size, prior.st_mode == current.st_mode,
                prior.st_ctimespec.tv_sec == current.st_ctimespec.tv_sec,
                prior.st_ctimespec.tv_nsec == current.st_ctimespec.tv_nsec
            else { throw CartridgeError("The local package changed during installation. Review it again.") }
        }
    }

    private mutating func visit(_ directory: URL, prefix: String) throws {
        try Task.checkCancellation()
        for (name, folder) in try names(in: directory) {
            try Task.checkCancellation()
            let path = prefix + name
            let output =
                xmlOnly && path != PackageKind.controller.manifest
                ? nil : stage?.appendingPathComponent(path, isDirectory: folder)
            if folder {
                let child = try source.file(path, directory: true)
                hash.update(data: Data("D\0\(path)\0".utf8))
                if let output {
                    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
                }
                try visit(child, prefix: path + "/")
            } else {
                try source.file(path) { input, info in
                    guard info.st_size >= 0, info.st_size <= 512 * 1_048_576, info.st_size <= bytes else {
                        throw Self.oversized
                    }
                    records.append((source.root.appendingPathComponent(path, isDirectory: false), info))
                    bytes -= info.st_size
                    hash.update(data: Data("F\(info.st_size)\0\(path)\0".utf8))
                    let target = try output.map { url -> FileHandle in
                        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW_ANY, 0o600)
                        guard fd >= 0 else { throw Self.invalid }
                        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                    }
                    var count: Int64 = 0
                    while let block = try input.read(upToCount: 1_048_576), !block.isEmpty {
                        try Task.checkCancellation()
                        count += Int64(block.count)
                        guard count <= info.st_size else { throw Self.invalid }
                        hash.update(data: block)
                        try target?.write(contentsOf: block)
                    }
                    try target?.close()
                    guard count == info.st_size else { throw Self.invalid }
                }
            }
        }
    }

    private mutating func names(in directory: URL) throws -> [(String, Bool)] {
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw Self.invalid }
        guard let stream = fdopendir(fd) else {
            close(fd)
            throw Self.invalid
        }
        defer { closedir(stream) }
        var initial = stat()
        guard fstat(fd, &initial) == 0 else { throw Self.invalid }
        records.append((directory, initial))
        var entries: [(String, Bool)] = []
        var seen = Set<String>()
        while true {
            try Task.checkCancellation()
            errno = 0
            guard let item = readdir(stream)?.pointee else {
                guard errno == 0 else { throw Self.invalid }
                break
            }
            let value = withUnsafeBytes(of: item.d_name) {
                String(bytes: $0.prefix(Int(item.d_namlen)), encoding: .utf8)
            }
            guard let name = value?.precomposedStringWithCanonicalMapping else { throw Self.invalid }
            if name == "." || name == ".." { continue }
            guard remaining > 0 else { throw Self.oversized }
            remaining -= 1
            var status = stat()
            guard fstatat(fd, name, &status, AT_SYMLINK_NOFOLLOW) == 0 else { throw Self.invalid }
            // Skip working-tree metadata. Never allow it to appear in a staged copy.
            if name.unicodeScalars.first == "." || status.st_flags & UInt32(UF_HIDDEN) != 0 {
                if strict { throw Self.invalid }
                continue
            }
            guard [S_IFREG, S_IFDIR].contains(status.st_mode & S_IFMT),
                seen.insert(name.lowercased()).inserted
            else { throw Self.invalid }
            entries.append((name, status.st_mode & S_IFMT == S_IFDIR))
        }
        return entries.sorted { $0.0 < $1.0 }
    }
}
