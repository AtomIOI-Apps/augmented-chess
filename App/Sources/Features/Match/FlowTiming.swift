import AppCore
import QuartzCore
import SwiftUI
import os

/// What the match entry path spends its time on (see `FlowTiming`).
enum FlowPhase: String, Sendable {
    // Launch: main-actor inits, then the audio queue and the haptic server.
    case soundInit, hapticInit, audioLoad, audioGraph, audioStart, hapticStart
    // Piece templates (async).
    case preload
    // Board: `sceneInit` counts every BoardScene created; the rest nest inside `build`.
    case sceneInit, build, material, lights, frame, squares, labels
    // First sync: `spawn` nests inside `sync`; `clone` and `tint` are per-piece sums inside `spawn`.
    case sync, spawn, clone, tint
    // Garden flight: `gardenResolve` nests inside `gardenPaint`; all three add up over all frames.
    case gardenBoard, gardenPaint, gardenResolve, matchInit
}

/// Measures tap → playable (intro cover lifted) inside the app, so UI tests can check the
/// Phase 6 budget without XCUITest polling overhead. Does nothing without `-flowTiming`.
///
/// The report is "<total> appear=<ms> ready=<ms> <phases>": cover on screen, board ready, total = cover
/// lifted, then the `PhaseTimeline` entries (launch work shows up with a negative start).
/// After a garden flight, `card=<ms> gap=<ms> frames=<n>` follow `ready`: tap to card, and the worst
/// gap between frames while the camera moved.
enum FlowTiming {
    static let enabled = ProcessInfo.processInfo.arguments.contains("-flowTiming")
    private static let timeline = OSAllocatedUnfairLock(initialState: PhaseTimeline())

    @MainActor private static var tappedAt: ContinuousClock.Instant?
    @MainActor private static var appearMs: Int?
    @MainActor private static var readyMs: Int?
    @MainActor private static var hasReported = false
    @MainActor private static var flightReport: String?
    @MainActor private static var frameMeter: FlightFrameMeter?
    @MainActor private(set) static var lastReport: String?

    // MARK: - Tap → playable

    @MainActor static func markTap() {
        guard enabled else { return }
        // The first report keeps the launch phases; later ones start clean.
        if hasReported { timeline.withLock { $0.removeFinished() } }
        tappedAt = ContinuousClock.now
        appearMs = nil
        readyMs = nil
        flightReport = nil
        frameMeter?.stop()
        frameMeter = nil
    }

    /// The camera starts moving (right after `markTap`).
    @MainActor static func markFlight() {
        guard enabled else { return }
        let meter = FlightFrameMeter()
        meter.start()
        frameMeter = meter
    }

    /// The flight is over and the card comes in.
    @MainActor static func markCard() {
        guard let meter = frameMeter, let card = sinceTap() else { return }
        meter.stop()
        frameMeter = nil
        flightReport = "card=\(card) gap=\(Int((meter.worst * 1000).rounded())) frames=\(meter.frames)"
    }

    @MainActor static func markAppear() { if appearMs == nil { appearMs = sinceTap() } }
    @MainActor static func markBoardReady() { if readyMs == nil { readyMs = sinceTap() } }

    @MainActor static func markPlayable() {
        guard let tap = tappedAt else { return }
        noteStall()
        let now = ContinuousClock.now
        let phases = timeline.withLock { $0.report(tap: tap, now: now) }
        let total = PhaseTimeline.ms(tap.duration(to: now))
        let flight = flightReport.map { "\($0) " } ?? ""
        lastReport = "\(total) appear=\(appearMs ?? -1) ready=\(readyMs ?? -1) \(flight)\(phases)"
        tappedAt = nil
        hasReported = true
    }

    @MainActor private static func sinceTap() -> Int? {
        tappedAt.map { PhaseTimeline.ms($0.duration(to: ContinuousClock.now)) }
    }

    // MARK: - Phases (any thread)

    /// Times a synchronous call. Repeated calls add up.
    static func measure<T>(_ phase: FlowPhase, _ body: () throws -> T) rethrows -> T {
        let start = now()
        defer { add(phase, since: start) }
        return try body()
    }

    /// Start point for `add`, for code that doesn't fit in a `measure` closure. nil when timing is off.
    static func now() -> ContinuousClock.Instant? {
        enabled ? ContinuousClock.now : nil
    }

    static func add(_ phase: FlowPhase, since start: ContinuousClock.Instant?) {
        guard let start else { return }
        let end = ContinuousClock.now
        timeline.withLock { $0.add(phase.rawValue, from: start, to: end) }
    }

    /// Opens a phase that suspends or runs off the main actor.
    static func begin(_ phase: FlowPhase) -> PhaseTimeline.Token? {
        guard enabled else { return nil }
        let start = ContinuousClock.now
        return timeline.withLock { $0.begin(phase.rawValue, at: start) }
    }

    static func end(_ token: PhaseTimeline.Token?) {
        guard let token else { return }
        let end = ContinuousClock.now
        timeline.withLock { $0.end(token, at: end) }
    }

    // MARK: - Main-actor stalls

    /// When the heartbeat should next get the main actor. Later than that = something blocked it.
    @MainActor private static var heartbeatDue: ContinuousClock.Instant?

    /// Beats every 25 ms on the main actor and records the gaps, which also catches work no phase covers.
    @MainActor static func startMonitoring() {
        guard enabled, heartbeatDue == nil else { return }
        heartbeatDue = ContinuousClock.now
        Task { @MainActor in
            while !Task.isCancelled {
                noteStall()
                let due = ContinuousClock.now.advanced(by: .milliseconds(25))
                heartbeatDue = due
                try? await Task.sleep(until: due, tolerance: .zero, clock: .continuous)
            }
        }
    }

    @MainActor private static func noteStall() {
        let now = ContinuousClock.now
        guard let due = heartbeatDue, due.duration(to: now) > .milliseconds(60) else { return }
        timeline.withLock { $0.addStall(from: due, to: now) }
        heartbeatDue = now
    }
}

/// Counts display frames on the main thread and remembers the longest wait between two of them.
@MainActor
private final class FlightFrameMeter: NSObject {
    private(set) var worst: CFTimeInterval = 0
    private(set) var frames = 0
    private var last: CFTimeInterval = 0
    private var link: CADisplayLink?

    func start() {
        last = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Also counts a wait that is still going on.
    func stop() {
        guard link != nil else { return }
        noteGap()
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        noteGap()
        frames += 1
    }

    private func noteGap() {
        let now = CACurrentMediaTime()
        worst = max(worst, now - last)
        last = now
    }
}

/// `-flowTiming` only: carries the report to the UI tests ("pending" until measured) without taking HUD space.
struct FlowTimingProbe: View {
    let report: String?

    var body: some View {
        Text(verbatim: "·")
            .font(.system(size: 1))
            .opacity(0.01)
            .accessibilityLabel(Text(verbatim: report ?? "pending"))
            .accessibilityIdentifier("flowTapToPlayableMs")
    }
}
