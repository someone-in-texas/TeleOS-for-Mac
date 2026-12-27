#if DEBUG
import AppKit
import CartridgeKit

extension ConsoleChecks {
    static func checkModes(_ host: ConsoleWindow, native: Bool) async throws {
        let c = host.console
        guard let win = host.window else { throw CartridgeError("Missing window") }
        func checkMenu(_ enabled: Bool) throws {
            guard let game = NSApp.mainMenu?.item(withTitle: "Game")?.submenu,
                let add = game.item(withTitle: "Add Game…")
            else { throw CartridgeError("Missing Add Game command") }
            game.update()
            try require(add.isEnabled == enabled, "Unexpected availability of Command-O")
        }
        func pressDisplayToggle() {
            c.usingPad = false
            c.focusTool(.fullScreen)
            c.handle(.select)
        }
        func toggle(_ target: Bool) async throws {
            if native {
                pressDisplayToggle()
                try await wait("native display change") { c.isFullscreen == target && !c.changingMode }
                try await pause(0.3)
                try require(win.styleMask.contains(.fullScreen) == target, "Native window mode mismatch")
            } else {
                c.displayMode(fullscreen: !target, changing: true)
                try require(!c.allowsDesktop, "Desktop actions enabled during transition")
                c.displayMode(fullscreen: target)
            }
        }
        func checkPad(_ full: Bool) async throws {
            c.hub.active = true
            c.focusTool(.settings)
            try await tap(15, c)
            try require(c.tool == .settings, "D-pad reached display control")
            c.focusTool(.fullScreen)
            try await tap(1, c)
            try require(
                c.tool != .fullScreen && c.panel == nil && c.isFullscreen == full && !c.changingMode,
                "Controller activated a display control left focused by mouse")
            c.home()
        }
        try await checkPad(false)
        try await tap(13, c)
        try require(c.tool == .controllers, "Down did not reach shortcuts")
        c.focusTool(.stats)
        for _ in 0..<4 { try await tap(13, c) }
        try require(c.tool == .allGames && c.panel == nil, "Repeated Down opened All Games")
        try await pause(0.32)
        try capture(host.homeView, "all-games-focus")
        try await tap(12, c)
        try require(c.tool == .stats, "Up lost the previous shortcut")
        try await tap(13, c)
        try await tap(1, c)
        guard case .library = c.panel else { throw CartridgeError("A did not open All Games") }
        try await tap(0, c)
        try require(c.panel == nil && c.tool == .allGames, "Back did not restore All Games focus")
        c.handle(.select)
        guard case .library = c.panel else { throw CartridgeError("Return did not open All Games") }
        c.handle(.select)
        guard case .libraryGame = c.panel else { throw CartridgeError("Missing All Games actions") }
        c.handle(.down)
        c.handle(.select)
        try require(c.panel == nil && c.card == 0 && c.tool == nil, "Go To did not focus the shelf")
        print("PASS repeated Down, All Games focus, Up, A, Back and Return")
        if native { try require(NSApp.isActive, "Native fullscreen tests require the foreground") }
        try await toggle(true)
        try await checkPad(true)
        try require(!c.allowsDesktop, "Fullscreen desktop action is enabled")
        try checkMenu(false)
        try await pause(0.3)
        try capture(host.homeView, "fullscreen")
        c.focusCard(c.games.count)
        try require(c.selected == nil, "Fullscreen blocked the Add Game card")
        try await tap(1, c)
        try require(
            c.browsingShops && c.shops.page == .selector && win.attachedSheet == nil,
            "Fullscreen controller Add Game didn't open the shop selector")
        c.dismissPanel()
        c.present(.library)
        c.row = c.games.count - 1
        c.handle(.down)
        try require(c.choices[c.row].title == "Add Game", "Library skipped Add Game")
        c.handle(.select)
        guard case .addGame = c.panel else { throw CartridgeError("Missing Add Game choices") }
        try require(!c.choices[1].enabled, "Fullscreen allowed manual import")
        c.addGameManually()
        try require(win.attachedSheet == nil && !c.software.reviewing, "Fullscreen opened a file panel")
        c.dismissPanel()
        guard case .library = c.panel, c.choices[c.row].title == "Add Game" else {
            throw CartridgeError("Back lost the Add Game row")
        }
        c.dismissPanel()
        c.focusCard(0)
        c.present(.details)
        try require(c.choices.first { $0.title == "Show in Finder" }?.enabled == false, "Finder enabled")
        try await pause(0.25)
        try capture(host.homeView, "fullscreen-details")
        c.dismissPanel()
        c.present(.controllers)
        try require(c.choices.count == 7 && c.choices.last?.title == "Paired Controllers", "Controller manager")
        try require(c.choices.first(where: { $0.lights == 0 })?.enabled == true, "Connected player disabled")
        c.dismissPanel()
        c.present(.settings)
        c.chooseCategory(.controllers, enter: true)
        for id in ["bluetooth", "importController"] {
            try require(c.choices.first { $0.id == id }?.enabled == false, "Desktop controller setting enabled")
        }
        try require(c.choices.first { $0.id == "controllerTypes" }?.enabled == true, "Profiles unavailable")
        c.dismissPanel()
        do {
            let single = try sampleGame(c)
            c.play(single)
            let live = try await playing(c, id: single.id)
            let v = live.view
            try await webWait(v, "TeleOS.fullscreen && !!document.querySelector('[data-action=files]')")
            _ = try await js(v, "document.querySelector('[data-action=files]').click()")
            try await webWait(
                v, "!!document.querySelector('[data-action^=\"import:\"]:disabled[data-teleos-disabled]')")
            if !native {
                // WebKit's offscreen clock does not advance CSS transitions.
                _ = try await js(
                    v, "document.querySelector('#overlay .overlay').getAnimations().forEach(a => a.finish())")
            }
            try await webWait(
                v,
                """
                (() => {
                   const button = document.querySelector('[data-action^="import:"]')
                   const style = getComputedStyle(button)
                   return button.disabled && button.getClientRects().length > 0 &&
                       Number(style.opacity) < 0.5 && style.pointerEvents === 'none' &&
                       Number(getComputedStyle(button.closest('.overlay')).opacity) > 0.95
                })()
                """)
            try await pause(0.2)
            try await snapshot(v, "fullscreen-saves")
            c.home()
        }
        try await toggle(false)
        try require(c.allowsDesktop && !c.changingMode, "Desktop actions not restored")
        try checkMenu(true)
        if let live = c.session {
            c.resume()
            try await webWait(
                live.view, "!TeleOS.fullscreen && !!document.querySelector('[data-action^=\"import:\"]:enabled')")
            c.closeGame()
            try await wait("close temporary full-screen session") { c.session == nil }
        }
        c.present(.library)
        c.row = c.games.count
        c.handle(.select)
        guard case .addGame = c.panel, c.choices[1].enabled else {
            throw CartridgeError("Manual import wasn't restored")
        }
        c.dismissPanel()
        c.dismissPanel()
        c.present(.details)
        try require(c.choices.first { $0.title == "Show in Finder" }?.enabled == true, "Finder wasn't restored")
        c.dismissPanel()
        print(
            "PASS display controls, blocked sheets, Finder and windowed restoration",
            native ? "native" : "simulated")
    }

