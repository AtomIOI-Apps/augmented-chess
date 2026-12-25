import ChessCore

/// Recombobulator: glass cocoons spin around the Knights and Bishops, crack one after the other, and
/// butterflies carry the new pieces out. The pick is the use. The real pieces have changed long before;
/// until its cocoon cracks a piece is hidden and only shapes in one fixed order are seen.
enum RecombobulatorEffects {
    static let id: AugmentID = "recombobulator"
    /// What flickers inside, the same for every cocoon and every result.
    static let flicker: [PieceKind] = [.knight, .rook, .bishop, .queen, .rook, .bishop, .queen, .knight]
    private static let wings = ([[0.62, 0.84, 1], [1, 0.74, 0.90], [0.80, 0.72, 1]] as [SIMD3<Float>]).map { EffectStyle.picture(.wing, $0, flying: true) }

    /// When the cocoons crack. The last one stands alone for a moment.
    static func openings(_ count: Int) -> [Float] {
        (0..<count).map { i in
            i == count - 1 ? 1.42 : 1.04 - Float(count - 2 - i) * min(0.12, 0.24 / Float(max(1, count - 2)))
        }
    }

    /// For the lasting looks of other cards (mist on hooves, gilded saddles): a changing piece is what it
    /// was until its cocoon closes, nothing inside it, and the new piece only once that has cracked.
    static func disguise(_ stage: inout EffectStage, _ cue: EffectCue, at t: Float) {
        let opens = openings(cue.changes.count)
        for (i, change) in cue.changes.enumerated() where t < opens[i] {
            guard let p = stage.index(change) else { continue }
            let now = stage.pieces.remove(at: p)
            guard t < 0.06 else { continue }
            stage.pieces.insert(EffectPiece(id: now.id, kind: change.old, color: now.color, x: now.x, z: now.z, y: now.y), at: p)
        }
    }

    private static let fen = "r2q1rk1/ppp1bppp/2n1bn2/1R1p2R1/3P4/2R2Q2/PP1PQPPP/R4RK1 w - - 0 1"
    private static let demo: [EffectChange] = {
        let position = try? Position(fen: fen)
        return [("b5", PieceKind.bishop), ("g5", .bishop), ("c3", .knight), ("f3", .knight)].map { name, old in
            EffectChange(piece: position?[.named(name)]?.id, square: .named(name), old: old)
        }
    }()

    static let card = CardEffects(
        id: id,
        owned: EffectOwnedLook { k, stage, _ in
            for piece in stage.pieces where piece.color == stage.owner && stage.facts.changed.contains(piece.id) { k.pearl(piece) }
        },
        clips: [.pick: pick],
        demo: EffectDemo(
            fen: fen,
            stills: [(.pick, 0.2), (.pick, 0.75), (.pick, 1.0), (.pick, 1.3), (.pick, 1.5), (.pick, 1.7), (.owned, 0)],
            cue: { moment in
                var cue = EffectCue(id, moment, owner: .white, to: .named("d2"))
                cue.changes = demo
                return cue
            },
            facts: { _, facts in facts.changed = Set(demo.compactMap(\.piece)) }))

    private static let pick = EffectClip(length: 1.8) { k, stage, cue, t in
        let alone = Fx.io(Fx.seg(t, 1.06, 1.22)) * (1 - Fx.seg(t, 1.42, 1.5))
        k.duskFall(t, 1.8, fadeIn: 0.25, fadeOut: 0.3)
        k.dusk *= 0.82 + 0.18 * alone
        let opens = openings(cue.changes.count)
        for (i, change) in cue.changes.enumerated() {
            guard let p = stage.index(change) else { continue }
            let last = i == opens.count - 1
            if t < opens[i] {
                cocoon(&k, &stage.pieces[p], change.old, i, t, opens: opens[i], last: last, alone: alone)
            } else {
                hatch(&k, &stage.pieces[p], i, t, since: opens[i], last: last, near: stage.near)
            }
        }
        if let pawn = stage.index(cue.piece) ?? stage.index(at: cue.to) {
            let u = Fx.seg(t, 1.58, 1.78), at = stage.pieces[pawn]
            stage.pieces[pawn].show = u > 0
            stage.pieces[pawn].y = 0.05 * Fx.bell(u)
            stage.pieces[pawn].scale = Fx.back(u)
            k.puffs(at.x, at.z, Fx.seg(t, 1.58, 1.8), color: [0.86, 0.84, 1])
        }
    }

