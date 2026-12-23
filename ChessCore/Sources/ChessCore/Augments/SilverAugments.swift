// Silver augments: Sidestep, Crossover, Bounty Hunter, Sanctuary Tiles, Quick Castling, Reinforcements,
// Twin Step.

/// Adds non-capturing 1-square steps onto empty, non-blocked squares.
private func appendQuietSteps(
    from square: Square, offsets: [(Int, Int)], source: AugmentID, state: MatchState, to moves: inout [Move]
) {
    for (df, dr) in offsets {
        guard let t = square.offset(df, dr), state.position[t] == nil, !state.tiles[t.index].blocksMovement
        else { continue }
        moves.append(Move(from: square, to: t, motion: .step, origin: .augment(source)))
    }
}

private func badges(
    on kind: PieceKind, owner: PlayerColor, state: MatchState, definition: AugmentDefinition
) -> [PieceBadge] {
    state.position.pieces(of: owner).filter { $0.piece.kind == kind }.map {
        PieceBadge(pieceID: $0.piece.id, source: definition.id, icon: definition.badgeIcon)
    }
}

/// Silver — Your Pawns can also step 1 square sideways. Never captures.
public struct Sidestep: AugmentBehavior {
    public static let id: AugmentID = "sidestep"
    public var definition = AugmentDefinition(
        id: Sidestep.id, name: "Sidestep", tier: .silver, archetype: .pieceEvolution,
        summary: "Your Pawns can also move 1 square sideways onto an empty square.",
        badgeIcon: "arrow.left.and.right")

    public init() {}

    public func modifyMoves(piece: Piece, at square: Square, owner: PlayerColor, state: MatchState, moves: inout [Move]) {
        guard piece.kind == .pawn, piece.color == owner else { return }
        appendQuietSteps(from: square, offsets: [(-1, 0), (1, 0)], source: Self.id, state: state, to: &moves)
    }

    public func pieceBadges(owner: PlayerColor, state: MatchState) -> [PieceBadge] {
        badges(on: .pawn, owner: owner, state: state, definition: definition)
    }
}

/// Silver — Your Bishops can also step 1 square in a straight line. Never captures.
public struct Crossover: AugmentBehavior {
    public static let id: AugmentID = "crossover"
    public var definition = AugmentDefinition(
        id: Crossover.id, name: "Crossover", tier: .silver, archetype: .pieceEvolution,
        summary: "Your Bishops can also move 1 square in a straight line onto an empty square.",
        badgeIcon: "plus")

    public init() {}

    public func modifyMoves(piece: Piece, at square: Square, owner: PlayerColor, state: MatchState, moves: inout [Move]) {
        guard piece.kind == .bishop, piece.color == owner else { return }
        appendQuietSteps(
            from: square, offsets: [(1, 0), (-1, 0), (0, 1), (0, -1)], source: Self.id, state: state, to: &moves)
    }

    public func pieceBadges(owner: PlayerColor, state: MatchState) -> [PieceBadge] {
        badges(on: .bishop, owner: owner, state: state, definition: definition)
    }
}

/// Silver — Each of your next N (default 2) captures grants a bonus draft reroll. A capture
/// absorbed by a shield does not count.
public struct BountyHunter: AugmentBehavior {
    public static let id: AugmentID = "bountyHunter"
    public static let counterKey = "captures"
    public var definition = AugmentDefinition(
        id: BountyHunter.id, name: "Bounty Hunter", tier: .silver, archetype: .tempoEconomy,
        summary: "Your next 2 captures each grant a bonus draft reroll.",
        badgeIcon: "dollarsign.circle", params: ["captures": 2], requiresLaterDraft: true)

    public init() {}

    public var captures: Int { max(1, definition.param("captures", default: 2)) }

    public func afterStep(_ event: StepEvent, owner: PlayerColor, state: inout MatchState) {
        guard event.mover == owner, event.captured != nil,
            let owned = state.owned(Self.id, by: owner), owned.counter(Self.counterKey) < captures
        else { return }
        state.updateAugment(Self.id, owner: owner) { $0.counters[Self.counterKey, default: 0] += 1 }
        state[player: owner].bonusRerolls += 1
    }

    public func hudCounter(owner: PlayerColor, state: MatchState) -> String? {
        let n = state.owned(Self.id, by: owner)?.counter(Self.counterKey) ?? 0
        return "\(min(n, captures))/\(captures)"
    }
}

