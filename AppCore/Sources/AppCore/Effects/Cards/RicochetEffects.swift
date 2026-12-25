import ChessCore

/// Ricochet Bishops: golden rails on both sides of the board. The Bishop becomes a streak of sunlight,
/// strikes the rail and shoots off the other way.
enum RicochetEffects {
    static let id: AugmentID = "ricochetBishops"
    private static let pale: SIMD3<Float> = [1, 0.98, 0.88]
    private static let specks = FxLook.motes(FxLook.sun, add: 0.4)

    private static func sunny(_ alpha: Float, _ add: Float = 0.3) -> EffectStyle { .picture(.streak, FxLook.sun, alpha, add: add) }

    /// Both rails; `g` lets them grow from the owner's side, `hot` lets them glow. They shine by
    /// themselves more than the page's: the app has no surroundings for the metal to mirror.
    private static func rails(_ k: inout EffectCanvas, _ stage: EffectStage, _ g: Float, hot: Float = 0) {
        let style = EffectStyle.gold(emissive: [0.80 + 0.20 * hot, 0.74 + 0.24 * hot, 0.30 + 0.45 * hot])
        for s: Float in [-1, 1] {
            k.add(.box, style, s * 0.487, 0.002, -stage.forward * (0.48 - 0.48 * g), size: [0.013, 0.012, 0.96 * g])
        }
    }

    /// The square at the rail where the way turns. The cue has only both ends, but one bounce leaves at
    /// most two ways of the right length; when both fit, the one without a piece in it was played.
    static func bounce(from: Square, to: Square, isFree: (Square) -> Bool = { _ in true }) -> Square? {
        let ranks = abs(to.rank - from.rank), up = to.rank > from.rank ? 1 : -1
        func way(_ edge: Int) -> [Square]? {
            let out = abs(edge - from.file)
            guard ranks > 0, out + abs(edge - to.file) == ranks else { return nil }
            let step = edge > from.file ? 1 : -1
            return (0...ranks).compactMap { n in
                Square(file: n <= out ? from.file + step * n : edge - step * (n - out), rank: from.rank + up * n)
            }
        }
        let ways = [7, 0].compactMap { edge in way(edge).map { (edge, $0) } }
        let played = ways.first { $0.1.dropFirst().dropLast().allSatisfy(isFree) } ?? ways.first
        return played.flatMap { edge, _ in Square(file: edge, rank: from.rank + up * abs(edge - from.file)) }
    }

    private static func bend(_ stage: EffectStage, _ cue: EffectCue) -> EffectBend? {
        guard let from = cue.from, let to = cue.to else { return nil }
        let corner = bounce(from: from, to: to) { stage.index(at: $0) == nil }
        return EffectBend([from, corner, to].compactMap { $0 }.map { square in
            let p = stage.xz(square)
            return [p.x, 0.05, p.y]
        })
    }

    /// Where the beam touches the rail.
    private static func touch(_ way: EffectBend) -> SIMD3<Float>? {
        guard way.corners.count == 3 else { return nil }
        let c = way.corners[1]
        return [c.x < 0 ? -0.482 : 0.482, 0.05, c.z]
    }

    static let card = CardEffects(
        id: id,
        owned: EffectOwnedLook { k, stage, _ in rails(&k, stage, 1) },
        clips: [.pick: pick, .use: use, .echo: echo],
        still: { k, stage, cue, alpha in
            guard cue.moment != .pick, let way = bend(stage, cue) else { return }
            k.bentRay(sunny(0.95 * alpha), way, to: 1, width: 0.06)
        },
        demo: EffectDemo(
            fen: "r1b2rk1/ppp2p1p/2n5/3q4/8/2P5/PP2BPPP/R2Q1RK1 w - - 0 1",
            stills: [(.pick, 0.36), (.pick, 0.84), (.owned, 0), (.use, 0.35)],
            cue: { moment in
                moment == .pick ? EffectCue(id, moment, owner: .white)
                    : EffectCue(id, moment, owner: .white, step: 0, from: .named("e2"), to: .named("f7"))
            }))

