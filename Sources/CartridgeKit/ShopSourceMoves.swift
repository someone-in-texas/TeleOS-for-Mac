import Foundation

/// The declaration is untrusted publisher data, even when the shop is trusted.
/// Host review code separately checks the GitHub identities, history and pins.
public enum ShopSourceError: LocalizedError {
    case invalid, history, evidence, pending, stale, ineligible

    public var errorDescription: String? {
        switch self {
        case .invalid: return "Ask the shop to correct TeleOS-Source-Moves.xml, then refresh."
        case .history:
            return
                "This shop changed a source without a matching forward declaration. Ask the publisher to keep its source history."
        case .evidence:
            return
                "The old listing needs verification. Reconnect and refresh the original shop. Keep the subscription and installed game."
        case .pending: return "Source change pending. Choose Review New Source in Discover."
        case .stale: return "The shop, game or permissions changed. Start a fresh review in Discover."
        case .ineligible:
            return "Keep this installation on its original channel. Check its receipt and local files."
        }
    }
}

public struct ShopEndpoint: Equatable, Sendable {
    public let source: GitHubSource
    public let identity: ShopIdentity
    public let subdirectory: String?
    var key: String { source.url.lowercased() + (subdirectory.map { "/" + $0 } ?? "") }
    public var entryID: String { "game/" + key }

    init(_ xml: XMLElement) throws {
        try xml.check(["url", "owner", "repository", "subdirectory"])
        func raw(_ name: String) -> String? { xml.attribute(forName: name)?.stringValue }
        guard let address = raw("url"), let parsed = try? GitHubSource(address), parsed.url == address,
            let owner = Int64(raw("owner") ?? ""), owner > 0, String(owner) == raw("owner"),
            let repository = Int64(raw("repository") ?? ""), repository > 0, String(repository) == raw("repository")
        else { throw ShopSourceError.invalid }
        source = parsed
        identity = ShopIdentity(owner: owner, repository: repository)
        subdirectory = raw("subdirectory")
        if let path = subdirectory {
            try ShopResources.validate(path)
            guard path.utf8.elementsEqual(path.precomposedStringWithCanonicalMapping.utf8),
                ShopSourceMoves.plain(path)
            else { throw ShopSourceError.invalid }
        }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.key.utf8.elementsEqual(rhs.key.utf8) && lhs.identity == rhs.identity
    }

    func matches(_ record: ShopCatalog.SourceRecord, id: String) -> Bool {
        guard record.kind == .game, record.id == id, record.pin != nil,
            record.identity != nil || record.review != nil,
            record.identity == nil || record.identity == identity
        else { return false }
        if let review = record.review {
            return review.ownerID == identity.owner && review.repositoryID == identity.repository
                && review.revision.source.matches(source) && review.revision.commit == record.pin
        }
        return true
    }
}

public struct ShopSourceStep: Equatable, Sendable {
    public let from: ShopEndpoint
    public let to: ShopEndpoint
    public let reason: String?
}

/// Retain these bytes beside the subscription, independent of the evictable snapshot.
/// A saved route must be an exact prefix of the next route for that game.
struct ShopSourceMoves: Sendable {
    static let filename = "TeleOS-Source-Moves.xml"
    static let limit = 65_536
    let bytes: Data
    let paths: [String: [ShopSourceStep]]

