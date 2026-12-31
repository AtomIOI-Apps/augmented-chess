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
    let contactShadow: @MainActor (Square) -> Entity?
    /// The flat floor of a missing square.
    let voidCap: @MainActor (Square) -> Entity?
    /// Lifts or lowers a tile and its shadow.
    let raise: @MainActor (Square, Float) -> Void
    let camera: @MainActor () -> Transform
    /// The painted parts of the garden around the board; lit ones are shaded with the board.
    let shadeGarden: @MainActor (Float) -> Void
    let material: @MainActor (PlayerColor) -> PhysicallyBasedMaterial
    let paint: @MainActor (Entity, PhysicallyBasedMaterial) -> Void
    /// The kind that stands on the board, which can be a promotion behind the projection.
    let kind: @MainActor (PieceID) -> PieceKind?
    let held: @MainActor (PieceID) -> Float
    /// The board slides or lifts a piece right now.
    let slides: @MainActor () -> Bool
    /// A move or the deal is running.
    let isAnimating: @MainActor () -> Bool
    /// The King who tipped over at the end of the match.
    let fallen: @MainActor () -> Transform?
    /// A loose piece as it would stand on this square, for drawing only.
    let copy: @MainActor (PieceKind, PlayerColor, Square) -> Entity
}

/// Stands between the 3D board and the effect director. Clips think from the viewer's seat; the board
/// turns by half a circle for Black, so x and z change sign here.
@MainActor
final class EffectBoard: EffectHost {
    private let access: EffectBoardAccess
    private let layer = EffectLayer()
    private lazy var figures = EffectFigures(make: access.copy, paint: { [unowned self] entity, look in
        self.paint(entity, self.material(look))
    })
    private let numbers = EffectNumbers()
    private let intensities: [Float]
    /// How the key light stands when no effect turns the sun.
    private let noon: Transform?
    private let reduceMotion: Bool
    private(set) lazy var director = EffectDirector(host: self, reduceMotion: reduceMotion,
                                                             memory: isLoop ? EffectMemory() : .shared)
    /// A card's page: `EffectMemory.shared` belongs to matches.
    private var isLoop: Bool { access.snapshot()?.loop != nil }
    private var known: [PieceID: Piece] = [:]
    private var glowing: Set<PieceID> = []
    private var touched: Set<PieceID> = []
    private var openTiles: Set<Square> = []
    private var raisedTiles: Set<Square> = []
    /// Missing squares that show the deep instead of their flat floor.
    private var deepHoles: Set<Square> = []
    private var shownMood = EffectMood()
    private var shownStones: (theme: BoardTheme, colors: (light: SIMD3<Float>, dark: SIMD3<Float>))?
    private let shade = EffectDuskShade()
    private var frames: (any Cancellable)?
    private var watches: [AnyCancellable] = []
    private static let halfTurn = simd_quatf(angle: .pi, axis: [0, 1, 0])

    init(access: EffectBoardAccess, reduceMotion: Bool) {
        self.access = access
        self.reduceMotion = reduceMotion
        intensities = access.lights.map { $0.light.intensity }
        noon = access.lights.first?.transform
    }

