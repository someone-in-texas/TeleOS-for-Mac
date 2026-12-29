#if DEBUG
import AppKit
import CartridgeKit

extension ConsoleChecks {
    static func checkPower(_ host: ConsoleWindow) async throws {
        let c = host.console
        let hub = c.hub
        try require(c.testing && hub.powerOutputs == nil, "Shutdown checks must have no hardware output")
        let empty = ControllerHub()
        let zero = await empty.powerDown()
        try require(zero == 0, "Empty console should shut down immediately")
        let late = ControllerHub()
        late.simulate(index: 0, PadState(), model: .proController)
        var now = ContinuousClock.now
        var lateRequests = [Set<String>]()
        late.powerOutputs = .init(
            sleep: { _ in now = now.advanced(by: .seconds(7)) },
            disconnect: { lateRequests.append($0) })
        let lateRemaining = await late.powerDown(now: { now })
        try require(
            lateRemaining == 1 && lateRequests == [["Pro Controller"]], "Late wake skipped the shutdown fallback")
        let stuck = ControllerHub()
        stuck.simulate(index: 0, PadState(), model: .horipad)
        stuck.simulate(index: 1, PadState(), model: .proController)
        var fallback = Set<String>()
        stuck.powerOutputs = .init(sleep: { _ in }, disconnect: { fallback = $0 })
        let deadline = Task { await stuck.powerDown() }

        for i in 1...3 { hub.simulate(index: i, PadState(), model: i == 3 ? nil : .proController) }
        var sleepRequests = [String]()
        var disconnectRequests = Set<String>()
        var quits = 0
        hub.powerOutputs = .init(
            sleep: { sleepRequests.append($0) },
            disconnect: { disconnectRequests.formUnion($0) }
        )
        try require(hub.move(from: 1, to: 2), "Could not swap the two Pro Controllers")
        c.present(.player(1))
        guard let sleep = c.choices.first(where: { $0.title == "Disconnect Controller" }) else {
            throw CartridgeError("Missing individual sleep command")
        }
        sleep.action()
        try require(sleepRequests == ["test-2"] && disconnectRequests.isEmpty, "Wrong player sent to sleep")
        sleepRequests.removeAll()
        hub.simulate(index: 2, nil)
        try require(hub.players[1] == nil && hub.players[2]?.canSleep == true, "Sleep displaced another player")
        var wake = PadState()
        wake.buttons[1] = 1
        hub.simulate(index: 2, wake, model: .proController)
        try require(
            hub.players[1]?.canSleep == true && hub.frames[1]?.buttons[1] == 0,
            "Returning Pro Controller lost its seat or passed through a wake press")
        hub.simulate(index: 2, PadState())
        c.home()
        c.quitRequested = { quits += 1 }
        c.toast = nil
        c.displayMode(fullscreen: true)
        try await tap(12, c)
        try require(c.tool == .power, "Up from the shelf did not focus Power")
        var held = PadState()
        held.buttons[1] = 1
        hub.simulate(index: 0, held)
        guard case .power(_, true) = c.panel else { throw CartridgeError("Controller confirmation missing") }
        held.buttons[13] = 1
        hub.simulate(index: 0, held)
        hub.simulate(index: 0, PadState())
        held.buttons[13] = 0
        hub.simulate(index: 0, held)
        try await pause(0.38)
        hub.simulate(index: 0, PadState())
        guard case .power(_, true) = c.panel else { throw CartridgeError("Repeated press dismissed warning") }
        try require(!c.poweringOff && c.row == 0 && c.choices[c.row].title == "Cancel", "Unsafe default action")
        try await tap(1, c)
        try require(c.panel == nil && !c.poweringOff, "Default confirmation did not cancel")
        try await tap(1, c)
        try await tap(13, c)
        try require(c.row == 1 && c.choices[c.row].danger, "Pad cannot reach Power Off")
        let pendingAction = c.choices[c.row].action
        c.displayMode(fullscreen: true, changing: true)
        pendingAction()
        try require(c.panel == nil && !c.poweringOff, "Power confirmation remained active during transition")
        c.displayMode(fullscreen: false)
        try await tap(13, c)
        try require(c.tool == nil, "Down did not return to the shelf")

        guard let game = c.games.first(where: { $0.id == "teleos.comet-run" }) else {
            throw CartridgeError("No test game")
        }
        c.play(game)
        let live = try await playing(c, id: game.id)
        let v = live.view
        c.requestPowerOff()
        try require(c.panel == nil && c.state == .playing, "Power Off worked outside Home")
        _ = try await js(
            v,
            """
            window.endEvents = []
            window.addEventListener('teleos:close', () => endEvents.push('close'))
            window.addEventListener('pagehide', () => endEvents.push('hide'))
            """)
        guard let window = host.window else { throw CartridgeError("Missing console window") }
        try require(!host.windowShouldClose(window), "Window closed before shutdown")
        guard case .power(_, false) = c.panel else { throw CartridgeError("Missing unsaved progress warning") }
        try require(c.row == 0 && c.suspended, "Window close did not suspend safely")
        c.handle(.back)
        try require(c.suspended && c.session === live && c.panel == nil, "Cancel closed the suspended game")
        c.displayMode(fullscreen: true)
        c.requestPowerOff()
        guard case .power(_, false) = c.panel else { throw CartridgeError("Missing fullscreen progress warning") }
        c.handle(.back)
        try await tap(12, c)
        try await tap(1, c)
        guard case .power(_, true) = c.panel else { throw CartridgeError("Missing pad warning") }
        pendingAction()
        try require(!c.poweringOff && sleepRequests.isEmpty && disconnectRequests.isEmpty, "Stale confirmation")
        try await pause(0.34)
        try capture(host.homeView, "power-confirmation")
        if CommandLine.arguments.contains("--window-close") {
            c.handle(.back)
            try require(!host.windowShouldClose(window), "Close skipped normal game teardown")
            guard case .power(_, false) = c.panel else { throw CartridgeError("Window close showed a pad warning") }
            c.handle(.down)
            c.handle(.select)
        } else {
            try await tap(13, c)
            try await tap(1, c)
        }
        try require(c.poweringOff && !host.windowShouldClose(window), "A second close interrupted safe shutdown")
        c.requestQuit()
        try await wait("sleep and disconnect requests") { sleepRequests.count == 3 && !disconnectRequests.isEmpty }
        try require(Set(sleepRequests) == ["test-0", "test-1", "test-2"], "Wrong pads received sleep")
        try require(disconnectRequests == ["Test Gamepad 3"], "Wrong Bluetooth targets")
        try require(c.poweringOff && !hub.active && c.session === live && quits == 0, "Closed before sleep")
        for i in 0...2 { hub.simulate(index: i, nil) }
        try await pause(0.18)
        try require(quits == 0 && c.session === live && !c.atHome, "Did not wait for remaining controller")
        hub.simulate(index: 3, nil)
        let disconnected = ContinuousClock.now
        try await pause(0.85)
        try require(quits == 0 && c.poweringOff && !c.shutdownComplete, "Power screen disappeared too quickly")
        try capture(host.homeView, "powering-off")
        try await wait("normal quit after power off") { quits == 1 }
        try require(disconnected.duration(to: .now) >= .milliseconds(1700), "Shutdown confirmation was too short")
        try await webWait(v, "endEvents.join(',') === 'close,hide'")
        try require(c.session == nil && c.shutdownComplete && !c.stats.active, "Shutdown left a live session")
        let unconfirmed = await deadline.value
        try require(
            unconfirmed == 2 && fallback == ["Lic Pro Controller", "Pro Controller"],
            "Missing timeout or shutdown fallback (remaining \(unconfirmed), calls \(fallback.sorted()))")
        print(
            "PASS window close, fullscreen controller confirmation, cancel, four shutdown requests, timeout, game close and quit"
        )
    }
}
#endif
