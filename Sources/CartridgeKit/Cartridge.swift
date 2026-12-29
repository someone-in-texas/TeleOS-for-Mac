import CryptoKit
import Foundation
import ImageIO

public struct CartridgeError: LocalizedError, Equatable {
    public let errorDescription: String?
    public init(_ description: String) { errorDescription = description }
}

/// Cartridge paths are ordinary, unescaped, relative POSIX paths. Resolve links
/// before checking the boundary, including the boundary of a nested site root.
public enum LocalFile {
    static func validate(_ path: String, folder: Bool = false) throws {
        guard !path.isEmpty, !path.contains("\0"), !path.contains("\\"),
            path == "." && folder
                || path.split(separator: "/", omittingEmptySubsequences: false)
                    .allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.lowercased() != ".git" })
        else {
            throw CartridgeError("Use a relative path inside the cartridge.")
        }
    }

    public static func resolve(_ path: String, under root: URL, folder: Bool = false) throws -> URL {
        try validate(path, folder: folder)
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        guard root.isFileURL, base.path == root.standardizedFileURL.path else {
            throw CartridgeError("The cartridge folder changed. Refresh the library.")
        }
        let file = base.appendingPathComponent(path, isDirectory: folder)
            .standardizedFileURL.resolvingSymlinksInPath()
        guard file.path == base.path || file.path.hasPrefix(base.path + "/"),
            !file.pathComponents.contains(where: { $0.lowercased() == ".git" })
        else {
            throw CartridgeError("A link points outside the cartridge.")
        }
        let keys = try? file.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
        guard (folder ? keys?.isDirectory : keys?.isRegularFile) == true,
            FileManager.default.isReadableFile(atPath: file.path)
        else {
            throw CartridgeError("Couldn’t read “\(path)”. Check that the game is built and available.")
        }
        return file
    }

    static func read(_ url: URL, limit: Int) throws -> Data {
        let properties = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard properties.isRegularFile == true, let length = properties.fileSize, length <= limit else {
            throw CartridgeError("“\(url.lastPathComponent)” must be a file of at most \(limit / 1_048_576) MiB.")
        }
        let data = try Data(contentsOf: url)
        guard data.count <= limit else { throw CartridgeError("This file is too large.") }
        return data
    }
}

