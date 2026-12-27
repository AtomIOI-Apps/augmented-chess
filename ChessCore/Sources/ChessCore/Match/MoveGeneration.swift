// Move generation pipeline + attack detection.

extension ChessEngine {
    static let knightOffsets: [(Int, Int)] = [(1, 2), (2, 1), (2, -1), (1, -2), (-1, -2), (-2, -1), (-2, 1), (-1, 2)]
    static let kingOffsets: [(Int, Int)] = [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]
    static let rookDirections: [(Int, Int)] = [(1, 0), (-1, 0), (0, 1), (0, -1)]
    static let bishopDirections: [(Int, Int)] = [(1, 1), (1, -1), (-1, 1), (-1, -1)]

    // MARK: Helpers for augments

    /// Is `sq` blocked for rays (occupied, void, or ghost)?
    public static func blocksRay(_ sq: Square, in state: MatchState) -> Bool {
        state.position[sq] != nil || state.tiles[sq.index].blocksMovement
    }

    /// Slides from `from` along (df, dr) for `color`, stopping at blockers; captures the first
    /// enemy piece. Respects tiles (tier 2). Appends to `moves`.
    public static func ray(
        from: Square, df: Int, dr: Int, color: PlayerColor, state: MatchState, origin: MoveOrigin,
        maxSteps: Int = 7, into moves: inout [Move]
    ) {
        var cur = from
        var n = 0
        while n < maxSteps, let next = cur.offset(df, dr) {
            n += 1
            if state.tiles[next.index].blocksMovement { return }
            if let p = state.position[next] {
                if p.color != color {
                    moves.append(Move(from: from, to: next, motion: n == 1 ? .step : .slide, origin: origin))
                }
                return
            }
            moves.append(Move(from: from, to: next, motion: n == 1 ? .step : .slide, origin: origin))
            cur = next
        }
    }

    /// Classic chess castling uses "not out of, through or into check"?
    func usesClassicCastling(_ rules: RuleConfig) -> Bool {
        rules.enforceCheckLegality || !rules.castlingIgnoresAttackedSquares
    }

    /// Where Quick Castling puts the two pieces: g/f files for a Rook on the King's right,
    /// c/d files for one on its left.
    public static func quickCastleDestinations(king: Square, rook: Square) -> (king: Square, rook: Square) {
        let right = rook.file > king.file
        return (Square(file: right ? 6 : 2, rank: king.rank)!, Square(file: right ? 5 : 3, rank: king.rank)!)
    }

    // MARK: Stage 1 — base geometry

    func baseMoves(piece: Piece, at sq: Square, state s: MatchState, includeCastling: Bool, into moves: inout [Move]) {
        let color = piece.color
        switch piece.kind {
        case .pawn:
            let dir = color.pawnDirection
            func add(_ to: Square, flag: MoveFlag, motion: Motion) {
                if to.rank == color.promotionRank {
                    for k in PieceKind.promotionChoices {
                        moves.append(Move(from: sq, to: to, promotion: k, flag: flag, motion: motion))
                    }
                } else {
                    moves.append(Move(from: sq, to: to, flag: flag, motion: motion))
                }
            }
            if let one = sq.offset(0, dir), !Self.blocksRay(one, in: s) {
                add(one, flag: .normal, motion: .step)
                if sq.rank == color.pawnStartRank, let two = sq.offset(0, 2 * dir), !Self.blocksRay(two, in: s) {
                    moves.append(Move(from: sq, to: two, flag: .doublePush, motion: .slide))
                }
            }
            for df in [-1, 1] {
                guard let t = sq.offset(df, dir) else { continue }
                if let target = s.position[t] {
                    if target.color != color { add(t, flag: .normal, motion: .step) }
                } else if t == s.position.enPassant, color == s.position.sideToMove,
                    let victimSq = t.offset(0, -dir), let victim = s.position[victimSq],
                    victim.kind == .pawn, victim.color != color
                {
                    moves.append(Move(from: sq, to: t, flag: .enPassant, motion: .step))
                }
            }
        case .knight:
            for (df, dr) in Self.knightOffsets {
                guard let t = sq.offset(df, dr) else { continue }
                if let p = s.position[t], p.color == color { continue }
                moves.append(Move(from: sq, to: t, motion: .jump))
            }
        case .bishop:
            for (df, dr) in Self.bishopDirections {
                Self.ray(from: sq, df: df, dr: dr, color: color, state: s, origin: .classic, into: &moves)
            }
        case .rook:
            for (df, dr) in Self.rookDirections {
                Self.ray(from: sq, df: df, dr: dr, color: color, state: s, origin: .classic, into: &moves)
            }
        case .queen:
            for (df, dr) in Self.rookDirections + Self.bishopDirections {
                Self.ray(from: sq, df: df, dr: dr, color: color, state: s, origin: .classic, into: &moves)
            }
        case .king:
            for (df, dr) in Self.kingOffsets {
                guard let t = sq.offset(df, dr) else { continue }
                if let p = s.position[t], p.color == color { continue }
                moves.append(Move(from: sq, to: t, motion: .step))
            }
            if includeCastling { castlingMoves(king: sq, color: color, state: s, into: &moves) }
        }
    }

