import Foundation
import Testing

@testable import CartridgeKit

private let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent()
private let builtIns = project.appendingPathComponent("Controllers")
private let examples = project.appendingPathComponent("Examples/Controllers")
private let stick = examples.appendingPathComponent("Arcade Stick")
private let cloud = examples.appendingPathComponent("Cloud Pad")

@Test func profileDiscoveryAndRemapping() throws {
    let catalog = ControllerCatalog(bundled: builtIns, personal: examples)
    #expect(catalog.issues.isEmpty)
    #expect(catalog.profiles.count == 4)
    #expect(catalog.builtIns.count == 2)
    #expect(catalog.profile(vendor: "Pro Controller", category: "")?.driver == .switchPro)
    #expect(catalog.profile(vendor: "Lic Pro Controller", category: "Switch Pro Controller")?.driver == .horipad)
    #expect(catalog.profile(vendor: nil, category: "Switch Pro Controller")?.driver == .switchPro)
    #expect(catalog.profile(vendor: "Pro", category: "Unknown") == nil)
    let profile = try #require(catalog.profile(vendor: "Example Arcade Stick", category: "Other"))
    var state = PadState(axes: [0.5, -1, -0.7, 0.25], home: true)
    state.buttons[0] = 1
    state.buttons[11] = 1
    let mapped = profile.map(state)
    #expect(mapped.home && mapped.capture)
    #expect(mapped.down(1) && !mapped.down(0) && !mapped.down(11))
    #expect(mapped.axes == [0.5, 1, -0.7, 0.25])
    #expect(throws: (any Error).self) {
        try ControllerProfile(at: builtIns.appendingPathComponent("Wireless HORIPAD"))
    }
}

@Test func rawProfileDecodesOnlyItsOwnReports() throws {
    let profile = try ControllerProfile(at: cloud.appendingPathComponent("Controller.xml"))
    let report = try #require(profile.report)
    let neutral: [UInt8] = [1, 0, 0, 8, 128, 128, 128, 128, 0, 0]
    #expect(report.decode(id: 1, bytes: neutral) == PadState())
    #expect(report.decode(id: 2, bytes: neutral) == nil)
    #expect(report.decode(id: 1, bytes: [2] + neutral.dropFirst()) == nil)
    #expect(report.decode(id: 1, bytes: Array(neutral.dropLast())) == nil)
    #expect(report.decode(id: 1, bytes: neutral + [0]) == nil)
    let pad = try #require(report.decode(id: 1, bytes: [1, 0x41, 0x0d, 7, 0, 255, 128, 64, 255, 120]))
    #expect(pad.axes == [-1, 1, 0, -0.5])
    #expect(pad.capture && pad.home)
    #expect(pad.buttons.indices.filter(pad.down) == [0, 6, 8, 10, 12, 14])
    #expect(abs(pad.buttons[7] - 120.0 / 255) < 0.001)
}

private func parse(_ text: String) throws -> ControllerProfile {
    try ControllerProfile(data: Data(text.utf8), bundled: false)
}

@Test func signedCalibratedAndUnnumbered() throws {
    let fixture = """
        <controller schema="1" id="studio.flight" name="Flight" version="1" driver="hid" layout="switch">
          <device vendorID="7" productID="8" product="Flight" usage="joystick" transport="Bluetooth"/>
          <report id="0" bytes="9">
            <axis name="leftX" byte="0" format="s16le"/>
            <axis name="leftY" byte="2" format="s16be" invert="true"/>
            <axis name="rightX" byte="4" format="u16le" min="100" center="512" max="1024"/>
            <axis name="rightY" byte="6" format="u16be"/>
            <button name="capture" byte="8" bit="1"/>
            <hat byte="8" shift="4" first="1"/>
          </report>
        </controller>
        """
    let profile = try parse(fixture)
    let state = try #require(profile.report?.decode(id: 0, bytes: [0, 128, 0x7f, 0xff, 255, 255, 128, 0, 0x22]))
    #expect(state.axes == [-1, -1, 1, 0])
    #expect(state.down(12) && state.down(15) && state.capture)
}

@Test func rejectUnsafeOrAmbiguousProfiles() throws {
    let raw = try String(contentsOf: cloud.appendingPathComponent("Controller.xml"), encoding: .utf8)
    for (before, after) in [
        ("schema=\"1\"", "schema=\"2\""), ("example.cloud-pad", "../games.pad"),
        ("example.cloud-pad", "teleos.test"),
        ("Cloud Pad", "../Pad"), ("Cloud Pad", ".Hidden"), ("Cloud Pad", "Pad:Stick"),
        ("usage=\"gamepad\"", "usage=\"keyboard\""), ("driver=\"hid\"", "driver=\"plugin.dylib\""),
        ("bit=\"0\"", "bit=\"8\""), ("name=\"leftY\"", "name=\"leftX\""), ("bytes=\"10\"", "bytes=\"9\""),
        ("bit=\"2\"", "bit=\"1\""), ("byte=\"1\"", "byte=\"0\""),
        ("byte=\"4\"", "byte=\"9\" formatX=\"u16le\""), ("byte=\"4\"", "byte=\"8\""),
        ("byte=\"4\"", "byte=\"4\" center=\"255\""), ("<hat byte=\"3\"/>", "<script/>"),
        ("<hat byte=\"3\"/>", "<button name=\"up\" byte=\"3\" bit=\"5\"/><hat byte=\"3\"/>"),
        ("<match", "<match href=\"file:///example\""), ("<controller ", "<!DOCTYPE controller><controller "),
    ] {
        #expect(raw.contains(before))
        #expect(throws: (any Error).self) { try parse(raw.replacingOccurrences(of: before, with: after)) }
    }
    let gc = try String(contentsOf: stick.appendingPathComponent("Controller.xml"), encoding: .utf8)
    for bad in ["south=\"east\"", "rightStick=\"none\""] {
        #expect(throws: (any Error).self) { try parse(gc.replacingOccurrences(of: bad, with: "")) }
    }
    #expect(throws: (any Error).self) {
        try parse(gc.replacingOccurrences(of: "east=\"south\"", with: "east=\"capture\""))
    }
    #expect(throws: (any Error).self) { try parse(String(repeating: " ", count: 65536) + raw) }
}

