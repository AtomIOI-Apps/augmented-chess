import Foundation

/// 32 bytes: position, normal, uv. The 3D board copies these straight into its vertex buffers.
public struct EffectVertex: Equatable, Sendable {
    public var px, py, pz, nx, ny, nz, u, v: Float
}

/// An unpacked mesh.
struct EffectGeometry: Sendable {
    let positions: [SIMD3<Float>], normals: [SIMD3<Float>], uvs: [SIMD2<Float>], indices: [Int]

    static let all: [EffectMesh: EffectGeometry] = Dictionary(uniqueKeysWithValues: EffectMesh.allCases.map { ($0, drawn($0) ?? EffectGeometry($0.packed)) })
    static func of(_ mesh: EffectMesh) -> EffectGeometry { all[mesh]! }

    /// The quad cut where the page's streak picture bends, so that its corners can carry that picture.
    static let streak = EffectGeometry(across: [0, 0.25, 0.36, 0.437, 0.5, 0.563, 0.64, 0.75, 1], along: [0, 0.1, 0.9, 1])

    init(positions: [SIMD3<Float>], normals: [SIMD3<Float>], uvs: [SIMD2<Float>], indices: [Int]) {
        (self.positions, self.normals, self.uvs, self.indices) = (positions, normals, uvs, indices)
    }

    private init(across: [Float], along: [Float]) {
        uvs = along.flatMap { v in across.map { SIMD2($0, v) } }
        positions = uvs.map { SIMD3($0.x - 0.5, $0.y - 0.5, 0) }
        normals = uvs.map { _ in SIMD3(0, 0, 1) }
        let row = across.count
        indices = (0..<along.count - 1).flatMap { y in
            (0..<row - 1).flatMap { x in
                let i = y * row + x
                return [i, i + 1, i + row + 1, i, i + row + 1, i + row]
            }
        }
    }

    private init(_ packed: String) {
        let bytes = [UInt8](Data(base64Encoded: packed) ?? Data())
        func u16(_ i: Int) -> UInt16 { UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8 }
        func i16(_ i: Int) -> Float { Float(Int16(bitPattern: u16(i))) }
        func i8(_ i: Int) -> Float { Float(Int8(bitPattern: bytes[i])) / 127 }
        let count = Int(u16(0)), corners = Int(u16(2))
        let scale = Float(bitPattern: UInt32(u16(4)) | UInt32(u16(6)) << 16) / 32767
        var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = [], t: [SIMD2<Float>] = []
        for k in 0..<count {
            let o = 8 + k * 14
            p.append(SIMD3(i16(o), i16(o + 2), i16(o + 4)) * scale)
            n.append(SIMD3(i8(o + 6), i8(o + 7), i8(o + 8)))
            t.append(SIMD2(Float(u16(o + 10)), Float(u16(o + 12))) / 65535)
        }
        (positions, normals, uvs) = (p, n, t)
        indices = (0..<corners).map { Int(u16(8 + count * 14 + $0 * 2)) }
    }
}

/// One draw: triangles plus the simple material that shows them. Everything the page did in its own
/// shaders (rainbow edge, glint, shaft fall-off, colour wheel) is worked out here per corner and looked
/// up in small ramp pictures, so the board needs only stock materials and Linux tests see it all.
public struct EffectSurface: Sendable {
    public enum Look: Equatable, Sendable {
        /// `fx-atlas`, `fx-glass`, `fx-rainbow`, `fx-beam` in the asset catalog.
        case picture, glass, rainbow, beam
        /// `fx-beam` added in linear values: faint light also shows on pale stone.
        case light
        /// Lit; `painted` takes its colours from `fx-palette`.
        case solid(metal: Float, rough: Float, emissive: SIMD3<Float>, painted: Bool)
    }
    public var look: Look
    public var tint: SIMD3<Float>
    public var opacity: Float
    /// Adds light instead of covering.
    public var additive = false
    public var castsShadow = false
    public var vertices: [EffectVertex] = []
    public var low: SIMD3<Float> = .zero
    public var high: SIMD3<Float> = .zero

