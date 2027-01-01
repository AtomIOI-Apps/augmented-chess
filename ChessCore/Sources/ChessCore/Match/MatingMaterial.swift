// Who can still give mate (rules 3): for the draw by insufficient material and for a flag that falls.

extension ChessEngine {
    /// Another draft can still add pieces.
    func draftStillToCome(_ s: MatchState) -> Bool {
        s.nextStageIndex < s.config.draft.stagesAfterFullTurns.count
    }

    /// Whether `color` has the pieces or the cards to give mate. A King alone, with one Bishop, with
    /// one Knight, or with two Knights against a lone King does not count, unless a card helps.
    func canMate(_ color: PlayerColor, in s: MatchState) -> Bool {
        var bishops = 0
        var knights = 0
        var enemies = 0
        for case let piece? in s.position.board where piece.kind != .king {
            if piece.color != color {
                enemies += 1
                continue
            }
            switch piece.kind {
            case .bishop: bishops += 1
            case .knight: knights += 1
            default: return true
            }
        }
        let own = bishops + knights
        if own > 2 || (own == 2 && (bishops > 0 || enemies > 0)) { return true }

        let player = s[player: color]
        if let card = player.augment(Reinforcements.id), card.counter(Reinforcements.waitingKey) > 0 { return true }

        let monarch = player.owns(AscendedMonarch.id)
        if own > 0 || monarch {
            if own > 0 && monarch { return true }
            if s.tiles.contains(where: { $0.kind == .void }) { return true }
            // An Ascended Monarch gives check alone, from two squares away.
            if player.owns(SixfoldCheck.id) { return true }
        }
        if let card = player.augment(NecromancersToll.id) {
            let goal = max(1, catalog.definition(card.id)?.param("captures", default: 4) ?? 4)
            let fallen = s[player: color.opponent].captured.contains { NecromancersToll.returnable.contains($0.kind) }
            if fallen, card.counter(NecromancersToll.soulsKey) + enemies >= goal { return true }
        }
        return knights == 2 && (player.owns(DoubleTime.id) || player.owns(PhantomCavalry.id))
    }

    /// Nobody can mate any more and no draft can change that. As long as the side to move can give
    /// mate at once, the game goes on.
    func isInsufficientMaterial(_ s: MatchState) -> Bool {
        !draftStillToCome(s) && !canMate(.white, in: s) && !canMate(.black, in: s) && !canMateNow(s)
    }

    /// Looks at the finished turn only and never settles it: settling asks for the material again.
    private func canMateNow(_ s: MatchState) -> Bool {
        let color = s.sideToMove
        return legalActions(s, for: color).contains { action in
            guard let after = resultIfLegal(action, by: color, in: s), after.sideToMove != color else { return false }
            return isInCheck(after, color.opponent) && !hasLegalAction(after, for: color.opponent)
        }
    }

    /// `color` has no time left. With standard endings that is only a draw if the opponent could not
    /// have won.
    func loseOnTime(_ color: PlayerColor, state s: inout MatchState) {
        s[player: color].clockMs = 0
        if s.rules.isStandard, !draftStillToCome(s), !canMate(color.opponent, in: s) {
            s.finish(winner: nil, reason: .timeoutInsufficientMaterial)
        } else {
            s.finish(winner: color.opponent, reason: .timeout)
        }
    }
}
