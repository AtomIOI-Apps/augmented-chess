import AppCore
import ChessCore
import RealityKit
import UIKit
import simd

/// The drawn pieces of a canvas (`EffectFigure`), made from the board's own shapes: stone ones as copies of
/// a piece, glass ones as a sheer mesh that is worked out once for each square.
@MainActor
final class EffectFigures {
    private struct Key: Hashable {
        let kind: PieceKind, color: PlayerColor
        /// A Knight faces another way on every square, and glass catches the light by its place.
        let square: Int
    }
    private struct Copy {
        let entity: Entity
        var glow: Float = 0
    }
    private struct Sheet {
        let entity: ModelEntity
        let surface: EffectSurface
        let style: EffectStyle
    }

    /// Stone copies: below the board, so that they take part in its dusk.
    let stone = Entity()
    private let make: @MainActor (PieceKind, PlayerColor, Square) -> Entity
    private let paint: @MainActor (Entity, EffectPiece) -> Void
    private var copies: [Key: Copy] = [:]
    private var sheets: [Key: [Sheet]] = [:]

    init(make: @escaping @MainActor (PieceKind, PlayerColor, Square) -> Entity, paint: @escaping @MainActor (Entity, EffectPiece) -> Void) {
        (self.make, self.paint) = (make, paint)
    }

    func draw(_ canvas: EffectCanvas, black: Bool, layer: EffectLayer) {
        guard !canvas.figures.isEmpty || !copies.isEmpty || !sheets.isEmpty else { return }
        var shown: Set<Key> = [], sheer: Set<Key> = []
        for figure in canvas.figures {
            let sign: Float = black ? -1 : 1, square = Self.square(figure.at.x * sign, figure.at.z * sign)
            let key = Key(kind: figure.kind, color: figure.color, square: square.index)
            if let style = figure.glass {
                guard sheer.insert(key).inserted else { continue }
                glass(figure, key, style, on: square, eye: canvas.eye, black: black, layer: layer)
            } else {
                guard shown.insert(key).inserted else { continue }
                stand(figure, key, on: square, sign: sign)
            }
        }
        if shown.isEmpty {
            for copy in copies.values { copy.entity.removeFromParent() }
            copies.removeAll()
        } else {
            for (key, copy) in copies where !shown.contains(key) { copy.entity.isEnabled = false }
        }
        for (key, held) in sheets where !sheer.contains(key) {
            for sheet in held { sheet.entity.removeFromParent() }
            sheets[key] = nil
        }
    }

    private static func square(_ x: Float, _ z: Float) -> Square {
        func line(_ v: Float) -> Int { Int(min(max((v / Fx.square + 3.5).rounded(), 0), 7)) }
        return Square(file: line(x), rank: 7 - line(z)) ?? .named("a1")
    }

    /// The leaning is meant from the viewer's seat, so for Black its axes turn round.
    private static func turn(_ figure: EffectFigure, _ sign: Float) -> simd_quatf {
        var turn = simd_quatf(angle: figure.turn, axis: [0, 1, 0])
        let lean = figure.lean * [sign, 1, sign], angle = simd_length(lean)
        if angle > 1e-4 { turn = simd_quatf(angle: angle, axis: lean / angle) * turn }
        guard figure.tilt != .zero else { return turn }
        let tilt = EffectBasis(rx: figure.tilt.x * sign, ry: 0, rz: figure.tilt.y * sign)
        return simd_quatf(simd_float3x3(tilt.x, tilt.y, tilt.z)) * turn
    }

