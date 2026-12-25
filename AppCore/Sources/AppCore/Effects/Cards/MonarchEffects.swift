import ChessCore

/// Ascended Monarch: at dusk a crown rises in a shaft of light, falls apart into its colours and comes
/// back as crystal. The King then steps two squares along a rainbow.
enum MonarchEffects {
    static let id: AugmentID = "ascendedMonarch"
    private static let crystalStyle = EffectStyle.glass([0.80, 0.88, 1], 0.95, rim: 1.25)
    private static let crystalHeight: Float = 0.262

    private static func crystal(_ k: inout EffectCanvas, _ p: EffectPiece, _ t: Float, _ g: Float = 1) {
        guard g > 0, p.show else { return }
        k.crown(crystalStyle, p.x, p.y + crystalHeight + 0.004 * Fx.sine(t * 2.2), p.z, 0.037 * g, ry: t * 0.9)
        k.flat(.picture(.rainbow, .one, 0.55 * g * k.dim(p.x, p.z), add: 0.15), p.x, p.z, 0.15)
    }

    /// The King's way from its square to `to`, over an arc.
    private struct Way {
        let a: SIMD2<Float>, b: SIMD2<Float>, height: Float
        func callAsFunction(_ u: Float) -> SIMD3<Float> {
            [Fx.lerp(a.x, b.x, u), 0.004 + height * 4 * u * (1 - u), Fx.lerp(a.y, b.y, u)]
        }
        /// Along the way and to its side, on the board.
        var along: SIMD2<Float> {
            let d = b - a, l = (d * d).sum().squareRoot()
            return l > 1e-4 ? d / l : [1, 0]
        }
    }

    static let card = CardEffects(
        id: id,
        owned: EffectOwnedLook(animated: true) { k, stage, t in
            for i in stage.all(.king, of: stage.owner) { crystal(&k, stage.pieces[i], t) }
        },
        clips: [.pick: pick, .use: use, .echo: echo],
        still: { k, stage, cue, alpha in
            guard cue.moment != .pick, let from = cue.from, let to = cue.to else { return }
            let way = Way(a: stage.xz(from), b: stage.xz(to), height: 0.085)
            k.ribbon(.picture(.spectrum, .one, 0.9 * alpha, add: 0.2), from: 0, to: 1, up: [0, 1, 0.02], width: { _ in 0.085 }, path: { way($0) })
        },
        demo: EffectDemo(
            fen: "4r1k1/pp3ppp/2p1b3/4p3/P7/3K3P/1PP3P1/2R1B3 w - - 0 1",
            stills: [(.pick, 0.5), (.pick, 0.85), (.pick, 1.15), (.pick, 1.45), (.owned, 0), (.use, 0.3), (.use, 0.55)],
            cue: { moment in
                moment == .pick ? EffectCue(id, moment, owner: .white)
                    : EffectCue(id, moment, owner: .white, step: 0, from: .named("d3"), to: .named("f3"))
            }))

