import AVFoundation
import SwiftUI
import UIKit
import AppCore

/// Plays the generated sound effects (`App/Resources/Sounds/sfx-*.wav`, made by `ci/make-sounds.py`).
///
/// - `.ambient` session: mixes with the user's music and stays quiet with the silent switch on.
/// - One engine, a pool of player + varispeed voices, buffers preloaded once. Calls are cheap and
///   no-op when the Sound slider is at 0 or audio is unavailable.
@MainActor
final class SoundBoard {
    private struct Voice {
        let player = AVAudioPlayerNode()
        let speed = AVAudioUnitVarispeed()
    }

    private let engine = AVAudioEngine()
    private var voices: [Voice] = []
    private var buffers: [SoundCue: AVAudioPCMBuffer] = [:]
    private var nextVoice = 0
    private var lastPlayed: [SoundCue: ContinuousClock.Instant] = [:]
    private var observers: [NSObjectProtocol] = []

    /// 0...1, from Settings → Sound.
    var volume: Float = 0.7 {
        didSet { engine.mainMixerNode.outputVolume = volume }
    }

    init(voiceCount: Int = 8) {
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        for cue in SoundCue.allCases {
            if let buffer = Self.load(cue) { buffers[cue] = buffer }
        }
        guard let format = buffers.values.first?.format else { return }
        for _ in 0..<voiceCount {
            let voice = Voice()
            engine.attach(voice.player)
            engine.attach(voice.speed)
            engine.connect(voice.player, to: voice.speed, format: format)
            engine.connect(voice.speed, to: engine.mainMixerNode, format: format)
            voices.append(voice)
        }
        engine.mainMixerNode.outputVolume = volume
        engine.prepare()

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: nil, queue: .main) { note in
            let ended = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .ended
            guard ended else { return }
            Task { @MainActor [weak self] in self?.restart() }
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange,
                                            object: engine, queue: .main) { _ in
            Task { @MainActor [weak self] in self?.restart() }
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                            object: nil, queue: .main) { _ in
            Task { @MainActor [weak self] in self?.restart() }
        })
    }

    /// Plays `cue` now. `pitch` is a playback rate (1 = as generated); `gain` scales this voice.
    func play(_ cue: SoundCue, pitch: Float = 1, gain: Float = 1) {
        guard volume > 0.001, let buffer = buffers[cue], !voices.isEmpty else { return }
        // The same cue twice within 35 ms just stacks into a louder click.
        let now = ContinuousClock.now
        if let last = lastPlayed[cue], last.duration(to: now) < .milliseconds(35) { return }
        lastPlayed[cue] = now
        guard ensureRunning() else { return }
        let voice = voices[nextVoice]
        nextVoice = (nextVoice + 1) % voices.count
        voice.player.stop()
        voice.speed.rate = min(max(pitch, 0.5), 2)
        voice.player.volume = gain
        voice.player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        voice.player.play()
    }

    /// Plays each cue after its delay (board landings, check after the last step).
    func schedule(_ cues: [TimedCue], gain: Float = 1) {
        for timed in cues {
            if timed.delay <= 0.005 {
                play(timed.cue, pitch: timed.pitch, gain: gain)
                continue
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(timed.delay))
                self?.play(timed.cue, pitch: timed.pitch, gain: gain)
            }
        }
    }

    private func ensureRunning() -> Bool {
        if engine.isRunning { return true }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try engine.start()
        } catch {
            return false
        }
        return engine.isRunning
    }

    private func restart() {
        guard !voices.isEmpty, !engine.isRunning else { return }
        _ = ensureRunning()
    }

    private static func load(_ cue: SoundCue) -> AVAudioPCMBuffer? {
        let url = Bundle.main.url(forResource: cue.fileName, withExtension: "wav", subdirectory: "Sounds")
            ?? Bundle.main.url(forResource: cue.fileName, withExtension: "wav")
        guard let url, let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(file.length)) else { return nil }
        do {
            try file.read(into: buffer)
        } catch {
            return nil
        }
        return buffer
    }
}

extension EnvironmentValues {
    /// The app's sound player (nil in previews).
    @Entry var sound: SoundBoard? = nil
}
