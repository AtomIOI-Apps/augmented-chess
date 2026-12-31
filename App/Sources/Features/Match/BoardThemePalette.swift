import SwiftUI
import UIKit
import CoreGraphics
import RealityKit
import AppCore

/// Visual palette and procedural materials for each 3D board theme and piece theme.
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
    let grainContrast: CGFloat

    static func forTheme(_ theme: BoardTheme) -> BoardThemeStyle {
        switch theme {
        case .courtyard:
            return BoardThemeStyle(
                lightSquare: UIColor(red: 0.845, green: 0.796, blue: 0.698, alpha: 1),
                darkSquare: UIColor(red: 0.415, green: 0.525, blue: 0.425, alpha: 1),
                frameColor: UIColor(red: 0.675, green: 0.600, blue: 0.482, alpha: 1),
                trimGold: UIColor(red: 0.785, green: 0.615, blue: 0.220, alpha: 1),
                coordinateInk: UIColor(red: 0.220, green: 0.185, blue: 0.135, alpha: 0.95),
                backgroundTop: Color(hex: 0xEFE6D2),
                backgroundMid: Color(hex: 0xE6DBC1),
                backgroundBottom: Color(hex: 0xD7CBB0),
                ambientGlow: Color(hex: 0xFFFDF5),
                squareRoughness: 0.64,
                frameRoughness: 0.66,
                grainContrast: 0.060
            )
        case .porcelain:
            return BoardThemeStyle(
                lightSquare: UIColor(red: 0.865, green: 0.875, blue: 0.865, alpha: 1),
                darkSquare: UIColor(red: 0.410, green: 0.485, blue: 0.550, alpha: 1),
                frameColor: UIColor(red: 0.745, green: 0.765, blue: 0.795, alpha: 1),
                trimGold: UIColor(red: 0.765, green: 0.655, blue: 0.400, alpha: 1),
                coordinateInk: UIColor(red: 0.220, green: 0.265, blue: 0.320, alpha: 0.95),
                backgroundTop: Color(hex: 0xEEF1F4),
                backgroundMid: Color(hex: 0xE1E6EC),
                backgroundBottom: Color(hex: 0xD2D9E2),
                ambientGlow: Color(hex: 0xFFFFFF),
                squareRoughness: 0.28,
                frameRoughness: 0.32,
                grainContrast: 0.035
            )
        case .bamboo:
            return BoardThemeStyle(
                lightSquare: UIColor(red: 0.898, green: 0.816, blue: 0.651, alpha: 1),
                darkSquare: UIColor(red: 0.361, green: 0.471, blue: 0.349, alpha: 1),
                frameColor: UIColor(red: 0.553, green: 0.416, blue: 0.275, alpha: 1),
                trimGold: UIColor(red: 0.796, green: 0.631, blue: 0.255, alpha: 1),
                coordinateInk: UIColor(red: 0.945, green: 0.890, blue: 0.770, alpha: 0.92),
                backgroundTop: Color(hex: 0xE9E4D2),
                backgroundMid: Color(hex: 0xDCE0CE),
                backgroundBottom: Color(hex: 0xCCD4BC),
                ambientGlow: Color(hex: 0xFBF8EC),
                squareRoughness: 0.44,
                frameRoughness: 0.48,
                grainContrast: 0.065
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

struct PieceThemeStyle {
    let whiteColor: UIColor
    let blackColor: UIColor
    let whiteRoughness: Float
    let blackRoughness: Float
    let clearcoat: Float

    static func forTheme(_ theme: PieceTheme) -> PieceThemeStyle {
        switch theme {
        case .classic:
            return PieceThemeStyle(
                whiteColor: UIColor(red: 0.922, green: 0.892, blue: 0.832, alpha: 1),
                blackColor: UIColor(red: 0.242, green: 0.232, blue: 0.228, alpha: 1),
                whiteRoughness: 0.78,
                blackRoughness: 0.75,
                clearcoat: 0.0
            )
        case .boxwood:
            return PieceThemeStyle(
                whiteColor: UIColor(red: 0.885, green: 0.775, blue: 0.568, alpha: 1),
                blackColor: UIColor(red: 0.365, green: 0.190, blue: 0.148, alpha: 1),
                whiteRoughness: 0.78,
                blackRoughness: 0.75,
                clearcoat: 0.0
            )
        }
    }
}

/// Generates subtle procedural textures for board tiles and bezel coordinates using CoreGraphics.
enum BoardTextures {
    /// Subtle tactile stone/wood grain texture so board squares read as physical material.
    static func grainTexture(base: UIColor, contrast: CGFloat, seed: UInt64, size: Int = 128) -> TextureResource? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8,
            bytesPerRow: size * 4, space: colorSpace, bitmapInfo: bitmapInfo
        ) else { return nil }

        var r: CGFloat = 0.8, g: CGFloat = 0.8, b: CGFloat = 0.8, a: CGFloat = 1
        base.getRed(&r, green: &g, blue: &b, alpha: &a)

        ctx.setFillColor(red: r, green: g, blue: b, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

        // Deterministic soft organic mottling + subtle hairline bevel.
        var state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
        func nextDouble() -> CGFloat {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z = z ^ (z >> 31)
            return CGFloat(z & 0xFFFF) / 65535.0
        }

        for _ in 0..<42 {
            let cx = nextDouble() * CGFloat(size)
            let cy = nextDouble() * CGFloat(size)
            let rad = (0.08 + nextDouble() * 0.24) * CGFloat(size)
            let delta = (nextDouble() - 0.5) * 2.0 * contrast
            let nr = min(1, max(0, r + delta))
            let ng = min(1, max(0, g + delta))
            let nb = min(1, max(0, b + delta))
            ctx.setFillColor(red: nr, green: ng, blue: nb, alpha: 0.24)
            ctx.fillEllipse(in: CGRect(x: cx - rad, y: cy - rad, width: rad * 2, height: rad * 2))
        }

        // Soft inner rim highlight so square edges catch sunlight.
        ctx.setStrokeColor(red: min(1, r + 0.08), green: min(1, g + 0.08), blue: min(1, b + 0.08), alpha: 0.35)
        ctx.setLineWidth(2)
        ctx.stroke(CGRect(x: 1, y: 1, width: size - 2, height: size - 2))

        guard let cgImage = ctx.makeImage() else { return nil }
        return try? TextureResource(image: cgImage, options: .init(semantic: .color))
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
            UIColor(white: 0.03, alpha: 0.48).cgColor,
            UIColor(white: 0.03, alpha: 0.34).cgColor,
            UIColor(white: 0.03, alpha: 0.0).cgColor,
        ] as CFArray
        let locations: [CGFloat] = [0.0, 0.52, 1.0]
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

    /// Velvet-matte PBR material for chess pieces — zero gloss or clearcoat, with
    /// smooth directional falloff so sculpted curves read clearly on every board theme.
    static func pieceMaterial(color: UIColor, roughness: Float, clearcoat: Float) -> PhysicallyBasedMaterial {
        var mat = PhysicallyBasedMaterial()
        mat.baseColor = .init(tint: color)
        mat.roughness = .init(floatLiteral: roughness)
        mat.metallic = .init(floatLiteral: 0.0)
        mat.clearcoat = .init(floatLiteral: clearcoat)
        mat.clearcoatRoughness = .init(floatLiteral: 1.0)
        mat.specular = .init(floatLiteral: 0.18)
        return mat
    }

    /// Material for a standard board square with subtle procedural stone/wood grain.
    static func squareMaterial(color: UIColor, roughness: Float, contrast: CGFloat, seed: UInt64) -> PhysicallyBasedMaterial {
        var mat = PhysicallyBasedMaterial()
        if let tex = grainTexture(base: color, contrast: contrast, seed: seed) {
            mat.baseColor = .init(tint: .white, texture: .init(tex))
        } else {
            mat.baseColor = .init(tint: color)
        }
        mat.roughness = .init(floatLiteral: roughness)
        mat.metallic = .init(floatLiteral: 0.02)
        return mat
    }
}
