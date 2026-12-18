import AVFAudio
import Foundation

@MainActor
final class MenuAudio {
    enum Cue: String, CaseIterable { case move, select, back, home, launch, capture }
    private var music: AVAudioPlayer?
    private var effects: [Cue: AVAudioPlayer] = [:]
    private var generation = 0
    var effectsEnabled = true
    var enabled = true

    init(enabled: Bool = true) {
        self.enabled = enabled
        guard enabled else { return }
        let folder = Resources.root.appendingPathComponent("Audio")
        func player(_ name: String) -> AVAudioPlayer? {
            try? AVAudioPlayer(contentsOf: folder.appendingPathComponent(name + ".m4a"))
        }
        music = player("NightWindow")
        music?.numberOfLoops = -1
        music?.volume = 0
        for cue in Cue.allCases {
            effects[cue] = player(cue.rawValue)
            effects[cue]?.volume = cue == .move ? 0.23 : 0.39
            effects[cue]?.prepareToPlay()
        }
    }

    /// Fade at both ends. A quick Home tap during launch cancels the pending pause.
    func update(atHome: Bool, level: Int) {
        guard let music else { return }
        generation += 1
        let current = generation
        if enabled, atHome, level > 0 {
            if !music.isPlaying { music.play() }
            music.setVolume(Float(level) * 0.075, fadeDuration: 0.75)
        } else if music.isPlaying {
            music.setVolume(0, fadeDuration: 0.32)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) { [weak self] in
                if self?.generation == current { self?.music?.pause() }
            }
        }
    }

    func play(_ cue: Cue) {
        guard enabled, effectsEnabled, let effect = effects[cue] else { return }
        effect.currentTime = 0
        effect.play()
    }
}
