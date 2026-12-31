import ChessCore

extension EffectGeometry {
    /// Where a crack changes across its width: the soft light, the edge of the dark line, the line itself.
    private static let across: [Float] = [0, 0.24, 0.35, 0.65, 0.76, 1]

    private struct Way {
        var points: [SIMD2<Float>], from: Float, to: Float, wide: Float = 1
    }

    /// Bands along lists of points. uv.y runs along the crack and says when it opens; uv.x runs across.
    private static func bands(_ ways: [Way], width: Float) -> EffectGeometry {
        var p: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], indices: [Int] = []
        let row = across.count
        for way in ways {
            let count = way.points.count, tapers = way.wide < 1 || way.to == 1
            for i in 0..<count {
                let a = way.points[max(0, i - 1)], b = way.points[min(count - 1, i + 1)], d = b - a
                let l = max(1e-9, (d.x * d.x + d.y * d.y).squareRoot()), t = Float(i) / Float(count - 1)
                let w = width * way.wide * (1 - 0.75 * t * (tapers ? 1 : 0.4)), first = p.count
                for u in across {
                    let side = w * (1 - 2 * u) / l
                    p.append([way.points[i].x - d.y * side, 0, way.points[i].y + d.x * side])
                    uv.append([u, way.from + (way.to - way.from) * t])
                }
                guard i > 0 else { continue }
                for k in 0..<row - 1 {
                    let old = first - row + k, new = first + k
                    indices += [old, old + 1, new, old + 1, new + 1, new]
                }
            }
        }
        return EffectGeometry(positions: p, normals: Array(repeating: [0, 1, 0], count: p.count), uvs: uv, indices: indices)
    }

    /// The cracks of one square: along the edges of its four parts, with five short branches.
    static func tileCrack() -> EffectGeometry {
        let mid: SIMD2<Float> = [0.43, 0.42], low: SIMD2<Float> = [0.62, 0.61]
        let a = EffectCanvas.jag(mid, [0.44, 0], 1), b = EffectCanvas.jag(mid, [0, 0.36], 2), m = EffectCanvas.jag(mid, low, 3)
        let c = EffectCanvas.jag(low, [1, 0.54], 4), d = EffectCanvas.jag(low, [0.58, 1], 5)
        var ways = [Way(points: m, from: 0, to: 0.25), Way(points: a, from: 0.05, to: 0.75), Way(points: b, from: 0.05, to: 0.8),
                    Way(points: c, from: 0.25, to: 0.95), Way(points: d, from: 0.25, to: 1)]
        func branch(_ start: SIMD2<Float>, _ step: SIMD2<Float>, _ from: Float, _ seed: Int) {
            ways.append(Way(points: EffectCanvas.jag(start, start + step, seed), from: from, to: min(0.98, from + 0.35), wide: 0.55))
        }
        branch(a[2], [0.22, -0.10], 0.35, 6)
        branch(b[3], [-0.02, 0.24], 0.5, 7)
        branch(c[2], [0.10, 0.25], 0.55, 8)
        branch(d[2], [-0.22, 0.10], 0.6, 9)
        branch(b[2], [-0.16, -0.17], 0.4, 10)
        for i in ways.indices { ways[i].points = ways[i].points.map { ($0 - SIMD2(0.5, 0.5)) * Fx.square } }
        return bands(ways, width: 0.0105)
    }

    /// Once around the board, just outside the squares; it starts and ends in front of the viewer.
    static func rimCrack() -> EffectGeometry {
        let count = 176
        let points = (0...count).map { i in
            EffectCanvas.rim(Float(i) / Float(count), out: (Fx.rnd(i % count + 40) - 0.5) * 0.021)
        }
        return bands([Way(points: points, from: 0, to: 1.0001)], width: 0.0088)
    }

    /// Four walls and a floor. What is seen of them depends on the eye: `EffectSurface.wells`.
    static func well() -> EffectGeometry {
        let h = Fx.square / 2, d: Float = 0.6
        var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = [], indices: [Int] = []
        for normal: SIMD3<Float> in [[1, 0, 0], [-1, 0, 0], [0, 0, 1], [0, 0, -1]] {
            let along = Fx.cross([0, 1, 0], normal) * h, base = normal * -h, first = p.count
            p += [base - along, base + along, base - along - SIMD3(0, d, 0), base + along - SIMD3(0, d, 0)]
            n += Array(repeating: normal, count: 4)
            indices += [first, first + 1, first + 2, first + 1, first + 3, first + 2]
        }
        let first = p.count
        p += [[-h, -d, -h], [h, -d, -h], [-h, -d, h], [h, -d, h]]
        n += Array(repeating: [0, 1, 0], count: 4)
        indices += [first, first + 1, first + 2, first + 1, first + 3, first + 2]
        return EffectGeometry(positions: p, normals: n, uvs: p.map { [0.5, -$0.y / d] }, indices: indices)
    }
}

