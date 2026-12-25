import ChessCore

/// Necromancer's Toll: four seeds in the frame, one lit per capture. When the fourth is paid, golden roots
/// break the stone of a back-rank square and set the returned piece down.
enum NecromancersTollEffects {
    static let id: AugmentID = "necromancersToll"
    private static let seed = EffectStyle.solid([0.20, 0.13, 0.10], rough: 0.5)
    private static let lit = EffectStyle.gold(emissive: [0.5, 0.32, 0.05])
    private static let crumbs = FxLook.soil

    /// Where seed `i` lies: on the owner's right hand, further left when Bounty Hunter's coins lie there.
    private static func place(_ i: Int, _ stage: EffectStage) -> SIMD2<Float> {
        let first: Float = stage.facts.cards[stage.owner]?.contains(BountyHunterEffects.id) == true ? -0.18 : 0
        return SIMD2(first + 0.12 * Float(i), 0.511) * stage.near
    }
    private static func one(_ k: inout EffectCanvas, _ at: SIMD2<Float>, y: Float = 0.005, _ s: Float = 1, isLit: Bool, turn: Float = 0) {
        k.add(.disc, FxLook.ink, at.x, -0.0036, at.y, size: [0.019, 0.001, 0.019])
        k.add(.ball, isLit ? lit : seed, at.x, y, at.y, size: [0.0125 * s, 0.0105 * s, 0.0175 * s], ry: 0.5 + turn)
    }
    private static func seeds(_ k: inout EffectCanvas, _ stage: EffectStage, _ count: Int) {
        for i in 0..<4 { one(&k, place(i, stage), isLit: i < count) }
    }
    /// The engine's counter.
    private static func paid(_ stage: EffectStage) -> Int { stage.facts.counters[stage.owner]?[id]?.value ?? 0 }

    static let card = CardEffects(
        id: id,
        owned: EffectOwnedLook { k, stage, _ in seeds(&k, stage, paid(stage)) },
        clips: [.pick: pick, .use: use, .echo: echo],
        before: { facts, cue in
            // All four are lit until the piece comes.
            facts.counters[cue.owner, default: [:]][id] = HUDProgress(value: 4, goal: 4)
        },
        demo: EffectDemo(
            // The page's board after the capture, with the returned Rook on a1.
            fen: "2r3k1/pp3ppp/2n1b3/3pN3/3P4/2P5/PB3PPP/R2QR1K1 w - - 0 1",
            stills: [(.pick, 0.2), (.pick, 0.7), (.pick, 1.0), (.owned, 0), (.use, 0.08), (.use, 0.4), (.use, 0.8), (.use, 1.1), (.echo, 0.15)],
            cue: { moment in
                moment == .pick || moment == .owned ? EffectCue(id, moment, owner: .white)
                    : EffectCue(id, moment, owner: .white, step: 0, to: .named("a1"))
            },
            facts: { moment, facts in
                facts.counters[.white] = [id: HUDProgress(value: moment == .owned ? 2 : 0, goal: 4)]
            }))

    private static let pick = EffectClip(length: 1.2) { k, stage, _, t in
        k.glowWarm(t, 1.2, 0.8)
        let near = stage.near
        for i in 0..<4 {
            let at = place(i, stage), a = Float(i) * 0.13, u = Fx.seg(t, a, a + 0.34), b = Fx.seg(t, a + 0.34, a + 0.50)
            let y = u < 1 ? Fx.lerp(0.42, 0.006, u * u) : 0.005 + 0.035 * Fx.bell(b)
            if u > 0 { one(&k, at, y: y, 1 + 0.9 * (1 - u), isLit: false, turn: t * 9 * (1 - b)) }
            if u > 0, u < 1 { k.ray(FxLook.sunny(0.7, add: 0.2), from: [at.x, y, at.y], to: [at.x, y + 0.14, at.y], width: 0.032) }
            let v = Fx.seg(t, a + 0.34, a + 0.84), edge = at.y - 0.011 * near
            k.puffs(at.x, edge, v, 0.13, color: [0.55, 0.42, 0.30], alpha: 0.7)
            k.halo([1, 0.72, 0.25], 0.9, at.x, 0.012, at.y, 0.17 * Fx.bell(v), add: 0.45)
            if v > 0 {
                k.flat(.picture(.ripple, FxLook.sun, (10 * (1 - v)).rounded() / 10, add: 0.3), at.x, edge, 0.05 + 0.13 * Fx.out(v), y: 0.013)
            }
            let g = Fx.bell(Fx.seg(t, a + 0.36, 1.2))
            guard g > 0 else { continue }
            for j in -1...1 {
                let q = -1.57 + Float(j) * 0.75
                k.tube(FxLook.root, from: 0, to: g, steps: 6, radius: { 0.0042 * (1 - 0.8 * $0) }, path: { w in
                    let r = 0.012 + 0.085 * w, turn = q + 0.5 * Fx.sine(w * 4 + Float(i))
                    return [at.x + r * Fx.cosine(turn), 0.008 + 0.035 * Fx.bell(w), at.y + (r * Fx.sine(turn) - 0.006) * near]
                })
            }
        }
    }

