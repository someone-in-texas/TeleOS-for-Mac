#if DEBUG
import AppKit
import CartridgeKit
import GameController

extension ConsoleChecks {
    /// macOS can announce both extended profiles before either HID endpoint.
    /// Standalone snapshots exercise this ordering without touching hardware.
    private static func checkProProfiles() async throws {
        let hub = ControllerHub()
        guard let pro = hub.catalog.builtIns.first(where: { $0.driver.model == .proController }) else {
            throw CartridgeError("Missing packaged Pro Controller")
        }
        hub.autoLights = false
        // Both pads use the system haptics engine. Only the identified Pro
        // Controller should get the lighter cue while waiting for direct HID.
        hub.active = true
        for profile in [nil, pro] {
            var sent: RumbleEffect?
            let motor = ControllerRumble(profile: .system) { effect in
                if let effect { sent = effect }
                return true
            }
            hub.simulate(index: 0, PadState(), rumble: motor, profile: profile)
            guard let connection = hub.connection(for: 0) else { throw CartridgeError("Missing system pad") }
            hub.pulse(.cover, player: 0, connection: connection)
            try await pause(0.08)
            try require(
                sent == MenuHaptic.cover.effect(for: profile == nil ? nil : .proController),
                "System menu pulse didn't match the controller")
            hub.simulate(index: 0, nil)
        }
        hub.active = false
        let profiles = [GCController.withExtendedGamepad(), GCController.withExtendedGamepad()]
        hub.reconcile(profiles, for: pro, addingDirect: false)
        try require(hub.players.compactMap { $0 }.count == 2, "Missing GameController fallback")
        for i in [1, 2] {
            hub.reconcile(profiles, for: pro, addingDirect: true)
            hub.simulate(index: i, PadState(), model: .proController)
            hub.reconcile(profiles.reversed(), for: pro, addingDirect: false)
            try require(
                hub.players.map { $0 != nil } == [true, true, false, false]
                    && hub.players.compactMap { $0 }.filter(\.canSleep).count == i,
                "Late HID registration duplicated a controller or left an empty seat")
        }
        hub.simulate(index: 1, nil)
        hub.reconcile([profiles[0]], for: pro, addingDirect: false)
        try require(hub.players.compactMap { $0 }.count == 1, "Sleeping pad returned as a duplicate")
    }

