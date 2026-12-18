import Foundation

/// These orders are views of the shelf. Its discovery order, recents and
/// selection remain untouched while the player browses All Games.
public enum LibraryOrder: String, CaseIterable, Sendable {
    case home = "Home order"
    case title = "Alphabetical"
    case first = "First played"
    case recent = "Last played"
    case time = "Play time"
    case days = "Days played"
    case updated = "Last updated"
    case players = "Players"

    public func ordered(
        _ games: [Cartridge], records: [String: PlayHistory.Record], lastPlayed: [String: Date]
    ) -> [Cartridge] {
        guard self != .home else { return games }
        // Swift's stable sort keeps the shelf order on a tie. An unknown
        // first play or missing update date belongs at the end either way.
        return games.sorted { left, right in
            let a = records[left.id]
            let b = records[right.id]
            switch self {
            case .home: return false
            case .title: return left.title.localizedStandardCompare(right.title) == .orderedAscending
            case .first: return (a?.first ?? .distantFuture) < (b?.first ?? .distantFuture)
            case .recent:
                return (lastPlayed[left.id] ?? a?.last ?? .distantPast)
                    > (lastPlayed[right.id] ?? b?.last ?? .distantPast)
            case .time: return (a?.total ?? 0) > (b?.total ?? 0)
            case .days: return (a?.activeDays ?? 0) > (b?.activeDays ?? 0)
            case .updated: return (left.updated ?? "") > (right.updated ?? "")
            case .players: return left.players.upperBound > right.players.upperBound
            }
        }
    }
}
