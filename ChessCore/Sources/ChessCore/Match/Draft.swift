// TFT-style draft: mirrored tier per stage, 3 offers + 1 reroll per slot, simultaneous blind pick.

extension ChessEngine {
    /// Augment ids eligible for `tier` that `color` doesn't own yet, in pool order (pre-shuffle).
    public func draftCandidates(_ s: MatchState, tier: AugmentTier, for color: PlayerColor) -> [AugmentID] {
        draftCandidates(s, tier: tier, for: color, stage: s.draft?.stage ?? s.nextStageIndex)
    }

    /// `stage` is the draft being offered; `openDraftIfDue` passes it because `nextStageIndex`
    /// has already moved past it.
    func draftCandidates(_ s: MatchState, tier: AugmentTier, for color: PlayerColor, stage: Int) -> [AugmentID] {
        let hasLaterDraft = stage + 1 < s.config.draft.stagesAfterFullTurns.count
        let pool = s.config.augmentPool ?? catalog.ids
        var seen = Set<AugmentID>()
        return pool.filter { id in
            guard seen.insert(id).inserted, let def = catalog.definition(id) else { return false }
            return def.enabled && def.tier == tier && !s[player: color].owns(id)
                && (hasLaterDraft || !def.requiresLaterDraft)
        }
    }

    /// Opens the next draft if `turnsTaken` reached its milestone. Returns true if a draft is now
    /// open (the caller must not run the stuck check until it resolves).
    func openDraftIfDue(_ s: inout MatchState) -> Bool {
        let stages = s.config.draft.stagesAfterFullTurns
        guard s.nextStageIndex < stages.count, s.turnsTaken % 2 == 0,
            s.turnsTaken / 2 == stages[s.nextStageIndex]
        else { return false }
        let stage = s.nextStageIndex
        s.nextStageIndex += 1
        let tier = s.tierPattern.isEmpty ? .silver : s.tierPattern[min(stage, s.tierPattern.count - 1)]
        var players: [PlayerDraft] = []
        for color in PlayerColor.allCases {
            var candidates = draftCandidates(s, tier: tier, for: color, stage: stage)
            var rng = DeterministicRNG(seed: s.config.seed, purpose: .draftOffers, stage, color.rawValue)
            rng.shuffle(&candidates)
            let n = min(max(0, s.config.draft.offersPerStage), candidates.count)
            let offers = candidates.prefix(n).map { DraftSlot(current: $0) }
            players.append(
                PlayerDraft(
                    offers: Array(offers), deck: Array(candidates.dropFirst(n)), seen: Array(candidates.prefix(n)),
                    pick: nil, locked: n == 0))
        }
        s.phase = .draft(DraftState(stage: stage, tier: tier, players: players))
        resolveDraftIfReady(&s)
        return s.draft != nil
    }

    func draftActions(_ d: DraftState, for color: PlayerColor, state s: MatchState) -> [Action] {
        let pd = d[color]
        guard !pd.locked else { return [] }
        var out: [Action] = pd.offers.indices.map { .draftPick(slot: $0) }
        if !pd.deck.isEmpty {
            for (i, slot) in pd.offers.enumerated()
            where slot.rerollsUsed < s.config.draft.rerollsPerSlot || s[player: color].bonusRerolls > 0 {
                out.append(.draftReroll(slot: i))
            }
        }
        return out
    }

    func autoPick(_ d: inout DraftState, _ color: PlayerColor, _ rules: RuleConfig) {
        var pd = d[color]
        guard !pd.locked else { return }
        if !pd.offers.isEmpty {
            let slot = min(max(0, rules.draftTimeoutPickSlot), pd.offers.count - 1)
            pd.pick = pd.offers[slot].current
        }
        pd.locked = true
        pd.timedOut = true
        d[color] = pd
    }

    func applyDraftAction(_ action: Action, by color: PlayerColor, elapsedMs: Int, state s: inout MatchState) {
        guard case .draft(var d) = s.phase else { return }
        s.effects = nil
        d[color].elapsedMs += elapsedMs
        if d[color].elapsedMs > s.rules.draftTimeLimitMs {
            // Acted after the 25 s timer ran out: the timeout auto-pick stands (ruling 16).
            autoPick(&d, color, s.rules)
        } else {
            var pd = d[color]
            switch action {
            case .draftReroll(let slot):
                if pd.offers[slot].rerollsUsed >= s.config.draft.rerollsPerSlot {
                    s[player: color].bonusRerolls -= 1 // ruling 15: free extra reroll on any slot
                }
                let next = pd.deck.removeFirst()
                pd.offers[slot].current = next
                pd.offers[slot].rerollsUsed += 1
                pd.seen.append(next)
            case .draftPick(let slot):
                pd.pick = pd.offers[slot].current
                pd.locked = true
            default:
                break
            }
            d[color] = pd
        }
        s.phase = .draft(d)
        resolveDraftIfReady(&s)
    }

    /// Once both players have locked: reveal simultaneously, acquire (White's hook first), resume
    /// play with the anti-frustration King-capture ban.
    func resolveDraftIfReady(_ s: inout MatchState) {
        guard case .draft(let d) = s.phase, d.players.allSatisfy(\.locked) else { return }
        for color in PlayerColor.allCases {
            if let id = d[color].pick { s[player: color].augments.append(OwnedAugment(id: id, stage: d.stage)) }
        }
        s.draftHistory.append(
            DraftRecord(stage: d.stage, tier: d.tier, picks: d.players.map(\.pick), afterTurns: s.turnsTaken))
        s.phase = .play
        s.kingCaptureBanTurns = max(s.kingCaptureBanTurns, s.rules.antiFrustrationPlayerTurns)
        // `lastEvents` still holds the move that opened the draft, so draft effects are set to step 0.
        let first = s.lastEffects.count
        for color in PlayerColor.allCases {
            guard let id = d[color].pick else { continue }
            s.report(.cardAcquired, owner: color, source: id)
            if let b = catalog.behavior(id) {
                var rng = DeterministicRNG(
                    seed: s.config.seed, purpose: .augmentAcquire, d.stage, color.rawValue, id.stableHash)
                b.onAcquire(owner: color, state: &s, rng: &rng)
            }
            for i in first..<s.lastEffects.count { s.effects?[i].step = 0 }
            if s.isOver { return }
        }
        if s.rules.isStandard {
            s.positionHistory = nil
            s.position.halfmoveClock = 0
        }
        // Ruling with standard endings, kept in this one place: the new cards can give mate or
        // stalemate to the side to move.
        checkStuck(&s)
        if s.rules.isStandard { resumeAfterDraft(&s) }
    }
}
