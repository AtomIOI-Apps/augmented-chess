import ChessCore

/// Shared looks of Phantom Cavalry, Heir Apparent, Necromancer's Toll and Vanguard Swap.
extension FxLook {
    static let mist: SIMD3<Float> = [1, 0.95, 0.85], mistGold: SIMD3<Float> = [1, 0.80, 0.42]
    static func sunny(_ alpha: Float = 1, add: Float = 0.3) -> EffectStyle { .picture(.streak, sun, alpha, add: add) }
    /// Living gold: vines and roots.
    static let root = EffectStyle.solid([1, 0.80, 0.36], metal: 0.75, rough: 0.38, emissive: [0.32, 0.19, 0.03])
}

extension EffectStage {
    /// The stone of a square in the colours of the board that is shown.
    func stone(_ square: Square) -> EffectStyle { .solid(isLight(square) ? stones.light : stones.dark, rough: 0.64) }
}

extension EffectCanvas {
    /// The Knight that is not there: mist with a golden edge, see-through and without weight.
    /// `fly` 0...1 blows it away.
    mutating func fogHorse(_ stage: EffectStage, _ x: Float, _ y: Float, _ z: Float, _ t: Float, _ alpha: Float, scale: Float = 1,
                           lean: Float = 0, fly: Float = 0) {
        guard alpha > 0.01 else { return }
        // It looks where the board's own Knights look: ahead, and a little towards the middle.
        let turn = Fx.angle(-x, stage.forward * 1.5 * Fx.square), s = 0.205 * scale, soft = min(1, alpha)
        flat(.picture(.blob, [0.12, 0.10, 0.06], 0.35 * soft), x, z, 0.104 * scale)
        add(.knight, .fog(alpha), EffectPlace(at: [x + fly * 0.16, y + 0.006 + 0.006 * Fx.sine(t * 2) + fly * 0.07, z], rx: lean, ry: turn,
                                              rz: -0.4 * fly, size: [s, s * (1 + 0.3 * fly), s]))
    }

    /// Two wings that beat; `flap` is their lift in radians.
    mutating func butterfly(_ style: EffectStyle, _ x: Float, _ y: Float, _ z: Float, ry: Float, flap: Float, _ s: Float, tilt: Float) {
        for side: Float in [1, -1] {
            add(.wing, style, EffectPlace(at: [x, y, z], rx: tilt, ry: ry) * EffectPlace(at: .zero, rz: side * flap, size: [side * s, s, s]))
        }
    }

    /// Mist rolling outwards over the stone; `u` 0...1.
    mutating func mistRoll(_ x: Float, _ z: Float, _ u: Float, _ count: Int, seed: Int, radius: Float = 0.22) {
        guard u > 0, u < 1 else { return }
        let alpha = (20 * 0.9 * Fx.power(1 - u, 0.8)).rounded() / 20
        for i in 0..<count {
            let a = Float(i) * 2.4 + Float(seed), r = radius * (0.25 + 0.75 * Fx.rnd(i, seed)) * Fx.out(u)
            sprite(.picture(.puff, i % 3 != 0 ? FxLook.mist : FxLook.mistGold, alpha, flying: true),
                   x + r * Fx.cosine(a), 0.015 + 0.06 * u * Fx.rnd(i, 9), z + r * 0.8 * Fx.sine(a), 0.07 + 0.10 * u, roll: a + u)
        }
    }

    /// The four parts of one square's broken stone. `place` gives the offset and the tilt (x, z) of each part.
    mutating func brokenStone(_ stage: inout EffectStage, _ square: Square, _ place: (Int) -> (offset: SIMD3<Float>, tilt: SIMD2<Float>)) {
        let c = stage.xz(square), stone = stage.stone(square)
        stage.openSquares.insert(square)
        for (i, mesh) in [EffectMesh.chunk0, .chunk1, .chunk2, .chunk3].enumerated() {
            let part = place(i), rest = Self.stoneParts[i]
            add(mesh, stone, c.x + rest.x + part.offset.x, part.offset.y, c.y + rest.y + part.offset.z, 1, rx: part.tilt.x, rz: part.tilt.y)
        }
    }
    /// Where the parts lie in their square (x, z).
    private static let stoneParts: [SIMD2<Float>] = {
        let ways: [[SIMD2<Float>]] = [jag([0.43, 0.42], [0.44, 0], 1), jag([0.43, 0.42], [0, 0.36], 2), jag([0.43, 0.42], [0.62, 0.61], 3),
                                      jag([0.62, 0.61], [1, 0.54], 4), jag([0.62, 0.61], [0.58, 1], 5)]
        let a = ways[0], b = ways[1], m = ways[2], c = ways[3], d = ways[4]
        func back(_ way: [SIMD2<Float>]) -> [SIMD2<Float>] { way.reversed() }
        let outlines: [[SIMD2<Float>]] = [
            [[0, 0]] + back(a) + b.dropFirst(), [[1, 0], [1, 0.54]] + back(c).dropFirst() + back(m).dropFirst() + a.dropFirst(),
            [[1, 1]] + back(d) + c.dropFirst(), [[0, 1], [0, 0.36]] + back(b).dropFirst() + m.dropFirst() + d.dropFirst()
        ]
        return outlines.map { p in
            var sum = SIMD2<Float>.zero, area: Float = 0
            for i in p.indices {
                let q = p[(i + 1) % p.count], k = p[i].x * q.y - q.x * p[i].y
                area += k
                sum += (p[i] + q) * k
            }
            return (sum / (3 * area) - SIMD2(0.5, 0.5)) * Fx.square
        }
    }()
    private static func jag(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ seed: Int) -> [SIMD2<Float>] {
        let d = b - a
        return [a] + (1..<5).map { i in
            let t = Float(i) / 5, k = (Fx.rnd(seed * 9 + i) - 0.5) * 0.13
            return [a.x + d.x * t - d.y * k, a.y + d.y * t + d.x * k]
        } + [b]
    }
}
