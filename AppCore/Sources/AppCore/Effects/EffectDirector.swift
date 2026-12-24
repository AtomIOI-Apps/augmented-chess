import ChessCore
import Foundation

/// What the director needs from the 3D board. Everything is seen from the viewer's seat.
@MainActor
public protocol EffectHost: AnyObject {
    /// The board now: pieces where they stand, facts of the newest projection.
    func effectStage() -> EffectStage?
    func effectCamera() -> (eye: SIMD3<Float>, pitch: Float)
    /// Squares (x, z) with a move marker.
    func effectMarkers() -> [SIMD2<Float>]
    func show(_ canvas: EffectCanvas, mood: EffectMood)
    func pose(_ pieces: [EffectPiece], open: Set<Square>)
    /// Puts pieces back the way the board shows them.
    func restore(_ pieces: Set<PieceID>)
    /// Starts or stops the calls to `tick`.
    func runClock(_ on: Bool)
}

/// Decides when clips start and end. It never blocks a tap, and it gives every piece back: when a clip
/// ends, on a tap, on the next move, and by a timer if the frames stop coming.
@MainActor
public final class EffectDirector {
    private weak var host: (any EffectHost)?
    private var tracker = EffectTracker()
    private var timeline: EffectTimeline
    private var clock: Double = 0
    private var sequence: Int?
    /// Cues for steps that have not landed, for pieces the board has yet to add, and for finished drafts.
    private var waiting: [EffectCue] = []
    private var late: [EffectCue] = []
    private var picks: [EffectCue] = []
    private var posed: Set<PieceID> = []
    private var landsAt: Double = 0
    private var moving = false
    private var watchdog: Task<Void, Never>?
    /// The draft panel still covers the board.
    var held = false
    /// Shows one exact moment instead of the match.
    public var frozen: EffectFreeze?

    public init(host: any EffectHost, calm: Bool = false, reduceMotion: Bool = false,
                cards: [AugmentID: CardEffects] = EffectRegistry.cards) {
        self.host = host
        timeline = EffectTimeline(calm: calm, reduceMotion: reduceMotion, cards: cards)
    }

    // MARK: Policy

    /// The one place that decides which cues play and how. Every new cue passes here once.
    /// Still to come here: the Full / Calm setting, low power and heat, and full-length first use with
    /// shorter repeats. Until then every cue plays in full.
    private func admit(_ cues: [EffectCue]) -> [EffectCue] {
        cues.filter { timeline.clip(for: $0) != nil }
    }

    public var isRunning: Bool { timeline.isRunning }

    // MARK: The board's calls, in the order of a move

    /// A new snapshot, before the board touches its pieces.
    public func update(match: UUID, batch: MoveAnimationBatch, projection: MatchProjection, held: Bool) {
        // An open draft holds everything back, whatever the panel does.
        self.held = held || projection.draft != nil
        if batch.sequence != sequence {
            sequence = batch.sequence
            end()
        }
        switch tracker.update(match: match, batch: batch, projection: projection) {
        case .none: break
        case .adopt: end()
        case .play(let cues): if frozen == nil { play(cues) }
        }
    }

    func play(_ cues: [EffectCue]) {
        let known = admit(cues)
        waiting = known.filter { $0.step != nil }
        picks = known.filter { $0.step == nil }
    }

    /// A clip will bring this new piece in, so the board must not drop it.
    public func claims(_ piece: PieceID) -> Bool { (waiting + late + picks).contains { $0.piece == piece } }

    /// Before a step moves: if a clip carries the piece, it starts now and the answer is when it lands.
    public func carry(step: Int) -> Float? {
        guard !timeline.reduceMotion, let stage = host?.effectStage() else { return nil }
        let carriers = waiting.filter { $0.step == step && timeline.clip(for: $0)?.lands != nil }
        guard let first = carriers.first, let lands = timeline.clip(for: first)?.lands else { return nil }
        // Two cards on one move land together. The newest run poses the piece, so the first card goes last.
        for cue in carriers.reversed() {
            begin(cue, stage, at: clock + Double(lands - (timeline.clip(for: cue)?.lands ?? lands)))
        }
        waiting.removeAll { carriers.contains($0) }
        landsAt = clock + Double(lands)
        drawFrame()
        return lands
    }

