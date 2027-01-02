import CartridgeKit
import Foundation

// Stable identifiers belong to the console session, never to preferences.
enum SettingsCategory: String, CaseIterable {
    case sound, display, controllers, keyboard, accessibility, saveData, shops, updates, system, help

    static let visible = allCases

    var title: String {
        switch self {
        case .sound: return "Sound"
        case .display: return "Display"
        case .controllers: return "Controllers"
        case .keyboard: return "Keyboard & Mouse"
        case .accessibility: return "Accessibility"
        case .shops: return "Shops"
        case .updates: return "Updates"
        case .system: return "System"
        case .help: return "Help & About"
        case .saveData: return "Save Data"
        }
    }

    var icon: String {
        switch self {
        case .sound: return "speaker.wave.2.fill"
        case .display: return "tv"
        case .controllers: return HomeTool.controllers.icon
        case .keyboard: return "keyboard"
        case .accessibility: return "accessibility"
        case .shops: return "safari"
        case .updates: return "arrow.down.circle"
        case .system: return "macwindow"
        case .help: return "questionmark.circle"
        case .saveData: return "externaldrive.fill"
        }
    }
}

enum SettingsScroll: Hashable {
    case rail, page(SettingsCategory), list(Int)
}

struct SettingsReturn {
    let panel: Panel?
    let tool: HomeTool?
    let calendar: Panel?
    let row: Int
    let selection: String?
    let shop: ShopBookmark?
}

@MainActor
extension Console {
    var inSettings: Bool {
        if case .settings = panel { return true }
        return false
    }

    var settingsChoices: [Choice] {
        switch settingsCategory {
        case .sound:
            return [
                Choice(
                    "music.note", "Home music", value: music == 0 ? "Off" : "\(music) / 5", id: "music",
                    adjust: { self.music = max(0, min(5, self.music + $0)) },
                    action: { self.music = (self.music + 1) % 6 }
                ),
                Choice(
                    "speaker.wave.2.fill", "Menu sounds", detail: "Play cues when you move, select or go back.",
                    value: chimes ? "On" : "Off", id: "chimes"
                ) {
                    self.chimes.toggle()
                    self.audio.play(.select)
                },
            ]
        case .display:
            return [
                Choice(
                    "tv", "TV scaling", detail: "Enlarge menus in compatible games on big displays.",
                    value: tvScale ? "On" : "Off", id: "tvScale"
                ) { self.tvScale.toggle() },
                Choice(
                    "arrow.up.left.and.arrow.down.right", "Start in full screen",
                    detail: "Applies the next time you start TeleOS.", value: startFullscreen ? "On" : "Off",
                    id: "fullscreen"
                ) { self.startFullscreen.toggle() },
                Choice(
                    isFullscreen ? "arrow.down.right.and.arrow.up.left" : HomeTool.fullScreen.icon,
                    isFullscreen ? "Switch to windowed mode" : "Switch to full screen",
                    detail: "Use a keyboard or mouse to change the current window.",
                    value: shortcuts[.fullScreen]?.display, id: "window", enabled: !changingMode,
                    desktopOnly: true
                ) {
                    guard self.inSettings, !self.usingPad, !self.changingMode else { return }
                    self.host?.toggleFullscreen()
                },
            ]
        case .controllers:
            return [
                Choice(
                    HomeTool.controllers.icon, "Manage controllers",
                    detail: "Change player order, test buttons and manage connections.",
                    value: shortcuts[.controllers]?.display, id: "controllers"
                ) { self.present(.controllers) },
                Choice(
                    "waveform", "Menu haptics", detail: "Feel a light pulse on supported controllers.",
                    value: menuHaptics ? "On" : "Off", id: "menuHaptics"
                ) { self.menuHaptics.toggle() },
                Choice(
                    "lightbulb.fill", "Restore lights on connect", detail: "Show player numbers on supported controllers.",
                    value: restoreLights ? "On" : "Off", id: "restoreLights"
                ) { self.restoreLights.toggle() },
                Choice(
                    "square.stack.3d.up", "Controller Types", detail: "View installed controller profiles.",
                    value: "\(hub.catalog.profiles.count) installed", id: "controllerTypes"
                ) { self.present(.controllerTypes) },
                importType,
                Choice(
                    "slider.horizontal.3", "Bluetooth Settings",
                    detail: allowsDesktop && !usingPad ? "Pair a controller in macOS."
                        : "Use a keyboard or mouse in a window.",
                    id: "bluetooth", enabled: allowsDesktop, desktopOnly: true
                ) { self.openBluetoothSettings() },
            ]
        case .keyboard:
            return [
                Choice(
                    "keyboard", "Edit shortcuts", detail: "Change, clear or restore keyboard shortcuts.",
                    id: "keyboardMouse"
                ) { self.present(.keyboardMouse) }
            ]
        case .accessibility:
            return [
                Choice(
                    "circle.dotted", "Reduce motion",
                    detail: "Keep highlights steady and turn off decorative movement.",
                    value: reducedMotion ? "On" : "Off", id: "motion"
                ) { self.reducedMotion.toggle() }
            ]
        case .shops:
            return [
                Choice(
                    "checkmark.shield", "Manage Shops", detail: "Review subscriptions and choose which shops you trust.",
                    id: "manageShops"
                ) {
                    self.openShops()
                    self.shops.returnToSettings = true
                    self.shops.perform(.manage, pad: self.usingPad)
                },
                Choice(
                    "calendar", "Automatic shop checks",
                    detail: "Refresh eligible shops daily or after a TeleOS upgrade.",
                    value: software.automaticShops ? "On" : "Off", id: "shopChecks"
                ) { self.software.setAutomaticShops(!self.software.automaticShops) }
            ]
        case .updates:
            return [
                Choice(
                    "arrow.down.circle", "Review updates",
                    detail: "Manage automatic checks and review available versions.",
                    value: software.count > 0 ? software.badge : nil, id: "updates"
                ) { self.present(.updates) }
            ]
        case .system:
            return [
                Choice("info.circle", "About TeleOS for Mac", detail: Resources.versionLabel, id: "about") {
                    self.present(.about)
                }
            ]
        case .help:
            return [
                Choice(
                    "questionmark.circle", "Controls & AirPlay",
                    detail: "Learn the controls and how to mirror your display.", id: "help"
                ) { self.present(.help) },
                Choice("book", "TeleOS Developer Log", detail: Resources.versionLabel, id: "teleOSLog") {
                    self.present(.teleOSLog)
                },
                websiteChoice,
            ]
        case .saveData:
            return SaveCenter.sections.map { item in
                Choice(item.icon, item.title, detail: item.detail, id: "saves-" + item.id) {
                    self.saves.open(item.id)
                }
            }
        }
    }

