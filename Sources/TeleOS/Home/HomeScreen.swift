import AppKit
import CartridgeKit
import SwiftUI

struct Layout {
    let size: CGSize
    var w: CGFloat { size.width }
    var h: CGFloat { size.height }
    var s: CGFloat { min(w / 1440, h / 810) }
    var margin: CGFloat { max(w * 0.064, (w - s * 1640) / 2) }
    var tile: CGFloat { 264 * s }
    var gap: CGFloat { 37 * s }
    var step: CGFloat { tile + gap }
    var visible: Int { max(1, Int((w - margin * 2 + gap) / step)) }
    func font(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size * s, weight: weight, design: .rounded)
    }
}

extension Color {
    static let ice = Color(red: 0.45, green: 0.98, blue: 1)
    static let mist = Color(red: 0.80, green: 0.88, blue: 1)
    static let amber = Color(red: 1, green: 0.78, blue: 0.38)
    static let lowPower = Color(red: 1, green: 0.40, blue: 0.41)
    static let night = Color(red: 0.025, green: 0.038, blue: 0.145)
    static let padColors: [Color] = [.ice, Color(red: 0.75, green: 0.60, blue: 1), .green, .yellow]
}

private enum Art {
    static let sky = NSImage(contentsOf: Resources.root.appendingPathComponent("Twilight.png")) ?? NSImage()
    static let mark = NSImage(contentsOf: Resources.root.appendingPathComponent("Mark.png")) ?? NSImage()
}

/// Sweep a narrow highlight through the glyph, leaving the compass and
/// focus ring still. Removing this layer also stops the repeating animation.
private struct ArrivalShimmer: View {
    var body: some View {
        GeometryReader { box in
            LinearGradient(
                colors: [.clear, .white.opacity(0.62), .clear], startPoint: .leading, endPoint: .trailing
            )
            .rotationEffect(.degrees(18))
            .phaseAnimator([false, true]) { shine, passing in
                shine.offset(x: box.size.width * (passing ? 1.2 : -1.2))
            } animation: { passing in
                passing ? .linear(duration: 1.05).delay(3) : nil
            }
        }
        .mask(Image(systemName: "sparkles"))
        .accessibilityHidden(true)
    }
}

struct HomeScreen: View {
    @ObservedObject var console: Console
    @ObservedObject var hub: ControllerHub
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @Environment(\.controlActiveState) private var activeState
    var reduced: Bool { systemReduced || console.reducedMotion }