    /// Roots break the square, lift the piece out and close the stone again. `L` is the length of it all.
    private static func raise(_ k: inout EffectCanvas, _ stage: inout EffectStage, _ i: Int, _ square: Square, _ t: Float, _ length: Float) {
        let c = stage.xz(square), x = c.x, z = c.y, u = t / length
        let open = Fx.back(Fx.seg(u, 0.02, 0.20)) * (1 - Fx.io(Fx.seg(u, 0.84, 0.98))), up = Fx.io(Fx.seg(u, 0.30, 0.72))
        let grab = Fx.io(Fx.seg(u, 0.10, 0.32)), away = Fx.io(Fx.seg(u, 0.74, 0.93)), inward: Float = x > 0 ? -1 : 1
        if u < 0.985 {
            k.pit(&stage, square, depth: 0.06)
            k.brokenStone(&stage, square) { n in
                let corner: SIMD2<Float> = [[-1, -1], [1, -1], [1, 1], [-1, 1]][n]
                let shiver = 0.003 * Fx.sine(t * 70 + Float(n)) * Fx.bell(Fx.seg(u, 0, 0.5))
                return ([corner.x * 0.040 * open, 0.034 * open + shiver, corner.y * 0.036 * open], [corner.y * 0.62 * open, -corner.x * 0.75 * open])
            }
        }
        let wobble = Fx.bell(Fx.seg(u, 0.3, 0.8))
        stage.pieces[i].show = u > 0.28
        stage.pieces[i].y = u > 0.82 ? 0 : Fx.lerp(-0.175, 0.075, up) * (1 - Fx.inn(Fx.seg(u, 0.74, 0.82)))
        stage.pieces[i].rz = 0.10 * Fx.sine(u * 44) * wobble
        stage.pieces[i].rx = 0.07 * Fx.sine(u * 37 + 1) * wobble
        stage.pieces[i].squash(Fx.seg(u, 0.80, 0.92), 0.1)
        stage.pieces[i].glow = 0.22 * (1 - Fx.seg(u, 0.45, 0.8))
        stage.pieces[i].glowColor = [1, 0.78, 0.4]

        let top = 0.02 + 0.165 * up, long = grab * (1 - away)
        for n in 0..<6 {
            let a = Float(n) / 6 * Fx.tau + 0.4, w: Float = n % 2 == 1 ? 1 : -1
            k.tube(FxLook.root, from: 0, to: 0.02 + 0.98 * long, steps: 9, radius: { 0.0066 * (1 - 0.78 * $0 / max(0.05, long)) + 0.001 }, path: { v in
                let r = 0.066 + 0.022 * Fx.bell(v * 1.1) - 0.022 * v * up, q = a + w * v * (0.7 + 0.8 * up)
                return [x + r * Fx.cosine(q), -0.07 + (top + 0.02) * v + 0.030 * Fx.sine(v * 3) * (1 - up), z + r * Fx.sine(q)]
            })
        }
        for n in 0..<5 {
            let a = Float(n) / 5 * Fx.tau + 0.2
            k.tube(FxLook.root, from: 0, to: long, steps: 5, radius: { 0.0048 * (1 - 0.8 * $0) }, path: { v in
                [x + (0.05 + 0.10 * v) * Fx.cosine(a + 0.5 * v), 0.002 + 0.030 * Fx.bell(v) * long, z + (0.05 + 0.085 * v) * Fx.sine(a + 0.5 * v)]
            })
        }
        let y = stage.pieces[i].y
        for n in 0..<6 {
            let f = Float(n), a = f * 1.05 + 0.4, v = Fx.seg(u, 0.40 + f * 0.02, 0.56 + f * 0.02), fall = Fx.seg(u, 0.74 + f * 0.012, 0.98)
            let r = 0.045 + 0.04 * fall
            k.add(.petal, FxLook.leaf, x + r * Fx.cosine(a), max(0.004, y + 0.03 + 0.1 * Fx.rnd(n, 1) - 0.18 * fall * fall), z + r * Fx.sine(a),
                  0.024 * Fx.back(v) * (1 - Fx.seg(u, 0.92, 1)), rx: 0.6 + fall * 4, ry: -a + 1.5)
        }
        k.burst(crumbs, 26, x, 0.01, z, Fx.seg(u, 0.03, 0.42), radius: 0.20, up: 0.24, fall: 0.13, size: 0.012, seed: 1, mesh: .clod)
        k.burst(crumbs, 16, x, 0.12, z, Fx.seg(u, 0.48, 0.84), radius: 0.08, up: 0.04, fall: 0.08, size: 0.009, seed: 7, mesh: .clod)
        k.puffs(x, z, Fx.seg(u, 0.04, 0.4), 0.26, color: [0.62, 0.48, 0.34], alpha: 0.7)
        k.puffs(x, z, Fx.seg(u, 0.80, 1), 0.20)
        k.flat(.picture(.glow, [1, 0.70, 0.22], 0.8 * Fx.win(u, 0.04, 0.8, 0.16, 0.3), add: 0.5), x, z, 0.20, y: -0.05)
        k.light([1, 0.66, 0.2], 0.09 * Fx.win(u, 0.04, 0.85, 0.12, 0.3), x + inward * 0.05, 0.12, z)
        for n in 0..<12 {
            let f = Float(n), v = Fx.seg(u, 0.15 + f * 0.035, 0.5 + f * 0.035)
            guard v > 0, v < 1 else { continue }
            k.sprite(FxLook.motes([1, 0.78, 0.3], add: 0.45), x + 0.07 * Fx.sine(f * 2.4 + v * 3), 0.02 + 0.24 * v, z + 0.06 * Fx.cosine(f * 2.4), 0.024 * Fx.bell(v))
        }
    }

