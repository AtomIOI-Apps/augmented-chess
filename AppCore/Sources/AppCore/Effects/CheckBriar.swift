import ChessCore

/// Rose briar: a thorn vine from every checking piece to the King, a coil around him and a rose at his
/// foot. At checkmate it closes over him, falls with him and opens in roses.
/// Lengths are board units, times are seconds after the checking piece has landed.
struct CheckBriar {
    private static let green = EffectStyle.solid([0.235, 0.35, 0.15], rough: 0.72, emissive: [0.03, 0.05, 0.015])
    private static let leaf = EffectStyle.solid([0.33, 0.50, 0.21], rough: 0.70, emissive: [0.04, 0.07, 0.02])
    private static let roseColor: SIMD3<Float> = [0.74, 0.075, 0.16]
    private static let deepColor: SIMD3<Float> = [0.52, 0.035, 0.11]
    /// Big flowers, small ones and falling petals each fill their own batch: one holds 160 copies.
    private static let rose = petals(false), deep = petals(true)
    private static let smallRose = petals(false, rough: 0.56), smallDeep = petals(true, rough: 0.56)
    private static let looseRose = petals(false, flying: true), looseDeep = petals(true, flying: true)

    private static func petals(_ deep: Bool, rough: Float = 0.55, flying: Bool = false) -> EffectStyle {
        .solid(deep ? deepColor : roseColor, rough: rough, emissive: deep ? [0.15, 0.01, 0.03] : [0.24, 0.015, 0.04], flying: flying)
    }

    /// More vines would not fit in a batch, and three already say it.
    static let mostVines = 3
    private static let mostSmallFlowers = 14
    private static let turns: Float = 2.3

    struct Attacker { let at: SIMD2<Float>, arcs: Bool }

    let king: SIMD2<Float>
    /// Nearest first.
    let attackers: [Attacker]
    let isMate: Bool
    /// The toppling King. Coil and roses are drawn in his own frame and fall with him.
    var fall: EffectPlace?

    init(_ view: CheckView, isMate: Bool, stage: EffectStage) {
        let king = stage.xz(view.king)
        self.king = king
        self.isMate = isMate
        func distance(_ p: SIMD2<Float>) -> Float { Fx.length([p.x - king.x, 0, p.y - king.y]) }
        attackers = view.attackers.filter { $0 != view.king }
            .map { Attacker(at: stage.xz($0), arcs: Self.arcs(from: $0, to: view.king, stage)) }
            .enumerated().sorted { (distance($0.element.at), $0.offset) < (distance($1.element.at), $1.offset) }
            .prefix(Self.mostVines).map(\.element)
    }

    /// Knights and moves over other pieces: the vine goes over them too.
    private static func arcs(from a: Square, to k: Square, _ stage: EffectStage) -> Bool {
        let (df, dr) = (k.file - a.file, k.rank - a.rank)
        guard df == 0 || dr == 0 || abs(df) == abs(dr) else { return true }
        let far = max(abs(df), abs(dr))
        guard far > 1 else { return false }
        return (1..<far).contains { i in
            stage.index(at: Square(index: (a.rank + dr.signum() * i) * 8 + a.file + df.signum() * i)) != nil
        }
    }

    // MARK: Drawing

    func draw(on k: inout EffectCanvas, t: Float, gone: Float) {
        guard t > 0, gone > 0.001 else { return }
        var flowers = 0
        for attacker in attackers { vine(&k, attacker, t, gone, &flowers) }
        coil(&k, t, gone)

        // On his head it would hide him.
        let x = king.x + (king.x > 0.3 ? -0.055 : 0.055), z = king.y + 0.056
        Self.flower(&k, EffectPlace(at: [x, 0.058, z]), 0.044, Fx.back(Fx.seg(t, 0.55, 0.90)) * gone)
        if !k.reduceMotion {
            k.burst(FxLook.motes(Self.roseColor, 0.9, add: 0), 10, x, 0.058, z, Fx.seg(t, 0.60, 1.25), radius: 0.11, up: 0.05, fall: 0.2, size: 0.016)
        }
        if isMate { mate(&k, t, gone) }
    }

