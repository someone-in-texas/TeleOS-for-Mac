import Darwin
import Foundation

/// One installation per library. Removing the game never removes the setup
/// marker. Discover and refresh stay read-only for the rest of its lifetime.
public struct StarterLibrary: Sendable {
    public let personal: URL
    public let resources: URL
    public let external: [URL]
    private let standalone: URL?
    public var games: URL { personal.appendingPathComponent("MyCartridges", isDirectory: true) }
    public var destination: URL { games.appendingPathComponent("CometRun", isDirectory: true) }
    private var marker: URL { games.appendingPathComponent(".teleos-comet-run-v1") }
    private var fm: FileManager { .default }
    private let unsafe = CartridgeError("Check the local MyCartridges folder. Your game files have been kept.")

    public init(personal: URL, resources: URL, external: [URL] = [], standalone: URL? = nil) {
        self.personal = personal.standardizedFileURL
        self.resources = resources.standardizedFileURL
        self.external = external
        self.standalone = standalone
    }

    private func present(_ url: URL) -> Bool {
        var status = stat()
        return lstat(url.path, &status) == 0 || errno != ENOENT
    }
    private func directory(_ url: URL) -> Bool {
        var status = stat()
        return lstat(url.path, &status) == 0 && (status.st_mode & S_IFMT) == S_IFDIR
            && url.standardizedFileURL.path == url.resolvingSymlinksInPath().path
    }

    private func createDirectory(_ url: URL) throws {
        if !present(url) {
            let parent = url.deletingLastPathComponent()
            guard url.path != parent.path else { throw unsafe }
            try createDirectory(parent)
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
        }
        guard directory(url) else { throw unsafe }
    }

    public var configured: Bool { present(marker) }

    private func moveOnce(_ from: URL, to: URL) throws {
        guard directory(from), directory(games),
              to.deletingLastPathComponent().standardizedFileURL.path == games.path,
              renameatx_np(AT_FDCWD, from.path, AT_FDCWD, to.path, UInt32(RENAME_EXCL)) == 0
        else { throw unsafe }
    }

