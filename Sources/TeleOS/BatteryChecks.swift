#if DEBUG
import AppKit
import CartridgeKit

/// Exercise the actual observer without changing the system power source or
/// broadcasting a synthetic wake to other apps.
@MainActor
private final class PowerFixture {
    private let wake = NotificationCenter()
    private var reading: HostPower

    init(_ host: ConsoleWindow, at initial: HostPower) {
        reading = initial
        host.monitorPower(MacHostPowerProvider(read: { self.reading }, wakeCenter: wake))
    }

    func send(_ value: HostPower) {
        reading = value
        wake.post(name: NSWorkspace.didWakeNotification, object: nil)
    }
}

extension ConsoleChecks {
    static func previewBattery(_ host: ConsoleWindow) async throws {
        let fixture = PowerFixture(host, at: .battery(percent: 16))
        print("Simulated Mac battery. The system power source is unchanged.")
        try await pause(2)
        fixture.send(.battery(percent: 15))
        try await pause(3)
        fixture.send(.battery(percent: 14))
        try await pause(5)
        fixture.send(.battery(percent: 9))
        try await pause(2)
        fixture.send(.external(percent: 9, charging: true))
    }

    static func checkBattery(_ host: ConsoleWindow) async throws {
        let c = host.console
        let hub = c.hub
        let alert = host.batteryHint
        let low = PadBattery(switchStatus: 0x20)
        let charging = PadBattery(switchStatus: 0x31)
        let normal = PadBattery(switchStatus: 0x60)
        hub.active = false
        let power = PowerFixture(host, at: .battery(percent: 14))
        try require(c.hostPower.percent == 14 && alert.isHidden, "Initial power snapshot or background gate")
        hub.active = true
        try require(alert.content == .macBattery(14), "Missed launch below 15%")
        power.send(.external(percent: 14, charging: false))
        try require(alert.isHidden && c.hostPower.percent == 14, "Idle AC did not clear the warning")
        for (reading, name) in [
            (HostPower.desktop, "mac-desktop"), (.unknown, "mac-unknown"),
            (.external(percent: 83, charging: false), "mac-plugged"),
            (.external(percent: 68, charging: true), "mac-charging"),
            (.battery(percent: 16), "mac-battery"), (.battery(percent: 15), "mac-amber"),
        ] {
            power.send(reading)
            try require(c.hostPower == reading && alert.isHidden, "Unexpected low alert for \(name)")
            try await pause(0.15)
            try capture(host.homeView, name)
        }
        let responder = host.window?.firstResponder
        power.send(.battery(percent: 14))
        try require(
            alert.content == .macBattery(14) && alert.content?.title == "Mac battery low · 14%"
                && host.window?.firstResponder === responder && c.panel == nil,
            "Mac warning text or menu focus changed")
        try await pause(0.3)
        try require(alert.frame.maxY < host.homeView.bounds.height * 0.87, "Battery card covered the Home clock")
        try capture(host.homeView, "mac-red")
        try capture(alert, "mac-warning")
        if let stage = host.window?.contentView { try capture(stage, "mac-home-warning") }
        power.send(.unknown)
        power.send(.battery(percent: 15))
        power.send(.battery(percent: 14))
        try require(alert.isHidden, "Unknown reading or upward fluctuation rearmed the alert")
        power.send(.battery(percent: 9))
        try require(alert.content == .macBattery(9), "Skipped percentages generated a stale alert")
        power.send(.external(percent: nil, charging: true))
        try require(alert.isHidden, "Known external power without a percentage did not clear the alert")
        print("PASS simulated Mac launch, wake, thresholds, fluctuations, unknown, desktop, AC and charging")
        for i in [1, 2] {
            let motor = ControllerRumble(profile: .switchPro) { _ in false }
            hub.simulate(index: i, PadState(), model: .proController, rumble: motor)
        }
        hub.simulate(index: 3, PadState())
        hub.simulateBattery(index: 0, PadBattery(switchStatus: 0x80))
        hub.simulateBattery(index: 1, charging)
        hub.simulateBattery(index: 2, normal)
        hub.simulateBattery(index: 3, PadBattery(fraction: 0.64, state: .discharging))
        c.perform(.controllers)
        try require(
            alert.isHidden && c.choices[2].controller?.battery == charging, "Charging pad triggered an alert")
        try require(
            c.choices.compactMap { $0.controller?.canRumble } == [false, true, true, false],
            "Rumble indicators did not match the connected controllers")
        try await pause(0.35)
        try capture(host.homeView, "controller-batteries")
        c.present(.player(1))
        try await pause(0.25)
        try capture(host.homeView, "charging-player")
        c.home()
        guard let game = c.games.first(where: { $0.id == "teleos.comet-run" }) else {
            throw CartridgeError("Missing sample game")
        }
        c.play(game)
        let live = try await playing(c, id: game.id)
        try await webWait(live.view, "TeleOS.playerCount === 1")
        let gameResponder = host.window?.firstResponder
        power.send(.battery(percent: 14))
        hub.simulateBattery(index: 1, low)
        power.send(.battery(percent: 11))
        try require(
            alert.content == .macBattery(14) && alert.player == nil && !alert.isHidden
                && host.window?.firstResponder === gameResponder && c.state == .playing && !live.suspended
                && alert.hitTest(.zero) == nil, "Mac warning interrupted gameplay or was overwritten")
        power.send(.external(percent: 11, charging: false))
        try require(alert.player == 1, "Plugging in the Mac lost a waiting controller")
        power.send(.battery(percent: 14))
        power.send(.external(percent: 14, charging: true))
        try require(alert.player == 1, "Host reset cleared an active controller warning")
        hub.simulateBattery(index: 1, charging)
        try require(alert.isHidden, "Queued Mac warning survived external power")
        hub.simulateBattery(index: 1, low)
        for percent in [14, 13, 9] { power.send(.battery(percent: percent)) }
        try require(alert.player == 1, "Queued Mac readings interrupted a controller")
        hub.simulateBattery(index: 1, charging)
        let start = ProcessInfo.processInfo.systemUptime
        try require(alert.content == .macBattery(9), "Host warnings failed to coalesce")
        for percent in [9, 10, 9] { power.send(.battery(percent: percent)) }
        try await wait("four-second Mac warning") { alert.isHidden }
        try require(
            ProcessInfo.processInfo.systemUptime - start >= 3.95 && c.state == .playing,
            "Host warning was dismissed early or suspended the game")
        power.send(.battery(percent: 10))
        power.send(.battery(percent: 9))
        try require(alert.isHidden, "Repeated a low Mac warning")
        power.send(.battery(percent: 8))
        try require(alert.content == .macBattery(8), "Missing next lower Mac warning")
        power.send(.external(percent: 8, charging: false))
        try require(alert.isHidden, "Power bounce left an alert visible")
        print("PASS four-second host warning in game, host/controller queuing, coalescing and cancellation")
        hub.simulateBattery(index: 1, low)
        try require(alert.player == 1 && !alert.isHidden, "Missing warning for Player 2")
        hub.simulateBattery(index: 1, charging)
        try require(alert.isHidden, "Charging did not clear a visible warning")
        hub.simulateBattery(index: 1, low)
        hub.simulateBattery(index: 2, low)
        try require(alert.player == 1, "Simultaneous warnings overwrote each other")
        hub.simulate(index: 3, PadState(axes: [0.8, 0, 0, 0]))
        hub.simulate(index: 3, PadState())
        try await pause(0.3)
        try require(
            host.playerHint.player == 3 && !host.playerHint.frame.intersects(alert.frame)
                && alert.hitTest(NSPoint(x: alert.frame.midX, y: alert.frame.midY)) == nil,
            "Battery warning blocked the unused-controller hint or game")
        try capture(alert, "battery-warning")
        try await wait("queued warning for Player 3") { alert.player == 2 }
        hub.simulate(index: 2, nil)
        try require(alert.isHidden, "Unplugged pad still had a warning")
        hub.simulateBattery(index: 1, PadBattery(switchStatus: 0x00))
        try require(alert.isHidden && c.state == .playing, "Repeated a warning or interrupted play")
        hub.simulateBattery(index: 1, normal)
        hub.simulateBattery(index: 1, low)
        try require(alert.player == 1, "Warning did not rearm")
        hub.simulate(index: 1, PadState(home: true))
        hub.simulate(index: 1, PadState())
        try require(c.suspended && c.panel == nil, "Battery warning hijacked Home")
        hub.simulateBattery(index: 1, charging)
        try require(hub.move(from: 1, to: 0), "Could not move charging controller")
        try require(hub.players[0]?.battery == charging && alert.isHidden, "Battery did not follow the controller")
        hub.active = false
        hub.simulateBattery(index: 3, PadBattery(fraction: 0.05, state: .discharging))
        try require(alert.isHidden, "Warning shown in background")
        hub.active = true
        try require(alert.player == 3, "A background battery change was lost")
        c.perform(.controllers)
        try await pause(0.3)
        try capture(host.homeView, "controller-critical")
        try await wait("temporary battery warning dismissal") { alert.isHidden }
        c.closeGame()
        try await wait("close battery check") { c.session == nil }
        print(
            "PASS controller batteries, charging, temporary low warnings, queue, focus, disconnect, Home and order")
    }
}
#endif
