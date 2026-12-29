import CartridgeKit
import SwiftUI

struct PanelScreen: View {
    @ObservedObject var console: Console
    @ObservedObject var hub: ControllerHub
    @ObservedObject var paired: PairedControllers
    let l: Layout
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: l.s * 32, style: .continuous)
        let rows = console.choices
        ZStack {
            Color.night.opacity(0.67).onTapGesture { console.dismissPanel() }
            VStack(alignment: .leading, spacing: l.s * 17) {
                HStack(spacing: 14 * l.s) {
                    Text(title)
                        .font(l.font(34, .bold)).lineLimit(1).minimumScaleFactor(0.6)
                    Spacer()
                    Button {
                        console.dismissPanel()
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 17 * l.s, weight: .bold))
                            .frame(width: 37 * l.s, height: 37 * l.s).background(.white.opacity(0.12), in: Circle())
                    }.buttonStyle(.plain).accessibilityLabel("Close")
                }
                header
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(spacing: l.s * rowGap) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { index, item in
                                choice(item, index: index, count: rows.count).id(index)
                            }
                        }
                        .padding(.vertical, l.s * 2)
                        .background(SettingsOffset(console: console, key: .list(console.settingsPath.count)))
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicators(.automatic)
                    .frame(maxHeight: rowsHeight(rows))
                    .onChange(of: console.row) { _, row in scroll.scrollTo(row) }
                    .onChange(of: title) { _, _ in scroll.scrollTo(console.row) }
                    .onAppear {
                        if case .library = console.panel, console.card == console.allGamesCard,
                            console.row == Console.homeLimit - 1
                        {
                            // Show the games that follow the last Home cover.
                            scroll.scrollTo(console.row, anchor: .top)
                        } else {
                            scroll.scrollTo(console.row)
                        }
                    }
                }
                .id(console.settingsPath.count)
            }
            .padding((controllerPanel ? 28 : 32) * l.s)
            .frame(width: panelWidth * l.s)
            .background {
                shape.fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.12, green: 0.18, blue: 0.39),
                            Color(red: 0.046, green: 0.064, blue: 0.18),
                        ],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay(shape.strokeBorder(.white.opacity(0.22), lineWidth: 1.4 * l.s))
            .shadow(color: .black.opacity(0.45), radius: 48 * l.s, y: 16 * l.s)
            .frame(maxHeight: 0.90 * l.h)
        }
    }

    private var controllerPanel: Bool {
        if case .controllers = console.panel { return true }
        return false
    }
    private var panelWidth: CGFloat {
        if case .saveData = console.panel { return 1032 }
        if case .teleOSLog = console.panel { return 1032 }
        return 710
    }
    private var rowGap: CGFloat {
        return controllerPanel ? 4 : 7
    }

    private func rowsHeight(_ rows: [Choice]) -> CGFloat {
        let height = rows.reduce(CGFloat.zero) { $0 + rowHeight($1) + rowGap }
        if case .saveData = console.panel { return min((height + 2) * l.s, l.h * 0.59) }
        return min((height + 2) * l.s, l.h * (controllerPanel ? 0.70 : 0.67))
    }

    private func rowHeight(_ item: Choice) -> CGFloat {
        if controllerPanel { return item.detail == nil ? 42 : 53 }
        if case .details = console.panel, item.detail == nil { return 53 }
        return item.detail == nil ? 58 : 72
    }

    private var title: String {
        switch console.panel {
        case .library: return "All Games"
        case .addGame: return "Add Game"
        case .libraryGame(let id): return console.libraryGame(id)?.title ?? "Game"
        case .gameStats: return "Play Stats"
        case .stats: return "Play Stats"
        case .gallery: return "Gallery"
        case .shops: return HomeTool.shops.name
        case .controllers: return "Controllers"
        case .controllerTypes: return "Controller Types"
        case .profile(let id): return hub.catalog.profiles.first { $0.id == id }?.name ?? "Controller"
        case .controllerProblem: return "Controller Profiles"
        case .order: return "Change Order"
        case .power(_, let controller): return controller ? "Power off TeleOS?" : "Quit TeleOS?"
        case .paired: return "Paired Controllers"
        case .player(let i): return "Player \(i+1)"
        case .testPad(let i): return "Player \(i+1)  ·  Test Controls"
        case .updates: return "Updates"
        case .updateItem(let id): return console.software.packages.first { $0.id == id }?.title ?? "Updates"
        case .settings: return "Settings"
        case .saveData: return console.savePage?.title ?? "Save Data"
        case .about: return "TeleOS for Mac"
        case .keyboardMouse: return "Keyboard & Mouse"
        case .teleOSLog: return "TeleOS Developer Log"
        case .help: return "Controls & AirPlay"
        case .details: return console.selected?.title ?? "Game Details"
        case .closeGame: return "Close the suspended game?"
        case .problem(let title, _): return title
        case nil: return ""
        }
    }

    @ViewBuilder private var header: some View {
        switch console.panel {
        case .saveData: note(console.savePage?.detail ?? "Checking local storage…")
        case .power(_, let controller):
            if controller {
                note("TeleOS will try to disconnect supported controllers before it quits. Your Mac will stay on.")
            }
            if let game = console.session?.game {
                note("This closes \(game.title). Unsaved progress may be lost.")
            }
        case .library:
            HStack {
                Text("\(console.games.count) \(console.games.count == 1 ? "game" : "games")  ·  ← → Sort").font(
                    l.font(18)
                ).foregroundStyle(Color.mist)
                Spacer()
                OrderControl(
                    l: l, label: console.libraryOrder.rawValue, previous: { console.sortLibrary(-1) },
                    next: { console.sortLibrary(1) })
            }
            if let issue = console.issues.first { note(issue) }
        case .libraryGame(let id):
            if let game = console.libraryGame(id) { gameHeading(game) }
        case .gameStats(let id, _):
            if let game = console.libraryGame(id) {
                Text(game.title).font(l.font(24, .semibold)).lineLimit(1).minimumScaleFactor(0.65)
                GameStatsCard(
                    game: game, image: console.images[id], record: console.stats.records[id] ?? .init(),
                    lastPlayed: console.lastPlayed[id], l: l)
            }
        case .details:
            if let game = console.selected { details(game) }
        case .controllers:
            note(
                hub.notice.isEmpty
                    ? "Press a button to wake a paired controller. Select a player for lights and connection options."
                    : hub.notice)
        case .controllerTypes:
            note(
                hub.catalog.issues.first
                    ?? "Choose a profile for details. Refresh after editing a mapping in MyControllers.")
        case .profile(let id):
            if let profile = hub.catalog.profiles.first(where: { $0.id == id }) {
                note("\(profile.id)  ·  v\(profile.version)")
                note(profile.switchLayout ? "Switch button layout" : "Standard button layout")
                if let device = profile.device {
                    note(
                        "\(device.product)  ·  \(device.transport)  ·  "
                            + String(format: "%04X:%04X", device.vendorID, device.productID))
                }
                if let report = profile.report {
                    note("Read-only HID  ·  Report \(report.id)  ·  \(report.byteCount) bytes")
                    note(report.hasCapture ? "Capture button mapped" : "Use ⇧⌘S for screenshots.")
                } else if profile.driver.model != nil {
                    note("Verified Switch driver with player lights, battery, sleep and screenshot controls.")
                } else {
                    note("Uses the macOS Game Controller framework.")
                }
            }
        case .controllerProblem(let error): note(error)
        case .paired: note(paired.message)
        case .order(let source):
            if let source {
                note(
                    "Choose a new number for Player \(source + 1). If another controller has that number, the two will swap."
                )
            } else if !hub.players.contains(where: { $0 != nil }) {
                note("Press a button to wake a paired controller.")
            } else {
                note(
                    (console.orderFeedback ?? "Select a controller to move it.")
                        + " Press X on any controller to make it Player 1.")
            }
        case .testPad(let i):
            PadTester(hub: hub, index: i, l: l, done: console.dismissPanel)
        case .player(let i):
            if let pad = hub.players[i] {
                HStack(spacing: 14 * l.s) {
                    Image(systemName: "gamecontroller.fill").font(l.font(36)).foregroundStyle(Color.padColors[i])
                    VStack(alignment: .leading, spacing: 3 * l.s) {
                        Text(pad.name).font(l.font(19, .semibold)).lineLimit(2).minimumScaleFactor(0.8)
                        let layout = pad.switchLayout ? "Switch layout" : "Standard layout"
                        HStack(spacing: 12 * l.s) {
                            Text(layout).font(l.font(16, .medium)).foregroundStyle(Color.mist)
                            if pad.canRumble { rumbleIndicator }
                        }
                    }
                    if let battery = pad.battery {
                        Spacer(minLength: 0)
                        batteryLabel(battery)
                    }
                }
            } else {
                note("Controller disconnected. Press a button to wake it and restore this player’s connection.")
            }
        case .updates:
            note(console.updateSummary)
        case .updateItem(let id):
            if let item = console.software.packages.first(where: { $0.id == id }) {
                VStack(alignment: .leading, spacing: 6 * l.s) {
                    Text(item.source.url).font(l.font(19, .semibold)).foregroundStyle(Color.ice)
                        .lineLimit(3).minimumScaleFactor(0.82).textSelection(.enabled)
                    note(console.packageSummary(item))
                }
            }
        case .keyboardMouse:
            VStack(alignment: .leading, spacing: 8 * l.s) {
                if let action = console.recording {
                    Text(console.shortcutError ?? "Press a shortcut with ⌘ for \(action.title).")
                        .font(l.font(20, .semibold))
                        .foregroundStyle(console.shortcutError == nil ? Color.ice : .amber)
                        .lineLimit(2).minimumScaleFactor(0.85)
                    note("Try a new combination, press Delete to clear, or Escape to cancel.")
                } else {
                    note("Select a shortcut to change it. ⌘ Return and Home still resume a game.")
                    note("Move the pointer to the top of a game for Home. Right-click a cover for details.")
                }
            }
        case .about:
            note(Resources.versionLabel)
            note(Resources.copyright)
            note("Games run in WebKit. The Home track Night Window and the menu sounds were created for TeleOS.")
        case .teleOSLog:
            VStack(alignment: .leading, spacing: 3.5 * l.s) {
                release(
                    Resources.version, Resources.build,
                    "Use a pad for Power and Play Stats. Review older saves from compatible games.")
                release(
                    "3.0.1", "27",
                    "Comet Run now lives in MyCartridges and updates independently.")
                release(
                    "3.0.0", "21",
                    "Browse saves and storage in Settings. Move Comet Run pilots between computers.")
                release(
                    "2.1.0", "20",
                    "Install and update games from trusted shops with a pad. Try Menu haptics.")
                release(
                    "2.0.0", "19",
                    "Use Discover to save a wishlist, hear shop music and approve controller installs.")
                release(
                    "1.11.0", "18",
                    "Preview free games in the TeleOS Game Gallery or play your installed copy."
                )
                release(
                    "1.10.0", "17",
                    "Browse shops while a game is suspended. Review new games in a window.")
                release(
                    "1.9.1", "16",
                    "Comet Run racers lean into the course. Rings and fences pass smoothly out of view.")
                release(
                    "1.9.0", "15",
                    "Shop authors can validate a catalog and its game and controller listings offline.")
                release(
                    "1.8.0", "14",
                    "Fly Comet Run 4 through seven new landscapes with your existing pilot.")
                release(
                    "1.7.0", "13",
                    "Games and controllers can alert you only when a new version is ready.")
                release(
                    "1.6.0", "12",
                    "Check Mac power on Home and change shortcuts in Keyboard & Mouse.")
                release(
                    "1.5.0", "11",
                    "Add games and controllers from GitHub and review updates in Settings.")
                release(
                    "1.4.0", "10",
                    "Player 1 leads Home. Screenshots chime. Comet Run gains night races.")
                release(
                    "1.3.0", "9",
                    "Capture screenshots, try filters, sort games and add controller profiles.")
                release("1.2.1", "8", "Player lights stay in order. Press A to open All Games.")
                release(
                    "1.2.0", "7", "Switch Pro lights, sleep, game rumble and low battery alerts.")
                release(
                    "1.1.1", "6", "Unplayed games glow gold at the left of Home until you play them."
                )
                release(
                    "1.1.0", "5", "A blue dot marks updated games. Comet Run adds a solo campaign.")
                release(
                    "1.0.3", "4",
                    "Read release notes in Settings. Home now dims unavailable game logs.")
                release(
                    "1.0.2", "3", "Power puts supported controllers to sleep before TeleOS quits.")
                release("1.0.1", "2", "Change player order from Home while a game is suspended.")
                release(
                    "1.0.0", "1", "Play local games, resume from Home and track play time by day.")
            }
        case .help:
            VStack(alignment: .leading, spacing: 15 * l.s) {
                note(
                    "Use the arrows or left stick to move. Return or A selects. Escape or B goes back. I or X shows details. Press G or move down twice for All Games."
                )
                note(
                    "Suspend or resume with \(console.shortcuts[.home].map { $0.display + ", " } ?? "")⌘ Return or Home. On a pad without Home, press Menu and View together. Escape stays available to the game."
                )
                note(
                    "Take a screenshot with Capture or ⇧⌘S. Press V on Home to view it in Gallery. Capture is off in Discover and during reviews."
                )
                note(
                    "For AirPlay, choose Screen Mirroring in Control Center. Switch display modes with the mouse\(console.shortcuts[.fullScreen].map { " or " + $0.display } ?? ""). Use a window for manual imports."
                )
                note(
                    "In Discover, press X or I to save a game. Use the shoulders for previews. Press Y or M for music when choosing a shop."
                )
            }
        case .closeGame(let target, _):
            let name = console.session?.game.title ?? "the current game"
            let action = target.map { " to play \($0.title)" } ?? ""
            note("Close \(name)\(action)? Unsaved progress may be lost.")
        case .problem(_, let why): note(why)
        default: EmptyView()
        }
    }

    private func release(_ version: String, _ build: String, _ change: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 18 * l.s) {
            Text("Version \(version)").font(l.font(18, .semibold)).foregroundStyle(Color.ice)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.9)
                .frame(width: 136 * l.s, alignment: .leading)
            Text("Build \(build)").font(l.font(17, .medium)).foregroundStyle(Color.mist)
                .monospacedDigit().lineLimit(1).frame(width: 78 * l.s, alignment: .leading)
            Text(change).font(l.font(18)).lineLimit(1).minimumScaleFactor(0.9)
        }
        .accessibilityElement(children: .combine)
    }

    private func gameHeading(_ game: Cartridge) -> some View {
        HStack(spacing: 20 * l.s) {
            if let image = console.images[game.id] {
                Image(nsImage: image).resizable().scaledToFill().frame(width: 110 * l.s, height: 110 * l.s)
                    .clipShape(RoundedRectangle(cornerRadius: 15 * l.s, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 6 * l.s) {
                if console.unread.contains(game.id) {
                    HStack(spacing: 9 * l.s) {
                        UpdateDot(size: 12 * l.s)
                        Text("Unread update").font(l.font(17, .semibold))
                    }
                }
                Text(
                    [game.genre, game.playerLabel, game.developer].compactMap { $0 }.joined(separator: "  ·  ")
                )
                .font(l.font(21, .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                Text(
                    [game.version.map { "v" + $0 }, game.updated.map { "Updated " + $0 }].compactMap { $0 }
                        .joined(separator: "  ·  ")
                )
                .font(l.font(17)).foregroundStyle(Color.mist).lineLimit(1)
                if let last = console.lastPlayed[game.id] ?? console.stats.records[game.id]?.last {
                    Text(
                        "Last played \(last.formatted(date: .abbreviated, time: console.lastPlayed[game.id] == nil ? .omitted : .shortened))"
                    )
                    .font(l.font(17)).foregroundStyle(Color.ice)
                } else {
                    Text("New  ·  Never played").font(l.font(17)).foregroundStyle(Color.amber)
                }
            }
        }
    }

    private func details(_ game: Cartridge) -> some View {
        VStack(alignment: .leading, spacing: l.s * 13) {
            gameHeading(game)
            if let summary = game.summary { note(summary) }
            if let controls = game.controls { note(controls) }
        }
    }

    private func note(_ message: String) -> some View {
        Text(message).font(l.font(18, .medium)).foregroundStyle(Color.mist)
            .lineSpacing(2 * l.s).lineLimit(5).minimumScaleFactor(0.87).fixedSize(horizontal: false, vertical: true)
    }

    private var rumbleIndicator: some View {
        HStack(spacing: 4 * l.s) {
            Image(systemName: "waveform")
            Text("Rumble")
        }
        .font(l.font(15, .semibold)).foregroundStyle(Color.ice)
        .fixedSize().accessibilityElement(children: .ignore)
        .accessibilityLabel("Supports vibration")
    }

    private func batteryLabel(_ battery: PadBattery) -> some View {
        let fill: Int
        let level: String
        switch battery.level {
        case .percent(let percent):
            fill = min(100, ((percent + 12) / 25) * 25)
            level = "\(percent)%"
        case .bars(let bars):
            fill = bars * 25
            level = "\(bars)/4"
        case nil:
            fill = 0
            level = ""
        }
        let charging = battery.state == .charging
        let status = charging ? "Charging" : battery.needsCharge ? "Critical" : battery.state == .full ? "Full" : ""
        let text = [level, status].filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: l.s * 6) {
            Image(systemName: battery.level == nil ? "bolt.fill" : "battery.\(fill)percent")
            Text(text).monospacedDigit().lineLimit(1).minimumScaleFactor(0.78)
        }
        .font(l.font(16, .semibold))
        .foregroundStyle(charging ? Color.mint : battery.needsCharge ? Color.orange : Color.mist)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(text)")
    }

    private func choice(_ item: Choice, index: Int, count: Int) -> some View {
        let active = item.available(toPad: console.usingPad) && min(console.row, max(0, count - 1)) == index
        let shortcut: ShortcutAction? =
            if case .keyboardMouse = console.panel {
                ShortcutAction(rawValue: item.id)
            } else { nil }
        let shape = RoundedRectangle(cornerRadius: l.s * 15, style: .continuous)
        return HStack(spacing: 14 * l.s) {
            Button {
                if !console.settingsPath.isEmpty { console.row = index }
                item.action()
            } label: {
                HStack(spacing: 15 * l.s) {
                    if case .saveData = console.panel, let thumb = console.saves.thumbnail(at:index) {
                        PhotoThumbnail(store: console.gallery.store, photo: thumb.photo, effect: .original,
                                       size: 224, revision: thumb.revision)
                            .frame(width: 80 * l.s, height: 45 * l.s)
                            .background(Color.night, in: RoundedRectangle(cornerRadius: 7 * l.s))
                            .clipShape(RoundedRectangle(cornerRadius: 7 * l.s))
                            .accessibilityHidden(true)
                    } else if case .saveData = console.panel, let image = console.images[item.id] {
                        Image(nsImage: image).resizable().scaledToFill().frame(width: 48 * l.s, height: 48 * l.s)
                            .clipShape(RoundedRectangle(cornerRadius: 8 * l.s))
                    } else if case .library = console.panel, let image = console.images[item.id] {
                        Image(nsImage: image).resizable().scaledToFill().frame(width: 42 * l.s, height: 42 * l.s)
                            .clipShape(RoundedRectangle(cornerRadius: 7 * l.s))
                    } else {
                        Image(systemName: item.icon).font(.system(size: 22 * l.s, weight: .medium))
                            .frame(width: 32 * l.s)
                            .foregroundStyle(item.danger ? Color.pink : active ? Color.ice : Color.mist)
                    }
                    VStack(alignment: .leading, spacing: 3 * l.s) {
                        HStack(spacing: l.s * 14) {
                            Text(item.title).font(l.font(21, .semibold)).lineLimit(1).minimumScaleFactor(0.72)
                            if case .library = console.panel, console.unread.contains(item.id) {
                                UpdateDot(size: 12 * l.s).accessibilityLabel("Updated")
                            }
                            if let index = item.lights {
                                PlayerIndicators(index: index, scale: l.s)
                            }
                            if let battery = item.controller?.battery { batteryLabel(battery) }
                        }
                        if let detail = item.detail {
                            HStack(spacing: 12 * l.s) {
                                Text(detail).font(l.font(17, .medium)).foregroundStyle(Color.mist)
                                    .lineLimit(console.savePage == nil ? 1 : 2).minimumScaleFactor(0.78)
                                if item.controller?.canRumble == true { rumbleIndicator }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    if shortcut == nil {
                        if (item.desktopOnly || !item.enabled) && item.value == nil {
                            Image(systemName: "macwindow").font(l.font(19))
                        } else if let value = item.value {
                            Text(value).font(l.font(18, .semibold)).monospacedDigit().lineLimit(1)
                                .minimumScaleFactor(0.69)
                                .foregroundStyle(active ? Color.ice : Color.mist)
                        } else {
                            Image(systemName: "chevron.right").font(l.font(15, .bold)).opacity(0.6)
                        }
                    }
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // A hint on the entire row replaces the distinct tooltips of
            // the shortcut recorder, clear button and reset button.
            .help(
                item.desktopOnly
                    ? "Mouse or keyboard in windowed mode"
                    : item.enabled ? item.title : item.value ?? "Available in windowed mode"
            )
            if let shortcut {
                ShortcutControls(console: console, action: shortcut, edit: item.action, l: l)
            }
        }
        .padding(.horizontal, 18 * l.s)
        .frame(height: rowHeight(item) * l.s)
        .background(shape.fill(active ? Color.ice.opacity(0.14) : .white.opacity(0.065)))
        .overlay(shape.strokeBorder(active ? Color.ice : .clear, lineWidth: 2.4 * l.s).allowsHitTesting(false))
        .disabled(!item.enabled)
        .saturation(item.enabled ? 1 : 0)
        .opacity(item.available(toPad: console.usingPad) ? 1 : 0.60)
        .onHover { over in
            if over && item.enabled && console.pointerNavigation && console.row != index && console.recording == nil
            {
                console.row = index
            }
        }
    }
}

struct ReaderScreen: View {
    @ObservedObject var log: LogReader
    let l: Layout
    let resume: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 24 * l.s) {
                Button {
                    log.dismiss?()
                } label: {
                    Label("Home", systemImage: "house.fill")
                }
                if log.canGoBack {
                    Button {
                        log.view.goBack()
                    } label: {
                        Image(systemName: "chevron.backward")
                    }.accessibilityLabel("Back")
                }
                Spacer()
                Text(log.game.title + "  ·  Developer Log").lineLimit(1).minimumScaleFactor(0.7)
                Spacer()
                if log.loading { ProgressView().controlSize(.small) }
                Button {
                    log.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Reload from disk").accessibilityLabel("Reload from disk")
                Button {
                    log.play?(nil)
                } label: {
                    Label(resume ? "Resume" : "Play", systemImage: "play.fill")
                }
                .foregroundStyle(Color.ice)
            }
            .font(l.font(20, .semibold)).buttonStyle(.plain)
            .padding(.horizontal, l.margin)
            .frame(height: max(68 * l.s, 55))
            .padding(.top, 16)
            if let error = log.error {
                Spacer()
                Text(error).font(l.font(22)).padding()
                Button("Try Again") { log.reload() }.font(l.font(20))
                Spacer()
            } else {
                ReaderView(log: log)
            }
        }
        .frame(width: l.w, height: l.h).background(Color.night)
    }
}

private struct ReaderView: NSViewRepresentable {
    let log: LogReader
    func makeNSView(context: Context) -> NSView {
        DispatchQueue.main.async {
            log.resize(to: log.view.bounds.size)
            log.view.window?.makeFirstResponder(log.view)
        }
        return log.view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
