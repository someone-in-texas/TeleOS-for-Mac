import AppKit
import CartridgeKit
import Combine
import GameController

struct Player: Identifiable, Equatable {
    let id: Int
    let name: String
    let canSleep: Bool
    let canIdentify: Bool
    let canRumble: Bool
    let switchLayout: Bool
    var battery: PadBattery?
    var status: String
}

/// A single source of input for the home screen, reader and active document.
/// Verified Switch pads use the same physical endpoint for input and output.
@MainActor
final class ControllerHub: NSObject, ObservableObject {
    @Published private(set) var players: [Player?] = Array(repeating: nil, count: 4)
    @Published private(set) var scanning = false
    @Published var notice = ""
    var autoLights = true
    var active = false {
        didSet {
            if active != oldValue {
                releaseInputs()
                onBatteryChange?()
                if active && autoLights {
                    for key in slots.seats.compactMap({ $0 }) { link.checkLight(key) }
                }
            }
        }
    }
    var inGame = false {
        didSet { if inGame != oldValue { releaseInputs() } }
    }
    var onAction: ((ConsoleAction, Int) -> Void)?
    var onGameInput: ((Int) -> Void)?
    var onFrames: (([GamepadFrame?]) -> Void)?
    let reports = PassthroughSubject<[GamepadFrame?], Never>()
    var onConnection: ((String) -> Void)?
    var onBatteryChange: (() -> Void)?
    @Published private(set) var catalog: ControllerCatalog
    private let link = SwitchPadLink()
    private var mapped = MappedPadLink()
    private var monitoring = false

    init(personal: URL = Resources.personal) {
        catalog = ControllerCatalog(
            bundled: Resources.controllers,
            personal: personal.appendingPathComponent("MyControllers", isDirectory: true))
        super.init()
    }

    private var slots = PlayerSlots<String>()
    private var devices = [String: Device]()
    private var lastFrames: [GamepadFrame?] = Array(repeating: nil, count: 4)
    private var repeatTimer: Timer?
    private var batteryTimer: Timer?
    private var scanID = 0
    private var shuttingDown = false

    struct PowerOutputs {
        let sleep: (String) -> Void
        let disconnect: (Set<String>) -> Void
    }

    // Hardware output is installed only by start(). The app checks inject
    // simulated devices and their own acknowledgements.
    var powerOutputs: PowerOutputs?

    private final class Device {
        let connection = UUID()
        let name: String
        let gc: GCController?
        let model: SwitchPad?
        let profile: ControllerProfile?
        let switchLayout: Bool
        let rumble: ControllerRumble?
        var lastMenuPulse = -TimeInterval.infinity
        var battery: PadBattery?
        var warned = false
        var gate = InputGate()
        var last: PadState?
        init(
            name: String, gc: GCController? = nil, model: SwitchPad? = nil, switchLayout: Bool,
            rumble: ControllerRumble? = nil, profile: ControllerProfile? = nil
        ) {
            self.name = name
            self.gc = gc
            self.model = model
            self.profile = profile
            self.switchLayout = switchLayout
            self.rumble = rumble
        }
    }

    /// A seat and a device name can be reused after a disconnect. The
    /// connection token lasts only as long as this exact device instance.
    func connection(for player: Int) -> UUID? {
        guard slots.seats.indices.contains(player), let key = slots.seats[player] else { return nil }
        return devices[key]?.connection
    }

    func isConfirmPress(_ player: Int) -> Bool {
        guard active, slots.seats.indices.contains(player), let key = slots.seats[player],
            let device = devices[key]
        else { return false }
        var state = device.gate.state
        let confirm = device.switchLayout ? 1 : 0
        guard state.down(confirm) else { return false }
        state.buttons[confirm] = 0
        return state.centered
    }

    var frames: [GamepadFrame?] {
        slots.seats.enumerated().map { index, key in
            guard let key, let device = devices[key] else { return nil }
            return GamepadFrame(
                index: index, id: device.name, state: device.gate.state,
                switchLayout: device.switchLayout, rumble: device.rumble?.device,
                verifiedHoripad: device.model == .horipad)
        }
    }