    /// The draws of a canvas, back to front.
    public static func surfaces(of canvas: EffectCanvas) -> [EffectSurface] {
        var result: [EffectSurface] = []
        for batch in canvas.batches where !batch.copies.isEmpty {
            let s = batch.style, alpha = min(1, s.alpha * batch.fade)
            switch s.kind {
            case .solid:
                var one = EffectSurface(look: .solid(metal: s.metal, rough: s.rough, emissive: s.emissive, painted: s.painted), tint: s.color, opacity: alpha)
                one.castsShadow = s.castsShadow && alpha > 0.6
                one.build(batch.mesh, batch.copies, eye: canvas.eye) { _, _, uv in uv }
                // Full stone hides by depth, so the order does not matter: equal looks share a draw.
                if alpha > 0.999, let i = result.firstIndex(where: { $0.look == one.look && $0.tint == one.tint && $0.opacity == one.opacity && $0.castsShadow == one.castsShadow }) {
                    result[i].join(one)
                } else {
                    result.append(one)
                }
            case .picture:
                for (tint, copies) in split(batch) {
                    let row = Float(s.cell.rawValue / 4), column = Float(s.cell.rawValue % 4)
                    paint(.picture, tint: tint, alpha: alpha, add: s.add, batch.mesh, copies, eye: canvas.eye, into: &result) { _, _, uv in
                        let u = Fx.clamp(uv.x, 0.004, 0.996), v = Fx.clamp(uv.y, 0.004, 0.996)
                        // The sheet holds itself twice, the second time mirrored, so it reads the same with v up or down.
                        return SIMD2((column + u) / 4, 1 - (row + 1 - v) / 8)
                    }
                }
            case .beam where s.wheel != nil:
                // Streaks, each in the colour of its direction, one draw to cover and one to add.
                var rays = EffectSurface(look: .rainbow, tint: .one, opacity: alpha * (1 - s.add))
                rays.buildWheel(.streak, batch.copies, eye: canvas.eye, around: s.wheel ?? .zero, hue: s.hue) { _, _, uv in
                    // The page's streak: a narrow bright core, a soft skirt and short soft ends.
                    // The ramp reaches full strength halfway down.
                    let d = min(1, abs(uv.x - 0.5) / 0.488)
                    let across = min(1, Fx.power(1 - d, 2.6 * s.narrow) + (d < 0.13 ? 0.5 : 0))
                    let along = min(1, min(uv.y, 1 - uv.y) * 10)
                    return max(0.005, across * along / 2)
                }
                if rays.opacity > 0.01 { result.append(rays) }
                rays.opacity = alpha * s.add
                rays.additive = true
                if rays.opacity > 0.01 { result.append(rays) }
            case .beam where s.overGarden: result += shaft(batch, alpha, eye: canvas.eye)
            case .beam:
                paint(.beam, tint: s.color, alpha: alpha, add: s.add, batch.mesh, batch.copies, eye: canvas.eye, into: &result) { p, n, uv in
                    let facing = abs(Fx.dot(n, Fx.normal(canvas.eye - p)))
                    return SIMD2(Fx.clamp(facing, 0.01, 0.99), ramp(1 - uv.y))
                }
            case .fog:
                // The page's mist: a thin body that thickens towards the edge, and golden light on the edge.
                func edge(_ p: SIMD3<Float>, _ n: SIMD3<Float>) -> Float {
                    Fx.power(1 - min(1, abs(Fx.dot(n, Fx.normal(canvas.eye - p)))), 1.5)
                }
                var body = EffectSurface(look: .glass, tint: s.color, opacity: alpha)
                body.build(.of(batch.mesh), batch.copies, eye: canvas.eye, sheet: false, frontOnly: true) { p, n, _ in
                    let wisp = 0.5 + 0.5 * Fx.sine(p.y * 44 + p.z * 34) * Fx.sine(p.x * 39)
                    return SIMD2(0.01, ramp(0.62 * edge(p, n) + 0.20 * wisp))
                }
                result.append(body)
                var light = EffectSurface(look: .beam, tint: [1, 0.72, 0.26], opacity: min(1, alpha * 0.95), additive: true)
                light.build(.of(batch.mesh), batch.copies, eye: canvas.eye, sheet: false, frontOnly: true) { p, n, _ in
                    // Along the shaft's brightest line; its fall-off across is undone.
                    SIMD2(Fx.clamp(Fx.power(edge(p, n), 1 / 1.7), 0.01, 0.99), ramp(0.67))
                }
                result.append(light)
            case .crack: result += crack(batch, alpha, eye: canvas.eye)
            case .well: result += wells(batch, alpha, eye: canvas.eye)
            case .glass:
                result += glass(s.grow >= 1 ? .of(batch.mesh) : batch.mesh == .cocoon ? .cocoon(upTo: s.grow) : .of(batch.mesh).cut(upTo: s.grow), batch, alpha, eye: canvas.eye)
            }
        }
        return result
    }