    /// Takes the board as it is, then loads the pictures.
    func start() {
        if let report = EffectReport.shared {
            report.effectsStarted()
            director.watcher = { report.drew(looks: $0, clips: $1) }
        }
        access.boardRoot.addChild(layer.root)
        access.boardRoot.addChild(figures.stone)
        #if targetEnvironment(simulator)
        if !isLoop { EffectMemory.shared.countsFrames = false }
        #endif
        director.loopWatcher = { [weak veil = access.veil] moment in
            // Not in the middle of a view update.
            let veil = veil
            Task { @MainActor in veil?.loopMoment = moment }
        }
        access.veil?.isBusy = { [weak director] in director?.isBusy ?? false }
        if let snapshot = access.snapshot() { update(snapshot) }
        readLevel()
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            watches.append(NotificationCenter.default.publisher(for: name).receive(on: DispatchQueue.main).sink { [weak self] _ in
                self?.readLevel()
            })
        }
        Task { [weak self] in
            await self?.layer.prepare()
            guard let self else { return }
            self.director.settled(moving: self.access.isAnimating())
        }
    }

    func update(_ snapshot: BoardSnapshot) {
        // Remember who is who before a capture takes a piece off the projection.
        for view in snapshot.projection.squares {
            if let piece = view.piece { known[piece.id] = piece }
        }
        director.frozen = snapshot.moment
        director.loop = snapshot.loop
        readLevel()
        director.update(match: snapshot.matchID, lasting: snapshot.lastingID, batch: snapshot.batch,
                        projection: snapshot.projection, held: snapshot.effectsHeld, preview: snapshot.preview,
                        audience: snapshot.effectAudience)
    }

    /// Setting, battery and temperature: read with every snapshot and when the system reports a change.
    private func readLevel() {
        director.level = .now(setting: access.snapshot()?.effectSetting ?? .full, reduceMotion: reduceMotion)
    }

    /// The deep under a missing square and everything that faces the player are drawn for one place of the camera.
    /// With the clock running the next frame does it anyway.
    func cameraMoved() {
        if frames == nil { director.drawFrame() }
    }

    private var isBlack: Bool { access.snapshot()?.viewer == .black }

    // MARK: EffectHost

    func effectStage() -> EffectStage? {
        guard let snapshot = access.snapshot() else { return nil }
        let sign: Float = snapshot.viewer == .black ? -1 : 1
        var stage = EffectStage(snapshot.projection, owner: snapshot.viewer, viewer: snapshot.viewer)
        var pieces: [EffectPiece] = []
        for (id, entity) in access.pieces() {
            // A piece that waits for the deal is not there yet; one that a clip hides is.
            guard let piece = known[id], entity.isEnabled || touched.contains(id) else { continue }
            let at = entity.position
            var shown = EffectPiece(id: id, kind: access.kind(id) ?? piece.kind, color: piece.color, x: at.x * sign, z: at.z * sign, y: at.y)
            shown.lift = access.held(id)
            pieces.append(shown)
        }
        stage.pieces = pieces.sorted { ($0.z0, $0.x0) < ($1.z0, $1.x0) }
        if snapshot.hidesOwnFlower { stage.facts.hiddenFlowers = [snapshot.viewer] }
        stage.stones = stones(of: snapshot.boardTheme)
        return stage
    }

    func effectPiecesMove() -> Bool { access.slides() }

    func effectFall() -> EffectPlace? {
        guard let king = access.fallen() else { return nil }
        let sign: Float = isBlack ? -1 : 1
        let turn = simd_float3x3(isBlack ? Self.halfTurn.inverse * king.rotation * Self.halfTurn : king.rotation)
        let at = king.translation
        return EffectPlace(EffectBasis(x: turn.columns.0, y: turn.columns.1, z: turn.columns.2), at: [at.x * sign, at.y, at.z * sign])
    }

    /// What a broken square or a turntable is made of.
    private func stones(of theme: BoardTheme) -> (light: SIMD3<Float>, dark: SIMD3<Float>) {
        if let shownStones, shownStones.theme == theme { return shownStones.colors }
        func rgb(_ color: UIColor) -> SIMD3<Float> {
            var (r, g, b): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
            color.getRed(&r, green: &g, blue: &b, alpha: nil)
            return SIMD3(Float(r), Float(g), Float(b))
        }
        let style = BoardThemeStyle.forTheme(theme), colors = (light: rgb(style.lightSquare), dark: rgb(style.darkSquare))
        shownStones = (theme, colors)
        return colors
    }

    func effectCamera() -> (eye: SIMD3<Float>, pitch: Float) {
        let camera = access.camera()
        let ahead = camera.rotation.act([0, 0, -1])
        return (camera.translation, asin(max(-1, min(1, -ahead.y))))
    }

    func effectTurn() -> Float {
        let across = access.camera().rotation.act([1, 0, 0])
        return atan2(-across.z, across.x)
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
        // The soft shadow lies on the tile and would float over the hole.
        for square in openTiles.subtracting(open) {
            access.tile(square)?.components.remove(OpacityComponent.self)
            access.contactShadow(square)?.components.remove(OpacityComponent.self)
        }
        // Unseen but still there, so a tap on the square works.
        for square in open.subtracting(openTiles) {
            access.tile(square)?.components.set(OpacityComponent(opacity: 0))
            access.contactShadow(square)?.components.set(OpacityComponent(opacity: 0))
        }
        openTiles = open
    }

    func raise(_ tiles: [Square: Float]) {
        for square in raisedTiles.union(tiles.keys) {
            let y = tiles[square] ?? 0
            access.raise(square, y)
        }
        raisedTiles = Set(tiles.keys)
    }

    private func deepen(_ holes: Set<Square>) {
        guard holes != deepHoles else { return }
        for square in deepHoles.subtracting(holes) { access.voidCap(square)?.components.remove(OpacityComponent.self) }
        for square in holes.subtracting(deepHoles) { access.voidCap(square)?.components.set(OpacityComponent(opacity: 0)) }
        deepHoles = holes
    }

    private func glow(_ entity: Entity, _ piece: EffectPiece) {
        if piece.glow > 0.004 {
            paint(entity, material(piece))
            glowing.insert(piece.id)
        } else if glowing.remove(piece.id) != nil {
            paint(entity, access.material(piece.color))
        }
    }

    private func material(_ piece: EffectPiece) -> PhysicallyBasedMaterial {
        var material = access.material(piece.color)
        guard piece.glow > 0.004 else { return material }
        material.emissiveColor = .init(color: EffectLayer.color(piece.glowColor), texture: nil)
        material.emissiveIntensity = piece.glow * 0.8
        return material
    }

    /// A material of the board's own on one piece, shaded at once if it is dusk.
    private func paint(_ entity: Entity, _ material: PhysicallyBasedMaterial) {
        access.paint(entity, material)
        shade.paint(entity)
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
            if glowed, let color = known[id]?.color { paint(entity, access.material(color)) }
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
        if mood != shownMood {
            shownMood = mood
            set(mood)
        }
        if Self.step(mood.dusk) != shade.dusk {
            shadeBoard(Self.step(mood.dusk))
        }
        layer.draw(canvas)
        deepen(canvas.holes)
        numbers.draw(canvas.numbers, in: layer)
        effectWork(.figure) { figures.draw(canvas, black: isBlack, layer: layer) }
    }

    /// In 16 steps, so most frames leave the materials alone.
    private static func step(_ dusk: Float) -> Float { (dusk * 16).rounded() / 16 }

    private func shadeBoard(_ dusk: Float) {
        // The effect layer shades its own meshes as it draws them.
        shade.apply(dusk, below: access.boardRoot.parent ?? access.boardRoot, except: layer.root)
        layer.shade = EffectDuskShade.factor(dusk)
        access.shadeGarden(dusk)
    }

    /// Lamps, camera, veil and materials as with no effect, at once: no frame may follow.
    func endMood() {
        guard shownMood != EffectMood() || shade.dusk > 0 else { return }
        shownMood = EffectMood()
        set(shownMood)
        shadeBoard(0)
    }

    /// Before the board swaps materials, so that none of ours is taken for the board's own.
    func willRepaint() {
        shadeBoard(0)
    }

    /// After the board made or swapped materials: they join a running dusk in the same frame.
    func didRepaint() {
        shadeBoard(Self.step(shownMood.dusk))
    }

    /// Dusk, warm light, and the camera's small push. The camera's own nudges stay untouched.
    private func set(_ mood: EffectMood) {
        for (index, light) in access.lights.enumerated() {
            let warm: Float = index == 0 ? 1 + 0.12 * mood.warm : 1
            light.light.intensity = intensities[index] * (1 - 0.40 * mood.dusk) * warm
        }
        if let key = access.lights.first {
            let cool = Fx.mix([1, 0.975, 0.935], [0.70, 0.70, 1], mood.dusk * 0.55)
            key.light.color = EffectLayer.color(Fx.mix(cool, [1, 0.78, 0.46], mood.warm * 0.75))
            if let noon {
                // Around the board, seen from the viewer's seat: every shadow on it runs along.
                let turn = simd_quatf(angle: mood.sun, axis: [0, 1, 0])
                key.transform = mood.sun == 0 ? noon : Transform(scale: noon.scale, rotation: turn * noon.rotation, translation: turn.act(noon.translation))
            }
        }
        let camera = access.camera()
        let jolt = mood.shake * 0.003
        access.cameraAnchor.position = camera.rotation.act([0, 0, -1]) * (mood.push * simd_length(camera.translation))
            + [jolt * Fx.sine(mood.shake * 91), jolt, 0]
        access.veil?.dusk = Double(mood.dusk)
        access.veil?.warm = Double(mood.warm)
    }

    func runClock(_ on: Bool) {
        if !on {
            frames?.cancel()
            frames = nil
            EffectReport.shared?.meter.rest()
        } else if frames == nil, let scene = access.boardRoot.scene {
            frames = scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
                let seconds = event.deltaTime
                MainActor.assumeIsolated {
                    EffectReport.shared?.frame(seconds)
                    effectWork(.draw) { self?.director.tick(seconds) }
                }
            }
        }
    }
}
