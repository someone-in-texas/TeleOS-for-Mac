import AppKit
import CartridgeKit

@MainActor
final class Application: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let console: Console
    private(set) var host: ConsoleWindow!
    private var terminating = false
    private var checkDomain: String?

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

    func applicationDidFinishLaunching(_ notification: Notification) {
        host = ConsoleWindow(console: console)
        menus()
        if console.testing && CommandLine.arguments.contains("--offscreen") {
            NSApp.setActivationPolicy(.accessory)
            host.window?.orderBack(nil)
        } else {
            host.show()
            NSApp.activate(ignoringOtherApps: true)
        }
        #if DEBUG
        if console.testing {
            Task { await ConsoleChecks.run(self) }
            return
        }
        #endif
        console.quitRequested = { NSApp.terminate(nil) }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(updateMarked), name: Resources.updateNotice,
            object: Bundle.main.bundleIdentifier)
        console.hub.start(paired: console.paired)
        console.software.startup()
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
        if console.state == .playing { console.home() }
        console.audio.update(atHome: false, level: 0)
    }

    func applicationWillResignActive(_ notification: Notification) {
        if console.testing { return }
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
        guard console.session != nil || console.gallery.writing else { return .terminateNow }
        terminating = true
        console.gallery.afterWrites { [self] in
            console.closeGame { sender.reply(toApplicationShouldTerminate: true) }
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        console.stats.track(nil)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        if !console.testing { console.hub.stop() }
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
    @objc private func toggleHome() { console.handle(.home) }
    @objc private func resume() {
        showWindow()
        console.resume()
    }
    @objc private func about() {
        guard console.allowsDesktop else { return }
        NSApp.orderFrontStandardAboutPanel(nil)
    }
    @objc private func settings() {
        if !console.atHome { console.home() }
        console.present(.settings)
    }
    @objc private func controllers() {
        if !console.atHome { console.home() }
        console.present(.controllers)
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
        } else if console.atHome {
            console.reloadLibrary()
            console.present(.library)
        }
    }
    @objc private func close() { console.requestClose() }
    @objc private func toggleFull() { host.toggleFullscreen() }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard !console.poweringOff, !console.installing, !console.software.reviewing else { return false }
        if item.action == #selector(add) || item.action == #selector(about) { return console.allowsDesktop }
        if item.action == #selector(close) { return console.session != nil }
        if item.action == #selector(screenshot) { return host.canCapture }
        if item.action == #selector(log) { return console.logGame?.logURL != nil }
        if item.action == #selector(toggleFull) { return !console.changingMode }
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
        let app = submenu("TeleOS")
        add(app, "About TeleOS", #selector(about))
        add(app, "Settings…", #selector(settings), ",")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide TeleOS", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit TeleOS", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let game = submenu("Game")
        add(game, "Add Game…", #selector(self.add), "o")
        add(game, "Refresh Library, Gallery or Log", #selector(refresh), "r")
        game.addItem(.separator())
        add(game, "Home / Resume", #selector(toggleHome), "\r")
        add(game, "Controllers", #selector(controllers), "k")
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
        add(win, "Toggle Full Screen", #selector(toggleFull), "f", [.command, .control])
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.windowsMenu = win
        let helpMenu = submenu("Help")
        add(helpMenu, "Controls & AirPlay", #selector(help), "?")
        NSApp.mainMenu = main
    }
}
