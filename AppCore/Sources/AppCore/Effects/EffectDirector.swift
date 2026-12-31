import ChessCore
import Foundation

/// What the director needs from the 3D board. Everything is seen from the viewer's seat.
@MainActor
public protocol EffectHost: AnyObject {
    /// The board now: pieces where they stand, facts of the newest projection.
    func effectStage() -> EffectStage?
    func effectCamera() -> (eye: SIMD3<Float>, pitch: Float)
    /// How far the camera has gone around the board.
    func effectTurn() -> Float
    /// Squares (x, z) with a move marker.
    func effectMarkers() -> [SIMD2<Float>]
    /// The board itself moves a piece without a move (a preview, a selection): looks on pieces have to follow.
    func effectPiecesMove() -> Bool
    /// Where the toppling King is right now: his foot and the way he is turned. Nil while he stands.
    func effectFall() -> EffectPlace?
    func show(_ canvas: EffectCanvas, mood: EffectMood)
    func pose(_ pieces: [EffectPiece], open: Set<Square>)
    /// Stone that stands higher or lower for this frame; every other square lies as usual.
    func raise(_ tiles: [Square: Float])
    /// Puts pieces back the way the board shows them.
    func restore(_ pieces: Set<PieceID>)
    /// Starts or stops the calls to `tick`.
    func runClock(_ on: Bool)
    /// A clip was cut short: the dusk and all else it did to the board ends now, frame or no frame.
    func endMood()
}

extension EffectHost {
    public func effectTurn() -> Float { 0 }
    public func effectPiecesMove() -> Bool { false }
    public func effectFall() -> EffectPlace? { nil }
    public func raise(_ tiles: [Square: Float]) {}
}

/// Decides when clips start and end. It never blocks a tap, and it gives every piece back: when a clip
/// ends, on a tap, on the next move, and by a timer if the frames stop coming.
@MainActor
public final class EffectDirector {
    private weak var host: (any EffectHost)?
    private var tracker = EffectTracker()
    private var timeline: EffectTimeline
    private var marks = CheckMarks()
    private var clock: Double = 0
    private var sequence: Int?
    /// Cues for steps that have not landed, for pieces the board has yet to add, and for finished drafts.
    private var waiting: [EffectCue] = []
    private var late: [EffectCue] = []
    private var picks: [EffectCue] = []
    /// Pieces of picks that this board does not play: they simply stand there.
    private var arrived: Set<PieceID> = []
    private var audience = EffectAudience()
    private var preview: StepEvent?
    private var posed: Set<PieceID> = []
    private var landsAt: Double = 0
    /// When the piece of the carried step may change its kind, counted like the answer of `carry`; nil: the board decides.
    public private(set) var promotes: Float?
    private var moving = false
    private var watchdog: Task<Void, Never>?
    /// The draft panel still covers the board.
    var held = false
    private let memory: EffectMemory
    /// What the setting, the battery, the phone's temperature and Reduce Motion allow now. A change
    /// during a clip counts from the next one.
    public var level: EffectLevel {
        didSet { if level != oldValue, applyLevel() { drawFrame() } }
    }
    /// Shows one exact moment instead of the match.
    public var frozen: EffectFreeze?
    /// Plays all of one card's moments in a loop instead of a match, always in full. The match's memory is left alone.
    public var loop: EffectLoopState? {
        didSet { if loop != oldValue { loopChanged(from: oldValue) } }
    }
    /// The loop went on to another part.
    public var loopWatcher: ((EffectMoment) -> Void)?
    private var loopParts: EffectLoop?
    private var loopClock: Double = 0
    private var loopMoment: EffectMoment?
    /// Every piece on its square, taken once per card: every frame starts from here, so nothing can drift.
    private var loopRest: EffectStage?
    /// For UI tests: the lasting looks and the clips that each frame draws.
    public var watcher: ((_ looks: [String], _ clips: [String]) -> Void)?

    public init(host: any EffectHost, level: EffectLevel = .full, reduceMotion: Bool = false,
                memory: EffectMemory = EffectMemory(), cards: [AugmentID: CardEffects] = EffectRegistry.cards) {
        self.host = host
        self.memory = memory
        self.level = reduceMotion ? .still : level
        timeline = EffectTimeline(calm: self.level == .calm, reduceMotion: self.level == .still, cards: cards)
    }

    // MARK: Policy

