import ChessCore

/// Shattered Board: a crack runs once around the board and bursts open. Four squares crack one turn
/// early, then they fall into the deep with all that stands on them; a King leaps off first.
/// The holes and the lit cracks last for the match.
enum ShatteredBoardEffects {
    static let id: AugmentID = "shatteredBoard"
    private static let pale: SIMD3<Float> = [0.80, 0.74, 0.62]
    private static let rubble = EffectStyle.solid(pale, rough: 0.9, flying: true)
    /// When the squares let go.
    private static let gives: Float = 0.30
    private static let demoSquares: [Square] = [.named("b1"), .named("g1"), .named("b8"), .named("g8")]

    static let card = CardEffects(
        id: id,
        owned: EffectOwnedLook { k, stage, _ in lasting(&k, stage) },
        clips: [.pick: pick, .use: use, .echo: echo, .extra("warning"): warning],
        still: { k, stage, cue, u in
            // The new cracks, or the edges of the new holes, light up once.
            guard cue.moment != .pick else { return k.add(.rim, .crack(u, glow: 1.2), 0, 0.0016, 0, 1) }
            for square in cue.squares {
                let c = stage.xz(square)
                k.flat(.picture(.glow, [0.62, 0.42, 1], 0.7 * u), c.x, c.y, 0.20, y: 0.0010)
            }
        },
        before: { facts, cue in
            // Until the clip starts, the squares are still there and still whole.
            facts.holes.subtract(cue.squares)
            if cue.moment == .extra("warning") { facts.cracked.subtract(cue.squares) } else { facts.cracked.formUnion(cue.squares) }
            for fall in cue.falls {
                guard let piece = fall.piece else { continue }
                if let glass = fall.glass { facts.glass[piece] = glass }
                if fall.shielded { facts.shields.insert(piece) }
            }
        },
        demo: EffectDemo(
            fen: "rn1q1rk1/ppp2p1p/3p1np1/4p3/4P3/3P1NP1/PPP2P1P/RN1Q1RK1 w - - 0 1",
            stills: [(.pick, 0.6), (.pick, 1.1), (.owned, 0), (.extra("warning"), 0.3), (.extra("cracks"), 0),
                     (.use, 0.2), (.use, 0.5), (.use, 0.8), (.echo, 0.2), (.extra("after"), 0)],
            cue: { moment in
                var cue = EffectCue(id, moment, owner: .white, squares: [.pick, .owned].contains(moment) ? [] : demoSquares)
                if [.use, .echo, .extra("after")].contains(moment) {
                    cue.falls = [EffectFall(.knight, .white, from: .named("b1")), EffectFall(.king, .white, from: .named("g1"), to: .named("g2")),
                                 EffectFall(.knight, .black, from: .named("b8")), EffectFall(.king, .black, from: .named("g8"), to: .named("g7"))]
                }
                return cue
            },
            facts: { moment, facts in
                if moment == .extra("cracks") { facts.cracked = Set(demoSquares) }
                if moment == .extra("after") { facts.holes = Set(demoSquares) }
            }))

    // MARK: Lasting looks

    private static func sorted(_ squares: Set<Square>) -> [Square] { squares.sorted { $0.index < $1.index } }

    /// The crack around the board, the holes, and the squares that fall next. With two such cards one draws for both.
    private static func lasting(_ k: inout EffectCanvas, _ stage: EffectStage, glow: Float = 0.3, _ alpha: Float = 0.55, besides squares: [Square] = []) {
        guard stage.owner == .white || stage.facts.cards[.white]?.contains(id) != true else { return }
        for square in sorted(stage.facts.holes.subtracting(squares)) { k.hole(stage, square) }
        k.add(.rim, .crack(alpha, glow: glow), 0, 0.0012, 0, 1)
        for square in sorted(stage.facts.cracked.subtracting(squares)) { k.cracks(stage, square) }
    }

