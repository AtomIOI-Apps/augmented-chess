import ChessCore

/// Double Time: a sundial over the whole board. On the double turn petals stop in mid-air, the shadow runs
/// backwards, and an after-image of the first move stays until the second one.
///
/// The parts of one double turn:
/// - your own first move is a preview: `use` without a step number plays over the board's slide, and the
///   lasting look keeps the after-image for as long as the snapshot has that preview;
/// - your second move after a preview is `second`;
/// - both moves at once (the other side, the bot) are `use` for the first and `turn` for the second.
enum DoubleTimeEffects {
    static let id: AugmentID = "doubleTime"
    /// Page time at which `turn` begins: the first piece has landed (0.17) and settled (0.09), and the frames in between.
    static let turnStart: Float = 0.28

    private static func home(_ stage: EffectStage) -> SIMD3<Float> {
        // On the owner's right, unless coins, seeds or the glass flower lie there.
        let taken = stage.facts.cards[stage.owner]?.isDisjoint(with: ["bountyHunter", "necromancersToll", "sixfoldCheck"]) == false
        return SIMD3(taken ? -0.30 : 0.30, 0, 0.511) * stage.near + [0, 0.001, 0]
    }

    private static func marks(_ stage: EffectStage) -> Int {
        guard let count = stage.facts.counters[stage.owner]?[id], count.goal > 0 else { return 0 }
        return min(5, count.value * 5 / count.goal)
    }

    private static let shadow = SIMD3<Float>(0.05, 0.03, 0.16)

    /// The dial over the board and the long shadow of its hand.
    private static func dial(_ k: inout EffectCanvas, _ color: SIMD3<Float>, _ alpha: Float, add: Float, size: Float, turn: Float, shade: Float, at a: Float) {
        k.flat(.picture(.dial, color, alpha, add: add), 0, 0, size, turn: turn, y: 0.0014)
        k.add(.gnomon, .picture(.streak, shadow, shade), 0, 0.0019, 0, size: [3.4, 1, 0.56], ry: a)
    }

    /// The after-image on the square the first move came from, and the rainbow to where it went.
    private static func afterImage(_ k: inout EffectCanvas, _ stage: EffectStage, _ step: EffectFirstStep, _ alpha: Float, reach: Float = 1) {
        guard alpha > 0 else { return }
        let a = stage.xz(step.from), b = stage.xz(step.to), dim = k.dim(a.x, a.y)
        k.figure(imageFigure(step, a, 0.95 * alpha * max(dim, 0.55)))
        k.flat(FxLook.rain(.rainbow, 0.8 * alpha * dim, add: 0.4), a.x, a.y, 0.19, y: 0.0016)
        // Move markers must stay readable under the band.
        band(&k, a, b, 0.85 * alpha * (k.markers.isEmpty ? 1 : 0.4), reach: reach)
    }
    private static func imageFigure(_ step: EffectFirstStep, _ at: SIMD2<Float>, _ alpha: Float) -> EffectFigure {
        var figure = EffectFigure(step.kind, step.owner, at: [at.x, 0, at.y], glass: .glass([0.9, 0.94, 1], rim: 1.5))
        figure.alpha = alpha
        return figure
    }
    private static func band(_ k: inout EffectCanvas, _ a: SIMD2<Float>, _ b: SIMD2<Float>, _ alpha: Float, reach: Float = 1) {
        k.ribbon(FxLook.rain(.spectrum, alpha, add: 0.3), from: 0, to: reach, steps: 14, width: { _ in 0.05 }, path: { v in
            [Fx.lerp(a.x, b.x, v), 0.05 + 0.30 * v * (1 - v), Fx.lerp(a.y, b.y, v)]
        })
    }

    /// Petals that fall, stop and drift back up; `w` is their time.
    private static func petals(_ k: inout EffectCanvas, _ w: Float, _ alpha: Float) {
        let look = EffectStyle.solid([1, 0.93, 0.97], alpha, rough: 0.7, emissive: [0.20, 0.16, 0.20], flying: true)
        for i in 0..<38 {
            let n = Float(i), f = (Fx.rnd(i, 1) + w * (0.7 + 0.5 * Fx.rnd(i, 2))).truncatingRemainder(dividingBy: 1)
            let x = Fx.rnd(i, 3) - 0.5 + 0.10 * Fx.sine(w * 7 + n), z = Fx.rnd(i, 4) - 0.5 + 0.12 * f
            k.add(.petal, look, x, 0.42 * (1 - f) + 0.02, z, 0.034 * Fx.bell(f * 0.9 + 0.05), rx: w * 9 + n, ry: n + w * 6, rz: w * 7 + n * 2)
        }
    }

