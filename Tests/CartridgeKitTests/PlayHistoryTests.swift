import Foundation
import Testing

@testable import CartridgeKit

private var central: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/Chicago")!
    c.firstWeekday = 1
    return c
}

private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ minute: Int = 0) -> Date {
    central.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: minute))!
}

@Test func timeIsSplitAtLocalMidnightAcrossYearBoundary() throws {
    var history = PlayHistory()
    let end = date(2027, 1, 1, 0, 15)
    let before = date(2026, 12, 31)
    history.record(id: "a", title: "Alpha", seconds: 3600, endingAt: end, calendar: central)
    history.record(id: "b", title: "Beta", seconds: 1800, endingAt: date(2027, 1, 1, 1), calendar: central)
    #expect(history.seconds(on: before, calendar: central) == 2700)
    #expect(history.seconds(on: end, game: "a", calendar: central) == 900)
    #expect(history.summary(for: .day, on: end, calendar: central).ranked == ["b", "a"])
    #expect(history.summary(for: .month, on: before, calendar: central).total == 2700)
    #expect(history.summary(for: .month, on: end, game: "b", calendar: central).total == 1800)
    let total = history.summary(for: .lifetime, on: end, calendar: central)
    #expect(total.seconds == ["a": 3600, "b": 1800] && total.activeDays == 2)
    #expect(total.ranked == ["a", "b"] && total.total == 5400)
    let data = try PropertyListEncoder().encode(history)
    #expect(try PropertyListDecoder().decode(PlayHistory.self, from: data) == history)
}

@Test func dstDayLengthsAndFirstWeekday() {
    var history = PlayHistory()
    for (begin, end, hours) in [
        (date(2026, 3, 8), date(2026, 3, 9), 23), (date(2026, 11, 1), date(2026, 11, 2), 25),
    ] {
        history.record(id: "a", title: "A", seconds: end.timeIntervalSince(begin), endingAt: end, calendar: central)
        #expect(history.seconds(on: begin, calendar: central) == Double(hours) * 3600)
        #expect(history.seconds(on: end, calendar: central) == 0)
    }
    let feb = date(2028, 2, 29)
    let sun = PlayHistory.grid(containing: feb, calendar: central)
    #expect(sun.count == 42 && sun.first == date(2028, 1, 30) && sun.contains(feb))
    var monday = central
    monday.firstWeekday = 2
    #expect(PlayHistory.grid(containing: feb, calendar: monday).first == date(2028, 1, 31))
}

@Test func checkpointAndSuspendDoNotDoubleCount() {
    var meter = PlayClock()
    let now = date(2026, 12, 16, 12)
    meter.start(id: "one", title: "One", uptime: 0)
    meter.start(id: "one", title: "One", uptime: 5)
    let check53 = meter.checkpoint(now: now, uptime: 15, calendar: central)
    #expect(check53)
    let check55 = meter.checkpoint(now: now.addingTimeInterval(10), uptime: 25, stop: true, calendar: central)
    #expect(check55)
    let check57 = meter.checkpoint(now: now.addingTimeInterval(1000), uptime: 1025, stop: true, calendar: central)
    #expect(!check57)
    #expect(meter.activeID == nil)
    meter.start(id: "one", title: "Updated title", uptime: 1025)
    meter.checkpoint(now: now.addingTimeInterval(1600), uptime: 1050, stop: true, calendar: central)
    #expect(meter.history.titles["one"] == "Updated title")
    #expect(meter.history.seconds(on: now, calendar: central) == 50)
    #expect(PlayHistory.duration(0) == "0m")
    #expect(PlayHistory.duration(2, compact: true) == "<1m")
    #expect(PlayHistory.duration(59) == "59s")
    #expect(PlayHistory.duration(60) == "1m")
    #expect(PlayHistory.duration(3630) == "1h")
    #expect(PlayHistory.duration(4500) == "1h 15m")
}

@Test func perGameDaysAggregateAndTiesPreferLatest() throws {
    var history = PlayHistory()
    let day1 = date(2025, 12, 31, 12)
    let day2 = date(2026, 1, 1, 12)
    let day3 = date(2026, 1, 2, 12)
    func play(_ id: String, _ seconds: Double, _ at: Date) {
        history.record(id: id, title: id, seconds: seconds, endingAt: at, calendar: central)
    }
    play("a", 1200, day3)
    play("b", 15000, day1)
    play("a", 1200, day1)
    play("a", 500, day2)
    let tie = try #require(history.records(calendar: central)["a"])
    #expect(tie.bestDay == day3 && tie.bestTime == 1200)
    play("a", 800, day2)
    let games = history.records(calendar: central)
    let a = try #require(games["a"])
    #expect(a.total == 3700 && a.activeDays == 3)
    #expect(a.bestDay == day2 && a.bestTime == 1300 && a.first == day1 && a.last == day3)
    #expect(games["b"]?.total == 15000)
    #expect(games["new"] == nil)
    let data = try PropertyListEncoder().encode(history)
    let restored = try PropertyListDecoder().decode(PlayHistory.self, from: data)
    #expect(restored.records(calendar: central) == games)
    var zone = central
    zone.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    let shifted = try #require(restored.records(calendar: zone)["a"]?.first)
    #expect(zone.component(.day, from: shifted) == 31)
}
