import ChessCore
import Foundation

public enum EffectUpdate: Equatable, Sendable {
    /// Same position as before, or nothing worth showing.
    case none
    /// A new match, a rejoin or a jump: take the board as it is, replay nothing.
    case adopt
    case play([EffectCue])
}

/// Turns "what changed" into cues, for every card with effects. It trusts `MatchProjection.effects` and
/// `StepEvent`; only counters are compared with the state before.
public struct EffectTracker: Sendable {
    private struct Seen: Sendable {
        var match: UUID, sequence: Int, drafting: Bool
        var effects: [GameEffect], facts: EffectFacts
    }
    private var seen: Seen?
    public init() {}

    /// `shown`: a first move that already stood on the board as a preview.
    public mutating func update(match: UUID, batch: MoveAnimationBatch, projection: MatchProjection, shown: Move? = nil) -> EffectUpdate {
        let now = Seen(match: match, sequence: batch.sequence, drafting: projection.draft != nil,
                       effects: projection.effects, facts: EffectFacts(projection))
        defer { seen = now }
        guard let old = seen, old.match == match, now.sequence >= old.sequence else { return .adopt }
        if now.sequence > old.sequence {
            // A draft or a timeout leaves the last move in the list; only the very next move is new.
            guard now.sequence == old.sequence + 1 else { return .adopt }
            if batch.events.isEmpty {
                // An ability moves pieces without a step; only its own events are new.
                let cues = now.effects != old.effects ? Self.quiet(now.effects) : []
                return cues.isEmpty ? .adopt : .play(cues)
            }
            let cues = Self.moves(batch.events, effects: now.effects, before: old.facts, after: now.facts,
                                  shown: shown != nil && shown == batch.events.first?.move)
            return cues.isEmpty ? .none : .play(cues)
        }
        // Without a move only a finished draft can be new. The engine reports nothing until both picks are open.
        guard old.drafting, now.effects != old.effects else { return .none }
        let cues = Self.picks(now.effects, viewer: projection.viewer)
        return cues.isEmpty ? .none : .play(cues)
    }

    /// Cues of a finished draft, the viewer's own first.
    static func picks(_ effects: [GameEffect], viewer: PlayerColor) -> [EffectCue] {
        let cues: [EffectCue] = effects.filter { $0.kind == .cardAcquired }.compactMap { acquired in
            guard let card = acquired.source else { return nil }
            let own = effects.filter { $0.source == card && $0.owner == acquired.owner }
            let summoned = own.first { $0.kind == .pieceSummoned }
            // Reinforcements with a full row: the Pawn waits.
            let waits = card == "reinforcements" && summoned == nil
            var cue = EffectCue(card, waits ? .extra("waiting") : .pick, owner: acquired.owner, piece: summoned?.piece?.id, to: summoned?.square,
                                squares: own.filter { $0.kind == .sanctuaryPlaced }.compactMap(\.square))
            if card == GlassCannonEffects.id {
                cue.gone = own.compactMap { effect in
                    guard effect.kind == .pieceDestroyed, let square = effect.square, let piece = effect.piece else { return nil }
                    return EffectChange(piece: piece.id, square: square, old: piece.kind)
                }
                cue.guarded = own.filter { $0.kind == .shieldGained }.compactMap(\.piece?.id)
            }
            // From the far row to the owner's own, whatever became of them: the order must not give the result away.
            let away = acquired.owner.pawnDirection
            cue.changes = own.compactMap { effect in
                guard effect.kind == .pieceTransformed, let square = effect.square, let old = effect.oldKind else { return nil }
                return EffectChange(piece: effect.piece?.id, square: square, old: old)
            }.sorted { ($0.square.rank * -away, $0.square.file) < ($1.square.rank * -away, $1.square.file) }
            return cue
        }
        return cues.filter { $0.owner == viewer } + cues.filter { $0.owner != viewer }
    }

    /// Cues of an ability: no piece made a step, so they start at once.
    static func quiet(_ effects: [GameEffect]) -> [EffectCue] {
        shattered(effects) + effects.compactMap { effect in
            switch effect.kind {
            case .piecesSwapped where effect.source == VanguardSwap.id:
                return EffectCue(VanguardSwap.id, .use, owner: effect.owner, from: effect.square, to: effect.toSquare)
            case .ghostExpired:
                return EffectCue(PhantomCavalry.id, .extra("expire"), owner: effect.owner, from: effect.square, to: effect.square)
            case .shieldRegrown where effect.source == GlassCannonEffects.id:
                return regrown(effect)
            default: return nil
            }
        }
    }

