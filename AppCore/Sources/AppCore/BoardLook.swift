import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Panning and zooming the 3D board. The camera keeps the seat's tilt and only travels, so whatever is
// under a finger can stay there exactly. Lengths are in the 3D board's space (a square is 0.12 wide).

/// Where the player has moved the camera to from the seat.
public struct BoardLook: Equatable, Sendable {
    public static let rest = BoardLook()

    /// The point of the squares that stands where the middle of the board is at rest.
    public var x: Double
    public var z: Double
    /// 1 at the seat; at 2 the camera hangs at half the height.
    public var zoom: Double

    public init(x: Double = 0, z: Double = 0, zoom: Double = 1) {
        self.x = x
        self.z = z
        self.zoom = zoom
    }

    public var isRest: Bool { self == .rest }
}

/// The numbers that make up the feel.
public struct BoardLookFeel: Equatable, Sendable {
    public static let standard = BoardLookFeel()

    public var maxZoom = 3.0
    /// The view may show this much of the table around the middle: the squares end at 0.48, the frame at 0.54.
    public var reach = 0.54
    /// How far a pull goes past the limits, as a share of the zoom and in board lengths at zoom 1.
    public var zoomGive = 0.18
    public var panGive = 0.14
    /// How quickly a flick runs out, per second.
    public var friction = 4.0
    /// How quickly the view springs back inside its limits.
    public var spring = 16.0
    /// Fastest flick, in board lengths per second at zoom 1.
    public var topSpeed = 4.0
    /// Let go below this zoom, the camera returns to the seat.
    public var homeZoom = 1.08
    public var glide: TimeInterval = 0.45

    public init() {}

    /// Furthest place of the look at a zoom: none at the seat, where the whole board is in view.
    public func limit(zoom: Double) -> Double { reach * max(0, 1 - 1 / zoom) }
}

/// The camera above the board as a function of the look.
struct BoardLens: Equatable {
    private let size: CGSize
    private let lens: Double
    private let s: Double
    private let c: Double
    private let height: Double
    private let middle: (x: Double, z: Double)

    static func == (a: BoardLens, b: BoardLens) -> Bool { a.size == b.size && a.lens == b.lens && a.height == b.height }

    init(size: CGSize, framing: GardenSeat.Framing) {
        let seat = GardenSeat(size: size, framing: framing)
        self.size = size
        lens = 0.5 / tan(framing.fieldOfViewDegrees * .pi / 360)
        s = sin(seat.pitch)
        c = cos(seat.pitch)
        height = seat.boardCamera.y
        middle = (0, -seat.boardCamera.z / seat.boardCamera.y)
    }

    /// Where the camera hangs. Exactly the seat for the look at rest.
    func camera(_ look: BoardLook) -> (x: Double, y: Double, z: Double) {
        let h = height / look.zoom
        return (look.x, h, look.z - h * middle.z)
    }

    /// Sideways way of the line of sight through a point of the view (in points), per unit it falls.
    private func ray(_ p: CGPoint) -> (x: Double, z: Double) {
        let tall = max(1, Double(size.height))
        let u = (Double(p.x) - Double(size.width) / 2) / tall / lens
        let v = (0.5 - Double(p.y) / tall) / lens
        // Never up to the horizon.
        let fall = max(0.25, s - v * c)
        return (u / fall, -(v * s + c) / fall)
    }

    /// The point on the squares seen at a point of the view.
    func boardPoint(_ p: CGPoint, look: BoardLook) -> (x: Double, z: Double) {
        let at = camera(look), way = ray(p)
        return (at.x + at.y * way.x, at.z + at.y * way.z)
    }

    /// The place of a look with this zoom that shows `point` at `p`.
    func place(of point: (x: Double, z: Double), at p: CGPoint, zoom: Double) -> (x: Double, z: Double) {
        let h = height / zoom, way = ray(p)
        return (point.x - h * way.x, point.z - h * (way.z - middle.z))
    }
}

/// The look over time: it follows the fingers, runs on after a flick, springs back inside its limits
/// and glides home.
public struct BoardLookMotion: Sendable {
    private enum Phase: Equatable {
        case still, held, coasting
        case gliding(from: BoardLook, time: TimeInterval)
    }

    public private(set) var look = BoardLook.rest
    public let feel: BoardLookFeel
    private var phase = Phase.still
    private var velocity = (x: 0.0, z: 0.0)
    private var zoomVelocity = 0.0

    public init(feel: BoardLookFeel = .standard) {
        self.feel = feel
    }

    /// `step` has to be called for every frame.
    public var isMoving: Bool { phase != .still && phase != .held }

    /// Fingers took hold: everything stops.
    public mutating func grab() {
        phase = .held
        velocity = (0, 0)
        zoomVelocity = 0
    }

    /// The middle of the fingers went from `a` to `b` and their distance changed by the factor `spread`.
    public mutating func drag(from a: CGPoint, to b: CGPoint, spread: Double = 1, size: CGSize,
                              framing: GardenSeat.Framing = .match) {
        guard phase == .held, spread.isFinite, spread > 0 else { return }
        let lens = BoardLens(size: size, framing: framing)
        let held = lens.boardPoint(a, look: look)
        var next = look
        next.zoom = pulledZoom(by: spread)
        let place = lens.place(of: held, at: b, zoom: next.zoom)
        next.x = pulled(look.x, to: place.x, zoom: next.zoom)
        next.z = pulled(look.z, to: place.z, zoom: next.zoom)
        look = next
    }

