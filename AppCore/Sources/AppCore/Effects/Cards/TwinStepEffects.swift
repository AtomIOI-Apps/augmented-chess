import ChessCore

/// Twin Step: a ribbon joins two pawns; the first pulls the second along.
///
/// The page shows both steps in one picture. The match plays them one after the other, so each step is its own
/// clip: the first ends with the ribbon tight, the second starts there. `cue.squares.first` is the square where
/// the other pawn stands; without it the ribbon hangs on the pawn's own start square.
enum TwinStepEffects {
    static let id: AugmentID = "twinStep"
    /// Page time at which the second step starts.
    private static let second: Float = 0.14

    private static func dots(_ k: inout EffectCanvas, _ stage: EffectStage, _ grown: (EffectPiece) -> Float = { _ in 1 }) {
        for p in stage.own(.pawn) {
            for side: Float in [-1, 1] {
                k.inlay(.dot, FxLook.silver, p.x + side * 0.013, p.z + 0.037 * stage.near, 0.0080 * Fx.back(grown(p)), y: 0.0006 + p.y)
            }
        }
    }

    private static func isSecond(_ cue: EffectCue) -> Bool { cue.progress?.value == 2 }

    private static let pick = EffectClip(length: 0.8) { k, stage, _, t in
        let near = stage.near, u = Fx.out(Fx.seg(t, 0.02, 0.46)), tail = Fx.io(Fx.seg(t, 0.40, 0.74))
        let row = stage.xz(stage.owner == .white ? .named("e2") : .named("e7")).y
        func way(_ v: Float) -> SIMD3<Float> {
            let wave = (1 + Fx.sine(v * 17 - t * 15)) * Fx.bell(0.12 + v * 0.8), sway = 0.035 * Fx.sine(v * 12 - t * 11)
            return [Fx.lerp(-0.47, 0.47, v), 0.035 + 0.055 * (1 - 0.8 * tail) * wave, row + near * (sway - 0.035)]
        }
        k.ribbon(SilverLook.satin(), from: tail, to: u, steps: 44, up: SilverLook.waving, width: { 0.034 * min(1, ($0 - tail) * 12 + 0.1) }, path: way)
        k.ribbon(SilverLook.shine(0.5, add: 0.3), from: tail, to: u, steps: 24, up: SilverLook.waving, width: { _ in 0.055 }) { way($0) + [0, 0.003, 0] }
        // The page lets the last pawns finish at 0.86 s; here everything stands when the clip ends.
        dots(&k, stage) { Fx.seg(t, 0.38 + 0.3 * $0.order, min(0.8, 0.56 + 0.3 * $0.order)) }
        for i in stage.ownIndices(.pawn) {
            let p = stage.pieces[i], v = Fx.seg(t, 0.34 + 0.3 * p.order, min(0.8, 0.56 + 0.3 * p.order))
            stage.pieces[i].y = 0.016 * Fx.bell(v)
            k.glint(p.x, 0.02, p.z + 0.04 * near, v, 0.09)
        }
    }

