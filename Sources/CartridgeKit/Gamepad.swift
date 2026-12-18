import Foundation

/// Standard Gamepad API positions, independent of the letters on the caps.
/// Home and Capture are reserved by the console and never reach a game.
public struct PadState: Equatable, Sendable {
    public var buttons: [Float]
    public var axes: [Float]
    public var home: Bool
    public var capture: Bool

    public init(
        buttons: [Float] = Array(repeating: 0, count: 16),
        axes: [Float] = [0, 0, 0, 0], home: Bool = false, capture: Bool = false
    ) {
        precondition(buttons.count == 16 && axes.count == 4)
        self.buttons = buttons
        self.axes = axes.map { abs($0) < 0.11 ? 0 : min(1, max(-1, $0)) }
        self.home = home
        self.capture = capture
    }

    public func down(_ i: Int) -> Bool { buttons[i] > 0.5 }
    public var centered: Bool {
        !home && !capture && !buttons.contains(where: { $0 > 0.3 }) && !axes.contains(where: { abs($0) > 0.35 })
    }

    /// A new press or a deliberate push of either stick. Ignore a held
    /// control, noise around center and the reserved Home gesture.
    public func beganInput(after last: Self) -> Bool {
        guard !home, !(down(8) && down(9)) else { return false }
        if buttons.indices.contains(where: { down($0) && !last.down($0) }) { return true }
        return [0, 2].contains { n in
            hypot(axes[n], axes[n + 1]) >= 0.55 && hypot(last.axes[n], last.axes[n + 1]) < 0.55
        }
    }
}

extension SwitchPad {
    /// IOHID simple input. Byte 3 is an eight-way hat, then four little-endian axes.
    public static func read(_ report: [UInt8]) -> PadState? {
        guard report.count == 12, report[0] == 0x3f else { return nil }
        let bits = Int(report[1]) | (Int(report[2]) << 8)
        var buttons: [Float] = (0..<12).map { (bits & (1 << $0)) == 0 ? 0 : 1 }
        let hat = report[3] & 0x0f
        buttons += [
            hat == 7 || hat <= 1 ? 1 : 0, (3...5).contains(hat) ? 1 : 0,
            (5...7).contains(hat) ? 1 : 0, (1...3).contains(hat) ? 1 : 0,
        ]
        var axes = [Float]()
        for start in stride(from: 4, through: 10, by: 2) {
            let n = Int(report[start]) + Int(report[start + 1]) * 256
            axes.append(Float(n) / 32767.5 - 1)
        }
        return PadState(buttons: buttons, axes: axes, home: bits & 0x1000 != 0, capture: bits & 0x2000 != 0)
    }
}

public struct GamepadFrame: Equatable, Codable, Sendable {
    public let index: Int
    public let id: String
    public let axes: [Float]
    public let buttons: [Float]
    public let switchLayout: Bool
    public let verifiedHoripad: Bool
    public let rumble: RumbleDevice?

    public init(
        index: Int, id: String, state: PadState, switchLayout: Bool, rumble: RumbleDevice? = nil,
        verifiedHoripad: Bool = false
    ) {
        self.index = index
        self.id = id
        self.axes = state.axes
        self.buttons = state.buttons
        self.switchLayout = switchLayout
        self.verifiedHoripad = verifiedHoripad
        self.rumble = rumble
    }
}

/// The cartridge declares the largest group it supports. Games can opt
/// into a smaller group for a particular mode. Never renumber sparse slots.
public struct GamepadAccess: Sendable {
    public let maximum: Int
    public private(set) var count: Int

    public init(maximum: Int) {
        precondition((1...4).contains(maximum))
        self.maximum = maximum
        count = maximum
    }

    @discardableResult
    public mutating func setCount(_ new: Int) -> Bool {
        guard (1...maximum).contains(new), count != new else { return false }
        count = new
        return true
    }

    public func visible(_ frames: [GamepadFrame?]) -> [GamepadFrame?] {
        (0..<4).map { $0 < count && frames.indices.contains($0) ? frames[$0] : nil }
    }
}

public enum ConsoleAction: Equatable {
    case up, down, left, right, previous, next, select, back, details, home, close, capture
}