    var body: some View {
        GeometryReader { geometry in
            let l = Layout(size: geometry.size)
            ZStack {
                if let log = console.reader {
                    ReaderScreen(log: log, l: l, resume: console.session?.game.id == log.game.id)
                        .id(ObjectIdentifier(log))
                } else {
                    sky(l)
                    if let progress = console.software.installing {
                        VStack(spacing: 20 * l.s) {
                            ProgressView().controlSize(.large)
                            Text(progress).font(l.font(28, .semibold))
                            Text(
                                console.shops.controllerPrompt == nil
                                    ? "Keep TeleOS open until the installation finishes."
                                    : "Press B or Esc to cancel before installation finishes."
                            )
                            .font(l.font(20)).foregroundStyle(Color.mist)
                        }.padding(32 * l.s).background(
                            .black.opacity(0.58), in: RoundedRectangle(cornerRadius: 27 * l.s))
                    } else if let message = console.shutdownMessage {
                        VStack(spacing: 23 * l.s) {
                            Image(systemName: "power").font(l.font(59, .light)).foregroundStyle(Color.ice)
                            Text("Shutting down TeleOS").font(l.font(37, .semibold))
                            Text(message).font(l.font(22)).foregroundStyle(Color.mist)
                            ProgressView().controlSize(.regular)
                        }
                        .shadow(color: .black, radius: 8 * l.s)
                    } else if console.state == .loading || console.state == .stopping {
                        transitionScreen(l)
                    } else if console.inSettings {
                        SettingsScreen(console: console, l: l)
                    } else if case .teleOSLog = console.panel {
                        TeleOSDeveloperLog(console: console, l: l)
                    } else if case .shops = console.panel {
                        ShopScreen(console: console, store: console.shops, l: l)
                            .transition(.identity)
                    } else if case .gallery = console.panel {
                        GalleryScreen(console: console, gallery: console.gallery, l: l)
                    } else if case .stats = console.panel {
                        StatsScreen(console: console, stats: console.stats, l: l)
                    } else {
                        home(l)
                            .allowsHitTesting(console.panel == nil)
                            .accessibilityHidden(console.panel != nil)
                        if console.panel != nil {
                            PanelScreen(console: console, hub: hub, paired: console.paired, l: l)
                                .transition(.opacity)
                        }
                    }
                }
            }
            .frame(width: l.w, height: l.h)
            .clipped()
            .animation(reduced ? nil : .easeOut(duration: 0.14), value: console.panel != nil)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    private func sky(_ l: Layout) -> some View {
        ZStack {
            Color.night
            Image(nsImage: Art.sky)
                .resizable().interpolation(.high)
                .scaledToFill()
                .frame(width: l.w, height: l.h, alignment: .trailing)
                .clipped()
            LinearGradient(
                stops: [
                    .init(color: Color.night.opacity(0.16), location: 0),
                    .init(color: .clear, location: 0.54),
                    .init(color: Color.night.opacity(0.52), location: 0.79),
                    .init(color: Color.night.opacity(0.88), location: 1),
                ],
                startPoint: .top, endPoint: .bottom)
            if !reduced && console.atHome && console.panel == nil {
                Starlight().allowsHitTesting(false).accessibilityHidden(true)
            }
        }.ignoresSafeArea()
    }

    private func home(_ l: Layout) -> some View {
        ZStack(alignment: .topLeading) {
            header(l)
                .frame(width: l.w - 2 * l.margin)
                .position(x: l.w / 2, y: l.h * 0.093)
            heading(l)
                .frame(width: l.w - 2 * l.margin, alignment: .leading)
                .position(x: l.w / 2, y: l.h * 0.215)
            shelf(l)
                .position(x: l.w / 2, y: l.h * 0.455)
            tools(l)
                .position(x: l.w / 2, y: l.h * 0.762)
            footer(l)
                .frame(width: l.w - 2 * l.margin)
                .position(x: l.w / 2, y: l.h * 0.932)
        }
    }

    private func header(_ l: Layout) -> some View {
        HStack(spacing: l.s * 13) {
            Image(nsImage: Art.mark).resizable().interpolation(.high).scaledToFit()
                .frame(width: 64 * l.s, height: 64 * l.s)
                .accessibilityHidden(true)
            Text("TeleOS").font(l.font(36, .bold)).tracking(-1 * l.s)
            if console.software.count > 0 {
                Button {
                    console.present(.updates)
                } label: {
                    Label(console.software.badge, systemImage: "arrow.down.circle.fill")
                        .font(l.font(18, .bold))
                        .padding(.horizontal, 15 * l.s).padding(.vertical, 8 * l.s)
                        .foregroundStyle(Color.night)
                        .background(Color(red: 1, green: 0.83, blue: 0.47), in: Capsule())
                }.buttonStyle(.plain).help("Review in Settings → Updates")
                    .accessibilityLabel(console.software.badge + " available. Open Updates.")
            }
            Spacer()
            if let message = console.toast {
                Text(message).font(l.font(18, .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.horizontal, l.s * 20).padding(.vertical, l.s * 11)
                    .background(Color.night.opacity(0.87), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.27)))
                    .layoutPriority(-1)
                    .allowsHitTesting(false)
                Spacer()
            }
            HStack(spacing: 30 * l.s) {
                Button {
                    console.toggleMusic()
                } label: {
                    Image(systemName: console.music > 0 ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.system(size: 23 * l.s, weight: .medium))
                        .frame(width: l.s * 32, height: l.s * 42)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(console.music > 0 ? "Mute home music" : "Play home music")
                .accessibilityLabel(console.music > 0 ? "Mute home music" : "Play home music")
                Button {
                    console.perform(.controllers)
                } label: {
                    VStack(spacing: 4 * l.s) {
                        Image(systemName: "gamecontroller.fill").font(.system(size: l.s * 26))
                        HStack(spacing: 3 * l.s) {
                            ForEach(0..<4, id: \.self) { index in
                                Capsule().fill(
                                    hub.players[index] == nil ? .white.opacity(0.32) : Color.padColors[index]
                                )
                                .frame(width: l.s * 6.5, height: l.s * 4.5)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(console.shortcutHint(.controllers))
                .accessibilityLabel("\(hub.players.compactMap { $0 }.count) of 4 controllers connected")
                Rectangle().fill(.white.opacity(0.27)).frame(width: max(1, 1.3 * l.s), height: 31 * l.s)
                HostPowerIndicator(power: console.hostPower, l: l)
                TimelineView(.everyMinute) { time in
                    Text(time.date, format: .dateTime.hour().minute())
                        .font(l.font(27, .semibold)).monospacedDigit()
                }
                Button {
                    console.requestPowerOff()
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 24 * l.s, weight: .semibold))
                        .foregroundStyle(Color(red: 1, green: 0.76, blue: 0.8))
                        .frame(width: 46 * l.s, height: 46 * l.s)
                        .background(.white.opacity(0.10), in: Circle())
                        .overlay(Circle().strokeBorder(console.tool == .power ? Color.ice : .white.opacity(0.23),
                                                       lineWidth: (console.tool == .power ? 3 : 1.3) * l.s))
                        .scaleEffect(console.tool == .power ? 1.12 : 1)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!console.canPowerOff)
                .accessibilityLabel("Power Off TeleOS")
                .accessibilityAddTraits(console.tool == .power ? .isSelected : [])
                .help("Power Off TeleOS  ·  P")
            }
        }
        .shadow(color: .black.opacity(0.26), radius: l.s * 5, y: l.s * 2)
    }

    @ViewBuilder private func heading(_ l: Layout) -> some View {
        HStack(spacing: 20 * l.s) {
            if let game = console.selected {
                Text(game.title)
                    .font(l.font(39, .semibold)).tracking(-0.75 * l.s)
                    .lineLimit(1).minimumScaleFactor(0.59)
                    .layoutPriority(1)
                HStack(spacing: 15 * l.s) {
                    Rectangle().fill(.white.opacity(0.35)).frame(width: 1.3 * l.s, height: 24 * l.s)
                    if let genre = game.genre {
                        Text(genre)
                        Circle().fill(.white.opacity(0.6)).frame(width: 4.5 * l.s, height: 4.5 * l.s)
                    }
                    HStack(spacing: 7 * l.s) {
                        Image(systemName: game.players.upperBound == 1 ? "person.fill" : "person.2.fill")
                            .font(.system(size: 16 * l.s))
                        Text(game.playerLabel)
                    }
                }
                .font(l.font(19, .medium)).foregroundStyle(Color.mist)
                .fixedSize()
            } else {
                Text(console.card == console.allGamesCard ? HomeTool.allGames.name : "Add Game")
                    .font(l.font(39, .semibold))
            }
        }
        .frame(maxWidth: l.w * 0.78, alignment: .leading)
        .shadow(color: .black.opacity(0.4), radius: 4 * l.s, y: 2 * l.s)
    }

    private func shelf(_ l: Layout) -> some View {
        let total = console.addGameCard + 1
        let start = max(0, min(console.card - (l.visible - 1) / 2, total - l.visible))
        return HStack(spacing: l.gap) {
            ForEach(0..<total, id: \.self) { index in
                let item = console.gameOnShelf(at: index)
                let library = index == console.allGamesCard
                let label = item?.title ?? (library ? HomeTool.allGames.name : "Add Game")
                let focus = index == console.card && console.tool == nil
                let sleeping = item != nil && item?.id == console.session?.game.id && console.suspended
                let unread = item.map { console.unread.contains($0.id) } ?? false
                let unplayed = item.map { console.lastPlayed[$0.id] == nil } ?? false
                GameCover(
                    game: item, image: item.flatMap { console.images[$0.id] }, l: l,
                    focus: focus, sleeping: sleeping, library: library, unread: unread, unplayed: unplayed,
                    pulse: !reduced && console.atHome && console.panel == nil && index >= start
                        && index < start + l.visible
                )
                .contentShape(RoundedRectangle(cornerRadius: 28 * l.s))
                .onHover { console.hoverCard(index, over: $0) }
                .onTapGesture {
                    console.focusCard(index)
                    console.startSelected()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(label)
                .accessibilityValue(
                    [
                        sleeping ? "Suspended" : focus ? "Selected" : nil,
                        unplayed ? "New, never played" : nil, unread ? "Updated" : nil,
                    ]
                    .compactMap { $0 }.joined(separator: ", ")
                )
                .accessibilityAction {
                    console.focusCard(index)
                    console.startSelected()
                }
                .help(label)
                .contextMenu {
                    if let item {
                        Button("Game Details") {
                            console.focusCard(index)
                            console.present(.details)
                        }
                        Button("Developer Log") {
                            console.focusCard(index)
                            console.openLog()
                        }
                        .disabled(item.logURL == nil)
                        if !unread {
                            Button("Mark as Unread") { console.markUnread(item) }
                        }
                        if sleeping { Button("Close Game…") { console.requestClose() } }
                    }
                }
                .zIndex(focus ? 1 : 0)
            }
        }
        .fixedSize()
        .offset(x: l.margin - CGFloat(start) * l.step)
        .frame(width: l.w, height: l.tile + 92 * l.s, alignment: .leading)
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.035),
                    .init(color: .black, location: 0.96),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .leading, endPoint: .trailing)
        )
        .animation(reduced ? nil : .snappy(duration: 0.27), value: start)
        .animation(reduced ? nil : .easeOut(duration: 0.16), value: console.card)
        .animation(reduced ? nil : .easeOut(duration: 0.16), value: console.tool)
    }

    private func tools(_ l: Layout) -> some View {
        HStack(spacing: 18 * l.s) {
            ForEach(HomeTool.shortcuts, id: \.self) { item in
                let enabled = console.isToolEnabled(item)
                let keyboardOnly = item == .fullScreen && console.usingPad
                let active = enabled && console.tool == item && !keyboardOnly
                let full = item == .fullScreen && console.isFullscreen
                Button {
                    console.perform(item)
                } label: {
                    VStack(spacing: 11 * l.s) {
                        ZStack {
                            Circle().fill(Color(red: 0.06, green: 0.1, blue: 0.32).opacity(0.8))
                            Circle().fill(
                                LinearGradient(
                                    colors: [
                                        .white.opacity(active ? 0.38 : 0.20),
                                        .white.opacity(0.03),
                                    ], startPoint: .top, endPoint: .bottom))
                            Circle().stroke(.white.opacity(0.29), lineWidth: 1.4 * l.s)
                            Image(systemName: full ? "arrow.down.right.and.arrow.up.left" : item.icon)
                                .font(.system(size: 31 * l.s, weight: .medium))
                                .foregroundStyle(toolColor(item))
                            if active {
                                Circle().stroke(Color.ice, lineWidth: 3 * l.s).padding(-5 * l.s)
                                    .shadow(color: .cyan, radius: 8 * l.s)
                            }
                            if item == .shops, let notice = console.shops.homeNotice {
                                Image(systemName: "sparkles").foregroundStyle(.mint)
                                    .overlay {
                                        if !reduced, console.atHome, console.panel == nil,
                                            !console.interactive || activeState != .inactive
                                        {
                                            ArrivalShimmer()
                                        }
                                    }
                                    .font(l.font(24, .bold))
                                    .shadow(color: .night, radius: 2 * l.s)
                                    .offset(x: 32 * l.s, y: -28 * l.s).accessibilityLabel(notice)
                            }
                        }
                        .frame(width: 79 * l.s, height: 79 * l.s)
                        .scaleEffect(active ? 1.06 : 1)
                        .shadow(color: Color.night.opacity(0.55), radius: l.s * 9, y: l.s * 3)
                        Text(full ? "Windowed" : item.name).font(l.font(20, .semibold))
                            .shadow(color: .black, radius: 5 * l.s)
                    }
                    .frame(width: 143 * l.s).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .saturation(enabled ? 1 : 0)
                .opacity(keyboardOnly ? 0.42 : 1)
                .help(toolHelp(item))
                .onHover { over in
                    if over && enabled && console.pointerNavigation && console.panel == nil {
                        console.focusTool(item)
                    }
                }
            }
        }.animation(reduced ? nil : .easeOut(duration: 0.16), value: console.tool)
    }

    private func toolColor(_ item: HomeTool) -> Color {
        switch item {
        case .controllers, .allGames, .power: return .ice
        case .gallery: return Color(red: 0.96, green: 0.79, blue: 1)
        case .stats: return Color(red: 1, green: 0.81, blue: 0.47)
        case .shops: return Color(red: 0.49, green: 1, blue: 0.87)
        case .settings: return Color(red: 0.75, green: 0.83, blue: 1)
        case .fullScreen: return Color(red: 0.68, green: 1, blue: 0.85)
        }
    }

    private func toolHelp(_ item: HomeTool) -> String {
        switch item {
        case .fullScreen: return console.shortcutHint(.fullScreen)
        case .controllers: return console.shortcutHint(.controllers)
        case .shops: return console.shortcutHint(.shops)
        case .settings: return console.shortcutHint(.settings)
        case .gallery: return "View screenshots and try filters (V)"
        default: return item.name
        }
    }

    private func footer(_ l: Layout) -> some View {
        let pad = console.usingPad
        let libraryFocus = console.tool == .allGames
        let resume = console.suspended && console.selected?.id == console.session?.game.id
        let addLabel = pad ? HomeTool.shops.name : "Add"
        return VStack(spacing: 18 * l.s) {
            Rectangle().fill(.white.opacity(0.28)).frame(height: max(1, l.s))
            HStack(spacing: l.s * 33) {
                Button {
                    console.perform(.allGames)
                } label: {
                    HStack(spacing: 11 * l.s) {
                        Image(systemName: HomeTool.allGames.icon).font(.system(size: l.s * 18))
                        Text(HomeTool.allGames.name)
                        Text("\(console.games.count)").font(l.font(16, .bold)).monospacedDigit()
                            .padding(.horizontal, 9 * l.s).padding(.vertical, 1.5 * l.s)
                            .background(.white.opacity(0.16), in: Capsule())
                    }
                    .background {
                        if libraryFocus {
                            RoundedRectangle(cornerRadius: 12 * l.s, style: .continuous)
                                .fill(Color.ice.opacity(0.14)).padding(-6 * l.s)
                        }
                    }
                    .overlay {
                        if libraryFocus { SelectionRing(radius: 15 * l.s, l: l) }
                    }
                    .scaleEffect(libraryFocus ? 1.04 : 1)
                    .animation(reduced ? nil : .easeOut(duration: 0.16), value: libraryFocus)
                }
                .help("All Games  ·  G")
                .accessibilityAddTraits(libraryFocus ? .isSelected : [])
                .onHover { over in
                    if over && console.pointerNavigation && console.atHome && console.panel == nil {
                        console.focusTool(.allGames)
                    }
                }
                Spacer()
                if pad && console.tool == nil {
                    Legend(l: l, pad: true, key: "↑", label: "Power") { console.focusTool(.power) }
                }
                if console.suspended {
                    Legend(l: l, pad: pad, key: pad ? "Y" : "⌫", label: "Close Game") { console.requestClose() }
                }
                if console.selected != nil {
                    Legend(l: l, pad: pad, key: pad ? "X" : "I", label: "Details") { console.present(.details) }
                }
                Legend(
                    l: l, pad: pad, key: pad ? "A" : "↵",
                    label: console.tool == .power ? "Power Off" : console.tool != nil || console.card == console.allGamesCard
                        ? "Select" : console.selected == nil ? addLabel : resume ? "Resume" : "Play"
                ) {
                    console.handle(.select)
                }
            }
            .font(l.font(20, .semibold))
            .buttonStyle(.plain)
        }
    }

    private func transitionScreen(_ l: Layout) -> some View {
        VStack(spacing: 24 * l.s) {
            if let item = console.session?.game {
                GameCover(game: item, image: console.images[item.id], l: l, focus: false, sleeping: false)
                Text(console.state == .loading ? "Starting \(item.title)…" : "Closing \(item.title)…")
                    .font(l.font(32, .semibold)).shadow(radius: 6)
            }
            ProgressView().controlSize(.regular)
            if console.state == .loading {
                Button("Cancel") { console.home() }.font(l.font(20)).buttonStyle(.plain)
            }
        }
    }
}

private struct HostPowerIndicator: View {
    let power: HostPower
    let l: Layout

    @ViewBuilder var body: some View {
        switch power {
        case .unknown: EmptyView()
        case .desktop: indicator("powerplug.fill", "Mac on external power")
        case .external(_, let charging):
            indicator(
                charging ? "bolt.fill" : "powerplug.fill", charging ? "Mac charging" : "Mac on external power")
        case .battery(let percent):
            let level = min(100, ((percent + 12) / 25) * 25)
            indicator("battery.\(level)percent", power.severity == .red ? "Mac battery low" : "Mac battery")
        }
    }

    private func indicator(_ icon: String, _ description: String) -> some View {
        let text = description + (power.percent.map { ", \($0)%" } ?? "")
        return HStack(spacing: 7 * l.s) {
            Image(systemName: icon).font(.system(size: 22 * l.s, weight: .medium))
            if let percent = power.percent {
                Text("\(percent)%").font(l.font(21, .semibold)).monospacedDigit()
            }
        }
        .foregroundStyle(power.severity == .red ? Color.lowPower : power.severity == .amber ? .amber : .white)
        .shadow(color: .black.opacity(0.68), radius: 1.8 * l.s, y: l.s)
        .fixedSize().help(text)
        .accessibilityRepresentation { Text(text) }
    }
}

struct UpdateDot: View {
    let size: CGFloat
    var body: some View {
        Circle()
            .fill(
                LinearGradient(
                    colors: [Color(red: 0.45, green: 0.87, blue: 1), .blue],
                    startPoint: .top, endPoint: .bottom)
            )
            .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: size * 0.08))
            .background(Circle().fill(Color.night.opacity(0.86)).padding(-size * 0.13))
            .shadow(color: .blue, radius: size * 0.48)
            .frame(width: size, height: size)
            .allowsHitTesting(false)
    }
}

private struct GameCover: View {
    let game: Cartridge?
    let image: NSImage?
    let l: Layout
    let focus: Bool
    let sleeping: Bool
    var library = false
    var unread = false
    var unplayed = false
    var pulse = false

