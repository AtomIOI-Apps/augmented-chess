import ChessCore

/// Sixfold Check: a glass flower on a stone at the owner's edge of the table, with the number in its middle.
/// Every check sends a coloured ribbon from the enemy King that lights a petal; at the sixth the flower
/// opens above the board and the King turns to light.
public enum SixfoldEffects {
    public static let id: AugmentID = "sixfoldCheck"
    /// Everything on the stone follows this one size: the whole of it stays free of the player's cards.
    private static let scale: Float = 0.85
    private static let small: Float = 0.094 * scale, open: Float = 1.13
    /// Narrow enough that no petal on the stone covers its neighbour.
    private static let slim: Float = 0.55
    /// Middle and outer edge of the stone, from the board's middle.
    static let middle: Float = 0.62, stoneRadius: Float = 0.112 * scale

    /// Solid petals under the glass: they must be countable at a glance.
    public static let hues: [SIMD3<Float>] = [[0.98, 0.42, 0.60], [1, 0.70, 0.28], [0.95, 0.90, 0.38], [0.42, 0.86, 0.58], [0.40, 0.72, 1], [0.74, 0.52, 0.98]]
    public static let unlit: SIMD3<Float> = [0.50, 0.60, 0.56]

    /// The flower's place on the owner's side of the table.
    private static func home(_ stage: EffectStage) -> SIMD3<Float> { [0, 0.006, -middle * stage.forward] }
    private static func isHidden(_ stage: EffectStage) -> Bool { stage.facts.hiddenFlowers.contains(stage.owner) }

    private static func stone(_ k: inout EffectCanvas, _ stage: EffectStage, alpha: Float = 1) {
        guard !isHidden(stage) else { return }
        let z = home(stage).z
        func slab(_ r: Float, _ h: Float, _ y: Float, _ color: SIMD3<Float>, _ rough: Float) {
            k.add(.disc, .solid(color, alpha, rough: rough), 0, y, z, size: [r * scale, h, r * scale])
        }
        slab(0.112, 0.05, -0.027, [0.80, 0.735, 0.61], 0.7)
        slab(0.104, 0.004, -0.001, [0.785, 0.615, 0.22], 0.45)
        slab(0.099, 0.004, 0.0004, [0.165, 0.235, 0.19], 0.5)
    }

    /// The flower as it lies on the stone. `flash` 0...1 swells the newest petal and the number.
    private static func counter(_ k: inout EffectCanvas, _ stage: EffectStage, lit: Int, flash: Float = 0, alpha: Float = 1) {
        guard alpha > 0.004, !isHidden(stage) else { return }
        let at = home(stage)
        var glass = EffectStyle.glass(.one, alpha, rim: 0.75)
        glass.wheel = [at.x, at.z]
        for i in 0..<6 {
            let isLit = i < lit, s = small * (i == lit - 1 ? 1 + 0.5 * flash : 1), ry = -Float(i) / 6 * Fx.tau, rx = Fx.lerp(1.38, 0.18, open)
            let solid = isLit ? EffectStyle.solid(hues[i], alpha, rough: 0.4, emissive: hues[i] * 0.5) : .solid(unlit, 0.75 * alpha, rough: 0.6)
            let size = SIMD3<Float>(slim, 1, 1) * (isLit ? s : 0.88 * s)
            k.add(.glasspetal, solid, at.x, at.y, at.z, size: size, rx: rx, ry: ry)
            if isLit { k.add(.glasspetal, glass, at.x, at.y + 0.003, at.z, size: size, rx: rx, ry: ry) }
        }
        if lit > 0 { k.flat(FxLook.rain(.rainbow, (0.55 * Float(lit) / 6 + 0.1) * alpha, add: 0.3), at.x, at.z, small * 2.6, y: at.y - 0.001) }
        k.number(EffectNumber(value: lit, at: [at.x, 0.035, at.z], scale: scale * (1 + 0.25 * flash), alpha: alpha))
    }

