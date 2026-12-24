import ChessCore

/// Reinforcements: a square lifts like a lid and a new pawn grows out of the earth like a bud. When the row is
/// full, a green sprout waits on the frame until there is room.
enum ReinforcementsEffects {
    static let id: AugmentID = "reinforcements"
    /// The garden board's stone, as on the page: the lid is one of its squares.
    private static let dark = EffectStyle.solid([0.455, 0.56, 0.475], rough: 0.64)
    private static let light = EffectStyle.solid([0.85, 0.81, 0.735], rough: 0.64)
    /// The middle of the frame in front of the owner.
    private static let frame: Float = 0.511

    /// `t` runs from the lid lifting to the pawn standing, over `length` seconds.
    private static func sprout(_ k: inout EffectCanvas, _ stage: inout EffectStage, _ i: Int, _ square: Square, _ t: Float, _ length: Float) {
        let c = stage.xz(square), s = t / length, near = stage.near
        let open = Fx.io(Fx.seg(s, 0.02, 0.22)) * (1 - Fx.io(Fx.seg(s, 0.60, 0.76))), grown = Fx.seg(s, 0.20, 0.62)
        if s < 0.78 {
            k.pit(&stage, square, depth: 0.045)
            let a = open * 1.95, h = Fx.square / 2, wide = Fx.square * 0.985
            k.add(.box, stage.isLight(square) ? light : dark, c.x, -0.006 + h * Fx.sine(a), c.y - near * h * (1 - Fx.cosine(a)),
                  size: [wide, 0.012, wide], rx: a * near)
        }

        var p = stage.pieces[i]
        (p.x, p.z) = (c.x, c.y)
        p.show = grown > 0
        p.y = grown < 1 ? Fx.lerp(-0.10, 0.055, Fx.back(grown)) : 0.055 * (1 - Fx.inn(Fx.seg(s, 0.62, 0.78)))
        p.scaleY = 0.7 + 0.3 * grown
        // It shakes the soil off.
        p.rz = 0.16 * Fx.sine(s * 60) * Fx.bell(Fx.seg(s, 0.45, 0.75))
        p.squash(Fx.seg(s, 0.74, 0.92), 0.18)
        stage.pieces[i] = p

        let bud = Fx.seg(s, 0.24, 0.46) * (1 - Fx.seg(s, 0.74, 0.94)), spread = Fx.back(Fx.seg(s, 0.46, 0.66))
        for n in 0..<6 {
            k.add(.petal, FxLook.leaf, c.x, max(-0.02, p.y - 0.004), c.y, size: [0.10 * bud, 0.10 * bud, 0.095 * bud],
                  rx: Fx.lerp(1.42, 0.15, spread), ry: Float(n) / 6 * Fx.tau)
        }
        k.burst(FxLook.soil, 18, c.x, 0.01, c.y, Fx.seg(s, 0.24, 0.62), radius: 0.12, up: 0.17, fall: 0.10, size: 0.0095, seed: 2, mesh: .clod)
        k.burst(FxLook.soil, 6, c.x, 0.07, c.y, Fx.seg(s, 0.55, 0.82), radius: 0.06, up: 0.03, fall: 0.05, size: 0.007, seed: 8, mesh: .clod)
        k.puffs(c.x, c.y, Fx.seg(s, 0.76, 1), 0.17)
        k.puffs(c.x, c.y, Fx.seg(s, 0.22, 0.5), 0.17, color: [0.52, 0.40, 0.28], alpha: 0.5)
    }

    /// Four leaves on the frame.
    private static func leaves(_ k: inout EffectCanvas, _ stage: EffectStage, _ size: Float, _ tilt: (Int) -> Float) {
        for n in 0..<4 { k.add(.petal, FxLook.leaf, 0, 0.002, frame * stage.near, size, rx: tilt(n), ry: Float(n) / 4 * Fx.tau + 0.5) }
    }

    /// The sprout on the frame; `u` 0...1 grows it.
    private static func waits(_ k: inout EffectCanvas, _ stage: EffectStage, _ u: Float, _ t: Float) {
        k.add(.clod, SilverLook.soil, 0, -0.004, frame * stage.near, size: [0.026 * u, 0.010 * u, 0.022 * u])
        leaves(&k, stage, 0.050 * u) { 1.0 - 0.4 * u + 0.05 * Fx.sine(t * 6 + Float($0)) }
    }

    private static func newcomer(_ stage: EffectStage, _ cue: EffectCue) -> Int? { stage.index(cue.piece) ?? stage.index(at: cue.to) }

    private static let pick = EffectClip(length: 1) { k, stage, cue, t in
        guard let to = cue.to, let i = newcomer(stage, cue) else { return }
        sprout(&k, &stage, i, to, t, 1)
    }

    /// The move that made room has landed: the sprout leaves the frame and comes up on the free square.
    private static let late = EffectClip(length: 0.7) { k, stage, cue, t in
        guard let to = cue.to, let i = newcomer(stage, cue) else { return }
        leaves(&k, stage, 0.050 * (1 - Fx.seg(t, 0.06, 0.16))) { _ in 0.6 }
        if t > 0.14 { sprout(&k, &stage, i, to, t - 0.14, 0.56) } else { stage.pieces[i].show = false }
    }

    private static let waiting = EffectClip(length: 0.8) { k, stage, _, t in
        waits(&k, stage, Fx.back(Fx.seg(t, 0.05, 0.5)), t)
        k.burst(FxLook.soil, 8, 0, 0, frame * stage.near, Fx.seg(t, 0.05, 0.5), radius: 0.05, up: 0.06, fall: 0.03, size: 0.006, mesh: .clod)
    }

    static let card = CardEffects(
        id: id,
        // Stands still where the clip leaves it.
        owned: EffectOwnedLook { k, stage, _ in if stage.facts.waiting[stage.owner]?.contains(id) == true { waits(&k, stage, 1, 0.8) } },
        clips: [.pick: pick, .extra("late"): late, .extra("waiting"): waiting],
        demo: EffectDemo(
            fen: "r1bqk2r/pppp1ppp/2n2n2/2b5/4P3/2N2N2/PPPPPPPP/R1BQKB1R w KQkq - 0 1",
            stills: [(.pick, 0.3), (.pick, 0.7), (.extra("late"), 0.35), (.extra("waiting"), 0.4)],
            cue: { moment in
                switch moment {
                case .extra("waiting"), .owned: EffectCue(id, moment, owner: .white)
                case .pick: EffectCue(id, moment, owner: .white, to: .named("e2"))
                default: EffectCue(id, moment, owner: .white, step: 0, to: .named("e2"), otherAt: .named("e4"))
                }
            },
            facts: { moment, facts in if moment == .owned { facts.waiting[.white] = [id] } }))
}
