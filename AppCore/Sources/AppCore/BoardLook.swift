import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Panning and zooming the 3D board. Every movement takes two fingers: a swipe swings the camera
// around the board, a pinch zooms to what is between the fingers, a twist turns it. Lengths are in the 3D board's space (a square is 0.12 wide).

/// Where the player has moved the camera to from the seat.
public struct BoardLook: Equatable, Sendable {
    public static let rest = BoardLook()

    /// The point of the squares that stands where the middle of the board is at rest; the camera turns about it.
    public var x: Double
    public var z: Double
    /// 1 at the seat; at 2 the camera is half as far away.
    public var zoom: Double
    /// Radians the camera has gone around the board, counterclockwise from above.
    public var turn: Double
    /// Radians the camera looks down less steeply than from the seat (negative) or more steeply.
    public var lean: Double

    public init(x: Double = 0, z: Double = 0, zoom: Double = 1, turn: Double = 0, lean: Double = 0) {
        self.x = x
        self.z = z
        self.zoom = zoom
        self.turn = turn
        self.lean = lean
    }

    public var isRest: Bool { self == .rest }
}

/// The numbers that make up the feel.
public struct BoardLookFeel: Equatable, Sendable {
    public static let standard = BoardLookFeel()

    public var minZoom = 0.62
    public var maxZoom = 3.0
    /// The squares end at 0.48, the frame at 0.54.
    public var reach = 0.54
    /// The camera looks down between these angles. Lower, the pieces hide each other.
    public var lowest = 28 * Double.pi / 180
    public var highest = 88 * Double.pi / 180
    /// How far a pull goes past the limits: a share of the zoom, board lengths at zoom 1, radians.
    public var zoomGive = 0.18
    public var panGive = 0.14
    public var leanGive = 0.10
    /// Radians for a swipe across the width of the view, and for one as long up or down.
    public var turnPerWidth = 2.6
    public var leanPerWidth = 1.5
    /// How quickly a flick runs out, per second.
    public var friction = 3.6
    /// How quickly the view springs back inside its limits.
    public var spring = 14.0
    /// Fastest flick, in radians per second.
    public var topTurn = 7.0
    public var glide: TimeInterval = 0.7

    public init() {}

    /// Furthest place of the look at a zoom; at the seat's distance and further off the board is in the middle.
    public func limit(zoom: Double) -> Double { reach * max(0, 1 - 1 / zoom) }
}

/// The camera above the board as a function of the look.
struct BoardLens {
    typealias Vector = (x: Double, y: Double, z: Double)

    private let size: CGSize
    private let lens: Double
    private let pitch: Double
    /// Across and up from the middle of the view to the middle of the board, and how far that is at rest.
    private let middle: Double
    private let distance: Double

    init(size: CGSize, framing: GardenSeat.Framing) {
        let seat = GardenSeat(size: size, framing: framing)
        self.size = size
        lens = 0.5 / tan(framing.fieldOfViewDegrees * .pi / 360)
        pitch = seat.pitch
        // At rest the camera sees the origin of the board along this ray.
        let at = seat.boardCamera, s = sin(pitch), c = cos(pitch)
        middle = (at.z * s - at.y * c) / (at.y * s + at.z * c)
        distance = at.y * s + at.z * c
    }

    func pitch(_ look: BoardLook) -> Double { pitch + look.lean }

    /// A direction of the camera (across, up, ahead 1) in the board's space.
    private func world(_ u: Double, _ v: Double, _ look: BoardLook) -> Vector {
        let s = sin(pitch(look)), c = cos(pitch(look))
        let y = v * c - s, z = -v * s - c
        return (u * cos(look.turn) + z * sin(look.turn), y, z * cos(look.turn) - u * sin(look.turn))
    }

    func camera(_ look: BoardLook) -> Vector {
        let way = world(0, middle, look), far = distance / look.zoom
        return (look.x - way.x * far, -way.y * far, look.z - way.z * far)
    }

