import Foundation

public enum PlayPeriod: String, CaseIterable, Sendable {
    case day = "Day"
    case month = "Month"
    case lifetime = "All time"

    public var previous: Self {
        switch self {
        case .day: return .lifetime
        case .month: return .day
        case .lifetime: return .month
        }
    }

    public var next: Self {
        switch self {
        case .day: return .month
        case .month: return .lifetime
        case .lifetime: return .day
        }
    }
}

/// Keep local calendar days stable if the Mac's time zone changes later.
/// Durations are measured against a monotonic clock, never a difference of
/// wall clock readings. Nothing here depends on the contents of a save file.
public struct PlayHistory: Codable, Equatable, Sendable {
    public private(set) var titles: [String: String] = [:]
    private var days: [String: [String: TimeInterval]] = [:]

    public init() {}

    public static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .autoupdatingCurrent
        calendar.timeZone = .autoupdatingCurrent
        calendar.firstWeekday = Calendar.autoupdatingCurrent.firstWeekday
        return calendar
    }

    private static func key(_ day: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    public mutating func record(
        id: String, title: String, seconds: TimeInterval, endingAt end: Date,
        calendar: Calendar = Self.calendar
    ) {
        guard seconds.isFinite, seconds > 0 else { return }
        var cursor = end.addingTimeInterval(-seconds)
        titles[id] = title
        while cursor < end {
            guard let day = calendar.dateInterval(of: .day, for: cursor), day.end > cursor else { break }
            let limit = min(day.end, end)
            let key = Self.key(cursor, calendar: calendar)
            days[key, default: [:]][id, default: 0] += limit.timeIntervalSince(cursor)
            cursor = limit
        }
    }

    public struct Summary: Equatable, Sendable {
        public let seconds: [String: TimeInterval]
        public let activeDays: Int
        public var total: TimeInterval { seconds.values.reduce(0, +) }
        public var ranked: [String] {
            seconds.keys.sorted {
                let a = seconds[$0]!
                let b = seconds[$1]!
                return a == b ? $0 < $1 : a > b
            }
        }
    }

    /// Dates are the local days recorded by the play clock, including the
    /// first part of a session that straddled midnight. A tie goes to the
    /// more recent day. Nothing new is persisted for the library view.
    public struct Record: Equatable, Sendable {
        public private(set) var total: TimeInterval = 0
        public private(set) var activeDays = 0
        public private(set) var first: Date?
        public private(set) var last: Date?
        public private(set) var bestDay: Date?
        public private(set) var bestTime: TimeInterval = 0
        public init() {}

        fileprivate mutating func add(day: Date, seconds: TimeInterval) {
            total += seconds
            activeDays += 1
            if first == nil { first = day }
            last = day
            if seconds >= bestTime {
                bestDay = day
                bestTime = seconds
            }
        }
    }

    public func records(calendar: Calendar = Self.calendar) -> [String: Record] {
        var result = [String: Record]()
        for key in days.keys.sorted() {
            let parts = key.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3,
                let date = calendar.date(
                    from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
            else { continue }
            for (id, seconds) in days[key] ?? [:] where seconds > 0 && seconds.isFinite {
                result[id, default: Record()].add(day: date, seconds: seconds)
            }
        }
        return result
    }

    public func seconds(on date: Date, game: String? = nil, calendar: Calendar = Self.calendar) -> TimeInterval {
        let entries = days[Self.key(date, calendar: calendar)] ?? [:]
        if let game { return entries[game] ?? 0 }
        return entries.values.reduce(0, +)
    }

    public func summary(
        for period: PlayPeriod, on date: Date, game: String? = nil,
        calendar: Calendar = Self.calendar
    ) -> Summary {
        let day = Self.key(date, calendar: calendar)
        let prefix: String
        switch period {
        case .day: prefix = day
        case .month: prefix = String(day.prefix(7))
        case .lifetime: prefix = ""
        }
        var totals = [String: TimeInterval]()
        var count = 0
        for (date, entries) in days where date.hasPrefix(prefix) {
            if let game {
                guard let value = entries[game] else { continue }
                totals[game, default: 0] += value
            } else {
                for (id, value) in entries { totals[id, default: 0] += value }
            }
            count += 1
        }
        return Summary(seconds: totals, activeDays: count)
    }

    /// A stable six-week calendar avoids vertical movement between months.
    /// Dates adjacent to this month remain selectable.
    public static func grid(containing date: Date, calendar: Calendar = Self.calendar) -> [Date] {
        guard let month = calendar.dateInterval(of: .month, for: date) else { return [] }
        let offset = (calendar.component(.weekday, from: month.start) - calendar.firstWeekday + 7) % 7
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0 - offset, to: month.start) }
    }

    public static func duration(_ seconds: TimeInterval, compact: Bool = false) -> String {
        if seconds <= 0 { return "0m" }
        let minutes = Int(seconds / 60)
        if minutes == 0 { return compact ? "<1m" : "\(max(1, Int(seconds)))s" }
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        let remainder = minutes % 60
        return remainder == 0 ? "\(hours)h" : "\(hours)h \(remainder)m"
    }
}

/// One active game, with periodic checkpoints so a crash loses at most
/// the current interval. Repeated pause and resume notifications are safe.
public struct PlayClock: Sendable {
    public private(set) var history: PlayHistory
    public var activeID: String? { active?.id }
    private var active: (id: String, title: String, start: TimeInterval)?

    public init(history: PlayHistory = PlayHistory()) {
        self.history = history
    }

    public mutating func start(id: String, title: String, uptime: TimeInterval) {
        guard active == nil else { return }
        active = (id, title, uptime)
    }

    @discardableResult
    public mutating func checkpoint(
        now: Date, uptime: TimeInterval, stop: Bool = false,
        calendar: Calendar = PlayHistory.calendar
    ) -> Bool {
        guard let current = active else { return false }
        active = stop ? nil : (current.id, current.title, uptime)
        let elapsed = uptime - current.start
        guard elapsed > 0 else { return false }
        history.record(id: current.id, title: current.title, seconds: elapsed, endingAt: now, calendar: calendar)
        return true
    }
}