    static func checkPadTester(_ host: ConsoleWindow) async throws {
        let c = host.console
        c.navigationPriority = NavigationPriority()
        c.perform(.controllers)
        try await tap(13, c)
        try await tap(1, c)
        guard case .player(0) = c.panel else {
            throw CartridgeError("Player 1 not reachable (input active \(c.hub.active), selection \(c.row))")
        }
        try await tap(1, c)
        guard case .testPad(0) = c.panel else {
            throw CartridgeError("Pad tester not reachable (input active \(c.hub.active), selection \(c.row))")
        }
        var pad = PadState(axes: [0.57, -0.36, -0.82, 0.31])
        for i in [1, 4, 7, 12, 15] { pad.buttons[i] = 1 }
        c.hub.simulate(index: 0, pad)
        try await pause(0.35)
        try capture(host.homeView, "test-controls")
        guard case .testPad(0) = c.panel else { throw CartridgeError("Input leaked out of tester") }
        c.hub.simulate(index: 0, PadState())
        pad = PadState()
        pad.buttons[0] = 1
        c.hub.simulate(index: 0, pad)
        try await wait("B hold in controller test") {
            if case .player(0) = c.panel { return true }
            return false
        }
        c.hub.simulate(index: 0, PadState())
        c.home()
        print("PASS native button and stick tester")
    }
}
#endif
