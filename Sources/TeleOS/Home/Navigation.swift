import AppKit
import CartridgeKit

// Time is monotonic. The first player can yield the remote by simply
// stopping for a moment. A missing first seat never locks out the others.
struct NavigationPriority {
    private var desktopUntil = -TimeInterval.infinity
    private var firstUntil = -TimeInterval.infinity

    mutating func desktop(at now: TimeInterval, motion: Bool) {
        desktopUntil = max(desktopUntil, now + (motion ? 0.4 : 0.9))
    }

    mutating func accepts(_ player: Int, at now: TimeInterval, hasFirst: Bool, choosingSeat: Bool) -> Bool {
        if now < desktopUntil { return false }
        guard player != 0 else {
            firstUntil = now + 2
            return true
        }
        return choosingSeat || !hasFirst || now >= firstUntil
    }
}

@MainActor
extension Console {
    func desktopInput(motion: Bool = false) {
        if shops.controllerPrompt != nil {
            if !motion { shops.cancelControllerConsent() }
            return
        }
        if usingPad {
            usingPad = false
            if case .stats = panel { stats.focus = .calendar }
        }
        guard state == .home else { return }
        navigationPriority.desktop(at: ProcessInfo.processInfo.systemUptime, motion: motion)
        // Stop repeating immediately even if the next timer tick is late.
        for i in hub.players.indices { hub.cancelRepeat(player: i) }
        if host?.playerHint.player != nil { host?.playerHint.clear() }
    }

    func pad(_ action: ConsoleAction, player: Int) {
        guard !installing, !software.reviewing, host?.window?.attachedSheet == nil else { return }
        // Capture never operates a panel, even when that panel ignores pad navigation.
        if action == .capture {
            handle(.capture, fromController: true)
            return
        }
        guard !poweringOff else { return }
        if case .testPad = panel, action != .home { return }
        let choosingSeat: Bool
        if case .order = panel { choosingSeat = action == .details } else { choosingSeat = false }
        if state == .home,
            !navigationPriority.accepts(
                player, at: ProcessInfo.processInfo.systemUptime,
                hasFirst: hub.players[0] != nil, choosingSeat: choosingSeat)
        {
            hub.cancelRepeat(player: player)
            if player != 0 && hub.players[0] != nil && usingPad {
                host?.playerHint.show(player, reduced: reducedMotion)
            }
            return
        }
        if !usingPad { usingPad = true }
        if !testing { NSCursor.setHiddenUntilMouseMoves(true) }
        let feedback = menuFeedback(for: action, player: player)
        defer { feedback?() }
        if action == .home, host?.playerHint.player == player, state == .playing || state == .home {
            home()
            showOrder(focus: player)
            return
        }
        if state == .home && host?.playerHint.player == player { host?.playerHint.clear() }
        if case .order = panel, action == .details {
            changeOrder(from: player, to: 0)
            return
        }
        handle(action, fromController: true)
    }

