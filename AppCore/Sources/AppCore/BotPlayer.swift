import Foundation
import ChessCore

/// A bot opponent. Under standard endings (rules 3) it looks ahead with `BotSearch`. Older matches, and
/// the bots that play without a plan, use the simpler search in this file.
/// Runs synchronously, mostly in milliseconds; callers add a natural UI delay before applying.
public struct BotPlayer: Sendable {
    public let strength: Int
    public let skill: BotSkill
    public let engine: ChessEngine
    /// How far it looks under standard endings; nil for bots without a plan.
    let limit: BotSearch.Limit?
    /// Centipawns of misjudgement either way under standard endings.
    let blur: Int

    public init(strength: Int, skill: BotSkill = BotSkill(), engine: ChessEngine = ChessEngine()) {
        self.strength = min(5, max(1, strength))
        self.skill = skill
        self.engine = engine
        let (depth, nodes, blur): (Int?, Int, Int) = switch self.strength {
        case 1: (nil, 0, 0)
        case 2: (2, 100_000, 120)
        case 3: (2, 100_000, 15)
        case 4: (3, 100_000, 5)
        default: (40, 30_000, 0)
        }
        limit = (skill.depth ?? depth).map {
            BotSearch.Limit(depth: $0, nodes: skill.nodes ?? (nodes > 0 ? nodes : 100_000), seconds: 3)
        }
        self.blur = skill.noise ?? blur
    }

    public init(profile: BotProfile, engine: ChessEngine = ChessEngine()) {
        self.init(strength: profile.strength, skill: profile.skill, engine: engine)
    }

    /// Picks a legal action for `color` in either `.draft` or `.play`, or nil if none exist.
    public func chooseAction(in state: MatchState, for color: PlayerColor, salt: UInt64 = 0) -> Action? {
        // Optional multi-step turns are only weighed here, at the root (see `choosePlayAction`).
        let actions = engine.legalActions(state, for: color, includingOptionalMultiMoves: false)
        let extras = engine.optionalMultiMoves(state, for: color)
        guard !actions.isEmpty else { return nil }
        if actions.count == 1, extras.isEmpty { return actions[0] }

        var rng = SplitMix64(seed: state.config.seed.value
            ^ UInt64(truncatingIfNeeded: state.turnsTaken &* 0x9E37_79B9)
            ^ UInt64(color.rawValue &+ 1) &* 0xBF58_476D
            ^ salt)

        switch state.phase {
        case .draft(let draft):
            return chooseDraftAction(actions: actions, draft: draft, state: state, color: color, rng: &rng)
        case .play:
            if let limit, state.rules.isStandard {
                return lookAhead(actions: actions, extras: extras, limit: limit, state: state, color: color, rng: &rng)
            }
            return choosePlayAction(
                actions: actions, extras: extras, state: Self.searchState(for: state), color: color, rng: &rng)
        case .over:
            return nil
        }
    }

    /// The state the play search works on. Random events such as Shattered Board's cracks depend only
    /// on the seed, the turn and the card, so with the match's seed the bot would foresee them. The
    /// other seed is derived from the real one, which keeps the bot deterministic.
    static func searchState(for state: MatchState) -> MatchState {
        var blind = state
        var mix = SplitMix64(seed: state.config.seed.value ^ 0x5EA2_C4B1_1D5E_ED00)
        blind.config.seed = MatchSeed(mix.next())
        return blind
    }

    // MARK: - Standard endings

    /// In the opening even the best bots vary their play a little.
    private static let openingTurns = 16
    private static let openingBlur = 12

