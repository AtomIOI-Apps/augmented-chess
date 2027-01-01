// The rule engine: a stateless value holding the augment catalog. All functions are pure over
// `MatchState` (or mutate an `inout` copy), so it is safe to share across threads and bots.

public struct ChessEngine: Sendable {
    public let catalog: AugmentCatalog

    public init(catalog: AugmentCatalog = .standard) {
        self.catalog = catalog
    }

    // MARK: Match setup

    public func newMatch(_ config: MatchConfig) throws -> MatchState {
        let position: Position
        do {
            position = try Position(fen: config.startFEN ?? Position.startFEN)
        } catch {
            throw ActionError.badConfig("bad FEN: \(error)")
        }
        if let pool = config.augmentPool {
            for id in pool where catalog.behavior(id) == nil {
                throw ActionError.badConfig("augment \(id) not in catalog")
            }
        }
        let stages = config.draft.stagesAfterFullTurns
        guard stages == stages.sorted(), Set(stages).count == stages.count, stages.allSatisfy({ $0 >= 0 }) else {
            throw ActionError.badConfig("draft stages must be ascending, unique and >= 0")
        }

        // Tier pattern for the whole lobby (mirrored for both players).
        var tierPattern: [AugmentTier] = []
        if !stages.isEmpty {
            let patterns = config.draft.tierPatterns
            var rng = DeterministicRNG(seed: config.seed, purpose: .tierPattern)
            if let i = rng.pickWeighted(patterns.map(\.weight)) { tierPattern = patterns[i].tiers }
            if tierPattern.isEmpty { tierPattern = [.silver] }
        }

        var s = MatchState(
            config: config,
            position: position,
            tiles: Array(repeating: .normal, count: 64),
            statuses: [:],
            players: [PlayerState(clockMs: config.clock?.initialMs), PlayerState(clockMs: config.clock?.initialMs)],
            phase: .play,
            tierPattern: tierPattern,
            nextStageIndex: 0,
            draftHistory: [],
            turnsTaken: 0,
            kingCaptureBanTurns: 0,
            lastEvents: [],
            log: []
        )
        if !openDraftIfDue(&s) { checkStuck(&s) }
        // A first draft with nothing to offer has already added the position.
        if s.rules.isStandard, s.phase == .play, s.positionHistory == nil { _ = countPosition(&s) }
        return s
    }

    // MARK: Queries

    /// Players who may act now (both during a draft until they lock, else the side to move).
    public func actors(_ s: MatchState) -> [PlayerColor] {
        switch s.phase {
        case .over: return []
        case .play: return [s.sideToMove]
        case .draft(let d): return PlayerColor.allCases.filter { !d[$0].locked }
        }
    }

    public func legalActions(_ s: MatchState, for color: PlayerColor) -> [Action] {
        legalActions(s, for: color, includingOptionalMultiMoves: true)
    }

    /// As `legalActions`, but can leave out the multi-step turns the player is free to skip, which
    /// are costly to list. Mandatory ones are always included.
    public func legalActions(_ s: MatchState, for color: PlayerColor, includingOptionalMultiMoves: Bool) -> [Action] {
        switch s.phase {
        case .over:
            return []
        case .draft(let d):
            return draftActions(d, for: color, state: s)
        case .play:
            guard color == s.sideToMove else { return [] }
            var actions: [Action] = []
            let grants = multiMoveGrants(s, color)
            let mandatory = grants.filter(\.mandatory)
            var multi: [Action] = []
            for g in (mandatory.isEmpty ? (includingOptionalMultiMoves ? grants : []) : mandatory) {
                multi += enumerateMultiMoves(g, state: s, color: color).map { .multiMove(MultiMove(source: g.source, steps: $0)) }
            }
            if mandatory.isEmpty || multi.isEmpty {
                actions += legalMoves(s, for: color).map { .move($0) }
            }
            actions += multi
            actions += abilityActions(s, color).map { .ability($0) }
            return actions
        }
    }

    /// Cheap "has at least one action" (stuck check).
    public func hasLegalAction(_ s: MatchState, for color: PlayerColor) -> Bool {
        switch s.phase {
        case .over: return false
        case .draft: return !legalActions(s, for: color).isEmpty
        case .play:
            guard color == s.sideToMove else { return false }
            if s.rules.isStandard { return hasLegalTurn(s, for: color) }
            if !legalMoves(s, for: color, limit: 1).isEmpty { return true }
            return !abilityActions(s, color).isEmpty
        }
    }

