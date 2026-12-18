import Foundation
import Testing

@testable import CartridgeKit

// Neutral, A, B, Home, Plus and Right sampled from the physical Bluetooth pad.
private let neutral: [UInt8] = [0x3f, 0, 0, 8, 0xa0, 0x83, 0xdf, 0x7b, 0xc0, 0x7e, 0x2f, 0x7f]

@Test func physicalReports() throws {
    let idle = try #require(SwitchPad.read(neutral))
    #expect(idle == PadState())
    var gate = InputGate()
    #expect(gate.accept(idle, switchLayout: true, time: 0) == nil)
    let cases: [([UInt8], ConsoleAction)] = [
        ([2, 0, 8], .select), ([1, 0, 8], .back), ([0, 16, 8], .home),
        ([0, 2, 8], .select), ([0, 0, 2], .right),
    ]
    for (bytes, action) in cases {
        let state = try #require(SwitchPad.read([0x3f] + bytes + neutral.dropFirst(4)))
        #expect(gate.accept(state, switchLayout: true, time: 1) == action)
        #expect(gate.accept(state, switchLayout: true, time: 1.01) == nil)
        #expect(gate.accept(idle, switchLayout: true, time: 1.02) == nil)
    }
    #expect(SwitchPad.read(Array(neutral.dropLast())) == nil)
    #expect(SwitchPad.read([0x21] + neutral.dropFirst()) == nil)
    let diagonal = try #require(SwitchPad.read([63, 0, 0, 7, 0, 0, 255, 255, 0, 128, 0, 128]))
    #expect(diagonal.down(12) && diagonal.down(14))
    #expect(diagonal.axes == [-1, 1, 0, 0])
}

@Test func targetedLightsAndSleep() throws {
    for player in 1...4 {
        let bytes = try #require(SwitchPad.packet(.light(player: player), counter: 31))
        #expect(bytes.count == 49)
        #expect(bytes.prefix(12) == [1, 15, 0, 1, 64, 64, 0, 1, 64, 64, 0x30, (1 << player) - 1])
        #expect(bytes.dropFirst(12).allSatisfy { $0 == 0 })
    }
    #expect(SwitchPad.packet(.light(player: 0), counter: 1) == nil)
    #expect(SwitchPad.packet(.light(player: 5), counter: 1) == nil)
    #expect(SwitchPad.packet(.sleep, counter: 16)?.prefix(12) == [1, 0, 0, 1, 64, 64, 0, 1, 64, 64, 6, 0])
    var ack: [UInt8] = [0x21, 0x72, 0x80, 0, 0, 0, 0x3e, 0x28, 0x84, 0xe3, 0xe7, 0x80, 0, 0x80, 0x30]
    ack += Array(repeating: 0, count: 34)
    #expect(SwitchPad.reply(ack, to: .light(player: 1)) == true)
    #expect(SwitchPad.reply(ack, to: .sleep) == nil)
    ack[13] = 0
    #expect(SwitchPad.reply(ack, to: .light(player: 1)) == false)
    ack[14] = 6
    #expect(SwitchPad.reply(ack, to: .sleep) == false)
    ack[13] = 128
    #expect(SwitchPad.reply(ack, to: .sleep) == nil)
    #expect(
        SwitchPad.verified(
            vendorID: 3853, productID: 246, productName: "Lic Pro Controller",
            transport: "USB", descriptor: Data()) == nil)
}

@Test func wakeAndRepeat() {
    var gate = InputGate()
    var a = PadState()
    a.buttons[0] = 1
    #expect(gate.accept(a, switchLayout: false, time: 0) == nil)
    #expect(gate.state.centered)
    #expect(gate.accept(PadState(), switchLayout: false, time: 1) == nil)
    #expect(gate.accept(a, switchLayout: false, time: 2) == .select)
    gate.suppress()
    #expect(gate.accept(a, switchLayout: false, time: 3) == nil)
    #expect(gate.state.centered)
    #expect(gate.accept(PadState(), switchLayout: false, time: 3.1) == nil)
    #expect(gate.accept(PadState(axes: [0.1, -0.7, 0, 0]), switchLayout: false, time: 4) == .up)
    #expect(gate.tick(time: 4.3) == nil)
    #expect(gate.tick(time: 4.4) == .up)
    #expect(gate.tick(time: 4.45) == nil)
    #expect(gate.tick(time: 4.6) == .up)
    gate.suppress()
    #expect(gate.tick(time: 5) == nil)
}

