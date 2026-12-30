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
    var isReady = false {
        didSet {
            if isReady, !oldValue { showTestLook() }
        }
    }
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

    /// The fingers' middle is now at `p`.
    fileprivate func move(_ step: BoardLookFingers.Step, at p: CGPoint, size: CGSize, framing: GardenSeat.Framing) {
        motion.swing(from: .zero, to: step.swipe, size: size, framing: framing)
        motion.drag(from: p, to: p, spread: step.spread, twist: step.twist, size: size, framing: framing)
        publish()
    }

    fileprivate func release(flick: CGPoint, size: CGSize, framing: GardenSeat.Framing, reduceMotion: Bool) {
        motion.release(flick: flick, size: size, framing: framing, reduceMotion: reduceMotion)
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

    /// XCUITest has no swipe with two fingers: `-uiTestLook "x z zoom turn lean"` starts from there.
    private func showTestLook() {
        guard let text = UserDefaults.standard.string(forKey: "uiTestLook") else { return }
        let parts = text.split(separator: " ").compactMap { Double($0) }
        guard parts.count == 5 else { return }
        motion.grab()
        motion.set(BoardLook(x: parts[0], z: parts[1], zoom: parts[2], turn: parts[3], lean: parts[4]))
        publish()
    }

    /// For UI tests.
    var spoken: String {
        String(format: "%.4f %.4f %.4f %.4f %.4f", look.x, look.z, look.zoom, look.turn, look.lean)
    }
}

// MARK: - Fingers

/// Two fingers move the view: a swipe turns and tilts it, a pinch zooms, a twist turns. One finger only plays.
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
    weak var control: BoardLookControl?
    /// The board fills the window, so the window's points are the board's.
    var size = CGSize.zero
    var framing = GardenSeat.Framing.match
    var reduceMotion = false

    /// The first two only.
    private var fingers: [UITouch] = []
    private var intent = BoardLookFingers()
    private var last = Pair()
    private var trail: [(at: CGPoint, time: TimeInterval)] = []
    private var holds = false

    private struct Pair {
        var middle = CGPoint.zero
        var distance = 0.0
        var angle = 0.0
    }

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
            if fingers.count < 2, !holds { fingers.append(touch) } else { ignore(touch, for: event) }
        }
        guard fingers.count == 2, !holds else { return }
        holds = true
        last = measure()
        control?.fingersMoved = true
        control?.grab()
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard holds else { return }
        let now = measure()
        // Fingers close together say nothing about size or angle.
        let apart = last.distance > 20 && now.distance > 20
        let step = intent.take(.init(swipe: CGPoint(x: now.middle.x - last.middle.x, y: now.middle.y - last.middle.y),
                                     spread: apart ? now.distance / last.distance : 1,
                                     twist: apart ? (now.angle - last.angle).remainder(dividingBy: 2 * .pi) : 0))
        control?.move(step, at: now.middle, size: size, framing: framing)
        last = now
        if intent.swipes {
            trail.append((now.middle, event.timestamp))
            trail.removeAll { event.timestamp - $0.time > 0.08 }
        }
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        lift(flick: speed(at: event.timestamp), to: .ended)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        lift(flick: .zero, to: .cancelled)
    }

    /// Also called when the recognizer is switched off under the fingers.
    override func reset() {
        super.reset()
        if holds { letGo(flick: .zero) }
        fingers = []
        trail = []
        intent = BoardLookFingers()
    }

    /// The movement ends with the first finger that leaves.
    private func lift(flick: CGPoint, to end: UIGestureRecognizer.State) {
        guard holds else {
            state = .failed
            return
        }
        letGo(flick: flick)
        state = end
    }

    private func letGo(flick: CGPoint) {
        holds = false
        control?.release(flick: flick, size: size, framing: framing, reduceMotion: reduceMotion)
    }

    private func measure() -> Pair {
        guard fingers.count == 2 else { return last }
        let a = fingers[0].location(in: nil), b = fingers[1].location(in: nil)
        return Pair(middle: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), distance: hypot(a.x - b.x, a.y - b.y),
                    angle: atan2(b.y - a.y, b.x - a.x))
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