    /// The multi-step turns `color` may take but does not have to (none while a mandatory grant
    /// exists). `source` narrows the list to one augment; `limit` stops the search early.
    public func optionalMultiMoves(
        _ s: MatchState, for color: PlayerColor, source: AugmentID? = nil, limit: Int = .max
    ) -> [MultiMove] {
        guard s.phase == .play, color == s.sideToMove else { return [] }
        let grants = multiMoveGrants(s, color)
        guard !grants.contains(where: \.mandatory) else { return [] }
        var out: [MultiMove] = []
        for g in grants where source == nil || g.source == source {
            guard out.count < limit else { break }
            out += enumerateMultiMoves(g, state: s, color: color, limit: limit - out.count)
                .map { MultiMove(source: g.source, steps: $0) }
        }
        return out
    }

    /// The squares among `origins` whose piece could have made step number `step` of `action` instead,
    /// after the same steps before it and onto the same square. `action` is legal in `s`. The same
    /// answer as looking through `legalActions`, without judging any other turn.
    public func legalOrigins(
        among origins: [Square], step: Int = 0, of action: Action, by color: PlayerColor, in s: MatchState
    ) -> [Square] {
        guard s.phase == .play, color == s.sideToMove, !origins.isEmpty else { return [] }
        switch action {
        case .move(let played):
            let rivals = (s.rules.isStandard ? candidateMoves(s, for: color) : legalMoves(s, for: color))
                .filter { $0.to == played.to && origins.contains($0.from) }
            return origins.filter { origin in
                rivals.contains { $0.from == origin && (!s.rules.isStandard || isLegalTurn(.move($0), by: color, in: s)) }
            }
        case .multiMove(let played):
            guard played.steps.indices.contains(step) else { return [] }
            let grants = multiMoveGrants(s, color).filter { $0.source == played.source }
            return origins.filter { origin in
                grants.contains { grant in
                    !enumerateMultiMoves(grant, state: s, color: color, limit: 1) { index, move in
                        if index < step { return move == played.steps[index] }
                        return index > step || (move.from == origin && move.to == played.steps[step].to)
                    }.isEmpty
                }
            }
        case .ability, .draftPick, .draftReroll:
            return []
        }
    }

    func multiMoveGrants(_ s: MatchState, _ c: PlayerColor) -> [MultiMoveGrant] {
        s[player: c].augments.flatMap { catalog.behavior($0.id)?.multiMoveGrants(owner: c, state: s) ?? [] }
    }

    func abilityActions(_ s: MatchState, _ c: PlayerColor) -> [AbilityActivation] {
        let all = candidateAbilities(s, c)
        return s.rules.isStandard ? all.filter { isLegalTurn(.ability($0), by: c, in: s) } : all
    }

    /// The abilities the cards offer. With standard endings the whole turn still has to be judged.
    func candidateAbilities(_ s: MatchState, _ c: PlayerColor) -> [AbilityActivation] {
        s[player: c].augments.flatMap { owned -> [AbilityActivation] in
            guard let b = catalog.behavior(owned.id) else { return [] }
            return b.abilities(owner: c, state: s, engine: self).filter { $0.source == owned.id }
        }
    }

    /// The moves (with the moving piece) allowed as step number `step` of a grant's turn. With
    /// standard endings these are candidates: `isLegalStep` has the last word.
    func stepMoves(
        _ g: MultiMoveGrant, _ s: MatchState, step: Int, used: [PieceID], color: PlayerColor
    ) -> [(move: Move, piece: PieceID)] {
        let allowKC = g.kingCaptureAllowed[min(step, g.kingCaptureAllowed.count - 1)] && s.kingCaptureBanTurns == 0
        let moves = s.rules.isStandard
            ? candidateMoves(s, for: color) : legalMoves(s, for: color, kingCaptureAllowed: allowKC)
        return moves.compactMap { m in
            guard let p = s.position[m.from] else { return nil }
            if let kinds = g.pieceKinds, !kinds.contains(p.kind) { return nil }
            if g.distinctPieces, used.contains(p.id) { return nil }
            return (m, p.id)
        }
    }