    private static let use = EffectClip(length: 0.5, lands: 0.24) { k, stage, cue, t in
        guard let to = cue.to, let i = stage.mover(cue) else { return }
        let c = stage.xz(to), near = stage.near, late = isSecond(cue), page = late ? t + second : t
        let start = SIMD2<Float>(stage.pieces[i].x0, stage.pieces[i].z0), partner = cue.squares.first.map { stage.xz($0) }
        if late {
            stage.go(i, to: c, Fx.seg(page, 0.16, 0.38), height: 0.04, ease: Fx.out)
            stage.pieces[i].rx = 0.35 * near * Fx.bell(Fx.seg(t, 0, 0.22))
        } else {
            stage.go(i, to: c, Fx.seg(page, 0.04, 0.24), height: 0.035)
            stage.pieces[i].rx = -0.2 * near * Fx.bell(Fx.seg(t, 0.04, 0.24))
        }
        let p = stage.pieces[i], other = partner ?? start
        // The first clip hands its ribbon over to the second.
        let fade = late ? 1 - Fx.seg(page, 0.38, 0.5) : partner == nil ? 1 - Fx.seg(t, 0.24, 0.34) : t < 0.34 ? 1 : 0
        if fade > 0 {
            let slack = (1 - Fx.seg(page, 0.02, 0.12)) * 0.06
            let a: SIMD3<Float> = late ? [other.x, 0, other.y] : p.at, b: SIMD3<Float> = late ? p.at : [other.x, 0, other.y]
            func tie(_ v: Float) -> SIMD3<Float> { a + (b - a) * v + [0, 0.045 + slack * Fx.bell(v), 0] }
            k.ribbon(SilverLook.satin(fade), from: 0, to: 1, steps: 12, up: SilverLook.waving, width: { _ in 0.030 }, path: tie)
            let glow = 0.07 * Fx.bell(Fx.seg(page, 0.08, 0.36))
            k.ribbon(SilverLook.shine(0.8 * fade), from: 0, to: 1, steps: 8, width: { _ in glow }, path: tie)
        }
        k.puffs(p.x, p.z, late ? Fx.seg(page, 0.36, 0.5) : Fx.seg(t, 0.23, 0.45), 0.17)
        k.ribbon(SilverLook.shine(0.55 * (1 - Fx.seg(page, 0.3, 0.5))), from: 0, to: 1, steps: 6, up: SilverLook.lying, width: { _ in 0.05 }) { v in
            [Fx.lerp(start.x, p.x, v), 0.004, Fx.lerp(start.y, p.z, v)]
        }
    }

    private static let echo = EffectClip(length: 0.3, lands: 0.18) { k, stage, cue, t in
        guard let to = cue.to, let i = stage.mover(cue) else { return }
        let start = SIMD2<Float>(stage.pieces[i].x0, stage.pieces[i].z0), partner = cue.squares.first.map { stage.xz($0) } ?? start
        stage.go(i, to: stage.xz(to), t / 0.18, height: 0.03)
        let p = stage.pieces[i], fade = 1 - Fx.seg(t, 0.22, 0.3)
        k.ribbon(SilverLook.satin(fade), from: 0, to: 1, steps: 8, up: SilverLook.waving, width: { _ in 0.026 }) { v in
            [Fx.lerp(p.x, partner.x, v), 0.045 + p.y * (1 - v), Fx.lerp(p.z, partner.y, v)]
        }
    }

    /// The two steps of the demo board. `secondStep` shows the other half of the page's picture.
    static func step(_ number: Int, _ moment: EffectMoment = .use) -> EffectCue {
        let names = number == 2 ? ("d2", "d4", "e4") : ("e2", "e4", "d2")
        return EffectCue(id, moment, owner: .white, step: number - 1, from: .named(names.0), to: .named(names.1),
                         squares: [.named(names.2)], progress: HUDProgress(value: number, goal: 2))
    }

    static let card = CardEffects(
        id: id, owned: EffectOwnedLook { k, stage, _ in if stage.isUnused(id) { dots(&k, stage) } },
        clips: [.pick: pick, .use: use, .echo: echo, .extra("second"): use],
        demo: EffectDemo(
            fen: "r1bqk2r/ppp1bppp/2n1pn2/3p4/8/2N2NP1/PPPPPP1P/R1BQKB1R w KQkq - 0 1",
            stills: [(.pick, 0.24), (.pick, 0.56), (.owned, 0), (.use, 0.14), (.extra("second"), 0.12)],
            cue: { moment in
                switch moment {
                case .pick, .owned: EffectCue(id, moment, owner: .white)
                case .extra: step(2, moment)
                default: step(1, moment)
                }
            },
            facts: { moment, facts in facts.usesLeft[.white] = [id: moment == .pick || moment == .owned ? 1 : 0] }))
}
