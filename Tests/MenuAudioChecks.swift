import Foundation

enum Resources {
    static let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("Resources")
}

#if FAKE_AUDIO
// This local declaration shadows the imported player for the simulated run.
@MainActor
final class AVAudioPlayer {
    static var active: AVAudioPlayer?
    static var starts: [String] = []
    static var effects: [String] = []
    static var initialized: [String] = []
    let name: String
    var currentTime = 0
    var numberOfLoops = 0
    var isPlaying: Bool { Self.active === self }
    var volume: Float = 1

    init(contentsOf file: URL) throws {
        name = file.deletingPathExtension().lastPathComponent
        Self.initialized.append(name)
    }

    init(data: Data) throws {
        guard let last = data.last, last != 0 else { throw CocoaError(.fileReadCorruptFile) }
        name = String(last)
        Self.initialized.append(name)
    }

    func setVolume(_ to: Float, fadeDuration: Double) {
        precondition(isPlaying && fadeDuration > 0)
        volume = to
    }

    func pause() { if isPlaying { Self.active = nil } }
    func prepareToPlay() {}
    @discardableResult
    func play() -> Bool {
        if numberOfLoops != -1 {
            Self.effects.append(name)
            return true
        }
        precondition(Self.active == nil && volume == 0, "overlap or unmuted start")
        if name == "99" { return false }
        Self.active = self
        Self.starts.append(name)
        return true
    }
}

@main
enum AudioChecks {
    @MainActor
    static func main() async throws {
        typealias Player = AVAudioPlayer
        let disabled = MenuAudio(enabled: false)
        disabled.update(atHome: true, level: 3, track: .shop(Data([1])))
        precondition(Player.initialized.isEmpty)
        let audio = MenuAudio()
        func visit(_ suffix: UInt8, level: Int = 2) {
            let data = Data(repeating: 8, count: 4096) + Data([suffix])
            audio.update(atHome: true, level: level, track: .shop(data))
        }
        func settle() async throws { try await Task.sleep(for: .milliseconds(300)) }
        audio.update(atHome: true, level: 2)
        let home = Player.active
        precondition(home?.name == "NightWindow" && home?.volume == 0.15)
        visit(1)
        visit(2)
        visit(3)
        visit(3, level: 5)
        precondition(home?.volume == 0)
        try await settle()
        let shop = Player.active
        precondition(Player.starts == ["NightWindow", "3"] && shop?.volume == 0.375)
        precondition(!Player.initialized.contains("1") && !Player.initialized.contains("2"))
        audio.play(.move)
        audio.effectsEnabled = false
        audio.play(.back)
        precondition(Player.effects == ["move"])
        visit(3, level: 8)
        precondition(Player.active === shop && shop?.volume == 0.375)
        audio.update(atHome: true, level: 2)
        visit(3)
        try await settle()
        precondition(Player.active === shop && shop?.volume == 0.15)
        visit(4)
        audio.fadeOut()
        audio.update(atHome: false, level: 2)
        precondition(Player.active == nil)
        try await settle()
        precondition(Player.active == nil && Player.starts.count == 2)
        visit(5)
        audio.fadeOut()
        try await settle()
        precondition(Player.active == nil)
        visit(6)
        visit(7)
        audio.update(atHome: true, level: 0)
        precondition(Player.active == nil)
        audio.update(atHome: true, level: 2)
        try await settle()
        precondition(Player.active === home && !Player.starts.contains("7"))
        audio.update(atHome: true, level: 2, track: .shop(nil))
        try await settle()
        precondition(Player.active == nil)
        visit(0)
        visit(99)
        precondition(Player.active == nil)
        visit(8)
        audio.update(atHome: true, level: 2)
        try await settle()
        precondition(Player.active === home)
        visit(9)
        audio.enabled = false
        try await settle()
        precondition(Player.active == nil && !Player.starts.contains("9"))
        print(
            "PASS simulated Home, rapid shops, volume, effects, cancellation, loading, game, mute, fallback, return, shutdown"
        )
    }
}
#else
import AVFAudio

@main
enum DecoderChecks {
    @MainActor
    static func main() throws {
        let frame = Data([0xff, 0xfb, 0x90, 0]) + Data(count: 413)
        let mp3 = Array(repeating: frame, count: 50).reduce(Data(), +)
        let wav =
            Data([
                82, 73, 70, 70, 164, 62, 0, 0, 87, 65, 86, 69, 102, 109, 116, 32, 16, 0, 0, 0, 1, 0, 1, 0,
                64, 31, 0, 0, 128, 62, 0, 0, 2, 0, 16, 0, 100, 97, 116, 97, 128, 62, 0, 0,
            ]) + Data(count: 16000)
        let home = try AVAudioPlayer(contentsOf: Resources.root.appendingPathComponent("Audio/NightWindow.m4a"))
        let wave = try AVAudioPlayer(data: wav)
        let mpeg = try AVAudioPlayer(data: mp3)
        precondition(home.duration > 0 && wave.duration == 1 && mpeg.duration > 0)
        let shops = Resources.root.deletingLastPathComponent().appendingPathComponent("Shops")
        for (file, seconds) in [
            ("Game Gallery/assets/starlane.mp3", 96.0), ("Orbit Arcade/assets/moonglow.mp3", 12.0),
        ] {
            let data = try Data(contentsOf: shops.appendingPathComponent(file))
            let player = try AVAudioPlayer(data: data)
            precondition(abs(seconds - player.duration) < 0.25 && player.numberOfChannels == 2)
        }
        let invalid = try? AVAudioPlayer(data: Data("ID3!".utf8))
        precondition(invalid == nil)
        print(
            "PASS real AVAudioPlayer decodes Home, both bundled themes, WAV and MP3 and rejects corrupt bytes without playback"
        )
    }
}
#endif
