#if DEBUG
import AppKit
import CartridgeKit
import WebKit

extension ConsoleChecks {
    /// In a foreground run the events go through NSApplication and the real
    /// local monitor. No system event tap, global injection or HID is used.
    static func checkShortcuts(_ host: ConsoleWindow) async throws {
        let c = host.console
        guard let window = host.window, let main = NSApp.mainMenu else { throw CartridgeError("Missing window") }
        let native = c.interactive
        if native { try await wait("foreground keyboard focus") { NSApp.isActive && window.isKeyWindow } }

        func key(
            _ text: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = .command,
            type: NSEvent.EventType = .keyDown, held: Bool = false
        ) throws -> NSEvent {
            guard
                let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: flags,
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: text,
                    charactersIgnoringModifiers: text, isARepeat: held, keyCode: code)
            else { throw CartridgeError("Could not build test event") }
            return event
        }

        func press(
            _ text: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = .command, repeated: Bool = false
        ) throws {
            for held in repeated ? [false, true] : [false] {
                let event = try key(text, code, flags, held: held)
                if native {
                    NSApp.sendEvent(event)
                } else {
                    try require(host.routeKey(event), "Unhandled shortcut \(code)")
                }
            }
            if native && NSApp.isActive { NSApp.sendEvent(try key(text, code, flags, type: .keyUp)) }
        }

        func item(_ action: ShortcutAction) throws -> NSMenuItem {
            let commands = main.items.compactMap(\.submenu).flatMap(\.items)
            let matching = commands.filter { $0.representedObject as? ShortcutAction == action }
            guard matching.count == 1, let command = matching.first else {
                throw CartridgeError("Missing or duplicate \(action.title) command")
            }
            return command
        }

        func checkMenus() throws {
            for action in ShortcutAction.allCases {
                let command = try item(action)
                let chord = c.shortcuts[action]
                if action == .shops {
                    try require(command.title == "Discover", "Missing Discover in Game menu")
                }
                try require(
                    command.keyEquivalent == (chord?.key ?? "")
                        && command.keyEquivalentModifierMask == (chord?.modifierFlags ?? []),
                    "Stale menu shortcut for \(action.title)")
            }
            try require(KeyboardShortcuts(defaults: c.defaults) == c.shortcuts, "Shortcuts did not persist")
        }

        func choose(_ action: ShortcutAction) throws {
            let command = try item(action)
            guard let menu = command.menu else { throw CartridgeError("Detached shortcut") }
            menu.update()
            try require(command.isEnabled, "Mouse menu disabled for \(action.title)")
            menu.performActionForItem(at: menu.index(of: command))
        }

        let game = try sampleGame(c)
        c.add(game.manifest)
        c.play(game)
        let live = try await playing(c, id: game.id)
        let web = live.view
        _ = try await js(
            web,
            """
            window.toggles = []
            window.leaks = []
            for (const name of ['suspend', 'resume'])
                addEventListener('teleos:' + name, () => toggles.push(name))
            for (const name of ['keydown', 'keyup'])
                addEventListener(name, event => leaks.push(name + event.key))
            """)
        func pair(_ text: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = .command) async throws {
            _ = try await js(web, "toggles.length = leaks.length = 0")
            try press(text, code, flags, repeated: true)
            try await webWait(web, "TeleOS.suspended")
            try require(c.suspended && c.panel == nil && !NSApp.isHidden, "Home hid or resumed the game")
            try press(text, code, flags, repeated: true)
            try await webWait(web, "!TeleOS.suspended && toggles.join() === 'suspend,resume' && !leaks.length")
            try require(
                c.session === live && c.state == .playing && !NSApp.isHidden,
                "Did not resume the same visible game")
        }

        func hideAndReturn() async throws {
            guard native else { return }
            try require(host.acceptsCommands && window.isOnActiveSpace, "Hide unavailable before press")
            try press("H", 4, [.shift, .command])
            // Hiding a native full-screen Space can switch back to the
            // desktop while the window is still visible on its own Space.
            try await wait("Hide TeleOS and suspend") {
                !NSApp.isActive && c.suspended && (NSApp.isHidden || (c.isFullscreen && !window.isOnActiveSpace))
            }
            try await webWait(web, "TeleOS.suspended")
            NSApp.unhide(nil)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await wait("restored window") {
                NSApp.isActive && !NSApp.isHidden && window.isKeyWindow && window.isOnActiveSpace
            }
            if c.isFullscreen { try await pause(0.45) }
            try require(c.suspended && c.session === live, "Foregrounding discarded or resumed the game")
            try press("h", 4)
            try await webWait(web, "!TeleOS.suspended")
            print("PASS Shift-Command-H hides and suspends, foreground restores Home")
        }

