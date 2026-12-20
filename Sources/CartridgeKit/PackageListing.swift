import Foundation

/// Optional details supplied by the package author. Parsing only checks the
/// references. A shop validates the media in the package snapshot separately,
/// so an XML-only controller import never needs to install artwork.
public struct PackageListing: Equatable, Sendable {
    public struct Screenshot: Equatable, Sendable {
        public let src: String
        public let caption: String
    }

    public struct Detail: Equatable, Sendable {
        public let name: String
        public let value: String
    }

    public let icon: String?
    public let screenshots: [Screenshot]
    public let minimumAge: Int?
    public let requirements: [String]
    public let details: [Detail]
    public let developer: String?
    public let summary: String?

    init?(package root: XMLElement) throws {
        guard !(root.attributes ?? []).contains(where: { $0.localName == "shopListing" }),
            !(root.children ?? []).contains(where: { $0.localName == "shopListing" && $0.name != "shopListing" })
        else { throw CartridgeError("Use an unqualified <shopListing> element inside the package.") }
        guard let listing = try root.single("shopListing") else { return nil }
        guard listing.uri == nil, (listing.namespaces ?? []).isEmpty, (listing.attributes ?? []).isEmpty else {
            throw CartridgeError("Use <shopListing> without attributes or namespaces.")
        }
        var attributes = [
            "icon": ["src"], "screenshot": ["src", "caption"], "minimumAge": [], "requirement": [],
            "detail": ["name"],
        ]
        if root.name == "controller" {
            attributes["developer"] = []
            attributes["description"] = []
        }
        var fields = [String: [XMLElement]]()
        for node in listing.children ?? [] {
            if node.kind == .text, (node.stringValue ?? "").utf8.allSatisfy({ [9, 10, 13, 32].contains($0) }) {
                continue
            }
            guard let field = node as? XMLElement, let name = field.name, let keys = attributes[name],
                field.uri == nil, (field.namespaces ?? []).isEmpty
            else { throw CartridgeError("Unexpected content inside <shopListing>.") }
            let actual = (field.attributes ?? []).map { $0.name ?? "" }
            let image = name == "icon" || name == "screenshot"
            guard actual.count == keys.count, keys.allSatisfy(actual.contains),
                (field.children ?? []).allSatisfy({ !image && $0.kind == .text })
            else { throw CartridgeError("Check the attributes and content of <\(name)> in <shopListing>.") }
            let limit = ["screenshot", "requirement", "detail"].contains(name) ? 8 : 1
            guard fields[name, default: []].count < limit else {
                throw CartridgeError("Use at most \(limit) <\(name)> in <shopListing>.")
            }
            fields[name, default: []].append(field)
        }
        guard !fields.isEmpty else { throw CartridgeError("Add details to <shopListing> or omit it.") }

        func image(_ field: XMLElement) throws -> String {
            let path = field.attribute(forName: "src")?.stringValue ?? ""
            try ShopResources.validate(path)
            _ = try ShopResources.imageType(path)
            return path
        }

        func text(_ field: XMLElement, key: String? = nil, limit: Int = 160) throws -> String {
            let node = key.flatMap { field.attribute(forName: $0) } ?? field
            let raw = node.stringValue ?? ""
            let value = raw.trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, raw.utf8.count <= limit * 4, value.count <= limit,
                raw.unicodeScalars.allSatisfy({
                    !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0)
                        && !$0.properties.isBidiControl
                })
            else {
                throw CartridgeError(
                    "Use one line of plain text up to \(limit) characters for \(key ?? field.name ?? "this field") in <shopListing>."
                )
            }
            return value
        }

        icon = try fields["icon"]?.first.map(image)
        screenshots = try (fields["screenshot"] ?? []).map {
            try Screenshot(src: image($0), caption: text($0, key: "caption"))
        }
        guard Set(screenshots.map { $0.src.lowercased() }).count == screenshots.count else {
            throw CartridgeError("Use a different image path for each screenshot.")
        }
        minimumAge = try fields["minimumAge"]?.first.map {
            guard let raw = $0.stringValue, raw.utf8.count <= 2, let age = Int(raw),
                (0...99).contains(age), String(age) == raw
            else {
                throw CartridgeError("Use a whole number from 0 to 99 without leading zeros for <minimumAge>.")
            }
            return age
        }
        requirements = try (fields["requirement"] ?? []).map { try text($0) }
        details = try (fields["detail"] ?? []).map {
            try Detail(name: text($0, key: "name", limit: 48), value: text($0))
        }
        developer = try fields["developer"]?.first.map { try text($0, limit: 100) }
        summary = try fields["description"]?.first.map { try text($0, limit: 480) }
    }
}
