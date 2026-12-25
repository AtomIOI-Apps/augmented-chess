/// A shaft of light that crosses the board and the garden behind it.
///
/// The board view is see-through beside the board. Over the board, added light joins the stone in linear
/// values; beside it, the view is laid on the garden in display values, where the same light looks far
/// stronger. One draw for both therefore ends in a hard step at the board's edge. So the shaft is cut along
/// that edge, as the eye sees it, and each part gets the strength that looks like the page.
extension EffectSurface {
    /// Half the wooden frame's width, and the height of its top.
    static let boardEdge: Float = 0.54, boardTop: Float = -0.004
    /// The page's shaft also covers part of the garden, which keeps its blue as it was. Taken off the light instead.
    private static let coveredGarden: SIMD3<Float> = [0.17, 0.17, 0.25]
    /// Measured against the page's picture, at the edge of the board and halfway up the garden.
    private static let boardShare: Float = 1.07, gardenShare: Float = 0.5
    /// Added in linear values, the page's colour comes out too deep; this much white brings it back.
    private static let paler: Float = 0.2
    /// The shaft starts this far up its own fall-off, so that its light still shows on the stone at its foot.
    private static let foot: Float = 0.05

    static func shaft(_ batch: EffectBatch, _ alpha: Float, eye: SIMD3<Float>) -> [EffectSurface] {
        var board = EffectSurface(look: .light, tint: Fx.mix(batch.style.color, .one, paler), opacity: alpha * boardShare, additive: true)
        var garden = EffectSurface(look: .beam, tint: pointwiseMax(batch.style.color - coveredGarden, .zero), opacity: alpha * gardenShare, additive: true)
        // One side of the shaft only: two layers would add up in linear values and come out too strong again.
        var whole = board
        whole.build(.of(batch.mesh), batch.copies, eye: eye, sheet: false, frontOnly: true) { p, n, uv in
            SIMD2(Fx.clamp(abs(Fx.dot(n, Fx.normal(eye - p))), 0.01, 0.99), ramp((1 - uv.y) * (1 - foot)))
        }
        // Left, right and back edge of the frame, each as the plane through the eye; positive is inside.
        let e = boardEdge, corners: [SIMD3<Float>] = [[-e, boardTop, e], [-e, boardTop, -e], [e, boardTop, -e], [e, boardTop, e]]
        var inside = whole.vertices, outside: [EffectVertex] = []
        for i in 0..<3 {
            let normal = Fx.normal(Fx.cross(corners[i] - eye, corners[i + 1] - eye))
            let sides = split(inside) { Fx.dot(normal, SIMD3($0.px, $0.py, $0.pz) - eye) }
            inside = sides.above
            outside += sides.below
        }
        board.take(inside)
        garden.take(outside)
        return [garden, board].filter { !$0.vertices.isEmpty && $0.opacity > 0.01 }
    }

    private mutating func take(_ vertices: [EffectVertex]) {
        self.vertices = vertices
        let points = vertices.map { SIMD3($0.px, $0.py, $0.pz) }
        low = points.reduce(SIMD3(repeating: .infinity)) { pointwiseMin($0, $1) }
        high = points.reduce(SIMD3(repeating: -.infinity)) { pointwiseMax($0, $1) }
    }

    /// Cuts triangles along the zero line of `height`.
    private static func split(_ triangles: [EffectVertex], _ height: (EffectVertex) -> Float) -> (above: [EffectVertex], below: [EffectVertex]) {
        var above: [EffectVertex] = [], below: [EffectVertex] = []
        for i in stride(from: 0, to: triangles.count - 2, by: 3) {
            var up: [EffectVertex] = [], down: [EffectVertex] = []
            for j in 0..<3 {
                let a = triangles[i + j], b = triangles[i + (j + 1) % 3], ha = height(a), hb = height(b)
                if ha >= 0 { up.append(a) } else { down.append(a) }
                guard (ha >= 0) != (hb >= 0) else { continue }
                let cut = a.mixed(with: b, ha / (ha - hb))
                up.append(cut)
                down.append(cut)
            }
            for k in 1..<max(1, up.count - 1) { above += [up[0], up[k], up[k + 1]] }
            for k in 1..<max(1, down.count - 1) { below += [down[0], down[k], down[k + 1]] }
        }
        return (above, below)
    }
}

private extension EffectVertex {
    func mixed(with b: EffectVertex, _ t: Float) -> EffectVertex {
        func mix(_ part: KeyPath<EffectVertex, Float>) -> Float { self[keyPath: part] + (b[keyPath: part] - self[keyPath: part]) * t }
        return EffectVertex(px: mix(\.px), py: mix(\.py), pz: mix(\.pz), nx: mix(\.nx), ny: mix(\.ny), nz: mix(\.nz), u: mix(\.u), v: mix(\.v))
    }
}
