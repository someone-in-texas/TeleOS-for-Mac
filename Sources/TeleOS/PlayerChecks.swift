#if DEBUG
import AppKit
import CartridgeKit
import WebKit

extension ConsoleChecks {
    static func chooseQuickRace(_ c: Console, _ web: WKWebView) async throws {
        try await webWait(web, "TeleOS.playerCount === 1 && document.querySelector('.picked')?.id === 'campaign'")
        for _ in 0..<3 { try await tap(13, c) }
        try await webWait(web, "document.querySelector('.picked')?.id === 'start'")
        try await tap(1, c)
        try await webWait(web, "document.querySelector('.picked')?.id === 'launch'")
    }

    static func startQuickRace(_ c: Console, _ web: WKWebView) async throws {
        try await chooseQuickRace(c, web)
        try await tap(1, c)
        try await webWait(web, "TeleOS.playerCount === 4 && document.body.dataset.page === 'flight'")
    }

    /// Run a complete ordinary solo flight with just one simulated device.
    /// Drive the actual input and simulation without writing the score.
    static func checkSolo(_ host: ConsoleWindow) async throws {
        let c = host.console
        guard let game = c.games.first(where: { $0.id == "teleos.comet-run" }) else {
            throw CartridgeError("Missing Comet Run")
        }
        c.play(game)
        let web = try await playing(c, id: game.id).view
        try await webWait(
            web,
            """
            document.querySelector('canvas')?.dataset.state === 'title' &&
            navigator.getGamepads().filter(Boolean).length === 1 && !localStorage.getItem('record')
            """)
        try await startQuickRace(c, web)
        try await webWait(
            web,
            """
            document.querySelector('canvas').dataset.state === 'flight' && document.querySelectorAll('.score').length === 1
            """)
        if CommandLine.arguments.contains("--offscreen") {
            // The first ring is at center. Boost at intervals and leave the
            // game in its ordinary drop-in mode with no second player.
            _ = try await js(web, "advanceTestDisplay(53)")
            try await webWait(web, "document.querySelector('.score b').textContent.includes('0100')")
            try await snapshot(web, "comet-solo")
            var boost = PadState()
            boost.buttons[1] = 1
            for _ in 0..<17 {
                if try await js(web, "document.querySelector('canvas').dataset.state === 'finish'") as? Bool == true
                {
                    break
                }
                c.hub.simulate(index: 0, boost)
                _ = try await js(web, "advanceTestDisplay(2)")
                c.hub.simulate(index: 0, PadState())
                _ = try await js(web, "advanceTestDisplay(61)")
            }
            _ = try await js(web, "advanceTestDisplay(100)")
        }
        try await webWait(web, "document.querySelector('canvas').dataset.state === 'finish'", timeout: 85)
        let result = try await js(web, "document.getElementById('results').innerText") as? String
        let record = try await js(web, "localStorage.getItem('record')") as? String
        guard let result, let record, result.contains("P1"), !result.contains("P2"),
            result.contains(record + " points")
        else { throw CartridgeError("The solo result and saved record did not match") }
        try await checkPodium(web, image: "comet-solo-result")
        try await tap(0, c)
        try await webWait(web, "document.querySelector('canvas').dataset.state === 'title'")
        c.closeGame()
        try await wait("close solo flight") { c.session == nil }
        print("PASS solo Comet Run from start to results and back to title", result)
    }