    /// The returned piece, by its event.
    private static func returned(_ stage: EffectStage, _ cue: EffectCue) -> Int? { stage.index(cue.piece) ?? stage.index(at: cue.to) }

    /// Starts once the capture has landed: the page's clip from second 0.12 on.
    private static let use = EffectClip(length: 1.28) { k, stage, cue, t in
        guard let square = cue.to, let i = returned(stage, cue) else { return }
        let t = t + 0.12, at = stage.xz(square)
        k.warm = 0.9 * Fx.io(Fx.win(t, 0, 1.4, 0.2, 0.35))
        k.push = 0.015 * Fx.io(Fx.win(t, 0, 1.4, 0.3, 0.4))
        seeds(&k, stage, t < 0.22 ? 4 : paid(stage))
        if t < 0.32 {
            // The four lights fly to the square.
            let u = Fx.seg(t, 0.12, 0.32), e = Fx.io(u)
            for n in 0..<4 {
                let from = place(n, stage)
                k.halo([1, 0.78, 0.3], 0.95, Fx.lerp(from.x, at.x, e), 0.02 + 0.14 * Fx.bell(u), Fx.lerp(from.y, at.y, e), 0.08, add: 0.4)
            }
        }
        if t > 0.24 { raise(&k, &stage, i, square, t - 0.24, 1.16) } else { stage.pieces[i].show = false }
    }

    private static let echo = EffectClip(length: 0.35) { k, stage, cue, t in
        guard let square = cue.to, let i = returned(stage, cue) else { return }
        let c = stage.xz(square), u = Fx.seg(t, 0.02, 0.26)
        seeds(&k, stage, paid(stage))
        stage.pieces[i].y = Fx.lerp(-0.14, 0, Fx.back(u))
        stage.pieces[i].glowColor = [1, 0.75, 0.3]
        stage.pieces[i].glow = 0.7 * (1 - u)
        if u < 1 { k.pit(&stage, square, depth: 0.05) }
        k.burst(crumbs, 12, c.x, 0.01, c.y, Fx.seg(t, 0.02, 0.32), radius: 0.13, up: 0.14, size: 0.010, mesh: .clod)
        k.puffs(c.x, c.y, Fx.seg(t, 0.14, 0.35), 0.18)
    }
}