    /// The fingers left the glass at `p`, moving by `speed` points a second.
    public mutating func release(at p: CGPoint, speed: CGPoint = .zero, size: CGSize,
                                 framing: GardenSeat.Framing = .match, reduceMotion: Bool = false) {
        guard phase == .held else { return }
        if look.zoom < feel.homeZoom { return goHome(reduceMotion: reduceMotion) }
        if reduceMotion {
            look = inside(look)
            phase = .still
            return
        }
        let lens = BoardLens(size: size, framing: framing)
        let moment = 0.01
        let ahead = CGPoint(x: Double(p.x) + Double(speed.x) * moment, y: Double(p.y) + Double(speed.y) * moment)
        let now = lens.boardPoint(p, look: look), then = lens.boardPoint(ahead, look: look)
        var v = (x: (now.x - then.x) / moment, z: (now.z - then.z) / moment)
        let fast = (v.x * v.x + v.z * v.z).squareRoot(), top = feel.topSpeed / look.zoom
        if fast > top { v = (v.x * top / fast, v.z * top / fast) }
        velocity = v
        phase = .coasting
    }

    public mutating func goHome(reduceMotion: Bool = false) {
        velocity = (0, 0)
        zoomVelocity = 0
        if look.isRest || reduceMotion {
            look = .rest
            phase = .still
        } else {
            phase = .gliding(from: look, time: 0)
        }
    }

    public mutating func step(_ seconds: TimeInterval) {
        // A long pause between two frames must not throw the view about.
        let dt = GardenMath.clamp(seconds, 0, 1.0 / 20)
        switch phase {
        case .still, .held:
            return
        case .gliding(let from, let time):
            let now = time + dt
            guard now < feel.glide else {
                look = .rest
                phase = .still
                return
            }
            phase = .gliding(from: from, time: now)
            // The camera travels in a straight line.
            let t = GardenMath.smoothstep(0, feel.glide, now)
            look = BoardLook(x: from.x * (1 - t), z: from.z * (1 - t),
                             zoom: 1 / GardenMath.lerp(1 / from.zoom, 1, t))
        case .coasting:
            coast(dt)
        }
    }

    private mutating func coast(_ dt: Double) {
        var depth = log(look.zoom)
        spring(&depth, &zoomVelocity, to: GardenMath.clamp(depth, 0, log(feel.maxZoom)), dt)
        look.zoom = exp(depth)
        let limit = feel.limit(zoom: look.zoom)
        run(&look.x, &velocity.x, limit: limit, dt)
        run(&look.z, &velocity.z, limit: limit, dt)
        let end = inside(look), near = 0.0005 / look.zoom
        if abs(velocity.x) + abs(velocity.z) < 0.01 / look.zoom, abs(zoomVelocity) < 0.01,
           abs(end.x - look.x) < near, abs(end.z - look.z) < near, abs(end.zoom - look.zoom) < 0.001 {
            look = end
            phase = .still
        }
    }

    private func run(_ value: inout Double, _ speed: inout Double, limit: Double, _ dt: Double) {
        let end = GardenMath.clamp(value, -limit, limit)
        if value == end {
            value += speed * (1 - exp(-feel.friction * dt)) / feel.friction
            speed *= exp(-feel.friction * dt)
        } else {
            spring(&value, &speed, to: end, dt)
        }
    }

    /// Critically damped, worked out exactly: the frame rate does not change the way it moves.
    private func spring(_ value: inout Double, _ speed: inout Double, to end: Double, _ dt: Double) {
        let off = value - end
        guard off != 0 || speed != 0 else { return }
        let w = feel.spring, pull = speed + w * off, fade = exp(-w * dt)
        value = end + (off + pull * dt) * fade
        speed = (speed - w * pull * dt) * fade
    }

    private func inside(_ look: BoardLook) -> BoardLook {
        let zoom = GardenMath.clamp(look.zoom, 1, feel.maxZoom), limit = feel.limit(zoom: zoom)
        return BoardLook(x: GardenMath.clamp(look.x, -limit, limit), z: GardenMath.clamp(look.z, -limit, limit), zoom: zoom)
    }

    private func pulledZoom(by spread: Double) -> Double {
        let depth = log(look.zoom)
        return exp(resisted(depth, to: depth + log(spread), low: 0, high: log(feel.maxZoom), give: feel.zoomGive))
    }

    private func pulled(_ value: Double, to target: Double, zoom: Double) -> Double {
        let limit = feel.limit(zoom: zoom)
        return resisted(value, to: target, low: -limit, high: limit, give: feel.panGive / zoom)
    }

    /// Free inside the limits; beyond them ever harder to pull, and never further than `give`.
    private func resisted(_ value: Double, to target: Double, low: Double, high: Double, give: Double) -> Double {
        func past(_ way: Double) -> Double { give * way / (way + give) }
        func way(_ past: Double) -> Double { past >= give * 0.999 ? give * 999 : give * past / (give - past) }
        // How far the fingers have pulled, had nothing held against them.
        let free = value > high ? high + way(value - high) : value < low ? low - way(low - value) : value
        let wanted = free + target - value
        return wanted > high ? high + past(wanted - high) : wanted < low ? low - past(low - wanted) : wanted
    }
}

extension GardenCamera {
    /// The camera at the table, moved with the 3D board's.
    public func looking(_ look: BoardLook, size: CGSize, framing: GardenSeat.Framing) -> GardenCamera {
        guard !look.isRest else { return self }
        let at = BoardLens(size: size, framing: framing).camera(look)
        var camera = self
        camera.x = at.x * GardenSeat.boardScale
        camera.y = GardenScene.boardSurface + at.y * GardenSeat.boardScale
        camera.z = GardenScene.tableZ - at.z * GardenSeat.boardScale
        return camera
    }
}

extension GardenSeat {
    /// The camera in the 3D board's space, for any look.
    public static func boardCamera(_ look: BoardLook, size: CGSize, framing: Framing) -> (x: Double, y: Double, z: Double) {
        BoardLens(size: size, framing: framing).camera(look)
    }
}
