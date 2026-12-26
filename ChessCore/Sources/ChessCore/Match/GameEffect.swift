// Everything an action changes that is not a move, reported so the boards can animate it.

/// One change that `MatchState.lastEvents` does not already describe. Captures and promotions are
/// not repeated here; a shield block sets `StepEvent.shieldAbsorbed` and also reports `shieldBroken`.
///
/// No leaks: an effect may only describe what both players can see after the action. Draft picks
/// and rerolls report nothing until both players have locked.
public struct GameEffect: Hashable, Sendable, Codable {
    public enum Kind: String, Hashable, Sendable, Codable {
        case cardAcquired
        case pieceSummoned, pieceTransformed, pieceDestroyed
        case kingDisplaced, piecesSwapped
        case ghostPlaced, ghostExpired
        case sanctuaryPlaced, sanctuaryUsed
        case tileCracked, tileCollapsed
        case shieldGained, shieldBroken, shieldRegrown
        case heirMarked
        case extraMove
    }

    public var kind: Kind
    /// Index into `lastEvents` of the move during which this happened; `lastEvents.count` means
    /// after all moves. 0 for drafts and abilities.
    public var step: Int
    public var source: AugmentID?
    public var owner: PlayerColor
    public var square: Square?
    /// `kingDisplaced` and `piecesSwapped`: `piece` went from `square` to here (in a swap,
    /// `otherPiece` went the other way).
    public var toSquare: Square?
    /// As it is after the effect; before it, for `pieceDestroyed`.
    public var piece: Piece?
    /// Second piece of a swap.
    public var otherPiece: Piece?
    /// `pieceTransformed` only.
    public var oldKind: PieceKind?

    public init(
        kind: Kind, step: Int, source: AugmentID? = nil, owner: PlayerColor, square: Square? = nil,
        toSquare: Square? = nil, piece: Piece? = nil, otherPiece: Piece? = nil, oldKind: PieceKind? = nil
    ) {
        self.kind = kind
        self.step = step
        self.source = source
        self.owner = owner
        self.square = square
        self.toSquare = toSquare
        self.piece = piece
        self.otherPiece = otherPiece
        self.oldKind = oldKind
    }
}

extension MatchState {
    /// Effects of the most recent accepted action or timeout, in the order they happened.
    public var lastEffects: [GameEffect] { effects ?? [] }

    /// Appends an effect, filling in `step`.
    public mutating func report(
        _ kind: GameEffect.Kind, owner: PlayerColor, source: AugmentID? = nil, square: Square? = nil,
        toSquare: Square? = nil, piece: Piece? = nil, otherPiece: Piece? = nil, oldKind: PieceKind? = nil
    ) {
        let effect = GameEffect(
            kind: kind, step: lastEvents.count, source: source, owner: owner, square: square,
            toSquare: toSquare, piece: piece, otherPiece: otherPiece, oldKind: oldKind)
        if effects == nil { effects = [effect] } else { effects?.append(effect) }
    }

    // MARK: Change and report in one call

    /// Puts a new piece on an empty, passable square.
    @discardableResult
    public mutating func summon(
        _ kind: PieceKind, owner: PlayerColor, at square: Square, source: AugmentID?
    ) -> PieceID {
        precondition(position[square] == nil && !tiles[square.index].blocksMovement, "summon: \(square) is not free")
        // `nextPieceID` only grows, so a captured piece's id is never reused.
        let piece = Piece(kind, owner, id: position.nextPieceID)
        position[square] = piece
        position.nextPieceID += 1
        report(.pieceSummoned, owner: owner, source: source, square: square, piece: piece)
        return piece.id
    }

    /// Changes the kind of the piece on `square`. Piece ID and status stay.
    public mutating func transform(at square: Square, to kind: PieceKind, owner: PlayerColor, source: AugmentID?) {
        guard var piece = position[square] else { preconditionFailure("transform: no piece on \(square)") }
        let old = piece.kind
        piece.kind = kind
        position[square] = piece
        if old != kind, old == .rook || old == .king { position.clearCastlingRights(touching: square) }
        report(.pieceTransformed, owner: owner, source: source, square: square, piece: piece, oldKind: old)
    }

    /// Removes a piece that is not a King, with its status. It does not count as captured.
    public mutating func destroy(at square: Square, owner: PlayerColor, source: AugmentID?) {
        guard let piece = position[square] else { preconditionFailure("destroy: no piece on \(square)") }
        precondition(piece.kind != .king, "destroy: a King cannot be destroyed")
        position[square] = nil
        statuses[piece.id] = nil
        position.clearCastlingRights(touching: square)
        // A destroyed Pawn can no longer be taken en passant.
        if piece.kind == .pawn, position.enPassant == square.offset(0, -piece.color.pawnDirection) {
            position.enPassant = nil
        }
        report(.pieceDestroyed, owner: owner, source: source, square: square, piece: piece)
    }

