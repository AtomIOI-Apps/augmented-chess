import Metal
import RealityKit
import SwiftUI
import UIKit
import simd
import AppCore

/// The table on its pedestal, with the ground and the flowers around it, as real objects, for every place but the seat. From the
/// seat the drawn garden is seen instead (`GardenStill`), and the change between them must not show: the
/// parts in view from there have the drawing's sizes, places and colours.
///
/// Built in the garden's units with the table's middle on the ground as origin and +z towards the player.
@MainActor
final class GardenSurround {
    let root = Entity()

    /// Painted parts keep their colours; the lamps do not touch them.
    private var painted: [(entity: ModelEntity, tint: SIMD3<Float>)] = []
    private var dusk: Float = 0
    private var shown = false
    private var fade: Task<Void, Never>?

    private typealias V = SIMD3<Float>

    private enum Layout {
        static let ground: Float = 60
        static let pathHalf: Float = 1.6
        /// Rows of flowers this far from the table are not worth drawing.
        static let borderReach = 10.5
    }

    // MARK: - Showing

    func show(_ value: Bool) {
        guard value != shown else { return }
        shown = value
        fade?.cancel()
        root.isEnabled = true
        fade = Task { [weak self] in
            let steps = 8
            for step in 1...steps {
                guard let self, !Task.isCancelled else { return }
                let now = self.root.components[OpacityComponent.self]?.opacity ?? 0
                let share = 1 / Float(steps - step + 1)
                self.root.components.set(OpacityComponent(opacity: now + ((value ? 1 : 0) - now) * share))
                try? await Task.sleep(for: .milliseconds(16))
            }
            guard let self, !Task.isCancelled else { return }
            if value { self.root.components.remove(OpacityComponent.self) } else { self.root.isEnabled = false }
        }
    }

    /// The dusk of a card effect, 0...1.
    func shade(_ value: Float) {
        guard value != dusk else { return }
        dusk = value
        let factor = V(1, 1, 1) - V(0.36, 0.38, 0.24) * value
        for part in painted {
            guard var material = part.entity.model?.materials.first as? UnlitMaterial else { continue }
            material.color.tint = Self.color(part.tint * factor)
            part.entity.model?.materials = [material]
        }
    }

    // MARK: - Pictures

    /// Everything that takes time and no main thread.
    private struct Pictures: Sendable {
        let table: CGImage
        let apron: CGImage
        let stone: CGImage
        let path: CGImage
        let lawn: CGImage
        let border: CGImage
        let shadow: CGImage
    }

    /// The match screen lays the theme's colours over the drawing; here they are mixed in.
    nonisolated private static let veil: CGFloat = 0.4
    /// The drawn ground is hazy as far off as it lies from the seat.
    nonisolated private static let haze = (color: UIColor(red: 0.925, green: 0.885, blue: 0.755, alpha: 1), share: CGFloat(0.28))