    func handle(_ action: ConsoleAction, fromController: Bool = false) {
        guard !installing, !software.reviewing, host?.window?.attachedSheet == nil else { return }
        guard !poweringOff else { return }
        if action == .capture {
            host?.takeScreenshot()
            return
        }
        if recording != nil && action != .home {
            if action == .back { cancelRecording() }
            return
        }
        if case .saveData = panel {
            if action == .previous || action == .next {
                row = min(max(0, row + (action == .previous ? -5 : 5)), max(0, choices.count - 1))
                audio.play(.move)
                return
            }
            if action == .home { saves.cancel() }
        }
        resetPointer()
        if browsingShops, action != .home {
            shops.handle(action, fromController: fromController)
            return
        }
        if case .teleOSLog = panel, action != .home {
            switch action {
            case .back, .select: dismissPanel()
            case .left, .up: showRelease(releaseIndex - 1)
            case .right, .down: showRelease(releaseIndex + 1)
            case .previous: showRelease(max(0, releaseIndex - 5))
            case .next: showRelease(min(TeleOSRelease.all.count - 1, releaseIndex + 5))
            default: break
            }
            return
        }
        if case .gallery = panel, action != .home {
            if gallery.handle(action) {
                dismissPanel()
            } else {
                audio.play(action == .back ? .back : action == .select ? .select : .move)
            }
            return
        }
        if case .stats = panel, action != .home {
            if action == .back && (!fromController || stats.focus == .calendar) {
                dismissPanel()
            } else {
                let oldFocus = stats.focus
                stats.handle(action, fromController: fromController)
                if fromController && (oldFocus == .calendar) != (stats.focus == .calendar) { hub.releaseInputs() }
                audio.play(action == .back ? .back : action == .select ? .select : .move)
            }
            return
        }
        if atHome, inSettings, action != .home {
            handleSettings(action, fromController: fromController)
            return
        }
        if action == .previous {
            handle(.left, fromController: fromController)
            return
        }
        if action == .next {
            handle(.right, fromController: fromController)
            return
        }
        if let reader {
            reader.handle(action)
            return
        }
        if action == .home {
            if suspended && panel == nil { resume() } else { home() }
            return
        }
        if state == .loading && action == .back {
            home()
            return
        }
        guard atHome else { return }
        if panel != nil {
            handlePanel(action, fromController: fromController)
            return
        }
        // A keyboard or mouse may have left focus on the display control.
        // A gamepad must never inherit that ability, even for a single press.
        if fromController && tool == .fullScreen {
            focusTool(.settings)
            if [.select, .right, .left].contains(action) { return }
        }
        let available = HomeTool.shortcuts.filter { isToolEnabled($0, fromController: fromController) }
        if tool == .power {
            switch action {
            case .down, .back: focusTool(nil)
            case .select: requestPowerOff(fromController: fromController)
            default: break
            }
            return
        }
        if tool == .allGames {
            switch action {
            case .up, .back:
                focusTool(available.contains(lastShortcut) ? lastShortcut : available.first)
                return
            case .down, .left, .right: return
            default: break
            }
        }
        switch action {
        case .up:
            focusTool(tool == nil && fromController ? .power : nil)
            hub.releaseInputs()
        case .down:
            focusTool(tool == nil ? available.first : .allGames)
            hub.releaseInputs()
        case .left, .right:
            let step = action == .left ? -1 : 1
            if let tool, let index = available.firstIndex(of: tool) {
                focusTool(available[max(0, min(available.count - 1, index + step))])
            } else {
                focusCard(card + step)
            }
        case .select:
            if let tool {
                perform(tool, fromController: fromController)
            } else {
                startSelected(fromController: fromController)
            }
        case .back:
            if tool != nil { focusTool(nil) } else if suspended { resume() } else if card != 0 { focusCard(0) }
        case .details:
            if selected != nil { present(.details) }
        case .close: requestClose()
        case .home, .previous, .next, .capture: break
        }
    }

    func focusTool(_ new: HomeTool?) {
        guard new != tool else { return }
        if let new, !isToolEnabled(new) { return }
        tool = new
        audio.play(.move)
    }

    func focusCard(_ index: Int) {
        let next = min(addGameCard, max(0, index))
        guard tool != nil || card != next else { return }
        card = next
        tool = nil
        audio.play(.move)
    }

    func perform(_ item: HomeTool, fromController: Bool = false) {
        guard atHome, panel == nil, isToolEnabled(item, fromController: fromController) else { return }
        tool = item
        switch item {
        case .controllers: present(.controllers)
        case .gallery: present(.gallery)
        case .stats: present(.stats)
        case .shops: openShops()
        case .settings: present(.settings)
        case .allGames: present(.library)
        case .power: requestPowerOff(fromController: fromController)
        case .fullScreen:
            audio.play(.select)
            host?.toggleFullscreen()
        }
    }

    func requestClose() {
        if reader != nil {
            closeLog()
            return
        }
        if state == .loading {
            closeGame()
            return
        }
        if state == .playing { home() }
        if suspended { present(.closeGame(launch: nil, fragment: nil)) }
    }

    func showRelease(_ index: Int) {
        guard case .teleOSLog = panel, TeleOSRelease.all.indices.contains(index),
            index != releaseIndex, !changingMode
        else { return }
        releaseIndex = index
        audio.play(.move)
    }