    /// The piece of this step touched down.
    public func landed(step: Int) {
        landsAt = 0
        let due = waiting.filter { $0.step == step }
        guard !due.isEmpty, let stage = host?.effectStage() else { return }
        waiting.removeAll { $0.step == step }
        for cue in due {
            if cue.piece != nil, stage.index(cue.piece) == nil {
                late.append(cue)
            } else {
                // The board moved the piece itself: only the part after the landing is left.
                begin(cue, stage, at: clock, skip: timeline.clip(for: cue)?.lands ?? 0)
            }
        }
        drawFrame()
    }

    /// After every snapshot, and once more when a move has finished.
    public func settled(moving: Bool) {
        self.moving = moving
        if !moving {
            waiting.removeAll()
            if !held, let stage = host?.effectStage() {
                for cue in late where stage.index(cue.piece) != nil { begin(cue, stage, at: clock) }
                late.removeAll()
                var at = clock
                for cue in picks {
                    begin(cue, stage, at: at)
                    at += timeline.reduceMotion ? 0.5 : Double(timeline.clip(for: cue)?.length ?? 0)
                }
                picks.removeAll()
            }
        }
        drawFrame()
    }

    // MARK: Ending

    /// A tap: the looks jump to their end. A piece still in the air lands first.
    public func skip() {
        guard timeline.isRunning, clock >= landsAt else { return }
        _ = timeline.finish()
        drawFrame()
    }

    /// The board stops: nothing is drawn, every piece is given back.
    public func clear() {
        end()
        moving = false
        host?.show(EffectCanvas(), mood: EffectMood())
        host?.runClock(false)
    }

    /// The app leaves the screen. What happens meanwhile is shown, not replayed.
    public func suspend() {
        tracker = EffectTracker()
        end()
        drawFrame()
    }

    private func end() {
        _ = timeline.finish()
        watchdog?.cancel()
        watchdog = nil
        waiting.removeAll()
        late.removeAll()
        picks.removeAll()
        landsAt = 0
        host?.restore(posed)
        posed.removeAll()
        host?.pose([], open: [])
    }

    private func begin(_ cue: EffectCue, _ stage: EffectStage, at start: Double, skip: Float = 0) {
        guard timeline.start(cue, stage: stage, at: start, skip: skip) else { return }
        let limit = max(0, timeline.end - clock) + 0.2
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.giveUp()
        }
    }

    private func giveUp() {
        guard timeline.isRunning else { return }
        _ = timeline.finish()
        drawFrame()
    }

    // MARK: Frames

    public func tick(_ seconds: Double) {
        clock += min(max(seconds, 0), 0.1)
        _ = timeline.prune(clock)
        drawFrame()
    }

    /// Draws the current moment once.
    public func drawFrame() {
        guard let host, var live = host.effectStage() else { return }
        let camera = host.effectCamera()
        var canvas = EffectCanvas(eye: camera.eye, pitch: camera.pitch, calm: timeline.calm,
                                  reduceMotion: timeline.reduceMotion, markers: host.effectMarkers())
        if let frozen {
            let stage = frozen.draw(on: &canvas, board: rested(live))
            let mood = canvas.takeMood()
            host.pose(stage.pieces, open: stage.openSquares)
            host.show(canvas, mood: mood)
            host.runClock(true)
            return
        }
        // A picked card shows nothing before its own clip.
        for cue in picks { live.facts.cards[cue.owner]?.remove(cue.card) }
        timeline.drawOwned(on: &canvas, live: live, clock: Float(clock.truncatingRemainder(dividingBy: 600)))
        _ = canvas.takeMood()
        let frame = timeline.draw(on: &canvas, at: clock)

        var known: Set<PieceID> = []
        var pieces = frame.pieces.reversed().filter { known.insert($0.id).inserted }
        for cue in picks {
            guard let i = live.index(cue.piece), known.insert(live.pieces[i].id).inserted else { continue }
            var hidden = live.pieces[i]
            hidden.show = false
            pieces.append(hidden)
        }
        host.restore(posed.subtracting(known))
        host.pose(pieces, open: frame.openSquares)
        posed = known
        host.show(canvas, mood: frame.mood)
        host.runClock(moving || timeline.isRunning || timeline.isAnimated(live.facts))
    }

    /// The same pieces on the centres of their squares: a frozen moment is posed again every frame.
    private func rested(_ stage: EffectStage) -> EffectStage {
        guard let frozenRest else {
            self.frozenRest = (frozen, stage)
            return stage
        }
        if frozenRest.0 != frozen || Set(frozenRest.1.pieces.map(\.id)) != Set(stage.pieces.map(\.id)) {
            self.frozenRest = (frozen, stage)
            return stage
        }
        return frozenRest.1
    }
    private var frozenRest: (EffectFreeze?, EffectStage)?
}
