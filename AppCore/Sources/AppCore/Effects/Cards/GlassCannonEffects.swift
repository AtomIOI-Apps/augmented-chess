import ChessCore

/// Glass Cannon: the Knights rear up, turn to glass and burst; their splinters fly over and become
/// armour around the Rooks and Bishops. A hit shatters the armour, and it grows back from the foot,
/// a sixth on every turn of its owner.
enum GlassCannonEffects {
    static let id: AugmentID = "glassCannon"
    /// The second the Knights burst.
    private static let burst: Float = 0.66
    private static let splinter = vivid(.glass([0.92, 0.96, 1], 1, rim: 1.5, flying: true))
    /// The rainbow over the whole board is laid on thinner than the page's number: added in linear light it is stronger.
    static let veil: Float = 0.5

    private static func vivid(_ glass: EffectStyle) -> EffectStyle {
        var glass = glass
        glass.vivid = true
        return glass
    }

    // MARK: Armour

    private static func step(_ v: Float) -> Float { (Fx.clamp(v) * 20).rounded() / 20 }

    /// `grown` 0...1 is how far the glass reaches up. All pieces at the same height share one look.
    private static func armour(_ k: inout EffectCanvas, _ p: EffectPiece, _ grown: Float = 1, size: Float = 1) {
        guard p.show, grown > 0.02 else { return }
        var style = vivid(.glass([0.80, 0.90, 1], 0.95 * k.dim(p.x, p.z), rim: 1.25))
        style.grow = grown >= 1 ? 1 : step(grown) + 0.001
        style.smoked = p.color == .black
        let shape = GlassArmour(p.kind)
        k.add(shape.mesh, style, p.x, p.y, p.z, size: shape.size * size, rx: p.rx, ry: p.ry + 0.35, rz: p.rz)
    }

    /// The armour of a piece that a clip of another card draws as a figure.
    static func worn(_ k: inout EffectCanvas, by figure: EffectFigure, sixths: Int) {
        guard sixths > 0 else { return }
        var style = vivid(.glass([0.80, 0.90, 1], 0.95 * figure.alpha * k.dim(figure.at.x, figure.at.z), rim: 1.25))
        style.grow = sixths >= 6 ? 1 : step(Float(sixths) / 6) + 0.001
        style.smoked = figure.color == .black
        let shape = GlassArmour(figure.kind)
        k.add(shape.mesh, style, EffectPlace(at: figure.at, rx: figure.tilt.x, rz: figure.tilt.y) * EffectPlace(at: .zero, ry: 0.35, size: shape.size * figure.scale))
    }

    /// The owner's armoured pieces: Bishops first, then from one side of the board to the other.
    private static func armoured(_ stage: EffectStage) -> [Int] {
        stage.pieces.indices.filter { stage.pieces[$0].color == stage.owner && stage.facts.glass[stage.pieces[$0].id] != nil }.sorted {
            let a = stage.pieces[$0], b = stage.pieces[$1]
            return (a.kind == .bishop ? 0 : 1, a.x0, a.z0) < (b.kind == .bishop ? 0 : 1, b.x0, b.z0)
        }
    }

    /// Pieces whose armour and shield ring a clip draws itself.
    static func carried(_ cue: EffectCue, _ stage: EffectStage) -> Set<PieceID> {
        var stage = stage
        stage.owner = cue.owner
        if cue.moment == .pick { return Set(armoured(stage).map { stage.pieces[$0].id }) }
        return Set(cue.guarded + [cue.other].compactMap { $0 })
    }

    /// What stands on the board beside a clip, for frozen pictures: the timeline draws it in a match.
    static func lasting(_ k: inout EffectCanvas, _ stage: EffectStage, except carried: Set<PieceID>, armour isDrawn: Bool = true) {
        for piece in stage.pieces where !carried.contains(piece.id) {
            if isDrawn, piece.color == stage.owner, let sixths = stage.facts.glass[piece.id] { armour(&k, piece, Float(sixths) / 6) }
            if stage.facts.shields.contains(piece.id) { k.shieldRing(piece) }
        }
    }

    // MARK: The card

    private static func demoID(_ square: String) -> PieceID? { try? Position(fen: fen)[.named(square)]?.id }
    private static let fen = "r2q1rk1/pp2bppp/2n1bn2/2p5/2B1P3/4B3/PPP2PPP/R2R2K1 w - - 0 1"