@Test func personalInstallationIsAtomicAndIsolated() throws {
    let fm = FileManager.default
    let temporary = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let personal = temporary.appendingPathComponent("MyControllers")
    let source = temporary.appendingPathComponent("Source")
    try fm.createDirectory(at: source, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: temporary) }
    let file = source.appendingPathComponent("Controller.xml")
    let bytes = try Data(contentsOf: stick.appendingPathComponent("Controller.xml"))
    try bytes.write(to: file)
    try Data("not part of the profile".utf8).write(to: source.appendingPathComponent("extra"))
    let initial = ControllerCatalog(bundled: builtIns, personal: personal)
    let p = try initial.install(file)
    let location = personal.appendingPathComponent(p.name)
    #expect(try fm.contentsOfDirectory(atPath: location.path) == ["Controller.xml"])
    #expect(try Data(contentsOf: location.appendingPathComponent("Controller.xml")) == bytes)
    #expect(throws: (any Error).self) { try initial.install(source) }
    let other = String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: p.id, with: "other.stick")
    try Data(other.utf8).write(to: file)
    #expect(throws: (any Error).self) { try initial.install(file) }
    try Data(other.replacingOccurrences(of: "Example Arcade Stick", with: "Pro Controller").utf8).write(to: file)
    #expect(throws: (any Error).self) { try initial.install(file) }
    let overlap = """
        <controller schema="1" id="example.overlap" name="Overlap" version="1" driver="hid" layout="standard">
          <device vendorID="0x057e" productID="0x2009" product="Pro Controller" transport="Bluetooth" usage="joystick"/>
          <report id="0" bytes="1"><button name="south" byte="0" bit="0"/></report>
        </controller>
        """
    try Data(overlap.utf8).write(to: file)
    #expect(try ControllerProfile(at: file).device?.usage == 4)
    #expect(throws: (any Error).self) { try initial.install(file) }
    let malformed = personal.appendingPathComponent("Bad")
    try fm.createDirectory(at: malformed, withIntermediateDirectories: false)
    try fm.createSymbolicLink(at: malformed.appendingPathComponent("Controller.xml"), withDestinationURL: file)
    let result = ControllerCatalog(bundled: builtIns, personal: personal)
    #expect(result.profiles.count == 3)
    #expect(result.issues.count == 1)
    #expect(result.profiles.last == p)
}

@Test func captureIsEdgeTriggeredAndNeverInTheGameFrame() throws {
    let simple: [UInt8] = [0x3f, 0, 0x20, 8, 0, 128, 0, 128, 0, 128, 0, 128]
    var full = [UInt8](repeating: 0, count: 49)
    full[0] = 0x30
    full[4] = 0x20
    full[6...11] = [0, 8, 128, 0, 8, 128]
    var input = SwitchPad.Input()
    for bytes in [simple, full] {
        let decoded = input.read(bytes)
        let state = try #require(decoded)
        #expect(state == PadState(capture: true))
        var gate = InputGate()
        #expect(gate.accept(state, switchLayout: true, time: 0) == nil)
        #expect(gate.accept(PadState(), switchLayout: true, time: 1) == nil)
        #expect(gate.accept(state, switchLayout: true, time: 2) == .capture)
        #expect(gate.accept(state, switchLayout: true, time: 3) == nil)
        #expect(gate.tick(time: 10) == nil)
        let game = GamepadFrame(index: 2, id: "Test", state: state, switchLayout: true)
        #expect(game == GamepadFrame(index: 2, id: "Test", state: PadState(), switchLayout: true))
        gate.suppress()
        #expect(gate.accept(state, switchLayout: true, time: 4) == nil)
        _ = gate.accept(PadState(), switchLayout: true, time: 5)
        #expect(gate.accept(PadState(home: true, capture: true), switchLayout: true, time: 6) == .home)
    }
}

@Test func captureWhileReleasingDirectionClearsMenuRepeat() {
    var gate = InputGate()
    _ = gate.accept(PadState(), switchLayout: true, time: 0)
    let move = gate.accept(PadState(axes: [1, 0, 0, 0]), switchLayout: true, time: 1)
    #expect(move == .right)
    let shutter = gate.accept(PadState(capture: true), switchLayout: true, time: 1.5)
    #expect(shutter == .capture)
    #expect(gate.tick(time: 2) == nil)
}
