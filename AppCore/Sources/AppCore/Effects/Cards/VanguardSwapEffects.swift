import ChessCore

/// Vanguard Swap: a small sundial in the frame shows when the card is ready. The two squares lift out as
/// one golden turntable, turn half a circle and set both pieces down.
///
/// The board has both pieces on their new squares before the clip starts; the clip only shows the way there.
enum VanguardSwapEffects {
    static let id: AugmentID = "vanguardSwap"
    /// Gold that is bright by itself. The page's metal mirrors a picture of a garden; the board has only
    /// its three lamps, and a flat metal top mirrors none of them.
    private static let gilt = EffectStyle.solid([1, 0.82, 0.36], metal: 0.15, rough: 0.35, emissive: [0.55, 0.48, 0.14])
    private static let face = EffectStyle.solid([0.30, 0.36, 0.31], rough: 0.5, castsShadow: false)
    private static let off = EffectStyle.solid([0.45, 0.40, 0.32], rough: 0.6)
    private static let dots = 4

    /// A dial with `lit` of its four dots alight.
    private static func dial(_ k: inout EffectCanvas, _ x: Float, _ y: Float, _ z: Float, _ s: Float, _ lit: Int, spin: Float = 0, lean: Float = 0, hot: Float = 0) {
        guard s > 1e-4 else { return }
        let sl = Fx.sine(lean), cs = Fx.cosine(lean)
        k.add(.disc, gilt, x, y, z, size: [s, s * 0.16, s], rx: lean, ry: spin)
        k.add(.disc, face, x, y + s * 0.10 * cs, z + s * 0.10 * sl, size: [s * 0.82, s * 0.05, s * 0.82], rx: lean, ry: spin)
        let on = EffectStyle.gold(emissive: [0.6 + 0.4 * hot, 0.42 + 0.4 * hot, 0.10 + 0.3 * hot])
        for i in 0..<dots {
            let a = spin - Float(i) * Fx.tau / 4, q = s * 0.56, h = s * 0.17
            k.add(.gem, i < lit ? on : off, x + q * Fx.sine(a), y + h * cs + q * Fx.cosine(a) * sl, z + h * sl - q * Fx.cosine(a) * cs,
                  size: [s * 0.20, s * 0.13, s * 0.20], rx: lean)
        }
        k.add(.box, gilt, x, y + s * 0.2 * cs, z + s * 0.2 * sl, size: [s * 0.07, s * 0.26, s * 0.50], rx: lean, ry: 0.6)
    }

    /// The dial's place on the owner's right hand; at the corner when seeds, coins or the glass flower lie on the page's place.
    private static func home(_ stage: EffectStage) -> SIMD2<Float> {
        let cards = stage.facts.cards[stage.owner] ?? []
        let taken = !cards.isDisjoint(with: [BountyHunterEffects.id, NecromancersTollEffects.id, SixfoldEffects.id])
        return SIMD2(taken ? 0.455 : 0.36, 0.511) * stage.near
    }
    private static func small(_ k: inout EffectCanvas, _ stage: EffectStage, _ lit: Int, spin: Float = 0) {
        let at = home(stage)
        dial(&k, at.x, 0.001, at.y, 0.027, lit, spin: spin)
    }
    /// The gleam around a dial that is ready, to be told apart at a glance on a small screen.
    private static func gleam(_ k: inout EffectCanvas, _ stage: EffectStage, _ alpha: Float) {
        let at = home(stage)
        k.halo(FxLook.sun, 0.9 * alpha, at.x, 0.012, at.y, 0.125, add: 0.35)
    }
    /// All four dots: ready. Each turn still to wait takes one away.
    private static func ready(_ stage: EffectStage) -> Int { max(0, dots - (stage.facts.cooldowns[stage.owner]?[id] ?? 0)) }