    private mutating func join(_ other: EffectSurface) {
        guard !other.vertices.isEmpty else { return }
        (low, high) = vertices.isEmpty ? (other.low, other.high) : (pointwiseMin(low, other.low), pointwiseMax(high, other.high))
        vertices += other.vertices
    }

    /// Thin glass: a pale body and an adding rainbow edge.
    private static func glass(_ shape: EffectGeometry, _ batch: EffectBatch, _ alpha: Float, eye: SIMD3<Float>) -> [EffectSurface] {
        let s = batch.style, sheet = isSheet(batch.mesh)
        // Over the shining figure inside a cocoon, added colour ends in plain white: there it is laid on.
        let cocoon = batch.mesh == .cocoon, laid = cocoon || s.vivid || s.smoked
        var result: [EffectSurface] = []
        // Coloured petals keep little of the pale body: on the page their glass has no white in it.
        var body = EffectSurface(look: .glass, tint: s.smoked ? s.color * [0.10, 0.10, 0.14] : s.color, opacity: s.wheel == nil ? (s.vivid ? alpha * 0.45 : cocoon ? alpha * 0.6 : alpha) : alpha * 0.1)
        body.build(shape, batch.copies, eye: eye, sheet: sheet) { p, n, _ in
            let g = Glass(p, n, eye: eye)
            return SIMD2(s.sparkle ? Fx.clamp(g.glint, 0.01, 0.99) : 0.01, ramp(g.edge))
        }
        result.append(body)
        if let wheel = s.wheel {
            // Colour laid over a faint glass, so any number of petals stays one draw. Darker and weaker than
            // the page's numbers, because light that is blended and added in linear looks much stronger.
            var tinted = EffectSurface(look: .rainbow, tint: SIMD3(repeating: 0.72), opacity: alpha * 0.62)
            tinted.buildWheel(shape, batch.copies, eye: eye, around: wheel, hue: s.hue, sheet: batch.mesh == .glasspetal) { p, n, _ in
                ramp(0.30 + 0.62 * Glass(p, n, eye: eye).edge)
            }
            result.append(tinted)
        }
        guard s.rim > 0 else { return result }
        var rim = EffectSurface(look: .rainbow, tint: .one, opacity: min(1, alpha * s.rim) * (s.wheel == nil ? 1 : 0.4) * (s.vivid ? 0.9 : 1), additive: !laid)
        rim.build(shape, batch.copies, eye: eye, sheet: sheet) { p, n, _ in
            let g = Glass(p, n, eye: eye)
            // Eight turns fit the ramp; the middle keeps every place on the board inside it.
            let turns = g.edge * 0.85 + s.hue.truncatingRemainder(dividingBy: 1) + Fx.dot(p, [1.9, 2.3, 1.4])
            return SIMD2(Fx.clamp((turns + 3.5) / 8), ramp(s.smoked ? 0.04 + 0.80 * g.edge * g.edge : s.vivid ? 0.42 + 0.56 * g.edge : g.edge))
        }
        result.append(rim)
        return result
    }