    /// The best turn `BotSearch` finds, as well as this bot can tell.
    private func lookAhead(
        actions: [Action], extras: [MultiMove], limit: BotSearch.Limit, state: MatchState, color: PlayerColor,
        rng: inout SplitMix64
    ) -> Action {
        var all = actions + extras.map { .multiMove($0) }
        // What a beginner does not see is taken out first, unless there is nothing else to play.
        let overlooked = overlookedSquares(in: state, color: color, rng: &rng)
        if !overlooked.isEmpty {
            let seen = all.filter { !Self.captures($0, on: overlooked) }
            if !seen.isEmpty { all = seen }
        }
        if skill.overlooksWin > 0, rng.nextInt(bound: 100) < skill.overlooksWin {
            let others = all.filter { result(of: $0, by: color, in: state)?.outcome?.winner != color }
            if !others.isEmpty { all = others }
        }
        if skill.aimlessMove > 0, rng.nextInt(bound: 100) < skill.aimlessMove {
            let single = Self.withoutSwaps(all.filter { if case .multiMove = $0 { false } else { true } })
            if !single.isEmpty { return single[rng.nextInt(bound: single.count)] }
        }

        let blur = max(blur, state.turnsTaken < Self.openingTurns ? Self.openingBlur : 0)
        guard let choices = BotSearch(engine: engine)
            .answer(in: state, actions: all, limit: limit, margin: 2 * blur)?.choices, let best = choices.first
        else { return all[0] }
        // A mate, for or against, is not a matter of taste.
        if blur == 0 || abs(best.score) > BotSearch.surelyWon { return best.action }
        var picked = best
        var pickedScore = Int.min
        for choice in choices where choice.score >= best.score - 2 * blur {
            let score = choice.score + rng.nextInt(bound: 2 * blur + 1)
            if score > pickedScore {
                pickedScore = score
                picked = choice
            }
        }
        return picked.action
    }

    // MARK: - Draft heuristics

    private func chooseDraftAction(
        actions: [Action],
        draft: DraftState,
        state: MatchState,
        color: PlayerColor,
        rng: inout SplitMix64
    ) -> Action {
        let picks = actions.compactMap { action -> (Action, Int, AugmentID)? in
            guard case .draftPick(let slot) = action,
                  slot < draft[color].offers.count else { return nil }
            return (action, slot, draft[color].offers[slot].current)
        }
        guard !picks.isEmpty else { return actions[0] }

        let scored = picks.map { item -> (Action, Int, Int) in
            let base = augmentWeight(item.2, state: state, color: color)
            let jitter = strength >= 4 ? rng.nextInt(bound: 8) : rng.nextInt(bound: 28)
            return (item.0, item.1, base + jitter)
        }

        // A reroll costs nothing as long as the best offer stays. The best bots use every one.
        let ascending = scored.sorted { ($0.2, $0.1) < ($1.2, $1.1) }.dropLast()
        for offer in strength >= 4 ? Array(ascending) : strength == 3 ? Array(ascending.prefix(1)) : [] {
            let reroll = Action.draftReroll(slot: offer.1)
            if actions.contains(reroll), strength >= 4 || rng.nextInt(bound: 100) < 40 { return reroll }
        }

        if strength == 1, rng.nextInt(bound: 100) < 45 {
            return picks[rng.nextInt(bound: picks.count)].0
        }
        return scored.max(by: { $0.2 < $1.2 })?.0 ?? picks[0].0
    }

    /// What a card is worth, 0 to 100, about 7 rating points each. Measured in thousands of matches
    /// between two equal bots of which one had the card, from the start and after 7 and 14 turns.
    private func augmentWeight(_ id: AugmentID, state: MatchState, color: PlayerColor) -> Int {
        func count(_ kinds: PieceKind...) -> Int {
            state.position.pieces(of: color).count { kinds.contains($0.piece.kind) }
        }
        /// Less with fewer than the usual number of pieces to use it.
        func worth(_ value: Int, with pieces: Int, of usual: Int) -> Int { value * min(pieces, usual) / usual }
        switch id {
        case DoubleTime.id: return 100
        case GlassCannon.id: return max(0, worth(95, with: count(.rook, .bishop), of: 4) - (4 - min(4, count(.rook, .bishop))) * 8)
        case AscendedMonarch.id: return 62
        case Recombobulator.id: return worth(40, with: count(.knight, .bishop), of: 4)
        case SixfoldCheck.id: return 15
        case ShatteredBoard.id: return 2

        case NecromancersToll.id: return 48
        case KnightlyMajesty.id: return worth(32, with: count(.queen), of: 1)
        case RicochetBishops.id: return worth(15, with: count(.bishop), of: 2)
        case VanguardSwap.id: return 12
        case HeirApparent.id: return worth(6, with: count(.pawn), of: 2)
        case PhantomCavalry.id: return worth(2, with: count(.knight), of: 2)

        case ForwardMarch.id: return worth(35, with: count(.pawn), of: 6)
        case FlankGuard.id: return worth(32, with: count(.rook), of: 2)
        case SanctuaryTiles.id: return 31
        case Sidestep.id: return worth(18, with: count(.pawn), of: 6)
        case Crossover.id: return worth(16, with: count(.bishop), of: 2)
        case Reinforcements.id: return 11
        case TwinStep.id: return worth(5, with: count(.pawn), of: 2)
        case QuickCastling.id: return 2
        case BountyHunter.id: return 0
        default: return 15
        }
    }