    /// Six petals, the first `lit` in colour; `open` 0 is a bud.
    private static func flower(_ k: inout EffectCanvas, _ at: SIMD3<Float>, _ s: Float, open: Float, lit: Int, spin: Float = 0, alpha: Float = 1) {
        guard alpha > 0.004 else { return }
        var on = EffectStyle.glass(.one, alpha, rim: 0.55)
        on.wheel = [at.x, at.z]
        let off = EffectStyle.glass([0.66, 0.76, 0.95], 0.85 * alpha, rim: 0.7)
        for i in 0..<6 {
            k.add(.glasspetal, i < lit ? on : off, at.x, at.y, at.z, s, rx: Fx.lerp(1.38, 0.18, open), ry: -Float(i) / 6 * Fx.tau + spin)
        }
        k.add(.gem, .gold(alpha, emissive: [0.6, 0.42, 0.12]), at.x, at.y + s * 0.14, at.z, min(s * 0.17, 0.022 + s * 0.03))
        if s > 0.12 {
            for i in 0..<6 {
                k.add(.glasspetal, on, at.x, at.y + s * 0.06, at.z, s * 0.55, rx: Fx.lerp(1.45, 0.55, open), ry: -Float(i) / 6 * Fx.tau + spin + Fx.tau / 12)
            }
        }
        if lit > 0 { k.flat(FxLook.rain(.rainbow, 0.55 * alpha, add: 0.3), at.x, at.z, s * 2.6, y: at.y - 0.002) }
    }

    private static func lit(_ progress: HUDProgress?) -> Int {
        guard let progress, progress.goal > 0 else { return 0 }
        return min(6, progress.value * 6 / progress.goal)
    }

    /// The enemy King.
    private static func king(_ stage: EffectStage, _ cue: EffectCue) -> Int? { stage.index(cue.other) ?? stage.index(at: cue.otherAt) }

    static let card = CardEffects(
        id: id,
        owned: EffectOwnedLook { k, stage, _ in
            stone(&k, stage)
            counter(&k, stage, lit: lit(stage.facts.counters[stage.owner]?[id]))
        },
        clips: [.pick: pick, .use: use, .echo: echo, .extra("sixth"): sixth],
        demo: EffectDemo(
            fen: "r1b1k2r/ppp2ppp/2np1n2/8/2B5/2N2N2/PPP2PPP/R1BQR1K1 w - - 0 1",
            stills: [(.pick, 0.48), (.pick, 1.12), (.owned, 0), (.use, 0.70), (.extra("sixth"), 0.72), (.extra("sixth"), 1.44), (.extra("sixth"), 2.4)],
            cue: { moment in
                guard moment != .pick else { return EffectCue(id, moment, owner: .white) }
                let value = moment == .use ? 3 : moment == .echo ? 4 : 6
                return EffectCue(id, moment, owner: .white, step: 0, from: .named("f1"), to: .named("e1"), otherAt: .named("e8"),
                                 progress: HUDProgress(value: value, goal: 6))
            },
            facts: { _, facts in facts.counters[.white] = [id: HUDProgress(value: 2, goal: 6)] }))

    private static let pick = EffectClip(length: 1.6) { k, stage, _, t in
        k.duskFall(t, 1.6, push: 0)
        let h = home(stage), m = -stage.forward, cz = 0.12 * m
        let g = Fx.back(Fx.seg(t, 0.08, 0.62)), d = Fx.io(Fx.seg(t, 0.98, 1.36)), s = Fx.lerp(0.30 * g, small, d)
        let at: SIMD3<Float> = [Fx.lerp(0, h.x, d), Fx.lerp(0.12, h.y, d) + 0.05 * Fx.bell(d), Fx.lerp(cz, h.z, d)]
        k.flat(FxLook.rain(.rainbow, 0.85 * Fx.win(t, 0.2, 1.25, 0.3, 0.35)), 0, cz, 0.95 * g * (1 - 0.6 * d), y: 0.0014)
        if d < 0.5 {
            k.tube(.glass([0.7, 0.95, 0.85], 0.9, rim: 0.8), from: 0, to: Fx.seg(t, 0, 0.3), steps: 10, radius: { _ in 0.007 * (1 - 2 * d) }, path: { v in
                [at.x + 0.05 * Fx.sine(v * 3), Fx.lerp(-0.01, at.y, v), Fx.lerp(0.52 * m, at.z, v)]
            })
        }
        // On the stone the glass gives way to the solid petals and the number.
        let settled = Fx.seg(t, 1.24, 1.44)
        stone(&k, stage, alpha: Fx.seg(t, 0.95, 1.2))
        if !isHidden(stage) || d < 0.9 {
            flower(&k, at, s, open: 0.62 * Fx.bell(Fx.seg(t, 0.45, 1.25)) + 0.95 * d, lit: 0, spin: (1 - d) * t * 1.3, alpha: 1 - settled)
        }
        counter(&k, stage, lit: 0, alpha: settled)
        k.halo([0.8, 0.8, 1], 0.6 * Fx.win(t, 0.2, 1.3, 0.3, 0.4), at.x, at.y + 0.05, at.z, 0.7 * g * (1 - 0.8 * d), add: 0.6)
        let lamp = EffectStyle.picture(.glow, .one, 0.9, add: 0.6, wheel: [at.x, at.z])
        for i in 0..<6 {
            let late = Float(i) * 0.05, a = -Float.pi / 2 - Float(i) / 6 * Fx.tau - t * 1.3 * (1 - d)
            k.sprite(lamp, at.x + 0.26 * Fx.cosine(a), at.y + 0.16, at.z + 0.26 * Fx.sine(a), 0.18 * Fx.bell(Fx.seg(t, 0.55 + late, 0.95 + late)))
        }
        k.burst(FxLook.motes([0.85, 0.85, 1], add: 0.6), 40, 0, 0.14, cz, Fx.seg(t, 0.5, 1.3), radius: 0.42, up: 0.25, fall: 0.1, size: 0.024)
        k.twinkle(h.x, 0.03, h.z, Fx.seg(t, 1.3, 1.6), 0.2)
        k.light([0.8, 0.75, 1], 0.09 * Fx.win(t, 0.2, 1.3, 0.3, 0.4), at.x, 0.35, at.z)
    }

