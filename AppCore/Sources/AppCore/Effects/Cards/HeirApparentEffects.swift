import ChessCore

/// Heir Apparent: two golden butterflies fold into small crowns on two Pawns. An Heir that arrives stands
/// in a shaft of sun and rises as its new piece; the crown of a captured Heir rolls away.
enum HeirApparentEffects {
    static let id: AugmentID = "heirApparent"
    private static let blaze: SIMD3<Float> = [1, 0.93, 0.7]
    private static let butter = EffectStyle.picture(.wing, [1, 0.80, 0.26])

    /// The crown on the Pawn's head. It is also the only sign of an Heir in 3D.
    private static func crown(_ k: inout EffectCanvas, _ p: EffectPiece, _ s: Float = 1) {
        guard p.show, s > 0 else { return }
        k.crown(FxLook.gold, p.x + 0.003, p.y + p.lift + p.tall * p.scale + 0.004, p.z - 0.004, 0.0215 * s, ry: 0.3, lean: 0.62)
    }

    /// The owner's Heirs, from the a-file on.
    private static func heirs(_ stage: EffectStage) -> [Int] {
        let side: Float = stage.viewer == .white ? 1 : -1
        return stage.pieces.indices.filter { stage.pieces[$0].color == stage.owner && stage.pieces[$0].kind == .pawn && stage.facts.heirs.contains(stage.pieces[$0].id) }
            .sorted { stage.pieces[$0].x0 * side < stage.pieces[$1].x0 * side }
    }
    private static func crowns(_ k: inout EffectCanvas, _ stage: EffectStage, but i: Int? = nil) {
        for h in heirs(stage) where h != i { crown(&k, stage.pieces[h]) }
    }

    static let card = CardEffects(
        id: id,
        owned: EffectOwnedLook { k, stage, _ in crowns(&k, stage) },
        clips: [.pick: pick, .use: use, .echo: echo, .extra("lost"): lost],
        before: { facts, cue in
            // Until the move has landed the Pawn wears its crown.
            if let heir = cue.moment == .extra("lost") ? cue.other : cue.piece { facts.heirs.insert(heir) }
        },
        demo: EffectDemo(
            fen: "r4rk1/pp3ppp/2n2n2/2b1P3/8/P4N2/1P1B1PPP/R3R1K1 w - - 0 1",
            stills: [(.pick, 0.4), (.pick, 1.0), (.pick, 1.2), (.owned, 0), (.use, 0.12), (.use, 0.3), (.use, 0.6), (.echo, 0.25), (.extra("lost"), 0.2)],
            cue: { moment in
                switch moment {
                case .pick, .owned: EffectCue(id, moment, owner: .white)
                case .extra: EffectCue(id, moment, owner: .white, step: 0, from: .named("c6"), to: .named("e5"), otherAt: .named("e5"))
                default: EffectCue(id, moment, owner: .white, step: 0, from: .named("e5"), to: .named("e6"))
                }
            },
            facts: { moment, facts in
                // As the engine has it after the move: a promoted or captured Heir is none any more.
                let isOver = moment != .pick && moment != .owned
                facts.heirs = Set(demoHeirs.prefix(isOver ? 1 : 2))
            }))

    /// The Pawns on b2 and e5 of the demo board.
    private static let demoHeirs: [PieceID] = {
        guard let position = try? Position(fen: "r4rk1/pp3ppp/2n2n2/2b1P3/8/P4N2/1P1B1PPP/R3R1K1 w - - 0 1") else { return [] }
        return ["b2", "e5"].compactMap { position[.named($0)]?.id }
    }()

    private static let pick = EffectClip(length: 1.3) { k, stage, _, t in
        k.glowWarm(t, 1.3, 0.8, push: 0)
        for (n, i) in heirs(stage).enumerated() {
            let p = stage.pieces[i], s: Float = n % 2 == 1 ? -1 : 1, f = Float(n), near = stage.near
            let u = Fx.seg(t, 0, 0.92), top: SIMD3<Float> = [p.x, 0.104, p.z]
            // In from the owner's edge, in loops that close on the Pawn's head.
            func way(_ v: Float) -> SIMD3<Float> {
                let e = Fx.io(v), w = 1 - Fx.inn(v)
                let x = Fx.lerp(s * 0.56, p.x, e) + s * 0.20 * Fx.sine(v * 7.5) * w
                let y = Fx.lerp(0.20, top.y, e) + 0.035 * Fx.sine(v * 21) * w + 0.05 * Fx.bell(v)
                return [x, y, Fx.lerp((0.40 - 0.15 * f) * near, p.z, e) + 0.17 * Fx.sine(v * 10 + f * 2) * w * near]
            }
            let at = way(u), next = way(min(1, u + 0.02)), fold = Fx.seg(t, 0.92, 1.08)
            if fold < 1 {
                k.butterfly(butter, at.x, at.y, at.z, ry: u < 0.98 ? Fx.angle(-(next.x - at.x), -(next.z - at.z)) : 0,
                            flap: Fx.lerp(0.35 + 0.75 * Fx.sine(t * 34 + f), 1.45, fold), 0.082 * min(1, t * 8) * (1 - 0.6 * fold), tilt: 0.5)
            }
            k.halo(FxLook.sun, 0.55 * (1 - fold), at.x, at.y, at.z, 0.15, add: 0.4)
            for j in 0..<22 {
                let b = Float(j) / 22 * 0.92, v = Fx.seg(t, b, b + 0.36)
                guard v > 0, v < 1 else { continue }
                let m = way(b / 0.92)
                k.sprite(FxLook.motes(FxLook.sun, add: 0.35), m.x + (Fx.rnd(j, n) - 0.5) * 0.02, m.y - 0.06 * v * v,
                         m.z + (Fx.rnd(j, 5) - 0.5) * 0.02, 0.022 * (1 - v))
            }
            crown(&k, p, Fx.back(Fx.seg(t, 1.0, 1.22)))
            k.spark([p.x, 0.112, p.z], Fx.seg(t, 0.98, 1.28), 0.22)
            stage.pieces[i].glow = 0.5 * Fx.bell(Fx.seg(t, 0.96, 1.3))
            stage.pieces[i].glowColor = FxLook.sun
            let ring = Fx.seg(t, 1, 1.3)
            if t > 1 { k.flat(.picture(.ripple, FxLook.sun, 1 - ring, add: 0.25), p.x, p.z, 0.06 + 0.16 * Fx.out(ring), y: 0.0015) }
        }
    }

