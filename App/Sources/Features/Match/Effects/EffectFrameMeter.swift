import Foundation
import QuartzCore
import os

/// `-fxReport` only: the long waits between two frames of a clip, and what the app did meanwhile.
///
/// "own.x:use@0.23/at0.95/main0.01/beat0.02/engine0.23/draw0.004" reads: 0.23 s without a frame, 0.95 s into the
/// clip; the main thread worked for 0.01 s of it, a timer on another thread waited 0.02 s at most, RealityKit
/// says 0.23 s have passed, and drawing took 4 ms.
@MainActor
final class EffectFrameMeter {
    /// Main-thread work by name. `mesh` and `figure` are parts of `draw`.
    enum Work: String, CaseIterable { case draw, mesh, figure, board, bot }

    private struct Gap {
        let length: Double, text: String
    }

    private var last: CFTimeInterval?
    private var since: [String: CFTimeInterval] = [:]
    private var frames: [String: Int] = [:]
    private var gaps: [String: [Gap]] = [:]
    private var work: [Work: Double] = [:]
    private var busy = 0.0
    private var woke: CFTimeInterval?
    private var searching = false
    private let beat = OSAllocatedUnfairLock(initialState: Beat())
    private var timer: (any DispatchSourceTimer)?
    private var observer: CFRunLoopObserver?

    private struct Beat {
        var last = CACurrentMediaTime(), worst = 0.0
        mutating func note() {
            let now = CACurrentMediaTime()
            (worst, last) = (max(worst, now - last), now)
        }
        mutating func take() -> Double {
            worst = max(worst, CACurrentMediaTime() - last)
            defer { worst = 0 }
            return worst
        }
    }

    init() {
        timer = Self.startBeat(beat)
        let activities: CFRunLoopActivity = [.afterWaiting, .beforeWaiting]
        observer = CFRunLoopObserverCreateWithHandler(nil, activities.rawValue, true, 0) { [weak self] _, activity in
            MainActor.assumeIsolated { self?.mainThread(wakes: activity == .afterWaiting) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private nonisolated static func startBeat(_ beat: OSAllocatedUnfairLock<Beat>) -> any DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
        timer.schedule(deadline: .now(), repeating: .milliseconds(8), leeway: .milliseconds(1))
        timer.setEventHandler { beat.withLock { $0.note() } }
        timer.resume()
        return timer
    }

    private func mainThread(wakes: Bool) {
        let now = CACurrentMediaTime()
        if !wakes, let woke { busy += now - woke }
        woke = wakes ? now : nil
    }

    func measure<T>(_ kind: Work, _ body: () -> T) -> T {
        let start = CACurrentMediaTime()
        defer { work[kind, default: 0] += CACurrentMediaTime() - start }
        return body()
    }

    /// The bot thinks on another thread but takes a core from the renderer.
    func search(_ on: Bool) {
        searching = on
        if on { work[.bot, default: 0] += 0.001 }
    }

    /// A new frame begins, `delta` after the last one by RealityKit's clock.
    func frame(_ delta: Double, clips: [String]) {
        let now = CACurrentMediaTime()
        // The part of this turn of the run loop that is already over belongs to the wait.
        if let woke { busy += now - woke }
        if woke != nil { woke = now }
        let beat = beat.withLock { $0.take() }
        if let last {
            for clip in clips {
                guard let start = since[clip] else { continue }
                frames[clip, default: 0] += 1
                note(clip, now - last, at: last - start, beat: beat, delta: delta)
            }
        }
        for clip in clips where since[clip] == nil { since[clip] = now }
        last = now
        busy = 0
        work = searching ? [.bot: 0.001] : [:]
    }

    /// Keeps the longest wait and up to five more above 50 ms.
    private func note(_ clip: String, _ length: Double, at start: Double, beat: Double, delta: Double) {
        var kept = gaps[clip] ?? []
        guard kept.isEmpty || length > 0.05 || length > kept[0].length else { return }
        let parts = Work.allCases.compactMap { kind in work[kind].map { String(format: "/%@%.3f", kind.rawValue, $0) } }
        kept.append(Gap(length: length, text: String(format: "%.3f/at%.2f/main%.3f/beat%.3f/engine%.3f", length, start, busy, beat, delta)
                        + parts.joined()))
        kept.sort { $0.length > $1.length }
        while kept.count > 1, kept.count > 6 || kept[kept.count - 1].length <= 0.05 { kept.removeLast() }
        gaps[clip] = kept
    }

    /// The clip is over: its line for the report.
    func finish(_ clip: String) -> String {
        defer { (since[clip], frames[clip], gaps[clip]) = (nil, nil, nil) }
        return "\(clip)@" + (gaps[clip] ?? []).map(\.text).joined(separator: "+") + "/frames\(frames[clip] ?? 0)"
    }

    /// No clock runs between two clips: that wait is none.
    func rest() { last = nil }

    func reset() { (since, frames, gaps, last) = ([:], [:], [:], nil) }
}
