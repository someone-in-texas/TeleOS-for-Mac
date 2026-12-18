import Foundation
import Testing

@testable import CartridgeKit

// IOHID report descriptor shared by the two Bluetooth Pro Controllers and the HORIPAD.
private let descriptor: Data = {
    let hex = """
        05010905a1010601ff85210921750895308102853009307508953081028531093175089669018102853209327508966901\
        81028533093375089669018102853f05091901291015002501750195108102050109391500250775049501814205097504\
        950181010501093009310933093416000027ffff00007510950481020601ff850109017508953091028510091075089530\
        91028511091175089530910285120912750895309102c0
        """
    return Data(stride(from: 0, to: hex.count, by: 2).map { UInt8(hex.dropFirst($0).prefix(2), radix: 16)! })
}()

@Test func onlyVerifiedBluetoothModels() {
    func match(
        _ vendor: Int = 0x057e, _ product: Int = 0x2009, _ name: String = "Pro Controller",
        transport: String = "Bluetooth", layout: Data = descriptor
    ) -> SwitchPad? {
        SwitchPad.verified(
            vendorID: vendor, productID: product, productName: name, transport: transport, descriptor: layout)
    }
    #expect(match() == .proController)
    #expect(match(0x0f0d, 0x00f6, "Lic Pro Controller") == .horipad)
    #expect(match(0x0f0d) == nil)
    #expect(match(0x057e, 0x2006) == nil)
    #expect(match(0x057e, 0x2009, "Lic Pro Controller") == nil)
    #expect(match(transport: "USB") == nil)
    #expect(match(layout: descriptor.dropLast()) == nil)
    var changed = descriptor
    changed[169] = 0
    #expect(match(layout: changed) == nil)
    #expect(SwitchPad.horipad.gamepadID == "0f0d-00f6-Lic Pro Controller")
    #expect(SwitchPad.proController.gamepadID == "057e-2009-Pro Controller")
}

private func report(_ bytes: [UInt8]) -> [UInt8] { bytes + Array(repeating: 0, count: 49 - bytes.count) }

// Captured independently on two first-generation Nintendo Pro Controllers.
private let idleA = report([0x30, 0x1f, 0x51, 0, 0x80, 0, 0x91, 0x27, 0x7e, 0x18, 0xe8, 0x7c, 0x0a])
private let idleB = report([0x30, 0x14, 0x51, 0, 0x80, 0, 0xee, 0xf7, 0x78, 0xd8, 0x37, 0x72, 0x09])
private let factoryHeader: [UInt8] = [0x90, 0x10, 0x3d, 0x60, 0, 0, 18]
private let factoryA = report(
    [0x21] + idleA[1...12] + factoryHeader + [
        0xaa, 0x55, 0x67, 0x5c, 0x67, 0x7d, 0x01, 0x86, 0x57,
        0x0a, 0x08, 0x82, 0x09, 0xd6, 0x5e, 0xb5, 0x65, 0x5f,
    ])
private let factoryB = report(
    [0x21] + idleB[1...12] + factoryHeader + [
        0xaa, 0xd5, 0x5c, 0x0a, 0x48, 0x7c, 0x3a, 0x56, 0x5d,
        0xad, 0x07, 0x75, 0x26, 0x56, 0x5f, 0x9c, 0x65, 0x5f,
    ])

@Test func independentProCalibration() throws {
    var a = SwitchPad.Input()
    var b = SwitchPad.Input()
    a.calibrate(factoryA)
    b.calibrate(factoryB)
    #expect(a.read(idleA) == PadState())
    #expect(b.read(idleB) == PadState())
    #expect(a.battery?.level == .bars(2))
    #expect(a.battery?.state == .charging)
    #expect(a.read(idleB) != PadState())
    #expect(a.read(factoryA) == nil)
    #expect(a.read(Array(idleA.dropLast())) == nil)
    var extreme = idleB
    extreme[6...11] = [0, 0xf0, 0xff, 0xff, 0x0f, 0]
    let decoded = b.read(extreme)
    let state = try #require(decoded)
    #expect(state.axes == [-1, -1, 1, 1])
    let erased = report([0x21] + idleB[1...12] + factoryHeader + Array(repeating: 0xff, count: 18))
    b.calibrate(erased)
    b.calibrate(Array(factoryA.dropLast()))
    #expect(b.read(idleB) == PadState())
    #expect(b.read([0x3f, 0, 0, 8, 0, 128, 0, 128, 0, 128, 0, 128]) == PadState())
}

