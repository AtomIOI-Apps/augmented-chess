import ChessCore

/// Crossover: a silver cross under each Bishop; a step to the side sends rings over the stone as if it were water.
enum CrossoverEffects {
    static let id: AugmentID = "crossover"

    private static func cross(_ k: inout EffectCanvas, _ p: EffectPiece, _ grow: Float = 1, turn: Float = 0, y: Float = 0) {
        k.inlay(.cross, FxLook.silver, p.x, p.z, 0.050 * grow, ry: turn, y: 0.0006 + y)
    }

    private static let pick = EffectClip(length: 0.7) { k, stage, _, t in
        for (j, i) in stage.ownIndices(.bishop).enumerated() {
            let p = stage.pieces[i], d = Float(j) * 0.09, u = Fx.seg(t, d, d + 0.46), e = Fx.io(u), b = Fx.bell(u)
            cross(&k, p, 1.25 * Fx.out(Fx.clamp(u * 2.2)) - 0.25 * Fx.seg(t, d + 0.42, d + 0.52), turn: Fx.tau * e, y: 0.035 * b)
            k.flat(.picture(.ripple, SilverLook.tint, b, add: 0.2), p.x, p.z, 0.15 + 0.06 * u, y: 0.0013)
            for n in 0..<4 {
                let a = Float(n) * Fx.tau / 4 - Fx.tau * e, x = p.x + 0.066 * Fx.cosine(a), z = p.z + 0.066 * Fx.sine(a)
                k.halo(SilverLook.tint, 0.8 * b, x, 0.02 + 0.035 * b, z, 0.055, add: 0.3)
                k.glint(x, 0.012, z, Fx.seg(t, d + 0.40, d + 0.6), 0.09)
            }
            stage.pieces[i].y = 0.024 * b
            k.waters(p.x, p.z, t, from: d + 0.42, length: 0.2, radius: 0.24, color: SilverLook.tint)
        }
    }

    private static let use = EffectClip(length: 0.45, lands: 0.2) { k, stage, cue, t in
        guard let to = cue.to, let i = stage.mover(cue) else { return }
        let c = stage.xz(to), id = stage.pieces[i].id, x0 = stage.pieces[i].x0, z0 = stage.pieces[i].z0
        stage.go(i, to: c, t / 0.20, height: 0.045)
        for p in stage.own(.bishop) {
            if p.id == id { cross(&k, p, turn: .pi / 4 * Fx.back(Fx.seg(t, 0.22, 0.38)), y: p.y) } else { cross(&k, p) }
        }
        k.waters(c.x, c.y, t, from: 0.17, length: 0.28, radius: 0.46)
        k.waters(x0, z0, t, from: 0, length: 0.24, radius: 0.2)
        k.burst(SilverLook.drops, 16, c.x, 0.01, c.y, Fx.seg(t, 0.18, 0.45), radius: 0.11, up: 0.13, fall: 0.08, size: 0.019, seed: 4)
        k.flat(.picture(.glow, [0.55, 0.85, 0.95], 0.55 * Fx.bell(Fx.seg(t, 0.16, 0.45))), c.x, c.y, 0.30)
    }

    private static let echo = EffectClip(length: 0.28, lands: 0.18) { k, stage, cue, t in
        guard let to = cue.to, let i = stage.mover(cue) else { return }
        let c = stage.xz(to)
        stage.go(i, to: c, t / 0.18, height: 0.035)
        for p in stage.own(.bishop) { cross(&k, p, y: p.y) }
        k.waters(c.x, c.y, t, from: 0.14, length: 0.14, radius: 0.26)
    }

    static let card = CardEffects(
        id: id, owned: EffectOwnedLook { k, stage, _ in for p in stage.own(.bishop) { cross(&k, p) } }, clips: [.pick: pick, .use: use, .echo: echo],
        demo: EffectDemo(
            fen: "r1b2rk1/ppq2ppp/2n1pn2/3p4/8/3B1N2/PP3PPP/R1BQ1RK1 w - - 0 1",
            stills: [(.pick, 0.21), (.pick, 0.49), (.owned, 0), (.use, 0.225)],
            cue: { moment in
                moment == .pick || moment == .owned ? EffectCue(id, moment, owner: .white)
                    : EffectCue(id, moment, owner: .white, step: 0, from: .named("d3"), to: .named("d4"))
            }))
}
