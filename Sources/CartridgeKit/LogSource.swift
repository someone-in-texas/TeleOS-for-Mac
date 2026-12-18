import Foundation

/// Optional development files. A reader can show today's exact source HTML
/// and public images even when the game's distribution was built earlier.
/// Only the ephemeral log scheme handler gets these extra file mappings.
public struct LogSource: Sendable {
    public let html: String
    public let assets: String?
    private let imports: [String: String]

    init(node: XMLElement) throws {
        guard let html = node.value("html"),
            ["htm", "html"].contains((html as NSString).pathExtension.lowercased())
        else {
            throw CartridgeError("A developer log source needs a local HTML path.")
        }
        try LocalFile.validate(html)
        self.html = html
        assets = node.value("assets")
        if let assets {
            try LocalFile.validate(assets)
        }
        var bindings = [String: String]()
        for item in node.elements(forName: "import") {
            guard let path = item.value("path"), let bundle = item.value("bundle"), bindings[path] == nil,
                ["js", "mjs", "css"].contains((bundle as NSString).pathExtension),
                bundle.filter({ $0 == "*" }).count <= 1,
                !(bundle as NSString).deletingLastPathComponent.contains("*")
            else {
                throw CartridgeError("Map each log import to one local JavaScript or CSS bundle.")
            }
            try LocalFile.validate(path)
            try LocalFile.validate(bundle)
            bindings[path] = bundle
        }
        imports = bindings
    }

    /// A build may change content hashes between visits. Resolve on every
    /// top-level load. If source files aren't available, use the built log.
    public func resolve(in game: Cartridge) throws -> LogFiles {
        let root = game.manifest.deletingLastPathComponent()
        _ = try LocalFile.resolve(html, under: root)
        let publicRoot = try assets.map { try LocalFile.resolve($0, under: root, folder: true) }
        var aliases = [String: String]()
        for (path, pattern) in imports {
            let target = try bundle(pattern, in: game.site)
            _ = try LocalFile.resolve(target, under: game.site)
            aliases[path] = target
        }
        return LogFiles(source: html, root: root, assets: publicRoot, imports: aliases)
    }

    private func bundle(_ pattern: String, in site: URL) throws -> String {
        guard pattern.contains("*") else { return pattern }
        let parent = (pattern as NSString).deletingLastPathComponent
        let folder = parent.isEmpty ? site : try LocalFile.resolve(parent, under: site, folder: true)
        let parts = (pattern as NSString).lastPathComponent.components(separatedBy: "*")
        let matches = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter {
            $0.hasPrefix(parts[0]) && $0.hasSuffix(parts[1]) && !$0.hasPrefix(".")
        }
        guard matches.count == 1, let file = matches.first else {
            throw CartridgeError("The log import must match exactly one bundle.")
        }
        return parent.isEmpty ? file : parent + "/" + file
    }
}

public struct LogFiles: Sendable {
    let source: String
    let root: URL
    let assets: URL?
    let imports: [String: String]

    func file(_ path: String, in game: Cartridge) throws -> URL {
        guard root == game.manifest.deletingLastPathComponent() else { throw URLError(.badURL) }
        if path == game.developerLog { return try LocalFile.resolve(source, under: root) }
        if let assets, let file = try? LocalFile.resolve(path, under: assets) { return file }
        return try LocalFile.resolve(path, under: game.site)
    }

    // Retain the real bundle's URL as the base for its own relative imports.
    // Never pass TypeScript through to WebKit, execute tools, or edit the log.
    func redirect(_ path: String) -> Asset? {
        guard let target = imports[path] else { return nil }
        var components = URLComponents()
        components.path = "/" + target
        let url = components.percentEncodedPath
        let css = target.hasSuffix(".css")
        let content = css ? "@import url(\"\(url)\");" : "import \"\(url)\";"
        let data = Data(content.utf8)
        return Asset(
            status: 200,
            headers: [
                "Content-Type": css ? "text/css" : "text/javascript",
                "Content-Length": String(data.count), "Cache-Control": "no-store",
                "Access-Control-Allow-Origin": "*", "X-Content-Type-Options": "nosniff",
            ], data: data)
    }
}
