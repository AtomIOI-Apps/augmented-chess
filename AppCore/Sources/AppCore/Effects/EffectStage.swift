import ChessCore

/// A piece as a clip sees it. Change the fields; the board puts everything back afterwards.
public struct EffectPiece: Equatable, Sendable {
    public let id: PieceID
    public let kind: PieceKind
    public let color: PlayerColor
    /// Where it stood when the clip started.
    public let x0: Float, z0: Float
    public var x: Float, y: Float, z: Float
    /// How far the player's hand holds it above its place (a selected piece). Clips only read it.
    public var lift: Float = 0
    /// Extra turns on top of the way it faces.
    public var rx: Float = 0, ry: Float = 0, rz: Float = 0
    public var scale: Float = 1, scaleY: Float = 1
    public var alpha: Float = 1
    public var show = true
    /// Glow 0...1 in `glowColor`.
    public var glow: Float = 0
    public var glowColor: SIMD3<Float> = [1, 0.9, 0.6]

    public init(id: PieceID, kind: PieceKind, color: PlayerColor, x: Float, z: Float, y: Float = 0) {
        (self.id, self.kind, self.color, x0, z0, self.x, self.y, self.z) = (id, kind, color, x, z, x, y, z)
    }
    public var at: SIMD3<Float> { get { [x, y, z] } set { (x, y, z) = (newValue.x, newValue.y, newValue.z) } }

    /// Height of the head, half width of the foot, height of the waist.
    public var tall: Float { switch kind { case .pawn: 0.092; case .rook: 0.137; case .knight: 0.162; case .bishop: 0.173; case .queen: 0.205; case .king: 0.238 } }
    public var foot: Float { switch kind { case .pawn: 0.027; case .rook: 0.044; case .knight: 0.042; case .bishop: 0.033; case .queen: 0.045; case .king: 0.048 } }
    public var waist: Float { switch kind { case .pawn: 0.036; case .rook: 0.062; case .knight: 0.066; case .bishop: 0.062; case .queen: 0.078; case .king: 0.086 } }

    /// Lands with a short squash; `u` runs 0...1.
    public mutating func squash(_ u: Float, _ amount: Float = 0.16) {
        let b = Fx.bell(u) * amount
        scaleY *= 1 - b
        scale *= 1 + b * 0.35
    }
}

/// What the cards have left on the board, read from the projection.
public struct EffectFacts: Equatable, Sendable {
    public struct Tile: Hashable, Sendable {
        public var square: Square, owner: PlayerColor
        public init(square: Square, owner: PlayerColor) { (self.square, self.owner) = (square, owner) }
    }
    public var cards: [PlayerColor: Set<AugmentID>] = [:]
    public var sanctuaries: [Tile] = []
    public var shields: Set<PieceID> = []
    /// Counters by owner and card (captures, checks, uses left).
    public var counters: [PlayerColor: [AugmentID: HUDProgress]] = [:]
    public var usesLeft: [PlayerColor: [AugmentID: Int]] = [:]
    public var kings: [PlayerColor: PieceID] = [:]
    public var ghosts: [Tile] = []
    public var heirs: Set<PieceID> = []
    /// Squares that fall next, and squares that are gone.
    public var cracked: Set<Square> = []
    public var holes: Set<Square> = []
    /// Turns until a card is ready again.
    public var cooldowns: [PlayerColor: [AugmentID: Int]] = [:]
    /// Cards whose work still waits for room (Reinforcements with a full row).
    public var waiting: [PlayerColor: Set<AugmentID>] = [:]
    /// Glass Cannon's armoured pieces: how many sixths of the glass are there. 0 when just broken, 6 with a shield.
    public var glass: [PieceID: Int] = [:]
    /// Pieces the Recombobulator changed, as far as this phone has seen it: the position does not tell.
    public var changed: Set<PieceID> = []
    /// Players whose Sixfold flower has no room on this screen. Their card shows the count.
    public var hiddenFlowers: Set<PlayerColor> = []
    /// Double Time's first move while it is only previewed.
    public var firstStep: EffectFirstStep?

