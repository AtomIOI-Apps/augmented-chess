import ChessCore

extension EffectGeometry {
    /// The meshes that are drawn here instead of being packed.
    static func drawn(_ mesh: EffectMesh) -> EffectGeometry? {
        switch mesh {
        case .cocoon: cocoon(upTo: 1)
        // A long shadow that narrows towards its tip at z = -1.
        case .gnomon: EffectGeometry(positions: [[-0.045, 0, 0], [0.045, 0, 0], [-0.012, 0, -1], [0.012, 0, -1]],
                                     normals: Array(repeating: [0, 1, 0], count: 4),
                                     uvs: [[0, 0], [1, 0], [0, 1], [1, 1]], indices: [0, 1, 2, 1, 3, 2])
        case .crack: tileCrack()
        case .rim: rimCrack()
        case .well: well()
        default: nil
        }
    }

    /// Nine flat sides, closed at both ends. `grow` leaves out what has not been spun yet.
    static func cocoon(upTo grow: Float) -> EffectGeometry {
        let profile: [SIMD2<Float>] = [[0.02, 0], [0.62, 0.10], [1, 0.34], [0.98, 0.62], [0.60, 0.88], [0.02, 1]]
        let top = Fx.clamp(grow) * 5, whole = min(4, Int(top)), sides = 9
        var line = Array(profile[0...whole])
        if top > Float(whole) { line.append(profile[whole] + (profile[whole + 1] - profile[whole]) * (top - Float(whole))) }
        func corner(_ j: Int, _ i: Int) -> SIMD3<Float> {
            let a = Float(i % sides) / Float(sides) * Fx.tau
            return [line[j].x * Fx.sine(a), line[j].y, line[j].x * Fx.cosine(a)]
        }
        var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = []
        for j in 0..<line.count - 1 {
            for i in 0..<sides {
                let a = corner(j, i), b = corner(j, i + 1), c = corner(j + 1, i), d = corner(j + 1, i + 1)
                p += [a, b, c, b, d, c]
                n += Array(repeating: Fx.normal(Fx.cross(d - a, c - b)), count: 6)
            }
        }
        return EffectGeometry(positions: p, normals: n, uvs: p.map { [0.5, $0.y] }, indices: Array(p.indices))
    }
}

extension EffectCanvas {
    /// Two wings that beat; `flap` is their angle.
    mutating func butterfly(_ style: EffectStyle, _ x: Float, _ y: Float, _ z: Float, ry: Float, flap: Float, _ s: Float, tilt: Float = 0.25) {
        guard s >= 1e-4 else { return }
        for side: Float in [1, -1] {
            add(.wing, style, EffectPlace(at: [x, y, z], rx: tilt, ry: ry) * EffectPlace(at: .zero, rz: side * flap, size: [side * s, s, s]))
        }
    }

    /// Mother-of-pearl over a piece, and its light on the stone.
    mutating func pearl(_ piece: EffectPiece, _ alpha: Float = 1) {
        guard piece.show, alpha > 0.01 else { return }
        flat(FxLook.rain(.rainbow, 0.95 * alpha * dim(piece.x, piece.z), add: 0.05), piece.x, piece.z, 0.165)
        var film = EffectStyle.glass(.one, 0.5 * alpha, rim: 0.9)
        (film.sparkle, film.smoked) = (false, piece.color == .black)
        var figure = EffectFigure(piece.kind, piece.color, at: piece.at, glass: film)
        figure.scale = piece.scale * 1.012
        self.figure(figure)
    }

    /// The crystal sundial on the frame: five marks, `lit` of them bright, and a hand.
    mutating func sundial(_ at: SIMD3<Float>, _ s: Float, lit: Int, turn: Float = 0) {
        guard s >= 1e-4 else { return }
        let glass = EffectStyle.glass([0.82, 0.88, 1], 0.95, rim: 1.1)
        add(.disc, .solid([0.20, 0.19, 0.34], rough: 0.4), at.x, at.y, at.z, size: [s, s * 0.10, s])
        add(.hoop, glass, at.x, at.y + s * 0.1, at.z, size: [s, s * 0.8, s])
        for i in 0..<5 {
            let a = Float(i) / 5 * Fx.tau, r = s * 0.62
            let mark = i < lit ? EffectStyle.solid([1, 0.92, 0.7], rough: 0.2, emissive: [0.9, 0.72, 0.35]) : .solid([0.42, 0.42, 0.58], rough: 0.3)
            add(.gem, mark, at.x + r * Fx.sine(a), at.y + s * 0.16, at.z - r * Fx.cosine(a), size: [s * 0.17, s * 0.12, s * 0.17])
        }
        add(.gem, glass, at.x + s * 0.22 * Fx.sine(turn), at.y + s * 0.28, at.z - s * 0.22 * Fx.cosine(turn), size: [s * 0.07, s * 0.12, s * 0.34], ry: -turn)
    }
}