    /// The point on the squares seen at a point of the view.
    func boardPoint(_ p: CGPoint, look: BoardLook) -> (x: Double, z: Double) {
        let tall = max(1, Double(size.height))
        let way = world((Double(p.x) - Double(size.width) / 2) / tall / lens, (0.5 - Double(p.y) / tall) / lens, look)
        let at = camera(look)
        // Never up to the horizon.
        let far = at.y / max(0.12, -way.y)
        return (at.x + way.x * far, at.z + way.z * far)
    }

    /// Where the look has to stand for `point` to be seen at `p`; its zoom and angles stay.
    func place(of point: (x: Double, z: Double), at p: CGPoint, look: BoardLook) -> (x: Double, z: Double) {
        let seen = boardPoint(p, look: look)
        return (look.x + point.x - seen.x, look.z + point.z - seen.z)
    }

    /// Where a point of the board's space appears, as fractions of the view.
    func screen(_ x: Double, _ y: Double, _ z: Double, look: BoardLook) -> (x: Double, y: Double)? {
        let at = camera(look), s = sin(pitch(look)), c = cos(pitch(look))
        let dx = x - at.x, dy = y - at.y, dz = z - at.z
        let across = dx * cos(look.turn) - dz * sin(look.turn), back = dx * sin(look.turn) + dz * cos(look.turn)
        let depth = -(dy * s + back * c)
        guard depth > 0.05 else { return nil }
        let shape = Double(size.height) / max(1, Double(size.width))
        return (0.5 + across / depth * lens * shape, 0.5 - (dy * c - back * s) / depth * lens)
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
    /// Per second, for each part of the look (the zoom as its logarithm).
    private var speed = BoardLook(zoom: 0)

    public init(feel: BoardLookFeel = .standard) {
        self.feel = feel
    }

    /// `step` has to be called for every frame.
    public var isMoving: Bool { phase != .still && phase != .held }

    /// Fingers took hold: everything stops.
    public mutating func grab() {
        phase = .held
        speed = BoardLook(zoom: 0)
    }

    /// Puts a held view somewhere, for UI tests.
    public mutating func set(_ value: BoardLook) {
        guard phase == .held else { return }
        look = value
        phase = .still
    }

    /// A swipe from `a` to `b`: the near side of the board goes along with it.
    public mutating func swing(from a: CGPoint, to b: CGPoint, size: CGSize, framing: GardenSeat.Framing = .match) {
        guard phase == .held else { return }
        let way = swung(CGPoint(x: b.x - a.x, y: b.y - a.y), size)
        look.turn += way.turn
        look.lean = resisted(look.lean, to: look.lean + way.lean, leans(framing), give: feel.leanGive)
    }

    /// The distance of the fingers changed by the factor `spread` and the line between them by `twist` (radians,
    /// clockwise on screen); what was under their middle at `a` goes to `b`.
    public mutating func drag(from a: CGPoint, to b: CGPoint, spread: Double = 1, twist: Double = 0, size: CGSize,
                              framing: GardenSeat.Framing = .match) {
        guard phase == .held, spread.isFinite, spread > 0 else { return }
        let lens = BoardLens(size: size, framing: framing)
        let held = lens.boardPoint(a, look: look)
        var next = look
        next.turn += twist
        let depth = log(look.zoom)
        next.zoom = exp(resisted(depth, to: depth + log(spread), zooms, give: feel.zoomGive))
        let place = lens.place(of: held, at: b, look: next)
        next.x = pulled(look.x, to: place.x, zoom: next.zoom)
        next.z = pulled(look.z, to: place.z, zoom: next.zoom)
        look = next
    }

    /// The fingers left the glass, moving by `flick` points a second.
    public mutating func release(flick: CGPoint = .zero, size: CGSize,
                                 framing: GardenSeat.Framing = .match, reduceMotion: Bool = false) {
        guard phase == .held else { return }
        self.framing = framing
        if reduceMotion {
            look = inside(look)
            phase = .still
            return
        }
        let way = swung(flick, size)
        speed.turn = GardenMath.clamp(way.turn, -feel.topTurn, feel.topTurn)
        speed.lean = GardenMath.clamp(way.lean, -feel.topTurn, feel.topTurn)
        phase = .coasting
    }

    public mutating func goHome(reduceMotion: Bool = false) {
        speed = BoardLook(zoom: 0)
        if look.isRest || reduceMotion {
            look = .rest
            phase = .still
        } else {
            // The short way round.
            look.turn = look.turn.remainder(dividingBy: 2 * .pi)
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
            let t = GardenMath.smoothstep(0, feel.glide, now)
            look = BoardLook(x: from.x * (1 - t), z: from.z * (1 - t), zoom: 1 / GardenMath.lerp(1 / from.zoom, 1, t),
                             turn: from.turn * (1 - t), lean: from.lean * (1 - t))
        case .coasting:
            coast(dt)
        }
    }

    private var framing = GardenSeat.Framing.match

    private var zooms: ClosedRange<Double> { log(feel.minZoom)...log(feel.maxZoom) }

    private func leans(_ framing: GardenSeat.Framing) -> ClosedRange<Double> {
        let seat = framing.pitchDegrees * .pi / 180
        return (feel.lowest - seat)...(feel.highest - seat)
    }

    private func swung(_ way: CGPoint, _ size: CGSize) -> (turn: Double, lean: Double) {
        let width = max(1, Double(size.width))
        return (-Double(way.x) / width * feel.turnPerWidth, Double(way.y) / width * feel.leanPerWidth)
    }

    private mutating func coast(_ dt: Double) {
        var depth = log(look.zoom)
        run(&depth, &speed.zoom, within: zooms, dt)
        look.zoom = exp(depth)
        let limit = feel.limit(zoom: look.zoom)
        run(&look.x, &speed.x, within: -limit...limit, dt)
        run(&look.z, &speed.z, within: -limit...limit, dt)
        run(&look.lean, &speed.lean, within: leans(framing), dt)
        run(&look.turn, &speed.turn, within: -Double.infinity...Double.infinity, dt)
        let end = inside(look), near = 0.0005 / look.zoom
        if abs(speed.x) + abs(speed.z) < 0.01 / look.zoom, abs(speed.zoom) + abs(speed.turn) + abs(speed.lean) < 0.01,
           abs(end.x - look.x) < near, abs(end.z - look.z) < near, abs(end.zoom - look.zoom) < 0.001,
           abs(end.lean - look.lean) < 0.0005 {
            look = end
            phase = .still
        }
    }

    private func run(_ value: inout Double, _ speed: inout Double, within: ClosedRange<Double>, _ dt: Double) {
        let end = min(max(value, within.lowerBound), within.upperBound)
        if value == end {
            value += speed * (1 - exp(-feel.friction * dt)) / feel.friction
            speed *= exp(-feel.friction * dt)
        } else {
            // A critically damped spring, worked out exactly: the frame rate does not change the way it moves.
            let off = value - end, w = feel.spring, pull = speed + w * off, fade = exp(-w * dt)
            value = end + (off + pull * dt) * fade
            speed = (speed - w * pull * dt) * fade
        }
    }

    private func inside(_ look: BoardLook) -> BoardLook {
        var look = look
        look.zoom = GardenMath.clamp(look.zoom, feel.minZoom, feel.maxZoom)
        let limit = feel.limit(zoom: look.zoom), leans = leans(framing)
        look.x = GardenMath.clamp(look.x, -limit, limit)
        look.z = GardenMath.clamp(look.z, -limit, limit)
        look.lean = GardenMath.clamp(look.lean, leans.lowerBound, leans.upperBound)
        return look
    }

    private func pulled(_ value: Double, to target: Double, zoom: Double) -> Double {
        let limit = feel.limit(zoom: zoom)
        return resisted(value, to: target, -limit...limit, give: feel.panGive / zoom)
    }

    /// Free inside the limits; beyond them ever harder to pull, and never further than `give`.
    private func resisted(_ value: Double, to target: Double, _ range: ClosedRange<Double>, give: Double) -> Double {
        let low = range.lowerBound, high = range.upperBound
        func past(_ way: Double) -> Double { give * way / (way + give) }
        func way(_ past: Double) -> Double { past >= give * 0.999 ? give * 999 : give * past / (give - past) }
        // How far the fingers have pulled, had nothing held against them.
        let free = value > high ? high + way(value - high) : value < low ? low - way(low - value) : value
        let wanted = free + target - value
        return wanted > high ? high + past(wanted - high) : wanted < low ? low - past(low - wanted) : wanted
    }
}

extension GardenSeat {
    /// The 3D board's camera for any look: where it is, how steeply it looks down and how far it has gone around.
    public static func boardCamera(_ look: BoardLook, size: CGSize, framing: Framing)
        -> (x: Double, y: Double, z: Double, pitch: Double, turn: Double) {
        let lens = BoardLens(size: size, framing: framing), at = lens.camera(look)
        return (at.x, at.y, at.z, lens.pitch(look), look.turn)
    }
}

/// Two fingers never move cleanly: a pinch drifts and a swipe spreads a little. The movement they start
/// with counts at once; the other one joins only when it is clearly meant.
public struct BoardLookFingers: Sendable {
    public struct Step: Equatable, Sendable {
        /// Way of the middle, in points: turns and tilts.
        public var swipe = CGPoint.zero
        public var spread = 1.0
        public var twist = 0.0

