import ChessCore

/// Quick Castling: a thread ties the King to both Rooks; castling swings the two round each other like a garden gate.
enum QuickCastlingEffects {
    static let id: AugmentID = "quickCastling"

    private static func knots(_ k: inout EffectCanvas, _ stage: EffectStage, _ grow: Float = 1) {
        for p in stage.own(.king, .rook) { k.inlay(.knot, FxLook.silver, p.x, p.z + 0.050 * stage.near, 0.021 * grow, y: 0.0006, flat: 1) }
    }

    /// King and Rook with the places they swing to. The cue only knows the King: his Rook is the nearest one
    /// on the side he castles to, because the squares between them must be empty.
    private static func pair(_ stage: EffectStage, _ cue: EffectCue) -> (king: Int, rook: Int, kingTo: SIMD2<Float>, rookTo: SIMD2<Float>)? {
        guard let to = cue.to, let king = stage.mover(cue), let beside = Square(file: to.file == 6 ? 5 : 3, rank: to.rank) else { return nil }
        let k = stage.pieces[king], kingTo = stage.xz(to), rookTo = stage.xz(beside), side: Float = kingTo.x > rookTo.x ? 1 : -1
        let rooks = stage.ownIndices(.rook).filter { abs(stage.pieces[$0].z0 - k.z0) < 0.01 && (stage.pieces[$0].x0 - k.x0) * side > 0 }
        guard let rook = rooks.min(by: { abs(stage.pieces[$0].x0 - k.x0) < abs(stage.pieces[$1].x0 - k.x0) }) else { return nil }
        return (king, rook, kingTo, rookTo)
    }

    /// Near white like the page's thread, which mirrors surroundings that the app does not have.
    private static let threadLook = EffectStyle.solid([0.96, 0.98, 1], metal: 0.25, rough: 0.3, emissive: [1.5, 1.6, 1.7])

    private static let pick = EffectClip(length: 0.8) { k, stage, _, t in
        guard let i = stage.ownIndices(.king).first else { return }
        let king = stage.pieces[i], near = stage.near, u = Fx.out(Fx.seg(t, 0.02, 0.34)), rooks = stage.ownIndices(.rook)
        let loose = 1 - Fx.io(Fx.seg(t, 0.30, 0.46)), sink = Fx.io(Fx.seg(t, 0.56, 0.74)), hum = Fx.win(t, 0.42, 0.6, 0.02, 0.15)
        for j in rooks {
            let rook = stage.pieces[j]
            func thread(_ v: Float) -> SIMD3<Float> {
                let b = Fx.bell(v), slack = loose * (0.10 * b + 0.022 * Fx.sine(v * 16 - t * 22))
                let y = Fx.lerp(0.085, -0.004, sink) + slack + 0.004 * Fx.sine(t * 90) * b * hum
                let z = 0.045 + loose * 0.03 * Fx.sine(v * 11 + t * 9)
                return [Fx.lerp(king.x, rook.x, v), y, Fx.lerp(king.z, rook.z, v) + z * near]
            }
            k.tube(threadLook, from: 0, to: u, steps: 22, radius: { _ in 0.0042 }, path: thread)
            k.ribbon(SilverLook.shine(0.8 * Fx.win(t, 0.02, 0.72, 0.1, 0.2), add: 0.3), from: max(0, u - 0.5), to: u, steps: 14, width: { _ in 0.030 }, path: thread)
            let head = thread(u), middle = thread(0.5)
            if u < 1 { k.halo(SilverLook.tint, 0.9, head.x, head.y, head.z, 0.12, add: 0.4) }
            k.glint(middle.x, middle.y, middle.z, Fx.seg(t, 0.36, 0.58), 0.2)
        }
        for j in [i] + rooks {
            stage.pieces[j].glow = 0.35 * Fx.bell(Fx.seg(t, 0.4, 0.62))
            stage.pieces[j].glowColor = SilverLook.light
        }
        knots(&k, stage, Fx.back(Fx.seg(t, 0.56, 0.78)))
    }

