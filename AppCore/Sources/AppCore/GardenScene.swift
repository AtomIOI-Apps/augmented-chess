import Foundation

// The chess garden behind the Play tab: camera path, projection and object placement.
// Pure math in world units (x right, y up, z into the garden); the app only draws it.

public struct GardenCamera: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double
    /// Screen height of the horizon, as a fraction of the view height from the top.
    public var horizon: Double
    /// Radians, positive clockwise.
    public var roll: Double
    /// Gate opening, 0 (closed) to 1.
    public var gate: Double

    public init(x: Double, y: Double, z: Double, horizon: Double, roll: Double, gate: Double) {
        self.x = x
        self.y = y
        self.z = z
        self.horizon = horizon
        self.roll = roll
        self.gate = gate
    }
}

/// The path from the closed gate to the chess table.
public enum GardenFlight {
    public static let duration: TimeInterval = 2.3

    /// How far along the flight `time` is, 0...1. `nil` (at rest) is 0.
    public static func progress(at time: TimeInterval?) -> Double {
        guard let time, time > 0 else { return 0 }
        return GardenMath.clamp(time / duration)
    }

    /// - Parameters:
    ///   - time: seconds since the flight started, or `nil` at rest (slight sway).
    ///   - idle: a running clock that drives the sway at rest; 0 holds the camera still.
    public static func camera(at time: TimeInterval?, idle: TimeInterval) -> GardenCamera {
        typealias M = GardenMath
        let resting = (time ?? -1) < 0
        let e = progress(at: time)
        let go = e <= 0 ? 0 : pow(M.smoothstep(0.1, 1.02, e), 1.25)
        let sway = resting ? sin(idle * 0.35) * 0.1 : sin(e * .pi * 2) * 0.32 * (1 - e)
        let bob = resting ? sin(idle * 0.5) * 0.03 : sin(e * .pi) * 0.35
        let climbing = M.lerp(0.335, 0.5, M.smoothstep(0.05, 0.4, e))
        return GardenCamera(
            x: sway,
            y: M.lerp(1.75, 4.6, M.smoothstep(0.55, 1, e)) + bob,
            z: M.lerp(0, 19.3, go),
            horizon: M.lerp(climbing, 0.13, M.smoothstep(0.6, 1, e)),
            roll: resting ? 0 : sin(e * .pi * 2) * 0.035,
            gate: M.smoothstep(0.02, 0.34, e))
    }
}

public enum GardenMath {
    public static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

    public static func clamp(_ x: Double, _ low: Double = 0, _ high: Double = 1) -> Double {
        max(low, min(high, x))
    }

    public static func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = clamp((x - a) / (b - a))
        return t * t * (3 - 2 * t)
    }
}

/// A point on screen and how far in front of the camera it is.
public struct GardenPoint: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let depth: Double
}

/// A flat sprite standing on the ground, facing the camera. `x` is its centre, `w` and `h` its size.
public struct GardenProp: Equatable, Sendable {
    public let sprite: String
    public let x: Double
    public let z: Double
    public let w: Double
    public let h: Double

    public init(sprite: String, x: Double, z: Double, w: Double, h: Double) {
        self.sprite = sprite
        self.x = x
        self.z = z
        self.w = w
        self.h = h
    }
}

public struct GardenPetal: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let z: Double
    /// Fall speed in units per second.
    public let speed: Double
    public let phase: Double
    public let radius: Double
    public let isWhite: Bool

    /// Falls from y = 6 to the ground and starts over, swinging sideways.
    public func position(at time: TimeInterval) -> (x: Double, y: Double) {
        let fallen = (y - time * speed).truncatingRemainder(dividingBy: 6)
        return (x + sin(time + phase) * 0.3, fallen < 0 ? fallen + 6 : fallen)
    }
}

/// A patch of tree shade on the ground.
public struct GardenDapple: Equatable, Sendable {
    public let x: Double
    public let z: Double
    public let radius: Double
}

/// Park-Miller generator, so every launch draws the same garden.
public struct GardenRandom: Sendable {
    private var seed: Int64

    public init(seed: Int64 = 7) {
        self.seed = max(1, seed % 2_147_483_647)
    }

    /// Uniform in 0..<1.
    public mutating func next() -> Double {
        seed = (seed * 16_807) % 2_147_483_647
        return Double(seed) / 2_147_483_647
    }

    public mutating func next(_ low: Double, _ high: Double) -> Double {
        low + next() * (high - low)
    }
}