    /// The one place that decides which cues play and how. Every new cue passes here once.
    /// The first use of a card by each player plays in full, every later one as its echo. Picks and
    /// the rare moments (a broken shield, the sixth check) are always full.
    private func admit(_ all: [EffectCue]) -> [EffectCue] {
        var cues = all.filter { audience.plays($0, among: all) }
        for i in cues.indices where cues[i].isPick && cues[i].card == ShatteredBoardEffects.id {
            // One frame around the board for both: it must not stand there before the clip draws it.
            cues[i].isForBoth = all.contains { $0.isPick && $0.card == cues[i].card && !audience.plays($0, among: all) }
        }
        let uses = cues.filter { $0.moment == .use }.map { EffectMemory.Use(card: $0.card, owner: $0.owner) }
        let repeats = memory.repeats(in: uses)
        return cues.compactMap { cue in
            var short = cue
            short.moment = cue.moment.short
            if !cue.isJump, short.moment != cue.moment, repeats.contains(EffectMemory.Use(card: cue.card, owner: cue.owner)),
               timeline.clip(for: short) != nil { return short }
            return timeline.clip(for: cue) == nil ? nil : cue
        }
    }

    /// Never while a clip runs: a piece in the air keeps its way.
    @discardableResult
    private func applyLevel() -> Bool {
        let now = memory.isRough ? min(level, .calm) : level
        guard !timeline.isRunning, timeline.calm != (now == .calm) || timeline.reduceMotion != (now == .still) else { return false }
        (timeline.calm, timeline.reduceMotion) = (now == .calm, now == .still)
        return true
    }

    public var isRunning: Bool { timeline.isRunning }
    /// A clip runs or is about to. The next move would end it, so the bot waits (see MatchView).
    public var isBusy: Bool { frozen == nil && loop == nil && (timeline.isRunning || !waiting.isEmpty || !picks.isEmpty || marks.isGrowing(at: clock)) }

    // MARK: The board's calls, in the order of a move

    /// A new snapshot, before the board touches its pieces.
    /// `audience`: whose picks play here. `lasting` names the match across a rejoin. `preview` is Double Time's first move while it is only drawn.
    public func update(match: UUID, lasting: UUID? = nil, batch: MoveAnimationBatch, projection: MatchProjection, held: Bool,
                       preview: StepEvent? = nil, audience: EffectAudience = EffectAudience()) {
        guard loop == nil else { return }
        self.audience = audience
        // An open draft holds everything back, whatever the panel does.
        self.held = held || projection.draft != nil
        memory.enter(lasting ?? match)
        memory.note(projection.effects)
        let shown = self.preview
        self.preview = preview
        if batch.sequence != sequence {
            sequence = batch.sequence
            end()
        }
        applyLevel()
        if frozen == nil {
            marks.update(match: match, batch: batch, checks: projection.checks, outcome: projection.outcome?.reason, at: clock)
        } else {
            marks = CheckMarks()
        }
        switch tracker.update(match: match, batch: batch, projection: projection, shown: shown?.move) {
        case .none: if preview != shown { stopTime(for: preview) }
        case .adopt: end()
        case .play(let cues): if frozen == nil { play(cues) }
        }
    }

    /// The first move of a double turn was drawn, taken back or swapped for another.
    private func stopTime(for step: StepEvent?) {
        end()
        guard frozen == nil, let step, let stage = host?.effectStage() else { return }
        // Without a step number the clip leaves the piece to the board, which slides it over.
        var cue = EffectCue(DoubleTimeEffects.id, .use, owner: step.mover, piece: step.pieceID, from: step.move.from, to: step.landedOn)
        cue.first = EffectFirstStep(step)
        for cue in admit([cue]) { begin(cue, stage, at: clock) }
    }

    func play(_ cues: [EffectCue]) {
        let known = admit(cues)
        arrived = Set(cues.filter { !audience.plays($0, among: cues) }.compactMap(\.piece))
        waiting = known.filter { $0.step != nil }
        picks = known.filter { $0.step == nil }
    }

    /// A clip will bring this new piece in, or it comes without one: the board must not drop it.
    public func claims(_ piece: PieceID) -> Bool { arrived.contains(piece) || (waiting + late + picks).contains { $0.piece == piece } }

    /// The turntable shows both ways itself, so the board must not slide the pieces.
    public var turnsPieces: Bool { !held && !timeline.reduceMotion && picks.contains { $0.card == VanguardSwap.id && $0.from != nil } }

    /// Before a step moves: if a clip carries the piece, it starts now and the answer is when it lands.
    public func carry(step: Int) -> Float? {
        guard !timeline.reduceMotion, let stage = host?.effectStage() else { return nil }
        let carriers = waiting.filter { $0.step == step && timeline.clip(for: $0)?.lands != nil }
        guard let first = carriers.first, let lands = timeline.clip(for: first)?.lands else { return nil }
        // Two cards on one move land together. The newest run poses the piece, so the first card goes last.
        waiting.removeAll { carriers.contains($0) }
        for cue in carriers.reversed() {
            begin(cue, stage, at: clock + Double(lands - (timeline.clip(for: cue)?.lands ?? lands)))
        }
        promotes = carriers.lazy.compactMap { self.timeline.clip(for: $0)?.turns }.first
        landsAt = clock + Double(lands)
        drawFrame()
        return lands
    }

