import ChessCore

/// Bounty Hunter: two silver settings on the owner's side of the frame; each counted capture flips a coin into one.
enum BountyHunterEffects {
    static let id: AugmentID = "bountyHunter"

    /// Setting `i`, on the owner's right hand.
    private static func place(_ i: Int, _ stage: EffectStage) -> SIMD2<Float> { SIMD2(0.24 + 0.12 * Float(i), 0.511) * stage.near }

    private static func cups(_ k: inout EffectCanvas, _ stage: EffectStage, filled: Int, _ grown: (Int) -> Float = { _ in 1 }) {
        for i in 0..<2 {
            let g = grown(i), s = 0.024 * Fx.back(g), c = place(i, stage)
            guard s > 0 else { continue }
            k.add(.disc, FxLook.ink, c.x, -0.0035, c.y, size: [s * 0.95, 0.002, s * 0.95])
            k.add(.cup, FxLook.silver, c.x, -0.005, c.y, s, ry: (1 - g) * 5)
            if i < filled { k.add(.coin, FxLook.silver, c.x, 0.002, c.y, s * 0.82, ry: 0.4) }
        }
    }

    /// Coins after this capture, and the setting its coin goes to.
    private static func count(_ cue: EffectCue) -> (after: Int, slot: Int) {
        let after = min(2, max(1, cue.progress?.value ?? 1))
        return (after, after - 1)
    }

    private static let pick = EffectClip(length: 0.8) { k, stage, _, t in
        cups(&k, stage, filled: 0) { Fx.seg(t, 0.1 + Float($0) * 0.16, 0.5 + Float($0) * 0.16) }
        for i in 0..<2 {
            let c = place(i, stage), d = Float(i) * 0.16, b = Fx.bell(Fx.seg(t, 0.04 + d, 0.60 + d))
            k.add(.beam, .beam([0.72, 0.90, 1], 0.55 * b, add: 0.3), c.x, -0.004, c.y, size: [0.034, 0.24, 0.034])
            k.halo(SilverLook.tint, 0.7 * b, c.x, 0.03, c.y, 0.15, add: 0.3)
            k.glint(c.x + 0.012, 0.05, c.y - 0.02, Fx.seg(t, 0.34 + d, 0.64 + d), 0.17)
            for j in 0..<5 {
                let n = Float(j), v = Fx.seg(t, 0.1 + d + n * 0.04, 0.5 + d + n * 0.04), a = n / 5 * Fx.tau + v * 5
                k.sprite(.picture(.star, SilverLook.light, 0.95, add: 0.3, flying: true), c.x + 0.045 * (1 - v) * Fx.cosine(a), 0.02 + 0.13 * v,
                         c.y + 0.045 * (1 - v) * Fx.sine(a), 0.035 * Fx.bell(v))
            }
        }
    }

    private static let use = EffectClip(length: 0.7, lands: 0.18) { k, stage, cue, t in
        guard let to = cue.to, let i = stage.mover(cue) else { return }
        let s = stage.xz(cue.otherAt ?? to), (after, slot) = count(cue), cup = place(slot, stage), u = Fx.seg(t, 0.16, 0.60)
        stage.go(i, to: stage.xz(to), t / 0.18, height: 0.07)
        cups(&k, stage, filled: t > 0.6 ? after : after - 1)
        func way(_ v: Float) -> SIMD3<Float> {
            let e = Fx.inn(v) * 0.5 + v * 0.5
            return [Fx.lerp(s.x, cup.x, e), 0.04 + 1.35 * v * (1 - v) - 0.036 * v, Fx.lerp(s.y, cup.y, e)]
        }
        if t > 0.12, t <= 0.6 {
            let q = way(u)
            k.add(.coin, FxLook.silver, q.x, q.y, q.z, Fx.lerp(0.034, 0.020, u) * Fx.out(Fx.seg(t, 0.12, 0.2)), rx: u * 25 - 0.6, rz: 0.3)
            k.trail(SilverLook.shine(0.75), from: max(0, u - 0.22), to: u, steps: 14, width: { 0.030 * $0 }, path: way)
            k.halo([1, 0.97, 0.85], 0.6 * Fx.bell(u), q.x, q.y, q.z, 0.15, add: 0.4)
        }
        let top = way(0.5), end = Fx.seg(t, 0.58, 0.7)
        k.glint(top.x, top.y, top.z, Fx.seg(t, 0.28, 0.48), 0.30)
        k.sprite(FxLook.rain(.star, 1), cup.x, 0.02, cup.y, 0.16 * Fx.bell(end))
        if end > 0 { k.flat(.picture(.ripple, SilverLook.tint, 1 - end, add: 0.2), cup.x, cup.y, 0.05 + 0.09 * end, y: 0.012) }
        k.burst(.picture(.star, .one, 1, add: 0.3, flying: true), 8, s.x, 0.05, s.y, Fx.seg(t, 0.12, 0.42), radius: 0.1, size: 0.04)
    }

    private static let echo = EffectClip(length: 0.35, lands: 0.16) { k, stage, cue, t in
        guard let to = cue.to, let i = stage.mover(cue) else { return }
        let s = stage.xz(cue.otherAt ?? to), (after, slot) = count(cue), cup = place(slot, stage), u = Fx.seg(t, 0.08, 0.32)
        stage.go(i, to: stage.xz(to), t / 0.16, height: 0.05)
        cups(&k, stage, filled: u >= 1 ? after : after - 1)
        if u > 0, u < 1 { k.add(.coin, FxLook.silver, Fx.lerp(s.x, cup.x, u), 0.03 + 0.7 * u * (1 - u), Fx.lerp(s.y, cup.y, u), 0.022, rx: u * 13) }
    }

    static let card = CardEffects(
        id: id, owned: EffectOwnedLook { k, stage, _ in cups(&k, stage, filled: stage.facts.counters[stage.owner]?[id]?.value ?? 0) },
        clips: [.pick: pick, .use: use, .echo: echo],
        demo: EffectDemo(
            // The page's board without the Knight on d5: the board itself knocks a captured piece away.
            fen: "r2q1rk1/ppp1bppp/2n5/8/3P4/2N2N2/PP3PPP/R1BQ1RK1 w - - 0 1",
            stills: [(.pick, 0.24), (.pick, 0.56), (.owned, 0), (.use, 0.35)],
            cue: { moment in
                moment == .pick || moment == .owned ? EffectCue(id, moment, owner: .white)
                    : EffectCue(id, moment, owner: .white, step: 0, from: .named("c3"), to: .named("d5"), otherAt: .named("d5"),
                                progress: HUDProgress(value: 2, goal: 2))
            },
            facts: { moment, facts in facts.counters[.white] = [id: HUDProgress(value: moment == .pick ? 0 : moment == .owned ? 1 : 2, goal: 2)] }))
}
