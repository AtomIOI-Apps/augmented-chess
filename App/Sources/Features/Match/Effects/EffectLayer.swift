import AppCore
import Metal
import RealityKit
import UIKit

/// Shows an `EffectCanvas`: one reused mesh per draw, stock materials, up to two small lamps.
/// All shapes and colours are worked out in AppCore.
@MainActor
final class EffectLayer {
    private struct Slot {
        let entity: ModelEntity
        let mesh: LowLevelMesh
        let capacity: Int
    }

    let root = Entity()
    /// What the board's dusk leaves of a lit colour.
    var shade = SIMD3<Float>(1, 1, 1)
    private var slots: [Slot] = []
    private var lamps: [PointLight] = []
    private var textures: [String: TextureResource] = [:]
    /// The soft shaft laid on black, for its adding draw.
    private var shaft: TextureResource?
    private var covering = UnlitMaterial(applyPostProcessToneMap: false)
    private var adding: UnlitMaterial?
    private let sorting = ModelSortGroup(depthPass: nil)

    /// Loads the same things for every card, so nothing can be told from the loading.
    func prepare() async {
        guard adding == nil else { return }
        loadTextures()
        var descriptor = UnlitMaterial.Program.Descriptor()
        descriptor.blendMode = .add
        descriptor.applyPostProcessToneMap = false
        let program = await UnlitMaterial.Program(descriptor: descriptor)
        adding = Self.sheer(UnlitMaterial(program: program))
        covering = Self.sheer(covering)
    }

    private func loadTextures() {
        for name in ["fx-atlas", "fx-glass", "fx-rainbow", "fx-beam", "fx-palette"] {
            guard let image = UIImage(named: name)?.cgImage else { continue }
            textures[name] = Self.resource(image)
            if name == "fx-beam" { shaft = Self.onBlack(image).flatMap(Self.resource) }
        }
    }

    private static func resource(_ image: CGImage) -> TextureResource? {
        try? TextureResource(image: image, options: .init(semantic: .color))
    }

