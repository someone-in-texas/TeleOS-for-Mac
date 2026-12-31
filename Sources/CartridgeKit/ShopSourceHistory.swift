import Foundation

/// Only the player's previously accepted records can enter retired. A player
/// who skips an intermediate listing never implicitly approves that source.
struct ShopSourceHistory: Codable, Sendable, Equatable {
    let document: Data
    let digest: String
    var accepted: [String: String]
    var retired: [String: ShopCatalog.SourceRecord]
    /// A pending intermediate release remains an ancestry constraint. It never
    /// becomes eligible as the source of an installed copy or a bookmark.
    var skipped: [String: ShopCatalog.SourceRecord]
    /// A pending destination can advance without the player ever asking
    /// to contact it. Recheck these pins in order when review begins.
    var observed: [String: [ShopCatalog.SourceRecord]]?

    init(_ moves: ShopSourceMoves, previous: Self?) {
        document = moves.bytes
        digest = ReleaseInfo.hash(moves.bytes)
        accepted = previous?.accepted ?? [:]
        retired = previous?.retired ?? [:]
        skipped = previous?.skipped ?? [:]
        observed = previous?.observed
    }

    func validate(shop: String, records: [String: ShopCatalog.SourceRecord]) throws -> ShopSourceMoves {
        guard accepted.count <= 128, retired.count + skipped.count <= 128,
            Set(retired.keys).isDisjoint(with: skipped.keys), digest == ReleaseInfo.hash(document)
        else { throw ShopSourceError.history }
        guard (observed ?? [:]).values.reduce(0, { $0 + $1.count }) <= 256 else {
            throw ShopSourceError.history
        }
        let moves = try ShopSourceMoves(document, shop: shop)
        var expected = Set<String>()
        for (id, steps) in moves.paths {
            let endpoints = steps.map(\.from) + steps.suffix(1).map(\.to)
            let known = endpoints.filter { records[$0.key] != nil }
            guard !known.isEmpty else {
                guard !records.values.contains(where: { $0.id == id }) else { throw ShopSourceError.history }
                continue
            }
            guard known.count == 1, let current = known.first, let item = records[current.key],
                current.matches(item, id: id), let chosen = accepted[id],
                chosen == current.key || retired[chosen]?.id == id
            else { throw ShopSourceError.history }
            let before = endpoints.prefix(while: { $0 != current })
            if chosen != current.key {
                guard before.contains(where: { $0.key == chosen }) else { throw ShopSourceError.history }
            }
            for point in before {
                if let old = retired[point.key] ?? skipped[point.key] {
                    // A later, skipped source cannot be promoted to an approved
                    // installation origin by an inconsistent history record.
                    guard point.matches(old, id: id),
                        retired[point.key] == nil
                            || endpoints.prefix(while: { $0 != point })
                                .allSatisfy({ $0.key != chosen })
                    else { throw ShopSourceError.history }
                    expected.insert(point.key)
                }
            }
        }
        for (key, earlier) in observed ?? [:] {
            guard let record = records[key] ?? skipped[key], let game = record.id,
                let chosen = accepted[game], key != chosen, !earlier.isEmpty,
                let path = moves.paths[game],
                let source = (path.map(\.from) + path.suffix(1).map(\.to)).first(where: { $0.key == key }),
                earlier.allSatisfy({ source.matches($0, id: game) }),
                Set(earlier.compactMap(\.pin) + [record.pin].compactMap { $0 }).count == earlier.count + 1
            else { throw ShopSourceError.history }
        }
        guard Set(retired.keys).union(skipped.keys) == expected,
            accepted.allSatisfy({ id, key in
                moves.paths[id] != nil && (records[key] ?? retired[key])?.id == id
            })
        else { throw ShopSourceError.history }
        return moves
    }
}

public struct ShopSourceChange: Equatable, Sendable {
    public let id: String
    public let steps: [ShopSourceStep]
    public let previousPin: String
    public let previousReview: InstallReceipt?
    public let destinationPin: String

