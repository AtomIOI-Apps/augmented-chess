// Structural invariants checked by tests and the fuzzer after every action.

extension ChessEngine {
    /// Returns human-readable violations (empty = healthy).
    public func invariantViolations(_ s: MatchState) -> [String] {
        var v: [String] = []
        let pos = s.position
        if pos.board.count != 64 { v.append("board has \(pos.board.count) squares") }
        if s.tiles.count != 64 { v.append("tiles has \(s.tiles.count) entries") }
        if s.players.count != 2 { v.append("players has \(s.players.count) entries") }

        var ids = Set<PieceID>()
        var kings = [0, 0]
        for sq in Square.all {
            guard let p = pos[sq] else { continue }
            if !ids.insert(p.id).inserted { v.append("duplicate piece id \(p.id) at \(sq)") }
            if p.id <= 0 || p.id >= pos.nextPieceID { v.append("piece id \(p.id) out of range at \(sq)") }
            if p.kind == .king { kings[p.color.rawValue] += 1 }
            if p.kind == .pawn, sq.rank == 0 || sq.rank == 7 { v.append("pawn on back rank \(sq)") }
            if s.tiles[sq.index].blocksMovement { v.append("piece \(p) on \(s.tiles[sq.index].kind) tile \(sq)") }
        }

        let kingCaptured = s.outcome?.reason == .kingCaptured
        if kingCaptured, s.rules.isStandard { v.append("king captured with standard endings") }
        for c in PlayerColor.allCases {
            let n = kings[c.rawValue]
            if kingCaptured, s.outcome?.winner == c.opponent {
                if n != 0 { v.append("\(c) king captured but \(n) king(s) remain") }
            } else if n != 1 {
                v.append("\(c) has \(n) kings")
            }
        }

        for c in PlayerColor.allCases {
            let home = c.homeRank
            let kingHome = pos[Square(file: 4, rank: home)!].map { $0.kind == .king && $0.color == c } ?? false
            if pos.castling.contains(.kingside(c)) {
                let rook = pos[Square(file: 7, rank: home)!].map { $0.kind == .rook && $0.color == c } ?? false
                if !kingHome || !rook { v.append("\(c) kingside castling right without king/rook at home") }
            }
            if pos.castling.contains(.queenside(c)) {
                let rook = pos[Square(file: 0, rank: home)!].map { $0.kind == .rook && $0.color == c } ?? false
                if !kingHome || !rook { v.append("\(c) queenside castling right without king/rook at home") }
            }
        }
        if let ep = pos.enPassant {
            if ep.rank != 2 && ep.rank != 5 { v.append("en passant square \(ep) on wrong rank") }
            if pos[ep] != nil { v.append("en passant square \(ep) occupied") }
        }

        for (id, st) in s.statuses {
            if !ids.contains(id) { v.append("status for missing piece \(id)") }
            if st.shield < 0 { v.append("negative shield on \(id)") }
            if st.isEmpty { v.append("empty status entry for \(id)") }
        }

        for c in PlayerColor.allCases {
            let ps = s[player: c]
            if let ms = ps.clockMs, ms < 0 { v.append("\(c) clock negative") }
            if (ps.clockMs == nil) != (s.config.clock == nil) { v.append("\(c) clock presence mismatch") }
            if ps.bonusRerolls < 0 { v.append("\(c) negative bonus rerolls") }
            var owned = Set<AugmentID>()
            for a in ps.augments {
                if !owned.insert(a.id).inserted { v.append("\(c) owns \(a.id) twice") }
                if catalog.behavior(a.id) == nil { v.append("\(c) owns unknown augment \(a.id)") }
                if a.cooldown < 0 { v.append("\(c) \(a.id) negative cooldown") }
                if let u = a.usesRemaining, u < 0 { v.append("\(c) \(a.id) negative uses") }
            }
        }

        if s.kingCaptureBanTurns < 0 { v.append("negative king-capture ban") }
        if let mp = s.rules.maxPlies, s.turnsTaken > mp { v.append("turnsTaken \(s.turnsTaken) > maxPlies \(mp)") }

        switch s.phase {
        case .draft(let d):
            for c in PlayerColor.allCases {
                let pd = d[c]
                let current = pd.offers.map(\.current)
                if Set(current).count != current.count { v.append("\(c) duplicate offers \(current)") }
                if Set(pd.seen).count != pd.seen.count { v.append("\(c) re-offered a seen augment") }
                if !Set(pd.deck).isDisjoint(with: pd.seen) { v.append("\(c) deck overlaps seen") }
                for id in current + pd.deck {
                    if s[player: c].owns(id) { v.append("\(c) offered owned augment \(id)") }
                    if catalog.definition(id)?.tier != d.tier { v.append("\(c) offer \(id) not tier \(d.tier)") }
                    if catalog.definition(id)?.enabled != true { v.append("\(c) offered disabled augment \(id)") }
                }
                if pd.offers.count > s.config.draft.offersPerStage { v.append("\(c) too many offers") }
                if let p = pd.pick, !current.contains(p) { v.append("\(c) pick \(p) not among offers") }
                if pd.pick != nil && !pd.locked { v.append("\(c) picked but not locked") }
            }
            if d.players.allSatisfy(\.locked) { v.append("draft fully locked but not resolved") }
        case .play:
            // Before the first turn and right after a draft nobody is responsible for the position.
            if s.rules.isStandard, s.turnsTaken > 0, s.draftHistory.last?.afterTurns != s.turnsTaken,
                isInCheck(s, s.sideToMove.opponent)
            { v.append("\(s.sideToMove.opponent) moved and left its king attacked") }
            if !hasLegalAction(s, for: s.sideToMove) { v.append("play phase but \(s.sideToMove) has no legal action") }
        case .over:
            break
        }
        return v
    }
}

// MARK: Perft

extension ChessEngine {
    /// Leaf-node count of the single-move tree (bulk-counted at depth 1). Runs the full engine
    /// pipeline; with `MatchConfig.classic` it must match published perft numbers.
    public func perft(_ s: MatchState, depth: Int) -> Int {
        guard depth > 0, case .play = s.phase else { return depth == 0 ? 1 : 0 }
        let mover = s.sideToMove
        let moves = legalMoves(s, for: mover)
        if depth == 1 { return moves.count }
        var total = 0
        for m in moves {
            var c = s
            applyPlayAction(.move(m), by: mover, elapsedMs: 0, state: &c)
            total += perft(c, depth: depth - 1)
        }
        return total
    }

    /// Per-root-move counts ("divide"), for debugging perft mismatches.
    public func perftDivide(_ s: MatchState, depth: Int) -> [(Move, Int)] {
        let mover = s.sideToMove
        return legalMoves(s, for: mover).map { m in
            var c = s
            applyPlayAction(.move(m), by: mover, elapsedMs: 0, state: &c)
            return (m, perft(c, depth: depth - 1))
        }
    }
}