    /// Everything here may depend on the old piece and on the order only, never on the new one.
    private static func cocoon(_ k: inout EffectCanvas, _ piece: inout EffectPiece, _ old: PieceKind, _ i: Int, _ t: Float,
                               opens: Float, last: Bool, alone: Float) {
        let x = piece.x0, z = piece.z0, n = Float(i), wrap = Fx.seg(t, 0.06, 0.42), haste = Fx.seg(t, 0.42, opens)
        let tremble = haste * haste * (last ? 1.6 : 1), lift = 0.035 * Fx.io(wrap)
        piece.show = false
        var shape = EffectFigure(old, piece.color, at: [x, lift, z])
        if wrap > 0.55 {
            shape.kind = flicker[Int((14 * wrap + 9 * haste) * 0.9) % flicker.count]
            (shape.glow, shape.glowColor, shape.scale, shape.turn) = (0.92, [0.96, 0.97, 1], 0.80, t * 8)
        }
        k.figure(shape)

        let s = Fx.back(Fx.seg(t, 0.04 + n * 0.02, 0.22 + n * 0.02)), wide = 0.064 * s * (1 + 0.05 * tremble * Fx.sine(t * 46))
        var skin = EffectStyle.glass([0.80, 0.88, 1], 0.92, rim: 1.35, hue: (t * 12).rounded() / 20)
        skin.grow = (Fx.io(wrap) * 20).rounded() / 20 + 0.001
        k.add(.cocoon, skin, x + 0.004 * tremble * Fx.sine(t * 95 + n), lift - 0.006, z, size: [wide, 0.232, wide],
              rx: 0.07 * tremble * Fx.sine(t * 71 + n), ry: t * (6 + 5 * haste), rz: 0.07 * tremble * Fx.cosine(t * 83 + n))
        if wrap < 1 {
            for o: Float in [0, .pi] {
                k.ribbon(FxLook.rain(.spectrum, 0.9 * (1 - Fx.seg(wrap, 0.7, 1)), add: 0.3), from: max(0, wrap - 0.5), to: wrap, steps: 8,
                         width: { _ in 0.018 }, path: { v in
                    let a = v * 11 + o + t * 9
                    return [x + 0.075 * Fx.cosine(a), 0.22 * v, z + 0.075 * Fx.sine(a)]
                })
            }
        }
        k.halo([0.86, 0.84, 1], 0.42 * wrap + 0.4 * tremble * haste, x, 0.10, z, 0.20 + 0.10 * tremble, add: 0.55)
        k.flat(FxLook.rain(.rainbow, 0.95, add: 0.05), x, z, 0.20 * wrap + 0.05 * tremble, y: 0.0013)
        guard last, alone > 0 else { return }
        let b = Fx.seg(t, 1.10, opens)
        for j in 0..<7 {
            let a = Float(j) * 2.4 + 1, l = (0.10 + 0.22 * Fx.rnd(j, 4)) * Fx.io(Fx.clamp(b * 1.5 - Float(j) * 0.07))
            k.ray(FxLook.rain(.streak, 0.9, add: 0.6), from: [x, 0.11, z], to: [x + l * Fx.cosine(a), 0.11 + l * 0.55, z + l * Fx.sine(a)], width: 0.035)
        }
    }

    /// The crack. The last cocoon breaks in full splendour, and so does any other that held a Queen.
    private static func hatch(_ k: inout EffectCanvas, _ piece: inout EffectPiece, _ i: Int, _ t: Float, since opens: Float, last: Bool, near: Float) {
        let x = piece.x0, z = piece.z0, grand = last || piece.kind == .queen
        let o = Fx.seg(t, opens, opens + 0.42), u = Fx.seg(t, opens, opens + (grand ? 0.38 : 0.5))
        piece.y = 0.035 * (1 - Fx.io(Fx.seg(t, opens + 0.1, opens + 0.34)))
        piece.scale = Fx.lerp(0.7, 1, Fx.back(Fx.seg(o, 0, 0.5)))
        piece.glow = 0.85 * Fx.inn(1 - o)
        piece.glowColor = .one
        k.pearl(piece, last ? 0.6 + 0.4 * Fx.seg(t, opens + 0.2, 1.8) : 1)
        piece.squash(Fx.seg(t, opens + 0.3, min(1.8, opens + 0.42)), 0.08)
        k.burst(.glass([0.9, 0.95, 1], rim: 1.4, flying: true), grand ? 30 : 12, x, 0.11, z, u, radius: grand ? 0.32 : 0.19, up: 0.15,
                fall: 0.16, size: grand ? 0.021 : 0.017, seed: i * 7, mesh: .shard)
        k.rainbowRing(x, z, u, grand ? 0.95 : 0.34)
        k.halo([0.92, 0.9, 1], 0.5, x, 0.12, z, (grand ? 0.42 : 0.28) * Fx.power(1 - u, 1.4), add: 0.6)
        if grand {
            let end = last ? 1.8 : opens + 0.36
            k.twinkle(x, 0.2, z, Fx.seg(t, opens - 0.02, opens + 0.15), 0.60)
            k.add(.beam, .beam([1, 0.96, 0.85], 0.38 * (1 - Fx.seg(t, opens + 0.1, end)), add: 0.5), x, 0, z, size: [0.075, 0.8, 0.075])
            k.light([1, 0.94, 0.85], 0.15 * (1 - Fx.seg(t, opens, min(end, opens + 0.42))), x, 0.35, z)
        }
        let swarm = grand ? 9 : 5
        for j in 0..<swarm {
            let v = Fx.seg(t, opens + 0.02 * Float(j % 4), opens + 0.62 + 0.1 * Fx.rnd(j, i))
            guard v > 0, v < 1 else { continue }
            let r = (0.05 + 0.24 * Fx.rnd(j, 6 + i) + (grand ? 0.10 : 0)) * Fx.out(v), b = Float(j) / Float(swarm) * Fx.tau + Float(i) + 1.6 * v
            k.butterfly(wings[(j + i) % 3], x + r * Fx.cosine(b), 0.10 + 0.36 * v * (0.5 + Fx.rnd(j, 8)), z + r * Fx.sine(b) - 0.10 * v * near,
                        ry: -b - 1.2, flap: 0.5 + 0.8 * Fx.sine(t * 38 + Float(j) * 2), (grand ? 0.054 : 0.044) * Fx.bell(Fx.power(v, 0.6)), tilt: 0.5)
        }
    }
}
