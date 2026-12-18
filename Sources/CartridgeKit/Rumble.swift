import Foundation

/// A fresh, opaque handle for one connection. No serial number or Bluetooth
/// address is sent to the game. The profile describes the output we can drive.
public struct RumbleDevice: Equatable, Codable, Sendable {
    public enum Profile: String, Codable, Sendable { case switchPro, system }
    public let id: UUID
    public let profile: Profile

    public init(_ profile: Profile) {
        self.id = UUID()
        self.profile = profile
    }
}

/// A bounded Gamepad API dual-rumble effect. Times are in milliseconds.
/// Validate at the native boundary even if a cartridge bypasses Bridge.js.
public struct RumbleEffect: Equatable, Sendable, Decodable {
    public static let maxTime: Double = 5000
    public let duration: Double
    public let startDelay: Double
    public let strongMagnitude: Double
    public let weakMagnitude: Double

    public init?(duration: Double, startDelay: Double = 0, strongMagnitude: Double, weakMagnitude: Double) {
        guard (0...Self.maxTime).contains(duration), (0...Self.maxTime).contains(startDelay),
            (0...1).contains(strongMagnitude), (0...1).contains(weakMagnitude)
        else { return nil }
        self.duration = duration
        self.startDelay = startDelay
        self.strongMagnitude = strongMagnitude
        self.weakMagnitude = weakMagnitude
    }

    public var silent: Bool { duration == 0 || (strongMagnitude == 0 && weakMagnitude == 0) }

    private enum CodingKeys: CodingKey { case duration, startDelay, strongMagnitude, weakMagnitude }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard
            let effect = try Self(
                duration: values.decode(Double.self, forKey: .duration),
                startDelay: values.decode(Double.self, forKey: .startDelay),
                strongMagnitude: values.decode(Double.self, forKey: .strongMagnitude),
                weakMagnitude: values.decode(Double.self, forKey: .weakMagnitude))
        else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Invalid rumble"))
        }
        self = effect
    }
}
