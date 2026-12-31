import SwiftUI
import UIKit
import CoreGraphics
import RealityKit
import AppCore

/// Visual palette and materials for each 3D board theme and piece theme.
struct BoardThemeStyle {
    let lightSquare: UIColor
    let darkSquare: UIColor
    let frameColor: UIColor
    let trimGold: UIColor
    let coordinateInk: UIColor
    let backgroundTop: Color
    let backgroundMid: Color
    let backgroundBottom: Color
    let ambientGlow: Color
    let squareRoughness: Float
    let frameRoughness: Float

    static func forTheme(_ theme: BoardTheme) -> BoardThemeStyle {
        switch theme {
        case .courtyard:
            return BoardThemeStyle(
                lightSquare: UIColor(red: 0.867, green: 0.816, blue: 0.706, alpha: 1),
                darkSquare: UIColor(red: 0.322, green: 0.478, blue: 0.384, alpha: 1),
                frameColor: UIColor(red: 0.431, green: 0.275, blue: 0.161, alpha: 1),
                trimGold: UIColor(red: 0.890, green: 0.714, blue: 0.329, alpha: 1),
                coordinateInk: UIColor(red: 0.945, green: 0.886, blue: 0.753, alpha: 1),
                backgroundTop: Color(hex: 0xEFE6D2),
                backgroundMid: Color(hex: 0xE6DBC1),
                backgroundBottom: Color(hex: 0xD7CBB0),
                ambientGlow: Color(hex: 0xFFFDF5),
                squareRoughness: 0.42,
                frameRoughness: 0.46
            )
        case .porcelain:
            return BoardThemeStyle(
                lightSquare: UIColor(red: 0.871, green: 0.890, blue: 0.898, alpha: 1),
                darkSquare: UIColor(red: 0.310, green: 0.412, blue: 0.533, alpha: 1),
                frameColor: UIColor(red: 0.212, green: 0.282, blue: 0.369, alpha: 1),
                trimGold: UIColor(red: 0.851, green: 0.753, blue: 0.541, alpha: 1),
                coordinateInk: UIColor(red: 0.894, green: 0.925, blue: 0.949, alpha: 1),
                backgroundTop: Color(hex: 0xEEF1F4),
                backgroundMid: Color(hex: 0xE1E6EC),
                backgroundBottom: Color(hex: 0xD2D9E2),
                ambientGlow: Color(hex: 0xFFFFFF),
                squareRoughness: 0.28,
                frameRoughness: 0.32
            )
        case .bamboo:
            return BoardThemeStyle(
                lightSquare: UIColor(red: 0.867, green: 0.753, blue: 0.541, alpha: 1),
                darkSquare: UIColor(red: 0.271, green: 0.396, blue: 0.282, alpha: 1),
                frameColor: UIColor(red: 0.365, green: 0.255, blue: 0.165, alpha: 1),
                trimGold: UIColor(red: 0.878, green: 0.706, blue: 0.322, alpha: 1),
                coordinateInk: UIColor(red: 0.945, green: 0.890, blue: 0.769, alpha: 1),
                backgroundTop: Color(hex: 0xE9E4D2),
                backgroundMid: Color(hex: 0xDCE0CE),
                backgroundBottom: Color(hex: 0xCCD4BC),
                ambientGlow: Color(hex: 0xFBF8EC),
                squareRoughness: 0.44,
                frameRoughness: 0.48
            )
        }
    }
}

/// The veil in the theme's colours over the garden of a match, also drawn by the end of the flight.
enum MatchVeil {
    static let opacity: Double = 0.4
    static let glow: Double = 0.45
    static let glowCentre = UnitPoint(x: 0.5, y: 0.28)
    static let glowRadii: ClosedRange<CGFloat> = 20...360
}

/// How one side's pieces look, in 3D and flat.
struct PieceFinish {
    /// Colours of the body, from the deepest fold (0) to a point open to the sky (1).
    let body: [(at: Double, hex: UInt32)]
    let trim: [(at: Double, hex: UInt32)]
    let roughness: Double
    let trimRoughness: Double
    let trimMetal: Double
    let clearcoat: Float
    /// Flat pieces: three steps of the body, two of the trim.
    let flatBody: [Color]
    let flatTrim: [Color]
    let outline: Color
    let detail: Color
    let eye: Color
}

struct PieceThemeStyle {
    let white: PieceFinish
    let black: PieceFinish

    private static let gold: [(at: Double, hex: UInt32)] = [(0, 0x3A2408), (0.35, 0x8A5D1C), (0.8, 0xE0B04A), (1, 0xF4CD6C)]
    private static let flatGold = [Color(hex: 0xF6D884), Color(hex: 0xB98324)]

    static func forTheme(_ theme: PieceTheme) -> PieceThemeStyle { theme == .boxwood ? boxwood : classic }

