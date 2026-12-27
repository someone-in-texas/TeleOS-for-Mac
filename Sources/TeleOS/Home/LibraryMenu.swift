import CartridgeKit
import SwiftUI

@MainActor
extension Console {
    var libraryGames: [Cartridge] {
        libraryOrder.ordered(games, records: stats.records, lastPlayed: lastPlayed)
    }

    func sortLibrary(_ step: Int) {
        guard case .library = panel else { return }
        let all = LibraryOrder.allCases
        let index = all.firstIndex(of: libraryOrder) ?? 0
        libraryOrder = all[(index + step + all.count) % all.count]
        resetPointer()
        row = 0
        audio.play(.move)
    }

    func libraryGame(_ id: String) -> Cartridge? {
        games.first { $0.id == id }
    }

    var logGame: Cartridge? {
        switch panel {
        case .addGame: return nil
        case .shops: return shops.page == .detail ? shops.game : nil
        case .libraryGame(let id), .gameStats(let id, _): return libraryGame(id)
        case .library:
            let list = libraryGames
            return list.indices.contains(row) ? list[row] : nil
        default: return selected
        }
    }

    var libraryChoices: [Choice] {
        let records = stats.records
        var items = libraryGames.map { game -> Choice in
            let record = records[game.id]
            let value: String
            switch libraryOrder {
            case .home, .title, .players: value = game.playerLabel
            case .first: value = record?.first?.formatted(date: .abbreviated, time: .omitted) ?? "No record"
            case .recent:
                value =
                    (lastPlayed[game.id] ?? record?.last)?.formatted(date: .abbreviated, time: .omitted)
                    ?? "Never played"
            case .time: value = PlayHistory.duration(record?.total ?? 0)
            case .days:
                let n = record?.activeDays ?? 0
                value = n == 1 ? "1 day" : "\(n) days"
            case .updated: value = game.updated ?? "Undated"
            }
            return Choice("gamecontroller", game.title, value: value, id: game.id) {
                self.present(.libraryGame(game.id))
            }
        }
        items.append(
            Choice("plus", "Add Game", controllerAction: { self.chooseCartridge(fromController: true) }) {
                self.chooseCartridge()
            })
        items.append(
            Choice("arrow.clockwise", "Refresh Library") {
                self.reloadLibrary()
                self.row = 0
                if !self.issues.isEmpty {
                    self.present(.problem("Library", self.issues.prefix(4).joined(separator: "\n")))
                }
            })
        return items
    }

    func libraryActions(for id: String) -> [Choice] {
        guard let game = libraryGame(id) else {
            return [Choice("arrow.uturn.backward", "Back to All Games") { self.dismissPanel() }]
        }
        return [
            Choice("play.fill", "Play", value: game.id == session?.game.id ? "Resume" : nil) {
                self.play(game)
            },
            Choice("house.fill", "Go To", detail: "Select the cover on Home") {
                guard self.libraryGame(id) != nil else { return }
                self.panel = nil
                self.resetPointer()
                self.hub.releaseInputs()
                self.tool = nil
                self.selectCover(id)
                self.audio.play(.move)
            },
            Choice(
                "book.fill", "Developer Log", value: game.logURL == nil ? "No log" : nil,
                enabled: game.logURL != nil
            ) { self.openLog() },
            Choice("chart.bar.fill", "Play Stats") { self.present(.gameStats(id, fromLibrary: true)) },
            Choice("externaldrive.fill", "Save Data", id: "saveData") { self.saves.open("game", id: id) },
        ]
    }

    func recordActions(for id: String, fromLibrary: Bool) -> [Choice] {
        [
            Choice(
                "calendar", "View Calendar", value: stats.records[id]?.bestDay == nil ? "No history" : nil,
                enabled: stats.records[id]?.bestDay != nil
            ) {
                guard let date = self.stats.records[id]?.bestDay else { return }
                self.present(.stats)
                self.calendarReturn = .gameStats(id, fromLibrary: fromLibrary)
                self.stats.filter = id
                self.stats.select(date)
            },
            Choice("arrow.uturn.backward", "Back") { self.dismissPanel() },
        ]
    }
}

/// Used by All Games and the Gallery. A compact pair of arrows provides
/// direct mouse access and mirrors the pad and keyboard navigation.
struct OrderControl: View {
    let l: Layout
    let label: String
    let previous: () -> Void
    let next: () -> Void
    var body: some View {
        HStack(spacing: 4 * l.s) {
            arrow("chevron.left", "Previous order", previous)
            Button(action: next) {
                Text(label).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: 162 * l.s, height: 37 * l.s).contentShape(Rectangle())
            }.accessibilityLabel("Sort by \(label)").help("Change sort order")
            arrow("chevron.right", "Next order", next)
        }
        .font(l.font(18, .semibold)).buttonStyle(.plain).foregroundStyle(Color.ice)
        .background(Color.ice.opacity(0.10), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.ice.opacity(0.28), lineWidth: 1).allowsHitTesting(false))
    }

    private func arrow(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(l.font(15, .bold))
                .frame(width: 36 * l.s, height: 38 * l.s).contentShape(Rectangle())
        }.accessibilityLabel(title)
    }
}

struct GameStatsCard: View {
    let game: Cartridge
    let image: NSImage?
    let record: PlayHistory.Record
    let lastPlayed: Date?
    let l: Layout

    var body: some View {
        VStack(alignment: .leading, spacing: 19 * l.s) {
            HStack(spacing: 22 * l.s) {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                        .frame(width: 110 * l.s, height: 110 * l.s)
                        .clipShape(RoundedRectangle(cornerRadius: 16 * l.s))
                }
                number(PlayHistory.duration(record.total), "Total play time", .ice)
                number("\(record.activeDays)", "Days played", .amber)
            }
            Divider()
            line("flag.fill", "First played", date(record.first))
            line("clock.fill", "Last played", date(record.last ?? lastPlayed))
            line(
                "star.fill", "Most played",
                record.bestDay.map {
                    date($0) + "  ·  " + PlayHistory.duration(record.bestTime)
                } ?? "—")
            if record.activeDays == 0 {
                Text("No play time recorded yet. Time starts when the game opens.")
                    .font(l.font(17)).foregroundStyle(Color.mist)
            }
        }.padding(.vertical, l.s * 5)
    }

    private func date(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .omitted) ?? "—"
    }

    private func number(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(spacing: 6 * l.s) {
            Text(value).foregroundStyle(color).font(l.font(34, .bold)).monospacedDigit()
            Text(label).foregroundStyle(Color.mist).font(l.font(17))
        }.lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
    }

    private func line(_ icon: String, _ title: String, _ value: String) -> some View {
        HStack(spacing: 12 * l.s) {
            Image(systemName: icon).font(l.font(17)).frame(width: 23 * l.s).foregroundStyle(Color.ice)
            Text(title).foregroundStyle(Color.mist)
            Spacer()
            Text(value).monospacedDigit()
        }.font(l.font(21, .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            .accessibilityElement(children: .combine)
    }
}
