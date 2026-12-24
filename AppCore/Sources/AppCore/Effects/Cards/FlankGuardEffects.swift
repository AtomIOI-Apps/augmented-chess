import ChessCore

/// Flank Guard: a silver band round the foot of each Rook; the Rook vaults over your own piece, which ducks.
enum FlankGuardEffects {
    static let id: AugmentID = "flankGuard"

    private static func bands(_ k: inout EffectCanvas, _ stage: EffectStage) {
        for p in stage.own(.rook) {
            k.add(.band, FxLook.ink, p.x, p.y + 0.0004, p.z, size: [0.0535, 0.02, 0.0535])
            k.add(.band, FxLook.silver, p.x, p.y + 0.001, p.z, size: [0.0505, 0.075, 0.0505])
        }
    }

    /// Own pieces strictly between the two ends of the way.
    private static func jumped(_ stage: EffectStage, _ rook: Int, _ to: SIMD2<Float>) -> [Int] {
        let a = SIMD2<Float>(stage.pieces[rook].x0, stage.pieces[rook].z0), d = to - a, square = d.x * d.x + d.y * d.y
        guard square > 1e-6 else { return [] }
        return stage.ownIndices(.pawn, .knight, .bishop, .rook, .queen, .king).filter { i in
            let q = SIMD2<Float>(stage.pieces[i].x0, stage.pieces[i].z0) - a, along = (q.x * d.x + q.y * d.y) / square, off = q - d * along
            return i != rook && along > 0.01 && along < 0.99 && abs(off.x) + abs(off.y) < 0.01
        }
    }

    private static let pick = EffectClip(length: 0.8) { k, stage, _, t in
        for (j, i) in stage.ownIndices(.rook).enumerated() {
            let p = stage.pieces[i], d = Float(j) * 0.07, u = Fx.seg(t, d, d + 0.5)
            let y = 0.30 * (1 - Fx.inn(u)) + 0.03 * Fx.bell(Fx.seg(t, d + 0.5, d + 0.62))
            let w = (1 - u) * 0.5 + 0.22 * Fx.bell(Fx.seg(t, d + 0.48, d + 0.68)), s = 0.0505 * Fx.out(Fx.clamp(u * 4))
            k.add(.band, FxLook.silver, p.x, y + 0.001, p.z, size: [s, 0.075, s], rx: w * Fx.cosine(t * 38), rz: w * Fx.sine(t * 38))
            if u > 0, u < 1 {
                for turn: Float in [0, .pi] {
                    k.trail(SilverLook.shine(0.9), from: 0.15, to: 1, steps: 16, width: { 0.020 * $0 }) { v in
                        [p.x + 0.056 * Fx.cosine(v * 15 + turn), y + 0.19 * (1 - v), p.z + 0.056 * Fx.sine(v * 15 + turn)]
                    }
                }
            }
            k.waters(p.x, p.z, t, from: d + 0.47, length: 0.26, radius: 0.26, color: SilverLook.tint)
            k.glint(p.x - 0.04, 0.03, p.z + 0.035, Fx.seg(t, d + 0.48, d + 0.73), 0.14)
            stage.pieces[i].squash(Fx.seg(t, d + 0.48, d + 0.62), 0.08)
        }
    }

    private static let use = EffectClip(length: 0.5, lands: 0.36) { k, stage, cue, t in
        guard let to = cue.to, let i = stage.mover(cue) else { return }
        let c = stage.xz(to), a = SIMD2<Float>(stage.pieces[i].x0, stage.pieces[i].z0), u = Fx.seg(t, 0.03, 0.36)
        let l = Fx.length([c.x - a.x, 0, c.y - a.y]), way = l > 1e-4 ? (c - a) / l : [0, stage.forward]
        let duck = Fx.bell(Fx.seg(t, 0.08, 0.32))
        for j in jumped(stage, i, c) {
            stage.pieces[j].scaleY = 1 - 0.55 * duck
            stage.pieces[j].scale = 1 + 0.22 * duck
        }
        stage.go(i, to: c, u, height: 0.30, ease: { $0 })
        // Nose up, then nose down, along the way it flies.
        let lean = u < 1 ? 0.5 * Fx.sine(Fx.tau * u) : 0
        stage.pieces[i].rx = way.y * lean
        stage.pieces[i].rz = -way.x * lean
        stage.pieces[i].squash(Fx.seg(t, 0.35, 0.5), 0.2)
        bands(&k, stage)
        let fade = 1 - Fx.seg(t, 0.34, 0.5)
        for side: Float in [-0.042, 0.042] {
            k.trail(SilverLook.shine(0.85 * fade), from: max(0, u - 0.6), to: u, steps: 18, width: { 0.030 * $0 }) { v in
                let q = a + (c - a) * v
                return [q.x - way.y * side, 0.02 + 0.30 * 4 * v * (1 - v), q.y + way.x * side]
            }
        }
        k.puffs(c.x, c.y, Fx.seg(t, 0.34, 0.5), 0.24)
        k.waters(c.x, c.y, t, from: 0.33, length: 0.17, radius: 0.34, color: SilverLook.tint)
    }

    private static let echo = EffectClip(length: 0.3, lands: 0.24) { k, stage, cue, t in
        guard let to = cue.to, let i = stage.mover(cue) else { return }
        let c = stage.xz(to)
        for j in jumped(stage, i, c) { stage.pieces[j].scaleY = 1 - 0.35 * Fx.bell(Fx.clamp(t / 0.24)) }
        stage.go(i, to: c, t / 0.24, height: 0.16, ease: { $0 })
        bands(&k, stage)
        k.puffs(c.x, c.y, Fx.seg(t, 0.22, 0.3), 0.18)
    }

    static let card = CardEffects(
        id: id, owned: EffectOwnedLook { k, stage, _ in bands(&k, stage) }, clips: [.pick: pick, .use: use, .echo: echo],
        demo: EffectDemo(
            // The page's board without the pawn on d6: the board itself knocks a captured piece away.
            fen: "r4rk1/ppq2ppp/2p2n2/8/3P4/2N2N2/PPP2PPP/R2R2K1 w - - 0 1",
            stills: [(.pick, 0.24), (.pick, 0.56), (.owned, 0), (.use, 0.25)],
            cue: { moment in
                moment == .pick || moment == .owned ? EffectCue(id, moment, owner: .white)
                    : EffectCue(id, moment, owner: .white, step: 0, from: .named("d1"), to: .named("d6"), otherAt: .named("d6"))
            }))
}