public struct Cartridge: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let developer: String?
    public let repository: GitHubSource?
    public let version: String?
    public let minimumTeleOSVersion: String?
    public let updatePolicy: UpdatePolicy?
    public let shopListing: PackageListing?
    public let genre: String?
    public let updated: String?
    public let summary: String?
    public let controls: String?
    public let players: ClosedRange<Int>
    public let icon: Data?
    public let manifest: URL
    private let manifestDigest: SHA256.Digest
    public let site: URL
    public let entry: String
    let entryDigest: String?
    public let developerLog: String?
    public let portableSaves: SaveDeclaration?
    public let logSource: LogSource?
    public let viewportWidth: Int?
    public let managed: Bool
    public let allowHTTPS: Bool
    public let controllerPanel: String?
    public let windowedOnly: String?
    public let rawHoripad: Bool
    public static let scheme = "teleos"

    public var startURL: URL { url(for: entry) }
    public var logURL: URL? { developerLog.map(url(for:)) }

    private func url(for path: String) -> URL {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = id
        parts.path = "/" + path
        // Both components were validated when decoding the manifest.
        return parts.url!
    }

    public var playerLabel: String {
        let lo = players.lowerBound
        let hi = players.upperBound
        if lo != hi { return "\(lo)–\(hi) players" }
        return lo == 1 ? "1 player" : "\(lo) players"
    }

    static func validIdentifier(_ identifier: String) -> Bool {
        identifier.count <= 120
            && identifier.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                $0.range(of: #"^[a-z][a-z0-9-]{0,61}[a-z0-9]?$"#, options: .regularExpression) != nil
                    && !$0.hasSuffix("-")
            })
    }

    public init(at url: URL) throws {
        let file = url.standardizedFileURL.resolvingSymlinksInPath()
        guard file.isFileURL, file.lastPathComponent == "cartridge.xml" else {
            throw CartridgeError("Choose a file named cartridge.xml or its folder.")
        }
        let bytes = try LocalFile.read(file, limit: 8 * 1_048_576)
        try self.init(file: file, bytes: bytes, shop: nil)
    }

    /// Validate an author's cartridge without reopening the XML or following
    /// links to the entry, log or cover. Shop validation never launches a game.
    init(snapshot: Data, in folder: ShopResources) throws {
        try self.init(file: folder.root.appendingPathComponent("cartridge.xml"), bytes: snapshot, shop: folder)
    }

    /// Check the same manifest, migration file, entry and validator after an adoption
    /// prompt. Never follow replacement links or use a new declaration here.
    public func saveInputsMatch() -> Bool {
        guard let declaration = portableSaves,
            manifest.standardizedFileURL == manifest.resolvingSymlinksInPath(),
            let xml = try? LocalFile.read(manifest, limit: 8 * 1_048_576),
            SHA256.hash(data: xml) == manifestDigest,
            let file = try? LocalFile.resolve(declaration.path, under: site),
            file.path == site.appendingPathComponent(declaration.path).standardizedFileURL.path,
            let data = try? LocalFile.read(file, limit: SaveDeclaration.limit),
            data.elementsEqual(declaration.rules.utf8)
        else { return false }
        do {
            let current = try SaveDeclaration.migrationData(in: site)
            guard current == declaration.migration.map({ Data($0.utf8) }) else { return false }
        } catch { return false }
        guard let entryDigest else { return true }
        guard let page = try? LocalFile.resolve(entry, under: site),
            let contents = try? LocalFile.read(page, limit: 2 * 1_048_576)
        else { return false }
        return Data(SHA256.hash(data: contents)).base64EncodedString() == entryDigest
    }

    private init(file: URL, bytes: Data, shop: ShopResources?) throws {
        manifestDigest = SHA256.hash(data: bytes)
        guard let xml = String(data: bytes, encoding: .utf8),
            !xml.contains("\0"), !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY")
        else {
            throw CartridgeError("Use UTF-8 XML without a DTD or entity declarations.")
        }
        let document = try XMLDocument(xmlString: xml, options: [.nodeLoadExternalEntitiesNever])
        guard let root = document.rootElement(), root.name == "cartridge",
            root.value("schema") == "1"
        else { throw CartridgeError("Expected a schema 1 cartridge.") }
        guard let identifier = root.value("id"), Self.validIdentifier(identifier)
        else { throw CartridgeError("Use a lowercase, stable cartridge ID, such as studio.game.") }

        func one(_ name: String) throws -> XMLElement? {
            let nodes = root.elements(forName: name)
            guard nodes.count <= 1 else { throw CartridgeError("Duplicate <\(name)> in cartridge.xml.") }
            return nodes.first
        }
        func text(_ name: String, limit: Int = 100) throws -> String? {
            guard let value = try one(name)?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                !value.isEmpty
            else { return nil }
            guard value.count <= limit else { throw CartridgeError("<\(name)> exceeds \(limit) characters.") }
            return value
        }
        guard let name = try text("title", limit: 80) else { throw CartridgeError("Add a game title.") }
        repository = try root.repositorySource()
        guard let runtime = try one("runtime"), runtime.value("type") == "web" else {
            throw CartridgeError("A web runtime is required.")
        }
        let directory = file.deletingLastPathComponent()
        let path = runtime.filePath("root", shop: shop) ?? "."
        let gameRoot: URL
        if let shop {
            gameRoot = try shop.webAsset(root: path)
        } else {
            gameRoot = try LocalFile.resolve(path, under: directory, folder: true)
        }
        func asset(_ name: String) throws -> URL {
            if let shop { return try shop.webAsset(root: path, name: name) }
            return try LocalFile.resolve(name, under: gameRoot)
        }
        let start = runtime.filePath("entry", shop: shop) ?? "index.html"
        guard ["html", "htm"].contains((start as NSString).pathExtension.lowercased()) else {
            throw CartridgeError("The game entry must be an HTML file.")
        }
        let page = try asset(start)
        let migration = try SaveDeclaration.migrationData(in: gameRoot, shop: shop, folder: path)
        let saves = try one("portableSaves")
        guard saves != nil || migration == nil else {
            throw CartridgeError("A save migration file requires portableSaves.")
        }
        portableSaves = try saves.map { node in
            try SaveDeclaration(node: node, migration: migration) { name in
                if let shop {
                    let relative = path == "." ? name : path + "/" + name
                    return try shop.read(relative, limit: SaveDeclaration.limit)
                }
                let file = try asset(name)
                guard file.path == gameRoot.appendingPathComponent(name).standardizedFileURL.path else {
                    throw CartridgeError("Use a direct local save validator.")
                }
                return try LocalFile.read(file, limit: SaveDeclaration.limit)
            }
        }
        // Rebuilt web games often reference hashed bundles from the entry page.
        // Keep this bounded and capture the exact launch revision before playing.
        entryDigest =
            shop == nil
            ? (try? LocalFile.read(page, limit: 2 * 1_048_576)).map {
                Data(SHA256.hash(data: $0)).base64EncodedString()
            } : nil
        if let log = try one("developerLog") {
            guard let path = log.filePath("src", shop: shop), path != start,
                ["html", "htm"].contains((path as NSString).pathExtension.lowercased())
            else {
                throw CartridgeError("developerLog needs a local HTML src separate from the game.")
            }
            _ = try asset(path)
            developerLog = path
            let sources = log.elements(forName: "source")
            guard sources.count <= 1 else { throw CartridgeError("Choose a single log source.") }
            logSource = try sources.first.map { try LogSource(node: $0) }
        } else {
            developerLog = nil
            logSource = nil
        }
        let suspension = runtime.value("suspension") ?? "managed"
        guard ["managed", "cooperative"].contains(suspension) else {
            throw CartridgeError("Unknown suspension mode.")
        }
        if let width = runtime.value("viewportWidth") {
            guard let n = Int(width), (640...3840).contains(n) else {
                throw CartridgeError("viewportWidth must be between 640 and 3840.")
            }
            viewportWidth = n
        } else {
            viewportWidth = nil
        }

        let input = try one("input")
        let profile = input?.value("gamepads") ?? "standard"
        guard ["standard", "horipad-native"].contains(profile) else {
            throw CartridgeError("Unknown gamepad format.")
        }
        let count = try one("players")
        guard let low = Int(count?.value("min") ?? "1"),
            let high = Int(count?.value("max") ?? "1"),
            (1...4).contains(low), (low...4).contains(high)
        else {
            throw CartridgeError("Choose a player range from 1 through 4.")
        }
        if let updated = try text("updated") {
            let date = DateFormatter()
            date.locale = Locale(identifier: "en_US_POSIX")
            date.timeZone = TimeZone(secondsFromGMT: 0)
            date.dateFormat = "yyyy-MM-dd"
            guard let day = date.date(from: updated), date.string(from: day) == updated else {
                throw CartridgeError("Use a real calendar date in YYYY-MM-DD format.")
            }
            self.updated = updated
        } else {
            updated = nil
        }

        id = identifier
        title = name
        developer = try text("developer")
        version = try text("version", limit: 32)
        minimumTeleOSVersion = try root.minimumTeleOSRequirement()
        updatePolicy = try root.packageUpdatePolicy(version: version)
        shopListing = try PackageListing(package: root)
        genre = try text("genre", limit: 40)
        summary = try text("description", limit: 480)
        controls = try text("controls", limit: 360)
        players = low...high
        let art = try one("icon")
        if shop?.isPreview == true, shopListing?.icon != nil, art?.attribute(forName: "src") != nil {
            // A remote shelf only downloads the author-selected listing
            // image. The ordinary cover was checked in the Git tree.
            icon = nil
        } else {
            icon = try Self.icon(art, at: directory, shop: shop)
        }
        manifest = file
        site = gameRoot
        entry = start
        let network = runtime.value("network") ?? "offline"
        guard ["offline", "https"].contains(network) else { throw CartridgeError("Unknown network policy.") }
        allowHTTPS = network == "https"
        managed = suspension == "managed"
        controllerPanel = input?.value("controllerPanel")
        windowedOnly = input?.value("windowedOnly")
        rawHoripad = profile == "horipad-native"
    }

    static func previewIcon(_ node: XMLElement, in files: ShopResources) throws -> Data? {
        try icon(node, at: files.root, shop: files)
    }

    private static func icon(_ node: XMLElement?, at directory: URL, shop: ShopResources?) throws -> Data? {
        guard let node else { return nil }
        let bytes: Data
        let limit = 5 * 1_048_576
        if let path = node.filePath("src", shop: shop), node.value("encoding") == nil {
            if let shop { return try shop.image(path) }
            let file = try LocalFile.resolve(path, under: directory)
            bytes = try LocalFile.read(file, limit: limit)
        } else if node.value("encoding") == "base64", node.value("src") == nil,
            let encoded = node.stringValue,
            let data = Data(
                base64Encoded: String(
                    encoded.unicodeScalars.filter {
                        !CharacterSet.whitespacesAndNewlines.contains($0)
                    }))
        {
            bytes = data
        } else {
            throw CartridgeError("The icon needs a local src or valid base64 data.")
        }
        if let shop {
            let pixels = try ShopResources.validateImage(bytes)
            try shop.budget.charge(bytes: bytes.count, pixels: pixels)
            return bytes
        }
        guard bytes.count <= limit,
            let source = CGImageSourceCreateWithData(bytes as CFData, nil),
            let type = CGImageSourceGetType(source) as String?,
            ["public.png", "public.jpeg", "org.webmproject.webp"].contains(type),
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = info[kCGImagePropertyPixelWidth] as? Int,
            let height = info[kCGImagePropertyPixelHeight] as? Int,
            (1...4096).contains(width), (1...4096).contains(height)
        else {
            throw CartridgeError("Choose a valid PNG, JPEG or WebP icon up to 4096 px and 5 MiB.")
        }
        return bytes
    }
}

