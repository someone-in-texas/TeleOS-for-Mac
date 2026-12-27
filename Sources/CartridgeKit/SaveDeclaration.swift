import Foundation
import JavaScriptCore

/// Optional extension of XML schema 1. Only the host's bundled validator
/// compiler runs here. A cartridge contributes bounded JSON as data.
public struct SaveDeclaration: Sendable {
    public let model: String
    public let slots: Int
    public let schema: Int
    public let rules: String

    static let limit = 128 * 1024

    init(node: XMLElement, read: (String) throws -> Data) throws {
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
        slots = try number("slots", limit: model == "shared" ? 1 : 32)
        schema = try number("schema", limit: Int(Int32.max))
        try LocalFile.validate(path)
        let bytes = try read(path)
        guard !bytes.isEmpty, bytes.count <= Self.limit,
            let rules = String(data: bytes, encoding: .utf8), rules.utf8.elementsEqual(bytes),
            let context = JSContext()
        else { throw invalid }
        for name in ["SaveCodec", "SaveValidator"] {
            context.evaluateScript(try Self.program(name))
            guard context.exception == nil else { throw invalid }
        }
        let compiler = context.evaluateScript("(text) => { saveValidator(saveCodec(null)).compile(text); return true }")
        guard compiler?.call(withArguments: [rules])?.toBool() == true, context.exception == nil else {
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