    // Scan regular files only. Never inherit save trust from a matching
    // folder name, image or XML alone. Refuse a changed runtime or extra code.
    static func contents(of root: URL, packageOnly: Bool = false) throws -> [String: String] {
        let bad = CometRelease.invalid
        var failed = false
        guard root.resolvingSymlinksInPath().path == root.standardizedFileURL.path,
            let walk = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: nil,
                errorHandler: { _, _ in failed = true; return false })
        else { throw bad }
        var hashes = [String: String]()
        var remaining = 64 * 1024 * 1024
        var visits = 0
        for case let entry as URL in walk {
            // FileManager can enumerate /var through its /private/var spelling.
            let url = entry.standardizedFileURL
            visits += 1
            var st = stat()
            guard visits <= 1024, lstat(url.path, &st) == 0 else { throw bad }
            guard url.path.hasPrefix(root.path + "/") else { throw bad }
            let name = String(url.path.dropFirst(root.path.count + 1))
            let kind = st.st_mode & S_IFMT
            if kind == S_IFDIR {
                // Gallery installs include the repository. Only known top-level
                // development folders are outside the signed-off game tree.
                if packageOnly && [".git", "Tests", "docs", "scripts"].contains(name) {
                    walk.skipDescendants()
                }
                continue
            }
            guard kind == S_IFREG, st.st_nlink == 1, st.st_size <= remaining else { throw bad }
            if url.lastPathComponent == ".DS_Store" { continue }
            if packageOnly && [".gitignore", "README.md", "installer.json"].contains(name) { continue }
            let data = try LocalFile.read(url, limit: remaining)
            remaining -= data.count
            hashes[name] = ReleaseInfo.hash(data)
        }
        guard !failed else { throw bad }
        return hashes
    }

    private static func fingerprint(_ files: [String: String]) -> String {
        let list = files.keys.sorted().map { $0 + "\t" + files[$0]! + "\n" }.joined()
        return ReleaseInfo.hash(Data(list.utf8))
    }

    static func original(_ folder: URL) -> Bool {
        guard let files = try? contents(of: folder) else { return false }
        return [
            "2a0f7599db40e3fcdee7a4464b41895165a6c3c9e30133fbd557578c7842c737", // 4.1.0
            "92cca789d0b7f1aed8858c24d6b5157482ed168594f0f9b7e3729208fb769d7f", // 4.0.1
        ].contains(fingerprint(files))
    }

    public static func reviewed(_ game: Cartridge, resources: URL) -> Bool {
        let root = game.manifest.deletingLastPathComponent()
        guard game.id == CometRelease.id, game.version == CometRelease.bundled.version || game.version == "5.0.0",
            root.deletingLastPathComponent().lastPathComponent == "MyCartridges",
            let files = try? contents(of: root, packageOnly: true)
        else { return false }
        // A console update leaves the installed starter alone. Preserve its save
        // origin only for the complete, previously reviewed 5.0.0 file set.
        if game.version == "5.0.0" {
            return files.count == 105
                && fingerprint(files) == "54b1c88b71d17e4eb1e140253de19d35dc33687d809b256e6eea8e94cf155f42"
        }
        guard let starter = try? CometPackage(resources: resources)
        else { return false }
        return files == starter.files.mapValues(ReleaseInfo.hash)
    }

    /// Limit Remove from Library to the managed starter and official
    /// Gallery installations. A pre-existing personal project stays put.
    public func canRemove(_ game: Cartridge, pin: ShopPin?) -> Bool {
        let folder = game.manifest.deletingLastPathComponent().standardizedFileURL
        guard game.id == CometRelease.id, game.repository?.matches(CometRelease.source) == true,
            folder.deletingLastPathComponent().path == games.path,
            directory(games), directory(folder), configured
        else { return false }
        if folder.path == destination.path {
            return (try? LocalFile.read(marker, limit: 16)) == Data("1\n".utf8)
        }
        return pin?.shopKey == GameGallery.seed.sourceKey
            && folder.lastPathComponent == CometRelease.source.folder
    }

    /// Preserve the complete project, including local edits and Git history.
    /// A hidden sibling is outside discovery, just like game update recovery.
    @discardableResult
    public func remove(_ game: Cartridge, pin: ShopPin? = nil) throws -> URL {
        let current = try Cartridge(at: game.manifest)
        guard current.id == game.id, canRemove(current, pin: pin) else { throw unsafe }
        let source = current.manifest.deletingLastPathComponent().standardizedFileURL
        let archive = try GitHubInstaller.temporary(in: games, prefix: "Game-Recovery")
        let backup = archive.appendingPathComponent(source.lastPathComponent, isDirectory: true)
        guard directory(archive), directory(source),
            renameatx_np(AT_FDCWD, source.path, AT_FDCWD, backup.path, UInt32(RENAME_EXCL)) == 0
        else {
            _ = rmdir(archive.path)
            throw unsafe
        }
        return backup
    }

    private func knownIDs() -> Set<String> {
        var manifests = Library.discover(in: games) + external
        if let standalone { manifests += Library.standaloneGames(in: standalone) }
        return Set(manifests.compactMap { url -> String? in
            guard let xml = try? LocalFile.read(url, limit: 8 * 1024 * 1024) else { return nil }
            return try? ReleaseInfo(kind: .game, data: xml).id
        })
    }

    private func available(_ target: URL) throws -> Bool {
        let names = try fm.contentsOfDirectory(atPath: games.path)
        let key = target.lastPathComponent.lowercased()
        return !names.contains { $0.lowercased() == key } && !present(target)
    }

    private func importLegacy(_ old: URL, copy: Bool, ids: inout Set<String>) throws {
        guard directory(old), !present(old.appendingPathComponent("cartridge.xml")) else { return }
        // FileManager can spell /private/tmp as /tmp in the discovered URLs.
        let parent = old.standardizedFileURL.path
        for entry in Library.discover(in: old) {
            let manifest = entry.standardizedFileURL
            let source = manifest.deletingLastPathComponent()
            guard directory(source), source.deletingLastPathComponent().path == parent,
                manifest.resolvingSymlinksInPath().path == manifest.path,
                let game = try? Cartridge(at: manifest)
            else { continue }
            if game.id == CometRelease.id && Self.original(source) {
                // A signed app or a checked-in copy belongs to the original
                // installation. Only put loose, retired copies in recovery.
                if !copy {
                    let recovery = games.appendingPathComponent(".CometRun-4-\(UUID().uuidString)")
                    try moveOnce(source, to: recovery)
                }
                continue
            }
            let target = games.appendingPathComponent(source.lastPathComponent, isDirectory: true)
            guard !ids.contains(game.id), try available(target) else { continue }
            if copy {
                // Never edit a previous app bundle or clone its link targets.
                guard let original = try? Self.contents(of: source) else { continue }
                let stage = try GitHubInstaller.temporary(in: games, prefix: "Game-Migration")
                defer { try? fm.removeItem(at: stage) }
                let folder = stage.appendingPathComponent("Game", isDirectory: true)
                try fm.copyItem(at: source, to: folder)
                guard try Self.contents(of: folder) == original else { throw unsafe }
                try moveOnce(folder, to: target)
            } else {
                // Rename the whole project, including any independent Git history.
                try moveOnce(source, to: target)
            }
            ids.insert(game.id)
        }
        if !copy { _ = rmdir(old.path) } // Only succeeds for an empty directory.
    }

    /// Run only at installation, never as a side effect of browsing a library.
    /// Retain an independent game and any previous signed application intact.
    @discardableResult
    public func install(offer: CometPackage? = nil, previousResources: URL? = nil) throws -> Bool {
        guard !configured else { return false }
        try createDirectory(games)
        guard !present(games.appendingPathComponent("cartridge.xml")) else { throw unsafe }
        let offline = try CometPackage(resources: resources)
        var ids = knownIDs()
        let old = personal.appendingPathComponent("Cartridges", isDirectory: true)
        try importLegacy(old, copy: present(personal.appendingPathComponent(".git")), ids: &ids)
        if let previousResources {
            try importLegacy(previousResources.appendingPathComponent("Cartridges"), copy: true, ids: &ids)
        }
        var installed = false
        if !ids.contains(CometRelease.id) {
            guard try available(destination) else { throw unsafe }
            func publish(_ package: CometPackage) throws {
                let stage = try GitHubInstaller.temporary(in: games, prefix: "Starter")
                defer { try? fm.removeItem(at: stage) }
                let folder = stage.appendingPathComponent("Game", isDirectory: true)
                try package.write(to: folder)
                guard !configured, try available(destination), !knownIDs().contains(CometRelease.id)
                else { throw unsafe }
                try moveOnce(folder, to: destination)
            }
            if let offer {
                do { try publish(offer) }
                catch { try publish(offline) }
            } else { try publish(offline) }
            installed = true
        }
        if !configured {
            let state = installed ? "1\n" : "retained\n"
            try Data(state.utf8).write(to: marker, options: .withoutOverwriting)
        }
        return installed
    }

    @discardableResult
    public func setup(host: String, online: Bool, previousResources: URL? = nil) async throws -> Bool {
        guard !configured else { return false }
        let lookup = online && !knownIDs().contains(CometRelease.id)
        let offer = lookup ? await CometPackage.latest(host: host) : nil
        return try install(offer: offer, previousResources: previousResources)
    }
}