    /// The piece of this step touched down.
    public func landed(step: Int) {
        landsAt = 0
        let began = marks.landed(step: step, at: clock)
        let due = waiting.filter { $0.step == step }
        guard !due.isEmpty, let stage = host?.effectStage() else {
            if began { drawFrame() }
            return
        }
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
        guard loop == nil else { return drawFrame() }
        self.moving = moving
        if !moving {
            marks.settled(at: clock)
            waiting.removeAll()
            // Under a draft an ability is simply done; playing it later would take the pieces back again.
            if held { picks.removeAll { $0.from != nil } }
            if !held, let stage = host?.effectStage() {
                let due = late
                late.removeAll()
                for cue in due where stage.index(cue.piece) != nil { begin(cue, stage, at: clock) }
                var at = clock
                for cue in picks {
                    begin(cue, stage, at: at)
                    // Only picks queue; an ability is over before the next move.
                    guard cue.from == nil else { continue }
                    at += timeline.reduceMotion ? 0.5 : Double(timeline.clip(for: cue)?.length ?? 0)
                }
                picks.removeAll()
            }
        }
        drawFrame()
    }

    // MARK: Ending

    /// A tap: the looks jump to their end. A piece still in the air lands first, and a pick plays on:
    /// it comes just when the player reaches for the first piece, and it is in nobody's way.
    public func skip() {
        if marks.skip(at: clock) { drawFrame() }
        guard timeline.isRunning, !timeline.showsPick, clock >= landsAt else { return }
        _ = timeline.finish()
        host?.endMood()
        drawFrame()
    }

    /// The board stops: nothing is drawn, every piece is given back.
    public func clear() {
        giveLoopBack()
        end()
        marks = CheckMarks()
        moving = false
        host?.show(EffectCanvas(), mood: EffectMood())
        host?.runClock(false)
    }

    /// The app leaves the screen. What happens meanwhile is shown, not replayed.
    public func suspend() {
        // Whoever shows a loop pauses it.
        guard loop == nil else { return }
        tracker = EffectTracker()
        marks.standStill(at: clock)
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
        arrived.removeAll()
        landsAt = 0
        host?.restore(posed)
        posed.removeAll()
        host?.pose([], open: [])
        host?.raise([:])
        host?.endMood()
    }

    /// The facts without what still waits for its clip.
    private func unseen(_ facts: EffectFacts) -> EffectFacts {
        (waiting + late).reduce(into: facts) { timeline.before($1)?(&$0, $1) }
    }

    private func begin(_ cue: EffectCue, _ stage: EffectStage, at start: Double, skip: Float = 0) {
        var stage = stage
        stage.facts = unseen(stage.facts)
        guard timeline.start(cue, stage: stage, at: start, skip: skip) else { return }
        watch()
    }

