import AppCore
import ChessCore
import Combine
import RealityKit
import UIKit
import simd

extension EffectLevel {
    /// What the setting, the battery, the phone's temperature and Reduce Motion allow right now.
    static func now(setting: EffectSetting, reduceMotion: Bool) -> EffectLevel {
        let phone = ProcessInfo.processInfo
        let heat: EffectHeat = switch phone.thermalState {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .serious
        }
        return .of(setting: setting, lowPower: phone.isLowPowerModeEnabled, heat: heat, reduceMotion: reduceMotion)
    }
}

/// The parts of the 3D board that effects may use.
@MainActor
struct EffectBoardAccess {
    let boardRoot: Entity
    let cameraAnchor: Entity
    /// Key light first.
    let lights: [DirectionalLight]
    let veil: EffectVeilState?
    let snapshot: @MainActor () -> BoardSnapshot?
    let pieces: @MainActor () -> [PieceID: Entity]
    let tile: @MainActor (Square) -> Entity?
    let camera: @MainActor () -> Transform
    let material: @MainActor (PlayerColor) -> PhysicallyBasedMaterial
    let paint: @MainActor (Entity, PhysicallyBasedMaterial) -> Void
}

/// Stands between the 3D board and the effect director. Clips think from the viewer's seat; the board
/// turns by half a circle for Black, so x and z change sign here.
@MainActor
final class EffectBoard: EffectHost {
    private let access: EffectBoardAccess
    private let layer = EffectLayer()
    private let intensities: [Float]
    private let colors: [UIColor]
    /// How deep the dusk is that the meshes carry, and whether meshes may have come since.
    private var surroundingsDusk: Float = 0
    private var newcomers = false
    private let reduceMotion: Bool
    private(set) lazy var director = EffectDirector(host: self, reduceMotion: reduceMotion, memory: .shared)
    private var known: [PieceID: Piece] = [:]
    private var glowing: Set<PieceID> = []
    private var touched: Set<PieceID> = []
    private var openTiles: Set<Square> = []
    private var shownMood = EffectMood()
    private var frames: (any Cancellable)?
    private var watches: [AnyCancellable] = []
    private static let halfTurn = simd_quatf(angle: .pi, axis: [0, 1, 0])

    init(access: EffectBoardAccess, reduceMotion: Bool) {
        self.access = access
        self.reduceMotion = reduceMotion
        intensities = access.lights.map { $0.light.intensity }
        colors = access.lights.map { $0.light.color }
    }