    // Keep the caller outside active navigation. A shortcut can interrupt a
    // library, calendar, gallery, shop or another panel without replacing it.
    private func settingsReturn() -> SettingsReturn {
        let rows = choices
        return SettingsReturn(
            panel: panel, tool: tool, calendar: calendarReturn, row: row,
            selection: rows.indices.contains(row) ? rows[row].id : nil,
            shop: browsingShops ? ShopBookmark(shops) : nil)
    }

    private func beginSettings() {
        settingsPath = [settingsPath.first ?? settingsReturn()]
        settingsRail = true
    }

    func prepareSettings(for next: Panel) {
        if case .settings = next {
            beginSettings()
            return
        }
        // The badge and application Help command must establish their own
        // parent row even if this session last visited a different category.
        let link: (SettingsCategory, String)?
        switch next {
        case .updates: link = (.updates, "updates")
        case .keyboardMouse: link = (.keyboard, "keyboardMouse")
        case .help: link = (.help, "help")
        case .teleOSLog: link = (.help, "teleOSLog")
        case .about: link = (.system, "about")
        case .controllerTypes where !showingTypes: link = (.controllers, "controllerTypes")
        default: link = nil
        }
        if let (category, id) = link, !inSettings || settingsRail || settingsCategory != category
            || !settingsChoices.indices.contains(row) || settingsChoices[row].id != id
        {
            beginSettings()
            panel = .settings
            settingsCategory = category
            settingsRail = false
            row = settingsChoices.firstIndex { $0.id == id } ?? 0
            settingsRows[category] = id
        }
        guard !settingsPath.isEmpty else { return }
        switch (panel, next) {
        case (.settings, .saveData), (.settings, .controllers), (.settings, .shops), (.settings, .updates), (.settings, .help),
            (.settings, .about), (.settings, .keyboardMouse), (.settings, .teleOSLog),
            (.controllers, .player), (.controllers, .order), (.controllers, .paired),
            (.settings, .controllerTypes), (.settings, .controllerProblem),
            (.controllerTypes, .profile), (.controllerTypes, .controllerProblem),
            (.player, .testPad), (.player, .paired), (.updates, .updateItem), (_, .problem):
            settingsPath.append(settingsReturn())
        case (.order, .order), (.controllerTypes, .controllerTypes), (.shops, .closeGame): break
        default: settingsPath.removeAll()
        }
    }