    static let card = CardEffects(
        id: id,
        owned: EffectOwnedLook { k, stage, _ in
            for i in armoured(stage) { armour(&k, stage.pieces[i], Float(stage.facts.glass[stage.pieces[i].id] ?? 0) / 6) }
        },
        clips: [.pick: pick, .use: use, .echo: echo, .extra("growing"): growing, .extra("regrown"): regrown],
        jumped: shatter(jump: true),
        still: { k, stage, cue, a in
            switch cue.moment {
            case .pick:
                for knight in cue.gone { k.figure(glassKnight(stage, cue, knight, alpha: a)) }
            case .use, .echo:
                guard let p = stage.index(cue.other) else { return }
                let hit = stage.pieces[p]
                k.shieldRing(hit, a)
                var glass = vivid(.glass([0.80, 0.90, 1], 0.95 * a, rim: 1.25))
                glass.smoked = hit.color == .black
                k.add(GlassArmour(hit.kind).mesh, glass, hit.x, hit.y, hit.z,
                      size: GlassArmour(hit.kind).size, ry: 0.35)
                k.flat(.picture(.ripple, FxLook.dew, 0.8 * a, add: 0.3), hit.x, hit.z, 0.2, y: 0.0017)
            default:
                break
            }
        },
        before: { facts, cue in
            switch cue.moment {
            case .pick:
                facts.shields.subtract(cue.guarded)
            case .use, .echo:
                guard let hit = cue.other else { return }
                facts.glass[hit] = 6
                facts.shields.insert(hit)
            case .extra("growing"):
                for id in cue.guarded { facts.glass[id] = max(0, (facts.glass[id] ?? 1) - 1) }
            case .extra("regrown"):
                guard let back = cue.other else { return }
                facts.glass[back] = 5
                facts.shields.remove(back)
            default:
                break
            }
        },
        demo: EffectDemo(
            fen: fen,
            stills: [(.pick, 0.2), (.pick, 0.5), (.pick, 0.75), (.pick, 1.15), (.pick, 1.45), (.pick, 1.7), (.owned, 0),
                     (.use, 0.12), (.use, 0.26), (.use, 0.45), (.echo, 0.2), (.extra("growing"), 0.12),
                     (.extra("regrown"), 0.1), (.extra("regrown"), 0.35)],
            cue: { moment in
                let rook = demoID("d1")
                switch moment {
                case .use, .echo:
                    var cue = EffectCue(id, moment, owner: .white, piece: demoID("d8"), from: .named("d8"), to: .named("d2"),
                                        other: rook, otherAt: .named("d1"), squares: [.named("d1")])
                    cue.step = 0
                    return cue
                case .extra("growing"):
                    var cue = EffectCue(id, moment, owner: .white)
                    cue.guarded = [rook].compactMap { $0 }
                    return cue
                case .extra("regrown"):
                    return EffectCue(id, moment, owner: .white, from: .named("d1"), other: rook, otherAt: .named("d1"))
                default:
                    var cue = EffectCue(id, moment, owner: .white)
                    cue.gone = ["c3", "f3"].map { EffectChange(square: .named($0), old: .knight) }
                    return cue
                }
            },
            facts: { moment, facts in
                let all = ["c4", "e3", "a1", "d1"].compactMap { demoID($0) }, rook = demoID("d1")
                facts.glass = Dictionary(uniqueKeysWithValues: all.map { ($0, 6) })
                facts.shields = Set(all)
                guard let rook, let sixths = [.use: 0, .echo: 0, .extra("growing"): 3][moment] else { return }
                facts.glass[rook] = sixths
                facts.shields.remove(rook)
            }))

    // MARK: Pick

    /// Which way a Knight on this spot looks: a little towards the middle. (Sine and cosine of its turn.)
    private static func facing(_ x: Float, _ stage: EffectStage) -> (s: Float, c: Float) {
        let to = Fx.normal([-x, 0, 1.5 * Fx.square * stage.forward])
        return (to.x, to.z)
    }

    private static func glassKnight(_ stage: EffectStage, _ cue: EffectCue, _ knight: EffectChange, alpha: Float) -> EffectFigure {
        let at = stage.xz(knight.square)
        var figure = EffectFigure(knight.old, cue.owner, at: [at.x, 0, at.y], glass: .glass([0.62, 0.74, 0.95], 0.9, rim: 1.5, hue: 0.4))
        figure.alpha = alpha
        return figure
    }