    /// Moves a King to a free square outside the normal movement rules.
    public mutating func displaceKing(from: Square, to: Square, owner: PlayerColor, source: AugmentID?) {
        guard let king = position[from], king.kind == .king else { preconditionFailure("displaceKing: no King on \(from)") }
        precondition(position[to] == nil && !tiles[to.index].blocksMovement, "displaceKing: \(to) is not free")
        position[from] = nil
        position[to] = king
        position.castling.remove(.both(king.color))
        position.enPassant = nil
        report(.kingDisplaced, owner: owner, source: source, square: from, toSquare: to, piece: king)
    }

    /// Exchanges two pieces. Clears en passant and the castling rights the two squares or Kings held.
    public mutating func swapPieces(_ a: Square, _ b: Square, owner: PlayerColor, source: AugmentID?) {
        guard let first = position[a], let second = position[b] else {
            preconditionFailure("swapPieces: \(a) and \(b) must both hold a piece")
        }
        position[a] = second
        position[b] = first
        for piece in [first, second] where piece.kind == .king { position.castling.remove(.both(piece.color)) }
        position.clearCastlingRights(touching: a)
        position.clearCastlingRights(touching: b)
        position.enPassant = nil
        report(.piecesSwapped, owner: owner, source: source, square: a, toSquare: b, piece: first, otherPiece: second)
    }

    /// Replaces a tile. The new kind names the effect. `.normal` reports what ended: a used
    /// Sanctuary or an expired Ghost (a Void that runs out has no effect kind).
    public mutating func placeTile(_ tile: TileState, at square: Square, owner: PlayerColor) {
        let old = tiles[square.index]
        tiles[square.index] = tile
        let kind: GameEffect.Kind? =
            switch tile.kind {
            case .ghost: .ghostPlaced
            case .sanctuary: .sanctuaryPlaced
            case .void: .tileCollapsed
            case .normal:
                switch old.kind {
                case .ghost: .ghostExpired
                case .sanctuary: .sanctuaryUsed
                case .void, .normal: nil
                }
            }
        guard let kind else { return }
        report(kind, owner: owner, source: tile.source ?? old.source, square: square)
    }

    /// Adds one Capture Shield charge to the piece on `square`.
    public mutating func grantShield(
        _ square: Square, regrown: Bool = false, owner: PlayerColor, source: AugmentID?
    ) {
        guard let piece = position[square] else { preconditionFailure("grantShield: no piece on \(square)") }
        // With standard endings a King is never shielded.
        if piece.kind == .king, rules.isStandard { return }
        updateStatus(piece.id) { $0.shield += 1 }
        report(regrown ? .shieldRegrown : .shieldGained, owner: owner, source: source, square: square, piece: piece)
    }

    /// Marks the piece on `square` as Heir.
    public mutating func markHeir(_ square: Square, owner: PlayerColor, source: AugmentID?) {
        guard let piece = position[square] else { preconditionFailure("markHeir: no piece on \(square)") }
        updateStatus(piece.id) { $0.isHeir = true }
        report(.heirMarked, owner: owner, source: source, square: square, piece: piece)
    }

    // MARK: Shared square choice

    /// The square a bonus Pawn arrives on: a free square on `owner`'s 2nd rank with the fewest
    /// friendly Pawns on its file, then nearest the centre, then the lower file. Nil when full.
    public func reinforcementSquare(for owner: PlayerColor) -> Square? {
        let rank = owner.homeRank + owner.pawnDirection
        var pawns = [Int](repeating: 0, count: 8)
        for (square, piece) in position.pieces(of: owner) where piece.kind == .pawn {
            pawns[square.file] += 1
        }
        let free = (0..<8).map { Square(file: $0, rank: rank)! }.filter {
            position[$0] == nil && !tiles[$0.index].blocksMovement
        }
        return free.min(by: {
            (pawns[$0.file], abs(2 * $0.file - 7), $0.file) < (pawns[$1.file], abs(2 * $1.file - 7), $1.file)
        })
    }
}

extension Position {
    /// Drops the castling rights that depend on the piece that started on `sq`.
    mutating func clearCastlingRights(touching sq: Square) {
        for c in PlayerColor.allCases where sq.rank == c.homeRank {
            switch sq.file {
            case 4: castling.remove(.both(c))
            case 7: castling.remove(.kingside(c))
            case 0: castling.remove(.queenside(c))
            default: break
            }
        }
    }
}
