import ChessCore

/// Phantom Cavalry: mist curls around the Knights. When one leaves, a horse of mist stays behind and
/// blocks the square until the engine says it is gone.
enum PhantomCavalryEffects {
    static let id: AugmentID = "phantomCavalry"

    /// Mist around the foot of a Knight.
    private static func curl(_ k: inout EffectCanvas, _ p: EffectPiece, _ t: Float, _ alpha: Float = 1) {
        guard p.show, alpha > 0 else { return }
        let d = k.dim(p.x, p.z)
        let pale = EffectStyle.picture(.puff, FxLook.mist, 0.75 * alpha * d), warm = EffectStyle.picture(.puff, FxLook.mistGold, 0.55 * alpha * d)
        for i in 0..<5 {
            let q = Float(i) / 5 * Fx.tau + t * 0.5
            k.sprite(i % 2 == 1 ? warm : pale, p.x + 0.046 * Fx.cosine(q), p.y + 0.010, p.z + 0.040 * Fx.sine(q) + 0.012,
                     0.050 + 0.008 * Fx.sine(t + Float(i)), roll: q)
        }
    }

    /// Everything that is there for longer; a clip leaves out what it draws itself.
    private static func lasting(_ k: inout EffectCanvas, _ stage: EffectStage, _ t: Float, but square: Square? = nil, knight: Int? = nil) {
        for i in stage.ownIndices(.knight) where i != knight { curl(&k, stage.pieces[i], t) }
        for ghost in stage.facts.ghosts where ghost.owner == stage.owner && ghost.square != square {
            let at = stage.xz(ghost.square)
            k.fogHorse(stage, at.x, 0, at.y, t, 1)
        }
    }

    static let card = CardEffects(
        id: id,
        owned: EffectOwnedLook(animated: true) { k, stage, t in lasting(&k, stage, t) },
        clips: [.pick: pick, .use: use, .echo: echo, .extra("expire"): expire],
        before: { facts, cue in
            // The Knight still stands on the square, or the horse has not blown away yet.
            guard let from = cue.from else { return }
            facts.ghosts.removeAll { $0.square == from }
            if cue.moment == .extra("expire") { facts.ghosts.append(.init(square: from, owner: cue.owner)) }
        },
        demo: EffectDemo(
            fen: "3r1rk1/ppp1q1pp/2n1b3/4p3/8/2N2N2/PPP1Q1PP/2KR3R w - - 0 1",
            stills: [(.pick, 0.2), (.pick, 0.6), (.pick, 1.1), (.owned, 0), (.use, 0.2), (.use, 0.5), (.use, 0.75), (.echo, 0.2), (.extra("expire"), 0.2)],
            cue: { moment in
                switch moment {
                case .pick, .owned: EffectCue(id, moment, owner: .white)
                case .extra: EffectCue(id, moment, owner: .white, step: 0, from: .named("d4"), to: .named("d4"))
                default: EffectCue(id, moment, owner: .white, step: 0, from: .named("f3"), to: .named("g5"))
                }
            },
            facts: { moment, facts in
                // The picture of the lasting look also shows a horse on guard.
                switch moment {
                case .owned: facts.ghosts = [.init(square: .named("d4"), owner: .white)]
                case .use, .echo: facts.ghosts = [.init(square: .named("f3"), owner: .white)]
                default: break
                }
            }))

    private static let pick = EffectClip(length: 1.2) { k, stage, _, t in
        k.glowWarm(t, 1.2, 0.7, push: 0)
        for (n, i) in stage.ownIndices(.knight).enumerated() {
            let d = Float(n) * 0.12, p = stage.pieces[i]
            k.mistRoll(p.x, p.z, Fx.seg(t, d, d + 0.95), 26, seed: n + 1, radius: 0.24)
            let g = Fx.win(t, d + 0.22, d + 1.0, 0.26, 0.36), v = Fx.seg(t, d + 0.22, d + 1.0)
            if g > 0 {
                k.fogHorse(stage, p.x, 0.16 * Fx.out(v), p.z + 0.05 * v * stage.forward, t, g * 1.25, scale: 1 + 0.75 * Fx.out(v),
                           lean: 0.35 * Fx.bell(v))
            }
            stage.pieces[i].y = 0.02 * Fx.bell(Fx.seg(t, d + 0.1, d + 0.5))
            curl(&k, stage.pieces[i], t, Fx.seg(t, d + 0.5, 1.1))
        }
    }