    private func stand(_ figure: EffectFigure, _ key: Key, on square: Square, sign: Float) {
        var copy = copies[key] ?? Copy(entity: make(figure.kind, figure.color, square))
        if copy.entity.parent == nil { stone.addChild(copy.entity) }
        let at = figure.at * [sign, 1, sign], entity = copy.entity
        entity.isEnabled = true
        entity.transform = Transform(scale: SIMD3(repeating: figure.scale), rotation: Self.turn(figure, sign), translation: at)
        if figure.alpha < 0.999 {
            entity.components.set(OpacityComponent(opacity: figure.alpha))
        } else {
            entity.components.remove(OpacityComponent.self)
        }
        if copies[key] == nil || copy.glow != figure.glow {
            var look = EffectPiece(id: PieceID(-1), kind: figure.kind, color: figure.color, x: at.x, z: at.z)
            (look.glow, look.glowColor) = (figure.glow, figure.glowColor)
            paint(entity, look)
            copy.glow = figure.glow
        }
        copies[key] = copy
    }

    private func glass(_ figure: EffectFigure, _ key: Key, _ style: EffectStyle, on square: Square, eye: SIMD3<Float>, black: Bool, layer: EffectLayer) {
        // Built opaque; how sheer it is right now is only a matter of the material.
        var full = style
        full.alpha = 1
        if let held = sheets[key], held.first?.style != full {
            for sheet in held { sheet.entity.removeFromParent() }
            sheets[key] = nil
        }
        if sheets[key] == nil {
            let shape = Self.shape(of: make(figure.kind, figure.color, square)), sign: Float = black ? -1 : 1
            let from = (eye - figure.at) * [sign, 1, sign]
            sheets[key] = EffectSurface.glass(positions: shape.positions, normals: shape.normals, indices: shape.indices, style: full, eye: from)
                .filter { !$0.vertices.isEmpty }.enumerated().compactMap { order, surface in
                    layer.sheet(surface, order: order).map { Sheet(entity: $0, surface: surface, style: full) }
                }
        }
        let half = black ? simd_quatf(angle: .pi, axis: [0, 1, 0]) : simd_quatf(angle: 0, axis: [0, 1, 0])
        for sheet in sheets[key] ?? [] {
            var surface = sheet.surface
            surface.opacity = min(1, surface.opacity * figure.alpha * style.alpha)
            sheet.entity.transform = Transform(scale: SIMD3(repeating: figure.scale),
                                               rotation: Self.turn(figure, 1) * half, translation: figure.at)
            sheet.entity.model?.materials = [layer.material(for: surface)]
        }
    }

    /// All triangles of a piece, in the space of its square.
    private static func shape(of piece: Entity) -> (positions: [SIMD3<Float>], normals: [SIMD3<Float>], indices: [Int]) {
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], indices: [Int] = []
        func add(_ model: MeshResource.Model, _ place: simd_float4x4) {
            let turn = simd_float3x3([place.columns.0.x, place.columns.0.y, place.columns.0.z],
                                     [place.columns.1.x, place.columns.1.y, place.columns.1.z],
                                     [place.columns.2.x, place.columns.2.y, place.columns.2.z]).inverse.transpose
            for part in model.parts {
                let base = positions.count, points = part.positions.elements, sides = part.normals?.elements ?? []
                positions += points.map { p in
                    let q = place * SIMD4<Float>(p.x, p.y, p.z, 1)
                    return [q.x, q.y, q.z]
                }
                normals += sides.count == points.count ? sides.map { simd_normalize(turn * $0) } : points.map { _ in [0, 1, 0] }
                indices += part.triangleIndices?.elements.map { base + Int($0) } ?? points.indices.map { base + $0 }
            }
        }
        func walk(_ entity: Entity) {
            if let contents = entity.components[ModelComponent.self]?.mesh.contents {
                let place = entity.transformMatrix(relativeTo: piece)
                let models = Dictionary(contents.models.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                var placed = false
                for instance in contents.instances {
                    guard let model = models[instance.model] else { continue }
                    add(model, place * instance.transform)
                    placed = true
                }
                if !placed { for model in models.values { add(model, place) } }
            }
            for child in entity.children { walk(child) }
        }
        walk(piece)
        return (positions, normals, indices)
    }
}