/// Silver — Two mirrored squares (ranks 4 and 5 of one file) become your Sanctuaries. A piece of
/// yours that ends your turn on one gains a 1-hit shield; that tile then returns to normal.
public struct SanctuaryTiles: AugmentBehavior {
    public static let id: AugmentID = "sanctuaryTiles"
    public var definition = AugmentDefinition(
        id: SanctuaryTiles.id, name: "Sanctuary Tiles", tier: .silver, archetype: .boardControl,
        summary: "Two Sanctuary squares each give one of your pieces a 1-hit capture shield.",
        badgeIcon: "shield")

    public init() {}

    public func onAcquire(owner: PlayerColor, state: inout MatchState, rng: inout DeterministicRNG) {
        func squares(_ file: Int) -> [Square] { [Square(file: file, rank: 3)!, Square(file: file, rank: 4)!] }
        let normal = (0..<8).filter { squares($0).allSatisfy { state.tiles[$0.index].kind == .normal } }
        let empty = normal.filter { squares($0).allSatisfy { state.position[$0] == nil } }
        let preferences = [empty.filter { (2...5).contains($0) }, empty, normal]
        guard let files = preferences.first(where: { !$0.isEmpty }) else { return }
        for sq in squares(files[rng.nextInt(below: files.count)]) {
            state.tiles[sq.index] = TileState(.sanctuary, owner: owner, source: Self.id)
        }
    }

    public func endOfTurn(mover: PlayerColor, owner: PlayerColor, state: inout MatchState, engine: ChessEngine) {
        guard mover == owner else { return }
        for i in 0..<64 {
            let tile = state.tiles[i]
            guard tile.kind == .sanctuary, tile.owner == owner, tile.source == Self.id,
                let piece = state.position.board[i], piece.color == owner,
                state.status(of: piece.id).shield == 0
            else { continue }
            state.updateStatus(piece.id) { $0.shield += 1 }
            state.tiles[i] = .normal
        }
    }
}

/// Silver — Once per match, castle even if your King or Rook has already moved. Both must be on
/// your home rank and every square either one crosses or lands on must be free. Attacked squares
/// don't matter. The move targets the Rook's square (`MoveFlag.quickCastle`), so it never clashes
/// with an ordinary King step. Classic castling wins for a Rook it can use right now.
public struct QuickCastling: AugmentBehavior {
    public static let id: AugmentID = "quickCastling"
    public var definition = AugmentDefinition(
        id: QuickCastling.id, name: "Quick Castling", tier: .silver, archetype: .tempoEconomy,
        summary: "Once per match, castle even after your King or Rook has moved.",
        badgeIcon: "arrow.left.arrow.right")

    public init() {}

    public func onAcquire(owner: PlayerColor, state: inout MatchState, rng: inout DeterministicRNG) {
        state.updateAugment(Self.id, owner: owner) { $0.usesRemaining = 1 }
    }

    public func modifyMoves(piece: Piece, at square: Square, owner: PlayerColor, state: MatchState, moves: inout [Move]) {
        guard state.rules.quickCastlingAllowsMovedPieces,
            piece.kind == .king, piece.color == owner, square.rank == owner.homeRank,
            (state.owned(Self.id, by: owner)?.usesRemaining ?? 1) > 0
        else { return }
        for file in 0..<8 {
            let rookSquare = Square(file: file, rank: square.rank)!
            guard let rook = state.position[rookSquare], rook.kind == .rook, rook.color == owner else { continue }
            let dest = ChessEngine.quickCastleDestinations(king: square, rook: rookSquare)
            // The two paths together also cover every square between King and Rook.
            let clear = [(square, dest.king), (rookSquare, dest.rook)].allSatisfy { from, to in
                (min(from.file, to.file)...max(from.file, to.file)).allSatisfy { f in
                    let s = Square(file: f, rank: square.rank)!
                    let free = s == square || s == rookSquare || state.position[s] == nil
                    return free && !state.tiles[s.index].blocksMovement
                }
            }
            guard clear else { continue }
            moves.append(
                Move(from: square, to: rookSquare, flag: .quickCastle, motion: .step, origin: .augment(Self.id)))
        }
    }

    public func filterMoves(mover: PlayerColor, owner: PlayerColor, state: MatchState, moves: inout [Move]) {
        guard mover == owner else { return }
        let kingside = moves.contains { $0.flag == .castleKingside }
        let queenside = moves.contains { $0.flag == .castleQueenside }
        guard kingside || queenside else { return }
        moves.removeAll { m in
            m.flag == .quickCastle && ((kingside && m.to.file == 7) || (queenside && m.to.file == 0))
        }
    }