    /// Ivory against ebony.
    private static let classic = PieceThemeStyle(
        white: PieceFinish(
            body: [(0, 0x6B5138), (0.3, 0xB89A72), (0.65, 0xE9DCC0), (1, 0xFBF4E4)], trim: gold,
            roughness: 0.42, trimRoughness: 0.30, trimMetal: 0.75, clearcoat: 0.25,
            flatBody: [Color(hex: 0xFFFDF6), Color(hex: 0xEADFC8), Color(hex: 0xC3B08C)], flatTrim: flatGold,
            outline: Color(hex: 0x3A2E22), detail: Color(hex: 0x8A7452), eye: Color(hex: 0x3A2E22)
        ),
        black: PieceFinish(
            body: [(0, 0x0C0B0D), (0.35, 0x1D1C20), (0.7, 0x37363C), (1, 0x53525A)], trim: gold,
            roughness: 0.38, trimRoughness: 0.30, trimMetal: 0.75, clearcoat: 0.30,
            flatBody: [Color(hex: 0x6A6872), Color(hex: 0x3A393F), Color(hex: 0x1F1E22)], flatTrim: flatGold,
            outline: Color(hex: 0x0E0D10), detail: Color(hex: 0x85838E), eye: Color(hex: 0xF3CC6C)
        )
    )

    /// Boxwood against rosewood.
    private static let boxwood = PieceThemeStyle(
        white: PieceFinish(
            body: [(0, 0x5A3514), (0.3, 0xA87438), (0.65, 0xDDB273), (1, 0xF0CF98)], trim: gold,
            roughness: 0.46, trimRoughness: 0.30, trimMetal: 0.75, clearcoat: 0.20,
            flatBody: [Color(hex: 0xF8DFAE), Color(hex: 0xE2BC7E), Color(hex: 0xB9884A)], flatTrim: flatGold,
            outline: Color(hex: 0x40240F), detail: Color(hex: 0x8C5F2C), eye: Color(hex: 0x40240F)
        ),
        black: PieceFinish(
            body: [(0, 0x1A0805), (0.35, 0x3A140D), (0.7, 0x642A1C), (1, 0x86402C)], trim: gold,
            roughness: 0.42, trimRoughness: 0.30, trimMetal: 0.75, clearcoat: 0.25,
            flatBody: [Color(hex: 0x9A4C36), Color(hex: 0x66291B), Color(hex: 0x3A130C)], flatTrim: flatGold,
            outline: Color(hex: 0x1E0805), detail: Color(hex: 0xC27A5E), eye: Color(hex: 0xF3CC6C)
        )
    )
}

/// Textures and materials of the 3D board.
@MainActor
enum BoardTextures {
    private static var pictures: [String: TextureResource] = [:]

    /// A material's picture from the asset catalogue (ci/pieces/boards.py), read once.
    private static func picture(_ theme: BoardTheme, _ part: String) -> TextureResource? {
        let name = "board-\(theme.rawValue)-\(part)"
        if let known = pictures[name] { return known }
        guard let image = UIImage(named: name)?.cgImage,
              let made = try? TextureResource(image: image, options: .init(semantic: .color)) else { return nil }
        pictures[name] = made
        return made
    }