    /// Cues of one action, in step order.
    static func moves(_ events: [StepEvent], effects: [GameEffect], before: EffectFacts, after: EffectFacts, shown: Bool = false) -> [EffectCue] {
        var cues: [EffectCue] = []
        let last = events.count - 1
        func cue(_ card: AugmentID, _ moment: EffectMoment, _ step: Int, owner: PlayerColor? = nil, progress: HUDProgress? = nil) -> EffectCue {
            let e = events[step]
            return EffectCue(card, moment, owner: owner ?? e.mover, step: step, piece: e.pieceID, from: e.move.from, to: e.landedOn,
                             other: e.captured?.id, otherAt: e.capturedOn, progress: progress)
        }

        let twin = events.count == 2 && events.allSatisfy { $0.mover == events[0].mover && $0.pieceKind == .pawn }
            && (before.usesLeft[events[0].mover]?["twinStep"] ?? 0) > (after.usesLeft[events[0].mover]?["twinStep"] ?? 0)
        for (step, event) in events.enumerated() {
            if event.shieldAbsorbed {
                // The bounce wins over the card that made the move.
                // A piece in glass armour has its own way to break.
                let armoured = event.shieldedPiece.map { before.glass[$0] != nil } ?? false
                var hit = cue(armoured ? GlassCannonEffects.id : "sanctuaryTiles", armoured ? .use : .extra("break"), step, owner: event.mover.opponent)
                (hit.other, hit.otherAt, hit.squares) = (event.shieldedPiece, event.move.to, [event.move.to])
                hit.isJump = event.move.origin.augmentID == FlankGuardEffects.id && event.landedOn == event.move.from
                cues.append(hit)
            } else if let card = event.move.origin.augmentID {
                cues.append(cue(card, .use, step))
            }
            if twin, event.move.origin.augmentID != "twinStep" {
                cues.append(cue("twinStep", .use, step))
            }
            if twin, let i = cues.lastIndex(where: { $0.card == "twinStep" && $0.step == step }) {
                cues[i].progress = HUDProgress(value: step + 1, goal: 2)
                // Where the other Pawn stands during this step.
                cues[i].squares = [step == 0 ? events[1].move.from : events[0].landedOn]
            }
        }

        if events.count == 2, effects.contains(where: { $0.kind == .extraMove && $0.source == DoubleTimeEffects.id }) {
            for step in shown ? 1...1 : 0...1 {
                // After a preview time already stood still.
                var part = cue(DoubleTimeEffects.id, step == 0 ? .use : .extra(shown ? "second" : "turn"), step)
                part.first = EffectFirstStep(events[0])
                part.squares = castlingRook(events[step])
                cues.append(part)
            }
        }

        for color in PlayerColor.allCases {
            if let gained = gain("bountyHunter", color, before, after) {
                // The counter rose by as many captures as it counted: the last ones of this action.
                let captures = events.indices.filter { events[$0].mover == color && events[$0].captured != nil }
                for (i, step) in captures.suffix(gained.by).enumerated() {
                    let value = gained.now.value - min(gained.by, captures.count) + 1 + i
                    cues.append(cue("bountyHunter", .use, step, progress: HUDProgress(value: value, goal: gained.now.goal)))
                }
            }
            if let gained = gain("sixfoldCheck", color, before, after) {
                let done = gained.now.value >= gained.now.goal
                var check = cue("sixfoldCheck", done ? .extra("sixth") : .use, last, owner: color, progress: gained.now)
                (check.other, check.otherAt) = (after.kings[color.opponent], nil)
                cues.append(check)
            }
        }

        for effect in effects {
            switch (effect.kind, effect.source) {
            case (.sanctuaryUsed, _):
                guard let square = effect.square else { continue }
                let gained = effects.first { $0.kind == .shieldGained && $0.square == square }
                let owner = effect.owner
                // Usually the piece has just arrived; it can also have been waiting there.
                if let step = events.lastIndex(where: { $0.landedOn == square && $0.mover == owner }) {
                    var use = cue("sanctuaryTiles", .use, step)
                    use.squares = [square]
                    cues.append(use)
                } else {
                    cues.append(EffectCue("sanctuaryTiles", .use, owner: owner, step: last, piece: gained?.piece?.id, from: square, to: square, squares: [square]))
                }
            case (.pieceSummoned, "reinforcements"?):
                cues.append(EffectCue("reinforcements", .extra("late"), owner: effect.owner, step: last, piece: effect.piece?.id, to: effect.square,
                                      other: events[last].pieceID, otherAt: events[last].landedOn))
            case (.ghostPlaced, PhantomCavalry.id?):
                guard events.indices.contains(effect.step) else { continue }
                cues.append(cue(PhantomCavalry.id, .use, effect.step, owner: effect.owner))
            case (.shieldRegrown, GlassCannonEffects.id?):
                cues.append(regrown(effect, step: last))
            case (.ghostExpired, _):
                cues.append(EffectCue(PhantomCavalry.id, .extra("expire"), owner: effect.owner, step: min(effect.step, last), from: effect.square, to: effect.square))
            case (.pieceSummoned, NecromancersToll.id?):
                cues.append(EffectCue(NecromancersToll.id, .use, owner: effect.owner, step: last, piece: effect.piece?.id, to: effect.square,
                                      other: events[last].pieceID, otherAt: events[last].landedOn))
            default:
                continue
            }
        }
        cues += shattered(effects, step: last, before: before)
        // The count of a broken shield went down: its glass is a sixth higher.
        let higher = after.glass.filter { id, sixths in sixths < 6 && sixths > (before.glass[id] ?? 6) }.keys.sorted { "\($0)" < "\($1)" }
        if !higher.isEmpty {
            var growing = EffectCue(GlassCannonEffects.id, .extra("growing"), owner: events[last].mover, step: last)
            growing.guarded = higher
            cues.append(growing)
        }
        for (step, event) in events.enumerated() {
            // The crown of a taken Heir. The capturing piece is not the card's, so only its way is told.
            guard !event.shieldAbsorbed, let taken = event.captured, before.heirs.contains(taken.id) else { continue }
            cues.append(EffectCue(HeirApparent.id, .extra("lost"), owner: taken.color, step: step, from: event.move.from, to: event.landedOn,
                                  other: taken.id, otherAt: event.capturedOn ?? event.landedOn))
        }
        return cues.enumerated().sorted { ($0.element.step ?? 0, $0.offset) < ($1.element.step ?? 0, $1.offset) }.map(\.element)
    }

