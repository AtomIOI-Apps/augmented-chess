import CoreHaptics
import SwiftUI
import UIKit
import AppCore

/// Core Haptics patterns with weight (Phase 7c). Falls back to UIKit impact generators on
/// hardware without Core Haptics and until the engine runs: it starts asynchronously when the app
/// becomes active, never inside `play`. `enabled` mirrors Settings → Haptics.
@MainActor
final class HapticBoard {
    var enabled = true {
        didSet { if enabled, !oldValue { startEngine() } }
    }

    private var engine: CHHapticEngine?
    private var running = false
    private var starting = false
    /// Tells a late start completion apart from the current one.
    private var startGeneration = 0
    private var patterns: [HapticCue: CHHapticPattern] = [:]
    private var observers: [NSObjectProtocol] = []
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    private let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private let notice = UINotificationFeedbackGenerator()

    init() {
        let mark = FlowTiming.now()
        defer { FlowTiming.add(.hapticInit, since: mark) }
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics,
              let engine = try? CHHapticEngine() else { return }
        engine.playsHapticsOnly = true
        engine.isAutoShutdownEnabled = false
        engine.resetHandler = { [weak self] in
            DispatchQueue.main.async { self?.markStopped() }
        }
        engine.stoppedHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.markStopped() }
        }
        self.engine = engine
        observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor [weak self] in
                self?.engine?.stop(completionHandler: nil)
                self?.markStopped()
            }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor [weak self] in self?.startEngine() }
        })
    }

    // MARK: - Engine

    private func startEngine() {
        guard enabled, let engine, !running, !starting else { return }
        starting = true
        startGeneration &+= 1
        let generation = startGeneration
        let mark = FlowTiming.begin(.hapticStart)
        // Called on a Core Haptics thread.
        engine.start { @Sendable error in
            let started = error == nil
            FlowTiming.end(mark)
            Task { @MainActor [weak self] in self?.finishStart(generation, started: started) }
        }
    }

    private func finishStart(_ generation: Int, started: Bool) {
        guard generation == startGeneration else { return }
        starting = false
        running = started
    }

    private func markStopped() {
        startGeneration &+= 1
        starting = false
        running = false
    }

    // MARK: - Playing

    func play(_ cue: HapticCue) {
        guard enabled else { return }
        guard let engine else { return fallback(cue) }
        guard running else {
            startEngine()
            return fallback(cue)
        }
        do {
            let player = try engine.makePlayer(with: pattern(cue))
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            running = false
            fallback(cue)
        }
    }

    func schedule(_ cues: [TimedHaptic]) {
        for timed in cues {
            if timed.delay <= 0.005 {
                play(timed.cue)
                continue
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(timed.delay))
                self?.play(timed.cue)
            }
        }
    }

    // MARK: - Patterns

    private func pattern(_ cue: HapticCue) throws -> CHHapticPattern {
        if let cached = patterns[cue] { return cached }
        let built = try CHHapticPattern(events: Self.events(cue), parameters: [])
        patterns[cue] = built
        return built
    }

    private static func tap(_ intensity: Float, _ sharpness: Float, at time: TimeInterval = 0) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticTransient, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
        ], relativeTime: time)
    }

    private static func rumble(_ intensity: Float, _ sharpness: Float, at time: TimeInterval,
                               for duration: TimeInterval) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
        ], relativeTime: time, duration: duration)
    }

    static func events(_ cue: HapticCue) -> [CHHapticEvent] {
        switch cue {
        case .pickup:
            return [tap(0.4, 0.7)]
        case .land(let kind):
            return [tap(HapticCue.landIntensity(kind), 0.5)]
        case .capture:
            return [tap(1.0, 0.8), tap(0.7, 0.3, at: 0.035), rumble(0.5, 0.1, at: 0.035, for: 0.08)]
        case .shieldBlock:
            return [tap(0.8, 1.0), tap(0.35, 0.8, at: 0.09)]
        case .check:
            return [tap(0.75, 0.3), tap(0.5, 0.25, at: 0.11)]
        case .heartbeat:
            return [tap(0.4, 0.2), tap(0.28, 0.15, at: 0.11)]
        case .illegal:
            return [tap(0.45, 0.2), tap(0.45, 0.2, at: 0.06), tap(0.45, 0.2, at: 0.12)]
        case .snap:
            return [tap(0.75, 0.9)]
        case .win:
            return [rumble(0.6, 0.4, at: 0, for: 0.16), tap(1.0, 0.7, at: 0.2)]
        case .loss:
            return [rumble(0.55, 0.1, at: 0, for: 0.3)]
        }
    }

    private func fallback(_ cue: HapticCue) {
        switch cue {
        case .pickup, .heartbeat: light.impactOccurred(intensity: 0.6)
        case .land(let kind): medium.impactOccurred(intensity: CGFloat(HapticCue.landIntensity(kind)))
        case .capture: heavy.impactOccurred()
        case .shieldBlock, .snap: rigid.impactOccurred()
        case .check: rigid.impactOccurred(intensity: 0.7)
        case .illegal: notice.notificationOccurred(.warning)
        case .win: notice.notificationOccurred(.success)
        case .loss: notice.notificationOccurred(.error)
        }
    }
}

extension EnvironmentValues {
    /// The app's haptic player (nil in previews).
    @Entry var haptics: HapticBoard? = nil
}