/// Each connected player owns a gate. A held wake/launch button can't make
/// another selection, even when another controller is still active.
public struct InputGate {
    public private(set) var state = PadState()
    private var waitingForRelease = true
    private var direction: ConsoleAction?
    private var repeatAt: TimeInterval = 0

    public var isRepeating: Bool { direction != nil && repeatAt.isFinite }

    /// A held direction cannot take over a menu after another device
    /// gains control. Capture and Home still see their own button edges.
    public mutating func cancelRepeat() { repeatAt = .infinity }

    public init() {}

    public mutating func suppress() {
        waitingForRelease = waitingForRelease || !state.centered
        state = PadState()
        direction = nil
    }

    public mutating func accept(_ next: PadState, switchLayout: Bool, time: TimeInterval) -> ConsoleAction? {
        if waitingForRelease {
            if next.centered { waitingForRelease = false }
            return nil
        }
        let last = state
        state = next
        if (next.home && !last.home) || (next.down(8) && next.down(9) && !(last.down(8) && last.down(9))) {
            direction = nil
            return .home
        }
        if next.home { return nil }
        func press(_ i: Int) -> Bool { next.down(i) && !last.down(i) }
        let x = next.down(14) ? -1 : next.down(15) ? 1 : next.axes[0]
        let y = next.down(12) ? -1 : next.down(13) ? 1 : next.axes[1]
        var move: ConsoleAction?
        // A deliberate nudge should move immediately. A lower release
        // threshold stops a hovering stick from firing multiple presses.
        let horizontal = direction == .left || direction == .right
        let vertical = direction == .up || direction == .down
        let axisBias: Float = horizontal ? 0.08 : vertical ? -0.08 : 0
        if abs(x) > (horizontal ? 0.31 : 0.46) && abs(x) + axisBias >= abs(y) {
            move = x < 0 ? .left : .right
        } else if abs(y) > (vertical ? 0.31 : 0.46) {
            move = y < 0 ? .up : .down
        }
        let changed = move != direction
        direction = move
        if changed { repeatAt = time + 0.34 }
        if next.capture && !last.capture {
            // A report can release a held direction and press Capture at
            // the same time. Never leave an old menu repeat armed.
            return .capture
        }
        if press(switchLayout ? 1 : 0) || press(9) { return .select }
        if press(switchLayout ? 0 : 1) { return .back }
        if press(switchLayout ? 3 : 2) { return .details }
        if press(switchLayout ? 2 : 3) { return .close }
        if press(4) { return .previous }
        if press(5) { return .next }
        return changed ? move : nil
    }

    public mutating func tick(time: TimeInterval) -> ConsoleAction? {
        guard let direction, time >= repeatAt else { return nil }
        repeatAt = time + 0.115
        return direction
    }
}

/// Returning hardware reclaims its old seat if it is still free. A fifth
/// device waits for a vacancy without moving the other players.
public struct PlayerSlots<Key: Hashable> {
    public private(set) var seats: [Key?] = Array(repeating: nil, count: 4)
    private var preferred = [Key: Int]()
    private var waiting = [Key]()

    public init() {}

    @discardableResult
    public mutating func connect(_ key: Key) -> Int? {
        if let assigned = seats.firstIndex(of: key) { return assigned }
        guard let first = seats.firstIndex(of: nil) else {
            if !waiting.contains(key) { waiting.append(key) }
            return nil
        }
        let slot = preferred[key].flatMap { seats[$0] == nil ? $0 : nil } ?? first
        seats[slot] = key
        preferred[key] = slot
        return slot
    }

    public mutating func disconnect(_ key: Key) {
        waiting.removeAll { $0 == key }
        guard let index = seats.firstIndex(of: key) else { return }
        seats[index] = nil
        if !waiting.isEmpty { connect(waiting.removeFirst()) }
    }

    /// Occupied seats swap. Moving into an empty seat leaves a gap so a
    /// player can deliberately change numbers without renumbering others.
    @discardableResult
    public mutating func move(from source: Int, to target: Int) -> Bool {
        guard seats.indices.contains(source), seats.indices.contains(target), source != target,
            seats[source] != nil
        else { return false }
        seats.swapAt(source, target)
        for i in [source, target] {
            if let key = seats[i] { preferred[key] = i }
        }
        return true
    }
}
