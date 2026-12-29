import CartridgeKit
import SwiftUI

/// Calendar focus lives in PlayStats, shared by mouse, keyboard and all pads.
struct StatsScreen: View {
    @ObservedObject var console: Console
    @ObservedObject var stats: PlayStats
    let l: Layout
    private var s: CGFloat { l.s }
    private let gold = Color(red: 1, green: 0.83, blue: 0.45)
    private var calendar: Calendar { stats.calendar }
    private var browsing: Bool { console.usingPad && stats.focus != .calendar }
    private enum Target: Hashable { case date(Date), period(PlayPeriod), game(String) }
    @AccessibilityFocusState private var spokenFocus: Target?
    private var target: Target {
        switch stats.focus {
        case .calendar: return .date(stats.day)
        case .periods: return .period(stats.period)
        case .game(let id): return .game(id)
        }
    }

    var body: some View {
        let dates = PlayHistory.grid(containing: stats.day, calendar: calendar)
        let info = stats.history.summary(for: stats.period, on: stats.day, game: stats.filter, calendar: calendar)
        ZStack {
            Color.night.opacity(0.32)
            VStack(spacing: 28 * s) {
                header
                HStack(spacing: 0) {
                    monthGrid(dates)
                        .frame(width: 648 * s)
                        .padding(30 * s)
                    Rectangle().fill(.white.opacity(0.15)).frame(width: max(1, s), height: 476 * s)
                    breakdown(info).padding(32 * s)
                }
                .frame(height: 548 * s)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 38 * s, style: .continuous)
                    shape.fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.09, green: 0.16, blue: 0.36).opacity(0.98),
                                Color(red: 0.065, green: 0.08, blue: 0.25).opacity(0.92),
                            ],
                            startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .overlay(shape.strokeBorder(.white.opacity(0.22), lineWidth: 1.5 * s))
                    .shadow(color: .black.opacity(0.28), radius: 28 * s, y: 12 * s)
                }
                legend(hasGames: !info.ranked.isEmpty)
            }
            .frame(width: 1254 * s)
            .buttonStyle(.plain)
        }
        .frame(width: l.w, height: l.h)
        .onChange(of: target) { _, focus in
            if console.usingPad { spokenFocus = focus }
        }
    }

    private var header: some View {
        HStack(spacing: 20 * s) {
            Image(systemName: "chart.bar.fill").foregroundStyle(gold).font(l.font(38, .bold))
            Text("Play Stats").font(l.font(44, .bold)).tracking(-s)
            Spacer()
            Button {
                stats.cycleGame()
            } label: {
                HStack(spacing: 12 * s) {
                    if let id = stats.filter {
                        cover(id, side: 34)
                        Text(stats.titles[id] ?? id).lineLimit(1).frame(maxWidth: 250 * s, alignment: .leading)
                    } else {
                        Image(systemName: "square.grid.2x2.fill")
                        Text("All Games")
                    }
                    Image(systemName: "arrow.triangle.2.circlepath").font(l.font(16, .bold))
                }
                .padding(.horizontal, 20 * s).frame(height: 52 * s)
                .background(.white.opacity(0.14), in: Capsule())
            }.help("Cycle through games")
            Button("Today") { stats.select(calendar.startOfDay(for: Date())) }
                .padding(.horizontal, 23 * s).frame(height: 52 * s)
                .background(.white.opacity(0.14), in: Capsule())
            Button {
                console.dismissPanel()
            } label: {
                Label(
                    console.calendarReturn == nil ? "Home" : "Back",
                    systemImage: console.calendarReturn == nil ? "house.fill" : "chevron.backward"
                )
                .padding(.horizontal, 23 * s).frame(height: 52 * s)
                .background(.white.opacity(0.14), in: Capsule())
            }
        }
        .font(l.font(21, .semibold))
        .shadow(color: .black.opacity(0.35), radius: 6 * s)
    }

    private func monthGrid(_ dates: [Date]) -> some View {
        let scale = dates.map { stats.history.seconds(on: $0, game: stats.filter, calendar: calendar) }
        let peak = max(60, scale.max() ?? 0)
        return VStack(spacing: 10 * s) {
            HStack {
                monthButton(-1)
                Spacer()
                Text(stats.day, format: .dateTime.month(.wide).year()).font(l.font(32, .bold))
                Spacer()
                monthButton(1)
            }.padding(.bottom, 7 * s)
            HStack(spacing: 8 * s) {
                ForEach(dates.prefix(7), id: \.self) { date in
                    Text(date, format: .dateTime.weekday(.abbreviated))
                        .font(l.font(18, .semibold)).foregroundStyle(Color.mist)
                        .frame(maxWidth: .infinity)
                }
            }
            Grid(horizontalSpacing: 8 * s, verticalSpacing: 8 * s) {
                ForEach(0..<6, id: \.self) { week in
                    GridRow {
                        ForEach(0..<7, id: \.self) { day in
                            let i = week * 7 + day
                            if dates.indices.contains(i) {
                                dayCell(dates[i], seconds: scale[i], peak: peak)
                            }
                        }
                    }
                }
            }
        }
    }

    private func monthButton(_ delta: Int) -> some View {
        Button {
            stats.move(.month, by: delta)
        } label: {
            Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
                .font(l.font(20, .bold)).frame(width: 47 * s, height: 47 * s)
                .background(.white.opacity(0.095), in: Circle())
        }
        .accessibilityLabel(delta < 0 ? "Previous month" : "Next month")
    }

    private func dayCell(_ day: Date, seconds: TimeInterval, peak: Double) -> some View {
        let current = calendar.isDate(day, equalTo: stats.day, toGranularity: .month)
        let selected = calendar.isDate(day, inSameDayAs: stats.day)
        let today = calendar.isDateInToday(day)
        let shape = RoundedRectangle(cornerRadius: 12 * s, style: .continuous)
        let amount = PlayHistory.duration(seconds, compact: true)
        return Button {
            stats.select(day)
        } label: {
            VStack(spacing: 2 * s) {
                Text(String(calendar.component(.day, from: day)))
                    .font(l.font(22, .semibold)).monospacedDigit()
                    .foregroundStyle(today ? gold : Color.white)
                if seconds > 0 {
                    Text(amount).font(l.font(15, .bold)).foregroundStyle(Color.ice)
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            .frame(width: 85 * s, height: 56 * s)
            .background {
                shape.fill(
                    seconds > 0 ? Color.ice.opacity(0.10 + 0.24 * sqrt(seconds / peak)) : .white.opacity(0.065))
                if selected {
                    shape.strokeBorder(Color.ice.opacity(browsing ? 0.45 : 1), lineWidth: (browsing ? 1.5 : 3) * s)
                        .shadow(color: .cyan.opacity(browsing ? 0 : 0.5), radius: 4 * s)
                }
            }
            .overlay(alignment: .topTrailing) {
                if today { Circle().fill(gold).frame(width: 6 * s, height: 6 * s).padding(7 * s) }
            }
            .opacity(current ? 1 : 0.35)
            .contentShape(shape)
        }
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted) + ", " + amount)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityFocused($spokenFocus, equals: .date(day))
    }

    private func breakdown(_ info: PlayHistory.Summary) -> some View {
        return VStack(alignment: .leading, spacing: 16 * s) {
            HStack(spacing: 4 * s) {
                ForEach(PlayPeriod.allCases, id: \.self) { period in
                    let active = stats.period == period
                    Button {
                        stats.period = period
                    } label: {
                        Text(period.rawValue)
                            .font(l.font(20, .bold)).foregroundStyle(active ? Color.night : Color.mist)
                            .frame(maxWidth: .infinity).frame(height: 42 * s)
                            .background(active ? Color.ice : Color.clear, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .overlay {
                        if active && browsing && stats.focus == .periods {
                            Capsule().stroke(gold, lineWidth: 3 * s).padding(-4 * s)
                        }
                    }
                    .accessibilityAddTraits(active ? [.isSelected] : [])
                    .accessibilityFocused($spokenFocus, equals: .period(period))
                }
            }.padding(5 * s).background(.black.opacity(0.22), in: Capsule())
            VStack(alignment: .leading, spacing: 4 * s) {
                Group {
                    switch stats.period {
                    case .day: Text(stats.day, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                    case .month: Text(stats.day, format: .dateTime.month(.wide).year())
                    case .lifetime: Text("Since your first game")
                    }
                }.font(l.font(21, .semibold)).foregroundStyle(Color.mist)
                HStack(alignment: .firstTextBaseline, spacing: 14 * s) {
                    Text(PlayHistory.duration(info.total)).font(l.font(52, .bold)).tracking(-s)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    if info.total > 0 {
                        let count = stats.period == .day ? info.seconds.count : info.activeDays
                        let unit = stats.period == .day ? "game" : "day"
                        Text("\(count) \(unit)\(count == 1 ? "" : "s")").font(l.font(19))
                            .foregroundStyle(Color.mist).fixedSize()
                    }
                }
            }.padding(.top, 6 * s)
            Rectangle().fill(.white.opacity(0.16)).frame(height: max(1, s))
            if info.total <= 0 {
                Text(
                    stats.history.titles.isEmpty
                        ? "Play a game to start your calendar." : "No play time recorded for this period."
                )
                .font(l.font(19)).foregroundStyle(Color.mist)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 6 * s) {
                        ForEach(info.ranked, id: \.self) { id in
                            if let seconds = info.seconds[id], seconds > 0 {
                                gameRow(id, seconds: seconds, total: info.total).id(id)
                            }
                        }
                    }
                    .padding(.trailing, 6 * s)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: stats.focus, initial: true) { _, focus in
                    if case .game(let id) = focus { proxy.scrollTo(id) }
                    if focus == .periods, let first = info.ranked.first { proxy.scrollTo(first, anchor: .top) }
                }
            }
            .id(stats.filter)
        }
    }

    private func gameRow(_ id: String, seconds: Double, total: Double) -> some View {
        let palette = [Color.ice, gold, Color.pink, Color.green, Color.purple]
        let color = palette[(stats.gameIDs.firstIndex(of: id) ?? 0) % palette.count]
        let name = stats.titles[id] ?? id
        return Button {
            stats.filter = stats.filter == id ? nil : id
        } label: {
            HStack(spacing: 16 * s) {
                cover(id, side: 62)
                VStack(spacing: 10 * s) {
                    HStack {
                        Text(name).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer(minLength: 4 * s)
                        Text(PlayHistory.duration(seconds)).foregroundStyle(Color.mist).fixedSize()
                    }.font(l.font(20, .semibold))
                    GeometryReader { geometry in
                        Capsule().fill(.white.opacity(0.12))
                        Capsule().fill(color)
                            .frame(width: total > 0 ? max(0, geometry.size.width * seconds / total) : 0)
                    }.frame(height: 7 * s)
                }
            }.contentShape(Rectangle())
        }
        .padding(5 * s)
        .overlay {
            if browsing && stats.focus == .game(id) {
                RoundedRectangle(cornerRadius: 16 * s).strokeBorder(gold, lineWidth: 3 * s)
            }
        }
        .accessibilityFocused($spokenFocus, equals: .game(id))
        .accessibilityAddTraits(stats.filter == id ? .isSelected : [])
        .help(stats.filter == id ? "Show all games" : "Show only " + name)
    }

    private func cover(_ id: String, side: CGFloat) -> some View {
        Group {
            if let image = console.images[id] {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Color.indigo.overlay(Image(systemName: "gamecontroller.fill").font(l.font(side / 2)))
            }
        }
        .frame(width: side * s, height: side * s)
        .clipShape(RoundedRectangle(cornerRadius: side * s * 0.2, style: .continuous))
    }

    private func legend(hasGames: Bool) -> some View {
        let pad = console.usingPad
        let labels: [(String, String)]
        if browsing {
            let select = stats.focus == .periods ? "Games" : stats.filter == nil ? "Filter" : "All Games"
            labels = hasGames
                ? [("← →", "Period"), ("↑ ↓", "Scroll games"), ("A", select), ("B", "Calendar")]
                : [("← →", "Period"), ("B", "Calendar")]
        } else {
            labels = [("← ↑ ↓ →", "Date"), (pad ? "L / R" : "[  ]", "Month"), (pad ? "X" : "I", "Game"),
                      (pad ? "Y" : "T", "Today"), (pad ? "A" : "↵", pad ? "Totals" : "Period"),
                      (pad ? "B" : "Esc", "Back")]
        }
        return HStack(spacing: 36 * s) {
            ForEach(labels, id: \.1) { label in
                HStack(spacing: 10 * s) {
                    Text(label.0).font(l.font(18, .bold)).foregroundStyle(Color.night)
                        .padding(.horizontal, 11 * s).frame(height: 30 * s)
                        .background(.white.opacity(0.92), in: Capsule())
                    Text(label.1).font(l.font(19, .semibold))
                }
            }
        }
    }
}
