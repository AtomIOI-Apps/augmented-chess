import RealityKit
import UIKit
import simd

/// Darkens and cools every lit material in a dusk. The lamps alone cannot: most of the board's light comes
/// from RealityKit's surroundings, which are no light of ours. At no dusk every material is back as it was.
@MainActor
final class EffectDuskShade {
    private struct Shaded {
        let entity: Entity
        let original: PhysicallyBasedMaterial
        let tint: SIMD3<Float>
    }

    private struct Place: Hashable {
        let entity: ObjectIdentifier
        let index: Int
    }

    private(set) var dusk: Float = 0
    private var shaded: [Place: Shaded] = [:]

    /// What is left of a colour, in sRGB values, so that pale and dark squares come near the page's.
    static func factor(_ dusk: Float) -> SIMD3<Float> { SIMD3<Float>(1, 1, 1) - SIMD3<Float>(0.24, 0.24, 0.15) * dusk }

    func apply(_ dusk: Float, below root: Entity, except: Entity) {
        guard dusk > 0 else { return lift() }
        self.dusk = dusk
        walk(root, except: except)
    }

    /// Shades one entity that was just painted, without walking the rest of the board.
    func paint(_ entity: Entity) {
        if dusk > 0 { walk(entity, except: nil) }
    }

    /// Every material back as it was, also on pieces that are off the board by now.
    func lift() {
        for (place, held) in shaded {
            guard var model = held.entity.components[ModelComponent.self], place.index < model.materials.count,
                  let material = model.materials[place.index] as? PhysicallyBasedMaterial,
                  Self.carries(material, held) else { continue }
            model.materials[place.index] = held.original
            held.entity.components.set(model)
        }
        shaded.removeAll()
        dusk = 0
    }

    /// Still with our tint. A material without it was swapped since (theme, glow) and is left alone.
    private static func carries(_ material: PhysicallyBasedMaterial, _ held: Shaded) -> Bool {
        simd_reduce_max(simd_abs(rgb(material.baseColor.tint) - held.tint)) < 0.004
    }

    private func walk(_ entity: Entity, except: Entity?) {
        guard entity !== except else { return }
        if var model = entity.components[ModelComponent.self] {
            var changed = false
            for (index, material) in model.materials.enumerated() {
                guard var material = material as? PhysicallyBasedMaterial else { continue }
                let place = Place(entity: ObjectIdentifier(entity), index: index)
                if let held = shaded[place], Self.carries(material, held) { material = held.original }
                let tint = Self.rgb(material.baseColor.tint) * Self.factor(dusk)
                shaded[place] = Shaded(entity: entity, original: material, tint: tint)
                material.baseColor.tint = EffectLayer.color(tint)
                model.materials[index] = material
                changed = true
            }
            if changed { entity.components.set(model) }
        }
        for child in entity.children { walk(child, except: except) }
    }

    private static func rgb(_ color: UIColor) -> SIMD3<Float> {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: nil)
        return [Float(red), Float(green), Float(blue)]
    }
}
