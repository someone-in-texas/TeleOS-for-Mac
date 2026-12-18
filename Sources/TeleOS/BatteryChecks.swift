#if DEBUG
import AppKit
import CartridgeKit

extension ConsoleChecks {
    static func checkBattery(_ host: ConsoleWindow) async throws {
        let c = host.console
        let hub = c.hub
        let alert = host.batteryHint
        let low = PadBattery(switchStatus: 0x20)
        let charging = PadBattery(switchStatus: 0x31)
        let normal = PadBattery(switchStatus: 0x60)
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
