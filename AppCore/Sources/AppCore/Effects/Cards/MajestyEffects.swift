import ChessCore

/// Knightly Majesty: a horse of gold gallops around the Queen and leaps into her. Later she jumps with
/// the horse beneath her and lands on a glowing hoofprint.
enum MajestyEffects {
    static let id: AugmentID = "knightlyMajesty"
    private static let gild = EffectStyle.gold(emissive: [0.55, 0.32, 0.04])
    private static let lamp: SIMD3<Float> = [1, 0.72, 0.22]
    private static let specks = FxLook.motes(add: 0.35)

    /// Gilded crown tips; `g` 0...1.
    private static func gilded(_ k: inout EffectCanvas, _ p: EffectPiece, _ g: Float) {
        guard g > 0, p.show else { return }
        for i in 0..<9 {
            let a = Float(i) / 9 * Fx.tau
            k.add(.ball, gild, p.x + 0.031 * Fx.sine(a), p.y + 0.181, p.z + 0.031 * Fx.cosine(a),
                  0.0062 * Fx.back(Fx.clamp(g * 1.6 - Float(i) * 0.06)))
        }
        k.add(.hoop, gild, p.x, p.y + 0.166, p.z, size: [0.0285 * g, 0.02, 0.0285 * g])
        k.add(.ball, gild, p.x, p.y + 0.203, p.z, 0.0085 * g)
    }

    /// The horseshoe at her foot.
    private static func shoe(_ k: inout EffectCanvas, _ p: EffectPiece, _ g: Float, y: Float = 0.0006) {
        guard g > 0, p.show else { return }
        k.inlay(.shoe, gild, p.x, p.z + 0.046, 0.021 * g, y: y)
    }

    private static func hoofprint(_ k: inout EffectCanvas, _ at: SIMD2<Float>, _ alpha: Float, _ s: Float, turn: Float) {
        k.flat(.picture(.shoe, [1, 0.72, 0.2], alpha, add: 0.3), at.x, at.y, s, turn: turn, y: 0.0018)
    }

    private static func heading(_ dx: Float, _ dz: Float) -> Float { Fx.angle(-dx, -dz) }

    static let card = CardEffects(
        id: id,
        owned: EffectOwnedLook { k, stage, _ in
            for i in stage.all(.queen, of: stage.owner) {
                gilded(&k, stage.pieces[i], 1)
                shoe(&k, stage.pieces[i], 1)
            }
        },
        clips: [.pick: pick, .use: use, .echo: echo],
        still: { k, stage, cue, alpha in
            guard cue.moment != .pick, let from = cue.from, let to = cue.to else { return }
            let a = stage.xz(from), b = stage.xz(to)
            hoofprint(&k, b, alpha, 0.118, turn: heading(b.x - a.x, b.y - a.y))
        },
        demo: EffectDemo(
            fen: "r1b2rk1/ppp2ppp/2n2n2/3qp3/8/5N2/PP1Q1PPP/R1B2RK1 w - - 0 1",
            stills: [(.pick, 0.4), (.pick, 0.92), (.owned, 0), (.use, 0.35)],
            cue: { moment in
                moment == .pick ? EffectCue(id, moment, owner: .white)
                    : EffectCue(id, moment, owner: .white, step: 0, from: .named("d2"), to: .named("e4"))
            }))