    // MARK: - The simple search

    /// Optional multi-step turns searched at the root.
    private static let multiMoveCandidates = 6
    /// Centipawns by which such a turn must beat the best ordinary action.
    private static let multiMoveMargin = 40

    /// Swaps searched at the root, on top of the ordinary candidates.
    private static let swapCandidates = 6

    private static func isSwap(_ action: Action) -> Bool {
        if case .ability(let ability) = action { return ability.source == VanguardSwap.id }
        return false
    }

    /// `actions` without the swaps, unless there is nothing else to do.
    private static func withoutSwaps(_ actions: [Action]) -> [Action] {
        let others = actions.filter { !isSwap($0) }
        return others.isEmpty ? actions : others
    }

    /// The squares of the enemy pieces the bot fails to see it can take this turn. In check it looks at
    /// everything, so a check is never missed this way.
    private func overlookedSquares(in state: MatchState, color: PlayerColor, rng: inout SplitMix64) -> Set<Square> {
        guard skill.overlooksCapture > 0, !engine.isInCheck(state, color) else { return [] }
        return Set(Square.all.filter { square in
            guard let piece = state.position[square], piece.color != color, piece.kind != .king else { return false }
            return rng.nextInt(bound: 100) < skill.overlooksCapture
        })
    }

    private static func captures(_ action: Action, on squares: Set<Square>) -> Bool {
        let steps: [Move] = switch action {
        case .move(let move): [move]
        case .multiMove(let turn): turn.steps
        case .ability, .draftPick, .draftReroll: []
        }
        return steps.contains { step in
            // En passant takes the pawn beside the start square.
            guard step.flag == .enPassant else { return squares.contains(step.to) }
            return squares.contains { $0.file == step.to.file && $0.rank == step.from.rank }
        }
    }

