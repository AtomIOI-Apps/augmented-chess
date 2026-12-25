import ChessCore

/// What the board has to do for one frame.
public struct EffectFrame: Sendable {
    public var mood = EffectMood()
    /// Pieces a clip has moved, hidden or lit, in the viewer's space.
    public var pieces: [EffectPiece] = []
    public var openSquares: Set<Square> = []
    public var tileHeights: [Square: Float] = [:]
}

/// The clips that are running. Times are seconds on any steady clock; the timeline never waits for anything.
public struct EffectTimeline: Sendable {
    private struct Run: Sendable {
        var cue: EffectCue, card: CardEffects, clip: EffectClip
        var start: Double, stage: EffectStage
        var touched: Set<PieceID> = []
        /// Pieces that a later step of the same action has moved on; this clip lets go of them for good.
        var left: Set<PieceID> = []
        var length: Double
    }
    private var runs: [Run] = []
    /// Change these only while nothing runs.
    public internal(set) var calm: Bool
    public internal(set) var reduceMotion: Bool

    private let cards: [AugmentID: CardEffects]

    public init(calm: Bool = false, reduceMotion: Bool = false, cards: [AugmentID: CardEffects] = EffectRegistry.cards) {
        (self.calm, self.reduceMotion, self.cards) = (calm, reduceMotion, cards)
    }

    public var isRunning: Bool { !runs.isEmpty }
    var showsPick: Bool { runs.contains { $0.cue.moment == .pick || $0.cue.moment == .extra("waiting") } }
    /// When the last running clip is over.
    public var end: Double { runs.map { $0.start + $0.length }.max() ?? 0 }

    public func clip(for cue: EffectCue) -> EffectClip? { cards[cue.card]?.clip(cue.moment, calm: calm) }

    func before(_ cue: EffectCue) -> (@Sendable (inout EffectFacts, EffectCue) -> Void)? { cards[cue.card]?.before }

    /// Starts a cue on the board as it stands. `skip` leaves out the first seconds (a carried move that
    /// another clip has already made). Unknown cards do nothing.
    @discardableResult
    public mutating func start(_ cue: EffectCue, stage: EffectStage, at now: Double, skip: Float = 0) -> Bool {
        guard let card = cards[cue.card], let clip = clip(for: cue) else { return false }
        var stage = stage
        stage.owner = cue.owner
        runs.append(Run(cue: cue, card: card, clip: clip, start: now - Double(reduceMotion ? 0 : skip), stage: stage,
                        length: reduceMotion ? 0.5 : Double(clip.length)))
        return true
    }

    /// Ends everything; returns the pieces that need their own look back.
    public mutating func finish() -> Set<PieceID> {
        defer { runs.removeAll() }
        return runs.reduce(into: []) { $0.formUnion($1.touched) }
    }

    /// Drops clips that are over; returns the pieces that need their own look back.
    public mutating func prune(_ now: Double) -> Set<PieceID> {
        var back: Set<PieceID> = []
        runs.removeAll { run in
            guard now >= run.start + run.length else { return false }
            back.formUnion(run.touched)
            return true
        }
        return back
    }

    /// True while the look of `card` in play is drawn by a clip instead.
    private func covers(_ card: AugmentID, _ owner: PlayerColor) -> Bool { runs.contains { $0.cue.card == card && ($0.cue.owner == owner || $0.cue.isForBoth) } }

    /// Armour stays on while its card's clips play, except where a clip draws it.
    private func isDrawn(_ card: AugmentID, _ owner: PlayerColor) -> Bool { card == GlassCannonEffects.id || !covers(card, owner) }

    /// Lasting looks move by themselves on this board.
    public func isAnimated(_ facts: EffectFacts) -> Bool {
        !reduceMotion && facts.cards.values.contains { $0.contains { EffectRegistry.cards[$0]?.owned?.animated == true } }
    }

    /// Hides from lasting looks what a running pick has not shown yet.
    func disguise(_ stage: inout EffectStage, at now: Double) {
        guard !reduceMotion else { return }
        for run in runs where !run.cue.changes.isEmpty { RecombobulatorEffects.disguise(&stage, run.cue, at: Float(now - run.start)) }
        // Without motion no clip draws these squares, so the lasting look keeps them.
        for run in runs where run.cue.card == ShatteredBoardEffects.id && !reduceMotion { ShatteredBoardEffects.disguise(&stage, run.cue, at: Float(now - run.start)) }
    }