        func visitShops(_ open: () throws -> Void) async throws {
            _ = try await js(web, "toggles.length = leaks.length = 0")
            try open()
            guard case .shops = c.panel, c.suspended, c.session === live else {
                throw CartridgeError("Discover did not preserve the running game")
            }
            try await webWait(web, "TeleOS.suspended && toggles.join() === 'suspend' && !leaks.length")
            try press("\r", 36)
            try require(c.panel == nil && c.suspended, "Home did not leave Discover")
            try press("\r", 36)
            try await webWait(web, "!TeleOS.suspended && toggles.join() === 'suspend,resume' && !leaks.length")
            try require(c.state == .playing && c.session === live, "Discover changed the game session")
        }

        try checkMenus()
        try await pair("h", 4)
        try await pair("\r", 36)
        try await pair("\u{F729}", 115, [.function])
        try await visitShops { try press("b", 11, repeated: true) }
        try await visitShops { try choose(.shops) }
        try await hideAndReturn()
        for (text, code, flags) in [
            ("h", UInt16(4), NSEvent.ModifierFlags()), ("\u{1b}", 53, []), ("b", 11, []),
            ("c", 8, .command), ("v", 9, .command), ("z", 6, .command),
        ] {
            try require(!host.routeKey(try key(text, code, flags)), "Intercepted game, editing or inactive key")
        }
        print("PASS Home / Resume, alternatives, held keys, Escape and editing", native ? "AppKit" : "offscreen")

