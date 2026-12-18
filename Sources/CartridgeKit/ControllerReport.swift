import Foundation

/// A complete snapshot per report. Validate all offsets, bit ownership and
/// calibrated ranges before ever admitting the device to the IOHID manager.
public struct ControllerReport: Equatable, Sendable {
    public let id: Int
    public let byteCount: Int
    public let hasCapture: Bool
    private let fields: [Field]

    private enum Field: Equatable, Sendable {
        case button(Int, Int, UInt8)
        case hat(Int, Int, Int)
        case axis(Int, Int, Format, Int, Int, Int, Bool)
        case trigger(Int, Int, Int, Int)
    }

    private enum Format: String, Sendable {
        case u8, s8, u16le, s16le, u16be, s16be
        var width: Int { self == .u8 || self == .s8 ? 1 : 2 }
        var range: ClosedRange<Int> {
            switch self {
            case .u8: return 0...255
            case .s8: return -128...127
            case .u16le, .u16be: return 0...65535
            case .s16le, .s16be: return -32768...32767
            }
        }

        func sample(_ input: [UInt8], _ i: Int) -> Int {
            let lo = Int(input[i])
            switch self {
            case .u8: return lo
            case .s8: return Int(Int8(bitPattern: input[i]))
            case .u16le, .s16le, .u16be, .s16be:
                let hi = Int(input[i + 1])
                let n = self == .u16le || self == .s16le ? lo | hi << 8 : hi | lo << 8
                return self == .s16le || self == .s16be ? Int(Int16(bitPattern: UInt16(n))) : n
            }
        }
    }

    init(_ report: XMLElement) throws {
        try report.check(["id", "bytes"], children: ["button", "hat", "axis", "trigger"])
        let id = try report.number("id", in: 0...255)
        let count = try report.number("bytes", in: (id == 0 ? 1 : 2)...512)
        self.id = id
        byteCount = count
        let buttons = ControllerProfile.buttons + ["home", "capture"]
        var mapped = Set<String>()
        var used = [UInt8](repeating: 0, count: count)
        if id != 0 { used[0] = 0xff }
        func claim(_ name: String) throws {
            guard mapped.insert(name).inserted else { throw CartridgeError("Duplicate control \(name).") }
        }
        func occupy(_ offset: Int, _ mask: UInt8 = 0xff) throws {
            guard used.indices.contains(offset), used[offset] & mask == 0 else {
                throw CartridgeError("Byte \(offset) is already mapped or outside the input report.")
            }
            used[offset] |= mask
        }
        var entries = [Field]()
        for node in report.children?.compactMap({ $0 as? XMLElement }) ?? [] {
            let byte = try node.number("byte", in: 0...(count - 1))
            let name = node.name == "hat" ? "hat" : try node.field("name")
            try claim(name)
            switch node.name {
            case "button":
                try node.check(["name", "byte", "bit"])
                guard let target = buttons.firstIndex(of: name) else {
                    throw CartridgeError("Unknown button \(name).")
                }
                let mask = UInt8(1 << (try node.number("bit", in: 0...7)))
                try occupy(byte, mask)
                entries.append(.button(target, byte, mask))
            case "hat":
                try node.check(["byte", "shift", "first"])
                for direction in ControllerProfile.buttons[12...15] { try claim(direction) }
                let shift = try node.number("shift", in: 0...4, fallback: 0)
                let first = try node.number("first", in: 0...1, fallback: 0)
                try occupy(byte, 15 << shift)
                entries.append(.hat(byte, shift, first))
            case "trigger":
                try node.check(["name", "byte", "min", "max"])
                guard let target = buttons.firstIndex(of: name), target == 6 || target == 7 else {
                    throw CartridgeError("A trigger must be leftTrigger or rightTrigger.")
                }
                let lo = try node.number("min", in: 0...255, fallback: 0)
                let hi = try node.number("max", in: 0...255, fallback: 255)
                guard lo < hi else { throw CartridgeError("Invalid range for \(name).") }
                try occupy(byte)
                entries.append(.trigger(target, byte, lo, hi))
            case "axis":
                try node.check(["name", "byte", "format", "min", "center", "max", "invert"])
                guard let target = ControllerProfile.axes.firstIndex(of: name),
                    let format = Format(rawValue: try node.field("format"))
                else {
                    throw CartridgeError("Invalid axis or format for \(name).")
                }
                let range = format.range
                let lo = try node.number("min", in: range, fallback: range.lowerBound)
                let hi = try node.number("max", in: range, fallback: range.upperBound)
                let center = try node.number("center", in: range, fallback: lo + (hi - lo + 1) / 2)
                let invert = try node.field("invert", fallback: "false")
                guard lo < center, center < hi, ["true", "false"].contains(invert) else {
                    throw CartridgeError("Invalid axis range or inversion for \(name).")
                }
                for n in byte..<(byte + format.width) { try occupy(n) }
                entries.append(.axis(target, byte, format, lo, center, hi, invert == "true"))
            default: throw CartridgeError("Unknown input field.")
            }
        }
        guard !entries.isEmpty else { throw CartridgeError("Map at least one input.") }
        fields = entries
        hasCapture = mapped.contains("capture")
    }

    public func decode(id reportID: Int, bytes: [UInt8]) -> PadState? {
        guard id == reportID, bytes.count == byteCount, id == 0 || Int(bytes[0]) == id else { return nil }
        var buttons = [Float](repeating: 0, count: 18)
        var axes = [Float](repeating: 0, count: 4)
        for field in fields {
            switch field {
            case .button(let index, let byte, let mask):
                buttons[index] = bytes[byte] & mask == 0 ? 0 : 1
            case .hat(let byte, let shift, let first):
                let d = Int(bytes[byte] >> shift & 15) - first
                buttons[12] = d == 7 || d == 0 || d == 1 ? 1 : 0
                buttons[13] = (3...5).contains(d) ? 1 : 0
                buttons[14] = (5...7).contains(d) ? 1 : 0
                buttons[15] = (1...3).contains(d) ? 1 : 0
            case .trigger(let index, let byte, let lo, let hi):
                buttons[index] = min(1, max(0, Float(Int(bytes[byte]) - lo) / Float(hi - lo)))
            case .axis(let index, let byte, let format, let lo, let mid, let hi, let inverted):
                let n = format.sample(bytes, byte)
                let amount = Float(n - mid) / Float(n < mid ? mid - lo : hi - mid)
                axes[index] = inverted ? -amount : amount
            }
        }
        return PadState(
            buttons: Array(buttons.prefix(16)), axes: axes, home: buttons[16] > 0, capture: buttons[17] > 0)
    }
}
