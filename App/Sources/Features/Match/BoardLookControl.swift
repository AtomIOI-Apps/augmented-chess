import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import Observation
import AppCore
import ChessCore

/// Moves the look of a 3D board: fingers and frames go in, the board's camera and the garden around
/// it follow. The rules of the movement are in `BoardLookMotion` (AppCore).
@MainActor
@Observable
final class BoardLookControl {
    private(set) var look = BoardLook.rest
    /// Changes only when the camera leaves the seat or is back.
    private(set) var isAway = false
    /// The garden around the board stands; before that the camera stays at the seat.
    var isReady = false
    /// The fingers on the glass, or the last ones, have moved the view.
    @ObservationIgnored fileprivate(set) var fingersMoved = false
    @ObservationIgnored var onMove: ((BoardLook) -> Void)?

    @ObservationIgnored private var motion = BoardLookMotion()
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastFrame: CFTimeInterval = 0
    @ObservationIgnored private var staysAway = false

    fileprivate func grab() {
        motion.grab()
        publish()
    }

    fileprivate func swing(from a: CGPoint, to b: CGPoint, size: CGSize, framing: GardenSeat.Framing) {
        motion.swing(from: a, to: b, size: size, framing: framing)
        publish()
    }

    fileprivate func drag(from a: CGPoint, to b: CGPoint, spread: Double, twist: Double, size: CGSize, framing: GardenSeat.Framing) {
        motion.drag(from: a, to: b, spread: spread, twist: twist, size: size, framing: framing)
        publish()
    }

    fileprivate func release(at p: CGPoint, flick: CGPoint, swings: Bool, size: CGSize, framing: GardenSeat.Framing, reduceMotion: Bool) {
        motion.release(at: p, flick: flick, swings: swings, size: size, framing: framing, reduceMotion: reduceMotion)
        publish()
    }

    /// Back to the seat. With `staysAway` the view still counts as moved once it is there, so that the
    /// close-up of the losing king does not start late.
    func goHome(reduceMotion: Bool, staysAway: Bool = false) {
        self.staysAway = staysAway && isAway || self.staysAway
        motion.goHome(reduceMotion: reduceMotion)
        publish()
    }

    /// At the seat at once.
    func reset() {
        staysAway = false
        motion.goHome(reduceMotion: true)
        publish()
    }

    private func publish() {
        if look != motion.look {
            look = motion.look
            onMove?(look)
        }
        let away = !look.isRest || staysAway
        if isAway != away { isAway = away }
        motion.isMoving ? start() : stop()
    }

    private func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: FrameTarget { [weak self] in self?.frame($0) }, selector: #selector(FrameTarget.frame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        lastFrame = CACurrentMediaTime()
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }

    private func frame(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        motion.step(now - lastFrame)
        lastFrame = max(lastFrame, now)
        publish()
    }

    /// A display link holds its target; this one does not hold the control.
    private final class FrameTarget: NSObject {
        private let onFrame: @MainActor (CADisplayLink) -> Void

        init(_ onFrame: @escaping @MainActor (CADisplayLink) -> Void) {
            self.onFrame = onFrame
        }

        @MainActor @objc func frame(_ link: CADisplayLink) { onFrame(link) }
    }

    /// For UI tests.
    var spoken: String {
        String(format: "%.4f %.4f %.4f %.4f %.4f", look.x, look.z, look.zoom, look.turn, look.lean)
    }
}

// MARK: - Fingers

/// One finger turns and tilts the view; two zoom, move and twist it. Lifting or adding a finger never makes the view jump.
struct BoardLookGesture: UIGestureRecognizerRepresentable {
    let control: BoardLookControl?
    let size: CGSize
    let framing: GardenSeat.Framing
    let reduceMotion: Bool
    let isOn: Bool

    func makeUIGestureRecognizer(context: Context) -> BoardLookRecognizer { BoardLookRecognizer() }

    func updateUIGestureRecognizer(_ recognizer: BoardLookRecognizer, context: Context) {
        recognizer.control = control
        recognizer.size = size
        recognizer.framing = framing
        recognizer.reduceMotion = reduceMotion
        if recognizer.isEnabled != isOn { recognizer.isEnabled = isOn }
    }
}