        public init(swipe: CGPoint = .zero, spread: Double = 1, twist: Double = 0) {
            (self.swipe, self.spread, self.twist) = (swipe, spread, twist)
        }
    }

    /// What starts a movement, and what joins one that already runs.
    private static let starts = (swipe: 10.0, spread: 0.06, twist: 0.10)
    private static let joins = (swipe: 44.0, spread: 0.22, twist: 0.30)

    public private(set) var swipes = false
    /// A twist can only be made with two fingers apart, like a pinch, so these two go together.
    public private(set) var pinches = false
    private var way = CGPoint.zero
    private var depth = 0.0
    private var angle = 0.0

    public init() {}

    /// What of this step moves the view.
    public mutating func take(_ step: Step) -> Step {
        guard step.spread > 0, step.spread.isFinite else { return Step() }
        let ran = (swipes: swipes, pinches: pinches)
        if !swipes {
            way = CGPoint(x: way.x + step.swipe.x, y: way.y + step.swipe.y)
        }
        if !pinches {
            depth += log(step.spread)
            angle += step.twist
        }
        let far = Double(way.x * way.x + way.y * way.y).squareRoot()
        let asked = (swipe: ran.pinches ? Self.joins.swipe : Self.starts.swipe,
                     spread: ran.swipes ? Self.joins.spread : Self.starts.spread,
                     twist: ran.swipes ? Self.joins.twist : Self.starts.twist)
        // What a movement needed to begin is not counted, so nothing jumps; what it already has beyond that is, or
        // a quick one that comes in a few large steps would be lost.
        func beyond(_ value: Double, _ least: Double) -> Double { value > 0 ? max(0, value - least) : min(0, value + least) }
        let begun = (way: way, depth: depth, angle: angle)
        let swipe = swipes ? 1 : far / asked.swipe
        let pinch = pinches ? 1 : max(abs(depth) / asked.spread, abs(angle) / asked.twist)
        if !ran.swipes, !ran.pinches {
            // The one that is further along wins.
            if max(swipe, pinch) >= 1 { if swipe >= pinch { swipes = true } else { pinches = true } }
            // The other starts again from here.
            if swipes { (depth, angle) = (0, 0) } else if pinches { way = .zero }
        } else {
            if swipe >= 1 { swipes = true }
            if pinch >= 1 { pinches = true }
        }
        var taken = Step()
        if ran.swipes {
            taken.swipe = step.swipe
        } else if swipes, far > 0 {
            let share = max(0, far - asked.swipe) / far
            taken.swipe = CGPoint(x: Double(begun.way.x) * share, y: Double(begun.way.y) * share)
        }
        if ran.pinches {
            (taken.spread, taken.twist) = (step.spread, step.twist)
        } else if pinches {
            (taken.spread, taken.twist) = (exp(beyond(begun.depth, asked.spread)), beyond(begun.angle, asked.twist))
        }
        return taken
    }
}
