import AppCore
import RealityKit
import SwiftUI
import UIKit

/// The coins with a number on the Sixfold flowers. They lie in front of everything sheer, and below the
/// effect layer's root, so they stand upright for either viewer.
@MainActor
final class EffectNumbers {
    private var coins: [ModelEntity] = []
    private var pictures: [Int: TextureResource] = [:]
    private var shown: [EffectNumber] = []
    private var shade = SIMD3<Float>(1, 1, 1)
    private static let mesh = MeshResource.generatePlane(width: EffectNumber.width, depth: EffectNumber.width)

    func draw(_ numbers: [EffectNumber], in layer: EffectLayer) {
        guard numbers != shown || shade != layer.shade else { return }
        (shown, shade) = (numbers, layer.shade)
        while coins.count < numbers.count {
            let coin = ModelEntity(mesh: Self.mesh, materials: [])
            coin.components.set(ModelSortGroupComponent(group: layer.sorting, order: Int32(2000 + coins.count)))
            coin.components.set(DynamicLightShadowComponent(castsShadow: false))
            layer.root.addChild(coin)
            coins.append(coin)
        }
        for (index, coin) in coins.enumerated() {
            guard index < numbers.count, let picture = picture(numbers[index].value) else {
                coin.isEnabled = false
                continue
            }
            let number = numbers[index]
            var material = UnlitMaterial(applyPostProcessToneMap: false)
            material.color = .init(tint: EffectLayer.color(shade), texture: .init(picture))
            material.blending = .transparent(opacity: .init(floatLiteral: number.alpha))
            material.writesDepth = false
            coin.model?.materials = [material]
            coin.position = number.at
            coin.scale = SIMD3(repeating: number.scale)
            coin.isEnabled = true
        }
    }

    private func picture(_ value: Int) -> TextureResource? {
        if let made = pictures[value] { return made }
        let renderer = ImageRenderer(content: SixfoldCoin(value: value, side: 128))
        renderer.scale = 1
        guard let image = renderer.cgImage else { return nil }
        let made = try? TextureResource(image: image, options: .init(semantic: .color))
        pictures[value] = made
        return made
    }
}
