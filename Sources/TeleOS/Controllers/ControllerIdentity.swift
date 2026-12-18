import Foundation
import GameController
@preconcurrency import IOKit.hid

/// Authoring aid. Enumerate GameController names and matching HID properties
/// without registering for input, opening a device or requesting an output.
@MainActor
enum ControllerIdentity {
    static func list() {
        // Allow the system framework to announce already connected pads.
        _ = GCController.controllers()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let extended = GCController.controllers().filter { $0.extendedGamepad != nil }
        print("macOS extended gamepads (\(extended.count))")
        for pad in extended {
            if let vendor = pad.vendorName { print(tag("match", ["vendor": vendor])) }
            print(tag("match", ["category": pad.productCategory]))
        }

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        let matches = [4, 5].map { [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: $0] }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        let pads = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        print("HID gamepads and joysticks (\(pads.count))")
        for pad in pads {
            func field(_ key: String) -> Any? { IOHIDDeviceGetProperty(pad, key as CFString) }
            guard let vendor = field(kIOHIDVendorIDKey) as? Int, let product = field(kIOHIDProductIDKey) as? Int,
                let name = field(kIOHIDProductKey) as? String, let transport = field(kIOHIDTransportKey) as? String
            else {
                print("Incomplete device identity")
                continue
            }
            print(
                tag(
                    "device",
                    [
                        "product": name, "vendorID": String(format: "0x%04x", vendor),
                        "productID": String(format: "0x%04x", product), "transport": transport,
                        "usage": IOHIDDeviceConformsTo(pad, 1, 5) ? "gamepad" : "joystick",
                    ]))
        }
    }

    private static func tag(_ name: String, _ fields: [String: String]) -> String {
        let node = XMLElement(name: name)
        for key in fields.keys.sorted() {
            if let attribute = XMLNode.attribute(withName: key, stringValue: fields[key]!) as? XMLNode {
                node.addAttribute(attribute)
            }
        }
        return "  " + node.xmlString(options: .nodeCompactEmptyElement)
    }
}