    private static let pick = EffectClip(length: 1.8) { k, stage, cue, t in
        guard let i = stage.all(.king, of: cue.owner).first else { return }
        k.duskFall(t, 1.8)
        let p = stage.pieces[i], beam = Fx.win(t, 0.10, 1.7, 0.35, 0.4)
        let sun: SIMD3<Float> = [p.x - 0.75, 2.0, p.z - 1.7]
        k.shaft([1, 0.90, 0.62], 0.62 * beam, to: [p.x, -0.01, p.z], from: sun, radius: 0.105)
        k.shaft([1, 0.95, 0.8], 0.5 * beam, to: [p.x, 0, p.z], from: sun, radius: 0.05)
        k.flat(.picture(.glow, [1, 0.88, 0.55], 0.75 * beam, add: 0.8), p.x, p.z, 0.36)
        k.light([1, 0.85, 0.55], 0.10 * beam, p.x, 0.42, p.z)
        stage.pieces[i].glow = 0.30 * beam
        stage.pieces[i].glowColor = [1, 0.92, 0.68]
        let motes = FxLook.motes([1, 0.92, 0.7], 0.9, add: 0.8)
        for n in 0..<34 {
            let v = (t * 0.55 + Fx.rnd(n, 1)).truncatingRemainder(dividingBy: 1), l = 1 - v
            let r = 0.09 * Fx.rnd(n, 2).squareRoot(), a = Float(n) * 2.4
            k.sprite(motes, p.x - 0.75 * l * 0.42 + r * Fx.cosine(a), 0.84 * l, p.z - 1.7 * l * 0.42 + r * Fx.sine(a), 0.013 * beam * Fx.bell(v))
        }

        // The crown: up in gold, apart in colours, back as crystal.
        let up = Fx.io(Fx.seg(t, 0.30, 0.68)), split = Fx.seg(t, 0.68, 1.0), join = Fx.seg(t, 1.0, 1.36)
        let y = Fx.lerp(0.20, 0.50, up), o = Fx.out(split) * (1 - Fx.io(join))
        if t > 0.28, split < 1 {
            k.crown(.gold(1 - Fx.inn(split), emissive: [0.7, 0.45, 0.08]), p.x, y, p.z, Fx.lerp(0.030, 0.062, up) * (1 + 0.7 * split), ry: up * 3 + split * 2)
        }
        k.halo([1, 0.85, 0.5], 0.8 * Fx.win(t, 0.3, 0.85, 0.2, 0.12), p.x, y, p.z, 0.22 + 0.2 * split)
        let centre: SIMD3<Float> = [p.x, Fx.lerp(y, crystalHeight + 0.02, Fx.io(join)), p.z]
        let wheel = SIMD2<Float>(p.x, p.z)
        let rays = EffectStyle.picture(.streak, .one, 0.9, add: 0.5, wheel: wheel), lamps = EffectStyle.picture(.glow, .one, 0.8, add: 0.6, wheel: wheel)
        if o > 0.01 {
            for n in 0..<6 {
                let a = Float(n) / 6 * Fx.tau + t * 1.5, r = 0.50 * o
                let e: SIMD3<Float> = [p.x + r * Fx.cosine(a), centre.y - 0.10 * o, p.z + r * Fx.sine(a)]
                k.ray(rays, from: centre, to: e, width: 0.034 + 0.024 * o)
                k.sprite(lamps, e.x, e.y, e.z, 0.13 * o + 0.03)
                k.flat(lamps, e.x, e.z, 0.26 * o, y: 0.0014)
            }
        }
        if split > 0, join < 1 {
            let shard = EffectStyle.glass([0.9, 0.95, 1], rim: 1.4, flying: true)
            for n in 0..<66 {
                let q = 0.25 + 0.75 * Fx.rnd(n, 1), spin = (split * 1.4 + join * 4.5) * (1.2 - q * 0.5)
                let a = Float(n) * 2.399 + spin, r = 0.50 * q * o
                let s = (0.010 + 0.012 * Fx.rnd(n, 3)) * min(1, split * 6) * (1 - Fx.inn(join))
                k.add(.shard, shard, p.x + r * Fx.cosine(a), centre.y + (Fx.rnd(n, 2) - 0.4) * 0.26 * o, p.z + r * Fx.sine(a), s,
                      rx: Float(n) + t * 7, ry: a, rz: t * 5)
            }
        }
        k.flat(.picture(.rainbow, .one, 0.8 * Fx.win(t, 0.70, 1.5, 0.12, 0.4), add: 0.5), p.x, p.z, 0.12 + 0.8 * o, y: 0.0016)
        let f = Fx.seg(t, 1.32, 1.7)
        crystal(&k, p, t - 1.8, Fx.back(Fx.seg(t, 1.26, 1.48)))
        k.sprite(.picture(.star, .one, Fx.bell(f), add: 0.8), p.x, crystalHeight + 0.03, p.z, 0.30 * Fx.bell(Fx.clamp(f * 1.2)), roll: 0.2)
        if f > 0 { k.flat(.picture(.rainbow, .one, 0.9 * (1 - f), add: 0.5), p.x, p.z, 0.15 + 0.5 * Fx.out(f), y: 0.0017) }
    }