    /// - judgingLastStep: false leaves out the last test of standard endings, whether the whole turn
    ///   keeps the own King safe. For searches, which try only a few of the turns.
    /// - wanted: leaves out a move as step number `index` before it is judged.
    func enumerateMultiMoves(
        _ g: MultiMoveGrant, state: MatchState, color: PlayerColor, limit: Int = .max, judgingLastStep: Bool = true,
        where wanted: ((_ index: Int, _ move: Move) -> Bool)? = nil
    ) -> [[Move]] {
        var out: [[Move]] = []
        func rec(_ s: MatchState, _ step: Int, _ used: [PieceID], _ prefix: [Move]) {
            if step == g.steps {
                out.append(prefix)
                return
            }
            for (m, id) in stepMoves(g, s, step: step, used: used, color: color) {
                if out.count >= limit { return }
                if let wanted, !wanted(step, m) { continue }
                if state.rules.isStandard, judgingLastStep || step < g.steps - 1,
                    !isLegalStep(m, after: prefix, of: g, from: state, color: color)
                { continue }
                // Nothing follows the last step, so there is no position to work out.
                if step == g.steps - 1 {
                    out.append(prefix + [m])
                    continue
                }
                var c = s
                resolveStep(m, mover: color, state: &c, runTriggers: true)
                if c.isOver {
                    out.append(prefix + [m])
                } else {
                    rec(c, step + 1, used + [id], prefix + [m])
                }
            }
        }
        rec(state, 0, [], [])
        return out
    }

    /// `enumerateMultiMoves(g, ...).contains(steps)`, by walking only those steps.
    private func isSequence(_ steps: [Move], of g: MultiMoveGrant, state: MatchState, color: PlayerColor) -> Bool {
        var s = state
        var used: [PieceID] = []
        for (i, m) in steps.enumerated() {
            guard i < g.steps,
                let id = stepMoves(g, s, step: i, used: used, color: color).first(where: { $0.move == m })?.piece
            else { return false }
            if state.rules.isStandard,
                !isLegalStep(m, after: Array(steps[..<i]), of: g, from: state, color: color)
            { return false }
            resolveStep(m, mover: color, state: &s, runTriggers: true)
            // A step that ends the match ends the sequence too.
            if s.isOver { return i == steps.count - 1 }
            used.append(id)
        }
        return steps.count == g.steps
    }

    /// Same verdict as `legalActions(s, for: color).contains(action)` in the play phase, without
    /// listing every multi-step turn. Any change to `legalActions` must be mirrored here.
    func isLegalPlayAction(_ action: Action, by color: PlayerColor, in s: MatchState) -> Bool {
        switch action {
        case .move(let m):
            let blocked = multiMoveGrants(s, color).contains {
                $0.mandatory && !enumerateMultiMoves($0, state: s, color: color, limit: 1).isEmpty
            }
            if blocked { return false }
            if s.rules.isStandard {
                return candidateMoves(s, for: color).contains(m) && isLegalTurn(action, by: color, in: s)
            }
            return legalMoves(s, for: color).contains(m)
        case .multiMove(let mm):
            let grants = multiMoveGrants(s, color)
            let mandatory = grants.filter(\.mandatory)
            return (mandatory.isEmpty ? grants : mandatory).contains {
                $0.source == mm.source && isSequence(mm.steps, of: $0, state: s, color: color)
            }
        case .ability(let a):
            return abilityActions(s, color).contains(a)
        case .draftPick, .draftReroll:
            return false
        }
    }

    // MARK: Applying actions

    /// Validates and applies `action` for `color`. `elapsedMs` is the thinking time the host
    /// measured for this action (charged to the clock in play, to the draft timer in drafts).
    public func apply(_ action: Action, by color: PlayerColor, elapsedMs: Int = 0, to s: inout MatchState) throws {
        switch s.phase {
        case .over:
            throw ActionError.gameOver
        case .draft:
            guard action.isDraftAction else { throw ActionError.wrongPhase }
            guard legalActions(s, for: color).contains(action) else { throw ActionError.illegal(action) }
            s.log.append(.action(color, action, elapsedMs: elapsedMs))
            applyDraftAction(action, by: color, elapsedMs: max(0, elapsedMs), state: &s)
        case .play:
            guard !action.isDraftAction else { throw ActionError.wrongPhase }
            guard color == s.sideToMove else { throw ActionError.notYourTurn }
            guard isLegalPlayAction(action, by: color, in: s) else { throw ActionError.illegal(action) }
            s.log.append(.action(color, action, elapsedMs: elapsedMs))
            applyPlayAction(action, by: color, elapsedMs: max(0, elapsedMs), state: &s)
        }
    }

