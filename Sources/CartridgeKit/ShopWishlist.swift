import Foundation

/// Local bookmarks only. A match grants no trust or permission to install.
public struct ShopWishlist: Codable, Equatable, Sendable {
    public struct Item: Identifiable, Codable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let kind: PackageKind
        public let shopKey: String
        fileprivate let package: String?
        fileprivate let origin: String?
    }

    public private(set) var items: [Item] = []
    public static let limit = 1024

    public init() {}

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        var list = try fields.nestedUnkeyedContainer(forKey: .items)
        var seen = Set<String>()
        while !list.isAtEnd {
            let item = try list.decode(Item.self)
            let hashes = [item.id, item.shopKey, item.package, item.origin].compactMap { $0 }
            guard items.count < Self.limit, item.kind != .system, Self.safe(item.title),
                seen.insert(item.id).inserted,
                hashes.allSatisfy({ value in
                    value.utf8.count == 64 && value.allSatisfy { $0.isASCII && $0.isHexDigit && !$0.isUppercase }
                })
            else { throw CartridgeError("Check the saved wishlist.") }
            items.append(item)
        }
    }

    private static func hash(_ value: String) -> String { ReleaseInfo.hash(Data(value.utf8)) }

    /// entry.id includes kind, canonical repository URL and case-sensitive
    /// subdirectory. A relative folder has meaning only in its original shop.
    private static func key(_ entry: ShopEntry, _ shopKey: String) -> String {
        switch entry.source {
        case .repository: return hash(entry.id)
        case .folder: return hash(shopKey + "\n" + entry.id)
        }
    }

    private static func safe(_ title: String) -> Bool {
        guard title == title.trimmingCharacters(in: .whitespacesAndNewlines),
            (try? ShopXML.display(title, field: "title", limit: 80)) != nil
        else { return false }
        let value = title.lowercased()
        guard !value.hasPrefix("@"), !value.hasPrefix("bearer ") else { return false }
        return !["/", "\\", "github.com", "github_pat_", "ghp_", "gho_", "ghu_", "ghs_", "ghr_"]
            .contains(where: value.contains)
    }

    private static func caption(_ title: String, for entry: ShopEntry) -> String {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard safe(text) else { return entry.kind.label }
        // Unresolved tiles sometimes show the repository name as a fallback.
        if case .repository(let repo) = entry.source, entry.package == nil, entry.label == nil,
            repo.slug.lowercased().split(separator: "/").contains(Substring(text.lowercased()))
        {
            return entry.kind.label
        }
        return text
    }

    private static func current(_ entry: ShopEntry, in shop: ShopSubscription) -> Bool {
        guard let live = shop.catalog.entries.first(where: { $0.id == entry.id }) else { return false }
        return live.commit == entry.commit && live.identity == entry.identity && live.packageID == entry.packageID
            && live.release == entry.release
    }

    /// Keep verified numeric identities across preview eviction and restart.
    /// A missing or conflicting binding leaves the saved tile unavailable.
    private static func evidence(_ entry: ShopEntry, _ shop: ShopSubscription) -> (
        package: String?, origin: String?
    ) {
        let prior = shop.catalog.history[entry.sourceKey]
        let origin = prior?.review.map { "\($0.ownerID)/\($0.repositoryID)" } ?? entry.identity?.key
        return ((entry.packageID ?? prior?.id).map(hash), origin.map(hash))
    }

    private static func agrees(_ item: Item, _ entry: ShopEntry, _ shop: ShopSubscription) -> Bool {
        let now = evidence(entry, shop)
        guard item.kind == entry.kind, item.package == nil || item.package == now.package,
            item.origin == nil || item.origin == now.origin
        else { return false }
        // Only the original shop may fill in unknown details. An unrelated
        // catalog cannot claim a previously unresolved bookmark by adding an ID.
        return (item.package == now.package && item.origin == now.origin) || item.shopKey == shop.record.id
    }

    // Keep the original bookmark and its evidence intact. Only a move
    // witnessed by this very subscription can resolve it to a new tile.
    private static func moved(_ item: Item, to entry: ShopEntry, in shop: ShopSubscription) -> Bool {
        guard item.kind == .game, item.shopKey == shop.record.id,
            let id = entry.packageID, item.package == hash(id),
            let path = shop.catalog.moves?.paths[id], path.last?.to.key == entry.sourceKey
        else { return false }
        return path.contains { step in
            let source = step.from
            return item.id == hash(source.entryID) && item.origin == hash(source.identity.key)
                && shop.catalog.sourceHistory?.retired[source.key]?.id == id
        }
    }

    public func contains(_ entry: ShopEntry, in shop: ShopSubscription) -> Bool {
        guard !items.isEmpty, Self.current(entry, in: shop) else { return false }
        let id = Self.key(entry, shop.record.id)
        return items.contains {
            ($0.id == id && Self.agrees($0, entry, shop)) || Self.moved($0, to: entry, in: shop)
        }
    }

    public mutating func toggle(_ entry: ShopEntry, in shop: ShopSubscription, title: String) throws {
        guard Self.current(entry, in: shop) else { throw CartridgeError("Open the current listing again.") }
        let shopKey = shop.record.id
        let id = Self.key(entry, shopKey)
        if let index = items.firstIndex(where: { Self.moved($0, to: entry, in: shop) }) {
            items.remove(at: index)
            return
        }
        if let index = items.firstIndex(where: { $0.id == id }) {
            guard Self.agrees(items[index], entry, shop) else {
                throw CartridgeError("The package identity changed. Review the saved item in your wishlist.")
            }
            items.remove(at: index)
            return
        }
        guard items.count < Self.limit else { throw CartridgeError("Remove a wishlist item to make room.") }
        let evidence = Self.evidence(entry, shop)
        items.append(
            Item(
                id: id, title: Self.caption(title, for: entry), kind: entry.kind, shopKey: shopKey,
                package: evidence.package, origin: evidence.origin))
    }

    public mutating func remove(_ id: String) { items.removeAll { $0.id == id } }

    public func match(_ item: Item, in shop: ShopSubscription) -> ShopEntry? {
        guard items.contains(item) else { return nil }
        let shopKey = shop.record.id
        return shop.catalog.entries.first {
            (Self.key($0, shopKey) == item.id && Self.agrees(item, $0, shop)) || Self.moved(item, to: $0, in: shop)
        }
    }

    /// Index one shop in a single pass when displaying the whole wishlist.
    public func matches(in shop: ShopSubscription) -> [String: ShopEntry] {
        guard !items.isEmpty else { return [:] }
        let wanted = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let shopKey = shop.record.id
        var result = [String: ShopEntry]()
        for entry in shop.catalog.entries {
            let id = Self.key(entry, shopKey)
            if let item = wanted[id], Self.agrees(item, entry, shop) { result[id] = entry }
            if let game = entry.packageID, let path = shop.catalog.moves?.paths[game] {
                for step in path {
                    if let item = wanted[Self.hash(step.from.entryID)], Self.moved(item, to: entry, in: shop) {
                        result[item.id] = entry
                    }
                }
            }
        }
        return result
    }
}
