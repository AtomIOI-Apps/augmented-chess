import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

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
            z: M.lerp(-1.6, 19.3, go),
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
    public static let gateHalfWidth: Double = 1.68
    public static let gateHeight: Double = 3.64
    public static let tableZ: Double = 24
    /// Height of the chess table's playing surface.
    public static let tableTop: Double = 0.94
    public static let tableSquare: Double = 0.36
    /// The slab around the board: centred on x = 0, from the front edge to the back edge.
    public static let tableHalfWidth: Double = 1.96
    public static let tableFront: Double = tableZ - 0.45
    public static let tableBack: Double = tableZ + 3.4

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

        add("trees", 0, 37, 64, 10.6)

        // The two topiary rows down the path, with hedges behind them.
        let left = ["pawn", "knight", "rook", "queen", "king", "pawn", "knight"]
        let right = ["pawn", "bishop", "king", "knight", "rook", "bishop", "pawn"]
        for i in 0..<left.count {
            let z = 9.5 + Double(i) * 2.6
            let far = z > 15 ? "2" : ""  // hazier copy
            add(left[i] + far, -2.75, z, 1.7, 2.9)
            add(right[i] + far, 2.75, z + 0.6, 1.7, 2.9)
            add("hedge" + far, -7.4, z + 1, 8, 2.2)
            add("hedge" + far, 7.4, z + 1.2, 8, 2.2)
        }

        add("hedge", -7.1, 7.2, 9, 2.45)
        add("hedge", 7.1, 7.2, 9, 2.45)
        add("arch", 0, archZ, 5.5, 6.17)
        add("arch2", 0, 17.4, 5.5, 6.17)
        add("hedge2", 0, 31.5, 11, 3)
        add("hedge2", -10.6, 31.4, 11, 3)
        add("hedge2", 10.6, 31.4, 11, 3)
        add("knight2", -1.5, 30.6, 1.7, 2.9)
        add("queen2", 1.5, 30.6, 1.7, 2.9)
        add("knight", -1.74, 5.2, 1.2, 2.04)
        add("king", 1.74, 5.2, 1.2, 2.04)

        // Flower borders: along the hedges, then along the path.
        for z in stride(from: 1.4, to: 30, by: 1.9) {
            add("border", -3.15, z, 1.5, 0.6)
            add("border", 3.15, z, 1.5, 0.6)
        }
        for z in stride(from: 1.9, to: 30, by: 1.55) {
            add("border", -2.05, z, 1.26, 0.5)
            add("border", 2.05, z, 1.26, 0.5)
        }

        // Ties keep the order above.
        return list.enumerated()
            .sorted { $0.element.z != $1.element.z ? $0.element.z > $1.element.z : $0.offset < $1.offset }
            .map(\.element)
    }
}

// MARK: - What one frame needs

/// A prop as it appears on screen in one frame.
public struct GardenSprite: Sendable {
    public let prop: GardenProp
    public let rect: CGRect
    /// Fades out just before the camera passes it.
    public let opacity: Double
}

extension GardenScene {
    /// The props that touch the screen in this frame, far to near.
    public static func visibleProps(camera: GardenCamera, size: CGSize) -> [GardenSprite] {
        let width = Double(size.width), height = Double(size.height)
        let f = focalLength * height / referenceHeight
        return props.compactMap { prop in
            guard let top = project(x: prop.x, y: prop.h, z: prop.z, camera: camera, size: size) else { return nil }
            let opacity = GardenMath.clamp((top.depth - minimumDepth) / 0.7)
            let k = f / top.depth
            let w = prop.w * k, h = prop.h * k
            let x = top.x - w / 2
            // The margin covers the camera roll.
            guard opacity > 0, x < width + 60, x + w > -60, top.y < height + 60, top.y + h > -60 else { return nil }
            return GardenSprite(prop: prop, rect: CGRect(x: x, y: top.y, width: w, height: h), opacity: opacity)
        }
    }

    /// The table is skipped behind the closed gate and fades in while the gate opens.
    public static func tableOpacity(camera: GardenCamera) -> Double {
        guard tableZ - camera.z >= 0.4 else { return 0 }
        return GardenMath.smoothstep(0, 0.25, camera.gate)
    }

    /// The set-up board, back rank to front rank. Standing at `tableTop`; `h` includes the empty
    /// space above the shorter pieces, because every piece image has the same shape.
    public static let tablePieces: [GardenProp] = {
        let backRank = ["rook", "knight", "bishop", "queen", "king", "bishop", "knight", "rook"]
        var list: [GardenProp] = []
        for row in [7, 6, 1, 0] {
            let side = row > 3 ? "dark" : "light"
            for column in 0..<8 {
                let isPawn = row == 1 || row == 6
                let kind = isPawn ? "pawn" : backRank[column]
                let w = isPawn ? 0.29 : 0.36
                list.append(GardenProp(sprite: "garden-board-\(kind)-\(side)",
                                       x: (Double(column) - 3.5) * tableSquare,
                                       z: tableZ + (Double(row) + 0.4) * tableSquare,
                                       w: w, h: w * 1.7))
            }
        }
        return list
    }()

    // MARK: Camera roll

    /// Where a point of the level picture lands on screen once the camera roll and the
    /// overscan are applied.
    public static func rolled(x: Double, y: Double, roll: Double, size: CGSize) -> (x: Double, y: Double) {
        let cx = Double(size.width) / 2, cy = Double(size.height) / 2
        let dx = (x - cx) * overscan, dy = (y - cy) * overscan
        return (cx + dx * cos(roll) - dy * sin(roll), cy + dx * sin(roll) + dy * cos(roll))
    }

    /// The inverse of `rolled`. The floor and table shaders do the same for every pixel.
    public static func unrolled(x: Double, y: Double, roll: Double, size: CGSize) -> (x: Double, y: Double) {
        let cx = Double(size.width) / 2, cy = Double(size.height) / 2
        let dx = (x - cx) / overscan, dy = (y - cy) / overscan
        return (cx + dx * cos(roll) + dy * sin(roll), cy - dx * sin(roll) + dy * cos(roll))
    }

    /// The point at height `y` in the garden seen at a point of the level picture below the
    /// horizon. The inverse of `project`.
    public static func surfacePoint(screenX: Double, screenY: Double, y: Double,
                                    camera: GardenCamera, size: CGSize) -> (x: Double, z: Double)? {
        let width = Double(size.width), height = Double(size.height)
        let f = focalLength * height / referenceHeight
        let below = screenY - camera.horizon * height
        guard below > 0, camera.y > y else { return nil }
        let depth = f * (camera.y - y) / below
        return (camera.x + (screenX - width / 2) * depth / f, camera.z + depth)
    }
}
