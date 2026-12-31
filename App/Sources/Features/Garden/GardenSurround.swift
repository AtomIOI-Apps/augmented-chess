import Metal
import RealityKit
import SwiftUI
import UIKit
import simd
import AppCore

/// The table on its pedestal, with a piece of ground that ends in mist, as real objects, for every place but the seat. From the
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
    private var beds: ModelEntity?
    private var bedsSeen: Float = 1
    private var shown = false
    private var fade: Task<Void, Never>?

    private typealias V = SIMD3<Float>

    private enum Layout {
        static let ground: Float = 60
        static let pathHalf: Float = 1.6
        /// Rows of flowers this far from the table are not worth drawing.
        static let borderReach = 10.5
        /// The ground is clear up to here from the table's middle, and gone in the mist from there on.
        static let mist: (from: Float, to: Float) = (5.5, 12.5)
    }

    // MARK: - Showing

    /// How many times as far from the eye as it looks.
    private static let retreat: Float = 5
    private var eye: V?

    /// Drawn larger and just as much further off, everything out here looks the same but lies behind all that belongs to
    /// the board. The deep under a missing square, and what falls into it, reach far below the table's stone and
    /// even the ground, and would be hidden by them.
    func stand(behindAllSeenFrom eye: SIMD3<Float>) {
        guard eye != self.eye else { return }
        self.eye = eye
        let place = V(0, -Float(GardenScene.boardSurface / GardenSeat.boardScale), 0)
        root.transform = Transform(scale: V(repeating: Self.retreat * Float(1 / GardenSeat.boardScale)), rotation: simd_quatf(angle: 0, axis: [0, 1, 0]),
                                   translation: eye + (place - eye) * Self.retreat)
    }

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

    /// The flowers are pictures made for the seat: they fade as the camera turns or tilts away from there.
    func seen(from look: BoardLook) {
        let away = max(abs(look.turn.remainder(dividingBy: 2 * .pi)), abs(look.lean))
        let value = Float(1 - GardenMath.smoothstep(0.03, 0.30, away))
        guard value != bedsSeen, let beds else { return }
        bedsSeen = value
        beds.isEnabled = value > 0
        if value < 1 { beds.components.set(OpacityComponent(opacity: value)) } else { beds.components.remove(OpacityComponent.self) }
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
        let column: CGImage
        let mist: CGImage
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
        func gradient(_ context: CGContext, _ area: CGRect, _ colour: UIColor, _ stops: [(at: CGFloat, alpha: CGFloat)], down: Bool = false) {
            let colors = stops.map { colour.withAlphaComponent($0.alpha).cgColor } as CFArray
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let made = CGGradient(colorsSpace: space, colors: colors, locations: stops.map(\.at)) else { return }
            context.saveGState()
            context.clip(to: area)
            context.drawLinearGradient(made, start: area.origin, end: down ? CGPoint(x: area.minX, y: area.maxY) : CGPoint(x: area.maxX, y: area.minY),
                                       options: [])
            context.restoreGState()
        }
        func tile(_ tile: GardenAtlas.Tile) -> CGRect { CGRect(x: tile.x, y: tile.y, width: tile.width, height: tile.height) }

        guard let floor = load("garden-floor"),
              let table = load("garden-table").flatMap({ veiled($0, size: CGSize(width: 1024, height: 1024)) { context, area in
                  // The far side is lighter in the drawing.
                  gradient(context, area, UIColor(red: 1, green: 0.98, blue: 0.93, alpha: 1), [(0, 0.22), (0.5, 0.13), (1, 0)], down: true)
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
              let path = veiled(floor, crop: tile(GardenAtlas.path), size: CGSize(width: 512, height: 1024), hazy: true, extra: { context, area in
                  // The stones are darker towards the grass, as in GardenFloor.metal.
                  let edge = CGFloat((1.63 - 1.28) / 3.26)
                  gradient(context, area, .black, [(0, 0.28), (edge, 0), (1 - edge, 0), (1, 0.28)])
              }),
              let lawn = veiled(floor, crop: tile(GardenAtlas.lawn), size: CGSize(width: 512, height: 512), hazy: true),
              let border = load("garden-border").flatMap({ veiled($0, clear: true) }),
              let shadow = draw(CGSize(width: 128, height: 128), clear: true, { context, area in
                  let dark = UIColor(red: 0.133, green: 0.173, blue: 0.102, alpha: 1)
                  let colors = [0.6, 0.3, 0].map { dark.withAlphaComponent($0).cgColor } as CFArray
                  guard let fade = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 0.5, 1]) else { return }
                  let centre = CGPoint(x: area.midX, y: area.midY)
                  context.drawRadialGradient(fade, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: area.midX, options: [])
              }),
              let column = draw(CGSize(width: 1024, height: 1024), { context, area in
                  // One band for each part of the column, the lowest at the bottom.
                  let bands = rings.count - 1, tall = area.height / CGFloat(bands), wide = area.width / 4
                  for band in 0..<bands {
                      let (r0, y0) = rings[band], (r1, y1) = rings[band + 1]
                      let place = CGRect(x: 0, y: area.height - CGFloat(band + 1) * tall, width: area.width, height: tall)
                      context.saveGState()
                      context.clip(to: place)
                      // The marble keeps its proportions around the outer steps.
                      let length = CGFloat(max(0.03, hypot(r1 - r0, y1 - y0))), whole = max(tall, tall / length * 1.9)
                      let shift = CGFloat(band * 7 % 5) / 5 * (whole - tall)
                      // Every other one is mirrored, so that they join.
                      for part in 0..<4 {
                          UIImage(cgImage: stone, scale: 1, orientation: part % 2 == 0 ? .up : .upMirrored)
                              .draw(in: CGRect(x: CGFloat(part) * wide, y: place.minY - shift, width: wide, height: whole))
                      }
                      context.restoreGState()
                      let steps = 32
                      gradient(context, place, .black, (0...steps).map { step in
                          let share = CGFloat(step) / CGFloat(steps)
                          return (at: share, alpha: 1 - CGFloat(tone(band: band, angle: Float(share) * 2 * .pi)))
                      })
                      if band == gilt {
                          UIColor(red: 0.82, green: 0.64, blue: 0.31, alpha: 0.6).setFill()
                          context.fill(place.insetBy(dx: 0, dy: tall * 0.22))
                      }
                  }
              }),
              let mist = draw(CGSize(width: 512, height: 512), clear: true, { context, area in
                  let base = haze.color.cgColor.components ?? [1, 1, 1, 1], over = rgb(colour)
                  let mixed = UIColor(red: base[0] * (1 - veil) + over.0 * veil, green: base[1] * (1 - veil) + over.1 * veil,
                                      blue: base[2] * (1 - veil) + over.2 * veil, alpha: 1)
                  let from = CGFloat(Layout.mist.from / Layout.mist.to)
                  // Eased at both ends, so that no ring shows.
                  let stops: [(CGFloat, CGFloat)] = (0...10).map { step in
                      let t = CGFloat(step) / 10
                      return (from + (1 - from) * t, t * t * (3 - 2 * t))
                  }
                  let colors = stops.map { mixed.withAlphaComponent($0.1).cgColor } as CFArray
                  guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                        let made = CGGradient(colorsSpace: space, colors: colors, locations: stops.map(\.0)) else { return }
                  let centre = CGPoint(x: area.midX, y: area.midY)
                  context.drawRadialGradient(made, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: area.midX - 2,
                                             options: [.drawsAfterEndLocation])
              })
        else { return nil }
        return Pictures(table: table, apron: apron, stone: stone, path: path, lawn: lawn, border: border, shadow: shadow, column: column,
                        mist: mist)
    }

    nonisolated private static func rgb(_ color: UIColor) -> (CGFloat, CGFloat, CGFloat) {
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b)
    }

    // MARK: - The column

    /// Radius and height of the column and the two steps under the slab, as `gardenPedestal` in GardenFloor.metal has them.
    nonisolated private static let rings: [(Float, Float)] = [
        (1.86, 0), (1.86, 0.13), (1.82, 0.16), (1.52, 0.16), (1.52, 0.27), (1.48, 0.30), (1.06, 0.30), (1.11, 0.34), (1.11, 0.38),
        (1.04, 0.42), (0.82, 0.44), (0.72, 0.50), (0.68, 0.60), (0.68, 0.70), (0.74, 0.78), (0.88, 0.83), (0.94, 0.86),
    ]
    /// The band with the gold line.
    nonisolated private static let gilt = 7

    /// How light one band of the column is at an angle: the light comes from the front left, and the slab's shade lies on
    /// what is under it.
    nonisolated private static func tone(band: Int, angle: Float) -> Float {
        let (r0, y0) = rings[band], (r1, y1) = rings[band + 1]
        let light = simd_normalize(SIMD3<Float>(-0.55, 0.75, 0.45))
        let profile = simd_normalize(SIMD2<Float>(y1 - y0, r0 - r1))
        let normal = SIMD3<Float>(sin(angle) * profile.x, profile.y, cos(angle) * profile.x)
        let under: Float = 1 - max(0, min(1, ((r0 + r1) / 2 - 1.3) / 0.6))
        let shade: Float = 0.32 * under * (0.35 + (y0 + y1) / 2)
        let lit: Float = 0.78 + 0.22 * simd_dot(normal, light)
        return max(0.45, min(1, lit * (1 - shade)))
    }

    // MARK: - Building

    static func make(theme: BoardTheme) async -> GardenSurround? {
        let style = BoardThemeStyle.forTheme(theme)
        let veil = UIColor(style.backgroundMid)
        guard let pictures = await Task.detached(priority: .utility, operation: { GardenSurround.paint(veil: veil) }).value,
              !Task.isCancelled else { return nil }

        func texture(_ image: CGImage, repeats: Bool = true) async -> MaterialParameters.Texture? {
            guard let made = try? await TextureResource(image: image, options: .init(semantic: .color, mipmapsMode: .allocateAndGenerateAll))
            else { return nil }
            let sampler = MTLSamplerDescriptor()
            (sampler.sAddressMode, sampler.tAddressMode) = repeats ? (.repeat, .repeat) : (.clampToEdge, .clampToEdge)
            (sampler.minFilter, sampler.magFilter, sampler.mipFilter) = (.linear, .linear, .linear)
            sampler.maxAnisotropy = 8
            return MaterialParameters.Texture(made, sampler: .init(sampler))
        }
        guard let table = await texture(pictures.table), let apron = await texture(pictures.apron),
              let stone = await texture(pictures.stone), let path = await texture(pictures.path),
              let lawn = await texture(pictures.lawn), let border = await texture(pictures.border),
              let shadow = await texture(pictures.shadow), let column = await texture(pictures.column),
              let mist = await texture(pictures.mist, repeats: false),
              !Task.isCancelled else { return nil }

        let garden = GardenSurround()
        garden.root.name = "surround"
        garden.stand(behindAllSeenFrom: .zero)
        garden.addGround(path: path, lawn: lawn, shadow: shadow)
        garden.addTable(top: table, apron: apron, stone: stone, column: column)
        garden.addBorders(border)
        garden.addMist(mist)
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
        // The tree shade that lies over the drawn ground.
        paint(stones, path, tint: [0.93, 0.94, 0.95])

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
        paint(grass, lawn, tint: V(repeating: 0.97))
        blot(at: [0.04, 0.010, 0], radius: 2.5, shadow)
    }

    private func addTable(top: MaterialParameters.Texture, apron: MaterialParameters.Texture, stone: MaterialParameters.Texture,
                          column: MaterialParameters.Texture) {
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

        let rings = Self.rings, around = 64, bands = Float(rings.count - 1)
        var turned = Sheet()
        for band in 0..<(rings.count - 1) {
            let (r0, y0) = rings[band], (r1, y1) = rings[band + 1]
            // Just inside the band, so that its neighbours do not show.
            let v0 = (Float(band) + 0.04) / bands, v1 = (Float(band) + 0.96) / bands
            for k in 0..<around {
                let u0 = Float(k) / Float(around), u1 = Float(k + 1) / Float(around), a = u0 * 2 * .pi, b = u1 * 2 * .pi
                func at(_ angle: Float, _ r: Float, _ y: Float) -> V { [sin(angle) * r, y, cos(angle) * r] }
                turned.quad([at(a, r0, y0), at(b, r0, y0), at(b, r1, y1), at(a, r1, y1)], uvs: [[u0, v0], [u1, v0], [u1, v1], [u0, v1]])
            }
        }
        paint(turned, column)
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

    /// The flowers along the path as beds that lie on the ground: from the seat they look as drawn.
    private func addBorders(_ texture: MaterialParameters.Texture) {
        // Upright pictures shorten to this from the seat; lying ones have to be a little longer.
        let seat = GardenSeat.Framing.match.pitchDegrees * .pi / 180
        let long = Float(max(0.62, cos(seat)) / sin(seat))
        var beds = Sheet()
        for prop in GardenScene.props where prop.sprite == "garden-border" && abs(prop.z - GardenScene.tableZ) < Layout.borderReach {
            let x = Float(prop.x), z = Float(GardenScene.tableZ - prop.z), w = Float(prop.w) / 2, h = Float(prop.h) * long
            beds.quad([[x - w, 0.014, z], [x + w, 0.014, z], [x + w, 0.014, z - h], [x - w, 0.014, z - h]], uvs: [[0, 0], [1, 0], [1, 1], [0, 1]])
        }
        let lying = paint(beds, texture, soft: true)
        lay(lying, 1)
        self.beds = lying
    }

    /// Hides where the ground ends and keeps the eye on the table.
    private func addMist(_ texture: MaterialParameters.Texture) {
        let far = Layout.ground, half = Layout.mist.to
        var sheet = Sheet()
        // Beyond the picture its edge goes on.
        sheet.quad([[-far, 0.022, far], [far, 0.022, far], [far, 0.022, -far], [-far, 0.022, -far]],
                   uv: { [0.5 + $0.x / (2 * half), 0.5 - $0.z / (2 * half)] })
        lay(paint(sheet, texture, soft: true), 2)
    }

    /// See-through sheets that lie on each other on the ground, lowest first.
    private func lay(_ entity: ModelEntity, _ order: Int32) {
        entity.components.set(ModelSortGroupComponent(group: sheets, order: order))
    }

    private let sheets = ModelSortGroup(depthPass: nil)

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
    private func paint(_ sheet: Sheet, _ texture: MaterialParameters.Texture, tint: V = V(1, 1, 1), soft: Bool = false,
                       dims: Bool = true) -> ModelEntity {
        // As the picture has it: no exposure and no tone curve.
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(tint: Self.color(tint), texture: texture)
        // The picture's own alpha counts.
        if soft { material.blending = .transparent(opacity: 1.0) }
        let entity = ModelEntity()
        if let mesh = sheet.mesh { entity.model = ModelComponent(mesh: mesh, materials: [material]) }
        root.addChild(entity)
        if dims { painted.append((entity, tint)) }
        return entity
    }

    /// A soft shade on the ground.
    private func blot(at: V, radius r: Float, _ texture: MaterialParameters.Texture) {
        var sheet = Sheet()
        sheet.quad([at + [-r, 0, r], at + [r, 0, r], at + [r, 0, -r], at + [-r, 0, -r]], uvs: [[0, 0], [1, 0], [1, 1], [0, 1]])
        lay(paint(sheet, texture, soft: true, dims: false), 0)
    }

    private static func color(_ c: V) -> UIColor {
        UIColor(red: CGFloat(min(1, c.x)), green: CGFloat(min(1, c.y)), blue: CGFloat(min(1, c.z)), alpha: 1)
    }
}