    /// The simulated hardware index stays attached to a device, even when
    /// Change Order assigns that device another player number.
    static func checkOrder(_ host: ConsoleWindow) async throws {
        let c = host.console
        let hint = host.playerHint
        let hub = c.hub
        for i in 1...3 { hub.simulate(index: i, PadState()) }
        c.toast = nil
        let original = hub.players.map { $0?.name }
        try require(original.compactMap { $0 }.count == 4, "Missing controllers")
        c.perform(.controllers)
        try await pause(0.35)
        try capture(host.homeView, "four-controllers")
        c.dismissPanel()
        guard let sample = c.games.first(where: { $0.id == "teleos.comet-run" }) else {
            throw CartridgeError("Missing sample")
        }
        let solo = try sampleGame(c)
        c.add(solo.manifest)
        c.play(solo)
        let live = try await playing(c, id: solo.id)
        let v = live.view
        try await webWait(
            v,
            "TeleOS.maxPlayers === 1 && !TeleOS.setPlayerCount(2) && !!document.querySelector('[data-action=play]')"
        )
        try await webWait(
            v,
            """
            TeleOS.playerCount === 1 && navigator.getGamepads().length === 4 &&
            navigator.getGamepads().filter(Boolean).length === 1 && navigator.getGamepads()[0].switchLayout
            """)
        hub.simulate(index: 1, PadState(axes: [0.18, 0, 0, 0]))
        try require(hint.isHidden, "Stick drift prompted a controller change")
        hub.simulate(index: 1, PadState())
        var extra = PadState()
        extra.buttons[0] = 1
        hub.simulate(index: 1, extra)
        try await pause(0.25)
        try require(c.state == .playing && hint.player == 1 && !hint.isHidden, "Missing Player 2 hint")
        try require(
            hint.hitTest(NSPoint(x: hint.frame.midX, y: hint.frame.midY)) == nil
                && hint.frame.width < v.bounds.width * 0.36, "Hint blocked game input")
        try capture(hint, "player-hint")
        try await webWait(v, "navigator.getGamepads()[1] === null && !TeleOS.suspended")
        do {
            try await webWait(
                v, "!document.documentElement.dataset.controller && !!document.querySelector('[data-action=play]')")
        }
        try await wait("temporary hint dismissal") { hint.isHidden }
        hub.simulate(index: 1, PadState())
        hub.simulate(index: 1, extra)
        hub.simulate(index: 1, PadState())
        try require(hint.isHidden, "Repeating the same input caused hint spam")
        hub.simulate(index: 2, PadState(axes: [0, 0, 0, 0.8]))
        try require(hint.player == 2, "Right stick did not identify Player 3")
        hub.simulate(index: 2, PadState())
        hub.simulate(index: 2, PadState(home: true))
        hub.simulate(index: 2, PadState())
        guard case .order(nil) = c.panel else { throw CartridgeError("Home shortcut did not open Change Order") }
        try require(c.suspended && hint.isHidden && c.row == 2, "Wrong shortcut focus or game state")
        try await pause(0.33)
        try capture(host.homeView, "controller-order")
        try await tap(2, c, player: 2)
        try require(
            hub.players[0]?.name == original[2] && hub.players[2]?.name == original[0],
            "X did not swap the requested pad with Player 1")
        c.home()
        try require(c.selected?.id == live.game.id, "Closing Change Order lost the suspended cover")
        try await tap(0, c, player: 2)
        try require(c.state == .playing && c.session === live, "Order change discarded the game")
        try await webWait(
            v,
            """
            !TeleOS.suspended && navigator.getGamepads().filter(Boolean).length === 1 &&
            navigator.getGamepads()[0]?.id === 'Test Gamepad 2' &&
            !navigator.getGamepads()[0].buttons.some(b => b.pressed)
            """)
        do {
            try await tap(0, c, player: 2)
            try await webWait(v, "document.documentElement.dataset.controller === 'standard'")
        }
        var former = PadState()
        former.buttons[1] = 1
        hub.simulate(index: 0, former)
        try require(hub.frames[2]?.buttons[1] == 1, "Former Player 1 input did not reach the new seat")
        try require(hint.player == 2, "Missing hint for former Player 1")
        try await webWait(
            v, "navigator.getGamepads()[2] === null && !navigator.getGamepads()[0].buttons[1].pressed")
        try await advance(c)
        hub.simulate(index: 0, PadState())
        do {
            try await webWait(
                v,
                "document.documentElement.dataset.controller === 'standard' && !!document.querySelector('[data-action=play]')"
            )
        }
        hub.simulate(index: 2, nil)
        try await webWait(v, "navigator.getGamepads().every(pad => pad === null)")
        try require(hub.players[0] == nil && hub.players[2]?.name == original[0], "Disconnect changed other seats")
        c.home()
        c.perform(.controllers)
        c.handle(.select)
        guard case .order(nil) = c.panel else { throw CartridgeError("Change Order not available from Home") }
        c.handle(.down)
        c.handle(.select)
        guard case .order(2) = c.panel else { throw CartridgeError("Could not select Player 3") }
        try require(c.row == 0, "Empty Player 1 not offered")
        try await pause(0.25)
        try capture(host.homeView, "controller-move")
        c.handle(.select)
        try require(hub.players[0]?.name == original[0] && hub.players[2] == nil, "Could not fill empty Player 1")
        hub.simulate(index: 2, PadState())
        try require(hub.players.map { $0?.name } == original, "Reconnection broke the new order")
        c.home()
        c.resume()
        try await webWait(
            v, "navigator.getGamepads()[0].switchLayout && navigator.getGamepads().filter(Boolean).length === 1")
        c.closeGame()
        try await wait("close solo game") { c.session == nil }
        print("PASS", solo.title, "exclusive input, hint, Home, order, promotion, held input, reconnect and resume")

        c.play(sample)
        let multiplayer = try await playing(c, id: sample.id)
        let web = multiplayer.view
        try await startQuickRace(c, web)
        try await webWait(web, "TeleOS.playerCount === 4 && navigator.getGamepads().filter(Boolean).length === 4")
        _ = try await js(web, "TeleOS.setPlayerCount(2)")
        try await wait("two-seat mode") { multiplayer.access.count == 2 }
        try await webWait(
            web,
            """
            navigator.getGamepads().filter(Boolean).length === 2 && !TeleOS.setPlayerCount(0) &&
            !TeleOS.setPlayerCount(5) && !TeleOS.setPlayerCount(1.5) && TeleOS.playerCount === 2
            """)
        _ = try await js(web, "window.firstSample = navigator.getGamepads()[0]; void 0")
        hub.simulate(index: 1, PadState(axes: [-0.7, 0, 0, 0]))
        try require(hint.isHidden, "Hint shown for active Player 2")
        try await webWait(web, "navigator.getGamepads()[1].axes[0] < -0.6")
        try await webWait(web, "navigator.getGamepads()[0] === window.firstSample")
        var held = PadState()
        held.buttons[0] = 1
        hub.simulate(index: 3, held)
        try require(hint.player == 3, "Player 4 was not restricted")
        _ = try await js(web, "TeleOS.setPlayerCount(4)")
        try await webWait(
            web,
            """
            navigator.getGamepads().filter(Boolean).length === 4 &&
            !navigator.getGamepads()[3].buttons[0].pressed && navigator.getGamepads()[1].axes[0] < -0.6
            """)
        try require(hint.isHidden, "An obsolete prompt stayed on screen")
        hub.simulate(index: 3, PadState())
        hub.simulate(index: 3, held)
        try await webWait(web, "navigator.getGamepads()[3].buttons[0].pressed")
        hub.simulate(index: 3, PadState())
        hub.simulate(index: 1, PadState())
        let tapped = try await js(
            web,
            """
            (() => {
                const pad = navigator.getGamepads()[1];
                const state = {id:pad.id, index:1, axes:[0,0,0,0], switchLayout:false, buttons:Array(16).fill(0)};
                TeleOS.pollGamepads();
                state.buttons[3] = 1;
                __teleos.inputAt(1, state);
                state.buttons[3] = 0;
                __teleos.inputAt(1, state);
                const raw = navigator.getGamepads()[1];
                const a = TeleOS.pollGamepads()[1], b = TeleOS.pollGamepads()[1];
                return !raw.buttons[3].pressed && a.buttons[3].pressed && !b.buttons[3].pressed &&
                    Object.isFrozen(a.buttons) && Object.isFrozen(a) && a.axes[0] === 0;
            })()
            """)
        try require(tapped as? Bool == true, "A between-frame tap was dropped or repeated")
        print("PASS single-controller updates and short taps between game frames")
        c.closeGame()
        try await wait("close multiplayer game") { c.session == nil }
        print("PASS dynamic game modes, only new seats wait for button release")
    }
}
#endif