    private static let use = EffectClip(length: 0.9, lands: 0.16, turns: 0.5) { k, stage, cue, t in
        guard let to = cue.to, let i = stage.mover(cue) else { return }
        let at = stage.xz(to), beam = Fx.win(t, 0.10, 0.9, 0.16, 0.26)
        let c = Fx.seg(t, 0.14, 0.36), d = Fx.inn(Fx.seg(t, 0.36, 0.50)), e = Fx.seg(t, 0.48, 0.70)
        stage.go(i, to: at, t / 0.16, height: 0.03)
        k.warm = 0.9 * Fx.io(beam)
        k.push = 0.015 * Fx.io(beam)
        crowns(&k, stage, but: i)
        k.shaft([1, 0.88, 0.5], 0.75 * beam, to: [at.x, 0, at.y], from: [at.x - 0.55, 1.7, at.y - 1.2], radius: 0.10, overGarden: true)
        k.flat(.picture(.glow, [1, 0.84, 0.45], 0.8 * beam, add: 0.5), at.x, at.y, 0.30, y: 0.0013)
        k.light(FxLook.sun, 0.10 * beam, at.x, 0.3, at.y)
        // The crown rises, grows and comes down over the Pawn.
        if d < 1 {
            k.crown(FxLook.gold, at.x, Fx.lerp(0.096, 0.24, Fx.out(c)) - 0.215 * d, at.y, Fx.lerp(0.0215, 0.058, Fx.out(c)),
                    ry: c * 3 + d * 2, lean: Fx.lerp(0.62, 0.35, c))
        }
        stage.pieces[i].glowColor = blaze
        if d >= 1 {
            stage.pieces[i].scale = Fx.lerp(0.55, 1, Fx.back(e))
            stage.pieces[i].glow = 1 - Fx.inn(Fx.seg(t, 0.56, 0.84))
        } else {
            stage.pieces[i].glow = d
        }
        k.burst(FxLook.motes(FxLook.sun, add: 0.4), 34, at.x, 0.08, at.y, Fx.seg(t, 0.48, 0.9), radius: 0.22, up: 0.22, fall: 0.12, size: 0.030, seed: 6)
        for start: Float in [0.48, 0.58] {
            let v = Fx.seg(t, start, start + 0.36)
            guard v > 0, v < 1 else { continue }
            k.flat(.picture(.ripple, FxLook.sun, (10 * (1 - v)).rounded() / 10, add: 0.3), at.x, at.y, 0.08 + 0.40 * Fx.out(v), y: 0.0016)
        }
        k.sprite(.picture(.fan, [1, 0.86, 0.5], 0.8 * Fx.bell(Fx.seg(t, 0.46, 0.76)), add: 0.5), at.x, 0.12, at.y, 0.36, roll: t)
    }

    private static let echo = EffectClip(length: 0.35, lands: 0.12, turns: 0.26) { k, stage, cue, t in
        guard let to = cue.to, let i = stage.mover(cue) else { return }
        let at = stage.xz(to)
        stage.go(i, to: at, t / 0.12, height: 0.03)
        crowns(&k, stage, but: i)
        if t > 0.14 {
            stage.pieces[i].glowColor = blaze
            stage.pieces[i].glow = 1 - Fx.seg(t, 0.16, 0.35)
            stage.pieces[i].scale = Fx.lerp(0.7, 1, Fx.back(Fx.seg(t, 0.14, 0.3)))
        } else {
            crown(&k, stage.pieces[i])
        }
        k.burst(FxLook.motes(FxLook.sun, add: 0.4), 14, at.x, 0.1, at.y, Fx.seg(t, 0.12, 0.35), radius: 0.15, size: 0.026)
    }

    /// The Heir was taken. The board knocks the Pawn away; this is its crown. The page's clip from second 0.1 on.
    private static let lost = EffectClip(length: 0.4) { k, stage, cue, t in
        crowns(&k, stage)
        guard let square = cue.otherAt ?? cue.to else { return }
        let at = stage.xz(square), from = cue.from.map { stage.xz($0) } ?? at
        let t = t + 0.1, u = Fx.seg(t, 0.12, 0.5), s: Float = at.x < from.x ? -1 : 1
        let y = max(0.013, Fx.lerp(0.09, 0.013, Fx.inn(Fx.seg(t, 0.1, 0.26))) + 0.05 * Fx.bell(Fx.seg(t, 0.26, 0.42)))
        let x = at.x + s * 0.19 * Fx.out(u)
        k.add(.crown, FxLook.gold.faded(1 - Fx.seg(t, 0.36, 0.5)), x, y, at.y + 0.05 * u, 0.0215, rz: -s * u * 11)
        k.burst(FxLook.motes([1, 0.8, 0.4], 0.8, add: 0.3), 8, x, 0.01, at.y + 0.05, Fx.seg(t, 0.26, 0.5), radius: 0.05, up: 0.04, size: 0.016)
    }
}
