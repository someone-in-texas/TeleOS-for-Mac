import Foundation

/// These wireless models share a Bluetooth report descriptor. The USB
/// interfaces and other Switch-style pads must never receive these writes.
public enum SwitchPad: CaseIterable, Sendable {
    case horipad, proController

    public var vendor: Int { self == .horipad ? 0x0f0d : 0x057e }
    public var product: Int { self == .horipad ? 0x00f6 : 0x2009 }
    public var name: String { self == .horipad ? "Lic Pro Controller" : "Pro Controller" }
    public var gamepadID: String { String(format: "%04x-%04x-", vendor, product) + name }
    public var displayName: String { self == .horipad ? name : "Nintendo Switch Pro Controller" }

    // Generic Desktop / Gamepad, 3F simple reports, 21 replies, 01 output.
    // Captured with IOHID on both models over Bluetooth.
    private static let layout = """
        05010905a1010601ff85210921750895308102853009307508953081028531093175089669018102853209327508966901\
        81028533093375089669018102853f05091901291015002501750195108102050109391500250775049501814205097504\
        950181010501093009310933093416000027ffff00007510950481020601ff850109017508953091028510091075089530\
        91028511091175089530910285120912750895309102c0
        """

    public static func verified(
        vendorID: Int, productID: Int, productName: String,
        transport: String, descriptor: Data
    ) -> Self? {
        guard transport == "Bluetooth", descriptor.count == 170,
            let pad = allCases.first(where: {
                $0.vendor == vendorID && $0.product == productID && $0.name == productName
            }), descriptor.map({ String(format: "%02x", $0) }).joined() == layout
        else { return nil }
        return pad
    }

    public enum Command: Equatable, Sendable {
        case light(player: Int)
        case sleep
        public var code: UInt8 { self == .sleep ? 0x06 : 0x30 }
    }

    public static func lightMask(player: Int) -> UInt8? {
        guard (1...4).contains(player) else { return nil }
        return (1 << player) - 1
    }

    /// A 0x30 ACK only means a command was accepted. Read back the full
    /// steady and flashing mask with 0x31 to see what the player sees.
    public static func lights(in report: [UInt8]) -> UInt8? {
        guard report.count == 49, report[0] == 0x21, report[13] == 0xb0, report[14] == 0x31 else { return nil }
        return report[15]
    }

    /// IOHID includes the report ID at offset zero, unlike WebHID.
    public static func packet(_ command: Command, counter: UInt8) -> [UInt8]? {
        let value: UInt8
        switch command {
        case .light(let player):
            guard let mask = lightMask(player: player) else { return nil }
            value = mask
        case .sleep: value = 0
        }
        return output(counter, command: [command.code, value])
    }

    /// Only removal of this device confirms sleep. A matching NACK is a failure.
    public static func reply(_ report: [UInt8], to command: Command) -> Bool? {
        guard report.count == 49, report[0] == 0x21, report[14] == command.code else { return nil }
        if report[13] & 0x80 == 0 { return false }
        return command == .sleep ? nil : true
    }

    private static func output(_ counter: UInt8, command: [UInt8], motors: [UInt8] = [0, 1, 64, 64]) -> [UInt8] {
        var bytes: [UInt8] = [command.isEmpty ? 0x10 : 0x01, counter & 15]
        bytes += motors + motors
        bytes += command
        bytes += repeatElement(0, count: 49 - bytes.count)
        return bytes
    }

    /// Read only the two fixed stick calibration blocks. No writes to flash.
    public enum Calibration: CaseIterable {
        case factory, user
        fileprivate var block: [UInt8] {
            self == .factory ? [0x3d, 0x60, 0, 0, 18] : [0x10, 0x80, 0, 0, 22]
        }
    }

    public func calibration(_ source: Calibration, counter: UInt8) -> [UInt8]? {
        guard self == .proController else { return nil }
        return Self.output(counter, command: [0x10] + source.block)
    }

    /// Simple-mode pads omit the battery from input. Reading the player
    /// lights returns a status header without changing the lights.
    public static func requestStatus(counter: UInt8) -> [UInt8] {
        output(counter, command: [0x31])
    }

    public func enableRumble(counter: UInt8) -> [UInt8]? {
        guard self == .proController else { return nil }
        return Self.output(counter, command: [0x48, 1])
    }

    /// One input per distinct Pro Controller amplitude code, including off.
    /// The three logarithmic ranges describe the commands available to games.
    /// The perceived strength also depends on the controller and the player.
    public static let rumbleMagnitudes: [Double] = (0...99).map { code in
        let index = Double(code)
        switch code {
        case 0: return 0
        case 1..<16: return 0.1125 * exp2((index - 15) / 4)
        case 16..<32: return exp2(index / 16) / 17
        case 32..<99: return exp2(index / 32) / 8.7
        default: return 1
        }
    }