    /// An opaque copy with the colour multiplied by alpha, in the picture's own sRGB values.
    private static func onBlack(_ image: CGImage) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.fill(whole)
        context.draw(image, in: whole)
        return context.makeImage()
    }

    private static func sheer(_ material: UnlitMaterial) -> UnlitMaterial {
        var material = material
        material.faceCulling = .none
        material.writesDepth = false
        return material
    }

    func draw(_ canvas: EffectCanvas) {
        guard adding != nil else { return }
        let surfaces = EffectSurface.surfaces(of: canvas).filter { !$0.vertices.isEmpty }
        for (index, surface) in surfaces.enumerated() {
            guard let slot = slot(index, for: surface.vertices.count) else { continue }
            surface.vertices.withUnsafeBytes { source in
                slot.mesh.replaceUnsafeMutableBytes(bufferIndex: 0) { target in
                    target.copyMemory(from: source)
                }
            }
            slot.mesh.parts.replaceAll([
                LowLevelMesh.Part(indexCount: surface.vertices.count, topology: .triangle,
                                  bounds: BoundingBox(min: surface.low, max: surface.high))
            ])
            slot.entity.model?.materials = [material(for: surface)]
            slot.entity.components.set(DynamicLightShadowComponent(castsShadow: surface.castsShadow))
            slot.entity.isEnabled = true
        }
        for slot in slots.dropFirst(surfaces.count) where slot.entity.isEnabled { slot.entity.isEnabled = false }
        light(canvas.lights)
    }

    private func slot(_ index: Int, for count: Int) -> Slot? {
        if index < slots.count, slots[index].capacity >= count { return slots[index] }
        var capacity = 512
        while capacity < count { capacity *= 2 }
        guard index <= slots.count, let (mesh, resource) = effectWork(.mesh, { Self.makeResource(capacity) }) else { return nil }
        let entity = ModelEntity(mesh: resource, materials: [covering])
        entity.components.set(ModelSortGroupComponent(group: sorting, order: Int32(index)))
        root.addChild(entity)
        let slot = Slot(entity: entity, mesh: mesh, capacity: capacity)
        if index < slots.count {
            slots[index].entity.removeFromParent()
            slots[index] = slot
        } else {
            slots.append(slot)
        }
        return slot
    }

    /// A sheer mesh that stays as it is, in front of everything drawn from the canvas.
    func sheet(_ surface: EffectSurface, order: Int) -> ModelEntity? {
        guard adding != nil, let mesh = Self.makeMesh(surface.vertices.count) else { return nil }
        surface.vertices.withUnsafeBytes { source in
            mesh.replaceUnsafeMutableBytes(bufferIndex: 0) { target in target.copyMemory(from: source) }
        }
        mesh.parts.replaceAll([
            LowLevelMesh.Part(indexCount: surface.vertices.count, topology: .triangle, bounds: BoundingBox(min: surface.low, max: surface.high))
        ])
        guard let resource = try? MeshResource(from: mesh) else { return nil }
        let entity = ModelEntity(mesh: resource, materials: [covering])
        entity.components.set(ModelSortGroupComponent(group: sorting, order: Int32(1000 + order)))
        entity.components.set(DynamicLightShadowComponent(castsShadow: false))
        root.addChild(entity)
        return entity
    }

    private static func makeResource(_ capacity: Int) -> (LowLevelMesh, MeshResource)? {
        guard let mesh = makeMesh(capacity), let resource = try? MeshResource(from: mesh) else { return nil }
        return (mesh, resource)
    }

    private static func makeMesh(_ capacity: Int) -> LowLevelMesh? {
        var descriptor = LowLevelMesh.Descriptor()
        descriptor.vertexCapacity = capacity
        descriptor.indexCapacity = capacity
        descriptor.indexType = .uint32
        descriptor.vertexAttributes = [
            LowLevelMesh.Attribute(semantic: .position, format: .float3, offset: 0),
            LowLevelMesh.Attribute(semantic: .normal, format: .float3, offset: 12),
            LowLevelMesh.Attribute(semantic: .uv0, format: .float2, offset: 24)
        ]
        descriptor.vertexLayouts = [LowLevelMesh.Layout(bufferIndex: 0, bufferStride: MemoryLayout<EffectVertex>.stride)]
        guard let mesh = try? LowLevelMesh(descriptor: descriptor) else { return nil }
        mesh.withUnsafeMutableIndices { raw in
            let indices = raw.bindMemory(to: UInt32.self)
            for i in 0..<capacity { indices[i] = UInt32(i) }
        }
        return mesh
    }

    // MARK: Materials

    func material(for surface: EffectSurface) -> any RealityKit.Material {
        switch surface.look {
        case .picture: return unlit("fx-atlas", surface)
        case .glass: return unlit("fx-glass", surface)
        case .rainbow: return unlit("fx-rainbow", surface)
        case .beam: return surface.additive ? shaftLight(surface) : unlit("fx-beam", surface)
        case .light: return unlit("fx-beam", surface)
        case .solid(let metal, let rough, let emissive, let painted):
            var material = PhysicallyBasedMaterial()
            material.baseColor = .init(tint: Self.color(surface.tint * shade), texture: painted ? texture("fx-palette") : nil)
            material.metallic = .init(floatLiteral: metal)
            material.roughness = .init(floatLiteral: rough)
            // Above 1 an emissive is a colour times a strength.
            let strength = max(1, emissive.max())
            material.emissiveColor = .init(color: Self.color(emissive / strength), texture: nil)
            material.emissiveIntensity = strength
            material.faceCulling = .none
            if surface.opacity < 0.999 { material.blending = .transparent(opacity: .init(floatLiteral: surface.opacity)) }
            return material
        }
    }

    private func unlit(_ name: String, _ surface: EffectSurface) -> UnlitMaterial {
        var material = surface.additive ? adding ?? covering : covering
        material.color = .init(tint: Self.color(surface.tint), texture: texture(name))
        material.blending = .transparent(opacity: .init(floatLiteral: surface.opacity))
        return material
    }

    /// The page blends in display values, RealityKit in linear light, where added light looks much
    /// stronger. Glints, rings and stars may be that strong; the wide shaft then turns into a flat slab.
    /// So its colour and strength are multiplied before they become linear.
    private func shaftLight(_ surface: EffectSurface) -> UnlitMaterial {
        guard var material = adding, let shaft else { return unlit("fx-beam", surface) }
        material.color = .init(tint: Self.color(surface.tint * surface.opacity), texture: .init(shaft))
        material.blending = .transparent(opacity: .init(floatLiteral: 1.0))
        return material
    }

    private func texture(_ name: String) -> MaterialParameters.Texture? {
        textures[name].map { MaterialParameters.Texture($0) }
    }

    static func color(_ c: SIMD3<Float>) -> UIColor {
        UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
    }

    // MARK: Lamps

    /// Page candela to lumens on this board: its key light of 2 is 1550 here, and a lamp shines all around.
    private static let lampScale: Float = 775 * 4 * .pi

    private func light(_ lights: [EffectLight]) {
        while lamps.count < lights.count {
            let lamp = PointLight()
            lamp.light.attenuationRadius = 0.7
            root.addChild(lamp)
            lamps.append(lamp)
        }
        for (index, lamp) in lamps.enumerated() {
            lamp.isEnabled = index < lights.count
            guard index < lights.count else { continue }
            lamp.light.color = Self.color(lights[index].color)
            lamp.light.intensity = lights[index].power * Self.lampScale
            lamp.position = lights[index].at
        }
    }
}