    static func plain(_ value: String) -> Bool {
        !value.isEmpty && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
            && value.unicodeScalars.allSatisfy {
                ![.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
            }
    }

    static func read(_ files: ShopResources, shop: String, entries: [ShopEntry]) throws -> Self? {
        let candidates = try FileManager.default.contentsOfDirectory(atPath: files.root.path).filter {
            $0.lowercased() == filename.lowercased()
        }
        guard !candidates.isEmpty else { return nil }
        guard candidates == [filename] else { throw ShopSourceError.invalid }
        return try Self(files.read(filename, limit: limit), shop: shop, entries: entries)
    }

    // Foundation's whitespace set also accepts separators such as U+200B.
    // Keep the companion grammar independent of that platform-specific set.
    private static func checkContent(_ element: XMLElement) throws {
        guard (element.namespaces ?? []).isEmpty else { throw ShopSourceError.invalid }
        for child in element.children ?? [] {
            if let nested = child as? XMLElement {
                try checkContent(nested)
            } else if element.name != "reason",
                !(child.stringValue ?? "").utf8.allSatisfy({ [9, 10, 13, 32].contains($0) })
            {
                throw ShopSourceError.invalid
            }
        }
    }

    init(_ bytes: Data, shop: String, entries: [ShopEntry] = []) throws {
        self.bytes = bytes
        do {
            // A byte order mark is legal once at the start of the file.
            // XMLDocument may silently discard it at a text-node boundary.
            let marker = Data([0xef, 0xbb, 0xbf])
            guard (1...Self.limit).contains(bytes.count), let text = String(data: bytes, encoding: .utf8),
                !text.contains("<!"), bytes.dropFirst(bytes.starts(with: marker) ? 3 : 0).range(of: marker) == nil,
                text.range(of: #"&#(?:x0*[fF][eE][fF][fF]|0*65279);"#, options: .regularExpression) == nil
            else { throw ShopSourceError.invalid }
            try ShopXML.check(bytes)
            let document = try XMLDocument(
                data: bytes, options: [.nodeLoadExternalEntitiesNever, .nodePreserveWhitespace])
            guard let root = document.rootElement(), root.name == "sourceMoves",
                root.attribute(forName: "format")?.stringValue == "1",
                root.attribute(forName: "shop")?.stringValue == shop,
                shop.contains("."), Cartridge.validIdentifier(shop)
            else { throw ShopSourceError.invalid }
            try Self.checkContent(root)
            try root.check(["format", "shop"], children: ["move"])
            let nodes = root.elements(forName: "move")
            guard (1...128).contains(nodes.count) else { throw ShopSourceError.invalid }
            var names = [String: ShopIdentity]()
            var repositories = [Int64: String]()
            var owners = [String: Int64]()
            var people = [Int64: String]()
            var claimed = [String: String]()
            var paths = [String: [ShopSourceStep]]()
            func bind(_ point: ShopEndpoint, to id: String) throws {
                let name = point.source.url.lowercased()
                let identity = point.identity
                let login = String(point.source.slug.split(separator: "/")[0]).lowercased()
                guard names[name, default: identity] == identity,
                    repositories[identity.repository, default: name] == name,
                    owners[login, default: identity.owner] == identity.owner,
                    people[identity.owner, default: login] == login,
                    claimed[point.key, default: id] == id
                else { throw ShopSourceError.invalid }
                names[name] = identity
                repositories[identity.repository] = name
                owners[login] = identity.owner
                people[identity.owner] = login
                claimed[point.key] = id
            }
            for node in nodes {
                try node.check(["kind", "id"], children: ["from", "to", "reason"])
                let children = (node.children ?? []).compactMap { $0 as? XMLElement }
                guard node.attribute(forName: "kind")?.stringValue == "cartridge",
                    let id = node.attribute(forName: "id")?.stringValue,
                    id.utf8.allSatisfy({ $0 > 32 && $0 < 127 }), Cartridge.validIdentifier(id),
                    [["from", "to"], ["from", "to", "reason"]].contains(children.compactMap(\.name))
                else { throw ShopSourceError.invalid }
                let from = try ShopEndpoint(children[0])
                let to = try ShopEndpoint(children[1])
                let reason = try node.shopText("reason", limit: 240, trim: false)
                if let reason, !Self.plain(reason) || reason.unicodeScalars.count > 240 {
                    throw ShopSourceError.invalid
                }
                try bind(from, to: id)
                try bind(to, to: id)
                let prior = paths[id] ?? []
                guard prior.count < 8, from != to, prior.last == nil || prior.last?.to == from,
                    !prior.contains(where: { $0.from == to || $0.to == to })
                else { throw ShopSourceError.invalid }
                paths[id, default: []].append(ShopSourceStep(from: from, to: to, reason: reason))
            }
            for entry in entries {
                if let id = claimed[entry.sourceKey], id != entry.packageID { throw ShopSourceError.invalid }
                if case .repository(let repo) = entry.source, let identity = entry.identity {
                    let name = repo.url.lowercased()
                    guard names[name, default: identity] == identity,
                        repositories[identity.repository, default: name] == name
                    else { throw ShopSourceError.invalid }
                }
                guard let id = entry.packageID, let target = paths[id]?.last?.to else { continue }
                guard entry.kind == .game, entry.commit != nil, entry.identity == target.identity,
                    entry.sourceKey.utf8.elementsEqual(target.key.utf8)
                else { throw ShopSourceError.invalid }
            }
            self.paths = paths
        } catch {
            throw ShopSourceError.invalid
        }
    }

    func preserves(_ previous: Self) -> Bool {
        previous.paths.allSatisfy { id, before in
            guard let after = paths[id], after.count >= before.count else { return false }
            return zip(before, after).allSatisfy { $0.from == $1.from && $0.to == $1.to }
        }
    }
}