public enum GardenScene {
    /// The view height the focal length was tuned at.
    public static let referenceHeight: Double = 852
    public static let focalLength: Double = 560
    /// Nothing closer to the camera than this is drawn.
    public static let minimumDepth: Double = 0.35
    /// The picture is drawn slightly enlarged about its centre so a rolled camera shows no edges.
    public static let overscan: Double = 1.05

    public static let gateZ: Double = 6.95
    /// The gate's arch stands just behind the doors and is drawn over them.
    public static let archZ: Double = 7
    /// Each gate door is hinged at x = plus or minus this.
    public static let gateHalfWidth: Double = 1.98
    public static let gateHeight: Double = 4.2
    public static let tableZ: Double = 24
    /// Height of the chess table's playing surface.
    public static let tableTop: Double = 1.02
    public static let tableSquare: Double = 0.36

    /// `nil` when the point is behind the camera or too close to it.
    public static func project(x: Double, y: Double, z: Double,
                               camera: GardenCamera, size: CGSize) -> GardenPoint? {
        let depth = z - camera.z
        guard depth >= minimumDepth else { return nil }
        let width = Double(size.width), height = Double(size.height)
        let f = focalLength * height / referenceHeight
        return GardenPoint(x: width / 2 + f * (x - camera.x) / depth,
                           y: camera.horizon * height + f * (camera.y - y) / depth,
                           depth: depth)
    }

    /// Every standing sprite, far to near (the drawing order).
    public static let props: [GardenProp] = makeProps()

    public static let dapples: [GardenDapple] = makeDapples(seed: 7)

    public static let petals: [GardenPetal] = makePetals(seed: 11)

    public static func makeDapples(seed: Int64) -> [GardenDapple] {
        var random = GardenRandom(seed: seed)
        return (0..<90).map { _ in
            let x = random.next(-3.4, 3.4)
            let z = random.next(1, 27)
            return GardenDapple(x: x, z: z, radius: random.next(0.12, 0.42))
        }
    }

    public static func makePetals(seed: Int64) -> [GardenPetal] {
        var random = GardenRandom(seed: seed)
        return (0..<110).map { _ in
            let x = random.next(-5, 5)
            let y = random.next(0, 6)
            let z = random.next(1, 27)
            let speed = random.next(0.15, 0.45)
            let phase = random.next(0, 6)
            let isWhite = random.next() < 0.6
            return GardenPetal(x: x, y: y, z: z, speed: speed, phase: phase,
                               radius: random.next(0.025, 0.055), isWhite: isWhite)
        }
    }

    private static func makeProps() -> [GardenProp] {
        var list: [GardenProp] = []
        func add(_ sprite: String, _ x: Double, _ z: Double, _ w: Double, _ h: Double) {
            list.append(GardenProp(sprite: "garden-" + sprite, x: x, z: z, w: w, h: h))
        }

        add("trees", 0, 37, 46, 15)

        // The two topiary rows down the path, with hedges behind them.
        let left = ["pawn", "knight", "rook", "bishop", "king", "pawn", "knight"]
        let right = ["pawn", "bishop", "king", "knight", "rook", "bishop", "pawn"]
        for i in 0..<left.count {
            let z = 9.5 + Double(i) * 2.6
            let far = z > 15 ? "2" : ""  // hazier copy
            add(left[i] + far, -2.75, z, 1.7, 2.9)
            add(right[i] + far, 2.75, z + 0.6, 1.7, 2.9)
            add("hedge" + far, -6.1, z + 1, 5.4, 2.5)
            add("hedge" + far, 6.1, z + 1.2, 5.4, 2.5)
        }

        add("hedge", -6.3, 7.2, 5.8, 2.9)
        add("hedge", 6.3, 7.2, 5.8, 2.9)
        add("arch", 0, archZ, 6.2, 6.2)
        add("arch2", 0, 17.4, 6.2, 6.2)
        add("hedge2", 0, 31.5, 9.5, 3.3)
        add("hedge2", -8.8, 31.4, 9.5, 3.3)
        add("hedge2", 8.8, 31.4, 9.5, 3.3)
        add("knight2", -1.5, 30.6, 1.7, 2.9)
        add("knight2", 1.5, 30.6, 1.7, 2.9)
        add("knight", -1.27, 4.7, 1.0, 1.7)
        add("king", 1.27, 4.7, 1.0, 1.7)

        for z in stride(from: 5.6, to: 30, by: 1.55) {
            add("border", -2.25, z, 1.0, 0.62)
            add("border", 2.25, z, 1.0, 0.62)
        }

        // Ties keep the order above.
        return list.enumerated()
            .sorted { $0.element.z != $1.element.z ? $0.element.z > $1.element.z : $0.offset < $1.offset }
            .map(\.element)
    }
}