    /// Takes the board as it is, then loads the pictures.
    func start() {
        access.boardRoot.addChild(layer.root)
        if let snapshot = access.snapshot() { update(snapshot) }
        readLevel()
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            watches.append(NotificationCenter.default.publisher(for: name).receive(on: DispatchQueue.main).sink { [weak self] _ in
                self?.readLevel()
            })
        }
        Task { [weak self] in
            await self?.layer.prepare()
            self?.director.settled(moving: false)
        }
    }

    func update(_ snapshot: BoardSnapshot) {
        // Remember who is who before a capture takes a piece off the projection.
        for view in snapshot.projection.squares {
            if let piece = view.piece { known[piece.id] = piece }
        }
        director.frozen = snapshot.moment
        newcomers = surroundingsDusk > 0
        readLevel()
        director.update(match: snapshot.matchID, lasting: snapshot.lastingID, batch: snapshot.batch,
                        projection: snapshot.projection, held: snapshot.effectsHeld)
    }

    /// Setting, battery and temperature: read with every snapshot and when the system reports a change.
    private func readLevel() {
        director.level = .now(setting: access.snapshot()?.effectSetting ?? .full, reduceMotion: reduceMotion)
    }

    private var isBlack: Bool { access.snapshot()?.viewer == .black }

    // MARK: EffectHost

    func effectStage() -> EffectStage? {
        guard let snapshot = access.snapshot() else { return nil }
        let sign: Float = snapshot.viewer == .black ? -1 : 1
        var stage = EffectStage(snapshot.projection, owner: snapshot.viewer, viewer: snapshot.viewer)
        var pieces: [EffectPiece] = []
        for (id, entity) in access.pieces() {
            guard let piece = known[id] else { continue }
            let at = entity.position
            pieces.append(EffectPiece(id: id, kind: piece.kind, color: piece.color, x: at.x * sign, z: at.z * sign, y: at.y))
        }
        stage.pieces = pieces.sorted { ($0.z0, $0.x0) < ($1.z0, $1.x0) }
        return stage
    }

    func effectCamera() -> (eye: SIMD3<Float>, pitch: Float) {
        let camera = access.camera()
        return (camera.translation, camera.rotation.angle)
    }

    func effectMarkers() -> [SIMD2<Float>] {
        guard let snapshot = access.snapshot(), snapshot.showLegalMoves else { return [] }
        let sign: Float = snapshot.viewer == .black ? -1 : 1
        return snapshot.hints.map { hint in
            SIMD2((Float(hint.to.file) - 3.5) * Fx.square * sign, (3.5 - Float(hint.to.rank)) * Fx.square * sign)
        }
    }

    func pose(_ pieces: [EffectPiece], open: Set<Square>) {
        let black = isBlack
        let sign: Float = black ? -1 : 1
        let entities = access.pieces()
        for piece in pieces {
            guard let entity = entities[piece.id] else { continue }
            if touched.insert(piece.id).inserted { entity.stopAllAnimations() }
            let turn = EffectBasis(rx: piece.rx, ry: piece.ry, rz: piece.rz)
            var rotation = simd_quatf(simd_float3x3(turn.x, turn.y, turn.z))
            if black { rotation = Self.halfTurn * rotation * Self.halfTurn.inverse }
            entity.transform = Transform(
                scale: [piece.scale, piece.scale * piece.scaleY, piece.scale],
                rotation: rotation,
                translation: [piece.x * sign, piece.y, piece.z * sign]
            )
            entity.isEnabled = piece.show
            if piece.alpha < 0.999 {
                entity.components.set(OpacityComponent(opacity: piece.alpha))
            } else {
                entity.components.remove(OpacityComponent.self)
            }
            glow(entity, piece)
        }
        for square in openTiles.subtracting(open) { access.tile(square)?.components.remove(OpacityComponent.self) }
        // Unseen but still there, so a tap on the square works.
        for square in open.subtracting(openTiles) { access.tile(square)?.components.set(OpacityComponent(opacity: 0)) }
        openTiles = open
    }

    private func glow(_ entity: Entity, _ piece: EffectPiece) {
        if piece.glow > 0.004 {
            var material = access.material(piece.color)
            material.emissiveColor = .init(color: EffectLayer.color(piece.glowColor), texture: nil)
            material.emissiveIntensity = piece.glow * 0.8
            access.paint(entity, material)
            glowing.insert(piece.id)
        } else if glowing.remove(piece.id) != nil {
            access.paint(entity, access.material(piece.color))
        }
    }

    func restore(_ pieces: Set<PieceID>) {
        guard !pieces.isEmpty else { return }
        let entities = access.pieces()
        for id in pieces {
            touched.remove(id)
            let glowed = glowing.remove(id) != nil
            guard let entity = entities[id] else { continue }
            entity.isEnabled = true
            entity.components.remove(OpacityComponent.self)
            if glowed, let color = known[id]?.color { access.paint(entity, access.material(color)) }
            // The square it stands on now; the board may be about to move it from there.
            entity.transform = Transform(translation: [Self.centre(entity.position.x), 0, Self.centre(entity.position.z)])
        }
    }

    private static func centre(_ x: Float) -> Float {
        let line = min(max((x / Fx.square + 3.5).rounded(), 0), 7)
        return (line - 3.5) * Fx.square
    }

    func show(_ canvas: EffectCanvas, mood: EffectMood) {
        layer.root.orientation = isBlack ? Self.halfTurn : simd_quatf(angle: 0, axis: [0, 1, 0])
        if mood != shownMood || newcomers {
            shownMood = mood
            set(mood)
        }
        layer.draw(canvas)
    }

    /// Dusk, warm light, and the camera's small push. The camera's own nudges stay untouched.
    private func set(_ mood: EffectMood) {
        let dusk = mood.dusk
        for (index, light) in access.lights.enumerated() {
            let key = index == 0
            light.light.intensity = intensities[index] * (1 - 0.30 * dusk) * (key ? 1 + 0.12 * mood.warm : 1)
            let warm = key ? mood.warm : 0
            guard dusk > 0 || warm > 0 else {
                light.light.color = colors[index]
                continue
            }
            // Cooler than the page's: the light from the surroundings can only be dimmed, not tinted.
            let cool = Self.rgb(colors[index]) * Fx.mix([1, 1, 1], [0.74, 0.74, 1], dusk)
            light.light.color = EffectLayer.color(Fx.mix(cool, [1, 0.78, 0.46], warm * 0.75))
        }
        dimSurroundings(dusk)
        let camera = access.camera()
        let jolt = mood.shake * 0.003
        access.cameraAnchor.position = camera.rotation.act([0, 0, -1]) * (mood.push * 3.77)
            + [jolt * Fx.sine(mood.shake * 91), jolt, 0]
        access.veil?.dusk = Double(mood.dusk)
        access.veil?.warm = Double(mood.warm)
    }

    private static func rgb(_ color: UIColor) -> SIMD3<Float> {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: nil)
        return [Float(red), Float(green), Float(blue)]
    }

    /// The light from the surroundings is no `DirectionalLight`: every mesh takes less of it itself.
    /// In 16 steps, so most frames touch nothing; outside dusk the meshes carry nothing, as before.
    private func dimSurroundings(_ dusk: Float) {
        let step = (dusk * 16).rounded() / 16
        guard step != surroundingsDusk || newcomers else { return }
        (surroundingsDusk, newcomers) = (step, false)
        let dim = step > 0 ? EnvironmentLightingConfigurationComponent(environmentLightingWeight: 1 - 0.50 * step) : nil
        layer.dim = dim
        Self.apply(dim, below: access.boardRoot.parent ?? access.boardRoot)
    }

    private static func apply(_ dim: EnvironmentLightingConfigurationComponent?, below entity: Entity) {
        if let dim {
            if entity.components.has(ModelComponent.self) { entity.components.set(dim) }
        } else {
            entity.components.remove(EnvironmentLightingConfigurationComponent.self)
        }
        for child in entity.children { apply(dim, below: child) }
    }

    func runClock(_ on: Bool) {
        if !on {
            frames?.cancel()
            frames = nil
        } else if frames == nil, let scene = access.boardRoot.scene {
            frames = scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
                let seconds = event.deltaTime
                MainActor.assumeIsolated { self?.director.tick(seconds) }
            }
        }
    }
}