    /// - testingSafety: false leaves out the test of the King's squares under standard endings.
    func castlingMoves(
        king sq: Square, color: PlayerColor, state s: MatchState, testingSafety: Bool = true, into moves: inout [Move]
    ) {
        let home = color.homeRank
        guard sq == Square(file: 4, rank: home) else { return }
        let standard = s.rules.isStandard
        let classic = !standard && usesClassicCastling(s.rules)
        let enemy = color.opponent
        if classic, isSquareAttacked(sq, by: enemy, in: s) { return }
        let options: [(CastlingRights, Int, [Int], Int, Int, MoveFlag)] = [
            // right, rookFile, files that must be empty, kingPassFile, kingDestFile, flag
            (.kingside(color), 7, [5, 6], 5, 6, .castleKingside),
            (.queenside(color), 0, [1, 2, 3], 3, 2, .castleQueenside),
        ]
        for (right, rookFile, between, passFile, destFile, flag) in options {
            guard s.position.castling.contains(right) else { continue }
            guard let rook = s.position[Square(file: rookFile, rank: home)!], rook.kind == .rook, rook.color == color
            else { continue }
            var clear = true
            for f in between where Self.blocksRay(Square(file: f, rank: home)!, in: s) {
                clear = false
                break
            }
            guard clear else { continue }
            if classic {
                let pass = Square(file: passFile, rank: home)!
                let dest = Square(file: destFile, rank: home)!
                if isSquareAttacked(pass, by: enemy, in: s) || isSquareAttacked(dest, by: enemy, in: s) { continue }
            }
            if standard, testingSafety {
                // Start, passed and landing square. The start is tested here, where castling is possible.
                let safe = [sq.file, passFile, destFile].allSatisfy { kingIsSafe(color, movedTo: Square(file: $0, rank: home)!, in: s) }
                guard safe else { continue }
            }
            moves.append(Move(from: sq, to: Square(file: destFile, rank: home)!, flag: flag, motion: .step))
        }
    }

    // MARK: Stages 1–3 — pseudo-legal moves (no check legality, no anti-frustration ban)

    public func pseudoMoves(_ s: MatchState, for color: PlayerColor, includeCastling: Bool = true) -> [Move] {
        pseudoMoves(s, for: color, includeCastling: includeCastling, onto: nil)
    }

    /// - onto: only the moves that land there, for attack detection. Leaving the others out before
    ///   the filters saves most of the work. Use it without castling only: Quick Castling's filter
    ///   looks at the castling moves in the list, every other filter judges a move on its own.
    private func pseudoMoves(
        _ s: MatchState, for color: PlayerColor, includeCastling: Bool, onto target: Square?
    ) -> [Move] {
        let owned = moveModifiers(color, s)
        var all: [Move] = []
        all.reserveCapacity(48)
        var piecesMoves: [Move] = []
        for i in 0..<64 {
            guard let piece = s.position.board[i], piece.color == color else { continue }
            let sq = Square(index: i)
            if owned.isEmpty {
                baseMoves(piece: piece, at: sq, state: s, includeCastling: includeCastling, into: &all)
            } else {
                piecesMoves.removeAll(keepingCapacity: true)
                baseMoves(piece: piece, at: sq, state: s, includeCastling: includeCastling, into: &piecesMoves)
                for b in owned { b.modifyMoves(piece: piece, at: sq, owner: color, state: s, moves: &piecesMoves) }
                all += piecesMoves
            }
        }
        if let target { all.removeAll { $0.to != target } }
        return stage3Filter(all, mover: color, state: s, hadModifiers: !owned.isEmpty)
    }