    /// Non-mutating convenience.
    public func applying(_ action: Action, by color: PlayerColor, elapsedMs: Int = 0, to s: MatchState) throws -> MatchState {
        var c = s
        try apply(action, by: color, elapsedMs: elapsedMs, to: &c)
        return c
    }

    /// Host-reported timer expiry. Draft: auto-pick (ruling 16). Play: the side to move loses on
    /// time (timed matches only). Returns false if nothing happened.
    @discardableResult
    public func timeout(_ color: PlayerColor, state s: inout MatchState) -> Bool {
        switch s.phase {
        case .over:
            return false
        case .draft(var d):
            guard !d[color].locked else { return false }
            s.log.append(.timeout(color))
            s.effects = nil
            autoPick(&d, color, s.rules)
            s.phase = .draft(d)
            resolveDraftIfReady(&s)
            return true
        case .play:
            guard color == s.sideToMove, s[player: color].clockMs != nil else { return false }
            s.log.append(.timeout(color))
            s.effects = nil
            loseOnTime(color, state: &s)
            return true
        }
    }

    /// Finds the legal action that moves `from`→`to` (UI tap-tap / drag). Prefers classic moves.
    public func resolveMove(_ s: MatchState, from: Square, to: Square, promotion: PieceKind? = nil) -> Action? {
        let candidates = legalActions(s, for: s.sideToMove, includingOptionalMultiMoves: false).filter {
            if case .move(let m) = $0 { return m.from == from && m.to == to && m.promotion == promotion }
            return false
        }
        return candidates.first { if case .move(let m) = $0 { return m.origin == .classic } else { return false } }
            ?? candidates.first
    }

    func applyPlayAction(_ action: Action, by mover: PlayerColor, elapsedMs: Int, state s: inout MatchState) {
        s.effects = nil
        // Clock: charge thinking time; flag fall loses before the move resolves.
        if s.config.clock != nil, var remaining = s[player: mover].clockMs {
            remaining -= elapsedMs
            if remaining <= 0 {
                loseOnTime(mover, state: &s)
                return
            }
            s[player: mover].clockMs = remaining
        }

        let endsTurn = resolveTurn(action, mover: mover, incrementMs: s.config.clock?.incrementMs, state: &s)
        if s.isOver { return }
        if endsTurn {
            settle(mover: mover, state: &s)
        } else {
            checkStuck(&s)
        }
    }

    /// Everything a turn does to the position, up to the change of sides. No log, no test for the end
    /// of the match and no draft, and the clock only gets an increment that is passed in, so it can
    /// also be used to try an action out. Returns false if the turn goes on.
    /// - counting: keep the fifty-move counter and the position history of standard endings right.
    ///   Not needed to find out whether a turn is legal.
    @discardableResult
    func resolveTurn(
        _ action: Action, mover: PlayerColor, incrementMs: Int? = nil, counting: Bool = true,
        state s: inout MatchState
    ) -> Bool {
        let before = counting && s.rules.isStandard ? (position: s.position, tiles: s.tiles) : nil
        s.effects = nil
        let endsTurn = resolveAction(action, mover: mover, state: &s)
        if s.isOver { return endsTurn }
        if endsTurn {
            if let incrementMs, let r = s[player: mover].clockMs { s[player: mover].clockMs = r + incrementMs }
            resolveTurnEnd(mover: mover, state: &s)
        }
        if let before {
            countProgress(since: before.position, tiles: before.tiles, endsTurn: endsTurn, state: &s)
        }
        return endsTurn
    }