    /// Crisp transparent label texture for a file ('a'...'h') or rank ('1'...'8') on the board bezel.
    static func coordinateTexture(_ label: String, color: UIColor, size: Int = 96) -> TextureResource? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format)
        let img = renderer.image { _ in
            let font = UIFont.systemFont(ofSize: CGFloat(size) * 0.56, weight: .semibold)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color,
            ]
            let str = NSAttributedString(string: label, attributes: attrs)
            let bounds = str.size()
            let origin = CGPoint(x: (CGFloat(size) - bounds.width) * 0.5,
                                 y: (CGFloat(size) - bounds.height) * 0.5)
            str.draw(at: origin)
        }
        guard let cgImage = img.cgImage else { return nil }
        return try? TextureResource(image: cgImage, options: .init(semantic: .color))
    }

    /// Soft radial ambient-occlusion contact shadow placed beneath each piece base.
    static func contactShadowTexture(size: Int = 64) -> TextureResource? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8,
            bytesPerRow: size * 4, space: colorSpace, bitmapInfo: bitmapInfo
        ) else { return nil }

        let colors = [
            UIColor(white: 0.03, alpha: 0.60).cgColor,
            UIColor(white: 0.03, alpha: 0.50).cgColor,
            UIColor(white: 0.03, alpha: 0.0).cgColor,
        ] as CFArray
        let locations: [CGFloat] = [0.0, 0.68, 1.0]
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) else {
            return nil
        }
        let center = CGPoint(x: CGFloat(size) * 0.5, y: CGFloat(size) * 0.5)
        ctx.drawRadialGradient(
            gradient,
            startCenter: center, startRadius: 0,
            endCenter: center, endRadius: CGFloat(size) * 0.5,
            options: []
        )
        guard let cgImage = ctx.makeImage() else { return nil }
        return try? TextureResource(image: cgImage, options: .init(semantic: .color))
    }

    private static var finishes: [String: PhysicallyBasedMaterial] = [:]

    /// The left half of a piece's texture is its body, the right half its metal; within a half a point lies
    /// the further right the more open it is (ci/pieces/make.py).
    static func pieceMaterial(_ theme: PieceTheme, white: Bool) -> PhysicallyBasedMaterial {
        let key = "\(theme.rawValue)-\(white)"
        if let known = finishes[key] { return known }
        let style = PieceThemeStyle.forTheme(theme), finish = white ? style.white : style.black
        var mat = PhysicallyBasedMaterial()
        mat.metallic = .init(floatLiteral: 0)
        mat.roughness = .init(floatLiteral: Float(finish.roughness))
        mat.clearcoat = .init(floatLiteral: finish.clearcoat)
        mat.clearcoatRoughness = .init(floatLiteral: 0.35)
        if let colour = strip(.color, { inTrim, open in shade(inTrim ? finish.trim : finish.body, at: open) }) {
            mat.baseColor = .init(tint: .white, texture: .init(colour))
        } else {
            mat.baseColor = .init(tint: UIColor(Color(hex: finish.body[2].hex)))
        }
        if let rough = strip(.raw, { inTrim, _ in SIMD3(repeating: inTrim ? finish.trimRoughness : finish.roughness) }) {
            mat.roughness = .init(scale: 1, texture: .init(rough))
        }
        if let metal = strip(.raw, { inTrim, _ in SIMD3(repeating: inTrim ? finish.trimMetal : 0) }) {
            mat.metallic = .init(scale: 1, texture: .init(metal))
        }
        finishes[key] = mat
        return mat
    }

    private static func shade(_ ramp: [(at: Double, hex: UInt32)], at open: Double) -> SIMD3<Double> {
        func rgb(_ hex: UInt32) -> SIMD3<Double> {
            SIMD3(Double((hex >> 16) & 255), Double((hex >> 8) & 255), Double(hex & 255)) / 255
        }
        let next = ramp.firstIndex { $0.at >= open } ?? ramp.count - 1
        guard next > 0 else { return rgb(ramp[0].hex) }
        let low = ramp[next - 1], high = ramp[next]
        let share = min(1, (open - low.at) / (high.at - low.at))
        return rgb(low.hex) + (rgb(high.hex) - rgb(low.hex)) * share
    }

    private static func strip(_ semantic: TextureResource.Semantic,
                              _ value: (_ inTrim: Bool, _ open: Double) -> SIMD3<Double>) -> TextureResource? {
        let width = 256, height = 4
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for x in 0..<width {
            let u = (Double(x) + 0.5) / Double(width), inTrim = u >= 0.5
            let c = value(inTrim, min(1, max(0, (u - (inTrim ? 0.52 : 0.02)) / 0.46)))
            for y in 0..<height {
                for channel in 0..<3 {
                    bytes[(y * width + x) * 4 + channel] = UInt8((min(1, max(0, c[channel])) * 255).rounded())
                }
            }
        }
        let space = semantic == .color ? CGColorSpace(name: CGColorSpace.sRGB) : CGColorSpace(name: CGColorSpace.linearSRGB)
        guard let space, let data = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        // Smaller copies would mix the body with the metal.
        return try? TextureResource(image: image, options: .init(semantic: semantic, mipmapsMode: .none))
    }

    /// Marble or wood. Each square shows another quarter of the same picture.
    static func squareMaterial(_ theme: BoardTheme, isLight: Bool, index: Int) -> PhysicallyBasedMaterial {
        let style = BoardThemeStyle.forTheme(theme)
        var mat = surface(picture(theme, isLight ? "light" : "dark"), or: isLight ? style.lightSquare : style.darkSquare,
                          roughness: style.squareRoughness)
        let part = (index * 7 + index / 8 * 3) % 16
        mat.textureCoordinateTransform = .init(offset: [Float(part % 4) / 4, Float(part / 4) / 4], scale: [0.25, 0.25])
        return mat
    }

    static func frameMaterial(_ theme: BoardTheme) -> PhysicallyBasedMaterial {
        let style = BoardThemeStyle.forTheme(theme)
        return surface(picture(theme, "frame"), or: style.frameColor, roughness: style.frameRoughness)
    }

    private static func surface(_ picture: TextureResource?, or color: UIColor, roughness: Float) -> PhysicallyBasedMaterial {
        var mat = PhysicallyBasedMaterial()
        if let picture {
            mat.baseColor = .init(tint: .white, texture: .init(picture))
        } else {
            mat.baseColor = .init(tint: color)
        }
        mat.roughness = .init(floatLiteral: roughness)
        mat.metallic = .init(floatLiteral: 0)
        return mat
    }
}