    public var from: ShopEndpoint { steps[0].from }
    public var to: ShopEndpoint { steps[steps.count - 1].to }
    public var sameOwner: Bool { steps.allSatisfy { $0.from.identity.owner == $0.to.identity.owner } }
    public var oldEntryID: String { from.entryID }
    public var newEntryID: String { to.entryID }
}

extension ShopCatalog {
    /// The live history indexes the current verified snapshot. Accepted
    /// identities, including receipts for older sources, survive independently.
    mutating func reconcileSources(
        _ records: [String: SourceRecord], prior: ShopSourceHistory?
    ) throws {
        if let prior {
            let old = try prior.validate(shop: id, records: records)
            guard moves?.preserves(old) == true else { throw ShopSourceError.history }
        }
        history = records
        guard let moves else { return }
        var state = ShopSourceHistory(moves, previous: prior)
        let byID = Dictionary(
            uniqueKeysWithValues: records.compactMap { key, record in
                record.id.map { ($0, key) }
            })
        for (game, path) in moves.paths {
            let points = path.map(\.from) + path.suffix(1).map(\.to)
            let listing = entries.first(where: { $0.packageID == game })
            for point in points {
                if let known = records[point.key], known.id != game { throw ShopSourceError.history }
            }
            guard let key = byID[game], let old = records[key] else {
                if let listing { state.accepted[game] = listing.sourceKey }
                continue
            }
            guard let point = points.first(where: { $0.key.utf8.elementsEqual(key.utf8) }) else {
                throw ShopSourceError.history
            }
            guard point.matches(old, id: game) else { throw ShopSourceError.evidence }
            if state.accepted[game] == nil { state.accepted[game] = key }
            guard let listing else { continue }
            if listing.sourceKey == key {
                if state.accepted[game] != key && old.pin != listing.commit {
                    var prior = state.observed ?? [:]
                    guard prior.values.reduce(0, { $0 + $1.count }) < 256,
                        prior[key]?.contains(where: { $0.pin == listing.commit }) != true
                    else { throw ShopSourceError.history }
                    prior[key, default: []].append(old)
                    state.observed = prior
                    history.removeValue(forKey: key)
                }
                continue
            }
            guard records[listing.sourceKey] == nil, point != points.last else { throw ShopSourceError.history }
            if state.accepted[game] == key { state.retired[key] = old } else { state.skipped[key] = old }
            history.removeValue(forKey: key)
        }
        sourceHistory = state
    }

    func change(_ entry: ShopEntry, from key: String) -> ShopSourceChange? {
        guard let game = entry.packageID, let pin = entry.commit, let moves,
            let old = sourceHistory?.retired[key], let prior = old.pin,
            let path = moves.paths[game], let start = path.firstIndex(where: { $0.from.key == key }),
            path[start].from.matches(old, id: game), path.last?.to.key == entry.sourceKey,
            entries.contains(where: { $0.id == entry.id && $0.commit == pin && $0.packageID == game })
        else { return nil }
        return ShopSourceChange(
            id: game, steps: Array(path[start...]), previousPin: prior, previousReview: old.review,
            destinationPin: pin)
    }

    public func pendingSource(for entry: ShopEntry) -> ShopSourceChange? {
        guard let id = entry.packageID, let key = sourceHistory?.accepted[id], key != entry.sourceKey
        else { return nil }
        return change(entry, from: key)
    }

    public var pendingSources: [ShopSourceChange] { entries.compactMap(pendingSource) }

    /// Visit and wishlist keys use the entry's source. A move is still the
    /// same catalog item, including when a player postpones review.
    public func currentEntryID(for old: String) -> String {
        guard let moves else { return old }
        for (id, steps) in moves.paths where steps.contains(where: { $0.from.entryID == old }) {
            if let entry = entries.first(where: { $0.packageID == id }) { return entry.id }
        }
        return old
    }

    public var sourceMovesDigest: String? { sourceHistory?.digest }
}
