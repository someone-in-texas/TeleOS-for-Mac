import Foundation

/// Keep the hardware's resolution. A Switch report contains a charge band,
/// while a GameController battery can supply a percentage.
public struct PadBattery: Equatable, Sendable {
    public enum State: Sendable { case unknown, discharging, charging, full }
    public enum Level: Equatable, Sendable {
        case bars(Int)
        case percent(Int)
    }

    public let level: Level?
    public let state: State

    public init?(fraction: Float, state: State) {
        if state == .full {
            level = .percent(100)
        } else if (0...1).contains(fraction), state != .unknown || fraction > 0 {
            level = .percent(Int((fraction * 100).rounded()))
        } else if state == .charging {
            level = nil
        } else {
            return nil
        }
        self.state = state
    }

    /// The top three bits give 0–4 bars. Bit 4 independently indicates charging.
    public init?(switchStatus byte: UInt8) {
        let bars = Int(byte >> 5)
        guard bars <= 4 else { return nil }
        level = .bars(bars)
        state = byte & 0x10 != 0 ? .charging : bars == 4 ? .full : .discharging
    }

    public var needsCharge: Bool {
        guard state == .discharging else { return false }
        switch level {
        case .bars(let count): return count <= 1
        case .percent(let percent): return percent <= 10
        case nil: return false
        }
    }
}
