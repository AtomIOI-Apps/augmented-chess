import ChessCore

/// Small maths shared by all effects. Same input, same picture, on every device.
public enum Fx {
    /// One square of the board.
    public static let square: Float = 0.12
    public static let tau: Float = .pi * 2

    public static func clamp(_ x: Float, _ a: Float = 0, _ b: Float = 1) -> Float { max(a, min(b, x)) }
    public static func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
    public static func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> { a + (b - a) * t }
    /// 0 before `a`, 1 after `b`, straight in between.
    public static func seg(_ t: Float, _ a: Float, _ b: Float) -> Float { clamp((t - a) / (b - a)) }
    /// Ease in and out / out / in.
    public static func io(_ x: Float) -> Float { x * x * (3 - 2 * x) }
    public static func out(_ x: Float) -> Float { let r = 1 - x; return 1 - r * r * r }
    public static func inn(_ x: Float) -> Float { x * x * x }
    /// Overshoots a little before it settles on 1.
    public static func back(_ x: Float) -> Float {
        if x <= 0 { return 0 }
        let r = x - 1
        return 1 + 2.70158 * r * r * r + 1.70158 * r * r
    }
    /// 0, up to 1 in the middle, back to 0.
    public static func bell(_ x: Float) -> Float { sine(.pi * clamp(x)) }
    /// Open between `a` and `b`, fading over `i` at the start and `o` at the end.
    public static func win(_ t: Float, _ a: Float, _ b: Float, _ i: Float, _ o: Float) -> Float {
        min(seg(t, a, a + i), 1 - seg(t, b - o, b))
    }

    /// Seeded number in 0..<1.
    public static func rnd(_ i: Int, _ k: Int = 0) -> Float {
        var h = UInt32(truncatingIfNeeded: i + 1) &* 374_761_393 &+ UInt32(truncatingIfNeeded: k + 7) &* 668_265_263
        h = (h ^ (h >> 13)) &* 1_274_126_177
        return Float(Double(h ^ (h >> 16)) / 4_294_967_296)
    }

    /// Rainbow colour at `x` turns.
    public static func rainbow(_ x: Float) -> SIMD3<Float> {
        let shift = SIMD3<Float>(0, 0.33, 0.67)
        var c = SIMD3<Float>()
        for i in 0..<3 { c[i] = 0.5 + 0.5 * cosine(tau * (x + shift[i])) }
        return c
    }

    public static func hue(_ h: Float, _ l: Float = 1) -> SIMD3<Float> {
        (SIMD3(repeating: 0.28) + rainbow(h) * 0.72) * l
    }

    public static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }
    public static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }
    public static func length(_ a: SIMD3<Float>) -> Float { dot(a, a).squareRoot() }
    public static func normal(_ a: SIMD3<Float>) -> SIMD3<Float> {
        let l = length(a)
        return l > 1e-9 ? a / l : SIMD3(0, 1, 0)
    }
}

/// Three axes: a rotation, or a rotation with a size baked in.
public struct EffectBasis: Equatable, Sendable {
    public var x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>
    public static let identity = EffectBasis(x: [1, 0, 0], y: [0, 1, 0], z: [0, 0, 1])

    public init(x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>) { (self.x, self.y, self.z) = (x, y, z) }

    /// Turns about z, then x, then y.
    public init(rx: Float, ry: Float, rz: Float) {
        let a = EffectBasis(x: [Fx.cosine(ry), 0, -Fx.sine(ry)], y: [0, 1, 0], z: [Fx.sine(ry), 0, Fx.cosine(ry)])
        let b = EffectBasis(x: [1, 0, 0], y: [0, Fx.cosine(rx), Fx.sine(rx)], z: [0, -Fx.sine(rx), Fx.cosine(rx)])
        let c = EffectBasis(x: [Fx.cosine(rz), Fx.sine(rz), 0], y: [-Fx.sine(rz), Fx.cosine(rz), 0], z: [0, 0, 1])
        self = a * b * c
    }

    /// The shortest turn that takes "up" to `direction` (unit length).
    public init(upTo direction: SIMD3<Float>) {
        let d = direction, k = 1 + d.y
        guard k > 1e-6 else { self.init(x: [1, 0, 0], y: [0, -1, 0], z: [0, 0, -1]); return }
        self.init(x: [1 - d.x * d.x / k, -d.x, -d.x * d.z / k], y: d, z: [-d.x * d.z / k, -d.z, 1 - d.z * d.z / k])
    }