    /// The steps or the ability, and what cards add to them. Returns false if the turn goes on.
    private func resolveAction(_ action: Action, mover: PlayerColor, state s: inout MatchState) -> Bool {
        s.lastEvents = []
        var endsTurn = true
        switch action {
        case .move(let m):
            s.lastEvents.append(resolveStep(m, mover: mover, state: &s, runTriggers: true))
        case .multiMove(let mm):
            for (i, m) in mm.steps.enumerated() {
                if i > 0 {
                    s.report(.extraMove, owner: mover, source: mm.source, square: m.from, piece: s.position[m.from])
                }
                s.lastEvents.append(resolveStep(m, mover: mover, state: &s, runTriggers: true))
                if s.isOver { break }
            }
        case .ability(let a):
            endsTurn = a.endsTurn
            if endsTurn { s.position.enPassant = nil }
            catalog.behavior(a.source)?.resolveAbility(a, owner: mover, state: &s, engine: self)
        case .draftPick, .draftReroll:
            preconditionFailure("draft action in play phase")
        }
        if s.isOver { return endsTurn }

        for owner in [mover, mover.opponent] {
            for owned in s[player: owner].augments {
                catalog.behavior(owned.id)?.afterAction(action, mover: mover, owner: owner, state: &s)
                if s.isOver { return endsTurn }
            }
        }
        return endsTurn
    }

    /// Resolves one step (spec §4 stage 4 for a single movement). Priority: King Capture ends the
    /// match at once (tier 1); a Capture Shield absorbs the capture and bounces the attacker
    /// (tier 3); otherwise a normal move/capture. Does not end the turn.
    @discardableResult
    public func resolveStep(_ m: Move, mover: PlayerColor, state s: inout MatchState, runTriggers: Bool) -> StepEvent {
        guard let piece = s.position[m.from], piece.color == mover else {
            preconditionFailure("resolveStep: no \(mover) piece on \(m.from) for \(m)\n\(s.position.ascii)")
        }
        let dir = mover.pawnDirection
        var captureSq: Square? = nil
        if m.flag == .enPassant {
            captureSq = m.to.offset(0, -dir)
        } else if let t = s.position[m.to], t.color != mover {
            captureSq = m.to
        }
        var ev = StepEvent(mover: mover, move: m, pieceID: piece.id, pieceKind: piece.kind, landedOn: m.to)

        if let csq = captureSq, let victim = s.position[csq], s.status(of: victim.id).shield > 0,
            victim.kind != .king || s.rules.shieldsProtectKing
        {
            // Tier 3: Capture Shield absorbs. Attacker bounces; its turn still ends normally.
            s.updateStatus(victim.id) { $0.shield -= 1 }
            s.report(.shieldBroken, owner: victim.color, square: csq, piece: victim)
            var landing = m.from
            if s.rules.shieldBounce == .slidersStopBeforeTarget, m.motion == .slide {
                let df = (m.to.file - m.from.file).signum()
                let dr = (m.to.rank - m.from.rank).signum()
                if let before = m.to.offset(-df, -dr), before != m.from, s.position[before] == nil,
                    !s.tiles[before.index].blocksMovement
                {
                    landing = before
                }
            }
            if landing != m.from {
                s.position[m.from] = nil
                s.position[landing] = piece
                s.position.clearCastlingRights(touching: m.from)
            }
            s.position.enPassant = nil
            s.position.halfmoveClock += 1
            ev.shieldAbsorbed = true
            ev.shieldedPiece = victim.id
            ev.landedOn = landing
        } else {
            if let csq = captureSq, let victim = s.position[csq] {
                s.position[csq] = nil
                s[player: mover].captured.append(victim)
                s.statuses[victim.id] = nil
                ev.captured = victim
                ev.capturedOn = csq
            }
            var moved = piece
            if let promo = m.promotion {
                moved.kind = promo
                // An Heir's mark ends with its promotion, also when this move ends the match.
                s.updateStatus(moved.id) { $0.isHeir = false }
            }
            let home = mover.homeRank
            if m.flag == .quickCastle {
                // `m.to` holds our own Rook: both pieces are lifted before either lands.
                let rook = s.position[m.to]
                let dest = Self.quickCastleDestinations(king: m.from, rook: m.to)
                s.position[m.from] = nil
                s.position[m.to] = nil
                s.position[dest.king] = moved
                s.position[dest.rook] = rook
                s.position.castling.remove(.both(mover))
                ev.landedOn = dest.king
            } else {
                s.position[m.from] = nil
                s.position[m.to] = moved
            }
            if m.flag == .castleKingside {
                let r = s.position[Square(file: 7, rank: home)!]
                s.position[Square(file: 7, rank: home)!] = nil
                s.position[Square(file: 5, rank: home)!] = r
            } else if m.flag == .castleQueenside {
                let r = s.position[Square(file: 0, rank: home)!]
                s.position[Square(file: 0, rank: home)!] = nil
                s.position[Square(file: 3, rank: home)!] = r
            }
            s.position.enPassant = m.flag == .doublePush ? m.from.offset(0, dir) : nil
            s.position.halfmoveClock = (piece.kind == .pawn || ev.captured != nil) ? 0 : s.position.halfmoveClock + 1
            s.position.clearCastlingRights(touching: m.from)
            s.position.clearCastlingRights(touching: m.to)
        }

        // Tier 1: King Capture wins immediately; nothing else resolves.
        if let v = ev.captured, v.kind == .king {
            s.finish(winner: mover, reason: .kingCaptured)
            return ev
        }
        if runTriggers {
            for owner in [mover, mover.opponent] {
                for owned in s[player: owner].augments {
                    catalog.behavior(owned.id)?.afterStep(ev, owner: owner, state: &s)
                    if s.isOver { return ev }
                }
            }
        }
        return ev
    }

