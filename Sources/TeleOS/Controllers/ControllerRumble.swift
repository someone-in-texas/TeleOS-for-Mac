import CartridgeKit
import CoreHaptics
import GameController

/// Own one effect, including its delay and reply, per physical controller.
/// The web page cannot extend the deadline by pausing its own clock.
@MainActor
final class ControllerRumble {
    let device: RumbleDevice
    private let output: (RumbleEffect?) -> Bool
    private var task: Task<Void, Never>?
    private var playing = false
    private var completion: ((Bool) -> Void)?

    init(profile: RumbleDevice.Profile, output: @escaping (RumbleEffect?) -> Bool) {
        device = RumbleDevice(profile)
        self.output = output
    }

    /// Use the controller's own engine, never the Mac's default haptic device.
    convenience init?(haptics: GCDeviceHaptics) {
        guard haptics.supportedLocalities.contains(.default),
            let engine = haptics.createEngine(withLocality: .default)
        else { return nil }
        engine.isAutoShutdownEnabled = true
        var player: CHHapticPatternPlayer?
        self.init(profile: .system) { effect in
            do {
                guard let effect else {
                    try player?.stop(atTime: CHHapticTimeImmediate)
                    player = nil
                    return true
                }
                try engine.start()
                let bands = [effect.strongMagnitude, effect.weakMagnitude]
                let events = bands.enumerated().compactMap { index, magnitude -> CHHapticEvent? in
                    guard magnitude > 0 else { return nil }
                    return CHHapticEvent(
                        eventType: .hapticContinuous,
                        parameters: [
                            CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(magnitude)),
                            CHHapticEventParameter(parameterID: .hapticSharpness, value: Float(index)),
                        ],
                        relativeTime: 0, duration: effect.duration / 1000)
                }
                player = try engine.makePlayer(with: CHHapticPattern(events: events, parameters: []))
                try player?.start(atTime: CHHapticTimeImmediate)
                return true
            } catch {
                player = nil
                return false
            }
        }
    }

    func play(_ effect: RumbleEffect, completion: @escaping (Bool) -> Void) {
        stop()
        guard !effect.silent else {
            completion(true)
            return
        }
        self.completion = completion
        task = Task { [weak self] in
            do {
                if effect.startDelay > 0 { try await Task.sleep(for: .milliseconds(effect.startDelay)) }
                try Task.checkCancellation()
                guard let self else { return }
                playing = output(effect)
                guard playing else { return stop() }
                try await Task.sleep(for: .milliseconds(effect.duration))
                try Task.checkCancellation()
                finish(completed: true)
            } catch {}  // stop() already resolved the interrupted effect.
        }
    }

    func stop() { finish(completed: false) }

    private func finish(completed: Bool) {
        task?.cancel()
        task = nil
        if playing { _ = output(nil) }
        playing = false
        let reply = completion
        completion = nil
        reply?(completed)
    }
}