    /// The same glass for a shape the board brings along (a chess piece), standing at the origin.
    public static func glass(positions: [SIMD3<Float>], normals: [SIMD3<Float>], indices: [Int], style: EffectStyle, eye: SIMD3<Float>) -> [EffectSurface] {
        let shape = EffectGeometry(positions: positions, normals: normals, uvs: positions.map { _ in .zero }, indices: indices)
        let batch = EffectBatch(mesh: .gem, style: style, fade: 1, copies: [EffectPlace(at: .zero)])
        return glass(shape, batch, min(1, style.alpha), eye: eye)
    }

    /// 0...1 down the first half of a ramp picture; the second half mirrors it.
    static func ramp(_ x: Float) -> Float { 1 - Fx.clamp(x, 0.01, 0.99) / 2 }

    /// Paint and light of one style: a covering layer and an adding layer that together equal the page's blend.
    private static func paint(_ look: Look, tint: SIMD3<Float>, alpha: Float, add: Float, _ mesh: EffectMesh, _ copies: [EffectPlace],
                              eye: SIMD3<Float>, into result: inout [EffectSurface],
                              uv: (SIMD3<Float>, SIMD3<Float>, SIMD2<Float>) -> SIMD2<Float>) {
        var layer = EffectSurface(look: look, tint: tint, opacity: alpha * (1 - add))
        layer.build(mesh, copies, eye: eye, uv: uv)
        if layer.opacity > 0.01 { result.append(layer) }
        layer.opacity = alpha * add
        layer.additive = true
        if layer.opacity > 0.01 { result.append(layer) }
    }

    /// A colour wheel tints each copy by its direction; equal tints share a draw.
    private static func split(_ batch: EffectBatch) -> [(SIMD3<Float>, [EffectPlace])] {
        guard let wheel = batch.style.wheel else { return [(batch.style.color, batch.copies)] }
        var groups: [Int: [EffectPlace]] = [:]
        for copy in batch.copies {
            let turn = Fx.angle(copy.at.z - wheel.y, copy.at.x - wheel.x) / Fx.tau + batch.style.hue
            groups[Int(((turn - turn.rounded(.down)) * 24).rounded()) % 24, default: []].append(copy)
        }
        return groups.sorted { $0.key < $1.key }.map { (Fx.mix(.one, Fx.rainbow(Float($0.key) / 24), 0.72), $0.value) }
    }

    private struct Glass {
        var edge: Float, glint: Float
        static let sun = Fx.normal([-0.42, 0.9, 0.33]), sky = Fx.normal([0.62, 0.62, -0.45])
        init(_ p: SIMD3<Float>, _ normal: SIMD3<Float>, eye: SIMD3<Float>) {
            let v = Fx.normal(eye - p)
            var n = normal, d = Fx.dot(n, v)
            if d < 0 { (n, d) = (n * -1, -d) }
            edge = Fx.power(Fx.clamp(1 - d), 1.6)
            let r = n * (2 * d) - v
            glint = Fx.io(Fx.seg(Fx.dot(r, Self.sun), 0.84, 0.95)) + 0.55 * Fx.io(Fx.seg(Fx.dot(r, Self.sky), 0.82, 0.92))
        }
    }