extension EffectSurface {
    /// A dark line with a rainbow in it. Beyond `grow` the stone is still whole.
    static func crack(_ batch: EffectBatch, _ alpha: Float, eye: SIMD3<Float>) -> [EffectSurface] {
        let g = batch.style.grow, glow = batch.style.rim
        func line(_ uv: SIMD2<Float>) -> (dark: Float, light: Float) {
            let left = g - uv.y
            guard left > 0 else { return (0, 0) }
            let e = 1 - abs(uv.x * 2 - 1), tip = Fx.io(Fx.seg(left, 0, 0.05))
            let core = Fx.io(Fx.seg(e, 0.46, 0.70)), skirt = Fx.io(Fx.seg(e, 0, 0.6)) * (1 - core)
            let hot = (1 - Fx.io(Fx.seg(left, 0, 0.12))) * (g < 1 ? 1 : 0)
            // In daylight added light only bleaches the stone, so a weak crack has little of it.
            return (core * Fx.lerp(0.6, 1, tip), Fx.clamp((skirt * (0.15 + 0.4 * min(1, glow)) + core * glow * 0.62) * tip + hot * 0.9 * e))
        }
        // The dark line keeps some of its colour.
        var dark = EffectSurface(look: .rainbow, tint: SIMD3(repeating: 0.26 + 0.2 * min(1, glow)), opacity: min(1, alpha * 1.5))
        dark.build(.of(batch.mesh), batch.copies, eye: eye, sheet: false) { p, _, uv in SIMD2(Fx.clamp((uv.y * 2.4 + p.x * 1.7 + 3.5) / 8), ramp(line(uv).dark)) }
        var light = EffectSurface(look: .rainbow, tint: .one, opacity: alpha, additive: true)
        light.build(.of(batch.mesh), batch.copies, eye: eye, sheet: false) { p, _, uv in
            SIMD2(Fx.clamp((uv.y * 2.4 + p.x * 1.7 + 3.5) / 8), ramp(line(uv).light))
        }
        return [dark, light]
    }