    /// Ends the clips if the frames stop coming. Late frames only make a clip longer (`tick`): as long as it
    /// still moves, it keeps its end, but never more than about five seconds past its length.
    private func watch() {
        let length = max(0, timeline.end - clock)
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(length * 1_000_000_000))
            var seen: Double?
            for _ in 0..<12 {
                guard !Task.isCancelled, let self, self.timeline.isRunning, self.clock != seen else { break }
                seen = self.clock
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
            guard !Task.isCancelled else { return }
            self?.giveUp()
        }
    }

    private func giveUp() {
        guard timeline.isRunning else { return }
        _ = timeline.finish()
        host?.endMood()
        drawFrame()
    }

    // MARK: Frames

    public func tick(_ seconds: Double) {
        if let loop {
            if loop.isRunning { loopClock += min(max(seconds, 0), 0.1) }
            return drawFrame()
        }
        clock += min(max(seconds, 0), 0.1)
        if level == .full { memory.frame(seconds, running: timeline.isRunning) }
        _ = timeline.prune(clock)
        applyLevel()
        drawFrame()
    }

    /// Draws the current moment once.
    public func drawFrame() {
        guard let host, var live = host.effectStage() else { return }
        if let loop { return draw(loop, on: host, live: live) }
        live.facts.changed = memory.changed
        // After the second tap the after-image waits for the clip that lets it go.
        live.facts.firstStep = preview.map { EffectFirstStep($0) } ?? waiting.first { $0.moment == .extra("second") }?.first
        let camera = host.effectCamera()
        var canvas = EffectCanvas(eye: camera.eye, pitch: camera.pitch, turn: host.effectTurn(), calm: timeline.calm,
                                  reduceMotion: timeline.reduceMotion, markers: host.effectMarkers())
        if let frozen {
            let stage = frozen.draw(on: &canvas, board: rested(live))
            let mood = canvas.takeMood()
            host.pose(stage.pieces, open: stage.openSquares)
            host.raise(stage.tileHeights)
            host.show(canvas, mood: mood)
            host.runClock(true)
            return
        }
        // A picked card shows nothing before its own clip.
        for cue in picks where cue.from == nil {
            for owner in PlayerColor.allCases where owner == cue.owner || cue.isForBoth { live.facts.cards[owner]?.remove(cue.card) }
        }
        for cue in picks where cue.card == GlassCannonEffects.id { timeline.before(cue)?(&live.facts, cue) }
        live.facts = unseen(live.facts)
        // The sprout stays on the frame until the late clip takes it from there.
        for cue in waiting + late where cue.moment == .extra("late") { live.facts.waiting[cue.owner, default: []].insert(cue.card) }
        var told = live
        for cue in picks where !cue.changes.isEmpty { RecombobulatorEffects.disguise(&told, cue, at: -1) }
        timeline.disguise(&told, at: clock)
        timeline.drawOwned(on: &canvas, live: told, clock: Float(clock.truncatingRemainder(dividingBy: 600)))
        _ = canvas.takeMood()
        let drawnMarks = preview == nil ? marks.draw(on: &canvas, stage: live, fall: host.effectFall(), at: clock) : []
        let mood = canvas.takeMood()
        let frame = timeline.draw(on: &canvas, at: clock)

        var known: Set<PieceID> = []
        var pieces = frame.pieces.reversed().filter { known.insert($0.id).inserted }
        // New pieces stay unseen until their clip, also while a draft holds it back.
        for cue in picks + late {
            guard let i = live.index(cue.piece), known.insert(live.pieces[i].id).inserted else { continue }
            var hidden = live.pieces[i]
            hidden.show = false
            pieces.append(hidden)
        }
        var before = live
        for cue in picks { cue.holdBack(&canvas, &before) }
        for (rest, old) in zip(live.pieces, before.pieces) where old != rest && known.insert(old.id).inserted { pieces.append(old) }
        for piece in drawnMarks.compactMap(\.trembling) where known.insert(piece.id).inserted { pieces.append(piece) }
        host.restore(posed.subtracting(known))
        host.pose(pieces, open: frame.openSquares)
        host.raise(frame.tileHeights)
        posed = known
        host.show(canvas, mood: frame.mood.strongest(mood))
        watcher?(timeline.lookNames(live) + drawnMarks.map(\.name), timeline.clipNames(at: clock))
        host.runClock(moving || ((!live.facts.heirs.isEmpty || !live.facts.glass.isEmpty) && host.effectPiecesMove()) || timeline.isRunning || timeline.isAnimated(live.facts)
            || (preview == nil && marks.isMoving(at: clock)))
    }

    // MARK: The loop

    private func loopChanged(from old: EffectLoopState?) {
        if loop?.card != old?.card {
            giveLoopBack()
            loopParts = loop.flatMap { EffectLoop($0.card) }
            loopMoment = nil
        }
        if loop?.card != old?.card || loop?.held != old?.held { loopClock = 0 }
        // Before the first picture the board is not ready; `settled` draws that one and starts the clock.
        if let loop, loopRest != nil { host?.runClock(loop.isRunning) }
    }

    private func draw(_ loop: EffectLoopState, on host: any EffectHost, live: EffectStage) {
        guard let now = loopParts?.position(at: loopClock, holding: loop.held), !live.pieces.isEmpty else { return }
        let rest = loopRest ?? live
        loopRest = rest
        let camera = host.effectCamera()
        var canvas = EffectCanvas(eye: camera.eye, pitch: camera.pitch, turn: host.effectTurn(), calm: false, reduceMotion: false, markers: [])
        let stage = EffectFreeze(card: loop.card, moment: now.part.moment, seconds: now.second).draw(on: &canvas, board: rest)
        let mood = canvas.takeMood()
        host.pose(stage.pieces, open: stage.openSquares)
        host.raise(stage.tileHeights)
        host.show(canvas, mood: mood)
        host.runClock(loop.isRunning)
        if loopMoment != now.part.moment {
            loopMoment = now.part.moment
            loopWatcher?(now.part.moment)
        }
    }

    private func giveLoopBack() {
        guard let rest = loopRest else { return }
        loopRest = nil
        host?.pose(rest.pieces, open: [])
        host?.raise([:])
        host?.show(EffectCanvas(), mood: EffectMood())
        host?.restore(Set(rest.pieces.map(\.id)))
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