    private static let pick = EffectClip(length: 1.3) { k, stage, cue, t in
        let queens = stage.all(.queen, of: cue.owner)
        guard let q = queens.first else { return }
        k.glowWarm(t, 1.3)
        let p = stage.pieces[q], r: Float = 0.165, t0: Float = 0.06, t1: Float = 0.86, side = -stage.forward
        func angle(_ u: Float) -> Float { -1.9 + Fx.tau * 1.02 * u }
        func round(_ u: Float, _ r: Float) -> SIMD2<Float> { [p.x + r * Fx.cosine(angle(u)), p.z + side * r * Fx.sine(angle(u))] }
        func path(_ u: Float) -> SIMD3<Float> {
            let c = round(u, r)
            return [c.x, 0.055 + 0.075 * u + 0.012 * abs(Fx.sine(u * 14)), c.y]
        }
        func turn(_ u: Float) -> Float { heading(-Fx.sine(angle(u)), side * Fx.cosine(angle(u))) }

        // Once around, then the leap into the Queen.
        let u = Fx.seg(t, t0, t1), v = Fx.seg(t, t1, 1.08), c = path(u)
        var at = c, s = 0.165 * Fx.out(Fx.seg(t, t0, 0.24)), pitch = 0.1 * Fx.sine(u * 28)
        if v > 0 {
            let e = Fx.io(v)
            at = [Fx.lerp(c.x, p.x, e), Fx.lerp(c.y, 0.13, e) + 0.20 * Fx.bell(v), Fx.lerp(c.z, p.z, e)]
            s *= 1 - 0.75 * Fx.inn(v)
            pitch = Fx.lerp(0.75, -0.7, v)
        }
        if v < 1 { k.horse(FxLook.gold, at.x, at.y, at.z, ry: v > 0 ? heading(p.x - c.x, p.z - c.z) : turn(u), s, phase: u * 27, pitch: pitch) }
        k.light(lamp, 0.10 * Fx.win(t, t0, 1.3, 0.15, 0.3), v < 1 ? at.x : p.x, 0.3, v < 1 ? at.z : p.z)

        for i in 0..<44 {
            let e = Float(i) / 44, b = t0 + (t1 - t0) * e, g = Fx.seg(t, b, b + 0.42)
            guard g > 0, g < 1 else { continue }
            let m = path(e)
            k.sprite(specks, m.x + (Fx.rnd(i, 1) - 0.5) * 0.06, m.y + 0.03 + 0.07 * Fx.rnd(i, 2) * g - 0.06 * g * g,
                     m.z + (Fx.rnd(i, 3) - 0.5) * 0.06, 0.024 * (1 - g) * (0.5 + Fx.rnd(i, 4)))
        }
        let print = EffectStyle.picture(.shoe, [1, 0.74, 0.24], 0.95 * (1 - Fx.seg(t, 0.95, 1.3)), add: 0.25)
        for i in 0..<11 {
            let e = (Float(i) + 0.5) / 11, b = t0 + (t1 - t0) * e, g = Fx.seg(t, b, b + 0.1)
            guard g > 0 else { continue }
            let c = round(e, r + (i % 2 == 1 ? 0.014 : -0.014))
            k.flat(print, c.x, c.y, 0.034 * Fx.back(g), turn: turn(e), y: 0.0016)
        }

        let f = Fx.seg(t, 1.0, 1.3)
        if f > 0 {
            stage.pieces[q].glow = 0.95 * Fx.bell(Fx.clamp(f * 0.8 + 0.12)) * (1 - Fx.seg(f, 0.85, 1))
            stage.pieces[q].glowColor = [1, 0.80, 0.32]
            stage.pieces[q].y = 0.03 * Fx.bell(f)
            k.sprite(.picture(.fan, [1, 0.82, 0.4], 0.9 * Fx.bell(f), add: 0.5), p.x, 0.16, p.z, 0.34 + 0.1 * f, roll: f * 0.5)
            k.flat(.picture(.ripple, FxLook.goldColor, 1 - f, add: 0.3), p.x, p.z, 0.08 + 0.36 * Fx.out(f), y: 0.0018)
        }
        k.burst(specks, 16, p.x, 0.17, p.z, f, radius: 0.17, up: 0.13, size: 0.03, seed: 3)
        for i in queens {
            gilded(&k, stage.pieces[i], Fx.out(Fx.seg(t, 1.05, 1.25)))
            shoe(&k, stage.pieces[i], Fx.back(Fx.seg(t, 1.08, 1.3)))
        }
    }