    /// The deep under missing squares: dark walls, a rainbow along the broken edge, stars further down.
    /// Only what the eye sees through its own square is built, so no hole shows through another one,
    /// and it lies at its true depth, so whatever falls is in front of it.
    static func wells(_ batch: EffectBatch, _ alpha: Float, eye: SIMD3<Float>) -> [EffectSurface] {
        let floor: Float = 0.6, h = Fx.square / 2 - 0.0004, glow = batch.style.rim
        var night = EffectSurface(look: .glass, tint: [0.075, 0.042, 0.17], opacity: alpha)
        var light = EffectSurface(look: .rainbow, tint: .one, opacity: alpha, additive: true)
        var stars = EffectSurface(look: .picture, tint: [0.92, 0.92, 1], opacity: alpha, additive: true)

        /// The faint clouds in the dark, on walls and floor alike, fading as it gets deeper.
        func cloud(_ p: SIMD3<Float>) -> SIMD2<Float> {
            let y = -p.y, cloud = 0.5 + 0.5 * Fx.sine(p.x * 31 + y * 17) * Fx.sine(p.z * 27 - y * 23)
            let left = Fx.seg(y, 0.065, 0.14) * Fx.lerp(1, 0.5, Fx.seg(y, 0.2, floor))
            return SIMD2((0.23 + 0.10 * cloud + 3.5) / 8, ramp((0.03 + 0.13 * cloud) * left))
        }

        for copy in batch.copies {
            let c = SIMD2(copy.at.x, copy.at.z), seen = SIMD2(eye.x, eye.z)
            /// How far a point `depth` below an entry point lies further away from the eye.
            func below(_ entry: Float, _ from: Float, _ depth: Float) -> Float { from + (entry - from) * (1 + depth / eye.y) }
            func range(_ axis: Int, _ depth: Float) -> (Float, Float) {
                (max(c[axis] - h, below(c[axis] - h, seen[axis], depth)), min(c[axis] + h, below(c[axis] + h, seen[axis], depth)))
            }
            /// The depth at which a ray through one edge meets the opposite wall.
            func reach(_ axis: Int, wall: Float, edge: Float) -> Float {
                let a = wall - seen[axis], b = edge - seen[axis]
                guard abs(b) > 1e-5, a * b > 0, abs(a) > abs(b) else { return floor }
                return min(floor, eye.y * (a / b - 1))
            }
            for axis in 0...1 {
                let side = 1 - axis
                for sign: Float in [-1, 1] {
                    let wall = c[axis] + sign * h
                    guard (seen[axis] - wall) * sign < 0 else { continue }
                    var beside = c
                    beside[axis] += sign * Fx.square
                    // A neighbour that still stands shows its own stone edge there.
                    let open = batch.copies.contains { abs($0.at.x - beside.x) < 0.01 && abs($0.at.z - beside.y) < 0.01 }
                    let end = min(reach(axis, wall: wall, edge: c[axis] - sign * h),
                                  max(reach(side, wall: c[side] - h, edge: c[side] + h), 0),
                                  max(reach(side, wall: c[side] + h, edge: c[side] - h), 0))
                    var normal = SIMD3<Float>.zero
                    normal[axis == 0 ? 0 : 2] = -sign
                    func point(_ along: Float, _ depth: Float) -> SIMD3<Float> {
                        let (low, high) = range(side, depth), s = Fx.lerp(low, max(low, high), along)
                        return axis == 0 ? [wall, -depth, s] : [s, -depth, wall]
                    }
                    func rows(_ depths: [Float], _ target: inout EffectSurface, _ uv: (SIMD3<Float>, Float) -> SIMD2<Float>) {
                        let steps = depths.filter { $0 < end - 1e-4 } + (end < depths[depths.count - 1] ? [end] : [depths[depths.count - 1]])
                        guard end > depths[0], steps.count > 1 else { return }
                        for i in 1..<steps.count {
                            for k in 0..<4 {
                                let u0 = Float(k) / 4, u1 = Float(k + 1) / 4
                                let corners = [(u0, steps[i - 1]), (u1, steps[i - 1]), (u0, steps[i]), (u1, steps[i])].map { u, y in
                                    let p = point(u, y), t = uv(p, y)
                                    return EffectVertex(px: p.x, py: p.y, pz: p.z, nx: normal.x, ny: 0, nz: normal.z, u: t.x, v: t.y)
                                }
                                for q in [0, 1, 2, 1, 3, 2] { target.vertices.append(corners[q]) }
                            }
                        }
                    }
                    rows([open ? 0 : 0.011, floor], &night) { _, _ in SIMD2(0.01, ramp(1)) }
                    rows([0.012, 0.022, 0.035, 0.050, 0.065], &light) { p, y in
                        let line = Fx.io(1 - Fx.clamp(abs(y - 0.035) / 0.03))
                        return SIMD2((((axis == 0 ? p.z : p.x) * 6.6) + y * 4 + 3.5) / 8, ramp(0.42 * glow * line))
                    }
                    rows([0.065, 0.12, 0.2, 0.32, floor], &light) { p, _ in cloud(p) }
                }
            }
            let (x0, x1) = range(0, floor), (z0, z1) = range(1, floor)
            if x0 < x1, z0 < z1 {
                let p: [SIMD3<Float>] = [[x0, -floor, z0], [x1, -floor, z0], [x0, -floor, z1], [x1, -floor, z1]]
                for q in [0, 1, 2, 1, 3, 2] {
                    night.vertices.append(EffectVertex(px: p[q].x, py: p[q].y, pz: p[q].z, nx: 0, ny: 1, nz: 0, u: 0.01, v: ramp(1)))
                }
                for i in 0..<16 {
                    for (u, v) in [(0, 0), (1, 0), (0, 1), (1, 0), (1, 1), (0, 1)] {
                        let p = SIMD3(Fx.lerp(x0, x1, Float(i % 4 + u) / 4), -floor, Fx.lerp(z0, z1, Float(i / 4 + v) / 4)), t = cloud(p)
                        light.vertices.append(EffectVertex(px: p.x, py: p.y, pz: p.z, nx: 0, ny: 1, nz: 0, u: t.x, v: t.y))
                    }
                }
            }

            let seed = Int((c.x * 100).rounded()) * 31 + Int((c.y * 100).rounded())
            for i in 0..<11 {
                let entry = SIMD3(c.x + (Fx.rnd(i, seed) - 0.5) * 0.106, 0, c.y + (Fx.rnd(i, seed + 1) - 0.5) * 0.106)
                let ray = entry - eye
                var far = floor / eye.y
                for (a, r) in [(entry.x - c.x, ray.x), (entry.z - c.y, ray.z)] where abs(r) > 1e-5 { far = min(far, ((r > 0 ? h : -h) - a) / r) }
                let p = entry + ray * (far * 0.94)
                guard p.y < -0.035 else { continue }
                let toEye = Fx.normal(eye - p), up = Fx.normal(Fx.cross(toEye, [1, 0, 0])), right = Fx.cross(up, toEye)
                let s = 0.0035 + 0.0065 * Fx.rnd(i, seed + 2) * Fx.rnd(i, seed + 3)
                let cell = EffectCell.core.rawValue
                for (u, v) in [(0, 0), (1, 0), (0, 1), (1, 0), (1, 1), (0, 1)] as [(Float, Float)] {
                    let q = p + right * ((u - 0.5) * s * 2) + up * ((v - 0.5) * s * 2)
                    stars.vertices.append(EffectVertex(px: q.x, py: q.y, pz: q.z, nx: toEye.x, ny: toEye.y, nz: toEye.z,
                                                       u: (Float(cell % 4) + Fx.clamp(u, 0.004, 0.996)) / 4,
                                                       v: 1 - (Float(cell / 4) + 1 - Fx.clamp(v, 0.004, 0.996)) / 8))
                }
            }
        }
        // The picture of the dark lets a sixth of what lies behind it through: drawn three times, nothing is left.
        night.vertices += night.vertices + night.vertices
        return [night, light, stars].map { surface in
            var surface = surface
            surface.measure()
            return surface
        }
    }