@Test func menuStickHysteresisAndTakeover() {
    var gate = InputGate()
    _ = gate.accept(PadState(), switchLayout: false, time: 0)
    func move(_ x: Float, _ y: Float = 0, at time: TimeInterval) -> ConsoleAction? {
        gate.accept(PadState(axes: [x, y, 0, 0]), switchLayout: false, time: time)
    }
    #expect(move(0.22, at: 0.01) == nil)
    #expect(move(0.48, at: 0.02) == .right)
    #expect(move(0.4, at: 0.03) == nil)
    #expect(move(0.48, 0.51, at: 0.04) == nil)
    #expect(move(0.48, 0.65, at: 0.05) == .down)
    #expect(gate.tick(time: 0.4) == .down)
    gate.cancelRepeat()
    #expect(move(0, 0.65, at: 0.55) == nil)
    #expect(gate.tick(time: 3) == nil)
    #expect(move(0, at: 3.1) == nil)
    #expect(move(0, -0.5, at: 3.2) == .up)
}

@Test func fourPlayersAndWake() {
    var seats = PlayerSlots<String>()
    for (index, id) in ["a", "b", "c", "d"].enumerated() {
        #expect(seats.connect(id) == index)
    }
    #expect(seats.connect("a") == 0)
    #expect(seats.connect("e") == nil)
    seats.disconnect("b")
    #expect(seats.seats == ["a", "e", "c", "d"])
    seats.disconnect("e")
    seats.disconnect("c")
    #expect(seats.connect("c") == 2)
    #expect(seats.connect("b") == 1)
    #expect(seats.seats == ["a", "b", "c", "d"])
}

@Test func swapMoveAndReconnect() {
    var seats = PlayerSlots<String>()
    for id in ["a", "b", "c", "d", "e"] { seats.connect(id) }
    #expect(seats.move(from: 3, to: 0) == true)
    #expect(seats.seats == ["d", "b", "c", "a"])
    seats.disconnect("d")
    #expect(seats.seats == ["e", "b", "c", "a"])
    seats.disconnect("e")
    seats.disconnect("a")
    #expect(seats.connect("a") == 3)
    #expect(seats.connect("d") == 0)
    seats.disconnect("c")
    #expect(seats.move(from: 0, to: 2) == true)
    #expect(seats.seats == [nil, "b", "d", "a"])
    #expect(seats.move(from: 0, to: 3) == false)
    #expect(seats.move(from: -1, to: 0) == false)
    #expect(seats.move(from: 3, to: 4) == false)
    #expect(seats.move(from: 3, to: 3) == false)
    #expect(seats.move(from: 1, to: 0) == true)
    #expect(seats.seats == ["b", nil, "d", "a"])
}

@Test func activePlayersAndSparseSlots() {
    let all: [GamepadFrame?] = (0..<4).map {
        GamepadFrame(index: $0, id: "Identical pad", state: PadState(), switchLayout: false)
    }
    for max in 1...4 {
        var access = GamepadAccess(maximum: max)
        #expect(access.visible(all).map { $0?.index } == (0..<4).map { $0 < max ? $0 : nil })
        #expect(access.setCount(0) == false)
        #expect(access.setCount(max + 1) == false)
        #expect(access.count == max)
        if max > 1 { #expect(access.setCount(1) == true) }
        #expect(access.visible(all) == [all[0], nil, nil, nil])
        #expect(access.visible([nil, all[1]]) == [nil, nil, nil, nil])
        if max > 1 { #expect(access.setCount(max) == true) }
        #expect(access.visible([]) == [nil, nil, nil, nil])
    }
}

@Test func onlyNewIntentShowsPlayerHint() {
    let idle = PadState()
    var button = PadState()
    button.buttons[6] = 0.9
    #expect(button.beganInput(after: idle))
    #expect(!button.beganInput(after: button))
    #expect(!idle.beganInput(after: button))
    #expect(!PadState(home: true).beganInput(after: idle))
    #expect(!PadState(axes: [0.29, -0.03, 0, 0]).beganInput(after: idle))
    #expect(PadState(axes: [0, 0, -0.7, 0]).beganInput(after: idle))
    #expect(PadState(axes: [0.45, -0.45, 0, 0]).beganInput(after: idle))
    var homeChord = PadState()
    homeChord.buttons[8] = 1
    homeChord.buttons[9] = 1
    #expect(!homeChord.beganInput(after: idle))
}
