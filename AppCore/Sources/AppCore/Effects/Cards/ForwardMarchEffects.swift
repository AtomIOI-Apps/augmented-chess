import ChessCore

/// Forward March: a silver arrowhead in front of every pawn; a pawn that takes straight ahead dips like a lance.
enum ForwardMarchEffects {
    static let id: AugmentID = "forwardMarch"

    private static func arrows(_ k: inout EffectCanvas, _ stage: EffectStage, _ grown: (EffectPiece) -> Float = { _ in 1 }) {
        for p in stage.own(.pawn) {
            let u = grown(p)
            guard u > 0 else { continue }
            k.inlay(.arrow, FxLook.silver, p.x, p.z - 0.041 * stage.near, 0.0165 * Fx.back(u), ry: stage.near > 0 ? 0 : .pi,
                    y: 0.0006 + p.y + 0.05 * (1 - Fx.out(u)))
        }
    }

    /// The line of light in front of the pawn row, from the left edge (0) to the right (1).
    private static func line(_ row: [EffectPiece], _ near: Float, _ v: Float) -> SIMD3<Float> {
        let x = Fx.lerp(-0.47, 0.47, v)
        var i = 0
        while i < row.count - 1, row[i + 1].x0 < x { i += 1 }
        let a = row[i], b = row[min(row.count - 1, i + 1)], gap = b.x0 - a.x0
        let k = gap < 1e-4 ? 0 : Fx.io(Fx.clamp((x - a.x0) / gap))
        return [x, 0.004, Fx.lerp(a.z0, b.z0, k) - 0.041 * near]
    }

    private static let pick = EffectClip(length: 0.9) { k, stage, _, t in
        let row = stage.own(.pawn).sorted { $0.x0 < $1.x0 }, near = stage.near
        guard !row.isEmpty else { return }
        func start(_ p: EffectPiece) -> Float { 0.06 + 0.52 * p.order }
        let u = Fx.seg(t, 0.04, 0.60), e = 1 - Fx.seg(t, 0.62, 0.9), tail = max(0, u - 0.55 - 0.3 * (1 - e))
        arrows(&k, stage) { Fx.seg(t, start($0), start($0) + 0.2) }
        k.trail(SilverLook.shine(0.95 * e), from: tail, to: u, steps: 26, up: SilverLook.lying, width: { 0.034 * (0.3 + 0.7 * $0) }) { line(row, near, $0) }
        k.trail(.picture(.streak, .one, 0.8 * e, add: 0.4), from: max(tail, u - 0.3), to: u, steps: 14, width: { 0.055 * $0 }) { v in
            var q = line(row, near, v)
            q.y = 0.035
            return q
        }
        if u < 1 {
            let h = line(row, near, u)
            k.halo(SilverLook.tint, 0.9, h.x, 0.03, h.z, 0.16, add: 0.4)
            k.glint(h.x, 0.035, h.z, 0.5, 0.12)
        }
        for i in stage.ownIndices(.pawn) {
            let p = stage.pieces[i], v = Fx.seg(t, start(p), start(p) + 0.24)
            stage.pieces[i].y = 0.012 * Fx.bell(v)
            stage.pieces[i].glow = 0.35 * Fx.bell(v)
            stage.pieces[i].glowColor = SilverLook.light
            k.glint(p.x, 0.02, p.z - 0.045 * near, v, 0.10)
        }
    }

    private static let use = EffectClip(length: 0.45, lands: 0.22) { k, stage, cue, t in
        guard let to = cue.to, let i = stage.mover(cue) else { return }
        let c = stage.xz(to), near = stage.near, u = Fx.seg(t, 0.05, 0.22), z0 = stage.pieces[i].z0
        stage.go(i, to: c, u, height: 0.02, ease: Fx.inn)
        stage.pieces[i].rx = -0.85 * near * Fx.bell(Fx.clamp(t / 0.30))
        arrows(&k, stage)
        k.ribbon(SilverLook.shine(0.9 * (1 - Fx.seg(t, 0.22, 0.42))), from: Fx.seg(t, 0.12, 0.4), to: u, steps: 8, width: { _ in 0.07 }) { v in
            [c.x, 0.03, Fx.lerp(z0, c.y - 0.02 * near, v)]
        }
        let petal = FxLook.petal(stage), v = Fx.seg(t, 0.16, 0.45)
        if v > 0 {
            for n in 0..<24 {
                let a = -Float.pi / 2 + (Fx.rnd(n, 1) - 0.5) * 1.5, r = (0.06 + 0.22 * Fx.rnd(n, 2)) * Fx.out(v)
                let y = 0.03 + (0.05 + 0.10 * Fx.rnd(n, 3)) * Fx.bell(v * 0.85)
                k.add(.petal, petal, c.x + r * Fx.cosine(a), y, c.y + r * Fx.sine(a) * near, 0.030 * Fx.bell(Fx.clamp(v * 0.85 + 0.12)),
                      rx: v * 7 + Float(n), ry: Float(n), rz: v * 6)
            }
        }
        k.puffs(c.x, c.y - 0.05 * near, Fx.seg(t, 0.17, 0.45), 0.15)
    }

    private static let echo = EffectClip(length: 0.28, lands: 0.2) { k, stage, cue, t in
        guard let to = cue.to, let i = stage.mover(cue) else { return }
        let c = stage.xz(to)
        stage.go(i, to: c, t / 0.2, height: 0.02, ease: Fx.inn)
        stage.pieces[i].rx = -0.5 * stage.near * Fx.bell(Fx.clamp(t / 0.26))
        arrows(&k, stage)
        k.burst(FxLook.petal(stage), 10, c.x, 0.03, c.y - 0.04 * stage.near, Fx.seg(t, 0.12, 0.28), radius: 0.12, up: 0.08, fall: 0.04,
                size: 0.024, mesh: .petal)
    }

    static let card = CardEffects(
        id: id, owned: EffectOwnedLook { k, stage, _ in arrows(&k, stage) }, clips: [.pick: pick, .use: use, .echo: echo],
        demo: EffectDemo(
            // The page's board without the pawn on e5: the board itself knocks a captured piece away.
            fen: "r1b2rk1/pppq1ppp/3p1n2/2b5/4P3/3P1N2/PPP2PPP/R1BQ1RK1 w - - 0 1",
            stills: [(.pick, 0.27), (.pick, 0.63), (.owned, 0), (.use, 0.225)],
            cue: { moment in
                moment == .pick || moment == .owned ? EffectCue(id, moment, owner: .white)
                    : EffectCue(id, moment, owner: .white, step: 0, from: .named("e4"), to: .named("e5"), otherAt: .named("e5"))
            }))
}