    /// Mix a low (160 Hz) and high (320 Hz) band on both handles. Round to
    /// the closest advertised step, reserving zero for a silent band.
    public func rumble(_ effect: RumbleEffect?, counter: UInt8) -> [UInt8]? {
        guard self == .proController else { return nil }
        func amplitude(_ magnitude: Double) -> UInt8 {
            guard magnitude > 0 else { return 0 }
            let levels = Self.rumbleMagnitudes
            let upper = levels.firstIndex { $0 >= magnitude } ?? (levels.count - 1)
            let lower = max(1, upper - 1)
            return UInt8(magnitude - levels[lower] < levels[upper] - magnitude ? lower : upper)
        }
        let low = amplitude(effect?.strongMagnitude ?? 0)
        let high = amplitude(effect?.weakMagnitude ?? 0)
        let motors: [UInt8] = [0, 1 | (high << 1), 0x40 | (low << 7), 0x40 + (low >> 1)]
        return Self.output(counter, command: [], motors: motors)
    }
}

extension SwitchPad {
    /// macOS normally puts Nintendo pads in full (0x30) report mode. A
    /// freshly paired controller may still send the simple 0x3f format.
    public struct Input {
        private struct Axis {
            var center = 2048
            var below = 1434
            var above = 1434

            func scale(_ sample: Int) -> Float {
                Float(sample - center) / Float(sample < center ? below : above)
            }
        }

        private struct Stick {
            var x = Axis()
            var y = Axis()
            var userCalibrated = false

            mutating func apply(_ data: [UInt8], center: Int, below: Int, above: Int, user: Bool) {
                guard !userCalibrated else { return }
                let c = pair(data, center)
                let lo = pair(data, below)
                let hi = pair(data, above)
                guard [c.x, c.y].allSatisfy({ (1024...3072).contains($0) }),
                    [lo.x, lo.y, hi.x, hi.y].allSatisfy({ (256...3072).contains($0) })
                else { return }
                x = Axis(center: c.x, below: lo.x, above: hi.x)
                y = Axis(center: c.y, below: lo.y, above: hi.y)
                userCalibrated = user
            }
        }

        private var left = Stick()
        private var right = Stick()
        public private(set) var battery: PadBattery?
        public init() {}

        /// Each stick can have its own user override. Ignore other apps'
        /// subcommand replies and erased or malformed calibration data.
        public mutating func calibrate(_ bytes: [UInt8]) {
            guard bytes.count == 49, bytes[0] == 0x21, bytes[13] == 0x90, bytes[14] == 0x10 else { return }
            let header = bytes[15..<20]
            if header.elementsEqual(Calibration.factory.block) {
                left.apply(bytes, center: 23, below: 26, above: 20, user: false)
                right.apply(bytes, center: 29, below: 32, above: 35, user: false)
            } else if header.elementsEqual(Calibration.user.block) {
                if bytes[20...21].elementsEqual([0xb2, 0xa1]) {
                    left.apply(bytes, center: 25, below: 28, above: 22, user: true)
                }
                if bytes[31...32].elementsEqual([0xb2, 0xa1]) {
                    right.apply(bytes, center: 33, below: 36, above: 39, user: true)
                }
            }
        }

        public mutating func read(_ bytes: [UInt8]) -> PadState? {
            guard bytes.count == 49 else { return SwitchPad.read(bytes) }
            guard bytes[0] == 0x30 || (bytes[0] == 0x21 && bytes[13] & 0x80 != 0) else { return nil }
            battery = PadBattery(switchStatus: bytes[2])
            guard bytes[0] == 0x30 else { return nil }
            let r = bytes[3]
            let middle = bytes[4]
            let l = bytes[5]
            func bit(_ byte: UInt8, _ mask: UInt8) -> Float { byte & mask == 0 ? 0 : 1 }
            let buttons = [
                bit(r, 4), bit(r, 8), bit(r, 1), bit(r, 2),  // B, A, Y, X
                bit(l, 64), bit(r, 64), bit(l, 128), bit(r, 128),
                bit(middle, 1), bit(middle, 2), bit(middle, 8), bit(middle, 4),
                bit(l, 2), bit(l, 1), bit(l, 8), bit(l, 4),
            ]
            let a = Self.pair(bytes, 6)
            let b = Self.pair(bytes, 9)
            return PadState(
                buttons: buttons,
                axes: [left.x.scale(a.x), -left.y.scale(a.y), right.x.scale(b.x), -right.y.scale(b.y)],
                home: middle & 0x10 != 0, capture: middle & 0x20 != 0)
        }

        /// Two little-endian 12-bit axes share the middle byte.
        private static func pair(_ bytes: [UInt8], _ i: Int) -> (x: Int, y: Int) {
            let mid = Int(bytes[i + 1])
            return (Int(bytes[i]) | (mid & 15) << 8, (mid >> 4) | Int(bytes[i + 2]) << 4)
        }
    }
}