    private static let use = EffectClip(length: 0.6, lands: 0.42) { k, stage, cue, t in
        guard let (i, j, kingTo, rookTo) = pair(stage, cue) else { return }
        let king = stage.pieces[i], rook = stage.pieces[j], near = stage.near, z = kingTo.y
        let u = Fx.io(Fx.seg(t, 0.04, 0.42)), a = Float.pi * u, back = -0.092 * near, front = 0.06325 * near, b = Fx.bell(u)
        stage.pieces[i].at = [Fx.lerp(king.x0, kingTo.x, u), 0.035 * b, z + back * Fx.sine(a)]
        stage.pieces[j].at = [Fx.lerp(rook.x0, rookTo.x, u), 0.035 * b, z + front * Fx.sine(a)]
        // Both lean into the turn: the King towards the Rook's side, the Rook towards the King's.
        let side: Float = rook.x0 > king.x0 ? 1 : -1
        stage.pieces[i].rz = -0.18 * side * b
        stage.pieces[j].rz = 0.18 * side * b
        let fade = 1 - Fx.seg(t, 0.42, 0.6)
        for (from, to, h) in [(king.x0, kingTo.x, back), (rook.x0, rookTo.x, front)] {
            k.ribbon(SilverLook.shine(0.95 * fade, add: 0.15), from: 0, to: u, steps: 18, up: SilverLook.lying, width: { _ in 0.036 }) { v in
                [Fx.lerp(from, to, v), 0.006, z + h * Fx.sine(.pi * v)]
            }
        }
        k.flat(.picture(.ripple, SilverLook.tint, 0.9 * fade * Fx.bell(Fx.clamp(u * 1.2)), add: 0.2), (king.x0 + rook.x0) / 2, z, 0.30, turn: a, y: 0.0014)
        for n in [i, j] {
            stage.pieces[n].squash(Fx.seg(t, 0.42, 0.56), 0.1)
            let p = stage.pieces[n]
            k.puffs(p.x, p.z, Fx.seg(t, 0.41, 0.6), 0.15)
            k.glint(p.x, 0.06, p.z + 0.04 * near, Fx.seg(t, 0.42, 0.6), 0.13)
        }
        k.inlay(.knot, FxLook.silver, king.x0, z + 0.05 * near, 0.021 * (1 - Fx.seg(t, 0, 0.1)))
    }

    private static let echo = EffectClip(length: 0.3, lands: 0.22) { k, stage, cue, t in
        guard let (i, j, kingTo, rookTo) = pair(stage, cue) else { return }
        let king = stage.pieces[i], rook = stage.pieces[j], u = Fx.io(Fx.seg(t, 0, 0.22)), b = Fx.bell(u) * stage.near
        stage.pieces[i].at = [Fx.lerp(king.x0, kingTo.x, u), 0, kingTo.y - 0.07 * b]
        stage.pieces[j].at = [Fx.lerp(rook.x0, rookTo.x, u), 0, kingTo.y + 0.05 * b]
        for n in [i, j] { k.puffs(stage.pieces[n].x, stage.pieces[n].z, Fx.seg(t, 0.2, 0.3), 0.12) }
    }

    static let card = CardEffects(
        id: id, owned: EffectOwnedLook { k, stage, _ in if stage.isUnused(id) { knots(&k, stage) } }, clips: [.pick: pick, .use: use, .echo: echo],
        demo: EffectDemo(
            fen: "r1bq1rk1/ppp2ppp/2np1n2/2b1p3/4P3/2NP1N2/PPPBQPPP/R4K1R w - - 0 1",
            stills: [(.pick, 0.24), (.pick, 0.56), (.owned, 0), (.use, 0.3)],
            cue: { moment in
                moment == .pick || moment == .owned ? EffectCue(id, moment, owner: .white)
                    : EffectCue(id, moment, owner: .white, step: 0, from: .named("f1"), to: .named("g1"))
            },
            facts: { moment, facts in facts.usesLeft[.white] = [id: moment == .pick || moment == .owned ? 1 : 0] }))
}