    private static let use = EffectClip(length: 1.3) { k, stage, cue, t in
        let h = home(stage), after = lit(cue.progress), flash = Fx.bell(Fx.seg(t, 0.86, 1.2))
        k.dusk = 0.6 * Fx.io(Fx.clamp(Fx.win(t, 0.2, 1.3, 0.2, 0.35)))
        if let i = king(stage, cue) {
            let c: SIMD3<Float> = [stage.pieces[i].x, 0.14, stage.pieces[i].z], v = Fx.io(Fx.seg(t, 0.34, 0.88)), hit = Fx.seg(t, 0.25, 0.70)
            // He keeps his feet on the ground, or he would leave his briar.
            stage.pieces[i].glow = 0.9 * Fx.bell(hit)
            stage.pieces[i].glowColor = .one
            k.rainbowRing(c.x, c.z, hit, 0.5)
            func arc(_ w: Float) -> SIMD3<Float> {
                [Fx.lerp(c.x, h.x, w) - 0.20 * stage.forward * Fx.bell(w), Fx.lerp(c.y, 0.04, w) + 0.24 * Fx.bell(w), Fx.lerp(c.z, h.z, w)]
            }
            if v > 0 {
                let tail = max(0, v - 0.42)
                k.ribbon(FxLook.rain(.spectrum, 0.95 * (1 - Fx.seg(t, 0.92, 1.08)), add: 0.3), from: tail, to: v, steps: 20,
                         width: { 0.055 * ($0 - tail) / (v - tail) }, path: arc)
                let head = arc(v)
                if v < 1 { k.halo(.one, 0.9, head.x, head.y, head.z, 0.13, add: 0.6) }
            }
        }
        stone(&k, stage)
        counter(&k, stage, lit: t >= 0.86 ? after : after - 1, flash: flash)
        k.twinkle(h.x, 0.05, h.z, Fx.seg(t, 0.86, 1.2), 0.34)
    }

    private static let echo = EffectClip(length: 0.27) { k, stage, cue, seconds in
        let t = seconds + 0.08, after = lit(cue.progress)
        if let i = king(stage, cue) {
            stage.pieces[i].glow = 0.7 * Fx.bell(Fx.seg(t, 0.15, 0.35))
            stage.pieces[i].glowColor = .one
        }
        stone(&k, stage)
        counter(&k, stage, lit: t > 0.2 ? after : after - 1, flash: t > 0.2 ? Fx.bell(Fx.seg(t, 0.2, 0.35)) : 0)
    }

