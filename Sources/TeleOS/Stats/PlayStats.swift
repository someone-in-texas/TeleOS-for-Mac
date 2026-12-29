import AppKit
import CartridgeKit

@MainActor
final class PlayStats: ObservableObject {
    enum Focus: Equatable { case calendar, periods, game(String) }
    @Published var focus: Focus = .calendar
    @Published var day = Date()
    @Published var period: PlayPeriod = .month
    @Published var filter: String?
    private(set) var gameIDs: [String] = []
    private(set) var titles: [String: String] = [:]
    private let defaults: UserDefaults
    private static let key = "playHistory.v1"
    private var clock: PlayClock
    private var timer: Timer?
    var history: PlayHistory { clock.history }
    var active: Bool { clock.activeID != nil }
    var calendar: Calendar { PlayHistory.calendar }
    private var cachedRecords: (zone: String, values: [String: PlayHistory.Record])?
    var records: [String: PlayHistory.Record] {
        let zone = calendar.timeZone.identifier
        if let cachedRecords, cachedRecords.zone == zone { return cachedRecords.values }
        let records = history.records(calendar: calendar)
        cachedRecords = (zone, records)
        return records
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let stored = defaults.data(forKey: Self.key).flatMap {
            try? PropertyListDecoder().decode(PlayHistory.self, from: $0)
        }
        clock = PlayClock(history: stored ?? PlayHistory())
    }

    func track(_ game: Cartridge?) {
        if clock.activeID == game?.id { return }
        checkpoint(stop: true)
        guard let game else { return }
        clock.start(id: game.id, title: game.title, uptime: ProcessInfo.processInfo.systemUptime)
        let update = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkpoint(stop: false) }
        }
        update.tolerance = 2
        RunLoop.main.add(update, forMode: .common)
        timer = update
    }

    private func checkpoint(stop: Bool) {
        if stop {
            timer?.invalidate()
            timer = nil
        }
        if clock.checkpoint(now: Date(), uptime: ProcessInfo.processInfo.systemUptime, stop: stop) {
            cachedRecords = nil
            guard let data = try? PropertyListEncoder().encode(clock.history) else { return }
            defaults.set(data, forKey: Self.key)
        }
    }

    func open(_ games: [Cartridge]) {
        focus = .calendar
        titles = history.titles
        for game in games { titles[game.id] = game.title }
        gameIDs = games.map(\.id)
        gameIDs += history.titles.keys.filter { !gameIDs.contains($0) }.sorted()
        filter = nil
        day = calendar.startOfDay(for: Date())
        period = history.seconds(on: day) > 0 ? .day : .month
    }

    func move(_ unit: Calendar.Component, by count: Int) {
        guard let next = calendar.date(byAdding: unit, value: count, to: day) else { return }
        let year = calendar.component(.year, from: next)
        guard (1...9999).contains(year) else { return }
        day = next
        period = unit == .month ? .month : .day
    }

    func select(_ date: Date) {
        day = date
        period = .day
    }

    func cycleGame() {
        let next = filter.flatMap { gameIDs.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        filter = gameIDs.indices.contains(next) ? gameIDs[next] : nil
    }

    // Keep the date anchored while the controller browses totals. Keyboard
    // and pointer shortcuts retain their original calendar behavior.
    func handle(_ action: ConsoleAction, fromController: Bool) {
        if fromController && focus != .calendar {
            switch action {
            case .back: focus = .calendar
            case .left, .right:
                period = action == .right ? period.next : period.previous
                focus = .periods
            case .up, .down, .select:
                let games = history.summary(for: period, on: day, game: filter, calendar: calendar).ranked
                if case .game(let id) = focus, let index = games.firstIndex(of: id) {
                    if action == .select {
                        filter = filter == id ? nil : id
                    } else if action == .up {
                        focus = index == 0 ? .periods : .game(games[index - 1])
                    } else if index + 1 < games.count {
                        focus = .game(games[index + 1])
                    }
                } else if action != .up, let first = games.first {
                    focus = .game(first)
                }
            case .details: cycleGame(); focus = .periods
            case .previous, .next:
                move(.month, by: action == .previous ? -1 : 1)
                focus = .periods
            case .close:
                select(calendar.startOfDay(for: Date()))
                focus = .calendar
            case .home, .capture: break
            }
            return
        }
        focus = .calendar
        switch action {
        case .up: move(.day, by: -7)
        case .down: move(.day, by: 7)
        case .left: move(.day, by: -1)
        case .right: move(.day, by: 1)
        case .previous: move(.month, by: -1)
        case .next: move(.month, by: 1)
        case .select:
            if fromController { focus = .periods } else { period = period.next }
        case .details: cycleGame()
        case .close: select(calendar.startOfDay(for: Date()))
        case .home, .back, .capture: break
        }
    }

    #if DEBUG
    func setFixture(_ history: PlayHistory) {
        precondition(defaults !== UserDefaults.standard && !active)
        cachedRecords = nil
        clock = PlayClock(history: history)
    }
    #endif
}
