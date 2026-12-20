/// A host reading is independent of the batteries in controllers or an external UPS.
public enum HostPower: Equatable, Sendable {
    case unknown
    case desktop
    case external(percent: Int?, charging: Bool)
    case battery(percent: Int)

    public enum Severity: Sendable { case normal, amber, red }

    public var percent: Int? {
        switch self {
        case .battery(let value): return value
        case .external(let value, _): return value
        case .unknown, .desktop: return nil
        }
    }

    public var severity: Severity {
        switch self {
        case .battery(15): return .amber
        case .battery(0...14): return .red
        default: return .normal
        }
    }

    public enum Source: Equatable, Sendable {
        case internalBattery(current: Int?, maximum: Int?, charging: Bool)
        case ups, unavailable
    }

    /// A successful inventory with no internal battery can identify a desktop.
    /// The active supply determines whether the Mac is plugged in, even when
    /// the battery is full or charging is paused.
    public init(onExternalPower: Bool?, sources: [Source]) {
        guard let onExternalPower else {
            self = .unknown
            return
        }
        for case .internalBattery(let current, let maximum, let charging) in sources {
            var percent: Int?
            if let current, let maximum, maximum > 0, (0...maximum).contains(current) {
                percent = Int((Double(current) * 100 / Double(maximum)).rounded())
            }
            if onExternalPower {
                self = .external(percent: percent, charging: charging)
            } else if let percent, !charging {
                self = .battery(percent: percent)
            } else {
                self = .unknown
            }
            return
        }
        // A missing description can hide the percentage, but a known AC
        // transition must still end the previous discharge session.
        if !onExternalPower {
            self = .unknown
        } else if sources.contains(.unavailable) {
            self = .external(percent: nil, charging: false)
        } else {
            self = .desktop
        }
    }
}

/// Keep one pending reading while the app is in the background or a controller
/// warning is visible. Only a warning actually shown advances the threshold.
public struct HostPowerWarnings: Sendable {
    private var latest = HostPower.unknown
    private var lowestWarned: Int?

    public init() {}

    public mutating func update(_ power: HostPower) {
        latest = power
        switch power {
        case .desktop, .external: lowestWarned = nil
        case .battery, .unknown: break
        }
    }

    public mutating func nextWarning() -> Int? {
        guard latest.severity == .red, let percent = latest.percent, percent < (lowestWarned ?? Int.max)
        else { return nil }
        lowestWarned = percent
        return percent
    }
}
