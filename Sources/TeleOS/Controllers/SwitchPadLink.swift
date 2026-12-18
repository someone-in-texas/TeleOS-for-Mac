import CartridgeKit
import Foundation
@preconcurrency import IOKit.hid

/// IOHID callbacks run on the main run loop. Writes can block, so each
/// physical controller has its own serial output queue and packet counter.
@MainActor
final class SwitchPadLink {
    private let monitor = HIDMonitor()
    private var devices: [ObjectIdentifier: Endpoint] = [:]
    var connected: ((String, SwitchPad) -> Void)?
    var disconnected: ((String, Bool) -> Void)?
    var report: ((String, PadState) -> Void)?
    var batteryChanged: ((String, PadBattery?) -> Void)?
    var status: ((String, String?) -> Void)?
    var automaticPlayer: ((String) -> Int?)?
    var rumbleFailed: ((String) -> Void)?

    @MainActor private final class Endpoint {
        let key: String
        let model: SwitchPad
        let device: IOHIDDevice
        let writes = DispatchQueue(label: "TeleOS.controller.output")
        var input = SwitchPad.Input()
        var fullReports = false
        var counter: UInt8 = 0
        var pending: SwitchPad.Command?
        var queued: SwitchPad.Command?
        var generation = 0
        var checkingLight: Int?
        var setupComplete = false
        var vibrationEnabled = false
        var motors: RumbleEffect?
        var writingMotors = false

        init(key: String, model: SwitchPad, device: IOHIDDevice) {
            self.key = key
            self.model = model
            self.device = device
        }

        func write(
            _ packet: [UInt8], group: DispatchGroup? = nil, completion: (@MainActor (Bool) -> Void)? = nil
        ) {
            counter &+= 1
            writes.async(group: group) { [device] in
                let result = IOHIDDeviceSetReport(
                    device, kIOHIDReportTypeOutput, CFIndex(packet[0]), packet, packet.count)
                if let completion { DispatchQueue.main.async { completion(result == kIOReturnSuccess) } }
            }
        }
    }

    func start(_ profiles: [ControllerProfile]) -> Bool {
        monitor.added = { [weak self] device, profile in
            if let model = profile.driver.model { self?.add(device, model: model) }
        }
        monitor.removed = { [weak self] device in self?.remove(device) }
        monitor.input = { [weak self] device, _, _, bytes in self?.read(device, bytes) }
        return monitor.start(profiles.filter { $0.bundled && $0.driver.model != nil })
    }

    func stop() {
        // During quit the run loop may stop before the next motor refresh.
        // Queue a final neutral report behind any in-flight write on each pad.
        let stopping = DispatchGroup()
        for endpoint in devices.values where endpoint.writingMotors {
            if let packet = endpoint.model.rumble(nil, counter: endpoint.counter) {
                endpoint.write(packet, group: stopping)
            }
        }
        _ = stopping.wait(timeout: .now() + 0.15)
        monitor.stop()
        devices.removeAll()
    }

    // IOHID and IOBluetooth use different separators for the same address.
    static func deviceKey(_ serial: String) -> String {
        "hid-" + serial.lowercased().replacingOccurrences(of: "-", with: ":")
    }