    /// Moves the piece, and a castling Rook along with the King.
    private static func hop(_ stage: inout EffectStage, _ cue: EffectCue, _ u: Float, height: Float) {
        guard let from = cue.from, let to = cue.to, let i = stage.mover(cue) else { return }
        // From the square, not from where it stood: the frozen board still has it before the first move.
        func go(_ i: Int, _ from: Square, _ to: Square) {
            let a = stage.xz(from), b = stage.xz(to), v = Fx.io(Fx.clamp(u))
            stage.go(i, to: b, u, height: height)
            (stage.pieces[i].x, stage.pieces[i].z) = (Fx.lerp(a.x, b.x, v), Fx.lerp(a.y, b.y, v))
        }
        if cue.squares.count == 2, let rook = stage.index(at: cue.squares[0]) { go(rook, cue.squares[0], cue.squares[1]) }
        go(i, from, to)
    }

    static let card = CardEffects(
        id: id,
        owned: EffectOwnedLook { k, stage, _ in
            let step = stage.facts.firstStep.flatMap { $0.owner == stage.owner ? $0 : nil }
            k.sundial(home(stage), 0.030, lit: step == nil ? marks(stage) : 5)
            if let step { afterImage(&k, stage, step, 1) }
        },
        clips: [.pick: pick, .use: use, .echo: echo, .extra("turn"): turn, .extra("turnEcho"): turnEcho, .extra("second"): second],
        still: { k, stage, cue, alpha in
            if cue.step != nil, let first = cue.first { afterImage(&k, stage, first, alpha) }
        },
        demo: EffectDemo(
            fen: fen,
            stills: [(.pick, 0.3), (.pick, 0.8), (.pick, 1.3), (.owned, 0), (.use, 0.12), (.use, 0.36), (.use, 0.55), (.extra("turn"), 0.36), (.extra("second"), 0.12), (.echo, 0.12)],
            cue: { moment in
                guard moment != .pick else { return EffectCue(id, moment, owner: .white) }
                let isFirst = moment == .use || moment == .echo
                var cue = EffectCue(id, moment, owner: .white, step: isFirst ? 0 : 1, piece: knight, from: .named(isFirst ? "f3" : "g5"), to: .named(isFirst ? "g5" : "e6"))
                cue.first = EffectFirstStep(owner: .white, kind: .knight, from: .named("f3"), to: .named("g5"))
                return cue
            },
            facts: { _, facts in facts.counters[.white] = [id: HUDProgress(value: 3, goal: 5)] }))

    private static let fen = "r2q1rk1/ppp2ppp/2npb3/2b1p3/2B1P3/3P1N2/PPP2PPP/R1BQ1RK1 w - - 0 1"
    private static let knight = (try? Position(fen: fen))?[.named("f3")]?.id

    private static let pick = EffectClip(length: 1.6) { k, stage, _, t in
        k.duskFall(t, 1.6, push: 0, fadeIn: 0.25, fadeOut: 0.35)
        let u = Fx.io(Fx.seg(t, 0.16, 1.24)), a = 2 * Fx.tau * u, f = Fx.win(t, 0.08, 1.38, 0.22, 0.2), grown = Fx.out(Fx.seg(t, 0.06, 0.32))
        let settled = Fx.io(Fx.seg(t, 1.12, 1.45)), at = home(stage)
        k.sun = a
        k.flat(FxLook.rain(.rainbow, 0.6 * f), 0, 0, 1.28, y: 0.0013)
        dial(&k, [1, 0.93, 0.74], 0.95 * f, add: 0.35, size: 1.02 * Fx.back(Fx.seg(t, 0.04, 0.36)), turn: 0, shade: 0.72 * f, at: -a)
        k.add(.gem, .glass([0.88, 0.92, 1], 0.95 * (1 - settled), rim: 1.3), 0, 0.16 * grown, 0, size: [0.030, 0.17 * grown, 0.030], ry: t * 2)
        let tail = EffectStyle.picture(.glow, .one, 0.75, add: 0.6, wheel: .zero)
        for j in 0..<9 {
            let b = a - Float(j) * 0.13 * min(1, u * 9) * (1 - Fx.seg(u, 0.93, 1))
            k.sprite(tail, 0.52 * Fx.sine(b), 0.03, -0.52 * Fx.cosine(b), 0.17 * f * Fx.power(1 - Float(j) / 9, 0.8))
        }
        for i in 0..<12 {
            let q = Float(i) / 12 * Fx.tau, near = Fx.power(max(0, Fx.cosine(q - a)), 14)
            k.sprite(FxLook.rain(.star, 0.95, add: 0.6), 0.43 * Fx.sine(q), 0.02, -0.43 * Fx.cosine(q), 0.15 * near * f)
        }
        k.sundial(at, 0.030 * Fx.back(settled), lit: 0)
        k.twinkle(at.x, 0.03, at.z, Fx.seg(t, 1.34, 1.6), 0.2)
        k.light([1, 0.9, 0.7], 0.07 * f, 0.416 * Fx.sine(a), 0.25, -0.416 * Fx.cosine(a))
    }