extension XMLElement {
    func value(_ key: String) -> String? {
        attribute(forName: key)?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Keep the existing reader's whitespace handling for installed games.
    /// A shop author must supply the exact relative path in the snapshot.
    fileprivate func filePath(_ key: String, shop: ShopResources?) -> String? {
        shop == nil ? value(key) : attribute(forName: key)?.stringValue
    }
}

/// Home leads with unplayed games in discovery order, followed by recents.
public struct Library {
    public let games: [Cartridge]
    public let issues: [String]
    public let duplicateIDs: Set<String>

    public init(manifests: [URL], lastPlayed: [String: Date]) {
        var seen = Set<URL>()
        var identities = Set<String>()
        var duplicates = Set<String>()
        var found: [Cartridge] = []
        var problems: [String] = []
        for file in manifests {
            guard seen.insert(file.standardizedFileURL.resolvingSymlinksInPath()).inserted else { continue }
            do {
                let game = try Cartridge(at: file)
                guard identities.insert(game.id).inserted else {
                    duplicates.insert(game.id)
                    throw CartridgeError("Another cartridge already uses the ID \(game.id).")
                }
                found.append(game)
            } catch {
                problems.append(
                    "\(file.deletingLastPathComponent().lastPathComponent) — \(error.localizedDescription)")
            }
        }
        games = Self.ordered(found, lastPlayed: lastPlayed)
        duplicateIDs = duplicates
        issues = problems
    }