        _ = try await js(
            web, "const field = document.body.appendChild(document.createElement('input')); field.focus()")
        try await wait("game text focus") { live.textFocus.editing }
        try require(!host.routeKey(try key("k", 40)), "Stole text input from the game")
        try require(!host.routeKey(try key("b", 11)), "Discover intercepted Bold in a game")
        try require(!host.routeKey(try key("\u{F729}", 115, [])), "Home moved typing out of the game")
        if native {
            try press("k", 40)
            try press("b", 11)
            try require(c.state == .playing && c.panel == nil, "Menu key equivalent took over a text field")
        }
        try choose(.settings)
        guard case .settings = c.panel, c.suspended else {
            throw CartridgeError("Explicit menu click while typing")
        }
        c.dismissPanel()
        try choose(.home)
        try await webWait(web, "!TeleOS.suspended")
        _ = try await js(web, "field.remove()")
        try await wait("leaving game field") { !live.textFocus.editing }
        let sheet = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 100),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.beginSheet(sheet, completionHandler: nil)
        try await wait("attached sheet") { window.attachedSheet === sheet }
        try require(!host.routeKey(try key("h", 4)), "Shortcut reached through the sheet")
        try require(!host.routeKey(try key("b", 11)), "Discover reached through the sheet")
        host.performShortcut(.shops)
        host.performShortcut(.controllers)
        try require(c.state == .playing && c.panel == nil, "Menu reached through the sheet")
        window.endSheet(sheet)
        try await wait("sheet dismissal") { window.attachedSheet == nil && host.acceptsCommands }
        try press("k", 40)
        guard case .controllers = c.panel, c.suspended else { throw CartridgeError("Controllers shortcut") }
        c.dismissPanel()
        c.openLog()
        guard let log = c.reader else { throw CartridgeError("Missing test reader") }
        try await webWait(log.view, "!!document.querySelector('input')")
        _ = try await js(
            log.view, "document.querySelector('details').open = true; document.querySelector('input').focus()")
        try await wait("reader text focus") { log.textFocus.editing }
        try require(!host.routeKey(try key("h", 4, [])), "Reader text was intercepted")
        try require(!host.routeKey(try key("b", 11)), "Discover intercepted a reader shortcut")
        _ = try await js(log.view, "document.querySelector('input').blur()")
        try await wait("leaving reader field") { !log.textFocus.editing }
        try press("h", 4)
        try require(c.reader == nil && c.suspended, "Reader closed into the wrong state")
        try press("h", 4)
        print("PASS native sheet, game and reader editing, Controllers and reader Home")

        let fullScreen = native && CommandLine.arguments.contains("--fullscreen")
        if fullScreen {
            try press("f", 3, [.control, .command], repeated: true)
            try await wait("native full screen") { c.isFullscreen && !c.changingMode && window.isKeyWindow }
            try await pause(0.45)
            try await pair("h", 4)
            try await hideAndReturn()
        } else if !native {
            c.displayMode(fullscreen: false, changing: true)
            try require(!host.routeKey(try key("h", 4)), "Shortcut fired mid-transition")
            c.displayMode(fullscreen: true)
            try await pair("h", 4)
        }
        try press(",", 43)
        for _ in 0..<3 { try press("]", 30, []) }
        try press("\r", 36, [])
        guard case .settings = c.panel, let row = c.choices.firstIndex(where: { $0.id == "keyboardMouse" })
        else { throw CartridgeError("Settings shortcut or Keyboard & Mouse missing") }
        c.row = row
        try press("\r", 36, [])
        try require(c.panel?.captureLabel == "Keyboard & Mouse", "Keyboard settings not reachable")
        try await pause(0.3)
        try capture(host.homeView, "keyboard-mouse")
        try press("\r", 36, [])
        try press("k", 40)
        try require(
            c.recording == .home && c.shortcutError?.contains("Controllers") == true
                && c.shortcuts == KeyboardShortcuts(),
            "Shortcut collision displaced an action")
        try await pause(0.2)
        try capture(host.homeView, "keyboard-conflict")
        try press("b", 11)
        try require(c.recording == .home && c.shortcutError?.contains("Discover") == true, "Displaced Discover")
        try press("c", 8)
        try require(c.recording == .home && c.shortcutError?.contains("Copy") == true, "Captured Copy")
        try press("j", 38, [.command, .option], repeated: true)
        try require(c.recording == nil && c.shortcuts[.home]?.display == "⌥⌘J", "Recording did not finish")
        try checkMenus()
        try await pause(0.2)
        try capture(host.homeView, "keyboard-remapped")
        guard let shopRow = c.choices.firstIndex(where: { $0.id == ShortcutAction.shops.rawValue }) else {
            throw CartridgeError("Discover shortcut missing from Keyboard & Mouse")
        }
        try require(
            c.choices[shopRow].title == "Discover" && c.choices[shopRow].icon == "safari.fill",
            "Keyboard & Mouse lost the Discover label or compass")
        c.row = shopRow
        try press("\r", 36, [])
        try press("B", 11, [.command, .shift], repeated: true)
        try require(c.recording == nil && c.shortcuts[.shops]?.display == "⇧⌘B", "Discover remap failed")
        try checkMenus()
        try require(!host.routeKey(try key("b", 11)), "Old Discover shortcut was still active")
        try press("\u{1b}", 53, [])
        try require(c.choices[c.row].id == "keyboardMouse", "Back lost the settings row")
        try press("\u{1b}", 53, [])
        try require(c.inSettings && c.settingsRail, "Back skipped the category rail")
        try press("\u{1b}", 53, [])
        try require(!host.routeKey(try key("h", 4)), "Old Home binding was still active")
        try press("\r", 36)
        try await pair("j", 38, [.command, .option])
        try await visitShops { try press("B", 11, [.command, .shift], repeated: true) }
        try await pair("\r", 36)
        try press(",", 43)
        try require(c.settingsCategory == .keyboard && c.settingsRail, "Session lost the keyboard category")
        try press("\r", 36, [])
        c.choices[row].action()
        try press("\r", 36, [])
        try press("\u{7f}", 51, [])
        try require(c.shortcuts[.home] == nil, "Clear failed")
        try checkMenus()
        try press("\r", 36, [])
        try press("\u{1b}", 53, [])
        try require(c.recording == nil && c.shortcuts[.home] == nil, "Escape did not cancel editing")
        c.setShortcut(nil, for: .shops)
        try require(!host.routeKey(try key("B", 11, [.command, .shift])), "Cleared Discover shortcut fired")
        c.setShortcut(nil, for: .fullScreen)
        try checkMenus()
        let toggle = try key("f", 3, [.control, .command])
        try require(
            !host.routeKey(toggle) && !main.performKeyEquivalent(with: toggle),
            "Old full-screen key equivalent survived clearing")
        c.setShortcut(KeyChord("h"), for: .controllers)
        c.setShortcut(ShortcutAction.home.defaultShortcut, for: .home)
        try require(c.shortcutError != nil && c.shortcuts[.home] == nil, "Reset stole a shortcut")
        c.cancelRecording()
        c.setShortcut(ShortcutAction.controllers.defaultShortcut, for: .controllers)
        try checkMenus()
        c.handle(.select)
        try require(c.recording != nil, "Expected an active recorder")
        host.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: window))
        try require(c.recording == nil, "Recording survived focus loss")
        host.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: window))
        c.choices.last?.action()
        try require(c.shortcuts == KeyboardShortcuts(), "Defaults not restored")
        try checkMenus()
        c.home()
        try press("h", 4)
        if fullScreen {
            try press("f", 3, [.control, .command])
            try await wait("native windowed mode") { !c.isFullscreen && !c.changingMode && window.isKeyWindow }
        } else if !native {
            c.displayMode(fullscreen: false)
        }
        try require(c.session === live && c.state == .playing, "Shortcut settings lost the game")
        c.closeGame()
        try await wait("close shortcut fixture") { c.session == nil }
        print("PASS Discover shortcut and Game menu, editor and sheet isolation, remap and resume")
        print("PASS collision, remap, menu synchronization, persistence, clear, reset and suspended session")
    }
}
#endif
