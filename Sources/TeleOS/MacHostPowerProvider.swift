import AppKit
import CartridgeKit
import Combine
import IOKit.ps

@MainActor
protocol HostPowerProviding: AnyObject {
    /// Deliver the initial snapshot synchronously, followed by changes.
    func start(_ receive: @escaping (HostPower) -> Void)
    func stop()
}

@MainActor
final class MacHostPowerProvider: HostPowerProviding {
    private let read: () -> HostPower
    private let wakeCenter: NotificationCenter
    private var receive: ((HostPower) -> Void)?
    private var last: HostPower?
    private var observation: AnyCancellable?

    init(read: @escaping () -> HostPower = MacHostPowerProvider.snapshot, wakeCenter: NotificationCenter? = nil) {
        self.read = read
        self.wakeCenter = wakeCenter ?? NSWorkspace.shared.notificationCenter
    }

    func start(_ receive: @escaping (HostPower) -> Void) {
        stop()
        self.receive = receive
        let source = IOPSNotificationCreateRunLoopSource(
            { context in
                guard let context else { return }
                MainActor.assumeIsolated {
                    Unmanaged<MacHostPowerProvider>.fromOpaque(context).takeUnretainedValue().refresh()
                }
            }, Unmanaged.passUnretained(self).toOpaque()
        )?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        let wake = wakeCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        observation = AnyCancellable { [wakeCenter] in
            if let source { CFRunLoopSourceInvalidate(source) }
            wakeCenter.removeObserver(wake)
        }
        refresh()
    }

    func stop() {
        observation = nil
        receive = nil
        last = nil
    }

    private func refresh() {
        let power = read()
        guard last != power else { return }
        last = power
        receive?(power)
    }

    nonisolated private static func snapshot() -> HostPower {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let supply = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        else { return .unknown }
        let external: Bool
        switch supply {
        case kIOPMACPowerKey, kIOPMUPSPowerKey: external = true
        case kIOPMBatteryPowerKey: external = false
        default: return .unknown
        }
        guard let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return HostPower(onExternalPower: external, sources: [.unavailable])
        }
        let sources = list.map { entry -> HostPower.Source in
            guard let data = IOPSGetPowerSourceDescription(info, entry)?.takeUnretainedValue() as? [String: Any],
                let type = data[kIOPSTypeKey] as? String
            else { return .unavailable }
            if type == kIOPSUPSType { return .ups }
            guard type == kIOPSInternalBatteryType, data[kIOPSIsPresentKey] as? Bool == true
            else { return .unavailable }
            return .internalBattery(
                current: data[kIOPSCurrentCapacityKey] as? Int, maximum: data[kIOPSMaxCapacityKey] as? Int,
                charging: data[kIOPSIsChargingKey] as? Bool == true)
        }
        return HostPower(onExternalPower: external, sources: sources)
    }
}