    func present(_ value: Panel) {
        guard atHome else { return }
        resetPointer()
        prepareSettings(for: value)
        // A new sheet starts fresh. Back restores its parent's list instead.
        settingsOffsets[.list(settingsPath.count)] = nil
        calendarReturn = nil
        if case .updates = value { software.refresh(online: false) }
        if case .stats = value { stats.open(games) }
        if case .gallery = value { gallery.open() }
        if case .teleOSLog = value { releaseIndex = 0 }
        panel = value
        row = choices.firstIndex(where: { $0.available(toPad: usingPad) }) ?? 0
        toast = nil
        hub.releaseInputs()
        audio.play(.select)
    }

    func dismissPanel() {
        resetPointer()
        if case .saveData = panel, saves.back() { return }
        if restoreSettingsParent() {
            audio.play(.back)
            return
        }
        var returnRow = 0
        switch panel {
        case .saveData:
            panel = saves.caller
            returnRow = choices.firstIndex { $0.id == "saveData" } ?? 0
        case .closeGame where returnToShop:
            panel = .shops
            shops.loadVisible()
            shops.changedPage()
        case .addGame(fromLibrary: true):
            panel = .library
            returnRow = libraryGames.count
        case .libraryGame(let id):
            panel = .library
            returnRow = libraryGames.firstIndex { $0.id == id } ?? 0
        case .gameStats(let id, let fromLibrary):
            panel = fromLibrary ? .libraryGame(id) : .details
            returnRow = choices.firstIndex { $0.title == "Play Stats" } ?? 0
        case .stats:
            panel = calendarReturn
            calendarReturn = nil
        case .order(let source?):
            showOrder(focus: source)
            return
        case .order: panel = .controllers
        case .testPad(let index): panel = .player(index)
        case .player, .paired: panel = .controllers
        case .profile(let id):
            panel = .controllerTypes
            returnRow = choices.firstIndex { $0.id == id } ?? 0
        case .controllerProblem: panel = .controllerTypes
        default: panel = nil
        }
        row = returnRow
        hub.releaseInputs()
        audio.play(.back)
    }

    func showOrder(focus: Int? = nil) {
        orderFeedback = nil
        present(.order(moving: nil))
        if let focus, let i = choices.firstIndex(where: { $0.lights == focus }) { row = i }
    }

    func changeOrder(from source: Int, to target: Int) {
        guard case .order = panel else { return }
        let moved = hub.move(from: source, to: target)
        showOrder(focus: target)
        if moved {
            orderFeedback = "Player \(source + 1) is now Player \(target + 1)."
        } else if source == target && hub.players[source] != nil {
            orderFeedback = "This controller is already Player \(target + 1)."
        }
    }

    func handlePanel(_ action: ConsoleAction, fromController: Bool = false) {
        if case .library = panel, action == .left || action == .right {
            sortLibrary(action == .left ? -1 : 1)
            return
        }
        let rows = choices
        guard !rows.isEmpty else {
            dismissPanel()
            return
        }
        row = min(row, rows.count - 1)
        switch action {
        case .up, .down:
            let step = action == .up ? -1 : 1
            var next = row + step
            while rows.indices.contains(next) && !rows[next].available(toPad: fromController) { next += step }
            if rows.indices.contains(next) {
                row = next
                audio.play(.move)
            }
        case .left, .right:
            if rows[row].enabled, let change = rows[row].adjust {
                change(action == .left ? -1 : 1)
                audio.play(.move)
            }
        case .select:
            if fromController && !acceptPowerSelection() { return }
            let choice = rows[row]
            guard choice.available(toPad: fromController) else { return }
            if fromController, let controllerAction = choice.controllerAction {
                controllerAction()
            } else {
                choice.action()
            }
        case .back: dismissPanel()
        default: break
        }
    }

    var websiteChoice: Choice {
        Choice("safari", "www.teleos.games",
               detail: allowsDesktop && !usingPad ? "Open the TeleOS website in your browser."
                   : "Use a keyboard or mouse in a window.",
               id: "website", enabled: allowsDesktop, desktopOnly: true) {
            guard self.atHome, self.allowsDesktop, !self.usingPad, self.interactive,
                !self.software.reviewing, self.host?.window?.attachedSheet == nil,
                let url = URL(string: "https://www.teleos.games/") else { return }
            switch self.panel {
            case .settings where self.settingsCategory == .help, .about: break
            default: return
            }
            if !NSWorkspace.shared.open(url) { self.toast = "Couldn’t open the TeleOS website." }
        }
    }

