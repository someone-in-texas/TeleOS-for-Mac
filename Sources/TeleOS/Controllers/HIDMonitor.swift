import CartridgeKit
import Foundation
@preconcurrency import IOKit.hid

/// The same read-only discovery path serves bundled and personal mappings.
/// An empty filter must not be sent to IOHID, where it can match every device.
@MainActor
final class HIDMonitor {
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
    private var filters = [ControllerProfile]()
    private var endpoints = [ObjectIdentifier: ControllerProfile]()
    private var scheduled = false
    var added: ((IOHIDDevice, ControllerProfile) -> Void)?
    var removed: ((IOHIDDevice) -> Void)?
    var input: ((IOHIDDevice, ControllerProfile, Int, [UInt8]) -> Void)?

    func start(_ profiles: [ControllerProfile]) -> Bool {
        filters = profiles.filter { $0.device != nil }
        let matches: [[String: Any]] = filters.compactMap { profile in
            guard let d = profile.device else { return nil }
            return [
                kIOHIDVendorIDKey: d.vendorID, kIOHIDProductIDKey: d.productID,
                kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: d.usage, kIOHIDTransportKey: d.transport,
            ]
        }
        guard !matches.isEmpty else { return true }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(
            manager,
            { context, result, _, device in
                guard let context, result == kIOReturnSuccess else { return }
                MainActor.assumeIsolated {
                    Unmanaged<HIDMonitor>.fromOpaque(context).takeUnretainedValue().add(device)
                }
            }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(
            manager,
            { context, _, _, device in
                guard let context else { return }
                MainActor.assumeIsolated {
                    let monitor = Unmanaged<HIDMonitor>.fromOpaque(context).takeUnretainedValue()
                    if monitor.endpoints.removeValue(forKey: ObjectIdentifier(device)) != nil {
                        monitor.removed?(device)
                    }
                }
            }, context)
        IOHIDManagerRegisterInputReportCallback(
            manager,
            { context, result, sender, type, id, bytes, count in
                guard let context, let sender, result == kIOReturnSuccess, type == kIOHIDReportTypeInput,
                    (1...512).contains(count)
                else { return }
                let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
                MainActor.assumeIsolated {
                    let monitor = Unmanaged<HIDMonitor>.fromOpaque(context).takeUnretainedValue()
                    guard let profile = monitor.endpoints[ObjectIdentifier(device)] else { return }
                    if let report = profile.report {
                        guard report.id == Int(id), report.byteCount == count else { return }
                    } else if id != 0x3f && id != 0x30 && id != 0x21 {
                        return
                    }
                    monitor.input?(device, profile, Int(id), Array(UnsafeBufferPointer(start: bytes, count: count)))
                }
            }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        scheduled = true
        return IOHIDManagerOpen(manager, 0) == kIOReturnSuccess
    }

    func stop() {
        guard scheduled else { return }
        scheduled = false
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(manager, 0)
        endpoints.removeAll()
    }

    private func add(_ device: IOHIDDevice) {
        func property(_ key: String) -> Any? { IOHIDDeviceGetProperty(device, key as CFString) }
        let identity = ObjectIdentifier(device)
        guard endpoints[identity] == nil, let vendor = property(kIOHIDVendorIDKey) as? Int,
            let product = property(kIOHIDProductIDKey) as? Int,
            let name = property(kIOHIDProductKey) as? String,
            let transport = property(kIOHIDTransportKey) as? String,
            let profile = filters.first(where: { profile in
                guard let d = profile.device else { return false }
                return vendor == d.vendorID && product == d.productID && name == d.product
                    && transport == d.transport && IOHIDDeviceConformsTo(device, 1, UInt32(d.usage))
            })
        else { return }
        if let model = profile.driver.model {
            guard profile.bundled, let data = property(kIOHIDReportDescriptorKey) as? Data,
                SwitchPad.verified(
                    vendorID: vendor, productID: product, productName: name,
                    transport: transport, descriptor: data) == model
            else { return }
        }
        endpoints[identity] = profile
        added?(device, profile)
    }
}

/// This path owns neither an output channel nor the Switch packet encoder.
@MainActor
final class MappedPadLink {
    private let monitor = HIDMonitor()
    private var keys = [ObjectIdentifier: String]()
    var connected: ((String, ControllerProfile) -> Void)?
    var disconnected: ((String) -> Void)?
    var report: ((String, PadState) -> Void)?

    func start(_ profiles: [ControllerProfile]) -> Bool {
        monitor.added = { [weak self] device, profile in
            guard let self else { return }
            let identity = ObjectIdentifier(device)
            let serial = IOHIDDeviceGetProperty(device, kIOHIDSerialNumberKey as CFString) as? String
            var key = "mapped-\(profile.id)-\(serial ?? String(describing: identity))"
            if self.keys.values.contains(key) { key += String(describing: identity) }
            self.keys[identity] = key
            self.connected?(key, profile)
        }
        monitor.removed = { [weak self] device in
            if let key = self?.keys.removeValue(forKey: ObjectIdentifier(device)) {
                self?.disconnected?(key)
            }
        }
        monitor.input = { [weak self] device, profile, id, bytes in
            guard let key = self?.keys[ObjectIdentifier(device)],
                let state = profile.report?.decode(id: id, bytes: bytes)
            else { return }
            self?.report?(key, state)
        }
        return monitor.start(profiles.filter { $0.driver == .hid })
    }

    func stop() {
        monitor.stop()
        for key in keys.values { disconnected?(key) }
        keys.removeAll()
    }
}