final class BoardLookRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    /// A finger that moves less than this is tapping.
    private static let slack = 9.0

    weak var control: BoardLookControl?
    /// The board fills the window, so the window's points are the board's.
    var size = CGSize.zero
    var framing = GardenSeat.Framing.match
    var reduceMotion = false

    /// The first two only.
    private var fingers: [UITouch] = []
    private var start = CGPoint.zero
    private var last: (middle: CGPoint, distance: Double, angle: Double) = (.zero, 0, 0)
    private var trail: [(at: CGPoint, time: TimeInterval)] = []
    private var holds = false

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        delegate = self
    }

    /// The tap on a square is another recognizer's; it asks `fingersMoved`.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if fingers.isEmpty { control?.fingersMoved = false }
        for touch in touches {
            if fingers.count < 2 { fingers.append(touch) } else { ignore(touch, for: event) }
        }
        if !holds, fingers.count == 1 { start = fingers[0].location(in: nil) }
        rebase()
        if !holds, fingers.count == 2 { take() }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        let now = measure()
        if !holds {
            guard hypot(now.middle.x - start.x, now.middle.y - start.y) > Self.slack else { return }
            // From here, so the board does not jump the first few points.
            rebase()
            return take()
        }
        if fingers.count == 1 {
            control?.swing(from: last.middle, to: now.middle, size: size, framing: framing)
        } else {
            // Fingers close together say nothing about size or angle.
            let apart = last.distance > 20 && now.distance > 20
            control?.drag(from: last.middle, to: now.middle, spread: apart ? now.distance / last.distance : 1,
                          twist: apart ? (now.angle - last.angle).remainder(dividingBy: 2 * .pi) : 0,
                          size: size, framing: framing)
        }
        last = now
        note(now.middle, event.timestamp)
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        lift(touches, at: event.timestamp, flicks: true)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        lift(touches, at: event.timestamp, flicks: false)
    }

    /// Also called when the recognizer is switched off under the fingers.
    override func reset() {
        super.reset()
        if holds { control?.release(at: last.middle, flick: .zero, swings: true, size: size, framing: framing, reduceMotion: reduceMotion) }
        holds = false
        fingers = []
        trail = []
    }

    private func take() {
        holds = true
        control?.fingersMoved = true
        control?.grab()
        state = .began
    }

    private func lift(_ touches: Set<UITouch>, at time: TimeInterval, flicks: Bool) {
        let speed = flicks ? self.speed(at: time) : .zero
        let swings = fingers.count == 1
        fingers.removeAll { touches.contains($0) }
        guard fingers.isEmpty else { return rebase() }
        guard holds else {
            state = .failed
            return
        }
        holds = false
        control?.release(at: last.middle, flick: speed, swings: swings, size: size, framing: framing, reduceMotion: reduceMotion)
        state = flicks ? .ended : .cancelled
    }

    private func rebase() {
        last = measure()
        trail = []
    }

    private func measure() -> (middle: CGPoint, distance: Double, angle: Double) {
        let points = fingers.map { $0.location(in: nil) }
        guard let a = points.first else { return last }
        guard points.count > 1 else { return (a, 0, 0) }
        let b = points[1]
        return (CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), hypot(a.x - b.x, a.y - b.y),
                atan2(b.y - a.y, b.x - a.x))
    }

    private func note(_ at: CGPoint, _ time: TimeInterval) {
        trail.append((at, time))
        trail.removeAll { time - $0.time > 0.08 }
    }

    /// Over the last moments before the fingers left; none if they had stopped.
    private func speed(at time: TimeInterval) -> CGPoint {
        let recent = trail.filter { time - $0.time <= 0.08 }
        guard let first = recent.first, let end = recent.last, end.time - first.time > 0.012 else { return .zero }
        let span = end.time - first.time
        return CGPoint(x: (end.at.x - first.at.x) / span, y: (end.at.y - first.at.y) / span)
    }
}

// MARK: - On screen

/// Brings the camera back to the seat; there only while it is away.
struct LookHomeButton: View {
    let look: BoardLookControl
    var hidden = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if look.isAway, !hidden {
                GlassIconButton(systemImage: "arrow.down.right.and.arrow.up.left", tint: Palette.sage700, size: 46) {
                    look.goHome(reduceMotion: reduceMotion)
                }
                .accessibilityLabel("Back to my seat")
                .accessibilityIdentifier("boardLookHome")
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .animation(.easeOut(duration: 0.18), value: look.isAway)
    }
}

/// When a match takes the camera back to the seat by itself.
struct LookResets: ViewModifier {
    let look: BoardLookControl
    let match: UUID
    let viewer: PlayerColor
    let finished: Bool
    let reviewing: Bool
    let flat: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onChange(of: match) { _, _ in look.reset() }
            .onChange(of: flat) { _, _ in look.reset() }
            // The review has another seat, and what it leaves behind is the match's own view.
            .onChange(of: reviewing) { _, _ in look.reset() }
            // Pass and play: the other player gets the whole board.
            .onChange(of: viewer) { _, _ in look.goHome(reduceMotion: reduceMotion) }
            .onChange(of: finished) { _, over in
                if over { look.goHome(reduceMotion: reduceMotion, staysAway: true) }
            }
    }
}