    /// Squares that fall, with what stood on them, and squares that crack. Without a step `from` marks them as no pick.
    private static func shattered(_ effects: [GameEffect], step: Int? = nil, before: EffectFacts? = nil) -> [EffectCue] {
        PlayerColor.allCases.flatMap { owner in
            let own = effects.filter { $0.source == ShatteredBoardEffects.id && $0.owner == owner }
            return [(GameEffect.Kind.tileCollapsed, EffectMoment.use), (.tileCracked, .extra("warning"))].compactMap { kind, moment -> EffectCue? in
                let squares = own.filter { $0.kind == kind }.compactMap(\.square)
                guard let first = squares.first else { return nil }
                var cue = EffectCue(ShatteredBoardEffects.id, moment, owner: owner, step: step, from: step == nil ? first : nil, squares: squares)
                guard kind == .tileCollapsed else { return cue }
                cue.falls = own.compactMap { effect in
                    guard effect.kind == .pieceDestroyed || effect.kind == .kingDisplaced, let piece = effect.piece, let from = effect.square else { return nil }
                    var fall = EffectFall(piece: piece.id, piece.kind, piece.color, from: from, to: effect.kind == .kingDisplaced ? effect.toSquare : nil)
                    (fall.glass, fall.shielded) = (before?.glass[piece.id], before?.shields.contains(piece.id) == true)
                    return fall
                }
                return cue
            }
        }
    }

    /// The piece is told as `other`: it stands on the board already and must not be held back.
    private static func regrown(_ effect: GameEffect, step: Int? = nil) -> EffectCue {
        EffectCue(GlassCannonEffects.id, .extra("regrown"), owner: effect.owner, step: step, from: effect.square,
                  other: effect.piece?.id, otherAt: effect.square)
    }

    /// Where the Rook of a plain castling comes from and goes to. (Quick Castling has its own clip.)
    private static func castlingRook(_ event: StepEvent) -> [Square] {
        let rank = event.move.from.rank
        switch event.move.flag {
        case .castleKingside: return [Square(file: 7, rank: rank)!, Square(file: 5, rank: rank)!]
        case .castleQueenside: return [Square(file: 0, rank: rank)!, Square(file: 3, rank: rank)!]
        default: return []
        }
    }

    private static func gain(_ card: AugmentID, _ color: PlayerColor, _ before: EffectFacts, _ after: EffectFacts) -> (now: HUDProgress, by: Int)? {
        guard before.cards[color]?.contains(card) == true, let new = after.counters[color]?[card] else { return nil }
        let by = new.value - (before.counters[color]?[card]?.value ?? 0)
        return by > 0 ? (new, by) : nil
    }
}