    private func add(_ device: IOHIDDevice, model: SwitchPad) {
        let identity = ObjectIdentifier(device)
        guard devices[identity] == nil else { return }

        // Keep the serial in memory only. Never send it to the web view or logs.
        var key = Self.deviceKey(
            (IOHIDDeviceGetProperty(device, kIOHIDSerialNumberKey as CFString) as? String)
                ?? String(describing: identity))
        if devices.values.contains(where: { $0.key == key }) { key += String(describing: identity) }
        let endpoint = Endpoint(key: key, model: model, device: device)
        devices[identity] = endpoint
        // The macOS Nintendo driver reads calibration and assigns its own
        // default light during pairing. Let that exchange finish first.
        endpoint.setupComplete = model != .proController
        connected?(key, model)
        if !endpoint.setupComplete {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self, weak endpoint] in
                guard let endpoint else { return }
                endpoint.setupComplete = true
                if let action = endpoint.queued, endpoint.pending == nil {
                    endpoint.queued = nil
                    self?.send(action, to: endpoint.key)
                }
            }
        }
    }

    private func remove(_ device: IOHIDDevice) {
        guard let endpoint = devices.removeValue(forKey: ObjectIdentifier(device)) else { return }
        disconnected?(endpoint.key, endpoint.pending == .sleep)
    }

    private func read(_ device: IOHIDDevice, _ bytes: [UInt8]) {
        guard let endpoint = devices[ObjectIdentifier(device)] else { return }
        let lastBattery = endpoint.input.battery
        let state = endpoint.input.read(bytes)
        if lastBattery != endpoint.input.battery { batteryChanged?(endpoint.key, endpoint.input.battery) }
        if let state {
            endpoint.fullReports = bytes[0] == 0x30
            report?(endpoint.key, state)
        } else if let command = endpoint.pending, let ack = SwitchPad.reply(bytes, to: command) {
            finish(endpoint, ack ? nil : "Controller declined the command")
        } else if endpoint.model == .proController, bytes.count == 49, bytes[0] == 0x21 {
            endpoint.input.calibrate(bytes)
            if let mask = SwitchPad.lights(in: bytes), let player = endpoint.checkingLight {
                endpoint.checkingLight = nil
                guard automaticPlayer?(endpoint.key) == player, mask != SwitchPad.lightMask(player: player)
                else { return }
                send(.light(player: player), to: endpoint.key)
            } else if bytes[14] == 0x30 && bytes[13] & 0x80 != 0 {
                // Another client (usually macOS) just changed the LEDs.
                scheduleLightCheck(endpoint)
            }
            if bytes[14] == 0x48, bytes[13] & 0x80 == 0 {
                endpoint.vibrationEnabled = false
                rumbleFailed?(endpoint.key)
            }
        }
    }

    private func endpoint(for key: String) -> Endpoint? { devices.values.first { $0.key == key } }

    private func scheduleLightCheck(_ endpoint: Endpoint) {
        let generation = endpoint.generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self, weak endpoint] in
            guard let endpoint, endpoint.generation == generation else { return }
            self?.checkLight(endpoint.key)
        }
    }

    /// Check the current seat at both ends of the round trip. A stale reply
    /// must never undo a swap, revive a sleeping pad, or fight another app.
    func checkLight(_ key: String) {
        guard let endpoint = endpoint(for: key), endpoint.model == .proController,
            endpoint.setupComplete, endpoint.pending == nil, endpoint.checkingLight == nil,
            endpoint.motors == nil, !endpoint.writingMotors, let player = automaticPlayer?(key)
        else { return }
        endpoint.checkingLight = player
        endpoint.write(SwitchPad.requestStatus(counter: endpoint.counter))
        let generation = endpoint.generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak endpoint] in
            if endpoint?.generation == generation { endpoint?.checkingLight = nil }
        }
    }

    func requestBattery(_ key: String) {
        guard let endpoint = endpoint(for: key), endpoint.setupComplete, !endpoint.fullReports,
            endpoint.pending == nil,
            endpoint.motors == nil
        else { return }
        endpoint.write(SwitchPad.requestStatus(counter: endpoint.counter))
    }

    func calibrate(_ key: String) {
        guard let endpoint = endpoint(for: key), endpoint.model == .proController else { return }
        for (i, source) in SwitchPad.Calibration.allCases.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.75 + 0.15 * Double(i)) { [weak endpoint] in
                guard let endpoint, endpoint.pending != .sleep, endpoint.motors == nil,
                    let packet = endpoint.model.calibration(source, counter: endpoint.counter)
                else { return }
                endpoint.write(packet)
            }
        }
    }

    /// Enable vibration only on a game's first request. Keep just the latest
    /// motor state so even a game issuing effects every frame can't build up
    /// a backlog of stale Bluetooth writes.
    func rumble(_ effect: RumbleEffect?, on key: String) -> Bool {
        guard let endpoint = endpoint(for: key), endpoint.model == .proController,
            endpoint.pending != .sleep, endpoint.queued != .sleep
        else { return false }
        if effect != nil, !endpoint.vibrationEnabled,
            let packet = endpoint.model.enableRumble(counter: endpoint.counter)
        {
            endpoint.vibrationEnabled = true
            endpoint.write(packet) { [weak self, weak endpoint] success in
                guard let endpoint, !success else { return }
                endpoint.vibrationEnabled = false
                self?.rumbleFailed?(endpoint.key)
            }
        }
        endpoint.motors = effect
        if !endpoint.writingMotors { writeMotors(endpoint) }
        return true
    }

    private func writeMotors(_ endpoint: Endpoint) {
        let effect = endpoint.motors
        guard endpoint.pending != .sleep, endpoint.queued != .sleep,
            let packet = endpoint.model.rumble(effect, counter: endpoint.counter)
        else { return }
        endpoint.writingMotors = true
        endpoint.write(packet) { [weak self, weak endpoint] success in
            guard let endpoint else { return }
            if !success {
                endpoint.writingMotors = false
                endpoint.vibrationEnabled = false
                if endpoint.motors != nil { self?.rumbleFailed?(endpoint.key) }
                return
            }
            // Refresh sustained vibration and always finish with a neutral report.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { [weak self, weak endpoint] in
                guard let endpoint else { return }
                endpoint.writingMotors = false
                if endpoint.motors != nil || effect != nil { self?.writeMotors(endpoint) }
            }
        }
    }

    private func finish(_ endpoint: Endpoint, _ message: String?) {
        endpoint.pending = nil
        status?(endpoint.key, message)
        if let command = endpoint.queued {
            endpoint.queued = nil
            send(command, to: endpoint.key)
        }
    }

    func restoreLight(_ player: Int, on key: String, enabled: @escaping () -> Bool) {
        guard let endpoint = endpoint(for: key) else { return }
        let delay = endpoint.model == .proController ? 2.1 : 0.75
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak endpoint, weak self] in
            guard let endpoint, endpoint.generation == 0, enabled() else { return }
            self?.send(.light(player: player), to: key)
            if endpoint.model == .proController { self?.scheduleLightCheck(endpoint) }
        }
    }

    func send(_ action: SwitchPad.Command, to key: String) {
        guard let endpoint = endpoint(for: key),
            let packet = SwitchPad.packet(action, counter: endpoint.counter)
        else { return }
        endpoint.checkingLight = nil
        if action == .sleep {
            endpoint.motors = nil
            endpoint.queued = nil
        } else if !endpoint.setupComplete {
            if endpoint.pending != .sleep { endpoint.queued = action }
            return
        }
        if let pending = endpoint.pending {
            // A sleep request takes priority over light updates, even if the
            // confirmation came in while restoring a player's LEDs.
            if pending != .sleep && endpoint.queued != .sleep {
                endpoint.queued = pending == action ? nil : action
            }
            return
        }
        endpoint.pending = action
        endpoint.generation += 1
        let generation = endpoint.generation
        status?(key, action == .sleep ? "Disconnecting…" : "Setting player light…")
        // A disconnect often precedes the sleep write returning.
        endpoint.write(packet) { [weak self, weak endpoint] success in
            guard !success, action != .sleep, let endpoint, endpoint.generation == generation,
                endpoint.pending != nil
            else { return }
            self?.finish(endpoint, "Couldn’t set the light. Try again.")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak endpoint] in
            guard let endpoint, endpoint.generation == generation, endpoint.pending != nil else { return }
            self?.finish(endpoint, action == .sleep ? "Still connected" : "Light sent without confirmation")
        }
    }
}