    private func choosePlayAction(
        actions allActions: [Action],
        extras allExtras: [MultiMove],
        state: MatchState,
        color: PlayerColor,
        rng: inout SplitMix64
    ) -> Action {
        var actions = allActions
        var extras = allExtras
        // What a beginner does not see is taken out first, unless there is nothing else to play.
        let overlooked = overlookedSquares(in: state, color: color, rng: &rng)
        if !overlooked.isEmpty {
            let seen = actions.filter { !Self.captures($0, on: overlooked) }
            if !seen.isEmpty { actions = seen }
            extras.removeAll { Self.captures(.multiMove($0), on: overlooked) }
        }
        let overlooksWin = skill.overlooksWin > 0 && rng.nextInt(bound: 100) < skill.overlooksWin

        // A few optional multi-step turns join the search on top of the ordinary candidates.
        // There can be hundreds, so each is rated once rather than inside a sort's comparisons.
        var multiCandidates = extras.enumerated()
            .map { (index: $0.offset, priority: quickPriority(.multiMove($0.element), in: state)) }
            .sorted { ($0.priority, $1.index) > ($1.priority, $0.index) }
            .prefix(Self.multiMoveCandidates)
            .map { Action.multiMove(extras[$0.index]) }
        // Without standard endings only Sixfold Check lets a turn that cannot capture the King win
        // outright. With them any turn can be mate.
        let multiMovesCanWin = state.rules.isStandard || state.owned(SixfoldCheck.id, by: color) != nil
        let winners = multiMovesCanWin ? extras.map { Action.multiMove($0) } : []

        // Immediate winning action (King capture, checkmate or Sixfold Check win).
        var missedWins = Set<Action>()
        for action in actions + winners {
            if let next = result(of: action, by: color, in: state),
               let outcome = next.outcome, outcome.winner == color {
                if overlooksWin {
                    missedWins.insert(action)
                } else if strength > 1 || rng.nextInt(bound: 100) < 88 {
                    return action
                }
            }
        }
        if !missedWins.isEmpty {
            // The search below would find the win again.
            let others = actions.filter { !missedWins.contains($0) }
            if !others.isEmpty { actions = others }
            multiCandidates.removeAll { missedWins.contains($0) }
        }

        if skill.aimlessMove > 0, rng.nextInt(bound: 100) < skill.aimlessMove {
            let safe = Self.withoutSwaps(actions).filter { action in
                // Every legal action keeps the King safe with standard endings.
                state.rules.isStandard || (try? engine.applying(action, by: color, elapsedMs: 0, to: state))
                    .map { !engine.isInCheck($0, color) } ?? false
            }
            if !safe.isEmpty { return safe[rng.nextInt(bound: safe.count)] }
        }

        let ordinary = Self.withoutSwaps(actions)
        let ordered = orderActions(ordinary, in: state, for: color)
        let searchDepth = strength >= 3 ? 2 : 1
        let candidateLimit: Int = switch strength {
        case 1: 18
        case 2: 24
        case 3: 24
        case 4: 32
        default: 40
        }
        var candidates = Array(ordered.prefix(candidateLimit))
        if ordinary.count < actions.count {
            // Rated once each by the position they leave; the best few are searched.
            let swaps = actions.filter(Self.isSwap)
            candidates += swaps.enumerated()
                .map { item -> (index: Int, value: Int) in
                    let next = result(of: item.element, by: color, in: state)
                    return (item.offset, next.map { evaluate($0, perspective: color) } ?? Int.min)
                }
                .sorted { ($0.value, $1.index) > ($1.value, $0.index) }
                .prefix(Self.swapCandidates)
                .map { swaps[$0.index] }
        }

        let strengthNoise: Int = switch strength {
        case 1: 240
        case 2: 95
        case 3: 32
        case 4: 10
        default: 0
        }
        let noiseRadius = skill.noise ?? strengthNoise

        /// Search value of `action`, before noise.
        func search(_ action: Action) -> Int? {
            guard let next = result(of: action, by: color, in: state) else { return nil }
            guard searchDepth == 1 else {
                return -minimax(next, perspective: color.opponent, depth: searchDepth - 1,
                                alpha: -900_000, beta: 900_000, replyLimit: strength >= 5 ? 28 : 20)
            }
            var score = evaluate(next, perspective: color)
            // Strength 2 checks if our king is left immediately capturable.
            if strength == 2, !next.rules.isStandard, next.kingCaptureBanTurns == 0, engine.isInCheck(next, color) {
                score -= 14_000
            }
            return score
        }
        func noise() -> Int {
            noiseRadius > 0 ? rng.nextInt(bound: noiseRadius * 2 + 1) - noiseRadius : 0
        }

        var bestAction = candidates[0]
        var bestScore = Int.min
        var bestRaw: Int?

        for action in candidates {
            guard let raw = search(action) else { continue }
            bestRaw = max(bestRaw ?? raw, raw)
            let score = raw + noise()
            if score > bestScore {
                bestScore = score
                bestAction = action
            }
        }

        // A once-per-match turn is spent only when it clearly beats the best ordinary action.
        var bestMulti: Action?
        var bestMultiScore = Int.min
        for action in multiCandidates {
            guard let raw = search(action) else { continue }
            if let bestRaw, raw < bestRaw + Self.multiMoveMargin { continue }
            let score = raw + noise()
            if score > bestMultiScore {
                bestMultiScore = score
                bestMulti = action
            }
        }
        return bestMulti ?? bestAction
    }

    /// The match after `action`, or nil if the action turns out to be illegal.
    /// - testingRepetition: false may leave out the draw by repetition, for the ends of the search.
    private func result(
        of action: Action, by color: PlayerColor, in state: MatchState, testingRepetition: Bool = true
    ) -> MatchState? {
        guard state.rules.isStandard else {
            return try? engine.applying(action, by: color, elapsedMs: 0, to: state)
        }
        return engine.resultOfCandidate(action, by: color, in: state, testingRepetition: testingRepetition)
    }

    /// What `color` can play, without optional multi-step turns. With standard endings some of it may
    /// turn out to be illegal: `result` tells.
    private func searchActions(_ state: MatchState, for color: PlayerColor) -> [Action] {
        guard state.rules.isStandard else {
            return engine.legalActions(state, for: color, includingOptionalMultiMoves: false)
        }
        return engine.candidateActions(state, for: color)
    }

