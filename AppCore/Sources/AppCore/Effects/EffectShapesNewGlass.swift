import ChessCore

/// Glass Cannon's armour: a faceted glass sleeve that stands around a piece from its foot to its top.
struct GlassArmour {
    let mesh: EffectMesh
    /// The sleeve is cut for Rooks and Bishops; the Queen of a Recombobulator wears a Bishop's, let out to fit.
    let size: SIMD3<Float>
    private let outline: [SIMD2<Float>]

    init(_ kind: PieceKind) {
        if kind == .rook {
            (mesh, size, outline) = (.armr, .one, Self.rook)
        } else {
            let wide: Float = kind == .bishop ? 1 : 0.053 / 0.044, high: Float = [.queen: 1.19, .king: 1.38, .knight: 0.94, .pawn: 0.54][kind] ?? 1
            (mesh, size, outline) = (.armb, [wide, high, wide], Self.bishop)
        }
    }

    /// Radius and height, from the foot up, as on the page.
    private static let rook: [SIMD2<Float>] = [[0.045, 0.001], [0.053, 0.02], [0.049, 0.05], [0.037, 0.078], [0.047, 0.112], [0.05, 0.142], [0.034, 0.158], [0.001, 0.160]]
    private static let bishop: [SIMD2<Float>] = [[0.036, 0.001], [0.044, 0.02], [0.040, 0.046], [0.026, 0.066], [0.036, 0.1], [0.036, 0.122], [0.022, 0.158], [0.001, 0.192]]

    /// A place on the glass: `u` from the foot (0) to the shoulder (1), `a` around it.
    func point(_ u: Float, _ a: Float) -> SIMD3<Float> {
        let f = u * Float(outline.count - 2), i = min(Int(f), outline.count - 2)
        let p = outline[i] + (outline[i + 1] - outline[i]) * (f - Float(i))
        return SIMD3<Float>(p.x * Fx.sine(a), p.y, p.x * Fx.cosine(a)) * size
    }

    /// Places all over a Knight, where its splinters come from.
    static let knight: [SIMD3<Float>] = [
        [-0.0186, 0.161, 0.0121], [-0.0235, 0.1214, 0.0089], [-0.0209, 0.105, -0.015], [-0.0035, 0.154, 0.008], [-0.016, 0.157, 0.0135],
        [-0.0099, 0.0879, 0.013], [-0.0213, 0.0871, 0.0007], [-0.0241, 0.1446, 0.002], [0.025, 0.1553, 0.0113], [0.0244, 0.1174, -0.0064],
        [0.0095, 0.0937, 0.0122], [0.003, 0.1475, -0.0199], [0.0238, 0.1384, 0.0016], [0.003, 0.0991, 0.0516], [0.0105, 0.0829, 0.0155],
        [-0.0039, 0.0668, -0.041], [-0.023, 0.0118, -0.0316], [0.0339, 0.0118, -0.0195], [0.0364, 0.0101, 0.0211], [0.0167, 0.0002, -0.0375],
        [-0.015, 0, -0.0343], [-0.0157, 0.0124, 0.0353], [0.0241, 0.0161, -0.0334], [0.0344, 0.024, -0.0198], [-0.0143, 0.0281, 0.0331],
        [-0.0378, 0.0241, -0.0122], [0, 0.0388, 0.0282], [0.0052, 0.0387, 0.0279], [-0.0248, 0.0538, 0.0179], [-0.0265, 0.044, -0.0146],
        [0, 0.0449, -0.0305], [0.0164, 0.1065, 0.0307], [-0.0058, 0.1514, -0.0003], [0.0285, 0, 0.0159],
    ]
}

extension EffectGeometry {
    /// Only the part of a mesh whose picture height (v) is at most `grow`: glass that climbs from its foot.
    func cut(upTo grow: Float) -> EffectGeometry {
        typealias Corner = (p: SIMD3<Float>, n: SIMD3<Float>, uv: SIMD2<Float>)
        var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = []
        for i in stride(from: 0, to: indices.count - 2, by: 3) {
            let corners: [Corner] = (0..<3).map { let j = Int(indices[i + $0]); return (positions[j], normals[j], uvs[j]) }
            var kept: [Corner] = []
            for j in 0..<3 {
                let a = corners[j], b = corners[(j + 1) % 3]
                if a.uv.y <= grow { kept.append(a) }
                guard (a.uv.y <= grow) != (b.uv.y <= grow) else { continue }
                let f = (grow - a.uv.y) / (b.uv.y - a.uv.y)
                kept.append((a.p + (b.p - a.p) * f, a.n + (b.n - a.n) * f, a.uv + (b.uv - a.uv) * f))
            }
            guard kept.count >= 3 else { continue }
            for j in 1..<kept.count - 1 {
                for c in [kept[0], kept[j], kept[j + 1]] { p.append(c.p); n.append(c.n); uv.append(c.uv) }
            }
        }
        return EffectGeometry(positions: p, normals: n, uvs: uv, indices: Array(p.indices))
    }
}