    /// Rings of petals around a heart, `g` 0 closed ... 1 open.
    private static func flower(_ k: inout EffectCanvas, _ place: EffectPlace, _ s: Float, _ g: Float, lean: Float = 0.25, small: Bool = false) {
        guard g > 0.01 else { return }
        let rose = small ? smallRose : rose, deep = small ? smallDeep : deep
        func ring(_ style: EffectStyle, _ n: Int, _ r: Float, _ tilt: Float, _ offset: Float) {
            for i in 0..<n {
                k.add(.petal, style, place * EffectPlace(at: .zero, rx: Fx.lerp(1.45, tilt, Fx.clamp(g)), ry: Float(i) / Float(n) * Fx.tau + offset,
                                                         size: SIMD3(repeating: s * r * g)))
            }
        }
        ring(deep, 6, 1, lean, 0)
        ring(rose, 5, 0.84, lean + 0.4, 0.5)
        ring(rose, 4, 0.62, lean + 0.72, 0.2)
        ring(deep, 3, 0.42, 1.25, 0.9)
        if !small { k.add(.ball, deep, place * EffectPlace(at: [0, 0.12 * s * g, 0], size: SIMD3(repeating: 0.16 * s * g))) }
    }

    private func vine(_ k: inout EffectCanvas, _ attacker: Attacker, _ t: Float, _ gone: Float, _ flowers: inout Int) {
        let a = attacker.at, d = king - a, length = Fx.length([d.x, 0, d.y])
        guard length > 0.06 else { return }
        let side = SIMD2<Float>(d.y, -d.x) / length, end = 0.052 / length
        func path(_ w: Float) -> SIMD3<Float> {
            let p = a + d * Fx.lerp(end, 1 - end, w) + side * (0.011 * Fx.sine(17 * w) * Fx.bell(w))
            return [p.x, 0.0105 + (attacker.arcs ? 0.03 + 0.20 * Fx.bell(w) : 0), p.y]
        }
        let steps = [26, 22, 16][attackers.count - 1], footSteps = [16, 12, 8][attackers.count - 1]
        let v = Fx.io(Fx.seg(t, 0, 0.38)) * gone
        k.tube(Self.green, from: 0, to: v, steps: steps, radius: { 0.0078 - 0.002 * $0 }, path: path)
        k.tube(Self.green, from: 0, to: Fx.seg(t, 0, 0.25) * gone, steps: footSteps, radius: { _ in 0.0068 }, path: { w in
            let q = w * Fx.tau * 1.05
            return [a.x + 0.05 * Fx.cosine(q), 0.008, a.y + 0.05 * Fx.sine(q)]
        })
        let n = max(3, Int((length / 0.055).rounded()))
        for i in 1..<n {
            let w = Float(i) / Float(n), s = Fx.back(Fx.seg(v, w, w + 0.12)), p = path(w)
            // The dots and rings of a move stay readable.
            guard s > 0, k.dim(p.x, p.z) == 1 else { continue }
            let turn: Float = i % 2 == 1 ? 1 : -1
            k.add(.petal, Self.leaf, p.x, p.y + 0.004, p.z, 0.034 * s, rx: 0.35, ry: Fx.angle(-side.x * turn, -side.y * turn) + 0.3 * turn)
            if i % 3 == 1, flowers < Self.mostSmallFlowers {
                flowers += 1
                let q = side * (-0.012 * turn)
                Self.flower(&k, EffectPlace(at: [p.x + q.x, p.y + 0.008, p.z + q.y]), 0.017, s * gone, small: true)
            }
        }
    }