    /// Pseudo moves of the piece on `sq` only (UI move hints).
    public func pseudoMoves(_ s: MatchState, from sq: Square) -> [Move] {
        guard let piece = s.position[sq] else { return [] }
        let owned = moveModifiers(piece.color, s)
        var moves: [Move] = []
        baseMoves(piece: piece, at: sq, state: s, includeCastling: true, into: &moves)
        for b in owned { b.modifyMoves(piece: piece, at: sq, owner: piece.color, state: s, moves: &moves) }
        return stage3Filter(moves, mover: piece.color, state: s, hadModifiers: !owned.isEmpty)
    }

    private func moveModifiers(_ c: PlayerColor, _ s: MatchState) -> [any AugmentBehavior] {
        // Built by hand: this runs for every move list, and most cards leave moves alone.
        var out: [any AugmentBehavior] = []
        for owned in s[player: c].augments {
            if let b = catalog.behavior(owned.id), b.modifiesMoves { out.append(b) }
        }
        return out
    }

    func stage3Filter(_ input: [Move], mover: PlayerColor, state s: MatchState, hadModifiers: Bool) -> [Move] {
        var moves = input
        // Tier 2: universal movement overrides — never land on void/ghost or own pieces
        // (Quick Castling targets its own Rook on purpose).
        moves.removeAll { m in
            if s.tiles[m.to.index].blocksMovement { return true }
            if let p = s.position[m.to], p.color == mover, m.flag != .quickCastle { return true }
            return false
        }
        if hadModifiers {
            // De-duplicate identical movements; classic wins (UI tints it as a classic move).
            var out: [Move] = []
            out.reserveCapacity(moves.count)
            for m in moves {
                if let i = out.firstIndex(where: { $0.sameMovement(as: m) }) {
                    if out[i].origin != .classic, m.origin == .classic { out[i] = m }
                } else {
                    out.append(m)
                }
            }
            moves = out
        }
        for c in [PlayerColor.white, .black] {
            for owned in s[player: c].augments {
                catalog.behavior(owned.id)?.filterMoves(mover: mover, owner: c, state: s, moves: &moves)
            }
        }
        return moves
    }

    // MARK: Legal moves

    /// Does `m` capture the enemy King?
    public func capturesKing(_ m: Move, in s: MatchState) -> Bool {
        guard m.flag != .enPassant, let p = s.position[m.to] else { return false }
        return p.kind == .king && p.color != s.position[m.from]?.color
    }

    /// Single-step legal moves for `color` (who must be to move for en passant).
    /// - kingCaptureAllowed: nil = derive from the post-draft ban.
    public func legalMoves(_ s: MatchState, for color: PlayerColor, kingCaptureAllowed: Bool? = nil, limit: Int = .max) -> [Move] {
        if s.rules.isStandard {
            // No move lands on a King, whatever `kingCaptureAllowed` says, and the whole turn counts.
            var out: [Move] = []
            for m in candidateMoves(s, for: color) where isLegalTurn(.move(m), by: color, in: s) {
                out.append(m)
                if out.count >= limit { break }
            }
            return out
        }
        var moves = pseudoMoves(s, for: color)
        let allowKC = kingCaptureAllowed ?? (s.kingCaptureBanTurns == 0)
        if !allowKC { moves.removeAll { capturesKing($0, in: s) } }
        if s.rules.enforceCheckLegality {
            var out: [Move] = []
            for m in moves {
                var c = s
                resolveStep(m, mover: color, state: &c, runTriggers: false)
                if c.isOver || !isInCheck(c, color) { out.append(m) }
                if out.count >= limit { break }
            }
            return out
        }
        if moves.count > limit { return Array(moves.prefix(limit)) }
        return moves
    }

