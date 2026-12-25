import ChessCore

/// Shared looks of the Gold cards: warm light, a bent beam, sparks.
extension FxLook {
    public static let sun: SIMD3<Float> = [1, 0.80, 0.36]
}

/// A way through several corners; `u` runs 0...1 at even speed.
public struct EffectBend: Sendable {
    public let corners: [SIMD3<Float>]
    private let marks: [Float]

    public init(_ corners: [SIMD3<Float>]) {
        self.corners = corners
        marks = corners.indices.dropFirst().reduce(into: [0]) { $0.append($0[$1 - 1] + Fx.length(corners[$1] - corners[$1 - 1])) }
    }

    /// Where on the way a corner lies, 0...1.
    public func share(_ corner: Int) -> Float { marks[corner] / max(marks[marks.count - 1], 1e-6) }

    public func callAsFunction(_ u: Float) -> SIMD3<Float> {
        let d = Fx.clamp(u) * marks[marks.count - 1]
        var i = 1
        while i < corners.count - 1, marks[i] < d { i += 1 }
        return Fx.mix(corners[i - 1], corners[i], (d - marks[i - 1]) / max(marks[i] - marks[i - 1], 1e-6))
    }
}

extension EffectCanvas {
    /// Gold only: warm light for the length of a clip; the camera may lean in a little.
    public mutating func glowWarm(_ t: Float, _ length: Float, _ amount: Float = 1, push: Float = 0.015) {
        let w = Fx.io(Fx.win(t, 0, length, 0.18, 0.28))
        (warm, self.push) = (amount * w, push * w)
    }

    /// A straight streak per stretch of the way, from `a` to `b` of its length.
    public mutating func bentRay(_ style: EffectStyle, _ way: EffectBend, from a: Float = 0, to b: Float, width: Float) {
        func flat(_ p: SIMD3<Float>, _ q: SIMD3<Float>) -> Float { Fx.length([p.x - q.x, 0, p.z - q.z]) }
        for i in way.corners.indices.dropFirst() {
            let start = way.corners[i - 1], end = way.corners[i], whole = flat(start, end)
            var low: SIMD3<Float>?, high: SIMD3<Float>?
            for k in 0...48 {
                let u = Float(k) / 48
                guard u >= a, u <= b else { continue }
                let q = way(u)
                guard flat(q, start) + flat(q, end) < whole + 1e-5 else { continue }
                if low == nil { low = q }
                high = q
            }
            if let low, let high { ray(style, from: low, to: high, width: width) }
        }
    }

    public mutating func spark(_ at: SIMD3<Float>, _ u: Float, _ s: Float = 0.1) {
        guard u > 0, u < 1 else { return }
        sprite(.picture(.star, [1, 0.95, 0.8], add: 0.5), at.x, at.y, at.z, s * Fx.bell(u), roll: 0.2)
    }
}