    var body: some View {
        let radius = 28 * l.s
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
            } else if let game {
                LinearGradient(colors: [.indigo, .blue, .cyan], startPoint: .bottomLeading, endPoint: .topTrailing)
                Text(game.title).font(l.font(34, .bold)).multilineTextAlignment(.center).padding(20 * l.s)
            } else if library {
                LinearGradient(
                    colors: [Color(red: 0.15, green: 0.36, blue: 0.59), .night, .indigo.opacity(0.58)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 18 * l.s) {
                    Image(systemName: HomeTool.allGames.icon).font(.system(size: 58 * l.s))
                        .foregroundStyle(LinearGradient(colors: [.ice, .mint], startPoint: .top, endPoint: .bottom))
                        .shadow(color: .cyan.opacity(0.36), radius: 12 * l.s)
                    Text(HomeTool.allGames.name).font(l.font(22, .semibold))
                }
            } else {
                LinearGradient(
                    colors: [.white.opacity(0.14), .white.opacity(0.045)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
                Color.night.opacity(0.20)
                VStack(spacing: 18 * l.s) {
                    Image(systemName: "plus").font(.system(size: 50 * l.s, weight: .light))
                    Text("Add Game").font(l.font(22, .semibold))
                }.foregroundStyle(.white.opacity(0.89))
            }
        }
        .frame(width: l.tile, height: l.tile)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(image == nil ? 0.33 : 0.25), lineWidth: 1.7 * l.s))
        .shadow(color: .black.opacity(0.32), radius: 17 * l.s, y: 10 * l.s)
        .overlay {
            if unplayed {
                // Hug the art so the wider cyan selection ring stays visible.
                let glow = shape.strokeBorder(Color.amber, lineWidth: 2.5 * l.s)
                    .shadow(color: .orange.opacity(0.88), radius: 4 * l.s)
                    .shadow(color: .amber.opacity(0.57), radius: 10 * l.s)
                    .allowsHitTesting(false)
                if pulse {
                    // A display-mode change can resize Home mid-pulse.
                    // Discard the animator's previous stroke geometry.
                    glow.phaseAnimator([false, true]) { edge, bright in
                        edge.opacity(bright ? 0.96 : 0.54)
                    } animation: { _ in
                        .easeInOut(duration: 1.7)
                    }
                    .id(l.tile)
                } else {
                    glow.opacity(0.76)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if unread { UpdateDot(size: 17 * l.s).padding(13 * l.s) }
        }
        .overlay(alignment: .topLeading) {
            if sleeping {
                Label("Suspended", systemImage: "pause.fill")
                    .font(l.font(16, .bold)).padding(.vertical, 7 * l.s).padding(.horizontal, 13 * l.s)
                    .background(Color.night.opacity(0.93), in: Capsule()).padding(14 * l.s)
            }
        }
        .overlay {
            if focus { SelectionRing(radius: radius + 9 * l.s, l: l) }
        }
        .scaleEffect(focus ? 1.04 : 1)
    }
}

private struct SelectionRing: View {
    let radius: CGFloat
    let l: Layout
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .stroke(
                LinearGradient(
                    colors: [.white, .ice, Color.cyan, .ice, .white],
                    startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 4.4 * l.s
            )
            .padding(-8 * l.s)
            .shadow(color: Color.ice.opacity(0.85), radius: 9 * l.s)
            .shadow(color: Color.blue.opacity(0.5), radius: 20 * l.s)
            .allowsHitTesting(false)
    }
}

struct Legend: View {
    let l: Layout
    let pad: Bool
    let key: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10 * l.s) {
                Text(key)
                    .font(
                        key == "I" ? .system(size: 18 * l.s, weight: .bold, design: .monospaced) : l.font(18, .bold)
                    )
                    .foregroundStyle(Color.night)
                    .frame(width: (pad ? 29 : 36) * l.s, height: 29 * l.s)
                    .background(.white.opacity(0.93), in: RoundedRectangle(cornerRadius: (pad ? 15 : 7) * l.s))
                Text(label)
            }.contentShape(Rectangle())
        }
    }
}