    public func callAsFunction(_ v: SIMD3<Float>) -> SIMD3<Float> { x * v.x + y * v.y + z * v.z }
    public static func * (a: EffectBasis, b: EffectBasis) -> EffectBasis { EffectBasis(x: a(b.x), y: a(b.y), z: a(b.z)) }
    public func scaled(_ s: SIMD3<Float>) -> EffectBasis { EffectBasis(x: x * s.x, y: y * s.y, z: z * s.z) }
}

/// Where one copy of a mesh stands.
public struct EffectPlace: Equatable, Sendable {
    public var basis: EffectBasis
    public var at: SIMD3<Float>
    public init(_ basis: EffectBasis = .identity, at: SIMD3<Float> = .zero) { (self.basis, self.at) = (basis, at) }
    public init(at: SIMD3<Float>, rx: Float = 0, ry: Float = 0, rz: Float = 0, size: SIMD3<Float> = .one) {
        self.init(EffectBasis(rx: rx, ry: ry, rz: rz).scaled(size), at: at)
    }
    public static func * (a: EffectPlace, b: EffectPlace) -> EffectPlace { EffectPlace(a.basis * b.basis, at: a.basis(b.at) + a.at) }
}

/// Cells of the picture sheet `fx-atlas`, in order. (`wing`, `blob`, `dial` serve later cards.)
public enum EffectCell: Int, Sendable {
    case glow, core, dew, ripple, puff, streak, spectrum, star, wing, blob, shoe, rainbow, fan, drop, dust, dial
}

/// How a swarm looks. All copies with an equal style are drawn together, so vary place and size
/// from copy to copy, never colour or opacity.
public struct EffectStyle: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// A flat picture that glows (`add` 0 = paint, 1 = pure light).
        case picture
        /// Lit like the pieces.
        case solid
        /// Thin glass with a rainbow edge.
        case glass
        /// A soft shaft of light.
        case beam
        /// Thin mist with a golden edge: a piece that is not there.
        case fog
        /// A split in the stone with light in it; `grow` opens it, `rim` is its light.
        case crack
        /// The deep under a missing square; `rim` is the light on its broken edge.
        case well
    }
    public var kind: Kind
    public var cell: EffectCell = .glow
    public var color: SIMD3<Float> = .one
    public var alpha: Float = 1
    public var add: Float = 0
    public var metal: Float = 0
    public var rough: Float = 0.6
    public var emissive: SIMD3<Float> = .zero
    /// Glass: strength of the rainbow edge, where its colours start, and the glint.
    public var rim: Float = 1
    public var hue: Float = 0
    public var sparkle = true
    /// Glass whose colours are laid on instead of added. Added in linear light over a pale piece they end in plain white.
    public var vivid = false
    /// Glass over a black piece: a dark body, and colour only towards the edge, so that the piece stays black.
    public var smoked = false
    /// Glass that grows from its foot (the cocoon, the armour): the share that is there.
    public var grow: Float = 1
    /// Above 1 the skirt of coloured streaks is thinner.
    public var narrow: Float = 1
    /// Rainbow colours by direction around this point (x, z).
    public var wheel: SIMD2<Float>?
    /// Loose bits: halved in Calm, left out while move markers show.
    public var flying = false
    /// Colours come from the mesh itself (daisy, plum).
    public var painted = false
    public var castsShadow = true
    /// A shaft that also crosses the open garden behind the board, as strong there as over the board.
    public var overGarden = false

    public static func picture(_ cell: EffectCell, _ color: SIMD3<Float> = .one, _ alpha: Float = 1, add: Float = 0,
                               flying: Bool = false, wheel: SIMD2<Float>? = nil) -> EffectStyle {
        var s = EffectStyle(kind: .picture)
        (s.cell, s.color, s.alpha, s.add, s.flying, s.wheel) = (cell, color, alpha, add, flying, wheel)
        return s
    }
    public static func solid(_ color: SIMD3<Float>, _ alpha: Float = 1, metal: Float = 0, rough: Float = 0.6,
                             emissive: SIMD3<Float> = .zero, flying: Bool = false, painted: Bool = false,
                             castsShadow: Bool = true) -> EffectStyle {
        var s = EffectStyle(kind: .solid)
        (s.color, s.alpha, s.metal, s.rough, s.emissive) = (color, alpha, metal, rough, emissive)
        (s.flying, s.painted, s.castsShadow) = (flying, painted, castsShadow)
        return s
    }
    public static func gold(_ alpha: Float = 1, emissive: SIMD3<Float> = [0.34, 0.21, 0.03], flying: Bool = false) -> EffectStyle {
        .solid([1, 0.80, 0.36], alpha, metal: 0.9, rough: 0.28, emissive: emissive, flying: flying)
    }
    public static func silver(_ alpha: Float = 1, flying: Bool = false) -> EffectStyle {
        .solid([0.88, 0.92, 0.96], alpha, metal: 0.25, rough: 0.3, emissive: [0.20, 0.23, 0.27], flying: flying)
    }
    public static func glass(_ color: SIMD3<Float>, _ alpha: Float = 1, rim: Float = 1, hue: Float = 0, flying: Bool = false) -> EffectStyle {
        var s = EffectStyle(kind: .glass)
        (s.color, s.alpha, s.rim, s.hue, s.flying) = (color, alpha, rim, hue, flying)
        return s
    }
    public static func beam(_ color: SIMD3<Float>, _ alpha: Float = 1, add: Float = 0.75) -> EffectStyle {
        var s = EffectStyle(kind: .beam)
        (s.color, s.alpha, s.add) = (color, alpha, add)
        return s
    }
    public static func fog(_ alpha: Float = 1) -> EffectStyle {
        var s = EffectStyle(kind: .fog)
        (s.color, s.alpha, s.castsShadow) = ([0.98, 0.93, 0.82], 0.62 * alpha, false)
        return s
    }
    public static func crack(grow: Float = 1, _ alpha: Float = 1, glow: Float) -> EffectStyle {
        var s = EffectStyle(kind: .crack)
        (s.grow, s.alpha, s.rim, s.castsShadow) = (grow, alpha, glow, false)
        return s
    }
    public static func well(glow: Float = 1) -> EffectStyle {
        var s = EffectStyle(kind: .well)
        (s.rim, s.castsShadow) = (glow, false)
        return s
    }
    public func faded(_ k: Float) -> EffectStyle { var s = self; s.alpha *= k; return s }

    private init(kind: Kind) { self.kind = kind }
}