    private func minimax(
        _ state: MatchState,
        perspective: PlayerColor,
        depth: Int,
        alpha initialAlpha: Int,
        beta: Int,
        replyLimit: Int
    ) -> Int {
        if let outcome = state.outcome {
            if outcome.winner == perspective { return 100_000 + depth * 100 }
            if outcome.winner == perspective.opponent { return -100_000 - depth * 100 }
            return 0
        }
        // Entering a draft mid-search: evaluate the board statically.
        guard state.phase == .play else {
            return evaluate(state, perspective: perspective)
        }
        if depth == 0 {
            return quiescence(state, perspective: perspective)
        }

        let actions = searchActions(state, for: perspective)
        var alpha = initialAlpha
        var searched = 0
        // Swaps are only weighed at the root, unless there is nothing else to do. With standard endings
        // that shows only after the other actions have been judged.
        for group in [actions.filter { !Self.isSwap($0) }, actions.filter(Self.isSwap)] where searched == 0 {
            for action in orderActions(group, in: state, for: perspective) {
                guard let next = result(of: action, by: perspective, in: state) else { continue }
                searched += 1
                let score = -minimax(next, perspective: perspective.opponent, depth: depth - 1,
                                     alpha: -beta, beta: -alpha, replyLimit: replyLimit)
                if score > alpha { alpha = score }
                if alpha >= beta || searched == replyLimit { break }
            }
        }
        // The engine ends a match without a legal action, so this is a precaution.
        return searched == 0 ? evaluate(state, perspective: perspective) : alpha
    }

    /// One-step capture (or King capture, or mate) check at leaf nodes so stronger bots don't blunder pieces.
    private func quiescence(_ state: MatchState, perspective: PlayerColor) -> Int {
        let standPat = evaluate(state, perspective: perspective)
        guard strength >= 4, state.phase == .play else { return standPat }

        var best = standPat
        var checked = 0
        for action in searchActions(state, for: perspective) where isTactical(action, in: state) {
            if checked == 10 { break }
            guard let next = result(of: action, by: perspective, in: state, testingRepetition: false) else { continue }
            checked += 1
            let score = evaluate(next, perspective: perspective)
            if score > best { best = score }
        }
        return best
    }

    private func isTactical(_ action: Action, in state: MatchState) -> Bool {
        switch action {
        case .move(let m):
            // A quick castle targets its own Rook, so an occupied square is not a capture there.
            return m.flag == .enPassant || m.promotion != nil || (m.flag != .quickCastle && state.position[m.to] != nil)
        case .multiMove:
            return true
        case .ability:
            return !Self.isSwap(action)
        case .draftPick, .draftReroll:
            return false
        }
    }

    private func orderActions(_ actions: [Action], in state: MatchState, for color: PlayerColor) -> [Action] {
        actions.sorted { a, b in
            quickPriority(a, in: state) > quickPriority(b, in: state)
        }
    }

    private func quickPriority(_ action: Action, in state: MatchState) -> Int {
        switch action {
        case .move(let m):
            var p = 0
            if m.flag != .quickCastle, let victim = state.position[m.to] {
                let attacker = state.position[m.from]?.kind ?? .pawn
                p += pieceValue(victim.kind) * 10 - pieceValue(attacker)
            } else if m.flag == .enPassant {
                p += 900
            }
            if let promo = m.promotion { p += pieceValue(promo) * 8 }
            if case .augment = m.origin { p += 120 }
            p += centerBonus(m.to)
            return p
        case .multiMove(let mm):
            var p = 250
            for step in mm.steps where step.flag != .quickCastle {
                // A later step may enter a square an earlier one left, so own pieces don't count.
                if let victim = state.position[step.to], victim.color != state.sideToMove {
                    p += pieceValue(victim.kind) * 8
                } else if step.flag == .enPassant {
                    p += 800
                }
                if let promo = step.promotion { p += pieceValue(promo) * 8 }
                p += centerBonus(step.to)
            }
            return p
        case .ability:
            return 200
        case .draftPick, .draftReroll:
            return 0
        }
    }

    // MARK: - Static evaluation (centipawns)

    private static let heirRankBonus = 25
    /// Per capture towards Necromancer's Toll, while a piece can return.
    private static let soulValue = 40
    /// A broken Glass Cannon shield that will grow back.
    private static let regrowingShieldValue = 60

