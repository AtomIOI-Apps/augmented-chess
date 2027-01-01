import CoreGraphics
import Foundation
import RealityKit

/// The soft studio light a `RealityView` adds to every scene without one of its own. `RealityRenderer`
/// adds none, so the same board would come out darker there, with hard shadows.
///
/// Measured, then described by a few lamps and a dim room around them.
enum StudioLight {
    private struct Lamp {
        let direction: SIMD3<Float>
        let brightness: Float
        /// Seen from the board, in radians.
        let radius: Float
    }

    private static let lamps = [
        Lamp(direction: [-0.242, 0.582, 0.776], brightness: 8.92, radius: 0.3699),
        Lamp(direction: [-0.185, 0.619, -0.764], brightness: 5.64, radius: 0.2543),
        Lamp(direction: [0.900, 0.280, 0.340], brightness: 5.2, radius: 0.0668),
        Lamp(direction: [0.910, 0.276, -0.314], brightness: 5.3, radius: 0.0668),
        Lamp(direction: [-0.900, 0.275, 0.333], brightness: 5.3, radius: 0.0618),
        Lamp(direction: [-0.918, 0.262, -0.298], brightness: 5.3, radius: 0.0618),
    ]
    private static let rim: Float = 0.05

    /// Spherical harmonics up to the second order.
    private static func room(_ d: SIMD3<Float>) -> Float {
        let level: Float = 0.2649 - 0.1857 * d.y + 0.0039 * d.z + 0.0171 * d.x
        let mixed: Float = 0.0623 * d.x * d.y + 0.0710 * d.y * d.z - 0.0131 * d.x * d.z
        let square: Float = -0.1277 * (3 * d.z * d.z - 1) - 0.0033 * (d.x * d.x - d.y * d.y)
        return max(0, level + mixed + square)
    }

    private static func brightness(_ direction: SIMD3<Float>) -> Float {
        lamps.reduce(room(direction)) { sum, lamp in
            let angle = acos(min(1, max(-1, simd_dot(direction, simd_normalize(lamp.direction)))))
            return sum + lamp.brightness * min(1, max(0, (lamp.radius - angle) / rim + 0.5))
        }
    }

    @MainActor
    static func make() async throws -> EnvironmentResource? {
        let width = 128, height = 64
        var pixels: [Float] = []
        pixels.reserveCapacity(width * height * 4)
        for row in 0..<height {
            let up = (0.5 - (Float(row) + 0.5) / Float(height)) * .pi
            for column in 0..<width {
                let turn = ((Float(column) + 0.5) / Float(width) - 0.5) * 2 * .pi
                let value = brightness([cos(up) * sin(turn), sin(up), -cos(up) * cos(turn)])
                pixels += [value, value, value, 1]
            }
        }
        let layout = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
            .union(.byteOrder32Little).union(.floatComponents)
        guard let provider = CGDataProvider(data: pixels.withUnsafeBytes { Data($0) } as CFData),
              let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 32, bitsPerPixel: 128,
                                  bytesPerRow: width * 16, space: space, bitmapInfo: layout, provider: provider,
                                  decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return try await EnvironmentResource(equirectangular: image)
    }
}
