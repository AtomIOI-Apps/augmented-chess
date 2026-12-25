import ChessCore

/// Sidestep: silver dashes left and right of each pawn; the pawn skids sideways and leaves a dew outline.
enum SidestepEffects {
    static let id: AugmentID = "sidestep"
    private static let gravel = EffectStyle.solid([0.62, 0.56, 0.46], rough: 0.9, flying: true)

    private static func dashes(_ k: inout EffectCanvas, _ stage: EffectStage, _ grown: (EffectPiece) -> Float = { _ in 1 }) {
        for p in stage.own(.pawn) {
            let u = Fx.back(grown(p))
            for side: Float in [-1, 1] {
                k.inlay(.dash, FxLook.silver, p.x + side * 0.041 * u, p.z, 0.0125 * Fx.clamp(u * 1.4), y: 0.0006 + p.y)
            }
        }
    }

    private static let pick = EffectClip(length: 0.7) { k, stage, _, t in
        dashes(&k, stage) { Fx.seg(t, 0.22 * $0.order + 0.04, 0.22 * $0.order + 0.32) }
        for i in stage.ownIndices(.pawn) {
            let p = stage.pieces[i], start = 0.22 * p.order, u = Fx.seg(t, start, start + 0.34), v = Fx.out(u)
            let style = SilverLook.shine((10 * (1 - u) + 1e-4).rounded() / 10, add: 0.15)
            stage.pieces[i].rz = 0.22 * Fx.sine(u * Fx.tau * 1.5) * (1 - u)
            for side: Float in [-1, 1] {
                if u > 0 {
                    k.ray(style, from: [p.x + side * (0.02 + 0.05 * v * u), 0.010, p.z], to: [p.x + side * (0.03 + 0.085 * v), 0.010, p.z], width: 0.036)
                }
                k.glint(p.x + side * 0.05, 0.012, p.z, Fx.seg(u, 0.3, 1), 0.085)
            }
        }
    }

    private static let use = EffectClip(length: 0.35, lands: 0.24) { k, stage, cue, t in
        guard let to = cue.to, let i = stage.mover(cue) else { return }
        let c = stage.xz(to), x0 = stage.pieces[i].x0, dir: Float = c.x < x0 ? -1 : 1, u = Fx.seg(t, 0.02, 0.24)
        stage.go(i, to: c, u, height: 0, ease: Fx.out)
        stage.pieces[i].rz = dir * 0.42 * Fx.bell(Fx.clamp(u * 1.1))
        dashes(&k, stage)
        for n in 0..<3 where u >= Float(n) * 0.3 {
            let f = Float(n), fade = 1 - Fx.seg(t, 0.10 + f * 0.03, 0.30 + f * 0.025)
            k.ghostPawn((0.85 - f * 0.2) * fade, Fx.lerp(x0, c.x, f * 0.24), c.y)
        }
        for n in 0..<18 {
            let f = Float(n), v = Fx.seg(t, 0.03 + 0.006 * f, 0.20 + 0.006 * f), r = 0.11 * Fx.rnd(n, 1) + 0.03
            guard v > 0 else { continue }
            k.add(.chip, gravel, Fx.lerp(x0, c.x, f / 18) - dir * r * Fx.out(v) * 0.9, 0.008 + 0.05 * Fx.rnd(n, 2) * Fx.bell(v),
                  c.y + (Fx.rnd(n, 3) - 0.5) * 0.13 * v, 0.0062 * (0.6 + Fx.rnd(n, 4)) * (1 - Fx.inn(v)), rx: v * 9, ry: f)
        }
        let x = stage.pieces[i].x
        k.puffs(x - dir * 0.03, c.y, Fx.seg(t, 0.08, 0.35), 0.17)
        k.ribbon(SilverLook.shine(0.7 * (1 - Fx.seg(t, 0.18, 0.35))), from: 0, to: 1, steps: 6, up: SilverLook.lying, width: { _ in 0.045 }) { v in
            [Fx.lerp(x0, x, v), 0.004, c.y]
        }
    }

    private static let echo = EffectClip(length: 0.25, lands: 0.2) { k, stage, cue, t in
        guard let to = cue.to, let i = stage.mover(cue) else { return }
        let c = stage.xz(to), x0 = stage.pieces[i].x0
        stage.go(i, to: c, t / 0.2, height: 0, ease: Fx.out)
        stage.pieces[i].rz = (c.x < x0 ? -1 : 1) * 0.3 * Fx.bell(Fx.clamp(t / 0.2))
        // Not on the page: without them every pawn would lose its marks for a quarter of a second.
        dashes(&k, stage)
        k.puffs(x0, c.y, t / 0.25, 0.13)
    }

    static let card = CardEffects(
        id: id, owned: EffectOwnedLook { k, stage, _ in dashes(&k, stage) }, clips: [.pick: pick, .use: use, .echo: echo],
        demo: EffectDemo(
            fen: "r1b2rk1/pp1q1ppp/2pb1n2/3p4/4P3/2NB1N2/PPP2PPP/R2Q1RK1 w - - 0 1",
            stills: [(.pick, 0.21), (.pick, 0.49), (.owned, 0), (.use, 0.175)],
            cue: { moment in
                moment == .pick || moment == .owned ? EffectCue(id, moment, owner: .white)
                    : EffectCue(id, moment, owner: .white, step: 0, from: .named("e4"), to: .named("f4"))
            }))
}