    public init() {}
    public init(_ projection: MatchProjection) {
        for view in projection.squares {
            if view.tile.kind == .sanctuary, let owner = view.tile.owner { sanctuaries.append(Tile(square: view.square, owner: owner)) }
            if view.tile.kind == .ghost, let owner = view.tile.owner { ghosts.append(Tile(square: view.square, owner: owner)) }
            if view.tile.kind == .void { holes.insert(view.square) } else if view.isCracked { cracked.insert(view.square) }
            guard let piece = view.piece else { continue }
            if view.isHeir { heirs.insert(piece.id) }
            if (view.status?.shield ?? 0) > 0 { shields.insert(piece.id) }
            if let status = view.status, status.tags[GlassCannon.glassTag] != nil {
                glass[piece.id] = status.shield > 0 ? 6 : max(0, 6 - (status.tags[GlassCannon.regrowTag] ?? 6))
            }
            if piece.kind == .king { kings[piece.color] = piece.id }
        }
        for player in projection.players {
            cards[player.color] = Set(player.pills.map(\.id))
            for pill in player.pills {
                counters[player.color, default: [:]][pill.id] = pill.progress ?? Self.progress(pill.counterText)
                usesLeft[player.color, default: [:]][pill.id] = pill.usesRemaining
                cooldowns[player.color, default: [:]][pill.id] = pill.cooldown
                if pill.counterText == "Waiting" { waiting[player.color, default: []].insert(pill.id) }
            }
        }
    }
    /// "1/2" as numbers.
    static func progress(_ text: String?) -> HUDProgress? {
        let parts = (text ?? "").split(separator: "/").compactMap { Int($0) }
        return parts.count == 2 ? HUDProgress(value: parts[0], goal: parts[1]) : nil
    }
}

/// The board during one clip, seen from the viewer's seat.
public struct EffectStage: Sendable {
    /// Whose card this is, and who is looking.
    public var owner: PlayerColor
    public let viewer: PlayerColor
    public var pieces: [EffectPiece]
    public var facts: EffectFacts
    /// Squares whose stone is gone for a moment (a pit, a lifted lid). Taps still work there.
    public var openSquares: Set<Square> = []
    /// Squares whose stone stands higher or lower than usual.
    public var tileHeights: [Square: Float] = [:]
    /// Colours of the board's stone; the page's until the board sets its own.
    public var stones: (light: SIMD3<Float>, dark: SIMD3<Float>) = ([0.85, 0.81, 0.735], [0.455, 0.56, 0.475])

    public init(owner: PlayerColor, viewer: PlayerColor, pieces: [EffectPiece], facts: EffectFacts) {
        (self.owner, self.viewer, self.pieces, self.facts) = (owner, viewer, pieces, facts)
    }

    /// Resting pieces of a projection.
    public init(_ projection: MatchProjection, owner: PlayerColor, viewer: PlayerColor) {
        self.init(owner: owner, viewer: viewer, pieces: [], facts: EffectFacts(projection))
        for view in projection.squares {
            guard let piece = view.piece else { continue }
            let at = xz(view.square)
            pieces.append(EffectPiece(id: piece.id, kind: piece.kind, color: piece.color, x: at.x, z: at.y))
        }
    }

    /// Centre of a square: `.x` is x, `.y` is z.
    public func xz(_ square: Square) -> SIMD2<Float> {
        let p = SIMD2<Float>((Float(square.file) - 3.5) * Fx.square, (3.5 - Float(square.rank)) * Fx.square)
        return viewer == .black ? p * -1 : p
    }
    /// -1 when the owner moves away from the viewer, +1 when towards. The page is drawn with -1: multiply z steps.
    public var forward: Float { owner == viewer ? -1 : 1 }
    /// White plays with daisies, Black with plum blossom.
    public var plum: Bool { owner == .black }
    public func isLight(_ square: Square) -> Bool { (square.file + square.rank) % 2 == 1 }

    /// Index of a piece in `pieces`.
    public func index(_ id: PieceID?) -> Int? { id.flatMap { id in pieces.firstIndex { $0.id == id } } }
    public func index(at square: Square?) -> Int? {
        guard let square else { return nil }
        let p = xz(square)
        return pieces.firstIndex { abs($0.x0 - p.x) < 0.01 && abs($0.z0 - p.y) < 0.01 }
    }
    public func mover(_ cue: EffectCue) -> Int? { index(cue.piece) ?? index(at: cue.from) }
    public func all(_ kinds: PieceKind..., of color: PlayerColor) -> [Int] {
        pieces.indices.filter { pieces[$0].color == color && kinds.contains(pieces[$0].kind) && pieces[$0].show }
    }

    /// Hops a piece to `target` (x, z); `u` runs 0...1, `height` is the apex.
    public mutating func go(_ i: Int, to target: SIMD2<Float>, _ u: Float, height: Float = 0.06, ease: (Float) -> Float = Fx.io) {
        let u = Fx.clamp(u), v = ease(u)
        pieces[i].x = Fx.lerp(pieces[i].x0, target.x, v)
        pieces[i].z = Fx.lerp(pieces[i].z0, target.y, v)
        pieces[i].y = max(0, height * 4 * u * (1 - u))
    }
}
