import Testing

@testable import CartridgeKit

@Test func hostPowerUsesOnlyTheInternalBattery() {
    let idle = HostPower.Source.internalBattery(current: 700, maximum: 5000, charging: false)
    let charging = HostPower.Source.internalBattery(current: 14, maximum: 100, charging: true)
    #expect(HostPower(onExternalPower: true, sources: []) == .desktop)
    #expect(HostPower(onExternalPower: true, sources: [.ups]) == .desktop)
    #expect(HostPower(onExternalPower: false, sources: [.ups]) == .unknown)
    #expect(HostPower(onExternalPower: false, sources: [.ups, idle]) == .battery(percent: 14))
    #expect(HostPower(onExternalPower: true, sources: [idle]) == .external(percent: 14, charging: false))
    #expect(HostPower(onExternalPower: true, sources: [charging]) == .external(percent: 14, charging: true))
    #expect(HostPower(onExternalPower: false, sources: [charging]) == .unknown)
    #expect(HostPower(onExternalPower: nil, sources: [idle]) == .unknown)
    #expect(HostPower(onExternalPower: false, sources: [.unavailable]) == .unknown)
    #expect(HostPower(onExternalPower: true, sources: [.unavailable]) == .external(percent: nil, charging: false))
}

@Test func hostPowerHidesInvalidCapacity() {
    let samples: [(Int?, Int?)] = [(nil, 100), (10, nil), (0, 0), (0, -1), (-1, 100), (101, 100)]
    for (current, maximum) in samples {
        let source = HostPower.Source.internalBattery(current: current, maximum: maximum, charging: false)
        #expect(HostPower(onExternalPower: false, sources: [source]) == .unknown)
        #expect(HostPower(onExternalPower: true, sources: [source]) == .external(percent: nil, charging: false))
    }
}

@Test func hostPowerThresholds() {
    var warnings = HostPowerWarnings()
    for value in (0...100).reversed() {
        let power = HostPower.battery(percent: value)
        #expect(power.percent == value)
        #expect(power.severity == (value < 15 ? .red : value == 15 ? .amber : .normal))
        warnings.update(power)
        #expect(warnings.nextWarning() == (value < 15 ? value : nil))
        warnings.update(power)
        #expect(warnings.nextWarning() == nil)
    }
}

@Test func hostPowerLaunchWakeAndBounce() {
    var warnings = HostPowerWarnings()
    func observe(_ power: HostPower) -> Int? {
        warnings.update(power)
        return warnings.nextWarning()
    }
    #expect(observe(.battery(percent: 14)) == 14)
    #expect(observe(.unknown) == nil)
    #expect(observe(.battery(percent: 14)) == nil)
    #expect(observe(.battery(percent: 9)) == 9)
    #expect(observe(.battery(percent: 10)) == nil)
    #expect(observe(.battery(percent: 9)) == nil)
    #expect(observe(.battery(percent: 8)) == 8)
    for power in [HostPower.external(percent: 8, charging: false), .external(percent: nil, charging: true)] {
        #expect(power.severity == .normal)
        #expect(observe(power) == nil)
        #expect(observe(.battery(percent: 9)) == 9)
        #expect(observe(.battery(percent: 9)) == nil)
    }
}

@Test func hostPowerRechecksBeforeDisplay() {
    var warnings = HostPowerWarnings()
    for level in [14, 13, 9] { warnings.update(.battery(percent: level)) }
    #expect(warnings.nextWarning() == 9)
    #expect(warnings.nextWarning() == nil)
    for power in [HostPower.unknown, .battery(percent: 15), .external(percent: 8, charging: false), .desktop] {
        warnings.update(.battery(percent: 8))
        warnings.update(power)
        #expect(warnings.nextWarning() == nil)
    }
    warnings.update(.battery(percent: 14))
    #expect(warnings.nextWarning() == 14)
}
