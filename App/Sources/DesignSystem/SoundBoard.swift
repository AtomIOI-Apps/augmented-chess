import AVFoundation
import SwiftUI
import UIKit
import os
import AppCore

/// Plays the generated sound effects (`App/Resources/Sounds/sfx-*.wav`, made by `ci/make-sounds.py`).
///
/// - `.ambient` session: mixes with the user's music and stays quiet with the silent switch on.
/// - The files are 44.1 kHz stereo and already hold the mix (a tap is about 9 dB below a win), so most
///   calls leave `gain` at 1. Lowering it turns a quiet cue down twice.
/// - Calls are cheap: loading, starting and playing all happen on `SoundEngine`'s queue. Cues are
///   dropped while the Sound slider is at 0 or audio isn't running.
@MainActor
final class SoundBoard {
    private let engine: SoundEngine
    private var lastPlayed: [SoundCue: ContinuousClock.Instant] = [:]
    private var observers: [NSObjectProtocol] = []

    /// 0...1, from Settings → Sound.
    var volume: Float = 0.7 {
        didSet { engine.setVolume(volume) }
    }

    init(voiceCount: Int = 8) {
        let mark = FlowTiming.now()
        defer { FlowTiming.add(.soundInit, since: mark) }
        let engine = SoundEngine()
        self.engine = engine
        engine.launch(voiceCount: voiceCount, volume: volume)

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: nil, queue: nil) { note in
            let ended = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .ended
            if ended { engine.restart() }
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                            object: nil, queue: nil) { _ in
            engine.restart()
        })
    }

    /// Plays `cue` now. `pitch` is a playback rate (1 = as generated); `gain` scales this voice.
    func play(_ cue: SoundCue, pitch: Float = 1, gain: Float = 1) {
        guard volume > 0.001 else { return }
        // The same cue twice within 35 ms just stacks into a louder click.
        let now = ContinuousClock.now
        if let last = lastPlayed[cue], last.duration(to: now) < .milliseconds(35) { return }
        lastPlayed[cue] = now
        engine.play(cue, pitch: pitch, gain: gain)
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
}

/// The audio session, engine, voices and buffers. AVFoundation is only touched on `queue`, because
/// activating the session and starting the engine can block for a long time.
/// `@unchecked Sendable`: `status` is locked, every other `var` is confined to `queue`.
private final class SoundEngine: @unchecked Sendable {
    private enum Status: Sendable { case stopped, starting, running }

    private struct Voice {
        let player = AVAudioPlayerNode()
        let speed = AVAudioUnitVarispeed()
    }

    /// A cue that waited longer than this behind other audio work is dropped: late is worse than silent.
    private static let maxLateness: Duration = .milliseconds(120)

    private let queue = DispatchQueue(label: "sound-engine", qos: .userInitiated)
    private let status = OSAllocatedUnfairLock(initialState: Status.stopped)

    // Only on `queue`.
    private var engine: AVAudioEngine?
    private var voices: [Voice] = []
    private var buffers: [SoundCue: AVAudioPCMBuffer] = [:]
    private var nextVoice = 0
    private var volume: Float = 0
    private var configObserver: NSObjectProtocol?

    // MARK: - Any thread, never blocks

    /// Loads everything and starts the engine. Call once.
    func launch(voiceCount: Int, volume: Float) {
        setStatus(.starting)
        queue.async {
            self.volume = volume
            self.prepare(voiceCount: voiceCount)
            self.start()
        }
    }

    /// Starts the engine again if something stopped it (interruption, route change, background).
    func restart() {
        status.withLock { if $0 == .stopped { $0 = .starting } }
        queue.async { self.start() }
    }

    func setVolume(_ value: Float) {
        queue.async {
            self.volume = value
            self.engine?.mainMixerNode.outputVolume = value
        }
    }

    /// Drops the cue unless audio is running. A stopped engine is asked to come back for the next cue.
    func play(_ cue: SoundCue, pitch: Float, gain: Float) {
        switch status.withLock({ $0 }) {
        case .starting:
            return
        case .stopped:
            restart()
        case .running:
            let requested = ContinuousClock.now
            queue.async {
                guard requested.duration(to: ContinuousClock.now) < Self.maxLateness else { return }
                self.playNow(cue, pitch: pitch, gain: gain)
            }
        }
    }

    private func setStatus(_ value: Status) {
        status.withLock { $0 = value }
    }

    // MARK: - On `queue`

    private func prepare(voiceCount: Int) {
        let loadMark = FlowTiming.begin(.audioLoad)
        for cue in SoundCue.allCases {
            if let buffer = Self.load(cue) { buffers[cue] = buffer }
        }
        FlowTiming.end(loadMark)

        let graphMark = FlowTiming.begin(.audioGraph)
        defer { FlowTiming.end(graphMark) }
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        guard let format = buffers.values.first?.format else { return }
        let engine = AVAudioEngine()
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
        self.engine = engine
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            self?.restart()
        }
    }

    private func start() {
        guard let engine, !voices.isEmpty else { return setStatus(.stopped) }
        if engine.isRunning { return setStatus(.running) }
        setStatus(.starting)
        let mark = FlowTiming.begin(.audioStart)
        defer { FlowTiming.end(mark) }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try engine.start()
        } catch {
            return setStatus(.stopped)
        }
        setStatus(engine.isRunning ? .running : .stopped)
    }

    private func playNow(_ cue: SoundCue, pitch: Float, gain: Float) {
        guard let engine, let buffer = buffers[cue], !voices.isEmpty else { return }
        // Stopped without a notification we handle (interruption began): drop the cue, try to come back.
        guard engine.isRunning else { return start() }
        let voice = voices[nextVoice]
        nextVoice = (nextVoice + 1) % voices.count
        voice.player.stop()
        voice.speed.rate = min(max(pitch, 0.5), 2)
        voice.player.volume = gain
        voice.player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        voice.player.play()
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
