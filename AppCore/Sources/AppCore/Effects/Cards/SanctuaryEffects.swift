import ChessCore

/// Sanctuary Tiles: a wreath of flowers around each square; the flowers rise as a dome of dew when a
/// piece takes its shield.
enum SanctuaryEffects {
    static let id: AugmentID = "sanctuaryTiles"
    /// The owner asked for a little more than the page shows, so the wreath reads at phone distance.
    static let card = make(bloom: 1.3)

    private static let flowers = 20
    private static let flower = EffectStyle.solid(.one, rough: 0.75, emissive: [0.05, 0.05, 0.045], painted: true)

    /// Point `i` of `n` on the edge of a square with half side `r`.
    private static func edge(_ i: Float, _ n: Int, _ r: Float) -> SIMD2<Float> {
        let s = i / Float(n) * 4, side = s.rounded(.down), f = (s - side) * 2 - 1
        switch (Int(side) % 4 + 4) % 4 {
        case 0: return [f * r, -r]
        case 1: return [r, f * r]
        case 2: return [-f * r, r]
        default: return [-r, -f * r]
        }
    }

    private static func wreath(_ k: inout EffectCanvas, _ stage: EffectStage, _ square: Square, _ g: Float, lift: Float = 0, bloom: Float) {
        let c = stage.xz(square), style = flower.faded(k.dim(c.x, c.y))
        for i in 0..<flowers {
            let raw = Fx.clamp(g * 2.1 - Float(i) / Float(flowers) * 1.1), u = Fx.back(raw), e = edge(Float(i) + 0.5, flowers, 0.05)
            let s = (0.0112 + 0.0058 * Fx.rnd(i, 3)) * u * (1 - lift) * bloom
            guard u > 0.01 else { continue }
            k.add(stage.plum ? .plum : .daisy, style, c.x + e.x + (Fx.rnd(i, 1) - 0.5) * 0.006, 0.001 - 0.012 * (1 - Fx.clamp(u)),
                  c.y + e.y + (Fx.rnd(i, 2) - 0.5) * 0.006, size: [s, s * 1.1, s], rx: (Fx.rnd(i, 4) - 0.5) * 0.5,
                  ry: Fx.rnd(i, 5) * Fx.tau + (1 - Fx.clamp(u)) * 2, rz: (Fx.rnd(i, 6) - 0.5) * 0.5)
        }
    }

    private static func dome(_ k: inout EffectCanvas, _ c: SIMD2<Float>, _ r: Float, _ h: Float, _ alpha: Float, _ turn: Float) {
        k.add(.dome, .glass(FxLook.dew, alpha, rim: 0.75, hue: 0.45 + turn), c.x, 0.001, c.y, size: [r, h, r])
    }

    /// The owner's other Sanctuaries keep their wreaths while a clip plays.
    private static func others(_ k: inout EffectCanvas, _ stage: EffectStage, except square: Square?, bloom: Float) {
        for tile in stage.facts.sanctuaries where tile.owner == stage.owner && tile.square != square {
            wreath(&k, stage, tile.square, 1, bloom: bloom)
        }
    }