    nonisolated private static func paint(veil colour: UIColor) -> Pictures? {
        func load(_ name: String) -> CGImage? { UIImage(named: name)?.cgImage }
        func draw(_ size: CGSize, clear: Bool = false, _ body: (CGContext, CGRect) -> Void) -> CGImage? {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = !clear
            format.preferredRange = .standard
            return UIGraphicsImageRenderer(size: size, format: format).image { body($0.cgContext, CGRect(origin: .zero, size: size)) }.cgImage
        }
        func veiled(_ image: CGImage, crop: CGRect? = nil, size: CGSize? = nil, hazy: Bool = false, clear: Bool = false,
                    extra: ((CGContext, CGRect) -> Void)? = nil) -> CGImage? {
            guard let part = crop.map({ image.cropping(to: $0) }) ?? image else { return nil }
            return draw(size ?? CGSize(width: part.width, height: part.height), clear: clear) { context, area in
                UIImage(cgImage: part).draw(in: area)
                extra?(context, area)
                context.setBlendMode(clear ? .sourceAtop : .normal)
                if hazy {
                    haze.color.withAlphaComponent(haze.share * 0.72).setFill()
                    context.fill(area)
                }
                colour.withAlphaComponent(veil).setFill()
                context.fill(area)
            }
        }
        func tile(_ tile: GardenAtlas.Tile) -> CGRect { CGRect(x: tile.x, y: tile.y, width: tile.width, height: tile.height) }

        guard let floor = load("garden-floor"),
              let table = load("garden-table").flatMap({ veiled($0, size: CGSize(width: 1024, height: 1024)) { context, area in
                  // The joint around the board, as the drawing has it: dark under the frame, soft outside.
                  let ink = UIColor(red: 0.227, green: 0.188, blue: 0.094, alpha: 1)
                  let side = area.width * GardenScene.boardShadeHalfWidth / GardenScene.tableHalfWidth
                  let soft = 14.0
                  for step in 0..<14 {
                      let grow = soft * (1 - Double(step) / 7)
                      ink.withAlphaComponent(0.048).setFill()
                      context.fill(CGRect(x: area.midX - side / 2 - grow, y: area.midY - side / 2 - grow,
                                          width: side + 2 * grow, height: side + 2 * grow))
                  }
              } }),
              let apron = load("garden-apron").flatMap({ veiled($0) }),
              let stone = load("garden-stone").flatMap({ veiled($0) }),
              let path = veiled(floor, crop: tile(GardenAtlas.path), size: CGSize(width: 512, height: 1024), hazy: true),
              let lawn = veiled(floor, crop: tile(GardenAtlas.lawn), size: CGSize(width: 512, height: 512), hazy: true),
              let border = load("garden-border").flatMap({ veiled($0, clear: true) }),
              let shadow = draw(CGSize(width: 128, height: 128), clear: true, { context, area in
                  let dark = UIColor(red: 0.133, green: 0.173, blue: 0.102, alpha: 1)
                  let colors = [0.6, 0.3, 0].map { dark.withAlphaComponent($0).cgColor } as CFArray
                  guard let fade = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 0.5, 1]) else { return }
                  let centre = CGPoint(x: area.midX, y: area.midY)
                  context.drawRadialGradient(fade, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: area.midX, options: [])
              })
        else { return nil }
        return Pictures(table: table, apron: apron, stone: stone, path: path, lawn: lawn, border: border, shadow: shadow)
    }

    // MARK: - Building

    static func make(theme: BoardTheme) async -> GardenSurround? {
        let style = BoardThemeStyle.forTheme(theme)
        let veil = UIColor(style.backgroundMid)
        guard let pictures = await Task.detached(priority: .utility, operation: { GardenSurround.paint(veil: veil) }).value,
              !Task.isCancelled else { return nil }

        func texture(_ image: CGImage) async -> MaterialParameters.Texture? {
            guard let made = try? await TextureResource(image: image, options: .init(semantic: .color, mipmapsMode: .allocateAndGenerateAll))
            else { return nil }
            let sampler = MTLSamplerDescriptor()
            (sampler.sAddressMode, sampler.tAddressMode) = (.repeat, .repeat)
            (sampler.minFilter, sampler.magFilter, sampler.mipFilter) = (.linear, .linear, .linear)
            sampler.maxAnisotropy = 8
            return MaterialParameters.Texture(made, sampler: .init(sampler))
        }
        guard let table = await texture(pictures.table), let apron = await texture(pictures.apron),
              let stone = await texture(pictures.stone), let path = await texture(pictures.path),
              let lawn = await texture(pictures.lawn), let border = await texture(pictures.border),
              let shadow = await texture(pictures.shadow),
              !Task.isCancelled else { return nil }

        let garden = GardenSurround()
        garden.root.name = "surround"
        garden.root.scale = V(repeating: Float(1 / GardenSeat.boardScale))
        garden.root.position.y = -Float(GardenScene.boardSurface / GardenSeat.boardScale)
        garden.addGround(path: path, lawn: lawn, shadow: shadow)
        garden.addTable(top: table, apron: apron, stone: stone)
        garden.addBorders(border)
        garden.root.components.set(OpacityComponent(opacity: 0))
        garden.root.isEnabled = false
        garden.leaveShadowsToTheBoard(garden.root)
        return garden
    }

    /// The lamp's shadows are made for the pieces; nothing out here may take room in them.
    private func leaveShadowsToTheBoard(_ entity: Entity) {
        if entity.components.has(ModelComponent.self) { entity.components.set(DynamicLightShadowComponent(castsShadow: false)) }
        for child in entity.children { leaveShadowsToTheBoard(child) }
    }

    private func addGround(path: MaterialParameters.Texture, lawn: MaterialParameters.Texture, shadow: MaterialParameters.Texture) {
        let far = Layout.ground, half = Layout.pathHalf, tableZ = Float(GardenScene.tableZ)
        // Patterns run on from the drawing: its z counts from the gate and away from the player.
        func pathUV(_ p: V) -> SIMD2<Float> { [(p.x + 1.63) / 3.26, 1 - (p.z - tableZ) / 6.4] }
        func lawnUV(_ p: V) -> SIMD2<Float> { [p.x / 3.2, 1 - (p.z - tableZ) / 3.2] }

        var stones = Sheet()
        stones.quad([[-half - 0.2, 0, far], [half + 0.2, 0, far], [half + 0.2, 0, -far], [-half - 0.2, 0, -far]], uv: pathUV)
        paint(stones, path)

        // Grass grows unevenly over the edge of the stones near the table, straight further off.
        var grass = Sheet()
        var random = GardenRandom(seed: 5)
        for side in [Float(-1), 1] {
            func strip(_ z0: Float, _ z1: Float, _ e0: Float, _ e1: Float) {
                let a = V(side * e0, 0.004, z0), b = V(side * far, 0.004, z0), c = V(side * far, 0.004, z1), d = V(side * e1, 0.004, z1)
                grass.quad(side > 0 ? [a, b, c, d] : [b, a, d, c], uv: lawnUV)
            }
            strip(far, 12, half, half)
            strip(-12, -far, half, half)
            var z: Float = 12, edge = half
            while z > -12 {
                let next = max(-12, z - 0.09), other = half + Float(random.next(-0.07, 0.07))
                strip(z, next, edge, other)
                (z, edge) = (next, other)
            }
        }
        paint(grass, lawn)
        blot(at: [0.04, 0.010, 0], radius: 2.5, shadow)
    }

    private func addTable(top: MaterialParameters.Texture, apron: MaterialParameters.Texture, stone: MaterialParameters.Texture) {
        let half = Float(GardenScene.tableHalfWidth), y = Float(GardenScene.tableTop), low = y - 0.2
        var slab = Sheet()
        slab.quad([[-half, y, half], [half, y, half], [half, y, -half], [-half, y, -half]],
                  uv: { [0.5 + $0.x / (2 * half), 0.5 - $0.z / (2 * half)] })
        paint(slab, top)
        // Front, right, back, left: the light comes from the front left.
        let tints: [Float] = [1, 0.84, 0.80, 0.95]
        for side in 0..<4 {
            let turn = simd_quatf(angle: Float(side) * .pi / 2, axis: [0, 1, 0])
            var edge = Sheet()
            edge.quad(([[-half, low, half], [half, low, half], [half, y, half], [-half, y, half]] as [V]).map { turn.act($0) },
                      uvs: [[0, 0], [1, 0], [1, 1], [0, 1]])
            paint(edge, apron, tint: V(repeating: tints[side]))
        }
        var under = Sheet()
        under.quad([[-half, low, -half], [half, low, -half], [half, low, half], [-half, low, half]], uv: { [$0.x * 0.42, $0.z * 0.42] })
        paint(under, stone, tint: V(repeating: 0.55))

        // The column and the two steps under the slab, as `gardenPedestal` in GardenFloor.metal has them.
        let rings: [(Float, Float)] = [
            (1.86, 0), (1.86, 0.13), (1.82, 0.16), (1.52, 0.16), (1.52, 0.27), (1.48, 0.30), (1.06, 0.30), (1.11, 0.34), (1.11, 0.38),
            (1.04, 0.42), (0.82, 0.44), (0.72, 0.50), (0.68, 0.60), (0.68, 0.70), (0.74, 0.78), (0.88, 0.83), (0.94, 0.86),
        ]
        let light = simd_normalize(V(-0.55, 0.75, 0.45)), around = 48
        // Flat tones per ring and side; twelve tones are enough and make twelve parts.
        var tones: [Int: Sheet] = [:]
        for i in 0..<(rings.count - 1) {
            let (r0, y0) = rings[i], (r1, y1) = rings[i + 1]
            for k in 0..<around {
                let a = Float(k) / Float(around) * 2 * .pi, b = Float(k + 1) / Float(around) * 2 * .pi, m = (a + b) / 2
                func at(_ angle: Float, _ r: Float, _ y: Float) -> V { [sin(angle) * r, y, cos(angle) * r] }
                let profile = simd_normalize(SIMD2<Float>(y1 - y0, r0 - r1))
                let normal = V(sin(m) * profile.x, profile.y, cos(m) * profile.x)
                let middle = (r0 + r1) / 2
                // The slab's own shade lies on what is under it.
                let under: Float = 1 - max(0, min(1, (middle - 1.3) / 0.6))
                let shade: Float = 0.32 * under * (0.35 + (y0 + y1) / 2)
                let lit: Float = 0.78 + 0.22 * simd_dot(normal, light)
                let tone: Float = max(0.45, min(1, lit * (1 - shade)))
                tones[Int((tone * 16).rounded()), default: Sheet()].quad(
                    [at(a, r0, y0), at(b, r0, y0), at(b, r1, y1), at(a, r1, y1)],
                    uvs: [[a * 0.55, y0 + r0 * 0.2], [b * 0.55, y0 + r0 * 0.2], [b * 0.55, y1 + r1 * 0.2], [a * 0.55, y1 + r1 * 0.2]])
            }
        }
        for (tone, sheet) in tones { paint(sheet, stone, tint: V(repeating: Float(tone) / 16)) }
        box([1.26, 0.86, 1.26], [1.26, 0.97, 1.26], stone, tone: 0.74)
        box([1.58, 0.97, 1.58], [1.58, 1.105, 1.58], stone, tone: 0.82)
    }

    /// A box under the table: half sizes with the lower and the upper height as y.
    private func box(_ low: V, _ high: V, _ texture: MaterialParameters.Texture, tone: Float) {
        let w = low.x, d = low.z, y0 = low.y, y1 = high.y
        func wall(_ corners: [V], _ tint: Float) {
            var sheet = Sheet()
            let across = simd_distance(corners[0], corners[1]) * 0.42, up = simd_distance(corners[1], corners[2]) * 0.42
            sheet.quad(corners, uvs: [[0, 0], [across, 0], [across, up], [0, up]])
            paint(sheet, texture, tint: V(repeating: tint))
        }
        let sides: [(V, V)] = [([-w, 0, d], [w, 0, d]), ([w, 0, d], [w, 0, -d]), ([w, 0, -d], [-w, 0, -d]), ([-w, 0, -d], [-w, 0, d])]
        for (a, b) in sides {
            let out = simd_normalize(simd_cross(b - a, [0, 1, 0]))
            wall([a + [0, y0, 0], b + [0, y0, 0], b + [0, y1, 0], a + [0, y1, 0]], tone * (0.92 + 0.10 * simd_dot(out, simd_normalize(V(-0.55, 0, 0.45)))))
        }
        wall([[-w, y1, d], [w, y1, d], [w, y1, -d], [-w, y1, -d]], min(1, tone * 1.14))
    }

    /// The flowers along the path stand exactly where the drawing has them, and look up like it.
    private func addBorders(_ texture: MaterialParameters.Texture) {
        for prop in GardenScene.props where prop.sprite == "garden-border" && abs(prop.z - GardenScene.tableZ) < Layout.borderReach {
            let w = Float(prop.w) / 2, h = Float(prop.h * 0.62)
            var sheet = Sheet()
            sheet.quad([[-w, 0, 0], [w, 0, 0], [w, h, 0], [-w, h, 0]], uvs: [[0, 0], [1, 0], [1, 1], [0, 1]])
            let flower = paint(sheet, texture, cutOut: true)
            flower.position = [Float(prop.x), 0.03, Float(GardenScene.tableZ - prop.z)]
            flower.components.set(BillboardComponent())
        }
    }

    // MARK: - Parts

    /// Triangles seen from the side their corners go around counterclockwise.
    private struct Sheet {
        var positions: [V] = []
        var normals: [V] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []

        mutating func quad(_ corners: [V], uvs: [SIMD2<Float>]) {
            let first = UInt32(positions.count)
            let normal = simd_normalize(simd_cross(corners[1] - corners[0], corners[2] - corners[0]))
            positions += corners
            normals += [V](repeating: normal, count: 4)
            self.uvs += uvs
            indices += [first, first + 1, first + 2, first, first + 2, first + 3]
        }

        mutating func quad(_ corners: [V], uv: (V) -> SIMD2<Float>) { quad(corners, uvs: corners.map(uv)) }

        @MainActor var mesh: MeshResource? {
            var descriptor = MeshDescriptor(name: "surround")
            descriptor.positions = .init(positions)
            descriptor.normals = .init(normals)
            descriptor.textureCoordinates = .init(uvs)
            descriptor.primitives = .triangles(indices)
            return try? MeshResource.generate(from: [descriptor])
        }
    }

    @discardableResult
    private func paint(_ sheet: Sheet, _ texture: MaterialParameters.Texture, tint: V = V(1, 1, 1), cutOut: Bool = false,
                       soft: Bool = false) -> ModelEntity {
        // As the picture has it: no exposure and no tone curve.
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(tint: Self.color(tint), texture: texture)
        // The picture's own alpha counts.
        if cutOut || soft { material.blending = .transparent(opacity: 1.0) }
        if cutOut { material.opacityThreshold = 0.5 }
        let entity = ModelEntity()
        if let mesh = sheet.mesh { entity.model = ModelComponent(mesh: mesh, materials: [material]) }
        root.addChild(entity)
        if !soft { painted.append((entity, tint)) }
        return entity
    }

    /// A soft shade on the ground.
    private func blot(at: V, radius r: Float, _ texture: MaterialParameters.Texture) {
        var sheet = Sheet()
        sheet.quad([at + [-r, 0, r], at + [r, 0, r], at + [r, 0, -r], at + [-r, 0, -r]], uvs: [[0, 0], [1, 0], [1, 1], [0, 1]])
        paint(sheet, texture, soft: true)
    }

    private static func color(_ c: V) -> UIColor {
        UIColor(red: CGFloat(min(1, c.x)), green: CGFloat(min(1, c.y)), blue: CGFloat(min(1, c.z)), alpha: 1)
    }
}