    /// End-of-turn (tier 4): active player's hooks → defender's hooks → environment, then the
    /// change of sides.
    private func resolveTurnEnd(mover: PlayerColor, state s: inout MatchState) {
        for i in s[player: mover].augments.indices {
            if s[player: mover].augments[i].cooldown > 0 { s.players[mover.rawValue].augments[i].cooldown -= 1 }
        }
        for owner in [mover, mover.opponent] {
            for owned in s[player: owner].augments {
                catalog.behavior(owned.id)?.endOfTurn(mover: mover, owner: owner, state: &s, engine: self)
                if s.isOver { return }
            }
        }
        for owner in [mover, mover.opponent] {
            for owned in s[player: owner].augments {
                catalog.behavior(owned.id)?.environmentPhase(mover: mover, owner: owner, state: &s, engine: self)
                if s.isOver { return }
            }
        }

        passTurn(from: mover, state: &s)
    }

    /// Counts the turn, clears expired tiles and changes the side to move.
    func passTurn(from mover: PlayerColor, state s: inout MatchState) {
        s.turnsTaken += 1
        for i in 0..<64 {
            guard let e = s.tiles[i].expiresAtTurn, s.turnsTaken >= e else { continue }
            s.placeTile(.normal, at: Square(index: i), owner: s.tiles[i].owner ?? mover)
        }
        if s.kingCaptureBanTurns > 0 { s.kingCaptureBanTurns -= 1 }
        s.position.sideToMove = mover.opponent
        if mover == .black { s.position.fullmoveNumber += 1 }
    }

    /// What a finished turn means for the match: draw bound, draft schedule and the stuck-player
    /// check. Standard endings have their own order.
    private func settle(mover: PlayerColor, state s: inout MatchState) {
        if s.rules.isStandard {
            settleStandard(mover: mover, state: &s)
            return
        }
        if let maxPlies = s.rules.maxPlies, s.turnsTaken >= maxPlies {
            s.finish(winner: nil, reason: .maxPlies)
            return
        }
        if openDraftIfDue(&s) { return }
        checkStuck(&s)
    }

    /// Ruling 14 (and classic mate/stalemate when check legality is on).
    func checkStuck(_ s: inout MatchState) {
        guard case .play = s.phase else { return }
        let c = s.sideToMove
        guard !hasLegalAction(s, for: c) else { return }
        if s.rules.enforceCheckLegality && isInCheck(s, c) {
            s.finish(winner: c.opponent, reason: .checkmate)
        } else if s.rules.stuckPlayerLoses {
            s.finish(winner: c.opponent, reason: s.rules.enforceCheckLegality ? .stalemate : .noLegalAction)
        } else {
            s.finish(winner: nil, reason: s.rules.enforceCheckLegality ? .stalemate : .noLegalAction)
        }
    }

    // MARK: Replay

    /// Rebuilds a match from its config and log. Throws if any entry is illegal.
    public func replay(config: MatchConfig, log: [LogEntry]) throws -> MatchState {
        var s = try newMatch(config)
        for entry in log {
            switch entry {
            case .action(let c, let a, let ms):
                try apply(a, by: c, elapsedMs: ms, to: &s)
            case .timeout(let c):
                guard timeout(c, state: &s) else { throw ActionError.invalidTimeout(c) }
            }
        }
        return s
    }
}