    private static let use = EffectClip(length: 0.8, lands: 0.52) { k, stage, cue, t in
        guard let to = cue.to, let i = stage.mover(cue) else { return }
        let target = stage.xz(to), start = SIMD2<Float>(stage.pieces[i].x0, stage.pieces[i].z0)
        let way = Way(a: start, b: target, height: 0.085), along = way.along, side = SIMD2<Float>(-along.y, along.x)
        let u = Fx.io(Fx.seg(t, 0.12, 0.52))
        k.dusk = 0.75 * Fx.io(Fx.win(t, 0, 0.8, 0.14, 0.26))
        stage.pieces[i].at = way(u)
        if u >= 1 || u <= 0 { stage.pieces[i].y = 0 }

        let g0 = Fx.io(Fx.seg(t, 0.30, 0.74)), g1 = Fx.out(Fx.seg(t, 0, 0.26)), a = 1 - Fx.seg(t, 0.62, 0.8)
        k.ribbon(.picture(.spectrum, .one, 0.92 * a, add: 0.25), from: g0, to: g1, steps: 26, up: [0, 1, 0.02],
                 width: { v in 0.088 * min(1, (v - g0) * 9 + 0.2) }, path: { way($0) })
        let middle = (start + target) / 2
        k.flat(.picture(.rainbow, .one, 0.45 * Fx.bell(t / 0.8), add: 0.5), middle.x, middle.y, 0.44, y: 0.0014)
        for s: Float in [-1, 1] {
            k.ribbon(.picture(.streak, .one, 0.55 * a, add: 0.6), from: g0, to: g1, steps: 22, width: { _ in 0.008 }, path: { v in
                way(v) + [side.x * s * 0.043, 0.002, side.y * s * 0.043]
            })
        }
        let shard = EffectStyle.glass(.one, rim: 1.5, flying: true)
        for n in 0..<46 {
            let e = Float(n) / 46, b = 0.28 + 0.46 * e, life = Fx.seg(t, b, b + 0.34)
            guard life > 0, life < 1 else { continue }
            let q = way(e), j = (Fx.rnd(n, 1) - 0.5) * 0.03, w = (Fx.rnd(n, 2) - 0.5) * (0.08 + 0.09 * life)
            k.add(.shard, shard, q.x + along.x * j + side.x * w, q.y + 0.05 * life * Fx.rnd(n, 4) - 0.02 * life, q.z + along.y * j + side.y * w,
                  0.0135 * (1 - life * life) * (0.5 + Fx.rnd(n, 3)), rx: Float(n) + life * 6, ry: Float(n), rz: life * 4)
        }
        let p = stage.pieces[i]
        crystal(&k, p, t - 0.8)
        k.light([0.9, 0.85, 1], 0.05 * Fx.win(t, 0.05, 0.8, 0.1, 0.3), p.x, 0.25, p.z)
        let ring = Fx.seg(t, 0.5, 0.8)
        if t > 0.5 { k.flat(.picture(.ripple, [0.9, 0.95, 1], 1 - ring, add: 0.4), target.x, target.y, 0.1 + 0.2 * Fx.out(ring), y: 0.0016) }
    }

    private static let echo = EffectClip(length: 0.35, lands: 0.24) { k, stage, cue, t in
        guard let to = cue.to, let i = stage.mover(cue) else { return }
        let way = Way(a: [stage.pieces[i].x0, stage.pieces[i].z0], b: stage.xz(to), height: 0.05)
        let u = Fx.io(Fx.seg(t, 0, 0.24))
        stage.pieces[i].at = way(u)
        if u >= 1 { stage.pieces[i].y = 0 }
        k.ribbon(.picture(.spectrum, .one, 0.85 * (1 - Fx.seg(t, 0.22, 0.35)), add: 0.2), from: Fx.io(Fx.seg(t, 0.12, 0.35)),
                 to: Fx.out(Fx.seg(t, 0, 0.12)), steps: 18, up: [0, 1, 0.02], width: { _ in 0.075 }, path: { way($0) })
        crystal(&k, stage.pieces[i], t - 0.35)
    }
}
