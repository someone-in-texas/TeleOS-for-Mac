import AppKit
import CartridgeKit

@MainActor
final class Application: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let console: Console
    private(set) var host: ConsoleWindow!
    private var terminating = false
    private var checkDomain: String?
    private var shortcutItems: [ShortcutAction: NSMenuItem] = [:]

    override init() {
        #if DEBUG
        if CommandLine.arguments.contains("--smoke") || CommandLine.arguments.contains("--preview") {
            let name = "TeleOS.check." + UUID().uuidString
            checkDomain = name
            let ephemeral = UserDefaults(suiteName: name)!
            console = Console(defaults: ephemeral, testing: true)
        } else {
            console = Console()
        }
        #else
        console = Console()
        #endif
        super.init()
    }

    // Only the interactive Settings review uses real controllers. Scripted
    // previews and checks must never register hardware or send power commands.
    static func settingsPreviewUsesControllers(_ arguments: [String]) -> Bool {
        arguments.contains("--preview") && arguments.contains("--settings")
            && !arguments.contains { ["--offscreen", "--smoke", "--battery"].contains($0) }
    }

    private var monitorsControllers: Bool {
        !console.testing || Self.settingsPreviewUsesControllers(CommandLine.arguments)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        host = ConsoleWindow(console: console)
        menus()
        if !console.testing
            || (CommandLine.arguments.contains("--preview") && !CommandLine.arguments.contains("--battery"))
        {
            host.monitorPower(MacHostPowerProvider())
        }
        if console.testing && CommandLine.arguments.contains("--offscreen") {
            NSApp.setActivationPolicy(.accessory)
            #if DEBUG
            if CommandLine.arguments.contains("--hidden") {
                host.window?.alphaValue = 0
                host.window?.ignoresMouseEvents = true
                host.window?.setFrameOrigin(NSPoint(x: -50_000, y: -50_000))
            }
            #endif
            host.window?.orderBack(nil)
        } else {
            host.show()
            NSApp.activate(ignoringOtherApps: true)
        }
        console.quitRequested = { NSApp.terminate(nil) }
        if monitorsControllers { console.hub.start(paired: console.paired) }
        #if DEBUG
        if console.testing {
            Task { await ConsoleChecks.run(self) }
            return
        }
        #endif
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(updateMarked), name: Resources.updateNotice,
            object: Bundle.main.bundleIdentifier)
        console.shops.startup()
        console.software.startup()
        console.offerPackageChecks()
        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ] {
            center.addObserver(self, selector: #selector(sleeping), name: name, object: nil)
        }
        console.updateAudio()
    }

    @objc private func updateMarked(_ note: Notification) { console.checkForUpdates() }

    @objc private func sleeping(_ note: Notification) {
        console.shops.stopNetwork()
        console.shops.invalidateConsent()
        if console.state == .playing { console.home() }
        console.audio.update(atHome: false, level: 0)
    }

    func applicationWillResignActive(_ notification: Notification) {
        if !console.interactive { return }
        console.shops.invalidateConsent()
        console.cancelRecording()
        if console.state == .playing && host.window?.attachedSheet == nil { console.home() }
        console.stats.track(nil)
        console.audio.update(atHome: false, level: 0)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if !console.testing { console.checkForUpdates() }
        console.updateAudio()
        console.updateTracking()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.isFileURL { console.add(url) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if console.installing { return .terminateCancel }
        if console.poweringOff && !console.shutdownComplete { return .terminateCancel }
        if terminating { return .terminateLater }
        if !console.shutdownComplete && !console.restartingForUpdate && (!console.testing || console.interactive) {
            if console.interactive && (NSApp.isHidden || host.window?.isMiniaturized == true) {
                showWindow()
            }
            console.requestQuit()
            return .terminateCancel
        }
        console.shops.stopNetwork()
        console.shops.invalidateConsent()
        console.audio.enabled = false
        if console.browsingShops { console.shops.leave() }
        guard console.session != nil || console.gallery.writing || console.shops.saveJob != nil else {
            return .terminateNow
        }
        terminating = true
        console.gallery.afterWrites { [self] in
            console.closeGame { [self] in
                Task {
                    _ = await console.shops.saveJob?.value
                    sender.reply(toApplicationShouldTerminate: true)
                }
            }
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        console.stats.track(nil)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        if monitorsControllers { console.hub.stop() }
        if let checkDomain {
            console.defaults.removePersistentDomain(forName: checkDomain)
            try? FileManager.default.removeItem(at: console.personal)
        }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard !console.poweringOff, !console.installing, !console.software.reviewing else { return nil }
        let menu = NSMenu()
        menu.addItem(withTitle: "Home", action: #selector(home), keyEquivalent: "").target = self
        if console.suspended {
            menu.addItem(withTitle: "Resume Game", action: #selector(resume), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        // Keep the Dock's quick launch list in recent-first order.
        let recent = Library.ordered(console.games, lastPlayed: console.lastPlayed, unplayedFirst: false)
        for game in recent.prefix(6) {
            let item = menu.addItem(withTitle: game.title, action: #selector(playDock(_:)), keyEquivalent: "")
            item.representedObject = game.id
            item.target = self
            let image = console.images[game.id]?.copy() as? NSImage
            image?.size = NSSize(width: 20, height: 20)
            item.image = image
        }
        return menu
    }

    @objc private func playDock(_ sender: NSMenuItem) {
        showWindow()
        if let game = console.games.first(where: { $0.id == sender.representedObject as? String }) {
            if console.state == .playing {
                if console.session?.game.id == game.id { return }
                console.home()
            }
            console.play(game)
        }
    }

    private func showWindow() {
        NSApp.activate(ignoringOtherApps: true)
        host.window?.deminiaturize(nil)
        host.window?.makeKeyAndOrderFront(nil)
    }
    @objc private func home() {
        showWindow()
        console.home()
    }
    @objc private func resume() {
        showWindow()
        console.resume()
    }
    @objc private func about() {
        guard console.allowsDesktop else { return }
        NSApp.orderFrontStandardAboutPanel(nil)
    }
    @objc private func shortcut(_ item: NSMenuItem) {
        guard let action = item.representedObject as? ShortcutAction, validateMenuItem(item) else { return }
        if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
        host.performShortcut(action)
    }
    @objc private func screenshot() { console.handle(.capture) }
    @objc private func gallery() {
        if !console.atHome { console.home() }
        console.present(.gallery)
    }
    @objc private func stats() {
        if !console.atHome { console.home() }
        console.present(.stats)
    }
    @objc private func add() {
        guard console.allowsDesktop else { return }
        if !console.atHome { console.home() }
        console.chooseCartridge()
    }
    @objc private func log() {
        guard console.logGame?.logURL != nil else { return }
        if !console.atHome { console.home() }
        console.openLog()
    }
    @objc private func refresh() {
        if let log = console.reader {
            log.reload()
        } else if case .gallery = console.panel {
            console.gallery.refresh()
        } else if console.browsingShops {
            console.shops.refresh(console.shops.source, manual: true)
        } else if console.atHome {
            console.reloadLibrary()
            console.present(.library)
        }
    }
    @objc private func close() { console.requestClose() }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard !console.poweringOff, !console.installing, !console.software.reviewing else { return false }
        // Dock actions can activate the console. Keep explicit menu clicks
        // available when typing, but let the editor handle key equivalents.
        if item.action == #selector(home) || item.action == #selector(resume)
            || item.action == #selector(playDock(_:))
        {
            return host.window?.attachedSheet == nil
        }
        guard host.acceptsCommands, console.recording == nil else { return false }
        if NSApp.currentEvent?.type == .keyDown && host.editingText { return false }
        if item.action == #selector(add) || item.action == #selector(about) { return console.allowsDesktop }
        if item.action == #selector(close) { return console.session != nil }
        if item.action == #selector(screenshot) { return host.canCapture }
        if item.action == #selector(log) { return console.logGame?.logURL != nil }
        return true
    }
    @objc private func help() {
        if !console.atHome { console.home() }
        console.present(.help)
    }

    private func menus() {
        let main = NSMenu()
        func submenu(_ name: String) -> NSMenu {
            let item = main.addItem(withTitle: name, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: name)
            item.submenu = menu
            return menu
        }
        func add(
            _ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "",
            _ mask: NSEvent.ModifierFlags = [.command]
        ) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = self
            item.keyEquivalentModifierMask = mask
        }
        func bind(_ menu: NSMenu, _ action: ShortcutAction) {
            let item = menu.addItem(
                withTitle: action.title + (action == .settings ? "…" : ""),
                action: #selector(shortcut(_:)), keyEquivalent: "")
            item.representedObject = action
            item.target = self
            shortcutItems[action] = item
        }
        let app = submenu("TeleOS")
        add(app, "About TeleOS", #selector(about))
        bind(app, .settings)
        app.addItem(.separator())
        bind(app, .hide)
        app.addItem(withTitle: "Quit TeleOS", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let game = submenu("Game")
        add(game, "Add Game…", #selector(self.add), "o")
        add(game, "Refresh Library, Gallery or Log", #selector(refresh), "r")
        game.addItem(.separator())
        bind(game, .home)
        bind(game, .controllers)
        bind(game, .shops)
        add(game, "Take Screenshot", #selector(screenshot), "s", [.command, .shift])
        add(game, "Gallery", #selector(gallery), "g", [.command, .shift])
        add(game, "Developer Log", #selector(log), "l")
        add(game, "Play Stats", #selector(stats), "y")
        add(game, "Close Game…", #selector(close), "w", [.command, .shift])
        let edit = submenu("Edit")
        for (title, key, action) in [
            ("Undo", "z", "undo:"), ("Cut", "x", "cut:"), ("Copy", "c", "copy:"),
            ("Paste", "v", "paste:"), ("Select All", "a", "selectAll:"),
        ] {
            edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        let win = submenu("Window")
        bind(win, .fullScreen)
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.windowsMenu = win
        let helpMenu = submenu("Help")
        add(helpMenu, "Controls & AirPlay", #selector(help), "?")
        NSApp.mainMenu = main
        console.shortcutsChanged = { [weak self] in self?.refreshShortcuts() }
        refreshShortcuts()
    }

    private func refreshShortcuts() {
        for (action, item) in shortcutItems {
            let chord = console.shortcuts[action]
            item.keyEquivalent = chord?.key ?? ""
            item.keyEquivalentModifierMask = chord?.modifierFlags ?? []
        }
        host.refreshHomeShortcut()
        host.resizeContent()
    }
}