    /// Colours by direction around a point, per copy, so that no copy crosses the seam of the wheel.
    private mutating func buildWheel(_ g: EffectGeometry, _ copies: [EffectPlace], eye: SIMD3<Float>, around wheel: SIMD2<Float>, hue: Float,
                                     sheet: Bool = false, strength: (SIMD3<Float>, SIMD3<Float>, SIMD2<Float>) -> Float) {
        let points = g.positions, middle = points.reduce(.zero, +) / Float(max(points.count, 1))
        (low, high) = (SIMD3(repeating: .infinity), SIMD3(repeating: -.infinity))
        for copy in copies {
            let c = copy.basis(middle) + copy.at, x = c.x - wheel.x, z = c.z - wheel.y
            let own = Fx.angle(z, x) / Fx.tau
            var one = self
            one.build(g, [copy], eye: eye, sheet: sheet) { p, n, uv in
                let px = p.x - wheel.x, pz = p.z - wheel.y
                let off = Fx.angle(x * pz - z * px, x * px + z * pz) / Fx.tau
                let turns = own + Fx.clamp(off, -0.12, 0.12) + hue.truncatingRemainder(dividingBy: 1)
                return SIMD2(Fx.clamp((turns + 3.5) / 8), strength(p, n, uv))
            }
            vertices += one.vertices
            (low, high) = (pointwiseMin(low, one.low), pointwiseMax(high, one.high))
        }
    }

    private mutating func build(_ mesh: EffectMesh, _ copies: [EffectPlace], eye: SIMD3<Float>,
                                uv: (SIMD3<Float>, SIMD3<Float>, SIMD2<Float>) -> SIMD2<Float>) {
        build(.of(mesh), copies, eye: eye, sheet: Self.isSheet(mesh), uv: uv)
    }

    /// Single sheets show their light side to the viewer from both sides.
    private static func isSheet(_ mesh: EffectMesh) -> Bool { [.petal, .glasspetal, .wing, .daisy, .plum].contains(mesh) }

    mutating func build(_ g: EffectGeometry, _ copies: [EffectPlace], eye: SIMD3<Float>, sheet: Bool, frontOnly: Bool = false,
                                uv: (SIMD3<Float>, SIMD3<Float>, SIMD2<Float>) -> SIMD2<Float>) {
        vertices.removeAll(keepingCapacity: true)
        vertices.reserveCapacity(copies.count * g.indices.count)
        (low, high) = (SIMD3(repeating: .infinity), SIMD3(repeating: -.infinity))
        var corners: [EffectVertex] = []
        for copy in copies {
            let b = copy.basis
            let inverse = EffectBasis(x: b.x / max(1e-12, Fx.dot(b.x, b.x)), y: b.y / max(1e-12, Fx.dot(b.y, b.y)), z: b.z / max(1e-12, Fx.dot(b.z, b.z)))
            corners.removeAll(keepingCapacity: true)
            for i in g.positions.indices {
                let p = b(g.positions[i]) + copy.at
                var n = Fx.normal(inverse(g.normals[i]))
                if sheet, Fx.dot(n, eye - p) < 0 { n *= -1 }
                let t = uv(p, n, g.uvs[i])
                (low, high) = (pointwiseMin(low, p), pointwiseMax(high, p))
                corners.append(EffectVertex(px: p.x, py: p.y, pz: p.z, nx: n.x, ny: n.y, nz: n.z, u: t.x, v: t.y))
            }
            guard frontOnly else {
                for i in g.indices { vertices.append(corners[i]) }
                continue
            }
            // Nothing sorts or hides triangles inside a see-through mesh, so its far side is left out.
            for i in stride(from: 0, to: g.indices.count - 2, by: 3) {
                let (a, b, c) = (corners[g.indices[i]], corners[g.indices[i + 1]], corners[g.indices[i + 2]])
                let p = SIMD3(a.px, a.py, a.pz), u = SIMD3(b.px, b.py, b.pz) - p, v = SIMD3(c.px, c.py, c.pz) - p
                if Fx.dot(Fx.cross(u, v), eye - p) > 0 { vertices += [a, b, c] }
            }
        }
    }
}