    /// The attacker runs into the shield half a square early, and lands where the engine put it.
    /// A Flank Guard Rook comes down on the shield instead, and is thrown back over its friend.
    private static func shatter(jump jumps: Bool, bloom: Float) -> EffectClip {
        let h: Float = jumps ? FlankJump.hits : 0.15
        return EffectClip(length: jumps ? FlankJump.home + FlankJump.rise : 0.5, lands: h) { k, stage, cue, t in
            guard let hit = cue.squares.first, let to = cue.to, let q = stage.mover(cue) else { return }
            let c = stage.xz(hit), e = stage.xz(to), middle = (c + e) / 2
            others(&k, stage, except: nil, bloom: bloom)
            let a = stage.pieces[q]
            if jumps {
                if let jump = stage.flankJump(q, to: c) { stage.pose(jump, rook: q, t, thrown: true) }
                stage.pieces[q].squash(Fx.seg(t, FlankJump.home, FlankJump.home + FlankJump.rise), 0.2)
            } else if t < h {
                let u = Fx.inn(t / h) * 0.4 + t / h * 0.6
                stage.pieces[q].at = [Fx.lerp(a.x0, middle.x, u), 0.02, Fx.lerp(a.z0, middle.y, u)]
            } else {
                let u = Fx.seg(t, h, 0.4)
                stage.pieces[q].at = [Fx.lerp(middle.x, e.x, Fx.out(u)), 0.035 * Fx.bell(u), Fx.lerp(middle.y, e.y, Fx.out(u))]
                stage.pieces[q].rx = -0.42 * Fx.bell(u)
                stage.pieces[q].rz = 0.35 * Fx.bell(u)
            }
            if let p = stage.index(cue.other) ?? stage.index(at: cue.otherAt) {
                stage.go(p, to: c, 1, height: 0)
                k.shieldRing(stage.pieces[p], 1 - Fx.seg(t, h - 0.02, h + 0.03))
            }
            let f = Fx.win(t, h - 0.05, h + 0.13, 0.05, 0.1), grow = Fx.seg(t, h, h + 0.13), life = Fx.seg(t, h, h + 0.35)
            dome(&k, c, 0.06 * (1 + 0.25 * grow), 0.2 * (1 + 0.12 * grow), f, t)
            k.halo(FxLook.dew, 0.7 * f, c.x, 0.1, c.y, 0.26, add: 0.4)
            k.burst(.picture(.drop, flying: true), 24, c.x, 0.09, c.y, life, radius: 0.17, up: 0.12, fall: 0.11, size: 0.019, seed: 5)
            if t >= h { k.flat(.picture(.ripple, FxLook.dew, 0.8 * (1 - life), add: 0.2), c.x, c.y, 0.08 + 0.22 * Fx.out(life), y: 0.0015) }
        }
    }