    /// Queens that stay where they are keep their look during a clip.
    private static func others(_ k: inout EffectCanvas, _ stage: EffectStage, _ cue: EffectCue, but q: Int) {
        for i in stage.all(.queen, of: cue.owner) where i != q {
            gilded(&k, stage.pieces[i], 1)
            shoe(&k, stage.pieces[i], 1)
        }
    }

    private static let use = EffectClip(length: 0.7, lands: 0.44) { k, stage, cue, t in
        guard let from = cue.from, let to = cue.to, let q = stage.mover(cue) else { return }
        let a = stage.xz(from), b = stage.xz(to), u = Fx.seg(t, 0.04, 0.44), turn = heading(b.x - a.x, b.y - a.y)
        stage.go(q, to: b, u, height: 0.10)
        // She sits on the horse's back. (Not when the board has moved her itself.)
        if u < 1 { stage.pieces[q].y += 0.115 * min(1, Fx.bell(u) * 1.6) }
        k.warm = 0.5 * Fx.bell(t / 0.7)
        let p = stage.pieces[q], h = Fx.win(t, 0.02, 0.50, 0.08, 0.1)
        if h > 0 {
            k.horse(FxLook.gold, p.x, max(0, p.y - 0.115), p.z + 0.035, ry: turn, 0.175 * h, phase: 1.2 + u * 5, pitch: Fx.lerp(0.55, -0.45, u))
        }
        gilded(&k, p, 1)
        shoe(&k, p, 1, y: 0.0006 + p.y)
        others(&k, stage, cue, but: q)
        stage.pieces[q].squash(Fx.seg(t, 0.44, 0.58), 0.1)

        let g = Fx.seg(t, 0.42, 0.7)
        for i in 0..<26 {
            let e = Float(i) / 26, start = 0.06 + 0.36 * e, life = Fx.seg(t, start, start + 0.28)
            guard life > 0, life < 1 else { continue }
            k.sprite(specks, Fx.lerp(a.x, b.x, e) + (Fx.rnd(i, 1) - 0.5) * 0.05, 0.03 + 0.35 * e * (1 - e) + 0.02 * Fx.rnd(i, 2) - 0.05 * life,
                     Fx.lerp(a.y, b.y, e) + (Fx.rnd(i, 3) - 0.5) * 0.05, 0.026 * (1 - life))
        }
        // The page cuts the print off with the clip; here it fades in the last moment.
        hoofprint(&k, b, Fx.win(t, 0.40, 0.95, 0.05, 0.3) * (1 - Fx.seg(t, 0.61, 0.7)), 0.118 * Fx.back(Fx.seg(t, 0.4, 0.5)), turn: turn)
        if g > 0 { k.flat(.picture(.ripple, FxLook.goldColor, 1 - g, add: 0.3), b.x, b.y, 0.1 + 0.26 * Fx.out(g), y: 0.0017) }
        k.burst(specks, 18, b.x, 0.01, b.y, g, radius: 0.15, up: 0.10, fall: 0.06, size: 0.028, seed: 9)
        k.light(lamp, 0.07 * Fx.win(t, 0.05, 0.7, 0.1, 0.25), p.x, 0.2, p.z)
    }

    private static let echo = EffectClip(length: 0.35, lands: 0.24) { k, stage, cue, t in
        guard let from = cue.from, let to = cue.to, let q = stage.mover(cue) else { return }
        let a = stage.xz(from), b = stage.xz(to)
        stage.go(q, to: b, t / 0.24, height: 0.09)
        gilded(&k, stage.pieces[q], 1)
        shoe(&k, stage.pieces[q], 1, y: 0.0006 + stage.pieces[q].y)
        others(&k, stage, cue, but: q)
        hoofprint(&k, b, Fx.win(t, 0.2, 0.5, 0.04, 0.2) * (1 - Fx.seg(t, 0.29, 0.35)), 0.11, turn: heading(b.x - a.x, b.y - a.y))
        k.burst(FxLook.motes(), 14, b.x, 0.01, b.y, Fx.seg(t, 0.22, 0.35), radius: 0.12, size: 0.024)
    }
}
