import AVFAudio
import Foundation

@MainActor
final class MenuAudio {
    enum Cue: String, CaseIterable { case move, select, back, home, launch, capture }

    /// Compare the checked bytes themselves. A shop can replace the music
    /// without changing its name, ID or even its manifest.
    enum Track: Equatable {
        case home
        case shop(Data?)
    }

    private var home: AVAudioPlayer?
    private var music: AVAudioPlayer?
    private var current: Track?
    private var requested: Track?
    private var volume: Float = 0
    private var fade: Task<Void, Never>?
    private var effects: [Cue: AVAudioPlayer] = [:]
    var effectsEnabled = true
    var enabled: Bool {
        didSet { if !enabled { silence() } }
    }

    init(enabled: Bool = true) {
        self.enabled = enabled
        guard enabled else { return }
        let folder = Resources.root.appendingPathComponent("Audio")
        func player(_ name: String) -> AVAudioPlayer? {
            try? AVAudioPlayer(contentsOf: folder.appendingPathComponent(name + ".m4a"))
        }
        home = player("NightWindow")
        for cue in Cue.allCases {
            effects[cue] = player(cue.rawValue)
            effects[cue]?.volume = cue == .move ? 0.23 : 0.39
            effects[cue]?.prepareToPlay()
        }
    }

    /// Mute, loss of focus and actual gameplay take effect synchronously.
    func update(atHome: Bool, level: Int, track: Track = .home) {
        guard enabled, atHome, level > 0 else {
            silence()
            return
        }
        guard track != .shop(nil) else {
            fadeOut()
            return
        }
        select(track, volume: Float(min(level, 5)) * 0.075)
    }

    /// A game can load during the fade. Entering play always cuts it short.
    func fadeOut() { select(nil, volume: 0) }

    private func select(_ track: Track?, volume: Float) {
        guard requested != track || self.volume != volume || (fade == nil && music?.isPlaying == false)
        else { return }
        requested = track
        self.volume = volume
        guard current != track, let music, music.isPlaying else {
            fade?.cancel()
            applySelection()
            return
        }
        // Changing shops repeatedly replaces the destination without
        // restarting the fade or playing any intermediate tracks.
        guard fade == nil else { return }
        music.setVolume(0, fadeDuration: 0.18)
        fade = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            self?.applySelection()
        }
    }

    private func applySelection() {
        fade = nil
        if current != requested {
            pauseCurrent()
            current = requested
            switch requested {
            case .home: music = home
            case .shop(let bytes?): music = try? AVAudioPlayer(data: bytes)
            case nil, .shop(nil): return
            }
        }
        guard let music else { return }
        if !music.isPlaying {
            music.numberOfLoops = -1
            music.volume = 0
            guard music.play() else { return }
        }
        music.setVolume(volume, fadeDuration: 0.75)
    }

    private func pauseCurrent() {
        music?.pause()
        music?.volume = 0
        music = nil
        current = nil
    }

    private func silence() {
        fade?.cancel()
        fade = nil
        requested = nil
        volume = 0
        pauseCurrent()
    }

    func play(_ cue: Cue) {
        guard enabled, effectsEnabled, let effect = effects[cue] else { return }
        effect.currentTime = 0
        effect.play()
    }
}