    private mutating func measure() {
        guard !vertices.isEmpty else { return }
        (low, high) = (SIMD3(repeating: .infinity), SIMD3(repeating: -.infinity))
        for v in vertices { (low, high) = (pointwiseMin(low, [v.px, v.py, v.pz]), pointwiseMax(high, [v.px, v.py, v.pz])) }
    }
}

extension EffectCanvas {
    /// A point on the line around the board, `u` 0...1, `out` away from it.
    static func rim(_ u: Float, out: Float = 0) -> SIMD2<Float> {
        let s = (u * 4 + 0.5).truncatingRemainder(dividingBy: 4), side = Int(s), f = (s - Float(side)) * 2 - 1, r: Float = 0.505
        switch side {
        case 0: return [f * r, r + out]
        case 1: return [r + out, -f * r]
        case 2: return [-f * r, -r - out]
        default: return [-r - out, f * r]
        }
    }

    /// The deep where a square was. The board leaves its flat cap away there.
    mutating func hole(_ stage: EffectStage, _ square: Square, glow: Float = 1) {
        let c = stage.xz(square)
        holes.insert(square)
        add(.well, .well(glow: glow), c.x, 0, c.y, 1)
    }

    /// The lit cracks of a square and the glow under them.
    mutating func cracks(_ stage: EffectStage, _ square: Square, grow: Float = 1, under: Float = 0.45) {
        let c = stage.xz(square), d: Float = dim(c.x, c.y) < 1 ? 0.6 : 1
        if under > 0 { flat(.picture(.glow, [0.62, 0.42, 1], under * d), c.x, c.y, 0.20, y: 0.0009) }
        // Above the tint of the last move, below the marks of the targets.
        add(.crack, .crack(grow: grow, d, glow: 0.9), c.x, 0.0022, c.y, 1)
    }
}