public struct EffectBatch: Equatable, Sendable {
    public let mesh: EffectMesh
    public let style: EffectStyle
    /// Fade of the whole canvas when this was drawn.
    public let fade: Float
    public var copies: [EffectPlace] = []
}

public struct EffectLight: Equatable, Sendable {
    public var color: SIMD3<Float>
    /// Page units, about 0.05 to 0.1.
    public var power: Float
    public var at: SIMD3<Float>
}

/// A gold coin with a number, lying flat and upright for the viewer.
public struct EffectNumber: Equatable, Sendable {
    /// Across, at scale 1.
    public static let width: Float = 0.0613
    public var value: Int
    public var at: SIMD3<Float>
    public var scale: Float = 1
    public var alpha: Float = 1
}

/// One frame. A clip draws everything again for its moment `t`; nothing is remembered.
/// Coordinates: the viewer sits at +z, y is up, the board centre is 0, lengths as on the 3D board.
public struct EffectCanvas: Sendable {
    public static let copyLimit = 160

    public private(set) var batches: [EffectBatch] = []
    public private(set) var lights: [EffectLight] = []
    public private(set) var flyingCount = 0
    public private(set) var figures: [EffectFigure] = []
    public private(set) var numbers: [EffectNumber] = []
    /// Missing squares whose deep is drawn here.
    public internal(set) var holes: Set<Square> = []
    private var skipped = 0

    /// Sudden dusk (Prismatic) and warm light (Gold), 0...1; back to 0 by the end of a clip.
    public var dusk: Float = 0
    public var warm: Float = 0
    /// Camera: share of the way in, and shake 0...1.
    public var push: Float = 0
    public var shake: Float = 0
    /// Turns the sunlight, and with it every shadow, around the board.
    public var sun: Float = 0
    /// Fades everything drawn after it is set.
    public var fade: Float = 1

