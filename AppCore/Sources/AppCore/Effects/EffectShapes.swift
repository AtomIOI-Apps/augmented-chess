import ChessCore

/// Shared looks: inlays, the shield ring, horse, butterflies, crowns, sparks, dust.
public enum FxLook {
    public static let gold = EffectStyle.gold()
    public static let goldColor: SIMD3<Float> = [1, 0.78, 0.30]
    public static let silver = EffectStyle.silver()
    public static let ink = EffectStyle.solid([0.17, 0.19, 0.19], rough: 0.95, castsShadow: false)
    public static let dew: SIMD3<Float> = [0.72, 0.92, 1]
    public static let leaf = EffectStyle.solid([0.36, 0.55, 0.24], rough: 0.7, emissive: [0.05, 0.09, 0.02])
    public static let soil = EffectStyle.solid([0.36, 0.25, 0.16], rough: 0.95, flying: true)
    public static let earth = EffectStyle.solid([0.20, 0.14, 0.09], rough: 1, castsShadow: false)
    public static let dust: SIMD3<Float> = [0.80, 0.72, 0.58]
    public static func petal(_ stage: EffectStage) -> EffectStyle {
        stage.plum ? .solid([0.66, 0.36, 0.58], rough: 0.7, emissive: [0.10, 0.03, 0.08], flying: true)
            : .solid([1, 0.985, 0.945], rough: 0.7, emissive: [0.13, 0.12, 0.10], flying: true)
    }
    /// Glowing specks.
    public static func motes(_ color: SIMD3<Float> = goldColor, _ alpha: Float = 1, add: Float = 0.55) -> EffectStyle {
        .picture(.core, color, alpha, add: add, flying: true)
    }
    /// White picture that lets the sheet's own colours through.
    public static func rain(_ cell: EffectCell, _ alpha: Float, add: Float = 0.5) -> EffectStyle { .picture(cell, .one, alpha, add: add) }
}

extension EffectCanvas {
    /// A mark set into the stone: metal on a slightly larger dark groove.
    public mutating func inlay(_ mesh: EffectMesh, _ style: EffectStyle, _ x: Float, _ z: Float, _ s: Float, ry: Float = 0,
                               y: Float = 0.0005, flat: Float = 0.35) {
        guard s >= 1e-4 else { return }
        let d = dim(x, z)
        add(mesh, FxLook.ink.faded(d), x, y - 0.0004, z, size: [s * 1.2, s * flat * 0.25, s * 1.2], ry: ry)
        add(mesh, style.faded(d), x, y, z, size: [s, s * flat, s], ry: ry)
    }

    /// The one shield sign for every card: a bright ring of dew at the waist.
    public mutating func shieldRing(_ p: EffectPiece, _ alpha: Float = 1, grow: Float = 1, turn: Float = 0) {
        guard alpha >= 0.01, p.show else { return }
        let y = p.y + p.waist * 0.62, w = (p.foot + 0.016) * 2.55 * grow, d = dim(p.x, p.z)
        flat(.picture(.dew, .one, alpha * max(d, 0.55)), p.x, p.z, w, turn: turn * 0.5, y: y)
        flat(.picture(.glow, FxLook.dew, alpha * 0.30 * d, add: 0.5), p.x, p.z, w * 1.5, y: 0.0011)
    }

    /// A horse. `phase` gallops, `rear` 0...1 stands it up; it leans back so the viewer sees its flank.
    public mutating func horse(_ style: EffectStyle, _ x: Float, _ y: Float, _ z: Float, ry: Float, _ s: Float,
                               phase: Float = 0, rear: Float = 0, pitch: Float = 0, lean: Float = 0.8) {
        let c: Float = 0.34
        let body = EffectPlace(at: [x, y, z], rx: -lean)
            * EffectPlace(at: .zero, ry: ry, size: SIMD3(repeating: s))
            * EffectPlace(at: [0, 0, c], rx: rear * 0.95 + pitch) * EffectPlace(at: [0, 0, -c])
        add(.horse, style, body)
        for i in 0..<4 {
            let front = i < 2, side: Float = i % 2 == 1 ? 1 : -1, ground = 1 - rear
            let w = phase + (front ? Float(i) * 0.5 : 2.5 + Float(i - 2) * 0.5)
            let swing = (front ? 0.25 : -0.25) + 0.85 * Fx.cosine(w)
            let upper = ground * swing + rear * (front ? 1.05 + side * 0.22 : -0.75)
            let bend = front ? -0.15 - 0.95 * max(0, Fx.sine(w)) : -0.1 + 0.8 * min(0, Fx.sine(w))
            let lower = ground * bend + rear * (front ? -1.75 : -0.15)
            let hip: SIMD3<Float> = [side * 0.10, front ? 0.60 : 0.62, front ? -0.25 : 0.30]
            add(.limb, style, body * EffectPlace(at: hip, rx: upper, size: [front ? 0.075 : 0.09, 0.34, front ? 0.08 : 0.11]))
            add(.limb, style, body * EffectPlace(at: hip, rx: upper) * EffectPlace(at: [0, -0.31, 0], rx: lower, size: [0.05, 0.33, 0.055]))
        }
    }