    @discardableResult
    func restoreSettingsParent() -> Bool {
        if case .order(.some) = panel { return false }
        if case .closeGame = panel, returnToShop { return false }
        guard let parent = settingsPath.popLast() else { return false }
        panel = parent.panel
        if tool != parent.tool { tool = parent.tool }
        calendarReturn = parent.calendar
        parent.shop?.restore(in: shops)
        let rows = choices
        let index = rows.firstIndex { $0.id == parent.selection } ?? parent.row
        row = nearestChoice(rows, to: index, pad: usingPad) ?? 0
        if row != parent.row || !rows.indices.contains(row) || rows[row].id != parent.selection {
            settingsOffsets[.list(settingsPath.count)] = nil
        }
        if inSettings { settingsRail = false }
        hub.releaseInputs()
        return true
    }

    func nearestChoice(_ rows: [Choice], to index: Int, pad: Bool) -> Int? {
        rows.indices.filter { rows[$0].available(toPad: pad) }.min { abs($0 - index) < abs($1 - index) }
    }

    func chooseCategory(_ category: SettingsCategory, enter: Bool) {
        guard inSettings, SettingsCategory.visible.contains(category) else { return }
        let nextRail = !enter
        let changePane = settingsRail != nextRail
        let switchPage = settingsCategory != category
        settingsCategory = category
        settingsRail = nextRail
        let rows = settingsChoices
        let index = rows.firstIndex { $0.id == settingsRows[category] } ?? 0
        row = nearestChoice(rows, to: index, pad: usingPad) ?? 0
        if changePane || (enter && switchPage) {
            settingsInputRevision &+= 1
            hub.releaseInputs()
        }
    }

    func focusSetting(_ index: Int) {
        let rows = settingsChoices
        guard inSettings, rows.indices.contains(index), rows[index].available(toPad: usingPad) else { return }
        if settingsRail { chooseCategory(settingsCategory, enter: true) }
        row = index
        settingsRows[settingsCategory] = rows[index].id
    }

    func handleSettings(_ action: ConsoleAction, fromController: Bool) {
        guard !changingMode else { return }
        let categories = SettingsCategory.visible
        let step = action == .up || action == .previous ? -1 : 1
        if action == .previous || action == .next || (settingsRail && (action == .up || action == .down)) {
            guard let index = categories.firstIndex(of: settingsCategory), categories.indices.contains(index + step)
            else { return }
            chooseCategory(categories[index + step], enter: !settingsRail)
            audio.play(.move)
            return
        }
        if settingsRail {
            if action == .select || action == .right {
                chooseCategory(settingsCategory, enter: true)
                audio.play(.select)
            } else if action == .back { dismissPanel() }
            return
        }
        let rows = settingsChoices
        guard let enabled = nearestChoice(rows, to: row, pad: fromController) else { return }
        if row != enabled {
            focusSetting(enabled)
            // Switching input methods must never activate the replacement row.
            if [.select, .up, .down, .right].contains(action) { return }
        }
        if action == .back || (action == .left && rows[row].adjust == nil) {
            chooseCategory(settingsCategory, enter: false)
            audio.play(.back)
            return
        }
        handlePanel(action, fromController: fromController)
        if inSettings, rows.indices.contains(row) { settingsRows[settingsCategory] = rows[row].id }
    }

    func restoreSettingsFocus() {
        // While the window is changing, input is blocked. Keep the selected
        // display switch so a second press cannot toggle the launch preference.
        if inSettings && changingMode { return }
        let rows = choices
        if rows.indices.contains(row), rows[row].available(toPad: usingPad) { return }
        row = nearestChoice(rows, to: row, pad: usingPad) ?? 0
    }

    func hoverSetting(_ id: String, over: Bool, select: @escaping (Console) -> Void) {
        guard over else {
            if settingsHover == id { settingsHover = nil }
            return
        }
        guard pointerNavigation, atHome, inSettings, !usingPad else { return }
        settingsHover = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self, self.settingsHover == id, self.pointerNavigation,
                self.inSettings, self.atHome, !self.usingPad
            else { return }
            self.settingsHover = nil
            select(self)
        }
    }

    // Resolve the live action after a click. A changing page or input device
    // must not turn a press on an old row into an edit of a different one.
    func activateSetting(_ id: String, adjustment: Int? = nil) {
        guard inSettings, atHome, !changingMode, !software.reviewing,
            let index = settingsChoices.firstIndex(where: { $0.id == id && $0.enabled })
        else { return }
        desktopInput()
        resetPointer()
        focusSetting(index)
        if let adjustment, id == "music" {
            handle(adjustment < 0 ? .left : .right)
        } else {
            handle(.select)
        }
    }
}