    /// Real main-frame WebKit messages and native timers, simulated motors.
    static func checkRumble(_ host: ConsoleWindow) async throws {
        let c = host.console
        let hub = c.hub
        try require(c.testing && hub.powerOutputs == nil, "Rumble checks must be isolated from hardware")
        try await checkProProfiles()
        guard let game = c.games.first(where: { $0.id == "teleos.comet-run" }) else {
            throw CartridgeError("Missing sample game")
        }
        var events = [String]()
        var last: RumbleEffect?
        func connect(_ index: Int) {
            let motor = ControllerRumble(profile: .switchPro) { effect in
                if let effect { last = effect }
                events.append("\(index)" + (effect == nil ? "-" : "+"))
                return true
            }
            hub.simulate(index: index, PadState(), model: .proController, rumble: motor)
        }
        for i in [1, 2] { connect(i) }
        hub.simulate(index: 3, PadState(), rumble: ControllerRumble(profile: .system) { _ in false })
        try require(c.menuHaptics, "Menu haptics should start on")
        var textures = Set<[UInt8]>()
        let pro = SwitchPad.proController
        for cue in MenuHaptic.allCases {
            let pulse = cue.effect(for: nil)
            try require(
                !pulse.silent && pulse.duration <= 25 && pulse.startDelay == 0
                    && max(pulse.strongMagnitude, pulse.weakMagnitude) <= 0.1,
                "Menu effect was silent or too strong")
            let soft = cue.effect(for: pro)
            try require(
                soft.duration < pulse.duration && soft.strongMagnitude <= pulse.strongMagnitude / 2
                    && soft.weakMagnitude <= pulse.weakMagnitude / 2,
                "Pro Controller menu cue wasn't softened")
            guard let report = pro.rumble(soft, counter: 0), report != pro.rumble(nil, counter: 0),
                report != pro.rumble(pulse, counter: 0), textures.insert(report).inserted
            else { throw CartridgeError("Pro Controller lost a menu texture after amplitude rounding") }
        }
        func menuPress(_ button: Int, _ expected: MenuHaptic?) async throws {
            events.removeAll()
            last = nil
            var down = PadState()
            down.buttons[button] = 1
            hub.simulate(index: 1, down)
            hub.simulate(index: 1, PadState())
            try await pause(0.11)
            try require(
                events == (expected == nil ? [] : ["1+", "1-"]) && last == expected?.effect(for: pro),
                "Wrong menu pulse for button \(button): \(events)")
        }
        c.chimes = false
        c.focusCard(0)
        try await menuPress(14, nil)
        try await menuPress(15, .cover)
        try await menuPress(13, .tick)
        try await menuPress(1, .select)
        try await menuPress(0, .back)
        c.openShops()
        await c.shops.firstLoad?.value
        guard let gallery = c.shops.shops.first(where: \.official), !c.shops.canUseNetwork else {
            throw CartridgeError("Missing offline Gallery for shop feedback")
        }
        c.shops.browse(gallery.id)
        c.shops.chooseRow(0)
        try await pause(0.15)
        try await menuPress(12, .tick)
        try require(c.shops.focusedTool == .wish, "Up did not select the heart")
        try await menuPress(12, nil)
        try await menuPress(15, .tick)
        try require(c.shops.focusedTool == .refresh, "Right did not select Refresh")
        try await menuPress(13, .cover)
        try require(c.shops.focusedTool == nil, "Down did not return to the game")
        c.dismissPanel()
        c.present(.settings)
        c.chooseCategory(.controllers, enter: true)
        guard let row = c.choices.firstIndex(where: { $0.id == "menuHaptics" }) else {
            throw CartridgeError("Missing Menu haptics setting")
        }
        c.row = row
        try await menuPress(1, nil)
        try require(!c.menuHaptics && !c.defaults.bool(forKey: "menuHaptics"), "Didn't save haptic opt-out")
        try await menuPress(12, nil)
        try await menuPress(13, nil)
        try await menuPress(1, .select)
        c.handle(.down)
        c.dismissPanel()
        try await pause(0.1)
        try require(events == ["1+", "1-"], "Desktop input produced a pulse")
        // Gameplay below still has its own actuator while menu pulses are off.
        c.menuHaptics = false
        events.removeAll()
        print("PASS subtle menu pulses, muted sound, boundaries, initiating pad, desktop and saved opt-out")
        c.present(.player(1))
        try require(c.choices.contains { $0.title == "Disconnect Controller" }, "Missing Pro Controller sleep")
        c.dismissPanel()
        c.play(game)
        let live = try await playing(c, id: game.id)
        let web = live.view
        try await webWait(web, "TeleOS.playerCount === 1 && navigator.getGamepads()[0].vibrationActuator === null")
        try await webWait(
            web, "[0, 1, 2, 3, 4, -1, 1.5, '1'].every(i => TeleOS.getRumbleCapabilities(i) === null)")
        guard let token = hub.frames[1]?.rumble?.id else { throw CartridgeError("Missing simulated motor") }
        // Bypass the JS API using the real token to check native enforcement.
        _ = try await js(
            web,
            """
            window.direct = (index, duration = 100) => webkit.messageHandlers.gamepadRumble.postMessage(
              JSON.stringify({index, id: '\(token)', effect: {
                duration, startDelay: 0, strongMagnitude: 0.5, weakMagnitude: 0
              }}))
            direct(1).then(v => window.blocked = v)
            true
            """)
        try await webWait(web, "window.blocked === 'preempted'")
        _ = try await js(
            web,
            """
            window.motor = i => navigator.getGamepads()[i]?.vibrationActuator
            window.cap = i => TeleOS.getRumbleCapabilities(i)
            window.pulse = (i, duration, delay = 0) => motor(i).playEffect('dual-rumble', {
              duration, startDelay: delay, strongMagnitude: 0.6, weakMagnitude: 0.2
            })
            window.results = {}
            TeleOS.setPlayerCount(4)
            """)
        try await webWait(
            web,
            """
            motor(1)?.effects.includes('dual-rumble') && motor(2)?.type === 'dual-rumble' &&
            motor(1) !== motor(2) && navigator.getGamepads()[1].mapping === 'standard' &&
            navigator.getGamepads()[1].id === navigator.getGamepads()[2].id &&
            navigator.getGamepads()[0].hapticActuators.length === 0
            """)
        try await webWait(
            web,
            """
            cap(0) === null && [1, 2].every(i => {
              const c = cap(i), levels = c.magnitudeLevels
              return Object.isFrozen(c) && Object.isFrozen(levels) && levels.length === 100 &&
                c.minMagnitude === 0 && c.maxMagnitude === 1 && levels[0] === 0 && levels[99] === 1 &&
                levels.every((value, n) => !n || value > levels[n - 1]) &&
                c.strongFrequencyHz === 160 && c.weakFrequencyHz === 320 &&
                c.maxDuration === 5000 && c.maxStartDelay === 5000
            }) && cap(3).magnitudeLevels === null && cap(3).strongFrequencyHz === null &&
              cap(3).weakFrequencyHz === null && cap(3).maxMagnitude === 1
            """)
        try require(events.isEmpty, "Rumble played without a game request")
        _ = try await js(
            web,
            """
            Promise.all([
              direct(-1), direct(2), direct(1, 6000), direct(1, -1),
              motor(1).playEffect('dual-rumble', {strongMagnitude: 2}).catch(e => e.name),
              motor(1).playEffect('trigger-rumble').catch(e => e.name)
            ]).then(v => results.invalid = v.join(','))
            true
            """)
        try await webWait(
            web, "results.invalid === 'preempted,preempted,preempted,preempted,TypeError,NotSupportedError'")
        try require(events.isEmpty, "Invalid WebKit request reached a motor")
        _ = try await js(
            web,
            """
            window.first = motor(1)
            pulse(1, 40).then(v => results.short = v)
            pulse(2, 9000).then(v => results.long = v)
            true
            """)
        try await webWait(web, "results.short === 'complete'")
        try require(events == ["1+", "2+", "1-"] && last?.duration == 5000, "Wrong motor, duration or stop")
        try require(last?.strongMagnitude == 0.6 && last?.weakMagnitude == 0.2, "Lost dual-rumble magnitudes")
        _ = try await js(web, "motor(2).reset().then(v => results.reset = v); true")
        try await webWait(web, "results.long === 'preempted' && results.reset === 'complete'")
        try require(events.last == "2-", "Reset did not stop the second motor")

        events.removeAll()
        _ = try await js(
            web,
            """
            pulse(1, 2000, 500).then(v => results.delayed = v)
            pulse(1, 2000).then(v => results.replaced = v)
            pulse(2, 2000).then(v => results.excluded = v)
            true
            """)
        try await webWait(web, "results.delayed === 'preempted'")
        try await wait("both motors") { events == ["1+", "2+"] }
        _ = try await js(web, "window.second = motor(2); TeleOS.setPlayerCount(2)")
        try await webWait(
            web, "!motor(2) && cap(2) === null && cap(3) === null && results.excluded === 'preempted'")
        try require(events.last == "2-", "Lowering the player limit stopped the wrong pad")
        c.home()
        try await webWait(web, "TeleOS.suspended && cap(1) === null && results.replaced === 'preempted'")
        try require(events == ["1+", "2+", "2-", "1-"], "Home left a motor running")
        _ = try await js(web, "direct(1).then(v => results.home = v); true")
        try await webWait(web, "results.home === 'preempted'")
        try require(hub.move(from: 1, to: 2), "Could not swap two identical controllers")
        c.resume()
        try await webWait(web, "!TeleOS.suspended && motor(1) && motor(1) !== first && cap(1)?.magnitudeLevels")
        events.removeAll()
        _ = try await js(
            web,
            """
            first.pulse(1, 100).then(v => results.stale = v)
            second.pulse(1, 100).then(v => results.hidden = v)
            pulse(1, 3000).then(v => results.unplugged = v)
            true
            """)
        try await webWait(web, "results.stale === false && results.hidden === false")
        try await wait("rumble after swap") { events == ["2+"] }
        hub.simulate(index: 2, nil)
        try await webWait(web, "results.unplugged === 'preempted' && !motor(1) && cap(1) === null")
        try require(events.last == "2-", "Disconnect did not cancel rumble")
        connect(2)
        try await webWait(web, "motor(1)?.type === 'dual-rumble'")
        _ = try await js(web, "pulse(1, 3000).then(v => results.blur = v); true")
        try await wait("rumble before focus loss") { events == ["2+", "2-", "2+"] }
        hub.active = false
        try await webWait(web, "results.blur === 'preempted'")
        try require(events.last == "2-", "Losing focus did not stop rumble")
        hub.active = true
        events.removeAll()
        _ = try await js(web, "pulse(1, 3000).then(v => results.close = v); true")
        try await wait("replacement pad") { events == ["2+"] }
        c.closeGame()
        try await wait("game close") { c.session == nil }
        try require(events.last == "2-", "Game close did not stop rumble")
        print(
            "PASS two Pro Controllers, rumble, duration cap, reset, preemption, limits, swap, Home, unplug and close"
        )
    }
}
#endif