    // MARK: Attack detection

    /// Is `target` attacked by any piece of `attacker` (classic geometry + attacker's augments)?
    public func isSquareAttacked(_ target: Square, by attacker: PlayerColor, in s: MatchState) -> Bool {
        if classicAttackers(of: target, by: attacker, in: s, stopAtFirst: true).count > 0 { return true }
        if hasGeometryAugments(attacker, s) { return !augmentedAttackers(of: target, by: attacker, in: s).isEmpty }
        return false
    }

    /// Squares of every `attacker` piece that could capture on `target` (double check = 2).
    public func attackers(of target: Square, by attacker: PlayerColor, in s: MatchState) -> [Square] {
        var s = s
        if let p = s.position[target], p.kind == .king, p.color != attacker { fadeGhosts(for: p.color, in: &s) }
        var out = classicAttackers(of: target, by: attacker, in: s, stopAtFirst: false)
        if hasGeometryAugments(attacker, s) {
            for sq in augmentedAttackers(of: target, by: attacker, in: s) where !out.contains(sq) { out.append(sq) }
        }
        return out.sorted()
    }

    public func isInCheck(_ s: MatchState, _ color: PlayerColor) -> Bool {
        guard let k = s.position.kingSquare(of: color) else { return false }
        var s = s
        fadeGhosts(for: color, in: &s)
        return isSquareAttacked(k, by: color.opponent, in: s)
    }

    func hasGeometryAugments(_ c: PlayerColor, _ s: MatchState) -> Bool {
        s[player: c].augments.contains { catalog.behavior($0.id)?.modifiesGeometry ?? false }
    }

    func classicAttackers(of target: Square, by attacker: PlayerColor, in s: MatchState, stopAtFirst: Bool) -> [Square] {
        var immune: Set<PieceKind> = []
        if let defender = s.position[target], defender.kind == .king, defender.color != attacker {
            for owned in s[player: defender.color].augments {
                if let kinds = catalog.behavior(owned.id)?.kingImmuneTo {
                    immune.formUnion(kinds)
                }
            }
        }
        var out: [Square] = []
        func hit(_ sq: Square, _ kinds: (PieceKind) -> Bool) -> Bool {
            if let p = s.position[sq], p.color == attacker, !immune.contains(p.kind), kinds(p.kind) {
                out.append(sq)
                return stopAtFirst
            }
            return false
        }
        let dir = attacker.pawnDirection
        for df in [-1, 1] {
            if let sq = target.offset(df, -dir), hit(sq, { $0 == .pawn }) { return out }
        }
        for (df, dr) in Self.knightOffsets {
            if let sq = target.offset(df, dr), hit(sq, { $0 == .knight }) { return out }
        }
        for (df, dr) in Self.kingOffsets {
            if let sq = target.offset(df, dr), hit(sq, { $0 == .king }) { return out }
        }
        for (dirs, kinds) in [
            (Self.rookDirections, { (k: PieceKind) in k == .rook || k == .queen }),
            (Self.bishopDirections, { (k: PieceKind) in k == .bishop || k == .queen }),
        ] {
            for (df, dr) in dirs {
                var cur = target
                while let next = cur.offset(df, dr) {
                    if s.tiles[next.index].blocksMovement { break }
                    if s.position[next] != nil {
                        if hit(next, kinds) { return out }
                        break
                    }
                    cur = next
                }
            }
        }
        return out
    }

    /// Runs the attacker's full pipeline with a phantom defender on `target` (so every move onto it
    /// is a capture) and reports which pieces could capture there.
    func augmentedAttackers(of target: Square, by attacker: PlayerColor, in s: MatchState) -> [Square] {
        var probe = s
        if probe.position[target] == nil {
            probe.position[target] = Piece(.pawn, attacker.opponent, id: -1)
        } else if probe.position[target]?.color == attacker {
            return []
        }
        var out: [Square] = []
        for m in pseudoMoves(probe, for: attacker, includeCastling: false, onto: target) where m.flag != .enPassant {
            if !out.contains(m.from) { out.append(m.from) }
        }
        return out
    }
}