    func openBluetoothSettings() {
        guard allowsDesktop else { return }
        if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct Choice: Identifiable {
    let id: String
    let icon: String
    let title: String
    let detail: String?
    let value: String?
    let danger: Bool
    let enabled: Bool
    let desktopOnly: Bool
    func available(toPad pad: Bool) -> Bool { enabled && !(pad && desktopOnly) }
    let lights: Int?
    let controller: Player?
    let adjust: ((Int) -> Void)?
    let controllerAction: (() -> Void)?
    let action: () -> Void
    init(
        _ icon: String, _ title: String, detail: String? = nil, value: String? = nil, danger: Bool = false,
        id: String? = nil, enabled: Bool = true, desktopOnly: Bool = false, lights: Int? = nil,
        controller: Player? = nil,
        adjust: ((Int) -> Void)? = nil, controllerAction: (() -> Void)? = nil, action: @escaping () -> Void
    ) {
        self.id = id ?? title
        self.title = title
        self.icon = icon
        self.detail = detail
        self.value = value
        self.danger = danger
        self.enabled = enabled
        self.desktopOnly = desktopOnly
        self.lights = lights
        self.controller = controller
        self.adjust = adjust
        self.controllerAction = controllerAction
        self.action = enabled ? action : {}
    }
}

@MainActor
extension Console {
    var choices: [Choice] {
        switch panel {
        case .power(let request, let controller):
            return [
                Choice("arrow.uturn.backward", "Cancel") { self.dismissPanel() },
                Choice("power", controller ? "Power Off TeleOS" : "Close Game & Quit",
                       danger: true, enabled: canPowerOff) {
                    self.confirmPowerOff(request)
                },
            ]
        case .order(let source):
            var items = hub.players.indices.compactMap { i -> Choice? in
                let player = hub.players[i]
                guard player != nil || source != nil else { return nil }
                let value = source == nil ? "Move" : source == i ? "Keep" : player == nil ? "Move here" : "Swap"
                return Choice(
                    player == nil ? "gamecontroller" : "gamecontroller.fill",
                    "Player \(i + 1)", detail: player?.name ?? "Open seat", value: value,
                    lights: player == nil ? nil : i
                ) {
                    if let source {
                        self.changeOrder(from: source, to: i)
                    } else if self.hub.players[i] != nil {
                        self.orderFeedback = nil
                        self.present(.order(moving: i))
                        self.row = i == 0 ? 1 : 0
                    }
                }
            }
            items.append(Choice("checkmark", source == nil ? "Done" : "Cancel") { self.dismissPanel() })
            return items
        case .controllers:
            var items = (0..<4).map { i -> Choice in
                if let player = hub.players[i] {
                    return Choice(
                        "gamecontroller.fill", "Player \(i+1)", detail: player.name,
                        value: player.status, lights: i, controller: player
                    ) { self.present(.player(i)) }
                }
                return Choice(
                    "gamecontroller", "Player \(i+1)", value: allowsDesktop ? "Join" : "Wake to join",
                    enabled: allowsDesktop
                ) {
                    if !self.hub.scanning { self.hub.discover() }
                }
            }
            items.insert(Choice("arrow.up.arrow.down", "Change Order") { self.showOrder() }, at: 0)
            items.append(
                Choice(
                    "antenna.radiowaves.left.and.right", hub.scanning ? "Stop searching" : "Find Controllers",
                    enabled: allowsDesktop || hub.scanning
                ) {
                    self.hub.discover()
                })
            items.append(
                Choice("link", "Paired Controllers", enabled: allowsDesktop) {
                    self.paired.refresh()
                    self.present(.paired)
                })
            return items
        case .controllerTypes: return controllerTypeChoices
        case .profile, .controllerProblem:
            return [Choice("checkmark", "Done") { self.dismissPanel() }]
        case .paired:
            var items = paired.pads.map { pad in
                let index = hub.playerIndex(for: pad)
                let label = index.map { "Player \($0 + 1) · \(pad.name)" } ?? pad.name
                return Choice(
                    "gamecontroller.fill", label, value: pad.connected ? "Disconnect" : "Connect",
                    id: pad.id.uuidString, enabled: allowsDesktop, lights: index
                ) { self.paired.toggle(pad) }
            }
            items.append(Choice("arrow.clockwise", "Refresh", enabled: allowsDesktop) { self.paired.refresh() })
            items.append(bluetoothChoice)
            return items
        case .player(let index):
            guard let p = hub.players[index] else {
                return [Choice("arrow.uturn.backward", "Back to Controllers") { self.dismissPanel() }]
            }
            var items = [
                Choice("dot.circle.and.hand.point.up.left.fill", "Test Buttons & Sticks") {
                    self.present(.testPad(index))
                }
            ]
            if p.canIdentify {
                items.append(
                    Choice("lightbulb.fill", "Set Player \(index + 1) light", detail: p.status) {
                        self.hub.identify(index)
                    })
            }
            if p.canSleep {
                items.append(
                    Choice(
                        "moon.fill", "Disconnect Controller",
                        detail: "Put this pad to sleep. Press a button to wake it."
                    ) { self.hub.sleep(index) })
            } else {
                items.append(
                    Choice(
                        "link", "Paired Controllers", detail: "Connect or disconnect a Bluetooth gamepad.",
                        enabled: allowsDesktop
                    ) {
                        self.paired.refresh()
                        self.present(.paired)
                    })
                items.append(bluetoothChoice)
            }
            return items
        case .addGame:
            return [
                Choice(HomeTool.shops.icon, HomeTool.shops.name, detail: "Browse games in your shops.") {
                    self.openShops()
                },
                Choice(
                    "folder.badge.plus", "Add Manually…",
                    detail: allowsDesktop && !usingPad
                        ? "Choose a local cartridge or enter a GitHub repository URL."
                        : "Use a keyboard or mouse in a normal window.",
                    enabled: allowsDesktop, desktopOnly: true
                ) { self.addGameManually() },
            ]
        case .library: return libraryChoices
        case .libraryGame(let id): return libraryActions(for: id)
        case .gameStats(let id, let fromLibrary): return recordActions(for: id, fromLibrary: fromLibrary)
        case .details:
            guard let game = selected else { return [] }
            let canResume = suspended && game.id == session?.game.id
            var items = [
                Choice("play.fill", canResume ? "Resume Game" : "Play Game") { self.play(game) }
            ]
            if canResume {
                items.append(
                    Choice("xmark.circle", "Close Game…") {
                        guard self.suspended, self.session?.game.id == game.id else { return }
                        self.requestClose()
                    })
            }
            if game.logURL != nil { items.append(Choice("book.fill", "Developer Log") { self.openLog() }) }
            items.append(
                Choice("chart.bar.fill", "Play Stats") {
                    self.present(.gameStats(game.id, fromLibrary: false))
                })
            items.append(Choice("externaldrive.fill", "Save Data", id: "saveData") {
                self.saves.open("game", id: game.id)
            })
            if !unread.contains(game.id) {
                items.append(Choice("envelope.badge", "Mark as Unread") { self.markUnread(game) })
            }
            items.append(
                Choice("folder", "Show in Finder", enabled: allowsDesktop) {
                    guard self.allowsDesktop else { return }
                    NSWorkspace.shared.activateFileViewerSelecting([game.manifest])
                })
            if canForget(game) {
                items.append(
                    Choice("minus.circle", "Remove from Library", detail: "Keep game files and saves.") {
                        self.forgetSelected()
                    })
            }
            return items
        case .packageChecks: return packageCheckChoices
        case .updates: return updateChoices
        case .updateItem(let id): return packageActions(for: id)
        case .keyboardMouse: return shortcutChoices
        case .settings: return settingsChoices
        case .saveData: return saves.choices
        case .closeGame(let target, let fragment):
            return [
                Choice("arrow.uturn.backward", "Cancel") { self.dismissPanel() },
                Choice("xmark.circle.fill", target == nil ? "Close Game" : "Close & Play", danger: true) {
                    self.closeGame {
                        if let target { self.play(target, fragment: fragment) }
                    }
                },
            ]
        case .about:
            return [Choice("checkmark", "Done") { self.dismissPanel() }, websiteChoice]
        case .help, .teleOSLog, .problem, .testPad:
            return [Choice("checkmark", "Done") { self.dismissPanel() }]
        case .stats, .gallery, .shops, nil: return []
        }
    }

    private var bluetoothChoice: Choice {
        Choice("slider.horizontal.3", "Bluetooth Settings", enabled: allowsDesktop) { self.openBluetoothSettings() }
    }
}
