import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Where the player sits during a match. The garden's last flight frame and the 3D board's own camera
/// both come from here, so the board stands exactly on the drawn table.
public struct GardenSeat: Equatable, Sendable {
    /// Every piece of a set-up game can be seen in full from this high.
    public static let pitchDegrees: Double = 70
    /// Vertical field of view of the 3D board's camera.
    public static let fieldOfViewDegrees: Double = 40
    /// Garden units per board unit.
    public static let boardScale: Double = 3
    /// The table's front edge fills this much of the view's width...
    static let tableWidth: Double = 384.0 / 393
    /// ...but no more than this share of the height, so the table clears the HUD on short, wide screens.
    static let tableWidthOfHeight: Double = 0.46
    /// Screen height of the board's centre.
    static let boardCentre: Double = 415.0 / 852

    public let y: Double
    public let z: Double
    /// As drawn by the garden, before `GardenScene.overscan`.
    public let focal: Double

    public var pitch: Double { Self.pitchDegrees * .pi / 180 }

    public init(size: CGSize) {
        let pitch = Self.pitchDegrees * .pi / 180
        let s = sin(pitch), c = cos(pitch)
        let height = max(1, Double(size.height))
        // Lengths on screen are in units of the view height.
        let lens = 0.5 / tan(Self.fieldOfViewDegrees * .pi / 360)
        let width = max(0.01, min(Self.tableWidth * Double(size.width) / height, Self.tableWidthOfHeight))
        let half = GardenScene.tableHalfWidth
        let lift = GardenScene.boardSurface - GardenScene.tableTop
        let depth = lens * 2 * half / width + half * c - lift * s
        let up = (0.5 - Self.boardCentre) / lens * depth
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
    public static func closeUp(boardX: Double, boardZ: Double, by fraction: Double, size: CGSize) -> CloseUp {
        guard let p = screenPoint(boardX: boardX, boardZ: boardZ, size: size) else { return .none }
        let height = Double(size.height)
        let lens = 0.5 / tan(fieldOfViewDegrees * .pi / 360) * height
        let pitch = pitchDegrees * .pi / 180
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
    public static func rimY(size: CGSize) -> Double? {
        screenPoint(boardX: 0, boardZ: GardenScene.tableHalfWidth / boardScale, size: size)?.y
    }

    /// Where a point on the squares (in the 3D board's space) appears, as fractions of the view.
    public static func screenPoint(boardX: Double, boardZ: Double, size: CGSize) -> (x: Double, y: Double)? {
        let camera = GardenFlight.camera(at: GardenFlight.duration, idle: 0, size: size)
        guard size.width > 0, size.height > 0,
              let p = GardenScene.project(x: boardX * boardScale, y: GardenScene.boardSurface,
                                          z: GardenScene.tableZ - boardZ * boardScale,
                                          camera: camera, size: size) else { return nil }
        let drawn = GardenScene.rolled(x: p.x, y: p.y, roll: 0, size: size)
        return (drawn.x / Double(size.width), drawn.y / Double(size.height))
    }
}