    /// The looks of other cards: what falls takes them along, and the clip draws its own squares itself.
    static func disguise(_ stage: inout EffectStage, _ cue: EffectCue, at t: Float) {
        if cue.moment != .pick, t >= 0 {
            stage.facts.holes.subtract(cue.squares)
            stage.facts.cracked.subtract(cue.squares)
        }
        guard t >= (cue.moment == .echo ? 0 : gives) else { return }
        for fall in cue.falls where fall.to == nil { stage.pieces.removeAll { $0.id == fall.piece } }
    }

    // MARK: Clips

    private static func step(_ x: Float) -> Float { (Fx.clamp(x) * 20).rounded() / 20 }

    private static let edge: [Square] = Square.all.filter { [0, 7].contains($0.file) || [0, 7].contains($0.rank) }

    private static let pick = EffectClip(length: 1.7) { k, stage, _, t in
        let g = Fx.power(Fx.seg(t, 0.12, 0.98), 0.85), boom = Fx.seg(t, 0.98, 1.55)
        k.duskFall(t, 1.7, fadeIn: 0.22, fadeOut: 0.4)
        k.shake = Fx.win(t, 0.10, 1.5, 0.1, 0.5) * (t < 0.98 ? 0.5 : 1.1) * (1 - boom * 0.7)
        k.add(.rim, .crack(grow: g + 0.002, glow: 1.2), 0, 0.0016, 0, 1)

        let head = EffectCanvas.rim(g)
        if g > 0, g < 1 {
            for j in 0..<14 {
                let b = g - Float(j) * 0.010
                guard b > 0 else { continue }
                let p = EffectCanvas.rim(b)
                k.sprite(FxLook.rain(.glow, 0.8, add: 0.7), p.x, 0.02, p.y, 0.19 * Fx.power(1 - Float(j) / 14, 0.8))
            }
            k.sprite(FxLook.rain(.star, 1, add: 0.7), head.x, 0.05, head.y, 0.30, roll: t * 9)
            k.light([0.85, 0.85, 1], 0.10, head.x, 0.16, head.y)
        }
        for i in 0..<60 {
            let b = Float(i) / 60, start = 0.12 + 0.86 * Fx.power(b, 1 / 0.85), v = Fx.seg(t, start, start + 0.42)
            guard v > 0, v < 1 else { continue }
            let p = EffectCanvas.rim(b)
            k.add(.chip, rubble, p.x + (Fx.rnd(i, 1) - 0.5) * 0.20 * v, 0.02 + (0.16 + 0.12 * Fx.rnd(i, 2)) * Fx.bell(v),
                  p.y + (Fx.rnd(i, 3) - 0.5) * 0.20 * v, 0.0105 * (0.5 + Fx.rnd(i, 4)) * (1 - v * v), rx: v * 9, ry: Float(i), rz: v * 7)
        }

        for square in edge where !stage.facts.holes.contains(square) {
            let c = stage.xz(square), letter = 97 + square.file, number = square.rank + 1
            var y: Float = 0
            if g > 0, g < 1 { y = 0.022 * max(0, 1 - Fx.length([c.x - head.x, 0, c.y - head.y]) / 0.22) }
            y += 0.016 * Fx.bell(boom * 1.6) * (0.5 + Fx.rnd(letter * 9 + number))
            guard y > 0 else { continue }
            stage.tileHeights[square] = y
            if let i = stage.index(at: square) {
                stage.pieces[i].y = y
                stage.pieces[i].rz = y * 5 * (Fx.rnd(letter, number) - 0.5)
            }
        }

        guard boom > 0 else { return }
        k.add(.rim, .crack(1 - boom * 0.3, glow: 3), 0, 0.0018, 0, size: [1 + 0.02 * boom, 1, 1 + 0.02 * boom])
        var rays = EffectStyle.beam(.one, step(0.85 * (1 - boom)), add: 0.6)
        // Light is added in linear here and looks stronger than on the page: a thinner skirt, a fainter ring.
        (rays.wheel, rays.narrow) = (.zero, 2.4)
        for i in 0..<24 {
            let p = EffectCanvas.rim(Float(i) / 24)
            k.ray(rays, from: [p.x, 0, p.y], to: [p.x * 1.04, 0.34 * Fx.out(boom) + 0.02, p.y * 1.04], width: 0.085)
        }
        k.flat(FxLook.rain(.rainbow, step(0.35 * (1 - boom))), 0, 0, 1.2 + 0.35 * boom)
    }