    public let calm: Bool
    public let reduceMotion: Bool
    /// Squares (x, z) with a move marker: looks there step back so the markers stay readable.
    public let markers: [SIMD2<Float>]
    public let eye: SIMD3<Float>
    private let facing: EffectBasis

    public init(eye: SIMD3<Float> = [0, 3.545396, 1.328283], pitch: Float = 1.221730, turn: Float = 0, calm: Bool = false,
                reduceMotion: Bool = false, markers: [SIMD2<Float>] = []) {
        (self.eye, self.calm, self.reduceMotion, self.markers) = (eye, calm, reduceMotion, markers)
        facing = EffectBasis(rx: -pitch, ry: turn, rz: 0)
    }

    // MARK: Drawing

    public mutating func add(_ mesh: EffectMesh, _ style: EffectStyle, _ place: EffectPlace) {
        guard style.alpha * fade >= 0.004 else { return }
        if style.flying {
            if reduceMotion || !markers.isEmpty { return }
            if calm {
                skipped += 1
                if skipped % 2 == 0 { return }
            }
        }
        let index: Int
        if let known = batches.lastIndex(where: { $0.mesh == mesh && $0.fade == fade && $0.style == style }) {
            index = known
        } else {
            index = batches.count
            batches.append(EffectBatch(mesh: mesh, style: style, fade: fade))
        }
        guard batches[index].copies.count < Self.copyLimit else { return }
        batches[index].copies.append(place)
        if style.flying { flyingCount += 1 }
    }

    public mutating func add(_ mesh: EffectMesh, _ style: EffectStyle, _ x: Float, _ y: Float, _ z: Float, size s: SIMD3<Float>,
                             rx: Float = 0, ry: Float = 0, rz: Float = 0) {
        if abs(s.x) < 1e-5 || abs(s.y) < 1e-6 { return }
        add(mesh, style, EffectPlace(at: [x, y, z], rx: rx, ry: ry, rz: rz, size: s))
    }

    public mutating func add(_ mesh: EffectMesh, _ style: EffectStyle, _ x: Float, _ y: Float, _ z: Float, _ s: Float,
                             rx: Float = 0, ry: Float = 0, rz: Float = 0) {
        if abs(s) < 1e-4 { return }
        add(mesh, style, EffectPlace(at: [x, y, z], rx: rx, ry: ry, rz: rz, size: SIMD3(repeating: s)))
    }

    public mutating func figure(_ figure: EffectFigure) {
        var figure = figure
        figure.alpha *= fade
        if figure.alpha >= 0.004, figure.scale > 1e-4 { figures.append(figure) }
    }

    public mutating func number(_ number: EffectNumber) {
        var number = number
        number.alpha *= fade
        if number.alpha >= 0.004 { numbers.append(number) }
    }

    /// A picture that faces the viewer.
    public mutating func sprite(_ style: EffectStyle, _ x: Float, _ y: Float, _ z: Float, _ s: Float, roll: Float = 0) {
        if abs(s) < 1e-4 { return }
        let turn = facing * EffectBasis(rx: 0, ry: 0, rz: roll)
        add(.quad, style, EffectPlace(turn.scaled(SIMD3(repeating: s)), at: [x, y, z]))
    }

    /// A picture lying on the board.
    public mutating func flat(_ style: EffectStyle, _ x: Float, _ z: Float, _ s: Float, turn: Float = 0, y: Float = 0.0012) {
        if abs(s) < 1e-4 { return }
        add(.quad, style, EffectPlace(at: [x, y, z], rx: -.pi / 2, ry: turn, size: SIMD3(repeating: s)))
    }

    /// A streak from `a` to `b` whose flat side always faces the viewer.
    public mutating func ray(_ style: EffectStyle, from a: SIMD3<Float>, to b: SIMD3<Float>, width: Float) {
        let d = b - a, l = Fx.length(d)
        guard l >= 1e-4, width >= 1e-5 else { return }
        let y = d / l, middle = (a + b) / 2
        let x = Fx.normal(Fx.cross(y, Fx.normal(eye - middle)))
        add(.quad, style, EffectPlace(EffectBasis(x: x * width, y: y * l, z: Fx.cross(x, y)), at: middle))
    }