    static func make(bloom: Float) -> CardEffects {
        let pick = EffectClip(length: 1) { k, stage, cue, t in
            for tile in stage.facts.sanctuaries where tile.owner == stage.owner && !cue.squares.contains(tile.square) {
                wreath(&k, stage, tile.square, 1, bloom: bloom)
            }
            for (j, square) in cue.squares.enumerated() {
                let d = Float(j) * 0.1, c = stage.xz(square), ring = Fx.seg(t, 0.55 + d, 1)
                wreath(&k, stage, square, Fx.seg(t, d, 0.82 + d), bloom: bloom)
                k.flat(.picture(.ripple, [0.95, 1, 0.92], 0.55 * Fx.bell(ring), add: 0.3), c.x, c.y, Fx.lerp(0.05, 0.2, Fx.out(ring)), y: 0.0014)
                for i in 0..<12 {
                    let n = Float(i), v = Fx.seg(t, 0.18 + d + n * 0.02, 0.72 + d + n * 0.015)
                    guard v > 0, v < 1 else { continue }
                    let e = edge(n * 2 + 0.5, flowers, 0.05 + 0.03 * v)
                    k.add(.petal, FxLook.petal(stage), c.x + e.x + 0.02 * Fx.sine(v * 5 + n), 0.11 * Fx.bell(v * 0.92 + 0.04), c.y + e.y,
                          0.02 * Fx.bell(v) * (1 + (bloom - 1) / 2), rx: v * 6 + n, ry: n + v * 4, rz: v * 5)
                }
            }
        }
        let use = EffectClip(length: 0.7, lands: 0.3) { k, stage, cue, t in
            guard let to = cue.to, let i = stage.mover(cue) else { return }
            let c = stage.xz(to)
            others(&k, stage, except: to, bloom: bloom)
            wreath(&k, stage, to, 1, lift: Fx.io(Fx.seg(t, 0.16, 0.34)), bloom: bloom)
            stage.go(i, to: c, t / 0.3, height: 0.10)
            stage.pieces[i].squash(Fx.seg(t, 0.28, 0.42))
            let petal = FxLook.petal(stage)
            for n in 0..<24 {
                let f = Float(n), row = Float(n % 3), v = Fx.seg(t, 0.15 + f * 0.003, 0.50 + f * 0.002)
                let a = f / 24 * Fx.tau + 6.5 * Fx.io(v), narrow = (1 - 0.75 * v * v * row / 2).squareRoot()
                let r = Fx.lerp(0.066, 0.052 * narrow, v) + 0.022 * Fx.bell(v)
                let y = (0.05 + 0.15 * row / 2) * Fx.out(v) * 1.05
                let s = 0.030 * min(1, v * 5) * (1 - Fx.seg(t, 0.50, 0.58)) * (1 + (bloom - 1) / 2)
                k.add(.petal, petal, c.x + r * Fx.cosine(a), 0.006 + y, c.y + r * Fx.sine(a), s, rx: -0.5 + v, ry: -a + 1.2, rz: 1.1 * v)
            }
            let g = Fx.seg(t, 0.36, 0.50), close = Fx.seg(t, 0.54, 0.70)
            if g > 0, close < 1 {
                dome(&k, c, 0.058 * Fx.out(g), Fx.lerp(0.205, 0.05, Fx.io(close)) * Fx.out(g), 0.95 * (1 - close * close), t)
                k.halo(FxLook.dew, 0.55 * Fx.bell(Fx.seg(t, 0.4, 0.64)), c.x, 0.1, c.y, 0.24, add: 0.35)
                k.sprite(.picture(.star, .one, Fx.bell(Fx.seg(t, 0.44, 0.62)), add: 0.5), c.x - 0.022, 0.19, c.y - 0.01, 0.09, roll: 0.3)
            }
            k.shieldRing(stage.pieces[i], Fx.io(Fx.seg(t, 0.52, 0.66)), grow: 1 + 0.35 * (1 - Fx.io(Fx.seg(t, 0.52, 0.7))))
        }
        let echo = EffectClip(length: 0.3, lands: 0.2) { k, stage, cue, t in
            guard let to = cue.to, let i = stage.mover(cue) else { return }
            let c = stage.xz(to)
            others(&k, stage, except: to, bloom: bloom)
            wreath(&k, stage, to, 1, lift: Fx.seg(t, 0.1, 0.25), bloom: bloom)
            stage.go(i, to: c, t / 0.2, height: 0.06)
            dome(&k, c, 0.058, 0.19 * Fx.out(Fx.seg(t, 0.1, 0.2)), 0.8 * Fx.win(t, 0.1, 0.3, 0.08, 0.1), 0)
            k.shieldRing(stage.pieces[i], Fx.seg(t, 0.18, 0.3))
        }
        let f5 = Square.named("f5"), c4 = Square.named("c4"), g3 = Square.named("g3")
        let demo = EffectDemo(
            fen: "r1bqk2r/ppp2ppp/2np1n2/2b1p3/4P3/1B1P2N1/PPP2PPP/RNBQ1RK1 w kq - 0 1",
            stills: [(.pick, 0.5), (.owned, 0), (.use, 0.25), (.use, 0.48), (.use, 0.69), (.extra("break"), 0.2)],
            cue: { moment in
                switch moment {
                case .pick: EffectCue(id, moment, owner: .white, squares: [f5, c4])
                case .extra: EffectCue(id, moment, owner: .white, step: 0, from: .named("c8"), to: .named("e6"), otherAt: g3, squares: [f5])
                default: EffectCue(id, moment, owner: .white, step: 0, from: g3, to: f5, squares: [f5])
                }
            },
            facts: { moment, facts in
                let left = moment == .owned ? [f5, c4] : moment == .pick ? [] : [c4]
                facts.sanctuaries = left.map { .init(square: $0, owner: .white) }
            })
        let owned = EffectOwnedLook { k, stage, _ in others(&k, stage, except: nil, bloom: bloom) }
        return CardEffects(id: id, owned: owned, clips: [.pick: pick, .use: use, .echo: echo, .extra("break"): shatter(jump: false, bloom: bloom)], jumped: shatter(jump: true, bloom: bloom), demo: demo)
    }
}