@Test func independentUserStickOverrides() {
    // Use the second controller's calibration as a user adjustment on the
    // first one. Only one stick has the user marker in each reply.
    for left in [true, false] {
        let marker: [UInt8] = [0xb2, 0xa1]
        var user = report([0x21] + idleA[1...12] + [0x90, 0x10, 0x10, 0x80, 0, 0, 22])
        user[22...30] = factoryB[20...28]
        user[33...41] = factoryB[29...37]
        let start = left ? 20 : 31
        user[start...start + 1] = marker[...]
        var centered = idleA
        centered[6...8] = (left ? factoryB : factoryA)[23...25]
        centered[9...11] = (left ? factoryA : factoryB)[29...31]
        for replies in [[user, factoryA], [factoryA, user]] {
            var input = SwitchPad.Input()
            for reply in replies { input.calibrate(reply) }
            #expect(input.read(centered) == PadState())
        }
        user[start] = 0
        var invalid = SwitchPad.Input()
        invalid.calibrate(factoryA)
        invalid.calibrate(user)
        #expect(invalid.read(centered) != PadState())
    }
}

@Test func proButtonPositionsAndReservedHome() throws {
    var input = SwitchPad.Input()
    input.calibrate(factoryA)
    let bits: [(Int, UInt8)] = [
        (3, 4), (3, 8), (3, 1), (3, 2), (5, 64), (3, 64), (5, 128), (3, 128),
        (4, 1), (4, 2), (4, 8), (4, 4), (5, 2), (5, 1), (5, 8), (5, 4),
    ]
    for (index, (byte, mask)) in bits.enumerated() {
        var packet = idleA
        packet[byte] |= mask
        var expected = PadState()
        expected.buttons[index] = 1
        #expect(input.read(packet) == expected)
    }
    var home = idleA
    home[4] |= 0x10
    #expect(input.read(home) == PadState(home: true))
    var gate = InputGate()
    _ = gate.accept(PadState(), switchLayout: true, time: 0)
    let decoded = input.read(home)
    let state = try #require(decoded)
    #expect(gate.accept(state, switchLayout: true, time: 1) == .home)
}

@Test func readBackPlayerLights() {
    for (offset, mask) in [1, 3, 7, 15].enumerated() {
        var reply = report([0x21, 0x77, 0x91])
        reply[13...15] = [0xb0, 0x31, UInt8(mask)]
        #expect(SwitchPad.lights(in: reply) == SwitchPad.lightMask(player: offset + 1))
        reply[15] |= 0x10
        #expect(SwitchPad.lights(in: reply) != SwitchPad.lightMask(player: offset + 1))
        #expect(SwitchPad.lights(in: Array(reply.dropLast())) == nil)
        reply[13] = 0
        #expect(SwitchPad.lights(in: reply) == nil)
        reply[13...14] = [0x80, 0x30]
        #expect(SwitchPad.lights(in: reply) == nil)
    }
}

@Test func proOutputPackets() throws {
    let pad = SwitchPad.proController
    let factory = try #require(pad.calibration(.factory, counter: 0))
    let user = try #require(pad.calibration(.user, counter: 1))
    #expect(factory[10...15] == [0x10, 0x3d, 0x60, 0, 0, 18])
    #expect(user[10...15] == [0x10, 0x10, 0x80, 0, 0, 22])
    #expect(pad.enableRumble(counter: 0)?[10...11] == [0x48, 1])
    let stop = try #require(pad.rumble(nil, counter: 16))
    #expect(stop.count == 49)
    #expect(stop.prefix(10) == [0x10, 0, 0, 1, 64, 64, 0, 1, 64, 64])
    #expect(stop.dropFirst(10).allSatisfy { $0 == 0 })
    let strong = try #require(RumbleEffect(duration: 250, strongMagnitude: 1, weakMagnitude: 0))
    let weak = try #require(RumbleEffect(duration: 250, strongMagnitude: 0, weakMagnitude: 1))
    let low = try #require(pad.rumble(strong, counter: 31))
    let high = try #require(pad.rumble(weak, counter: 1))
    #expect(low.prefix(10) == [0x10, 15, 0, 1, 0xc0, 0x71, 0, 1, 0xc0, 0x71])
    #expect(high.prefix(10) == [0x10, 1, 0, 0xc7, 64, 64, 0, 0xc7, 64, 64])
    #expect(SwitchPad.horipad.calibration(.factory, counter: 0) == nil)
    #expect(SwitchPad.horipad.enableRumble(counter: 0) == nil)
    #expect(SwitchPad.horipad.rumble(strong, counter: 0) == nil)
}

