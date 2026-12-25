import ChessCore

/// A piece that is only drawn, never played: a shape in a cocoon, the after-image of a first move, a sheen.
/// The board draws it with its own piece shapes. Same space as the rest of the canvas.
public struct EffectFigure: Equatable, Sendable {
    public var kind: PieceKind
    public var color: PlayerColor
    public var at: SIMD3<Float>
    /// Extra turn on top of the way such a piece faces.
    public var turn: Float = 0
    /// Leans about x and z, from its foot.
    public var tilt: SIMD2<Float> = .zero
    /// A lean like a rearing horse's, on top of the turn: the axis it turns about, as long as the angle.
    public var lean: SIMD3<Float> = .zero
    public var scale: Float = 1
    public var alpha: Float = 1
    public var glow: Float = 0
    public var glowColor: SIMD3<Float> = .one
    /// Nil: the piece's own stone. Else thin glass, whose hue and wheel are not used.
    public var glass: EffectStyle?

    public init(_ kind: PieceKind, _ color: PlayerColor, at: SIMD3<Float>, glass: EffectStyle? = nil) {
        (self.kind, self.color, self.at, self.glass) = (kind, color, at, glass)
    }
}

/// A piece that became another one.
public struct EffectChange: Equatable, Sendable {
    public var piece: PieceID?
    public var square: Square
    public var old: PieceKind
    public init(piece: PieceID? = nil, square: Square, old: PieceKind) { (self.piece, self.square, self.old) = (piece, square, old) }
}

/// A piece on a square that falls: gone, or a King that leaps to the next square.
public struct EffectFall: Equatable, Sendable {
    public var piece: PieceID?
    public var kind: PieceKind, color: PlayerColor
    public var from: Square
    public var to: Square?
    /// What it wore when its square gave way: sixths of glass armour, and a shield ring.
    public var glass: Int?
    public var shielded = false
    public init(piece: PieceID? = nil, _ kind: PieceKind, _ color: PlayerColor, from: Square, to: Square? = nil) {
        (self.piece, self.kind, self.color, self.from, self.to) = (piece, kind, color, from, to)
    }
}

/// The first move of a double turn: only previewed, or just played.
public struct EffectFirstStep: Equatable, Sendable {
    public var owner: PlayerColor, kind: PieceKind
    public var from: Square, to: Square
    public init(owner: PlayerColor, kind: PieceKind, from: Square, to: Square) {
        (self.owner, self.kind, self.from, self.to) = (owner, kind, from, to)
    }
    public init(_ step: StepEvent) { self.init(owner: step.mover, kind: step.pieceKind, from: step.move.from, to: step.landedOn) }
}

extension EffectStage {
    func index(_ fall: EffectFall) -> Int? { index(fall.piece) ?? (fall.piece == nil ? index(at: fall.from) : nil) }
    func index(_ change: EffectChange) -> Int? { index(change.piece) ?? index(at: change.square) }
}

extension EffectCue {
    /// Changed pieces look as before, and what comes with them is unseen, until the clip of this pick begins.
    func holdBack(_ canvas: inout EffectCanvas, _ stage: inout EffectStage) {
        // Given up, but still seen until their clip begins.
        for knight in gone {
            let at = stage.xz(knight.square)
            canvas.figure(EffectFigure(knight.old, owner, at: [at.x, 0, at.y]))
        }
        guard !changes.isEmpty else { return }
        for change in changes {
            guard let i = stage.index(change) else { continue }
            stage.pieces[i].show = false
            canvas.figure(EffectFigure(change.old, stage.pieces[i].color, at: stage.pieces[i].at))
        }
        if let i = stage.index(piece) { stage.pieces[i].show = false }
    }
}
