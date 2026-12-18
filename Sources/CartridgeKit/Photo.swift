import Foundation

public enum PhotoEffect: String, CaseIterable, Codable, Sendable {
    case original = "Original"
    case sepia = "Sepia"
    case mono = "B&W"
    case wire = "Wireframe"
    case neon = "Neon Glow"
    case pixel = "Pixel"
    case dusk = "Twilight"
    case print = "Halftone"
    case instant = "Instant"
}

/// A Home capture cannot accidentally inherit the selected or suspended
/// cartridge. Only the foreground game constructor sets a cartridge ID.
public struct PhotoOrigin: Codable, Equatable, Sendable {
    public enum Source: String, Codable, Sendable {
        case game = "Game"
        case console = "TeleOS"
    }
    public let source: Source
    public let title: String
    public let version: String?
    public let gameID: String?
    public let screen: String

    public init(game: Cartridge) {
        source = .game
        title = game.title
        version = game.version
        gameID = game.id
        screen = "Game"
    }

    public init(screen: String, version: String) {
        source = .console
        title = "TeleOS"
        self.version = version
        gameID = nil
        self.screen = screen
    }

    public var label: String {
        source == .console ? "TeleOS  ·  " + screen : title
    }
}

public struct PhotoMetadata: Identifiable, Codable, Equatable, Sendable {
    public let schema: Int
    public let id: UUID
    public let origin: PhotoOrigin
    public let consoleVersion: String
    public let capturedAt: Date
    public let offset: Int
    public let savedAt: Date
    public let width: Int
    public let height: Int
    public let effect: PhotoEffect
    public let originalID: UUID?
    public let parentID: UUID?

    public init(
        origin: PhotoOrigin, consoleVersion: String, width: Int, height: Int,
        date: Date = Date(), zone: TimeZone = .autoupdatingCurrent
    ) {
        self.schema = 1
        self.id = UUID()
        self.origin = origin
        self.consoleVersion = consoleVersion
        self.capturedAt = date
        self.savedAt = date
        self.offset = zone.secondsFromGMT(for: date)
        self.width = width
        self.height = height
        self.effect = .original
        self.originalID = nil
        self.parentID = nil
    }

    init(copyOf photo: PhotoMetadata, effect: PhotoEffect, now: Date) {
        self.schema = 1
        self.id = UUID()
        self.origin = photo.origin
        self.consoleVersion = photo.consoleVersion
        self.capturedAt = photo.capturedAt
        self.savedAt = now
        self.offset = photo.offset
        self.width = photo.width
        self.height = photo.height
        self.effect = effect
        self.originalID = photo.originalID ?? photo.id
        self.parentID = photo.id
    }

    public var zone: TimeZone { TimeZone(secondsFromGMT: offset) ?? .gmt }

    public var timestamp: String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = zone
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: capturedAt)
    }

    public func dateLabel(seconds: Bool = false) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = seconds ? .medium : .short
        formatter.timeZone = zone
        return formatter.string(from: capturedAt)
    }

    var valid: Bool {
        guard schema == 1, (-64800...64800).contains(offset),
            !origin.title.isEmpty, origin.title.count <= 128, origin.screen.count <= 80,
            (origin.version?.count ?? 0) <= 128, consoleVersion.count <= 128,
            (0...253_402_300_799).contains(capturedAt.timeIntervalSince1970),
            (0...253_402_300_799).contains(savedAt.timeIntervalSince1970),
            (effect == .original) == (parentID == nil), (originalID == nil) == (parentID == nil),
            originalID != id, parentID != id
        else { return false }
        switch origin.source {
        case .console: return origin.gameID == nil && origin.title == "TeleOS" && !origin.screen.isEmpty
        case .game: return (1...120).contains(origin.gameID?.count ?? 0)
        }
    }
}

public struct Photo: Identifiable, Equatable, Sendable {
    public let metadata: PhotoMetadata
    public let file: URL
    public var id: UUID { metadata.id }
}

public enum PhotoOrder: String, CaseIterable, Sendable {
    case newest = "Newest first"
    case oldest = "Oldest first"
    case game = "Game"
    case clock = "Time of day"
    case saved = "Last saved"
    case filter = "Filter"

    public func ordered(_ photos: [Photo]) -> [Photo] {
        func time(_ p: PhotoMetadata) -> TimeInterval {
            (p.capturedAt.timeIntervalSince1970 + Double(p.offset)).truncatingRemainder(dividingBy: 86400)
        }
        return photos.sorted { lhs, rhs in
            let a = lhs.metadata
            let b = rhs.metadata
            switch self {
            case .game:
                let comparison = a.origin.title.localizedStandardCompare(b.origin.title)
                if comparison != .orderedSame { return comparison == .orderedAscending }
                if a.origin.gameID != b.origin.gameID { return (a.origin.gameID ?? "") < (b.origin.gameID ?? "") }
            case .filter:
                if a.effect != b.effect { return a.effect.rawValue < b.effect.rawValue }
            case .clock:
                if time(a) != time(b) { return time(a) < time(b) }
            case .saved:
                if a.savedAt != b.savedAt { return a.savedAt > b.savedAt }
            case .newest, .oldest: break
            }
            if a.capturedAt != b.capturedAt {
                return self == .oldest ? a.capturedAt < b.capturedAt : a.capturedAt > b.capturedAt
            }
            if a.savedAt != b.savedAt { return self == .oldest ? a.savedAt < b.savedAt : a.savedAt > b.savedAt }
            return a.id.uuidString < b.id.uuidString
        }
    }
}