    private static let pick = EffectClip(length: 1.8) { k, stage, cue, t in
        k.duskFall(t, 1.8)
        let near = -stage.forward, targets = armoured(stage).map { stage.pieces[$0] }
        let gl = Fx.seg(t, 0.08, 0.40), rear = Fx.io(Fx.seg(t, 0.30, 0.62)), ex = Fx.out(Fx.seg(t, burst, burst + 0.30))
        // Two Knights are 68 splinters; more of them share these.
        let count = cue.gone.count <= 2 ? 34 : 68 / cue.gone.count
        for (n, knight) in cue.gone.enumerated() {
            let at = stage.xz(knight.square), x = at.x, z = at.y, look = facing(x, stage)
            if t < burst {
                var figure = EffectFigure(knight.old, cue.owner, at: [x, 0.075 * rear, z])
                if gl > 0.5 {
                    figure = glassKnight(stage, cue, knight, alpha: 1)
                    figure.at.y = 0.075 * rear
                } else {
                    figure.glow = gl * 2
                }
                figure.scale = 1 + 0.22 * rear
                let lean = 0.55 * rear, shiver = 0.03 * Fx.sine(t * 90) * Fx.seg(t, 0.5, burst)
                figure.lean = [look.c * lean + look.s * shiver, 0, -look.s * lean + look.c * shiver]
                k.figure(figure)
                k.halo([0.85, 0.88, 1], 0.32 * gl, x, 0.10 + figure.at.y, z, 0.24 + 0.12 * rear, add: 0.5)
                k.flat(FxLook.rain(.rainbow, 0.8 * gl, add: 0.45), x, z, 0.24 + 0.1 * rear, y: 0.0015)
            }
            k.rainbowRing(x, z, Fx.seg(t, burst, 1.2), 0.8)
            k.twinkle(x, 0.22, z, Fx.seg(t, burst - 0.02, burst + 0.26), 0.5)
            guard t >= burst else { continue }
            for i in 0..<count {
                let f = Float(i), s = GlassArmour.knight[i % GlassArmour.knight.count], a = f * 2.4, r = 0.06 + 0.13 * Fx.rnd(i, 1)
                let w: SIMD3<Float> = [(s.x * look.c + s.z * look.s) * 1.2, s.y * 1.2 + 0.07, (-s.x * look.s + s.z * look.c) * 1.2]
                let out: SIMD3<Float> = [x + w.x * (1 + ex) + r * ex * Fx.cosine(a),
                                         w.y * (1 + 0.5 * ex) + 0.10 * ex * Fx.rnd(i, 2) + 0.012 * Fx.sine(t * 4 + f) * ex,
                                         z + w.z * (1 + ex) + r * ex * Fx.sine(a)]
                let size = (0.017 + 0.013 * Fx.rnd(i, 5)) * (1 - Fx.seg(t, 1.46, 1.62))
                var spot = out, fly: Float = 0
                if !targets.isEmpty {
                    let m = targets[(i + n) % targets.count]
                    fly = Fx.io(Fx.seg(t, 1.0 + 0.10 * Fx.rnd(i, 3), 1.34 + 0.12 * Fx.rnd(i, 3)))
                    let h = GlassArmour(m.kind).point(Fx.rnd(i, 4), a + (1 - fly) * 4), wide = 1 + (1 - fly) * 1.5
                    spot = Fx.mix(out, [m.x + h.x * wide, h.y + 0.16 * Fx.bell(fly), m.z + h.z * wide], fly)
                }
                k.add(.shard, splinter, spot.x, spot.y, spot.z, size, rx: f + 2.2 * ex + fly * 8, ry: a + fly * 5, rz: f * 2 + t * 0.8)
            }
        }
        k.flat(FxLook.rain(.rainbow, 0.35 * veil * Fx.bell(Fx.seg(t, 0.6, 1.3))), 0, 0.1 * near, 1.25)
        let u = Fx.seg(t, 1.32, 1.60), ring = Fx.seg(t, 1.5, 1.72)
        for m in targets {
            if u > 0 {
                armour(&k, m, max(0.021, Fx.io(u)), size: 1 + 0.10 * (1 - Fx.out(u)))
                k.halo([0.85, 0.9, 1], 0.75 * Fx.bell(Fx.seg(t, 1.36, 1.76)), m.x, 0.10, m.z, 0.28, add: 0.5)
                k.twinkle(m.x - 0.02, m.tall, m.z, Fx.seg(t, 1.50, 1.76), 0.22)
            }
            // A piece that already had a shield keeps its ring all the time.
            k.shieldRing(m, cue.guarded.isEmpty || cue.guarded.contains(m.id) ? ring : 1, grow: 1 + 0.5 * (1 - Fx.out(ring)))
        }
        k.light([0.85, 0.88, 1], 0.10 * Fx.bell(Fx.seg(t, 0.3, 1.1)), 0, 0.3, 0.26 * near)
    }

