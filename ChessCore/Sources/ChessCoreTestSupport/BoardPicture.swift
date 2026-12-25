// What a board shows, repainted from the reports alone. A change that nobody reported makes the
// repainted picture differ from the picture of the new state.

import ChessCore

public struct BoardPicture: Equatable, Sendable {
    public var pieces: [Square: Piece] = [:]
    public var tiles: [TileKind]
    /// Capture Shield charges by piece.
    public var shields: [PieceID: Int] = [:]
    public var heirs: Set<PieceID> = []
    /// Owned cards, indexed by PlayerColor.rawValue.
    public var cards: [[AugmentID]]
    /// Voids that run out have no effect kind, so the painter drops them when their time is up.
    /// Not part of the picture.
    private var timedVoids: [Square: Int] = [:]

    public init(_ s: MatchState) {
        tiles = s.tiles.map(\.kind)
        cards = s.players.map { $0.augments.map(\.id) }
        for sq in Square.all {
            if let p = s.position[sq] { pieces[sq] = p }
            let tile = s.tiles[sq.index]
            if tile.kind == .void, let end = tile.expiresAtTurn { timedVoids[sq] = end }
        }
        for (id, status) in s.statuses {
            if status.shield > 0 { shields[id] = status.shield }
            if status.isHeir { heirs.insert(id) }
        }
    }

    public static func == (a: BoardPicture, b: BoardPicture) -> Bool {
        a.pieces == b.pieces && a.tiles == b.tiles && a.shields == b.shields && a.heirs == b.heirs && a.cards == b.cards
    }

    /// Applies one action's moves and effects in step order. `events` must be empty for an action
    /// that moved nothing (`lastEvents` is left as it was by drafts and timeouts).
    public mutating func repaint(events: [StepEvent], effects: [GameEffect], turnsTaken: Int) {
        for step in 0...events.count {
            if step < events.count { move(events[step]) }
            for effect in effects where effect.step == step { apply(effect) }
        }
        for (sq, end) in timedVoids where end <= turnsTaken && tiles[sq.index] == .void { tiles[sq.index] = .normal }
    }

    private mutating func forget(_ id: PieceID) {
        shields[id] = nil
        heirs.remove(id)
    }

    private mutating func move(_ ev: StepEvent) {
        let m = ev.move
        if let square = ev.capturedOn, let victim = ev.captured {
            pieces[square] = nil
            forget(victim.id)
        }
        guard var piece = pieces[m.from] else { return }
        if ev.shieldAbsorbed {
            pieces[m.from] = nil
            pieces[ev.landedOn] = piece
            return
        }
        if let kind = m.promotion {
            piece.kind = kind
            heirs.remove(piece.id)
        }
        let rank = ev.mover.homeRank
        func square(_ file: Int) -> Square { Square(file: file, rank: rank)! }
        switch m.flag {
        case .quickCastle:
            let rook = pieces[m.to]
            pieces[m.from] = nil
            pieces[m.to] = nil
            pieces[ev.landedOn] = piece
            pieces[ChessEngine.quickCastleDestinations(king: m.from, rook: m.to).rook] = rook
            return
        case .castleKingside:
            pieces[square(5)] = pieces[square(7)]
            pieces[square(7)] = nil
        case .castleQueenside:
            pieces[square(3)] = pieces[square(0)]
            pieces[square(0)] = nil
        default:
            break
        }
        pieces[m.from] = nil
        pieces[m.to] = piece
    }

    private mutating func apply(_ e: GameEffect) {
        switch e.kind {
        case .cardAcquired:
            if let id = e.source { cards[e.owner.rawValue].append(id) }
        case .pieceSummoned, .pieceTransformed:
            if let sq = e.square { pieces[sq] = e.piece }
        case .pieceDestroyed:
            if let sq = e.square { pieces[sq] = nil }
            if let p = e.piece { forget(p.id) }
        case .kingDisplaced, .piecesSwapped:
            guard let a = e.square, let b = e.toSquare else { return }
            pieces[a] = e.otherPiece
            pieces[b] = e.piece
        case .ghostPlaced: setTile(e.square, .ghost)
        case .sanctuaryPlaced: setTile(e.square, .sanctuary)
        case .tileCollapsed:
            setTile(e.square, .void)
            // This void is new, even where a timed one was: the old timer no longer applies.
            if let square = e.square { timedVoids[square] = nil }
        case .ghostExpired, .sanctuaryUsed: setTile(e.square, .normal)
        case .tileCracked: break  // no tile kind for a crack yet
        case .shieldGained, .shieldRegrown:
            if let p = e.piece { shields[p.id, default: 0] += 1 }
        case .shieldBroken:
            if let p = e.piece, let n = shields[p.id] { shields[p.id] = n > 1 ? n - 1 : nil }
        case .heirMarked:
            if let p = e.piece { heirs.insert(p.id) }
        case .extraMove:
            break
        }
    }

    private mutating func setTile(_ square: Square?, _ kind: TileKind) {
        if let square { tiles[square.index] = kind }
    }
}