    /// From the King's own frame (his foot is 0) to the board. Nothing sinks into the stone.
    private func inKing(_ p: SIMD3<Float>, above floor: Float = 0.006) -> SIMD3<Float> {
        var q = fall.map { $0.basis(p) + $0.at } ?? SIMD3(king.x + p.x, p.y, king.y + p.z)
        q.y = max(q.y, floor)
        return q
    }

    private var kingBasis: EffectBasis { fall?.basis ?? .identity }

    private func coil(_ k: inout EffectCanvas, _ t: Float, _ gone: Float) {
        let start = attackers.first.map { Fx.angle($0.at.y - king.y, $0.at.x - king.x) } ?? 0
        func angle(_ w: Float) -> Float { start + w * Fx.tau * Self.turns }
        func path(_ w: Float) -> SIMD3<Float> {
            let r = Fx.lerp(0.060, 0.040, w)
            return inKing([r * Fx.cosine(angle(w)), 0.010 + 0.185 * w, r * Fx.sine(angle(w))])
        }
        let v = Fx.io(Fx.seg(t, 0.30, 0.68)) * gone
        k.tube(Self.green, from: 0, to: v, steps: 44, radius: { 0.0082 - 0.003 * $0 }, path: path)
        for i in 1..<9 {
            let w = Float(i) / 9, s = Fx.back(Fx.seg(v, w, w + 0.1))
            guard s > 0 else { continue }
            let turned = kingBasis * EffectBasis(rx: 0.45, ry: -angle(w) - .pi / 2, rz: 0)
            k.add(.petal, Self.leaf, EffectPlace(turned.scaled(SIMD3(repeating: 0.030 * s)), at: path(w)))
        }
    }

    private func mate(_ k: inout EffectCanvas, _ t: Float, _ gone: Float) {
        k.dusk = max(k.dusk, 0.45 * Fx.io(Fx.clamp(Fx.win(t, 0.5, 3.8, 0.7, 0.6))) * gone)
        for j in 0..<3 {
            k.tube(Self.green, from: 0, to: Fx.seg(t, 0.60, 1.20) * gone, steps: 14, radius: { _ in 0.0062 }, path: { w in
                let a = Float(j) * Fx.tau / 3 + 2.2 * w, r = 0.075 - 0.05 * w
                return inKing([r * Fx.cosine(a), 0.01 + 0.21 * w, r * Fx.sine(a)])
            })
        }
        for i in 0..<13 {
            let n = Float(i), a = 2.4 * n, r = 0.078 - 0.034 * n / 13
            let g = Fx.back(Fx.seg(t, 0.85 + 0.05 * n, 1.20 + 0.05 * n)) * gone
            let at = inKing([r * Fx.cosine(a), 0.015 + 0.19 * n / 13, r * Fx.sine(a)], above: 0.012)
            Self.flower(&k, EffectPlace(at: at), 0.034 - 0.006 * Float(i % 3), g, lean: 0.3)
        }
        for i in 0..<46 {
            let late = Fx.rnd(i, 1), v = Fx.seg(t, 1 + 1.1 * late, 2.2 + 1.6 * late)
            guard v > 0 else { continue }
            let n = Float(i), a = Fx.rnd(i, 2) * Fx.tau, r = 0.09 + 0.40 * Fx.rnd(i, 3).squareRoot()
            let x = Fx.clamp(king.x + r * Fx.cosine(a) + 0.03 * Fx.sine(7 * v + n) * (1 - v), -0.47, 0.47)
            let z = Fx.clamp(king.y + r * Fx.sine(a), -0.47, 0.47)
            k.add(.petal, i % 3 == 0 ? Self.looseDeep : Self.looseRose, x, 0.004 + 0.42 * (1 - v), z, 0.021 * gone * min(1, 6 * v),
                  rx: 0.25 + 1.1 * (1 - v) * Fx.sine(n + 9 * v), ry: a + 4 * v)
        }
    }
}