    #if DEBUG
    /// Feed the native routing code without touching any physical controllers.
    func simulate(
        index: Int, _ state: PadState?, model: SwitchPad? = nil, rumble: ControllerRumble? = nil,
        profile: ControllerProfile? = nil
    ) {
        let key = "test-\(index)"
        guard let state else {
            disconnect(key, slept: false)
            return
        }
        if devices[key] == nil {
            connect(
                key,
                device: Device(
                    name: profile?.gamepadID ?? model?.gamepadID ?? "Test Gamepad \(index)", model: model,
                    switchLayout: profile?.switchLayout ?? (model != nil), rumble: rumble, profile: profile))
        }
        accept(key, state)
    }

    func simulateBattery(index: Int, _ battery: PadBattery?) {
        updateBattery("test-\(index)", battery)
    }
    #endif

    func start(paired: PairedControllers) {
        guard !monitoring else { return }
        monitoring = true
        powerOutputs = PowerOutputs(
            sleep: { [weak self] key in self?.link.send(.sleep, to: key) },
            disconnect: { [weak paired] names in paired?.disconnectForShutdown(named: names) })
        link.connected = { [weak self] key, model in
            guard let self, !self.shuttingDown else { return }
            let rumble =
                model == .proController
                ? ControllerRumble(profile: .switchPro) { [weak self] effect in
                    self?.link.rumble(effect, on: key) ?? false
                } : nil
            // A late HID match should claim the vacancy left by its fallback,
            // even if a game is already listening to Player 1.
            guard let profile = self.catalog.profiles.first(where: { $0.driver.model == model }) else { return }
            self.reconcileProfiles(adding: profile)
            self.link.calibrate(key)
            self.connect(
                key,
                device: Device(
                    name: profile.gamepadID, model: model, switchLayout: profile.switchLayout,
                    rumble: rumble, profile: profile))
            if model == .horipad { self.link.requestBattery(key) }
            self.scheduleProfiles()
        }
        link.disconnected = { [weak self] key, slept in
            self?.disconnect(key, slept: slept)
            self?.scheduleProfiles()
        }
        link.report = { [weak self] key, state in self?.accept(key, state) }
        link.batteryChanged = { [weak self] key, battery in self?.updateBattery(key, battery) }
        link.rumbleFailed = { [weak self] key in self?.devices[key]?.rumble?.stop() }
        link.status = { [weak self] key, message in
            guard let self, let i = self.slots.seats.firstIndex(of: key) else { return }
            self.players[i]?.status = message ?? "Bluetooth"
        }
        link.automaticPlayer = { [weak self] key in
            guard let self, self.active, self.autoLights, !self.shuttingDown,
                let index = self.slots.seats.firstIndex(of: key)
            else { return nil }
            return index + 1
        }
        if !link.start(catalog.builtIns) {
            notice = "macOS couldn’t open the Bluetooth Switch controller interface."
        }
        startMappedPads()

        GCController.shouldMonitorBackgroundEvents = false
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(appeared), name: .GCControllerDidConnect, object: nil)
        center.addObserver(self, selector: #selector(vanished), name: .GCControllerDidDisconnect, object: nil)
        for gc in GCController.controllers() { register(gc) }
        batteryTimer = Timer.scheduledTimer(
            timeInterval: 10, target: self, selector: #selector(refreshBatteries), userInfo: nil, repeats: true)
        batteryTimer?.tolerance = 1
    }

    private func startMappedPads() {
        mapped.connected = { [weak self] key, profile in
            guard let self, !self.shuttingDown else { return }
            self.reconcileProfiles(adding: profile)
            self.connect(
                key, device: Device(name: profile.gamepadID, switchLayout: profile.switchLayout, profile: profile))
            self.scheduleProfiles()
        }
        mapped.disconnected = { [weak self] key in
            self?.disconnect(key, slept: false)
            self?.scheduleProfiles()
        }
        mapped.report = { [weak self] key, state in self?.accept(key, state) }
        if !mapped.start(catalog.profiles) { notice = "macOS couldn’t open a custom controller interface." }
    }

    /// Only touch mapped HID endpoints and changed GameController bindings.
    /// Re-reading user mappings must leave the two verified output links alone.
    func refreshProfiles() {
        let next = ControllerCatalog(bundled: catalog.bundled, personal: catalog.personal)
        guard monitoring, !shuttingDown else {
            catalog = next
            return
        }
        let rawChanged = catalog.profiles.filter { $0.driver == .hid } != next.profiles.filter { $0.driver == .hid }
        if rawChanged { mapped.stop() }
        catalog = next
        let controllers = GCController.controllers()
        for gc in controllers {
            let k = key(gc)
            if let device = devices[k], device.profile != profile(gc) { disconnect(k, slept: false) }
        }
        if rawChanged {
            mapped = MappedPadLink()
            startMappedPads()
        }
        for gc in controllers where devices[key(gc)] == nil { register(gc) }
    }

    func stop() {
        monitoring = false
        powerOutputs = nil
        NotificationCenter.default.removeObserver(self)
        if scanning { GCController.stopWirelessControllerDiscovery() }
        repeatTimer?.invalidate()
        batteryTimer?.invalidate()
        for device in devices.values {
            device.rumble?.stop()
            device.gc?.extendedGamepad?.valueChangedHandler = nil
        }
        mapped.stop()
        link.stop()
    }

    private func charge(_ gc: GCController) -> PadBattery? {
        guard let battery = gc.battery else { return nil }
        let state: PadBattery.State
        switch battery.batteryState {
        case .charging: state = .charging
        case .discharging: state = .discharging
        case .full: state = .full
        default: state = .unknown
        }
        return PadBattery(fraction: battery.batteryLevel, state: state)
    }

    @objc private func refreshBatteries() {
        guard !shuttingDown else { return }
        for (key, device) in devices {
            if let gc = device.gc {
                updateBattery(key, charge(gc))
            } else if device.model == .proController && active && autoLights {
                link.checkLight(key)
            } else if device.model != nil {
                link.requestBattery(key)
            }
        }
    }

    private func updateBattery(_ key: String, _ battery: PadBattery?) {
        guard let device = devices[key], device.battery != battery else { return }
        device.battery = battery
        if let battery, !battery.needsCharge { device.warned = false }
        guard let index = slots.seats.firstIndex(of: key) else { return }
        players[index]?.battery = battery
        onBatteryChange?()
    }

    /// Announce each discharge once, even across seat swaps. Recheck all
    /// pending pads at display time in case someone has plugged one in.
    func nextBatteryWarning() -> Int? {
        guard active, !shuttingDown else { return nil }
        for (index, key) in slots.seats.enumerated() {
            guard let key, let device = devices[key], !device.warned, device.battery?.needsCharge == true
            else { continue }
            device.warned = true
            return index
        }
        return nil
    }

    /// Called when orderly shutdown starts. Stop the console's routing
    /// immediately, but keep input links alive to observe actual removals.
    func powerDown(now: () -> ContinuousClock.Instant = { .now }) async -> Int {
        guard !shuttingDown else { return devices.count }
        shuttingDown = true
        active = false
        autoLights = false
        stopDiscovery()
        let targets = devices
        guard !targets.isEmpty, let powerOutputs else { return targets.count }
        let started = now()
        for (key, device) in targets where device.model != nil {
            powerOutputs.sleep(key)
        }
        let otherNames = Set(
            targets.values.filter { $0.model == nil }.map {
                $0.gc?.vendorName ?? $0.profile?.device?.product ?? $0.name
            })
        if !otherNames.isEmpty { powerOutputs.disconnect(otherNames) }
        var triedFallback = false
        while true {
            let remaining = targets.filter { devices[$0.key] === $0.value }
            if remaining.isEmpty || Task.isCancelled { return remaining.count }
            let elapsed = started.duration(to: now())
            // A late wake can cross both deadlines. Still dispatch the fallback once.
            if !triedFallback && elapsed >= .seconds(4) {
                triedFallback = true
                let names = Set(remaining.values.compactMap { $0.model?.name })
                if !names.isEmpty { powerOutputs.disconnect(names) }
            }
            if elapsed >= .seconds(6) { return remaining.count }
            try? await Task.sleep(for: .milliseconds(75))
        }
    }

    func discover() {
        guard !shuttingDown else { return }
        if scanning {
            stopDiscovery()
            return
        }
        scanning = true
        scanID += 1
        let id = scanID
        notice = "Press a button to wake a paired pad, or put a new one in pairing mode."
        GCController.startWirelessControllerDiscovery { [weak self] in
            DispatchQueue.main.async { self?.finishScan(id) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self] in
            guard let self, self.scanning, self.scanID == id else { return }
            GCController.stopWirelessControllerDiscovery()
            self.finishScan(id)
        }
    }

    func stopDiscovery() {
        guard scanning else { return }
        GCController.stopWirelessControllerDiscovery()
        scanning = false
        scanID += 1
        notice = "Discovery stopped."
    }

    private func finishScan(_ id: Int) {
        guard scanning, id == scanID else { return }
        scanning = false
        notice = "Discovery finished. Use Bluetooth Settings if your pad needs pairing."
    }

    func playerIndex(for pad: PairedControllers.Pad) -> Int? {
        guard pad.connected, let address = pad.device.addressString else { return nil }
        return slots.seats.firstIndex(of: SwitchPadLink.deviceKey(address))
    }

    func identify(_ index: Int) {
        guard slots.seats.indices.contains(index), let key = slots.seats[index], let device = devices[key]
        else { return }
        if let gc = device.gc {
            setLight(gc, index: index)
            players[index]?.status = gc.light == nil ? "Player number requested" : "Player color set"
        } else if device.model != nil {
            link.send(.light(player: index + 1), to: key)
        }
    }

    func sleep(_ index: Int) {
        guard slots.seats.indices.contains(index), let key = slots.seats[index], let device = devices[key],
            device.model != nil
        else { return }
        device.rumble?.stop()
        powerOutputs?.sleep(key)
    }

    func rumble(index: Int, id: UUID, effect: RumbleEffect, completion: @escaping (Bool) -> Void) {
        guard active, inGame, !shuttingDown, slots.seats.indices.contains(index),
            let key = slots.seats[index], let rumble = devices[key]?.rumble, rumble.device.id == id
        else {
            completion(false)
            return
        }
        rumble.play(effect, completion: completion)
    }

    /// Menu feedback never uses a cartridge's actuator handle. Check the
    /// connection again in case the action swapped or disconnected a pad.
    func pulse(_ cue: MenuHaptic, player: Int, connection: UUID) {
        guard active, !inGame, !shuttingDown, slots.seats.indices.contains(player),
            let key = slots.seats[player], let device = devices[key], device.connection == connection,
            let motor = device.rumble
        else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - device.lastMenuPulse >= 0.075 else { return }
        device.lastMenuPulse = now
        // GameController can be driving a Pro Controller before HID connects.
        let model = device.model ?? device.profile?.driver.model
        motor.play(cue.effect(for: model)) { _ in }
    }

    func stopMenuHaptics() {
        guard !inGame else { return }
        for device in devices.values { device.rumble?.stop() }
    }

    func releaseInputs(startingAt first: Int = 0) {
        if first == 0 {
            repeatTimer?.invalidate()
            repeatTimer = nil
        }
        for key in slots.seats.dropFirst(first).compactMap({ $0 }) {
            devices[key]?.rumble?.stop()
            devices[key]?.gate.suppress()
        }
        publish()
    }

    /// Reassign physical devices in place. No pairing or transport changes.
    @discardableResult
    func move(from source: Int, to target: Int) -> Bool {
        guard !inGame, slots.move(from: source, to: target) else { return false }
        releaseInputs()
        for i in [source, target] {
            if let key = slots.seats[i] {
                assign(key, i, reordering: true)
            } else {
                players[i] = nil
            }
        }
        onBatteryChange?()
        return true
    }

    @objc private func appeared(_ notification: Notification) {
        if let gc = notification.object as? GCController { register(gc) }
    }

    @objc private func vanished(_ notification: Notification) {
        if let gc = notification.object as? GCController {
            gc.extendedGamepad?.valueChangedHandler = nil
            disconnect(key(gc), slept: false)
            if profile(gc) != nil { scheduleProfiles() }
        }
    }

    private func profile(_ gc: GCController) -> ControllerProfile? {
        catalog.profile(vendor: gc.vendorName, category: gc.productCategory)
    }

    private func register(_ gc: GCController) {
        guard let pad = gc.extendedGamepad else { return }
        gc.handlerQueue = .main
        pad.buttonHome?.preferredSystemGestureState = .disabled
        share(pad)?.preferredSystemGestureState = .disabled
        if profile(gc)?.device == nil { add(gc) } else { scheduleProfiles() }
    }

    private func share(_ pad: GCExtendedGamepad) -> GCControllerButtonInput? {
        pad.buttons[GCInputButtonShare]
    }

    // The two frameworks can announce the same device in either order.
    // Keep one fallback per OS profile beyond the direct endpoint count.
    private func scheduleProfiles() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.reconcileProfiles() }
    }

    private func reconcileProfiles(adding incoming: ControllerProfile? = nil) {
        guard monitoring, !shuttingDown else { return }
        let controllers = GCController.controllers()
        for kind in catalog.profiles where kind.device != nil && (incoming == nil || incoming == kind) {
            let profiles = controllers.filter { $0.extendedGamepad != nil && profile($0) == kind }
            reconcile(profiles, for: kind, addingDirect: incoming == kind)
        }
    }

    func reconcile(_ profiles: [GCController], for kind: ControllerProfile, addingDirect: Bool) {
        let direct =
            devices.values.filter { device in
                if let model = kind.driver.model { return device.model == model }
                return device.gc == nil && device.profile?.id == kind.id
            }.count + (addingDirect ? 1 : 0)
        let needed = max(0, profiles.count - direct)
        let current = profiles.filter { devices[key($0)] != nil }
        for gc in current.dropFirst(needed) { disconnect(key(gc), slept: false) }
        if !addingDirect && current.count < needed {
            let extra = profiles.filter { devices[key($0)] == nil }
            for gc in extra.prefix(needed - current.count) { add(gc) }
        }
    }

    private func key(_ controller: GCController) -> String { "gc-\(ObjectIdentifier(controller))" }

    private func add(_ gc: GCController) {
        guard let pad = gc.extendedGamepad else { return }
        let key = key(gc)
        let kind = profile(gc)
        let systemName = gc.vendorName ?? gc.productCategory
        let name = kind?.driver == .gameController ? (kind?.name ?? systemName) : systemName
        guard devices[key] == nil else { return }
        let switchLayout =
            kind?.switchLayout
            ?? ["nintendo", "switch", "pro controller"].contains {
                name.localizedCaseInsensitiveContains($0)
            }
        let rumble = gc.haptics.flatMap { ControllerRumble(haptics: $0) }
        connect(key, device: Device(name: name, gc: gc, switchLayout: switchLayout, rumble: rumble, profile: kind))
        updateBattery(key, charge(gc))
        pad.valueChangedHandler = { [weak self] pad, _ in
            MainActor.assumeIsolated { self?.accept(key, Self.read(pad)) }
        }
        accept(key, Self.read(pad))
    }

    static func read(_ pad: GCExtendedGamepad) -> PadState {
        let buttons: [GCControllerButtonInput?] = [
            pad.buttonA, pad.buttonB, pad.buttonX, pad.buttonY, pad.leftShoulder, pad.rightShoulder,
            pad.leftTrigger, pad.rightTrigger, pad.buttonOptions, pad.buttonMenu,
            pad.leftThumbstickButton, pad.rightThumbstickButton,
            pad.dpad.up, pad.dpad.down, pad.dpad.left, pad.dpad.right,
        ]
        // GameController Y is up-positive. The standard Gamepad API is down-positive.
        return PadState(
            buttons: buttons.map { $0?.value ?? 0 },
            axes: [
                pad.leftThumbstick.xAxis.value, -pad.leftThumbstick.yAxis.value,
                pad.rightThumbstick.xAxis.value, -pad.rightThumbstick.yAxis.value,
            ],
            home: pad.buttonHome?.isPressed ?? false, capture: pad.buttons[GCInputButtonShare]?.isPressed ?? false)
    }

    private func connect(_ key: String, device: Device) {
        guard !shuttingDown else { return }
        devices[key] = device
        if let i = slots.connect(key) {
            assign(key, i)
        } else {
            notice = "All four players are connected. The next pad will join when a space opens."
        }
        publish()
    }

    private func assign(_ key: String, _ i: Int, reordering: Bool = false) {
        guard let device = devices[key] else { return }
        players[i] = Player(
            id: i, name: device.profile?.name ?? device.model?.displayName ?? device.name,
            canSleep: device.model != nil, canIdentify: device.model != nil || device.gc != nil,
            canRumble: device.rumble != nil,
            switchLayout: device.switchLayout, battery: device.battery,
            status: device.gc == nil
                ? device.profile?.device?.transport ?? (device.model == nil ? "Connected" : "Bluetooth")
                : "Connected")
        if reordering {
            if device.gc != nil || device.model != nil { identify(i) }
            return
        }
        if let gc = device.gc {
            if autoLights { setLight(gc, index: i) }
        } else if device.model != nil {
            link.restoreLight(i + 1, on: key) { [weak self] in
                self?.autoLights == true && self?.slots.seats[i] == key
            }
        }
        notice = ""
        onConnection?("Player \(i + 1) connected")
    }

    private func setLight(_ gc: GCController, index: Int) {
        gc.playerIndex = GCControllerPlayerIndex(rawValue: index) ?? .indexUnset
        let colors = [
            GCColor(red: 0.1, green: 0.85, blue: 1), GCColor(red: 0.63, green: 0.36, blue: 1),
            GCColor(red: 0.52, green: 1, blue: 0.47), GCColor(red: 1, green: 0.75, blue: 0.15),
        ]
        gc.light?.color = colors[index]
    }

    private func disconnect(_ key: String, slept: Bool) {
        guard let device = devices.removeValue(forKey: key) else { return }
        device.rumble?.stop()
        device.gc?.extendedGamepad?.valueChangedHandler = nil
        let old = slots.seats.firstIndex(of: key)
        slots.disconnect(key)
        guard let i = old else { return }
        players[i] = nil
        guard !shuttingDown else { return }
        notice = slept ? "Player \(i + 1) asleep. Press a button to reconnect." : "Player \(i + 1) disconnected."
        onConnection?(notice)
        if let replacement = slots.seats[i] { assign(replacement, i) }
        onBatteryChange?()
        publish()
    }

    private func accept(_ key: String, _ raw: PadState) {
        guard !shuttingDown, let device = devices[key] else { return }
        let state = device.profile?.map(raw) ?? raw
        guard device.last != state,
            let i = slots.seats.firstIndex(of: key)
        else { return }
        device.last = state
        let prior = device.gate.state
        let action = device.gate.accept(
            state, switchLayout: device.switchLayout, time: ProcessInfo.processInfo.systemUptime)
        guard active else {
            if !state.centered { device.gate.suppress() }
            return
        }
        if let action, action == .home || action == .capture || !inGame {
            onAction?(action, i)
            if [.left, .right, .up, .down].contains(action) && !inGame { startRepeating() }
        } else if inGame, device.gate.state.beganInput(after: prior) {
            onGameInput?(i)
        }
        publish()
    }

    private func publish() {
        let next = frames
        guard next != lastFrames else { return }
        lastFrames = next
        reports.send(next)
        onFrames?(next)
    }

    func cancelRepeat(player: Int) {
        guard slots.seats.indices.contains(player), let key = slots.seats[player] else { return }
        devices[key]?.gate.cancelRepeat()
    }

    private func startRepeating() {
        guard repeatTimer == nil else { return }
        let timer = Timer(
            timeInterval: 1 / 60.0, target: self, selector: #selector(tick),
            userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        repeatTimer = timer
    }

    @objc private func tick() {
        var held = false
        if active && !inGame {
            for (i, key) in slots.seats.enumerated() {
                guard let key, let device = devices[key] else { continue }
                held = held || device.gate.isRepeating
                if let action = device.gate.tick(time: ProcessInfo.processInfo.systemUptime) {
                    onAction?(action, i)
                }
            }
        }
        if !held {
            repeatTimer?.invalidate()
            repeatTimer = nil
        }
    }
}
