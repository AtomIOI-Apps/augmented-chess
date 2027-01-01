// Random-legal-action driver shared by `chess-sim fuzz` and the test suite.

import ChessCore

public struct RandomGameReport {
    public var state: MatchState
    public var violations: [String]
    public var shieldBlocks: Int
    /// How often each effect was reported (only counted when `checkInvariants`).
    public var effectCounts: [GameEffect.Kind: Int] = [:]
}

public enum RandomGame {
    /// Plays one game choosing uniformly among legal actions (including draft picks/rerolls,
    /// abilities and multi-step turns), with occasional host timeouts. Config is varied from the
    /// seed. Invariants are checked after every action when `checkInvariants`.
    /// - rules: play exactly these (with `maxPlies`) instead of varying them.
    public static func play(
        engine: ChessEngine, seed: UInt64, maxPlies: Int, checkInvariants: Bool = true, rules fixed: RuleConfig? = nil
    ) -> RandomGameReport {
        var rules = RuleConfig()
        rules.maxPlies = maxPlies
        var picker = DeterministicRNG(seed: MatchSeed(seed), purpose: .simulation)
        if picker.nextInt(below: 10) == 0 { rules.enforceCheckLegality = true }
        if picker.nextInt(below: 4) == 0 { rules.sixfoldDoubleCheckCountsOnce = false }
        if picker.nextInt(below: 4) == 0 { rules.shieldBounce = .alwaysOrigin }
        if picker.nextInt(below: 4) == 0 { rules.shieldsProtectKing = false }
        if picker.nextInt(below: 4) == 0 { rules.castlingIgnoresAttackedSquares = false }
        if let fixed {
            rules = fixed
            rules.maxPlies = maxPlies
        }
        let timed = picker.nextInt(below: 3) == 0
        let config = MatchConfig(
            seed: MatchSeed(seed), rules: rules, clock: timed ? ClockConfig(initialMs: 60_000, incrementMs: 1_000) : nil)
        var violations: [String] = []
        var shieldBlocks = 0
        var effectCounts: [GameEffect.Kind: Int] = [:]
        var s: MatchState
        do {
            s = try engine.newMatch(config)
        } catch {
            return RandomGameReport(state: try! engine.newMatch(MatchConfig()), violations: ["newMatch threw \(error)"], shieldBlocks: 0)
        }
        if checkInvariants { violations += engine.invariantViolations(s) }

        var steps = 0
        while !s.isOver {
            steps += 1
            if steps > maxPlies * 20 + 200 {
                violations.append("no termination after \(steps) actions")
                break
            }
            guard let actor = picker.pick(engine.actors(s)) else {
                violations.append("not over but no actors")
                break
            }
            let before = checkInvariants ? BoardPicture(s) : nil
            var moved = false
            if s.draft != nil, picker.nextInt(below: 40) == 0 {
                engine.timeout(actor, state: &s)
            } else {
                let actions = engine.legalActions(s, for: actor)
                guard let action = picker.pick(actions) else {
                    violations.append("\(actor) has no legal actions")
                    break
                }
                let elapsed = timed ? picker.nextInt(below: 3_000) : (s.draft != nil ? picker.nextInt(below: 12_000) : 0)
                do {
                    try engine.apply(action, by: actor, elapsedMs: elapsed, to: &s)
                } catch {
                    violations.append("legal action \(action) rejected: \(error)")
                    break
                }
                // A flag fall ends the match before the move, leaving the old `lastEvents`.
                moved = !action.isDraftAction && s.outcome?.reason.isFlagFall != true
                if !action.isDraftAction { shieldBlocks += s.lastEvents.filter(\.shieldAbsorbed).count }
            }
            if checkInvariants {
                if var picture = before {
                    picture.repaint(events: moved ? s.lastEvents : [], effects: s.lastEffects, turnsTaken: s.turnsTaken)
                    if picture != BoardPicture(s) {
                        violations.append(
                            "turn \(s.turnsTaken): repaint differs: \(s.lastEvents.map(\.move)) \(s.lastEffects) | \(s.position.fen)")
                    }
                    for effect in s.lastEffects { effectCounts[effect.kind, default: 0] += 1 }
                }
                for v in engine.invariantViolations(s) {
                    violations.append("turn \(s.turnsTaken): \(v) | \(s.position.fen)")
                }
            }
        }
        return RandomGameReport(
            state: s, violations: violations, shieldBlocks: shieldBlocks, effectCounts: effectCounts)
    }
}
