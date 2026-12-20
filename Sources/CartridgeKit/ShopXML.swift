import Foundation

/// Check size in the file reader and syntax here, before the normal Foundation
/// document readers. XMLDocument alone can return a repaired, partial tree.
final class ShopXML: NSObject, XMLParserDelegate {
    private var depth = 0
    private var nodes = 0
    private var unsupported = false

    static func check(_ bytes: Data) throws {
        guard var text = String(data: bytes, encoding: .utf8), !text.contains("\0"),
            !text.contains("<!DOCTYPE"), !text.contains("<!ENTITY"), !text.contains("<![CDATA[")
        else { throw CartridgeError("Use UTF-8 XML without DTDs, entity declarations or CDATA.") }
        if text.hasPrefix("\u{feff}") { text.removeFirst() }
        if text.hasPrefix("<?xml") {
            let header =
                #"^<\?xml\s+version\s*=\s*["']1\.0["'](?:\s+encoding\s*=\s*["'](?i:utf-8)["'])?(?:\s+standalone\s*=\s*["'](?:yes|no)["'])?\s*\?>"#
            guard let range = text.prefix(256).range(of: header, options: .regularExpression) else {
                throw CartridgeError("Use an XML 1.0 declaration with UTF-8 encoding.")
            }
            text.removeSubrange(range)
        }
        guard !text.contains("<?") else { throw CartridgeError("Remove XML processing instructions.") }
        let reader = XMLParser(data: bytes)
        reader.shouldResolveExternalEntities = false
        reader.externalEntityResolvingPolicy = .never
        let limits = ShopXML()
        reader.delegate = limits
        let finished = reader.parse()
        if limits.unsupported {
            throw CartridgeError("Use unqualified XML with up to 4,096 elements and comments and 16 levels.")
        }
        guard finished, reader.parserError == nil, limits.depth == 0, limits.nodes > 0 else {
            throw CartridgeError("Malformed XML near line \(reader.lineNumber).")
        }
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
        qualifiedName qName: String?, attributes: [String: String]
    ) {
        depth += 1
        nodes += 1
        guard depth <= 16, nodes <= 4096, attributes.count <= 32,
            !elementName.contains(":"), elementName.utf8.count <= 64,
            attributes.keys.allSatisfy({ $0 != "xmlns" && !$0.contains(":") && $0.utf8.count <= 64 })
        else {
            unsupported = true
            parser.abortParsing()
            return
        }
    }

    func parser(_ parser: XMLParser, foundComment comment: String) {
        nodes += 1
        if nodes > 4096 {
            unsupported = true
            parser.abortParsing()
        }
    }

    func parser(
        _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?
    ) {
        depth -= 1
    }

    static func display(_ value: String, field: String, limit: Int) throws -> String {
        guard !value.isEmpty, value.count <= limit, value.utf8.count <= limit * 4,
            value.unicodeScalars.allSatisfy({
                !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0)
                    && !$0.properties.isBidiControl
            })
        else { throw CartridgeError("Use one line of plain text up to \(limit) characters for \(field).") }
        return value
    }
}

extension XMLElement {
    func shopText(_ field: String, limit: Int, trim: Bool = true) throws -> String? {
        guard let item = try single(field) else { return nil }
        guard (item.attributes ?? []).isEmpty, (item.children ?? []).allSatisfy({ $0.kind == .text }) else {
            throw CartridgeError("Use only plain text in <\(field)>.")
        }
        let raw = item.stringValue ?? ""
        let text = trim ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : raw
        return try ShopXML.display(text, field: "<\(field)>", limit: limit)
    }

    func requiredShopText(_ field: String, limit: Int) throws -> String {
        guard let value = try shopText(field, limit: limit) else { throw CartridgeError("Add <\(field)>.") }
        return value
    }
}