    public func evaluate(_ state: MatchState, perspective: PlayerColor) -> Int {
        if let outcome = state.outcome {
            if outcome.winner == perspective { return 100_000 }
            if outcome.winner == perspective.opponent { return -100_000 }
            return 0
        }

        var score = 0
        let hasKnightKing = (
            white: state.owned("knightlyMajesty", by: .white) != nil,
            black: state.owned("knightlyMajesty", by: .black) != nil
        )

        var cracked: [Square] = []
        for color in PlayerColor.allCases {
            for owned in state[player: color].augments {
                cracked += engine.catalog.behavior(owned.id)?.crackedSquares(owner: color, state: state) ?? []
            }
        }

        for sq in Square.all {
            guard let piece = state.position[sq] else { continue }
            var val = pieceValue(piece.kind) + positionalBonus(piece, on: sq, knightKing: piece.color == .white ? hasKnightKing.white : hasKnightKing.black)
            if let st = state.statuses[piece.id] {
                val += st.shield * 140
                if st.shield == 0, st.tags[GlassCannon.regrowTag] != nil { val += Self.regrowingShieldValue }
                if st.isHeir {
                    // Plus a little for each rank the Heir has advanced from its start.
                    let advanced = piece.color == .white ? sq.rank - 1 : 6 - sq.rank
                    val += 220 + max(0, advanced) * Self.heirRankBonus
                }
            }
            // About to fall. A King is only pushed aside.
            if piece.kind != .king, cracked.contains(sq) { val /= 2 }
            score += (piece.color == perspective ? val : -val)
        }

        for color in PlayerColor.allCases {
            guard let toll = state.owned(NecromancersToll.id, by: color),
                state[player: color.opponent].captured.contains(where: { NecromancersToll.returnable.contains($0.kind) })
            else { continue }
            let souls = toll.counter(NecromancersToll.soulsKey) * Self.soulValue
            score += color == perspective ? souls : -souls
        }

        if state.rules.isStandard {
            // A small value for giving check. Mates and draws are decided matches, scored above.
            if engine.isInCheck(state, state.sideToMove) {
                score += (state.sideToMove == perspective ? -75 : 75)
            }
        } else if state.kingCaptureBanTurns == 0 {
            // King Capture threat awareness (when anti-frustration ban is not active).
            let side = state.sideToMove
            let other = side.opponent
            if engine.isInCheck(state, other) {
                // The side NOT to move has its king hanging — sideToMove can capture it immediately!
                score += (side == perspective ? 18_000 : -18_000)
            }
            if engine.isInCheck(state, side) {
                // Side to move is in check: minor tactical pressure (can still move/block).
                score += (side == perspective ? -75 : 75)
            }
        }

        // Reward Sixfold Check progress.
        for c in PlayerColor.allCases {
            if let six = state.owned("sixfoldCheck", by: c) {
                let bonus = six.counter(SixfoldCheck.counterKey) * 85
                score += (c == perspective ? bonus : -bonus)
            }
        }

        return score
    }

    private func pieceValue(_ kind: PieceKind) -> Int {
        switch kind {
        case .pawn: return 100
        case .knight: return 320
        case .bishop: return 335
        case .rook: return 500
        case .queen: return 920
        case .king: return 20_000
        }
    }

    private func positionalBonus(_ piece: Piece, on sq: Square, knightKing: Bool) -> Int {
        let rankFromHome = piece.color == .white ? sq.rank : (7 - sq.rank)
        let center = centerBonus(sq)
        switch piece.kind {
        case .pawn:
            return rankFromHome * 12 + center / 2
        case .knight:
            return center * 3
        case .bishop:
            return center * 2 + (rankFromHome > 0 ? 10 : 0)
        case .rook:
            return (rankFromHome == 6 ? 25 : 0) + center / 2
        case .queen:
            return center + (rankFromHome > 1 ? 8 : 0)
        case .king:
            if knightKing { return center * 2 }
            // Keep king tucked near home rank early.
            let edgeSafety = (sq.file <= 2 || sq.file >= 5) ? 18 : -8
            return (rankFromHome <= 1 ? edgeSafety : -rankFromHome * 14)
        }
    }

    private func centerBonus(_ sq: Square) -> Int {
        let df = min(sq.file, 7 - sq.file)
        let dr = min(sq.rank, 7 - sq.rank)
        return (df + dr) * 5
    }
}

/// Fast deterministic PRNG local to BotPlayer.
private struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { self.state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func nextInt(bound: Int) -> Int {
        guard bound > 1 else { return 0 }
        return Int(next() % UInt64(bound))
    }
}