    private static let warning = EffectClip(length: 0.9) { k, stage, cue, t in
        let g = Fx.out(Fx.seg(t, 0.02, 0.6)), dip = -0.008 * Fx.bell(Fx.seg(t, 0, 0.4))
        lasting(&k, stage, besides: cue.squares)
        k.dusk = 0.4 * Fx.bell(t / 0.9)
        for square in cue.squares {
            k.cracks(stage, square, grow: step(g) + 0.001, under: 0.45 * g + 0.5 * Fx.bell(Fx.seg(t, 0.2, 0.9)))
            stage.tileHeights[square] = dip
            if let i = stage.index(at: square) {
                stage.pieces[i].y = dip
                stage.pieces[i].rz = 0.06 * Fx.sine(t * 50) * Fx.bell(Fx.seg(t, 0, 0.5))
            }
        }
    }

    private static let use = EffectClip(length: 1.2) { k, stage, cue, t in
        k.dusk = Fx.io(Fx.win(t, 0, 1.2, 0.2, 0.3))
        k.push = 0.03 * k.dusk
        k.shake = Fx.win(t, 0.02, 0.75, 0.06, 0.4) * 1.3
        let falling = t >= gives
        if falling { for square in cue.squares { k.hole(stage, square, glow: 1.4) } }
        lasting(&k, stage, glow: 0.8, 0.8, besides: cue.squares)
        // All stone first: what is drawn after it lies on it, whatever its colour.
        for (j, square) in cue.squares.enumerated() {
            guard falling else {
                let y = -0.004 * abs(Fx.sine(t * 60 + Float(97 + square.file))) * Fx.seg(t, 0, gives)
                // The board may have taken the square away already: its parts still hold together.
                k.brokenStone(&stage, square) { _ in ([0, y, 0], .zero) }
                continue
            }
            let start = gives + Float(j) * 0.025
            k.brokenStone(&stage, square) { i in
                let n = Float(i), u = Fx.seg(t, start + n * 0.035, start + 0.70 + n * 0.03), d: Float = i % 2 == 1 ? 1 : -1, e: Float = i < 2 ? -1 : 1
                guard u < 1 else { return nil }
                return ([-d * 0.012 * u, -0.62 * u * u + 0.010 * Fx.bell(u * 5), -e * 0.010 * u], [e * 2.6 * u * u + 0.25 * Fx.bell(u), d * 2.2 * u * u])
            }
        }
        for (j, square) in cue.squares.enumerated() {
            let c = stage.xz(square)
            guard falling else {
                k.cracks(stage, square, under: 0.5 + 0.5 * Fx.seg(t, 0, gives))
                continue
            }
            let v = Fx.seg(t, gives, gives + 0.55)
            k.puffs(c.x, c.y, v, 0.24, color: [0.80, 0.74, 0.74])
            k.add(.beam, .beam([0.70, 0.60, 1], 0.32 * Fx.win(t, gives, 1.2, 0.12, 0.5), add: 1), c.x, -0.02, c.y, size: [0.066, 0.34, 0.066])
            // The page's ring as light only: against the dusk it looks the same and is one draw less.
            if v > 0, v < 1 { k.flat(FxLook.rain(.rainbow, step(0.9 * (1 - v)), add: 1), c.x, c.y, 0.08 + 0.5 * Fx.out(v), y: 0.0016) }
            k.burst(rubble, 14, c.x, 0.01, c.y, Fx.seg(t, gives, 0.85), radius: 0.13, up: 0.15, fall: 0.16, size: 0.0095, seed: j, mesh: .chip)
            k.burst(FxLook.motes([0.85, 0.8, 1], add: 1), 10, c.x, 0, c.y, Fx.seg(t, 0.5, 1.2), radius: 0.06, up: 0.28, fall: 0, size: 0.018, seed: j + 20)
        }

        for fall in cue.falls {
            if let to = fall.to {
                leap(&stage, fall, to, Fx.seg(t, 0.05, gives), height: 0.12, land: Fx.seg(t, 0.29, 0.42))
                continue
            }
            let c = stage.xz(fall.from), s: Float = (fall.color == .white) == (fall.from.file < 4) ? 1 : -1, tip = Fx.seg(t, 0.26, 0.52), f = Fx.seg(t, 0.46, 1.12)
            var piece = EffectFigure(fall.kind, fall.color, at: [c.x - 0.012 * s * tip, -0.03 * tip - 0.95 * f * f, c.y])
            piece.tilt = [-0.5 * Fx.io(tip) - 1.4 * f,
                          0.10 * Fx.sine(t * 60) * Fx.bell(Fx.seg(t, 0.05, 0.4)) + 0.42 * s * Fx.io(tip) + 2.2 * s * f * f]
            (piece.scale, piece.glow, piece.glowColor) = (1 - 0.45 * f, 0.75 * f, [0.62, 0.45, 1])
            drop(&k, &stage, fall, f < 1 ? piece : nil)
        }
        rest(&stage, cue, t >= 1.2)
    }