    static let card = CardEffects(
        id: id,
        owned: EffectOwnedLook { k, stage, _ in
            small(&k, stage, ready(stage))
            if ready(stage) == dots { gleam(&k, stage, 1) }
        },
        clips: [.pick: pick, .use: use, .echo: echo],
        before: { facts, cue in facts.cooldowns[cue.owner, default: [:]][id] = 0 },
        demo: EffectDemo(
            // The page's board after the swap: the Bishop on d3, the Pawn of the pair on e3.
            fen: "r2q1rk1/ppp2ppp/2np1n2/2b1p3/4P3/2NBPN2/PPP2PPP/R2QR1K1 w - - 0 1",
            stills: [(.pick, 0.2), (.pick, 0.5), (.pick, 0.85), (.pick, 1.1), (.owned, 0), (.use, 0.1), (.use, 0.35), (.use, 0.65), (.echo, 0.15)],
            cue: { moment in
                moment == .pick || moment == .owned ? EffectCue(id, moment, owner: .white)
                    : EffectCue(id, moment, owner: .white, from: .named("d3"), to: .named("e3"))
            },
            facts: { moment, facts in
                facts.cooldowns[.white] = [id: moment == .owned ? 1 : moment == .pick ? 0 : 4]
            }))

    private static let pick = EffectClip(length: 1.1) { k, stage, _, t in
        k.glowWarm(t, 1.1, 0.85, push: 0)
        let near = stage.near, end = home(stage), u = Fx.back(Fx.seg(t, 0.02, 0.32)), d = Fx.io(Fx.seg(t, 0.66, 0.96))
        let x = Fx.lerp(0, end.x, d), y = Fx.lerp(0.22, 0.001, d) + 0.05 * Fx.bell(d), z = Fx.lerp(0.02 * near, end.y, d)
        dial(&k, x, y, z, Fx.lerp(0.17 * u, 0.027, d), t < 0.95 ? Int(Fx.seg(t, 0.24, 0.64) * 4.99) : ready(stage),
             spin: (1 - Fx.seg(t, 0, 0.7)) * -5 + d * Fx.tau, lean: 0.45 * (1 - d), hot: Fx.bell(Fx.seg(t, 0.3, 0.9)))
        let g = Fx.win(t, 0.05, 0.85, 0.2, 0.25)
        k.sprite(.picture(.fan, FxLook.sun, 0.75 * g, add: 0.5), x, y - 0.03, z, 0.62 * (1 - 0.7 * d), roll: t * 0.7)
        k.halo(FxLook.sun, 0.5 * g, x, y, z, 0.55 * (1 - 0.7 * d), add: 0.4)
        k.burst(FxLook.motes(FxLook.sun, add: 0.4), 24, 0, 0.2, 0.02 * near, Fx.seg(t, 0.16, 0.7), radius: 0.32, up: 0.1, fall: 0.12, size: 0.028)
        k.spark([end.x, 0.02, end.y - 0.006 * near], Fx.seg(t, 0.92, 1.1), 0.16)
        if t > 0.96, ready(stage) == dots { gleam(&k, stage, Fx.seg(t, 0.96, 1.1)) }
    }

    /// The pair: where the pieces stand now, seen from their middle.
    private struct Pair {
        let middle: SIMD2<Float>
        /// How far the table is turned at rest: 0 for two squares side by side, a quarter for one above the other.
        let base: Float
        /// Square, half way from the middle, and the piece that came from this square.
        let sides: [(square: Square, off: SIMD2<Float>, piece: Int?)]

        init?(_ stage: EffectStage, _ cue: EffectCue) {
            guard let from = cue.from, let to = cue.to else { return nil }
            let a = stage.xz(from), b = stage.xz(to), m = (a + b) / 2
            middle = m
            base = abs(a.x - b.x) > 0.01 ? 0 : .pi / 2
            // The board has already changed them over, so the piece from here stands on the other square.
            sides = [(square: from, off: a - m, piece: stage.index(at: to)), (square: to, off: b - m, piece: stage.index(at: from))]
        }
        func turned(_ off: SIMD2<Float>, _ angle: Float) -> SIMD2<Float> {
            let c = Fx.cosine(angle), s = Fx.sine(angle)
            return middle + SIMD2(off.x * c - off.y * s, off.x * s + off.y * c)
        }
    }

