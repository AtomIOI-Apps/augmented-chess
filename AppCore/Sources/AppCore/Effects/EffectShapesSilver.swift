import ChessCore

/// Looks shared by the Silver cards: plain daylight, small and quick, close to the stone.
enum SilverLook {
    static let tint: SIMD3<Float> = [0.62, 0.84, 1]
    /// The way a band lies on the stone, and the way a loose ribbon shows its face.
    static let lying: SIMD3<Float> = [0, 1, 0.01], waving: SIMD3<Float> = [0, 0.8, 0.6]
    static func shine(_ alpha: Float = 1, add: Float = 0.25) -> EffectStyle { .picture(.streak, tint, alpha, add: add) }
    /// Glows more than the page's satin: the app has no surroundings for it to mirror.
    static func satin(_ alpha: Float = 1) -> EffectStyle { .solid([0.86, 0.92, 0.98], alpha, metal: 0.55, rough: 0.28, emissive: [0.58, 0.70, 0.66]) }
    static let drops = EffectStyle.picture(.drop, flying: true)
    static let soil = EffectStyle.solid([0.36, 0.25, 0.16], rough: 0.95)
    static let light: SIMD3<Float> = [0.9, 0.97, 1]
}

extension EffectStage {
    /// +1 when the owner sits where the viewer sits, -1 on the far side: multiply every z step of the page.
    var near: Float { -forward }
    /// The owner's pieces of these kinds that are on the board.
    func own(_ kinds: PieceKind...) -> [EffectPiece] { pieces.filter { $0.color == owner && kinds.contains($0.kind) && $0.show } }
    /// In the order of the page: the owner's far rows first, then from the a-file on.
    func ownIndices(_ kinds: PieceKind...) -> [Int] {
        let side: Float = viewer == .white ? 1 : -1
        func place(_ i: Int) -> Float { pieces[i].z0 * near * 100 + pieces[i].x0 * side }
        return pieces.indices.filter { pieces[$0].color == owner && kinds.contains(pieces[$0].kind) }.sorted { place($0) < place($1) }
    }
    /// False once a card that works once per match has been used.
    func isUnused(_ card: AugmentID) -> Bool { facts.usesLeft[owner]?[card] != 0 }
}

extension EffectPiece {
    /// Place along the row, 0 on the viewer's left and 1 on the right.
    var order: Float { (x0 + 0.42) / 0.84 }
}

extension EffectCanvas {
    /// The short silver twinkle.
    mutating func glint(_ x: Float, _ y: Float, _ z: Float, _ u: Float, _ s: Float = 0.08) {
        guard u > 0, u < 1 else { return }
        sprite(FxLook.rain(.star, 1, add: 0.55), x, y, z, s * Fx.bell(u), roll: 0.2)
    }

    /// A band whose width grows from tail (0) to head (1).
    mutating func trail(_ style: EffectStyle, from u0: Float, to u1: Float, steps: Int, up: SIMD3<Float>? = nil,
                        width: (Float) -> Float, path: (Float) -> SIMD3<Float>) {
        ribbon(style, from: u0, to: u1, steps: steps, up: up, width: { width(($0 - u0) / (u1 - u0)) }, path: path)
    }

    /// A pawn of dew: foot, body and head from one mesh, so a ghost costs one swarm.
    mutating func ghostPawn(_ alpha: Float, _ x: Float, _ z: Float) {
        let dew = EffectStyle.glass(FxLook.dew, alpha, hue: 0.5)
        add(.ball, dew, x, 0.011, z, size: [0.027, 0.011, 0.027])
        add(.ball, dew, x, 0.040, z, size: [0.014, 0.032, 0.014])
        add(.ball, dew, x, 0.075, z, 0.017)
    }
}