    /// A missing date means the game has never been played. Stable sorting
    /// preserves discovery order within that group and for equal timestamps.
    public static func ordered(
        _ games: [Cartridge], lastPlayed: [String: Date], unplayedFirst: Bool = true
    ) -> [Cartridge] {
        games.sorted { left, right in
            switch (lastPlayed[left.id], lastPlayed[right.id]) {
            case (nil, nil): return false
            case (nil, _): return unplayedFirst
            case (_, nil): return !unplayedFirst
            case (let a?, let b?): return a > b
            }
        }
    }

    // Home also accepts standalone games directly in ~/Games/TeleOS.
    // Keep those IDs reserved during first installation, even with a linked checkout.
    public static func standaloneGames(in directory: URL) -> [URL] {
        discover(in: directory, excluding: ["myshops"])
    }

    public static func discover(in directory: URL, excluding reserved: Set<String> = []) -> [URL] {
        let fm = FileManager.default
        let direct = directory.appendingPathComponent("cartridge.xml")
        if fm.fileExists(atPath: direct.path) { return [direct] }
        let folders =
            (try? fm.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles])) ?? []
        return folders.sorted { $0.path < $1.path }.compactMap {
            guard !reserved.contains($0.lastPathComponent.lowercased()) else { return nil }
            let file = $0.appendingPathComponent("cartridge.xml")
            return fm.fileExists(atPath: file.path) ? file : nil
        }
    }
}