    private static let use = EffectClip(length: 0.8, lands: 0.42) { k, stage, cue, t in
        guard let from = cue.from, let to = cue.to, let n = stage.mover(cue) else { return }
        let a = stage.xz(from), b = stage.xz(to), u = Fx.seg(t, 0.08, 0.42), side: Float = b.x < a.x ? -1 : 1
        stage.go(n, to: b, u, height: 0.15)
        if u < 1 { stage.pieces[n].rx = -0.35 * Fx.sine(Fx.tau * u) * stage.near }
        stage.pieces[n].squash(Fx.seg(t, 0.40, 0.55), 0.12)
        k.warm = 0.35 * Fx.bell(t / 0.8)
        let p = stage.pieces[n]
        // It stands up where the Knight was. (It is the engine's ghost: no ghost there, no horse.)
        if stage.facts.ghosts.contains(where: { $0.square == from }) {
            k.fogHorse(stage, a.x, 0.05 * Fx.bell(Fx.seg(t, 0.08, 0.5)), a.y, t, Fx.seg(t, 0.08, 0.3), scale: 0.8 + 0.2 * Fx.back(Fx.seg(t, 0.10, 0.44)))
        }
        k.mistRoll(a.x, a.y, Fx.seg(t, 0.04, 0.7), 22, seed: 3, radius: 0.17)
        if u > 0 {
            k.ribbon(.picture(.streak, FxLook.mist, 0.7 * (1 - Fx.seg(t, 0.4, 0.75))), from: 0.1, to: 1, steps: 14, width: { _ in 0.075 }, path: { v in
                [Fx.lerp(a.x, p.x, v), 0.07 + 0.60 * v * u * (1 - v * u), Fx.lerp(a.y, p.z, v)]
            })
        }
        curl(&k, p, t)
        lasting(&k, stage, t, but: from, knight: n)
        k.mistRoll(p.x, p.z, Fx.seg(t, 0.4, 0.8), 10, seed: 5, radius: 0.10)
        k.spark([a.x - side * 0.02, 0.16, a.y + 0.03 * stage.forward], Fx.seg(t, 0.34, 0.66), 0.14)
    }

    private static let echo = EffectClip(length: 0.35, lands: 0.24) { k, stage, cue, t in
        guard let from = cue.from, let to = cue.to, let n = stage.mover(cue) else { return }
        let a = stage.xz(from)
        stage.go(n, to: stage.xz(to), t / 0.24, height: 0.11)
        if stage.facts.ghosts.contains(where: { $0.square == from }) { k.fogHorse(stage, a.x, 0, a.y, 0, Fx.seg(t, 0.02, 0.2)) }
        lasting(&k, stage, 0, but: from)
        k.mistRoll(a.x, a.y, t / 0.35, 8, seed: 3, radius: 0.12)
    }

    /// The engine took the ghost away: the horse blows off to the side.
    private static let expire = EffectClip(length: 0.5) { k, stage, cue, t in
        guard let from = cue.from else { return }
        let a = stage.xz(from), u = t / 0.5
        k.fogHorse(stage, a.x, 0, a.y, t, Fx.power(1 - Fx.clamp(u * 1.25), 1.2), fly: Fx.out(Fx.clamp(u)))
        lasting(&k, stage, t, but: from)
        for i in 0..<26 {
            let start = Float(i) / 26 * 0.45, v = Fx.seg(u, start, start + 0.55)
            k.sprite(.picture(.puff, i % 3 != 0 ? FxLook.mist : FxLook.mistGold, 0.7, flying: true),
                     a.x + (Fx.rnd(i, 1) - 0.5) * 0.09 + 0.26 * v * (0.4 + Fx.rnd(i, 2)), 0.03 + 0.13 * Fx.rnd(i, 3) + 0.06 * v,
                     a.y + ((Fx.rnd(i, 4) - 0.5) * 0.06 - 0.06 * v) * stage.near, 0.11 * Fx.bell(v).squareRoot(), roll: Float(i))
        }
    }
}