@Test func everyAdvertisedMagnitudeHasItsOwnCode() throws {
    let levels = SwitchPad.rumbleMagnitudes
    #expect(levels.count == 100)
    #expect(levels.first == 0 && levels.last == 1)
    for (i, magnitude) in levels.enumerated() {
        if i > 0 { #expect(magnitude > levels[i - 1]) }
        let effect = try #require(
            RumbleEffect(duration: 150, strongMagnitude: magnitude, weakMagnitude: levels[99 - i]))
        let packet = try #require(SwitchPad.proController.rumble(effect, counter: 0))
        for offset in [2, 6] {
            let high = packet[offset + 1] >> 1
            let low = (packet[offset + 3] - 0x40) << 1 | (packet[offset + 2] >> 7)
            #expect(low == UInt8(i))
            #expect(high == UInt8(99 - i))
        }
    }
}

@Test func rumbleBounds() throws {
    #expect(RumbleEffect(duration: -1, strongMagnitude: 1, weakMagnitude: 1) == nil)
    #expect(RumbleEffect(duration: 5001, strongMagnitude: 1, weakMagnitude: 1) == nil)
    #expect(RumbleEffect(duration: 25, startDelay: 5001, strongMagnitude: 1, weakMagnitude: 1) == nil)
    #expect(RumbleEffect(duration: 25, strongMagnitude: .nan, weakMagnitude: 1) == nil)
    #expect(RumbleEffect(duration: 25, strongMagnitude: 0, weakMagnitude: 1.1) == nil)
    #expect(RumbleEffect(duration: 0, strongMagnitude: 1, weakMagnitude: 1)?.silent == true)
    #expect(RumbleEffect(duration: 200, strongMagnitude: 0, weakMagnitude: 0)?.silent == true)
    let forged = #"{"duration":999999,"startDelay":1,"strongMagnitude":0.8,"weakMagnitude":0.5}"#
    #expect(throws: DecodingError.self) {
        try JSONDecoder().decode(RumbleEffect.self, from: Data(forged.utf8))
    }
}

@Test func batteryReportsAndCharging() {
    for count in 0...4 {
        let status = UInt8(count << 5)
        let onBattery = PadBattery(switchStatus: status)
        let pluggedIn = PadBattery(switchStatus: status | 0x11)
        #expect(onBattery?.level == .bars(count))
        #expect(onBattery?.needsCharge == (count <= 1))
        #expect(pluggedIn?.state == .charging)
        #expect(pluggedIn?.needsCharge == false)
    }
    #expect(PadBattery(switchStatus: 0xff) == nil)
    #expect(PadBattery(switchStatus: 0x80)?.state == .full)
    #expect(PadBattery(fraction: 0.10, state: .discharging)?.needsCharge == true)
    #expect(PadBattery(fraction: 0.11, state: .discharging)?.needsCharge == false)
    #expect(PadBattery(fraction: 0.03, state: .charging)?.needsCharge == false)
    #expect(PadBattery(fraction: 0.03, state: .unknown)?.needsCharge == false)
    #expect(PadBattery(fraction: 0, state: .unknown) == nil)
    #expect(PadBattery(fraction: -1, state: .discharging) == nil)
    #expect(PadBattery(fraction: .nan, state: .discharging) == nil)
    #expect(PadBattery(fraction: 0, state: .full)?.level == .percent(100))

    // HORIPAD 0x31 reply followed by simple input. No fake button release,
    // no change to the LEDs and no loss of the last known status.
    var input = SwitchPad.Input()
    let query = SwitchPad.requestStatus(counter: 18)
    #expect(query.prefix(12) == [1, 2, 0, 1, 64, 64, 0, 1, 64, 64, 0x31, 0])
    var reply = report([0x21, 0xe8, 0x80, 0, 0, 0, 0xf0, 0xb7, 0x8b, 0xca, 0x97, 0x81, 0, 0xb0, 0x31, 1])
    #expect(input.read(reply) == nil)
    #expect(input.battery?.state == .full)
    _ = input.read([63, 0, 0, 8, 0, 128, 0, 128, 0, 128, 0, 128])
    #expect(input.battery?.state == .full)
    reply[2] = 0x20
    reply[13] = 0
    _ = input.read(reply)
    #expect(input.battery?.state == .full)
    _ = input.read(idleA)
    #expect(input.battery?.state == .charging)
    #expect(input.battery?.level == .bars(2))
}