    // `use` and `echo` last a little longer than on the page, with only the dial left, so that they
    // always outlast the second move that runs beside them.

    private static let use = EffectClip(length: 0.9, lands: 0.17) { k, stage, cue, t in
        let isPreview = cue.step == nil, back = Fx.io(Fx.seg(t, 0.20, 0.58)), stop = Fx.bell(Fx.seg(t, 0.12, 0.70))
        k.dusk = 0.85 * Fx.io(Fx.win(t, 0.04, 0.8, 0.16, 0.2))
        k.sun = -Fx.tau * back
        petals(&k, 0.60 + 0.5 * min(t, 0.16) - 0.34 * back + 0.11 * Fx.seg(t, 0.58, 0.8), Fx.win(t, 0, 0.8, 0.08, 0.14))
        dial(&k, [0.90, 0.86, 1], 0.8 * stop, add: 0.4, size: 1.02, turn: Fx.tau * back, shade: 0.7 * stop, at: Fx.tau * back)
        if !isPreview { hop(&stage, cue, t / 0.17, height: 0.08) }
        if let first = cue.first {
            afterImage(&k, stage, first, Fx.seg(t, 0.06, 0.16) * (isPreview ? 1 : 1 - Fx.seg(t, 0.70, 0.8)), reach: Fx.seg(t, 0.04, 0.17))
        }
        k.sundial(home(stage), 0.030, lit: 5, turn: -Fx.tau * back)
    }

    private static let echo = EffectClip(length: 0.45, lands: 0.15) { k, stage, cue, t in
        let isPreview = cue.step == nil
        if !isPreview { hop(&stage, cue, t / 0.15, height: 0.06) }
        if let first = cue.first {
            if isPreview {
                afterImage(&k, stage, first, Fx.seg(t, 0.04, 0.15), reach: Fx.seg(t, 0.04, 0.15))
            } else if t > 0.04 {
                k.figure(imageFigure(first, stage.xz(first.from), 0.9 * (1 - Fx.seg(t, 0.2, 0.35))))
            }
        }
        k.sundial(home(stage), 0.030, lit: isPreview ? 5 : 0)
    }

    /// The second move, from the page's `t` = 0.56 on.
    private static func goOn(_ k: inout EffectCanvas, _ stage: inout EffectStage, _ cue: EffectCue, _ t: Float) {
        guard let from = cue.from, let to = cue.to else { return }
        hop(&stage, cue, Fx.seg(t, 0.56, 0.72), height: 0.10)
        let a = stage.xz(from), b = stage.xz(to), now = Fx.mix([a.x, 0, a.y], [b.x, 0, b.y], Fx.io(Fx.seg(t, 0.56, 0.72))), done = Fx.seg(t, 0.68, 0.8)
        if t > 0.56 { band(&k, a, [now.x, now.z], 0.9 * (1 - Fx.seg(t, 0.72, 0.8))) }
        k.twinkle(b.x, 0.12, b.y, done, 0.3)
        k.rainbowRing(b.x, b.y, done, 0.4)
    }

    private static let turn = EffectClip(length: 0.80 - turnStart, lands: 0.72 - turnStart) { k, stage, cue, t in goOn(&k, &stage, cue, t + turnStart) }

    private static let turnEcho = EffectClip(length: 0.17, lands: 0.14) { _, stage, cue, t in hop(&stage, cue, t / 0.14, height: 0.06) }

    private static let second = EffectClip(length: 0.24, lands: 0.16) { k, stage, cue, seconds in
        let t = seconds + 0.56
        goOn(&k, &stage, cue, t)
        if let first = cue.first { afterImage(&k, stage, first, 1 - Fx.seg(t, 0.70, 0.8)) }
        k.sundial(home(stage), 0.030, lit: 5)
    }
}
