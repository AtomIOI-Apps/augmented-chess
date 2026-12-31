import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Where the player sits during a match. The garden's last flight frame and the 3D board's own camera
/// both come from here, so the board stands exactly on the drawn table.
public struct GardenSeat: Equatable, Sendable {
    /// How the seat looks at the table.
    public enum Framing: Equatable, Sendable {
        /// A match: high above the table and close, so the table runs off the sides.
        case match
        /// The whole table is in view: the loop on a card's page.
        case fitted
        /// The same view, higher on the screen: the review's panel is taller than what is above the board.
        case review

        /// Every piece of a set-up game can be seen in full from this high.
        public var pitchDegrees: Double { self == .match ? 77 : 70 }
        /// Vertical field of view of the 3D board's camera.
        public var fieldOfViewDegrees: Double { self == .match ? 32 : 40 }
        /// The table's front edge fills this much of the view's width...
        var tableWidth: Double { self == .match ? 1.10 : 384.0 / 393 }
        /// ...but no more than this share of the height, so the table clears the HUD on short, wide screens.
        var tableWidthOfHeight: Double { self == .match ? 0.62 : 0.46 }

        /// Screen height of the board's centre, as a fraction of the view's height.
        public func boardCentre(size: CGSize) -> Double {
            switch self {
            case .match: break
            case .fitted: return 415.0 / 852
            case .review: return 0.453
            }
            // Between a short and a tall phone; the short one has less room above the board.
            let short = 667.0 / 375, tall = 852.0 / 393
            let shape = Double(size.height) / max(1, Double(size.width))
            return GardenMath.lerp(320.0 / 667, 424.0 / 852, GardenMath.clamp((shape - short) / (tall - short)))
        }
    }

    /// Garden units per board unit.
    public static let boardScale: Double = 3

    public let framing: Framing
    public let y: Double
    public let z: Double
    /// As drawn by the garden, before `GardenScene.overscan`.
    public let focal: Double

    public var pitch: Double { framing.pitchDegrees * .pi / 180 }

    public init(size: CGSize, framing: Framing = .match) {
        self.framing = framing
        let pitch = framing.pitchDegrees * .pi / 180
        let s = sin(pitch), c = cos(pitch)
        let height = max(1, Double(size.height))
        // Lengths on screen are in units of the view height.
        let lens = 0.5 / tan(framing.fieldOfViewDegrees * .pi / 360)
        let width = max(0.01, min(framing.tableWidth * Double(size.width) / height, framing.tableWidthOfHeight))
        let half = GardenScene.tableHalfWidth
        let lift = GardenScene.boardSurface - GardenScene.tableTop
        let depth = lens * 2 * half / width + half * c - lift * s
        let up = (0.5 - framing.boardCentre(size: size)) / lens * depth
        y = GardenScene.boardSurface - (up * c - depth * s)
        z = GardenScene.tableZ - (up * s + depth * c)
        focal = lens * GardenScene.referenceHeight / GardenScene.overscan
    }

    /// The camera in the 3D board's space: origin in the middle of the squares, +z towards the player.
    public var boardCamera: (y: Double, z: Double) {
        ((y - GardenScene.boardSurface) / Self.boardScale, (GardenScene.tableZ - z) / Self.boardScale)
    }

    /// Middle of a square in the 3D board's space, as the viewer sits.
    public static func squareCentre(file: Int, rank: Int, flipped: Bool = false) -> (x: Double, z: Double) {
        let side = flipped ? -1.0 : 1.0
        return (side * (Double(file) - 3.5) * 0.12, side * (3.5 - Double(rank)) * 0.12)
    }

    /// How the drawn table changes while the 3D camera goes `fraction` of the way to a point on the
    /// squares. Exact for everything level with the squares.
    public static func closeUp(boardX: Double, boardZ: Double, by fraction: Double, size: CGSize,
                               framing: Framing = .match) -> CloseUp {
        guard let p = screenPoint(boardX: boardX, boardZ: boardZ, size: size, framing: framing) else { return .none }
        let height = Double(size.height)
        let lens = 0.5 / tan(framing.fieldOfViewDegrees * .pi / 360) * height
        let pitch = framing.pitchDegrees * .pi / 180
        let x = p.x * Double(size.width), y = p.y * height
        // The board's plane as the camera sees it; the camera only moves, it does not turn.
        let slope = -cos(pitch) / lens
        let level = cos(pitch) * height / 2 / lens - sin(pitch)
        let share = fraction / (slope * y + level)
        return CloseUp(x: x, y: y, slope: slope * share, level: level * share)
    }

    /// A perspective change of the picture, in points of the view.
    public struct CloseUp: Equatable, Sendable {
        public static let none = CloseUp(x: 0, y: 0, slope: 0, level: 0)
        /// The point that keeps its place.
        public let x: Double
        public let y: Double
        /// A point (px, py) is pulled away from (x, y) by the amount slope * py + level.
        public let slope: Double
        public let level: Double

        public func apply(x px: Double, y py: Double) -> (x: Double, y: Double) {
            let pull = slope * py + level
            return ((px - x * pull) / (1 - pull), (py - y * pull) / (1 - pull))
        }
    }

    /// The table's front rim on screen, as a fraction of the view's height.
    public static func rimY(size: CGSize, framing: Framing = .match) -> Double? {
        screenPoint(boardX: 0, boardZ: GardenScene.tableHalfWidth / boardScale, size: size, framing: framing)?.y
    }

    /// Where a point on the squares (in the 3D board's space), or `height` above them, appears, as fractions of the view.
    public static func screenPoint(boardX: Double, boardZ: Double, height: Double = 0, size: CGSize,
                                   framing: Framing = .match, look: BoardLook = .rest) -> (x: Double, y: Double)? {
        if !look.isRest {
            return BoardLens(size: size, framing: framing).screen(boardX, height, boardZ, look: look)
        }
        let camera = GardenFlight.camera(at: GardenFlight.duration, idle: 0, size: size, framing: framing)
        guard size.width > 0, size.height > 0,
              let p = GardenScene.project(x: boardX * boardScale, y: GardenScene.boardSurface + height * boardScale,
                                          z: GardenScene.tableZ - boardZ * boardScale,
                                          camera: camera, size: size) else { return nil }
        let drawn = GardenScene.rolled(x: p.x, y: p.y, roll: 0, size: size)
        return (drawn.x / Double(size.width), drawn.y / Double(size.height))
    }
}

extension GardenCamera {
    /// Where this camera is in the 3D board's space: origin in the middle of the squares, +z towards the player.
    public var onBoard: (x: Double, y: Double, z: Double) {
        (x / GardenSeat.boardScale,
         (y - GardenScene.boardSurface) / GardenSeat.boardScale,
         (GardenScene.tableZ - z) / GardenSeat.boardScale)
    }

    /// Vertical field of view of a picture this many times as high as the view, with the same centre.
    public func fieldOfViewDegrees(heights: Double = 1) -> Double {
        2 * atan(heights / 2 * GardenScene.referenceHeight / focal) * 180 / .pi
    }
}