    /// A slanting shaft of light from `source` down to `target`.
    public mutating func shaft(_ color: SIMD3<Float>, _ alpha: Float, to target: SIMD3<Float>, from source: SIMD3<Float>, radius: Float,
                               overGarden: Bool = false) {
        let d = source - target, l = Fx.length(d)
        var style = EffectStyle.beam(color, alpha)
        style.overGarden = overGarden
        add(.beam, style, EffectPlace(EffectBasis(upTo: d / l).scaled([radius, l, radius]), at: target))
    }

    public mutating func crown(_ style: EffectStyle, _ x: Float, _ y: Float, _ z: Float, _ s: Float, ry: Float = 0, lean: Float = 0.55) {
        guard s >= 1e-4 else { return }
        add(.crown, style, EffectPlace(at: [x, y, z], rx: -lean) * EffectPlace(at: .zero, ry: ry, size: [s, s * 1.05, s]))
    }

    /// Bits thrown out from a point and pulled down again; `u` is their life 0...1. Without `mesh` they are pictures.
    public mutating func burst(_ style: EffectStyle, _ count: Int, _ x: Float, _ y: Float, _ z: Float, _ u: Float, radius: Float = 0.16,
                               up: Float = 0.16, fall: Float = 0.14, size: Float = 0.014, seed: Int = 0, mesh: EffectMesh? = nil,
                               flat: Float = 1, spin: Float = 9) {
        guard u > 0, u < 1 else { return }
        for i in 0..<count {
            let a = (Float(i) + Fx.rnd(i, seed)) / Float(count) * Fx.tau
            let far = radius * (0.35 + 0.65 * Fx.rnd(i, seed + 1)) * Fx.out(u)
            let px = x + Fx.cosine(a) * far, pz = z + Fx.sine(a) * far
            let rise = up * (0.4 + Fx.rnd(i, seed + 2)) * Fx.out(u)
            let py = max(0.004, y + rise - fall * u * u * 2)
            let k = size * (0.6 + 0.7 * Fx.rnd(i, seed + 3)) * (1 - Fx.inn(u))
            if let mesh {
                add(mesh, style, px, py, pz, size: [k, k * flat, k], rx: spin * u * Fx.rnd(i, seed + 4), ry: a + spin * u,
                    rz: spin * u * Fx.rnd(i, seed + 5))
            } else {
                sprite(style, px, py, pz, k, roll: a + u * 2)
            }
        }
    }

    /// A ring of soft puffs; `u` 0...1.
    public mutating func puffs(_ x: Float, _ z: Float, _ u: Float, _ s: Float = 0.16, color: SIMD3<Float> = FxLook.dust, alpha: Float = 0.8) {
        guard u > 0, u < 1 else { return }
        let style = EffectStyle.picture(.puff, color, alpha * (1 - u)), r = s * 0.5 * Fx.out(u)
        for i in 0..<6 {
            let q = Float(i) / 6 * Fx.tau + 0.4
            sprite(style, x + r * Fx.cosine(q), 0.012 + 0.02 * u, z + r * Fx.sine(q), s * (0.32 + 0.4 * u), roll: q)
        }
    }

    /// Three rings of water running outwards.
    public mutating func waters(_ x: Float, _ z: Float, _ t: Float, from t0: Float, length: Float, radius: Float = 0.34,
                                color: SIMD3<Float> = [0.50, 0.80, 0.92]) {
        for i in 0..<3 {
            let k = Float(i), u = Fx.seg(t, t0 + k * length * 0.16, t0 + length * (0.68 + k * 0.16))
            guard u > 0, u < 1 else { continue }
            flat(.picture(.ripple, color, (20 * (1 - u)).rounded() / 20, add: 0.15), x, z, radius * (0.15 + 0.85 * Fx.out(u)), y: 0.0016 + k * 0.0001)
        }
    }

    /// A pit of dark earth under one square; the square's stone is gone for this frame.
    public mutating func pit(_ stage: inout EffectStage, _ square: Square, depth d: Float = 0.05) {
        let c = stage.xz(square), s = Fx.square
        stage.openSquares.insert(square)
        add(.box, FxLook.earth, c.x, -d - 0.002, c.y, size: [s, 0.004, s])
        add(.box, FxLook.earth, c.x, -d / 2 - 0.006, c.y - s / 2, size: [s, d, 0.004])
        for side: Float in [-1, 1] { add(.box, FxLook.earth, c.x + side * s / 2, -d / 2 - 0.006, c.y, size: [0.004, d, s]) }
    }

    public mutating func twinkle(_ x: Float, _ y: Float, _ z: Float, _ u: Float, _ s: Float = 0.3) {
        guard u > 0, u < 1 else { return }
        sprite(FxLook.rain(.star, 1, add: 0.8), x, y, z, s * Fx.bell(u), roll: 0.2)
    }

    /// A rainbow ring spreading over the stone.
    public mutating func rainbowRing(_ x: Float, _ z: Float, _ u: Float, _ radius: Float, _ alpha: Float = 0.9, y: Float = 0.0016) {
        guard u > 0, u < 1 else { return }
        flat(FxLook.rain(.rainbow, (Fx.clamp(alpha * (1 - u)) * 20).rounded() / 20), x, z, 0.08 + radius * Fx.out(u), y: y)
    }

    /// Prismatic only: the light goes out for the length of a clip and the camera leans in.
    public mutating func duskFall(_ t: Float, _ length: Float, push: Float = 0.03, fadeIn: Float = 0.28, fadeOut: Float = 0.34) {
        dusk = Fx.io(Fx.win(t, 0, length, fadeIn, fadeOut))
        self.push = push * dusk
    }
}