    private static let pick = EffectClip(length: 1.2) { k, stage, cue, t in
        k.glowWarm(t, 1.2, 0.9, push: 0)
        rails(&k, stage, Fx.io(Fx.seg(t, 0.02, 0.40)), hot: Fx.bell(Fx.seg(t, 0.3, 1.1)) * 0.8)
        let side = -stage.forward
        let zigzag: [SIMD3<Float>] = [[-0.12, 0.06, 0.52], [0.48, 0.06, 0.32], [-0.48, 0.06, 0.10], [0.48, 0.06, -0.12], [-0.48, 0.06, -0.34], [0.2, 0.06, -0.60]]
        let way = EffectBend(zigzag.map { [$0.x, $0.y, $0.z * side] })
        let u = Fx.seg(t, 0.24, 0.82), a = 1 - Fx.seg(t, 0.88, 1.2)
        if u > 0 {
            k.bentRay(sunny(0.95 * a, 0.35), way, to: u, width: 0.075)
            k.bentRay(.picture(.streak, pale, 0.95 * a, add: 0.6), way, to: u, width: 0.022)
        }
        for (i, hit) in [(1, Float(0.175)), (2, 0.39), (3, 0.605), (4, 0.82)] {
            let b = 0.24 + 0.58 * hit, v = Fx.seg(t, b, b + 0.3), q = way.corners[i]
            guard v > 0, v < 1 else { continue }
            k.sprite(.picture(.ripple, FxLook.sun, 1 - v, add: 0.3), q.x, q.y, q.z, 0.05 + 0.22 * Fx.out(v))
            k.spark(q, v, 0.30)
            k.burst(specks, 8, q.x, q.y, q.z, v, radius: 0.1, up: 0.08, size: 0.024, seed: i)
        }
        if u > 0, u < 1 {
            let q = way(u)
            k.halo(FxLook.sun, 1, q.x, q.y, q.z, 0.2, add: 0.5)
        }
        for i in stage.all(.bishop, of: cue.owner) {
            stage.pieces[i].glow = 0.6 * Fx.bell(Fx.seg(t, 0.5, 1.15))
            stage.pieces[i].glowColor = FxLook.sun
        }
    }

    /// The page lands at 0.38 s. The shortest bounce may take 0.335 s here (0.15 s over the plain move),
    /// so the flight runs a little faster and the rest a little slower.
    static let lands: Float = 0.335
    static func pageTime(_ t: Float) -> Float { t < lands ? t * 0.38 / lands : 0.38 + (t - lands) * 0.32 / (0.7 - lands) }

    private static let use = EffectClip(length: 0.7, lands: lands) { k, stage, cue, seconds in
        guard let i = stage.mover(cue), let way = bend(stage, cue) else { return }
        let t = pageTime(seconds), turn = way.share(1), end = way.corners[way.corners.count - 1]
        let u = t < 0.22 ? turn * Fx.inn(Fx.seg(t, 0.06, 0.22)) : turn + (1 - turn) * Fx.out(Fx.seg(t, 0.22, 0.38))
        let a = 1 - Fx.seg(t, 0.46, 0.7), q = way(u)
        k.warm = 0.45 * Fx.bell(t / 0.7)
        (stage.pieces[i].x, stage.pieces[i].z) = (q.x, q.z)
        stage.pieces[i].glowColor = [1, 0.90, 0.55]
        stage.pieces[i].glow = Fx.clamp(Fx.win(t, 0, 0.5, 0.05, 0.16))
        stage.pieces[i].scale = 1 - 0.45 * Fx.clamp(Fx.win(t, 0.05, 0.42, 0.05, 0.08))
        stage.pieces[i].y = 0.02 * Fx.clamp(Fx.win(t, 0.05, 0.38, 0.06, 0.06))
        stage.pieces[i].squash(Fx.seg(t, 0.38, 0.52), 0.1)
        rails(&k, stage, 1, hot: Fx.bell(Fx.seg(t, 0.2, 0.6)))
        if t > 0.05 {
            k.bentRay(sunny(0.95 * a), way, to: u, width: 0.085)
            k.bentRay(.picture(.streak, pale, a, add: 0.55), way, to: u, width: 0.026)
            k.halo(FxLook.sun, 0.9 * Fx.win(t, 0.05, 0.5, 0.04, 0.14), q.x, 0.06, q.z, 0.24, add: 0.45)
        }
        let v = Fx.seg(t, 0.22, 0.52)
        if v > 0, let hit = touch(way) {
            k.sprite(.picture(.ripple, FxLook.sun, 1 - v, add: 0.3), hit.x, hit.y, hit.z, 0.06 + 0.34 * Fx.out(v))
            k.sprite(.picture(.ripple, [1, 0.95, 0.8], 1 - v, add: 0.4), hit.x, hit.y, hit.z, 0.04 + 0.2 * Fx.out(v))
            k.spark(hit, v, 0.34)
            k.burst(specks, 20, hit.x, 0.04, hit.z, v, radius: 0.16, up: 0.12, size: 0.028, seed: 3)
        }
        k.puffs(end.x, end.z, Fx.seg(t, 0.37, 0.65), 0.18, color: [1, 0.88, 0.6])
        k.light(FxLook.sun, 0.06 * Fx.win(t, 0.05, 0.6, 0.05, 0.3), q.x, 0.2, q.z)
    }

    private static let echo = EffectClip(length: 0.35, lands: 0.22) { k, stage, cue, t in
        guard let i = stage.mover(cue), let way = bend(stage, cue) else { return }
        let u = Fx.io(Fx.seg(t, 0, 0.22)), q = way(u)
        (stage.pieces[i].x, stage.pieces[i].z) = (q.x, q.z)
        rails(&k, stage, 1, hot: Fx.bell(t / 0.35) * 0.6)
        k.bentRay(sunny(1 - Fx.seg(t, 0.2, 0.35)), way, to: u, width: 0.06)
        if let hit = touch(way) { k.spark(hit, Fx.seg(t, 0.1, 0.3), 0.2) }
    }
}
