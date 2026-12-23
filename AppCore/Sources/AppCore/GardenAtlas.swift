import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// How the path and the lawn are packed into the one image the floor shader can read
/// (`garden-floor`), and how endless ground wraps onto it. `GardenFloor.metal` repeats
/// `region` and `coordinate`; everything else reaches it as arguments.
///
/// Each texture is stored at three sizes, one below the other, because the shader gets no mipmaps.
/// Every copy is surrounded by a gutter that continues the pattern, so filtering at a tile's
/// edge reads the right neighbours and shows no seam.
public enum GardenAtlas {
    public struct Tile: Equatable, Sendable {
        /// Top-left texel and size of the full-size copy.
        public let x: Double
        public let y: Double
        public let width: Double
        public let height: Double
        /// World units covered before the pattern repeats.
        public let worldWidth: Double
        public let worldDepth: Double
    }

    public static let width: Double = 1312
    public static let height: Double = 2148
    public static let gutter: Double = 8
    /// Each level is a quarter of the size of the one before.
    public static let levels = 3

    /// Four slabs wide, eight deep.
    public static let path = Tile(x: 8, y: 8, width: 640, height: 1600, worldWidth: 3.26, worldDepth: 6.4)
    public static let lawn = Tile(x: 664, y: 8, width: 640, height: 640, worldWidth: 3.2, worldDepth: 3.2)

    /// Where a level of a tile sits in the atlas, in texels, without its gutter.
    public static func region(of tile: Tile, level: Int) -> CGRect {
        let shrink = 1 / Double(1 << (2 * level))
        let above = tile.height * (1 - shrink) * 4 / 3 + 2 * gutter * Double(level)
        return CGRect(x: tile.x, y: tile.y + above, width: tile.width * shrink, height: tile.height * shrink)
    }

    /// Position inside the repeating pattern, 0..<1, also for negative input.
    public static func wrap(_ u: Double) -> Double { u - u.rounded(.down) }

    /// Atlas position in texels for pattern coordinates `u`, `v` (1 is one repeat).
    public static func coordinate(of tile: Tile, u: Double, v: Double, level: Int) -> (x: Double, y: Double) {
        let area = region(of: tile, level: level)
        return (Double(area.minX) + wrap(u) * Double(area.width),
                Double(area.minY) + wrap(v) * Double(area.height))
    }

    /// The (fractional) level to read when one screen pixel covers this many full-size texels.
    public static func level(texelsPerPixel: Double) -> Double {
        GardenMath.clamp(0.5 * log2(max(texelsPerPixel, 1)), 0, Double(levels - 1))
    }
}