    /// Lasting looks and shield rings. `live` holds the pieces where they are right now.
    public func drawOwned(on canvas: inout EffectCanvas, live: EffectStage, clock: Float) {
        var carried: Set<PieceID> = []
        for run in runs where run.cue.card == GlassCannonEffects.id { carried.formUnion(GlassCannonEffects.carried(run.cue, run.stage)) }
        for owner in [PlayerColor.white, .black] {
            var stage = live
            stage.facts.glass = live.facts.glass.filter { !carried.contains($0.key) }
            stage.owner = owner
            for card in EffectRegistry.list where live.facts.cards[owner]?.contains(card.id) == true && isDrawn(card.id, owner) {
                card.owned?.draw(&canvas, stage, reduceMotion ? 0 : clock)
            }
        }
        // A clip about a shield draws that ring itself.
        let hidden = Set(runs.filter { $0.cue.card == SanctuaryEffects.id }.flatMap { [$0.cue.piece, $0.cue.other] }).union(carried)
        for piece in live.pieces where live.facts.shields.contains(piece.id) && !hidden.contains(piece.id) { canvas.shieldRing(piece) }
    }

    /// "own.flankGuard" for every lasting look that puts something on the board now, "other." for the opponent's.
    func lookNames(_ live: EffectStage) -> [String] {
        PlayerColor.allCases.flatMap { owner in
            EffectRegistry.list.compactMap { card in
                guard live.facts.cards[owner]?.contains(card.id) == true, isDrawn(card.id, owner), let look = card.owned else { return nil }
                var (canvas, stage) = (EffectCanvas(), live)
                stage.owner = owner
                look.draw(&canvas, stage, 0)
                return canvas.batches.isEmpty ? nil : Self.name(card.id, owner, live.viewer)
            }
        }
    }

    /// "own.flankGuard:use" for every clip on the board now.
    func clipNames(at now: Double) -> [String] {
        runs.filter { now >= $0.start }.map { "\(Self.name($0.cue.card, $0.cue.owner, $0.stage.viewer)):\($0.cue.moment.name)" }
    }

    private static func name(_ card: AugmentID, _ owner: PlayerColor, _ viewer: PlayerColor) -> String {
        "\(owner == viewer ? "own" : "other").\(card.rawValue)"
    }

    public mutating func draw(on canvas: inout EffectCanvas, at now: Double) -> EffectFrame {
        var frame = EffectFrame()
        for i in runs.indices {
            for later in runs where (later.cue.step ?? 0) > (runs[i].cue.step ?? 0) { runs[i].left.formUnion(later.touched) }
            // Nor may an older clip bring back what has fallen since.
            for later in runs where later.start > runs[i].start { runs[i].left.formUnion(later.cue.falls.compactMap(\.piece)) }
            let run = runs[i], t = Float(now - run.start)
            // A clip can be queued a moment ahead.
            var stage = run.stage
            if t < 0 {
                run.cue.holdBack(&canvas, &stage)
            } else if reduceMotion {
                let isPick = run.cue.moment == .pick, fadeIn = Fx.seg(t, 0, 0.25)
                if isPick { canvas.fade = fadeIn }
                run.clip.pose(&canvas, &stage, run.cue, run.clip.length)
                canvas.fade = 1
                run.card.still?(&canvas, &stage, run.cue, Fx.bell(t / 0.5))
                // Nothing travels: the board has made the move; only a new piece fades in.
                stage.pieces = run.stage.pieces
                if isPick, let p = stage.index(run.cue.piece) { stage.pieces[p].alpha = fadeIn }
                stage.openSquares = []
                stage.tileHeights = [:]
            } else {
                run.clip.pose(&canvas, &stage, run.cue, min(t, run.clip.length))
            }
            frame.mood = frame.mood.strongest(canvas.takeMood())
            frame.openSquares.formUnion(stage.openSquares)
            frame.tileHeights.merge(stage.tileHeights) { abs($0) > abs($1) ? $0 : $1 }
            for (rest, posed) in zip(run.stage.pieces, stage.pieces) where posed != rest || run.touched.contains(rest.id) {
                guard !run.left.contains(rest.id) else { continue }
                runs[i].touched.insert(rest.id)
                frame.pieces.append(posed)
            }
        }
        return frame
    }
}