    /// The win. The match is over and the result opens on its own time, over whatever is left of this.
    private static let sixth = EffectClip(length: 2.4) { k, stage, cue, seconds in
        let t = seconds + 0.10, h = home(stage), dark = Fx.io(Fx.clamp(Fx.win(t, 0.1, 2.5, 0.5, 0.35)))
        (k.dusk, k.push) = (dark, 0.03 * dark)
        let rise = Fx.io(Fx.seg(t, 0.30, 0.95)), bloom = min(1.1, Fx.back(Fx.seg(t, 0.85, 1.5))), end = Fx.seg(t, 2.0, 2.5)
        let again = Fx.seg(t, 2.3, 2.48), spin = 1.2 * Fx.io(Fx.seg(t, 0.3, 2.3))
        let f: SIMD3<Float> = [Fx.lerp(h.x, 0, rise), Fx.lerp(h.y, 0.30, rise), Fx.lerp(h.z, -0.10 * stage.forward, rise)]
        // The stone stays; the number goes as the flower leaves it.
        let leaves = Fx.seg(t, 0.30, 0.45)
        stone(&k, stage)
        counter(&k, stage, lit: t > 0.4 ? 6 : 5, alpha: 1 - leaves)
        if leaves > 0 {
            flower(&k, f, Fx.lerp(Fx.lerp(small, 0.15, rise), 0.30, bloom) * (1 + 0.1 * end), open: Fx.lerp(open, 0.80, bloom), lit: t > 0.4 ? 6 : 5,
                   spin: spin, alpha: leaves * (1 - 0.85 * Fx.io(end)) * (1 - again))
        }
        // Back on the stone, all petals lit. (The page simply stops.)
        counter(&k, stage, lit: 6, alpha: again)
        guard let i = king(stage, cue) else { return }
        let king = stage.pieces[i]

        // Six rays meet in the King.
        let m = Fx.seg(t, 1.0, 1.32), fade = 1 - Fx.seg(t, 1.55, 1.95)
        if m > 0 {
            func step(_ x: Float) -> Float { (Fx.clamp(x) * 20).rounded() / 20 }
            var rays = EffectStyle.beam(.one, step(0.95 * fade), add: 0.45)
            rays.wheel = [f.x, f.z]
            for i in 0..<6 {
                let a = Float(i) / 6 * Fx.tau + 0.3 + spin
                let o: SIMD3<Float> = [f.x + 0.27 * Fx.cosine(a), f.y + 0.06, f.z + 0.27 * Fx.sine(a)]
                k.ray(rays, from: o, to: Fx.mix(o, [king.x, 0.13, king.z], Fx.out(m)), width: 0.055)
                k.sprite(FxLook.rain(.glow, step(0.9 * fade), add: 0.6), o.x, o.y, o.z, 0.13)
            }
        }

        // He turns to light and rises. The piece itself fades back in under the last glow, as every clip must leave it.
        let gone = Fx.seg(t, 1.30, 2.05)
        if again > 0 {
            stage.pieces[i].alpha = again
        } else {
            stage.pieces[i].glowColor = .one
            stage.pieces[i].glow = Fx.io(Fx.seg(t, 1.15, 1.5))
            stage.pieces[i].y = 0.10 * Fx.io(gone)
            stage.pieces[i].alpha = 1 - gone
            stage.pieces[i].show = gone < 1
        }
        k.add(.beam, .beam([1, 0.97, 0.9], 0.5 * Fx.win(t, 1.25, 2.4, 0.25, 0.6), add: 0.5), king.x, 0, king.z, size: [0.062, 0.8, 0.062])
        k.rainbowRing(king.x, king.z, Fx.seg(t, 1.3, 1.95), 1.5)
        k.rainbowRing(king.x, king.z, Fx.seg(t, 1.5, 2.2), 1.9)
        k.twinkle(king.x, 0.2, king.z, Fx.seg(t, 1.25, 1.75), 0.7)
        let specks = FxLook.motes([1, 0.97, 0.9], add: 0.7)
        for n in 0..<56 {
            let late = Fx.rnd(n, 1), v = Fx.seg(t, 1.3 + late * 0.6, 1.95 + late * 0.55), a = Float(n) * 2.4 + v * 3
            guard v > 0, v < 1 else { continue }
            let r = 0.03 + 0.16 * v * Fx.rnd(n, 2)
            k.sprite(specks, king.x + r * Fx.cosine(a), 0.02 + 0.24 * Fx.rnd(n, 3) + 0.5 * v, king.z + r * Fx.sine(a), 0.026 * Fx.bell(v))
        }
        k.light([1, 0.95, 0.9], 0.16 * Fx.win(t, 1.1, 2.4, 0.3, 0.5), king.x, 0.35, king.z - 0.05 * stage.forward)
        for n in stage.pieces.indices where stage.pieces[n].color == cue.owner {
            stage.pieces[n].glow = 0.22 * Fx.clamp(Fx.win(t, 1.4, 2.5, 0.3, 0.4))
            stage.pieces[n].glowColor = [1, 0.95, 0.85]
        }
    }
}