    public func afterStep(_ event: StepEvent, owner: PlayerColor, state: inout MatchState) {
        guard event.mover == owner, event.move.flag == .quickCastle else { return }
        state.updateAugment(Self.id, owner: owner) { $0.usesRemaining = 0 }
    }
}

/// Silver — Gain 1 extra Pawn on your 2nd rank. If the rank is full the Pawn waits and arrives at
/// the end of the first of your turns that leaves a square free.
public struct Reinforcements: AugmentBehavior {
    public static let id: AugmentID = "reinforcements"
    public static let waitingKey = "waiting"
    public var definition = AugmentDefinition(
        id: Reinforcements.id, name: "Reinforcements", tier: .silver, archetype: .tempoEconomy,
        summary: "Gain 1 extra Pawn on your 2nd rank, as soon as there is room.",
        badgeIcon: "person.badge.plus")

    public init() {}

    public func onAcquire(owner: PlayerColor, state: inout MatchState, rng: inout DeterministicRNG) {
        state.updateAugment(Self.id, owner: owner) { $0.counters[Self.waitingKey] = 1 }
        deploy(owner: owner, state: &state)
    }

    public func endOfTurn(mover: PlayerColor, owner: PlayerColor, state: inout MatchState, engine: ChessEngine) {
        guard mover == owner else { return }
        deploy(owner: owner, state: &state)
    }

    public func hudCounter(owner: PlayerColor, state: MatchState) -> String? {
        (state.owned(Self.id, by: owner)?.counter(Self.waitingKey) ?? 0) > 0 ? "Waiting" : nil
    }

    /// Fewest friendly Pawns on the file, then nearest the centre, then the lower file.
    private func deploy(owner: PlayerColor, state: inout MatchState) {
        guard (state.owned(Self.id, by: owner)?.counter(Self.waitingKey) ?? 0) > 0 else { return }
        let rank = owner.homeRank + owner.pawnDirection
        var pawns = [Int](repeating: 0, count: 8)
        for (square, piece) in state.position.pieces(of: owner) where piece.kind == .pawn {
            pawns[square.file] += 1
        }
        let free = (0..<8).map { Square(file: $0, rank: rank)! }.filter {
            state.position[$0] == nil && !state.tiles[$0.index].blocksMovement
        }
        guard let target = free.min(by: {
            (pawns[$0.file], abs(2 * $0.file - 7), $0.file) < (pawns[$1.file], abs(2 * $1.file - 7), $1.file)
        }) else { return }
        // `nextPieceID` only grows, so a captured piece's id is never reused.
        state.position[target] = Piece(.pawn, owner, id: state.position.nextPieceID)
        state.position.nextPieceID += 1
        state.updateAugment(Self.id, owner: owner) { $0.counters[Self.waitingKey] = nil }
    }
}

/// Silver — Once per match, move two different Pawns in one turn. Neither may capture the King.
public struct TwinStep: AugmentBehavior {
    public static let id: AugmentID = "twinStep"
    public var definition = AugmentDefinition(
        id: TwinStep.id, name: "Twin Step", tier: .silver, archetype: .tempoEconomy,
        summary: "Once per match, move two different Pawns in one turn.",
        badgeIcon: "shoeprints.fill")

    public init() {}

    public var modifiesMoves: Bool { false }

    public func onAcquire(owner: PlayerColor, state: inout MatchState, rng: inout DeterministicRNG) {
        state.updateAugment(Self.id, owner: owner) { $0.usesRemaining = 1 }
    }

    public func multiMoveGrants(owner: PlayerColor, state: MatchState) -> [MultiMoveGrant] {
        guard (state.owned(Self.id, by: owner)?.usesRemaining ?? 0) > 0 else { return [] }
        let kingCapture = !state.rules.twinStepCannotCaptureKing
        return [
            MultiMoveGrant(
                source: Self.id, steps: 2, pieceKinds: [.pawn], distinctPieces: true,
                kingCaptureAllowed: [kingCapture, kingCapture])
        ]
    }

    public func afterAction(_ action: Action, mover: PlayerColor, owner: PlayerColor, state: inout MatchState) {
        guard mover == owner, case .multiMove(let mm) = action, mm.source == Self.id else { return }
        state.updateAugment(Self.id, owner: owner) { $0.usesRemaining = 0 }
    }

    public func hudCounter(owner: PlayerColor, state: MatchState) -> String? {
        (state.owned(Self.id, by: owner)?.usesRemaining ?? 0) > 0 ? "Ready" : "Used"
    }
}