    // MARK: Shield breaks

    /// The attacker runs into the glass, a little short of the piece, and is thrown to where the engine put it.
    private struct Clash {
        let attacker: Int, target: Int, centre: SIMD2<Float>, hit: SIMD2<Float>, land: SIMD2<Float>, way: SIMD2<Float>

        init?(_ cue: EffectCue, _ stage: EffectStage) {
            guard let square = cue.squares.first, let to = cue.to, let attacker = stage.mover(cue),
                  let target = stage.index(cue.other) ?? stage.index(at: cue.otherAt) else { return nil }
            (self.attacker, self.target) = (attacker, target)
            centre = stage.xz(square)
            let a = stage.pieces[attacker]
            let d = Fx.normal([centre.x - a.x0, 0, centre.y - a.z0])
            way = [d.x, d.z]
            hit = centre - way * 0.10
            land = stage.xz(to)
        }

        func move(_ stage: inout EffectStage, _ at: SIMD2<Float>, y: Float = 0, lean: Float = 0) {
            stage.pieces[attacker].at = [at.x, y, at.y]
            stage.pieces[attacker].rx = -lean * way.y
            stage.pieces[attacker].rz = lean * way.x
        }
    }

    /// After the hit: usually nothing is left. Another shield underneath (Sanctuary) keeps the glass whole.
    private static func remains(_ k: inout EffectCanvas, _ stage: EffectStage, _ p: EffectPiece) {
        armour(&k, p, Float(stage.facts.glass[p.id] ?? 0) / 6)
        if stage.facts.shields.contains(p.id) { k.shieldRing(p) }
    }

    private static let use = shatter(jump: false)

    /// A Flank Guard Rook comes down on the glass from above and is thrown back over its friend; the hit then comes later.
    private static func shatter(jump jumps: Bool) -> EffectClip {
        let h: Float = jumps ? FlankJump.hits : 0.2
        return EffectClip(length: h + 0.5, lands: h) { k, stage, cue, t in
            guard let c = Clash(cue, stage) else { return }
            let n = Fx.seg(t, h, h + 0.5), a = stage.pieces[c.attacker], from = SIMD2<Float>(a.x0, a.z0)
            let jump = jumps ? stage.flankJump(c.attacker, to: c.centre) : nil
            k.dusk = 0.55 * Fx.bell((t - h + 0.2) / 0.7)
            if let jump {
                stage.pose(jump, rook: c.attacker, t, thrown: true)
                stage.pieces[c.attacker].squash(Fx.seg(t, FlankJump.home, FlankJump.home + FlankJump.rise), 0.2)
            }
            if t < h {
                let now = from + (c.hit - from) * (Fx.inn(t / h) * 0.5 + 0.5 * t / h), u = FlankJump.flown(t)
                if jump == nil { c.move(&stage, now) }
                armour(&k, stage.pieces[c.target])
                k.shieldRing(stage.pieces[c.target])
                k.ribbon(.picture(.streak, [0.55, 0.4, 0.7], 0.6, add: 0.1), from: 0.3, to: 1, steps: 10, width: { 0.08 * ($0 - 0.3) / 0.7 }, path: { v in
                    if let jump { return jump.place(u * v) + [0, 0.05, 0] }
                    let p = from + (now - from) * v
                    return [p.x, 0.05, p.y]
                })
            } else {
                let u = Fx.seg(t, h, h + 0.35), b = Fx.bell(u)
                if jump == nil { c.move(&stage, c.hit + (c.land - c.hit) * Fx.out(u) - c.way * (0.05 * b), y: 0.045 * b, lean: 0.45 * b) }
                stage.pieces[c.target].x += c.way.x * 0.012 * b
                stage.pieces[c.target].z += c.way.y * 0.012 * b
                stage.pieces[c.target].glow = 0.5 * (1 - u)
                stage.pieces[c.target].glowColor = [0.9, 0.95, 1]
                remains(&k, stage, stage.pieces[c.target])
            }
            let r = stage.pieces[c.target], shape = GlassArmour(r.kind)
            if n > 0, n < 1 {
                let v = Fx.out(n), size = 1 - Fx.inn(n)
                for i in 0..<58 {
                    let q = Float(i) * 2.399, o = shape.point(Fx.rnd(i, 1), q), far = 1 + (3.2 + 2.6 * Fx.rnd(i, 2)) * v
                    k.add(.shard, splinter, r.x + o.x * far, max(0.004, o.y + 0.13 * Fx.rnd(i, 3) * v - 0.22 * n * n * n), r.z + o.z * far,
                          (0.013 + 0.012 * Fx.rnd(i, 4)) * size, rx: Float(i) + n * 9, ry: q, rz: n * 7)
                }
                k.flat(.picture(.ripple, FxLook.dew, step(1 - n), add: 0.3), r.x, r.z, 0.1 + 0.3 * Fx.out(n), y: 0.0017)
            }
            k.rainbowRing(r.x, r.z, n, 0.62)
            // The flash sits where they touch.
            let touch = jump?.thrown(h).at ?? [c.hit.x, 0.14, c.hit.y]
            k.twinkle(touch.x, touch.y, touch.z + 0.03, Fx.seg(t, h - 0.02, h + 0.3), 0.48)
            k.light([0.85, 0.9, 1], 0.10 * Fx.bell(Fx.seg(t, h - 0.05, h + 0.4)), r.x, 0.2, r.z - 0.05)
        }
    }