    private static let use = EffectClip(length: 0.8) { k, stage, cue, t in
        guard let pair = Pair(stage, cue) else { return }
        let u = Fx.io(Fx.seg(t, 0.14, 0.60)), h = 0.085 * Fx.io(Fx.seg(t, 0.02, 0.20)) * (1 - Fx.inn(Fx.seg(t, 0.56, 0.72)))
        let m = pair.middle, angle = Float.pi * u, land = Fx.seg(t, 0.70, 0.8)
        k.warm = 0.7 * Fx.io(Fx.win(t, 0, 0.8, 0.15, 0.25))
        small(&k, stage, t < 0.1 ? dots : ready(stage), spin: u * Fx.tau)
        if t > 0.02, t < 0.72 {
            for side in pair.sides { k.pit(&stage, side.square, depth: 0.05) }
            let size: SIMD3<Float> = [Fx.square * 0.985, 0.012, Fx.square * 0.985]
            for side in pair.sides {
                // Each stone takes on the colour of the square it will close.
                var stone = stage.stone(side.square)
                let other = pair.sides.first { $0.square != side.square }.map { stage.stone($0.square).color } ?? stone.color
                stone.color = Fx.mix(stone.color, other, u)
                let at = pair.turned(side.off, angle)
                k.add(.box, stone, at.x, h - 0.006, at.y, size: size, ry: -angle)
            }
            k.add(.box, gilt, m.x, h - 0.016, m.y, size: [Fx.square * 2.04, 0.010, Fx.square * 1.04], ry: -angle - pair.base)
            k.halo(FxLook.sun, 0.7 * Fx.bell(Fx.seg(t, 0.02, 0.72)), m.x, 0, m.y, 0.46, add: 0.5)
        }
        for side in pair.sides {
            guard let i = side.piece else { continue }
            let at = pair.turned(side.off, angle)
            (stage.pieces[i].x, stage.pieces[i].z, stage.pieces[i].y) = (at.x, at.y, h)
            // Pieces that look somewhere keep looking there, and so does the Rook with its five battlements;
            // for the others the half turn cannot be seen.
            if u < 1, ![.knight, .bishop, .rook].contains(stage.pieces[i].kind) { stage.pieces[i].ry = -angle }
            stage.pieces[i].squash(land, 0.07)
        }
        let turn = angle + pair.base
        for i in 0..<30 {
            let start = 0.12 + Float(i) * 0.013, v = Fx.seg(t, start, start + 0.24), q = turn + Float(i % 2) * .pi - 0.5 * v, r = 0.13 + 0.07 * v
            k.sprite(FxLook.motes(FxLook.sun, add: 0.4), m.x + r * Fx.cosine(q), h - 0.06 * v, m.y + r * Fx.sine(q), 0.026 * Fx.bell(v))
        }
        for half: Float in [0, .pi] {
            k.ribbon(FxLook.sunny(0.95 * Fx.bell(Fx.seg(t, 0.12, 0.66))), from: 0, to: 1, steps: 16, up: [0, 1, 0.01], width: { 0.034 * (1 - $0) }, path: { v in
                [m.x + 0.150 * Fx.cosine(turn + half - 1.5 * v), h, m.y + 0.150 * Fx.sine(turn + half - 1.5 * v)]
            })
        }
        k.puffs(m.x, m.y, Fx.seg(t, 0.68, 0.8), 0.3)
    }

    private static let echo = EffectClip(length: 0.35) { k, stage, cue, t in
        guard let pair = Pair(stage, cue) else { return }
        let u = Fx.io(Fx.seg(t, 0, 0.28)), m = pair.middle
        for side in pair.sides {
            guard let i = side.piece else { continue }
            let at = pair.turned(side.off, .pi * u)
            (stage.pieces[i].x, stage.pieces[i].z, stage.pieces[i].y) = (at.x, at.y, 0.03 * Fx.bell(t / 0.28))
        }
        k.flat(.picture(.ripple, FxLook.sun, 0.9 * Fx.bell(t / 0.35), add: 0.3), m.x, m.y, 0.34, y: 0.0016)
        small(&k, stage, ready(stage))
    }
}
