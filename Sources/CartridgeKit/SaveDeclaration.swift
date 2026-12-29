import Foundation
import JavaScriptCore

/// Optional extension of XML schema 1. Only the host's bundled validator
/// compiler runs here. A cartridge contributes bounded JSON as data.
public struct SaveDeclaration: Sendable {
    public let model: String
    public let slots: Int
    public let schema: Int
    let path: String
    public let rules: String
    public let migration: String?

    static let limit = 128 * 1024

    static let migrationName = "teleos-save-migration.json"
    static let migrationLimit = 32 * 1024

    /// Optional data in the built runtime. A remote shop card cannot authorize a launch
    /// and has no local folder. Validate the complete, downloaded package separately.
    static func migrationData(in site: URL, shop: ShopResources? = nil, folder: String = ".") throws -> Data? {
        if shop?.isPreview == true { return nil }
        let url = site.appendingPathComponent(migrationName, isDirectory: false)
        let invalid = CartridgeError("Check the local save migration file and its size.")
        guard site.standardizedFileURL.path == site.resolvingSymlinksInPath().path else { throw invalid }
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            if errno == ENOENT { return nil }
            throw invalid
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_size > 0,
            info.st_size <= migrationLimit, try url.resourceValues(forKeys: [.nameKey]).name == migrationName
        else { throw invalid }
        if let shop {
            return try shop.read(folder == "." ? migrationName : folder + "/" + migrationName, limit: migrationLimit)
        }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw invalid }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var opened = stat()
        guard fstat(fd, &opened) == 0, opened.st_dev == info.st_dev, opened.st_ino == info.st_ino,
            let data = try handle.read(upToCount: migrationLimit + 1), data.count == info.st_size
        else { throw invalid }
        return data
    }

    init(node: XMLElement, migration: Data? = nil, read: (String) throws -> Data) throws {
        let invalid = CartridgeError("Check portableSaves and its local validator. Existing saves are protected.")
        let names = node.attributes?.compactMap(\.name) ?? []
        func number(_ key: String, limit: Int) throws -> Int {
            guard let raw = node.attribute(forName: key)?.stringValue,
                let n = Int(raw), String(n) == raw, (1...limit).contains(n)
            else { throw invalid }
            return n
        }
        guard names.count == 5, Set(names) == ["api", "model", "slots", "schema", "validator"],
            node.childCount == 0, node.attribute(forName: "api")?.stringValue == "1",
            let model = node.attribute(forName: "model")?.stringValue, ["independent", "shared"].contains(model),
            let path = node.attribute(forName: "validator")?.stringValue,
            path == path.trimmingCharacters(in: .whitespacesAndNewlines)
        else { throw invalid }
        self.model = model
        self.path = path
        slots = try number("slots", limit: model == "shared" ? 1 : 32)
        schema = try number("schema", limit: Int(Int32.max))
        try LocalFile.validate(path)
        let bytes = try read(path)
        guard !bytes.isEmpty, bytes.count <= Self.limit,
            let rules = String(data: bytes, encoding: .utf8), rules.utf8.elementsEqual(bytes),
            let context = JSContext()
        else { throw invalid }
        if let migration {
            guard migration.count <= Self.migrationLimit, let text = String(data: migration, encoding: .utf8),
                text.utf8.elementsEqual(migration)
            else { throw invalid }
            self.migration = text
        } else { self.migration = nil }
        for name in ["SaveCodec", "SaveLegacy", "SaveValidator"] {
            context.evaluateScript(try Self.program(name))
            guard context.exception == nil else { throw invalid }
        }
        let compiler = context.evaluateScript("""
            (text, sources, slots) => {
                const validator = saveValidator(saveCodec(null))
                validator.compile(text)
                if (sources !== null) validator.migration(sources,slots)
                return true
            }
            """)
        let args: [Any] = [rules, self.migration ?? NSNull() as Any, slots]
        guard compiler?.call(withArguments: args)?.toBool() == true, context.exception == nil else {
            throw invalid
        }
        self.rules = rules
    }

    static func program(_ name: String) throws -> String {
        let root: URL
        if Bundle.main.bundleURL.pathExtension == "app", let url = Bundle.main.resourceURL {
            root = url
        } else {
            #if DEBUG
            let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
            #else
            // The SwiftPM release tool lives in .build/<platform>/release.
            guard let tool = Bundle.main.executableURL?.resolvingSymlinksInPath() else {
                throw CartridgeError("Missing host resources.")
            }
            let build = tool.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            guard build.lastPathComponent == ".build" else { throw CartridgeError("Missing host resources.") }
            let project = build.deletingLastPathComponent()
            #endif
            root = project.appendingPathComponent("Resources")
        }
        return try String(contentsOf: root.appendingPathComponent(name + ".js"), encoding: .utf8)
    }
}