    private static let echo = EffectClip(length: 0.35, lands: 0.12) { k, stage, cue, t in
        guard let c = Clash(cue, stage) else { return }
        let a = stage.pieces[c.attacker], from = SIMD2<Float>(a.x0, a.z0), r = stage.pieces[c.target]
        if t < 0.12 {
            c.move(&stage, from + (c.hit - from) * (t / 0.12))
            armour(&k, r)
            k.shieldRing(r)
        } else {
            c.move(&stage, c.hit + (c.land - c.hit) * Fx.seg(t, 0.12, 0.3))
            remains(&k, stage, r)
        }
        k.burst(splinter, 22, r.x, 0.08, r.z, Fx.seg(t, 0.12, 0.35), radius: 0.17, up: 0.1, size: 0.017, mesh: .shard)
    }

    // MARK: Growing back

    /// One turn: the glass climbs a sixth, with a small glint at its edge.
    private static let growing = EffectClip(length: 0.25) { k, stage, cue, t in
        for i in cue.guarded.compactMap({ stage.index($0) }) {
            let p = stage.pieces[i], sixths = Float(stage.facts.glass[p.id] ?? 0)
            armour(&k, p, max(0.021, (sixths - 1 + Fx.io(Fx.seg(t, 0, 0.2))) / 6))
            k.twinkle(p.x + 0.04, 0.02 + 0.14 * sixths / 6, p.z + 0.02, Fx.seg(t, 0, 0.25), 0.10)
        }
    }

    /// The last splinter comes home, and the ring closes.
    private static let regrown = EffectClip(length: 0.5) { k, stage, cue, t in
        guard let i = stage.index(cue.other) ?? stage.index(at: cue.otherAt) else { return }
        let p = stage.pieces[i], u = Fx.seg(t, 0, 0.20), v = Fx.seg(t, 0.18, 0.5)
        armour(&k, p, u < 1 ? 5.0 / 6 : 1, size: 1 + 0.06 * Fx.bell(v))
        if u < 1 {
            let away = 1 - Fx.io(u)
            k.add(.shard, vivid(.glass([0.92, 0.96, 1], 1, rim: 1.5)), p.x + 0.18 * away, 0.16 + 0.16 * away, p.z, 0.028, rx: u * 5, ry: u * 9)
        }
        k.twinkle(p.x, 0.16, p.z, v, 0.32)
        k.rainbowRing(p.x, p.z, v, 0.30)
        k.shieldRing(p, v, grow: 1 + 0.5 * (1 - Fx.out(v)))
    }
}
