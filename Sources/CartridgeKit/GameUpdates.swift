import Foundation

/// A last-played revision and a separate agent handoff flag, keyed by stable
/// game ID. Neither marking nor inspecting an update changes actual play history.
public struct GameUpdates {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    private func revision(_ game: Cartridge) -> [String: String] {
        ["version": game.version ?? "", "date": game.updated ?? "", "entry": game.entryDigest ?? ""]
    }

    public func isUnread(_ game: Cartridge, lastPlayed: Date?) -> Bool {
        if defaults.bool(forKey: "unread." + game.id) { return true }
        let key = "playedRevision." + game.id
        if let previous = defaults.dictionary(forKey: key) as? [String: String] {
            return previous != revision(game)
        }
        // Older installations have a launch date but no per-build history.
        // Use the local calendar day, then establish a same-day baseline.
        guard let lastPlayed else { return false }
        if let updated = game.updated {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            if updated > formatter.string(from: lastPlayed) { return true }
        }
        defaults.set(revision(game), forKey: key)
        return false
    }

    public func markUnread(_ game: Cartridge) {
        defaults.set(true, forKey: "unread." + game.id)
    }

    public func played(_ game: Cartridge) {
        defaults.set(revision(game), forKey: "playedRevision." + game.id)
        defaults.removeObject(forKey: "unread." + game.id)
    }
}