    /// A chain of short rods along `path(u)`: threads, vines, roots. `radius` gets u.
    public mutating func tube(_ style: EffectStyle, from u0: Float, to u1: Float, steps: Int = 10, mesh: EffectMesh = .rod,
                              radius: (Float) -> Float, path: (Float) -> SIMD3<Float>) {
        guard u1 - u0 >= 1e-3 else { return }
        var a = path(u0)
        for i in 1...steps {
            let b = path(Fx.lerp(u0, u1, Float(i) / Float(steps)))
            let r = radius(Fx.lerp(u0, u1, (Float(i) - 0.5) / Float(steps)))
            let d = b - a, l = Fx.length(d)
            if l > 1e-6, r > 1e-5 {
                add(mesh, style, EffectPlace(EffectBasis(upTo: d / l).scaled([r, l + r * 0.7, r]), at: (a + b) / 2))
            }
            a = b
        }
    }

    /// A band along `path(u)`. `up` fixes its flat side; without it the band faces the viewer.
    public mutating func ribbon(_ style: EffectStyle, from u0: Float, to u1: Float, steps: Int = 24, up: SIMD3<Float>? = nil,
                                width: (Float) -> Float, path: (Float) -> SIMD3<Float>) {
        guard u1 - u0 >= 1e-3 else { return }
        var a = path(u0)
        for i in 1...steps {
            let b = path(Fx.lerp(u0, u1, Float(i) / Float(steps)))
            let w = width(Fx.lerp(u0, u1, (Float(i) - 0.5) / Float(steps)))
            let d = b - a, l = Fx.length(d)
            if l > 1e-6, w > 1e-5 {
                let y = d / l
                let x = Fx.normal(Fx.cross(y, up ?? Fx.normal(eye - a)))
                add(.strip, style, EffectPlace(EffectBasis(x: x * w, y: y * (l * 1.06), z: Fx.cross(x, y)), at: (a + b) / 2))
            }
            a = b
        }
    }

    public mutating func halo(_ color: SIMD3<Float>, _ alpha: Float, _ x: Float, _ y: Float, _ z: Float, _ s: Float, add: Float = 1) {
        sprite(.picture(.glow, color, alpha, add: add), x, y, z, s)
    }

    /// At most two small lamps, none in Calm or with Reduce Motion.
    public mutating func light(_ color: SIMD3<Float>, _ power: Float, _ x: Float, _ y: Float, _ z: Float) {
        guard !calm, !reduceMotion, lights.count < 2, power > 0.001 else { return }
        lights.append(EffectLight(color: color, power: power, at: [x, y, z]))
    }

    /// 0.3 on a square with a move marker, else 1.
    public func dim(_ x: Float, _ z: Float) -> Float {
        markers.contains { abs($0.x - x) < 0.055 && abs($0.y - z) < 0.055 } ? 0.3 : 1
    }

    // MARK: Frame bookkeeping (the director's side)

    /// Ends one clip's turn on a shared canvas and returns the mood it asked for.
    public mutating func takeMood() -> EffectMood {
        var mood = EffectMood(dusk: dusk, warm: warm, push: push, shake: shake, sun: sun)
        if calm || reduceMotion { (mood.dusk, mood.warm, mood.sun) = (0, 0, 0) }
        if reduceMotion { (mood.push, mood.shake) = (0, 0) }
        (dusk, warm, push, shake, sun, fade) = (0, 0, 0, 0, 0, 1)
        return mood
    }

    public var triangleCount: Int { batches.reduce(0) { $0 + $1.copies.count * EffectGeometry.of($1.mesh).indices.count / 3 } }
}

/// Light and camera for one frame.
public struct EffectMood: Equatable, Sendable {
    public var dusk: Float = 0, warm: Float = 0, push: Float = 0, shake: Float = 0, sun: Float = 0
    public init(dusk: Float = 0, warm: Float = 0, push: Float = 0, shake: Float = 0, sun: Float = 0) {
        (self.dusk, self.warm, self.push, self.shake, self.sun) = (dusk, warm, push, shake, sun)
    }
    public func strongest(_ o: EffectMood) -> EffectMood {
        EffectMood(dusk: max(dusk, o.dusk), warm: max(warm, o.warm), push: max(push, o.push), shake: max(shake, o.shake),
                   sun: abs(sun) > abs(o.sun) ? sun : o.sun)
    }
}