    private static let echo = EffectClip(length: 0.35) { k, stage, cue, t in
        for square in cue.squares { k.hole(stage, square) }
        lasting(&k, stage, besides: cue.squares)
        let u = Fx.clamp(t / 0.33), v = t / 0.35
        for square in cue.squares {
            let c = stage.xz(square)
            k.brokenStone(&stage, square) { i in
                guard u < 1 else { return nil }
                return ([0, -0.55 * u * u, 0], [(i < 2 ? -1 : 1) * 2 * u * u, (i % 2 == 1 ? 1 : -1) * 1.5 * u * u])
            }
        }
        for square in cue.squares {
            let c = stage.xz(square)
            k.puffs(c.x, c.y, v)
        }
        for fall in cue.falls {
            if let to = fall.to {
                leap(&stage, fall, to, Fx.clamp(t / 0.16), height: 0.06, land: 0)
                continue
            }
            let c = stage.xz(fall.from)
            var piece = EffectFigure(fall.kind, fall.color, at: [c.x, -0.6 * v * v, c.y])
            piece.tilt = [0, 1.2 * v]
            // The page fades it out; the first sheer stone piece costs the board a pause, so it shrinks away in the deep.
            piece.scale = 1 - Fx.seg(t, 0.2, 0.35)
            drop(&k, &stage, fall, v < 1 ? piece : nil)
        }
        rest(&stage, cue, t >= 0.35)
    }

    /// From its old square to the new one, wherever the board has put the King by now.
    private static func leap(_ stage: inout EffectStage, _ fall: EffectFall, _ to: Square, _ u: Float, height: Float, land: Float) {
        guard let i = stage.index(fall) else { return }
        let a = stage.xz(fall.from), b = stage.xz(to), at = a + (b - a) * Fx.io(u)
        (stage.pieces[i].x, stage.pieces[i].z, stage.pieces[i].y) = (at.x, at.y, height * 4 * u * (1 - u))
        stage.pieces[i].squash(land, 0.12)
    }

    /// The board forgets a lost piece at once, so a drawn one falls in its place.
    private static func drop(_ k: inout EffectCanvas, _ stage: inout EffectStage, _ fall: EffectFall, _ figure: EffectFigure?) {
        if let i = stage.index(fall) { stage.pieces[i].show = false }
        guard let figure else { return }
        k.figure(figure)
        // The position has forgotten what the piece wore.
        if let glass = fall.glass { GlassCannonEffects.worn(&k, by: figure, sixths: glass) }
        if fall.shielded {
            var ring = EffectPiece(id: fall.piece ?? PieceID(0), kind: fall.kind, color: fall.color, x: figure.at.x, z: figure.at.z)
            ring.y = figure.at.y
            k.shieldRing(ring, Fx.clamp(1 + 3 * figure.at.y))
        }
    }

    /// The last moment belongs to the board again.
    private static func rest(_ stage: inout EffectStage, _ cue: EffectCue, _ over: Bool) {
        guard over else { return }
        stage.openSquares = []
        for fall in cue.falls where fall.to == nil { if let i = stage.index(fall) { stage.pieces[i].show = true } }
    }
}
