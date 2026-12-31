import SwiftUI
import UIKit
import RealityKit
import Combine
import Observation
import OSLog
import simd
import AppCore
import ChessCore

/// Immutable snapshot passed from MatchView into ChessBoard3DView on each render.
struct BoardSnapshot: Equatable, Sendable {
    /// The match this snapshot belongs to; a change means a fresh board (rematch / next match).
    let matchID: UUID
    let projection: MatchProjection
    let hints: [MoveHint]
    let selected: Square?
    let pendingTo: Square?
    /// The stored first step of a Twin Step pair. Its Pawn has not moved yet.
    let stagedStep: Move?
    let batch: MoveAnimationBatch
    let viewer: PlayerColor
    let boardView: BoardView
    let boardTheme: BoardTheme
    let pieceTheme: PieceTheme
    let showCoordinates: Bool
    let showLegalMoves: Bool
    let inputLocked: Bool
    /// Bumps when a tap tried to move the selected piece somewhere illegal (the piece shakes).
    var rejectSequence: Int = 0
    /// The losing king once the match ended by king capture: slow final move, dolly, topple.
    var finish: KingFall? = nil
    /// A mated King stands this long after the last landing.
    var fallDelay: Double = 0
    /// This screen has no room for the player's own Sixfold flower.
    var hidesOwnFlower = false
    /// "Your Sixfold flower: 3 of 6 checks", for VoiceOver.
    var spokenFlowers: [String] = []
    /// The draft panel covers the board: effects of new cards wait.
    var effectsHeld = false
    var effectSetting = EffectSetting.full
    /// The match across a rejoin, for "first use in full".
    var lastingID: UUID? = nil
    /// Whose opening clips play.
    var effectAudience = EffectAudience()
    /// One frozen effect moment (gallery).
    var moment: EffectFreeze? = nil
    /// No match at all: the board plays one card's moments in a loop (the card's page).
    var loop: EffectLoopState? = nil
    /// The first Double Time step, drawn but not played. `projection` stays the real position.
    var preview: StepEvent? = nil
    var previewSquares: [SquareView]? = nil
    var swapMarks: [Square] = []
    var swapChosen = false
    /// Set the position straight away without gliding, dropping, sound or haptics (game review).
    var setsPosition = false

    /// What the boards draw.
    var drawn: [SquareView] { previewSquares ?? projection.squares }
    var stagedOrigin: Square? { preview?.move.from ?? stagedStep?.from }
    var stagedLanding: Square? { preview?.landedOn ?? stagedStep?.to }

    var spokenBoard: String {
        ([spokenState, BoardSpeech.checks(projection.checks, isMate: projection.outcome?.reason == .checkmate), BoardSpeech.marks(drawn)] + spokenFlowers).filter { !$0.isEmpty }.joined(separator: ". ")
    }

    /// The boards have no per-square elements, so this is what VoiceOver hears about marked squares.
    var spokenState: String {
        var parts: [String] = []
        if let step = stagedStep {
            parts.append("First pawn, \(step.from.name) to \(step.to.name)")
        }
        if let preview {
            parts.append("First move, \(preview.move.from.name) to \(preview.landedOn.name)")
        }
        if let swap = BoardSpeech.swap(swapMarks) { parts.append(swap) }
        for hint in hints {
            if case .move(let move) = hint.action, move.flag == .quickCastle {
                parts.append("Rook on \(hint.to.name): castles")
            }
        }
        return parts.joined(separator: ". ")
    }
}

/// Non-AR RealityKit 3D chess board rendered over the MatchView backdrop.
struct ChessBoard3DView: View {
    let snapshot: BoardSnapshot
    let onTap: (Square) -> Void
    /// Board built and pieces placed (the intro cover may lift).
    var onReady: (() -> Void)? = nil
    /// False while something covers the board. If the board is built while unrevealed, the pieces
    /// deal in once it is revealed; built while revealed (or with Reduce Motion), they appear in place.
    var revealed: Bool = true
    /// False after the garden flight: the painted pieces on the table turn into these, in place.
    var dealsIn: Bool = true
    /// Deal-in finished (or skipped): the board is live.
    var onSettled: (() -> Void)? = nil
    /// Step `i` of `batch` just landed (sounds and haptics fire here).
    var onLanded: ((MoveAnimationBatch, Int) -> Void)? = nil
    var veil: EffectVeilState? = nil
    /// Must be the framing of the garden drawn behind the board.
    var framing: GardenSeat.Framing = .match
    /// Every tap on the board, also while input is locked.
    var onAnyTap: (() -> Void)? = nil
    /// Set where the board can be panned and zoomed. The garden behind it must follow the same one.
    var look: BoardLookControl? = nil
    var canLook = true

    @Environment(\.hapticsOn) private var hapticsOn
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var scene = BoardScene()

    var body: some View {
        GeometryReader { proxy in
            board(size: proxy.size)
                .overlay(alignment: .topLeading) { if Self.reportsPlacement { placementProbe } }
        }
    }

    private struct LookPreparation: Equatable {
        let theme: BoardTheme
        let revealed: Bool
        let wanted: Bool
    }

    private static let reportsPlacement = ProcessInfo.processInfo.arguments.contains("-uiTestCards")

    /// UI tests of the new cards read here whether every piece stands where the position says.
    private var placementProbe: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            Text(scene.misplaced())
                .font(.system(size: 1))
                .opacity(0.01)
                .accessibilityIdentifier("uiTestPlacement")
            if let look {
                Text(look.spoken)
                    .font(.system(size: 1))
                    .opacity(0.01)
                    .accessibilityIdentifier("uiTestLook")
            }
        }
        .allowsHitTesting(false)
    }

    private func board(size: CGSize) -> some View {
        RealityView { content in
            content.camera = .virtual
            configureScene()
            scene.fit(size)
            scene.build(into: &content, snapshot: snapshot, hapticsEnabled: hapticsOn)
        } update: { _ in
            // Reveal first: a rematch arrives together with the intro cover, so the new board must see it.
            scene.reveal(revealed)
            scene.onLanded = onLanded
            scene.sync(snapshot, hapticsEnabled: hapticsOn)
        } placeholder: {
            Color.clear
        }
        .task {
            configureScene()
            await scene.loadTemplates()
            scene.finishInitialSync(snapshot)
            scene.startEffects(reduceMotion: reduceMotion, veil: veil)
        }
        .task(id: LookPreparation(theme: snapshot.boardTheme, revealed: revealed, wanted: look != nil)) {
            guard let look else { return }
            look.isReady = false
            guard revealed else { return }
            // Not while the pieces drop.
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            look.isReady = await scene.buildSurround(theme: snapshot.boardTheme)
        }
        .onChange(of: revealed) { _, value in
            scene.reveal(value)
        }
        .onChange(of: size) { _, value in
            scene.fit(value)
        }
        .onChange(of: framing) { _, value in
            scene.frame(value)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { scene.effects?.director.suspend() }
        }
        .background(.clear)
        .gesture(
            SpatialTapGesture()
                .targetedToAnyEntity()
                .onEnded { value in
                    // The end of a pan is no tap.
                    guard look?.fingersMoved != true else { return }
                    scene.effects?.director.skip()
                    onAnyTap?()
                    guard !snapshot.inputLocked, !scene.isAnimating else { return }
                    if let square = scene.square(forEntity: value.entity) {
                        onTap(square)
                    }
                }
        )
        .gesture(BoardLookGesture(control: look, size: size, framing: framing, reduceMotion: reduceMotion,
                                  isOn: canLook && look?.isReady == true))
        .onDisappear {
            look?.reset()
            look?.isReady = false
            scene.cancelTasks()
        }
        .accessibilityIdentifier("board3D")
        .accessibilityValue(snapshot.spokenBoard)
    }

    private func configureScene() {
        scene.frame(framing)
        look?.onMove = { [weak scene] in scene?.look(at: $0) }
        scene.onReady = onReady
        scene.onSettled = onSettled
        scene.onLanded = onLanded
        scene.dealAllowed = !reduceMotion
        scene.configureDealIn(armed: dealsIn && !revealed && !reduceMotion)
        scene.reveal(revealed)
    }
}

// MARK: - BoardScene

@MainActor
@Observable
final class BoardScene {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "AugmentedChess", category: "BoardScene")
    private static var cachedTemplates: [PieceKind: Entity] = [:]
    private static var preloadTask: Task<Void, Never>?

    private enum Layout {
        static let squareSize: Float = 0.12
        static let boardSize: Float = 0.96
        static let tileHeight: Float = 0.012
        static let frameSize: Float = 1.08
        /// Lies flush in the drawn table top (`GardenScene.boardSurface`).
        static let frameHeight: Float = 0.01
        static let frameTopY: Float = -0.004
        static let trimWidth: Float = 0.01
        static let trimHeight: Float = 0.004
        static let overlaySize: Float = 0.115
        static let contactShadowY: Float = 0.0008
        static let contactShadowDiameter: Float = 0.118
        static let overlayY: Float = 0.002
        static let markerY: Float = 0.0024
        static let haloY: Float = 0.0014
        /// The floor of a missing square: flush with the undersides of the tiles beside it, so it leaves no gap.
        static let voidCapY: Float = -tileHeight
        static let coordY: Float = -0.0032
        static let coordOffset: Float = 0.515
        static let coordSize: Float = 0.044
        static let moveDotDiameter: Float = 0.035
        /// Marker on an occupied square: wide enough to show around a standing piece.
        static let occupiedDotDiameter: Float = 0.108
        static let ringBarThickness: Float = 0.010
        static let haloDiameter: Float = 0.095
        static let crackY: Float = 0.0011
        static let badgeSize: Float = 0.064
        /// Beside the piece's head, short of the head of the piece next to it.
        static let badgeOffset: Float = 0.046
        /// The turns until a shield is back stand on the foot of their piece, in the near outer corner of its square.
        static let countSize: Float = 0.058
        static let countOffset: SIMD3<Float> = [0.022, -0.028, 0.10]
        static let countY: Float = 0.03

        static func badgeY(above kind: PieceKind) -> Float {
            switch kind {
            case .pawn: 0.122
            case .rook: 0.167
            case .knight: 0.192
            case .bishop: 0.203
            case .queen: 0.235
            case .king: 0.268
            }
        }

        /// Per-piece scale tuned so all six silhouettes separate cleanly in 3D portrait view
        /// while staying comfortably inside the 0.12 m square footprint.
        static func pieceScale(for kind: PieceKind) -> SIMD3<Float> {
            switch kind {
            case .pawn:   SIMD3<Float>(0.190, 0.172, 0.190) // ~0.097 m tall, a plain ball
            case .rook:   SIMD3<Float>(0.215, 0.215, 0.215) // ~0.137 m tall, four battlements round a well
            case .knight: SIMD3<Float>(0.212, 0.210, 0.212) // ~0.165 m tall, golden mane
            case .bishop: SIMD3<Float>(0.205, 0.192, 0.205) // ~0.173 m tall, mitre with a golden cleft
            case .queen:  SIMD3<Float>(0.212, 0.215, 0.212) // ~0.205 m tall, open crown with pearls
            case .king:   SIMD3<Float>(0.212, 0.238, 0.212) // ~0.238 m tall, golden cross seen from every side
            }
        }
    }

    private enum Anim {
        static let liftHeight: Float = 0.06
        static let liftDuration: TimeInterval = 0.12
        static let slideDuration: TimeInterval = 0.26
        static let settleDuration: TimeInterval = 0.10
        static let captureDuration: TimeInterval = 0.18
        static let shieldFlashDuration: TimeInterval = 0.40
        static let viewerFlipDuration: TimeInterval = 0.35
        // Deal-in (Phase 7a1): pieces drop onto the board, back ranks first, on a still camera.
        static let dealHeight: Float = 0.35
        static let dealStartScale: Float = 0.85
        static let dealDrop: TimeInterval = 0.22
        static let dealSquash: TimeInterval = 0.08
        static let dealStagger: TimeInterval = 0.016
        // Phase 7c piece motion.
        static let arcApex: Float = 0.10
        static let knightApex: Float = 0.16
        static let slideApex: Float = 0.05
        static let knightTilt: Float = 0.26
        static let hopDuration: TimeInterval = 0.28
        static let slideBase: TimeInterval = 0.16
        static let slidePerSquare: TimeInterval = 0.025
        static let slideMax: TimeInterval = 0.34
        static let squashScale: SIMD3<Float> = [1.08, 0.88, 1.08]
        static let squashDuration: TimeInterval = 0.09
        static let settleMargin: TimeInterval = 0.05
        static let dustDuration: TimeInterval = 0.25
        static let knockDistance: Float = 0.25
        static let knockTip: Float = 70 * .pi / 180
        static let knockDuration: TimeInterval = 0.32
        static let shakeAmplitude: Float = 0.003
        static let selectLift: Float = 0.025
        static let bobAmplitude: Float = 0.004
        static let bobPeriod: TimeInterval = 1.2
        static let illegalShake: Float = 0.008
        // Phase 7d: check nudge and checkmate.
        static let nudgeFraction: Float = 0.015
        static let nudgeDuration: TimeInterval = 0.25
        static let toppleSlide: Float = 0.55 * 0.12
        static let toppleRadius: Float = 0.035
    }

    private struct ThemeKey: Equatable {
        let board: BoardTheme
        let piece: PieceTheme
    }

    private struct PieceMeta: Equatable {
        let kind: PieceKind
        let color: PlayerColor
    }

    private struct OverlayMaterials {
        let kingCapturable: UnlitMaterial
        let selected: UnlitMaterial
        let pendingTo: UnlitMaterial
        let captureRing: UnlitMaterial
        let moveDot: UnlitMaterial
        let augmentDot: UnlitMaterial
        let lastMove: UnlitMaterial
        let sanctuary: UnlitMaterial
        let ghost: UnlitMaterial
        let voidCap: UnlitMaterial
        let shieldFlash: UnlitMaterial
        let halo: UnlitMaterial

        init() {
            let red = UIColor(red: 0.78, green: 0.19, blue: 0.16, alpha: 1)
            let gold = UIColor(red: 0.83, green: 0.65, blue: 0.22, alpha: 1)
            let sage = UIColor(red: 0.30, green: 0.50, blue: 0.34, alpha: 1)
            let teal = UIColor(red: 0.18, green: 0.62, blue: 0.60, alpha: 1)
            let obsidian = UIColor(red: 0.08, green: 0.08, blue: 0.09, alpha: 1)

            kingCapturable = BoardScene.unlitMaterial(color: red, opacity: 0.55)
            selected = BoardScene.unlitMaterial(color: gold, opacity: 0.45)
            pendingTo = BoardScene.unlitMaterial(color: gold, opacity: 0.60)
            captureRing = BoardScene.unlitMaterial(color: red, opacity: 0.60)
            moveDot = BoardScene.unlitMaterial(color: sage, opacity: 0.55)
            augmentDot = BoardScene.unlitMaterial(color: gold, opacity: 0.65)
            let lastGold = UIColor(red: 0.86, green: 0.63, blue: 0.15, alpha: 1)
            lastMove = BoardScene.unlitMaterial(color: lastGold, opacity: 0.44)
            sanctuary = BoardScene.unlitMaterial(color: teal, opacity: 0.32)
            ghost = BoardScene.unlitMaterial(color: .white, opacity: 0.25)
            voidCap = BoardScene.unlitMaterial(color: obsidian, opacity: 0.85)
            shieldFlash = BoardScene.unlitMaterial(color: gold, opacity: 0.78)
            halo = BoardScene.unlitMaterial(color: gold, opacity: 0.55)
        }
    }

    /// First stored property, so `sceneInit` covers the entities and materials below.
    @ObservationIgnored private let initMark = FlowTiming.now()

    // Scene graph
    @ObservationIgnored private let root = AnchorEntity(world: .zero)
    @ObservationIgnored private let boardRoot = Entity()
    @ObservationIgnored private let coordRoot = Entity()
    @ObservationIgnored private let cameraAnchor = AnchorEntity(world: .zero)
    @ObservationIgnored private let camera = PerspectiveCamera()

    @ObservationIgnored private var frameEntity: ModelEntity?
    @ObservationIgnored private var trimBars: [ModelEntity] = []
    @ObservationIgnored private var squares: [ModelEntity] = []
    @ObservationIgnored private var voidCaps: [ModelEntity] = []
    @ObservationIgnored private var overlays: [ModelEntity] = []
    @ObservationIgnored private var captureRings: [Entity] = []
    @ObservationIgnored private var moveDots: [ModelEntity] = []
    @ObservationIgnored private var dotMeshes: (small: MeshResource, wide: MeshResource)?
    @ObservationIgnored private var halos: [ModelEntity] = []
    @ObservationIgnored private var contactShadows: [ModelEntity] = []
    @ObservationIgnored private var fileLabels: [ModelEntity] = []
    @ObservationIgnored private var rankLabels: [ModelEntity] = []

    @ObservationIgnored private var pieces: [PieceID: Entity] = [:]
    /// The taken pieces on the table, by the player who took them.
    @ObservationIgnored private var captured: [PlayerColor: [(kind: PieceKind, entity: Entity)]] = [:]
    /// The first step of this batch already stood on the board as a preview.
    @ObservationIgnored private var firstStepShown = false
    /// Pieces sliding without a move (a preview, its undo, a swap), until they stand.
    @ObservationIgnored private var slides: [PieceID: (motion: AnimationPlaybackController, ends: Date)] = [:]
    /// Pieces that rise again after their landing, by entity.
    @ObservationIgnored private var landings: [ObjectIdentifier: (rise: AnimationPlaybackController, target: SIMD3<Float>, until: Date)] = [:]
    @ObservationIgnored private var cardMarks: [PlacedMark: ModelEntity] = [:]
    @ObservationIgnored private var badges: [PieceID: PieceBadgeMark] = [:]
    @ObservationIgnored private var markMaterials: [CardMark: UnlitMaterial] = [:]
    @ObservationIgnored private var pieceMeta: [PieceID: PieceMeta] = [:]
    @ObservationIgnored private var templates: [PieceKind: Entity] = [:]

    // Materials
    @ObservationIgnored private let overlayMaterials = OverlayMaterials()
    @ObservationIgnored private var whitePieceMaterial = PhysicallyBasedMaterial()
    @ObservationIgnored private var blackPieceMaterial = PhysicallyBasedMaterial()

    // Sync & animation state
    @ObservationIgnored var onReady: (() -> Void)?
    @ObservationIgnored var onSettled: (() -> Void)?
    @ObservationIgnored private var dealInArmed = false
    @ObservationIgnored private var dealInStarted = false
    @ObservationIgnored private var isRevealed = false
    @ObservationIgnored private var isSettled = false
    @ObservationIgnored private var dealTask: Task<Void, Never>?
    @ObservationIgnored private var dealGeneration = 0
    /// False with Reduce Motion: boards appear in place.
    @ObservationIgnored var dealAllowed = true
    @ObservationIgnored private var isBuilt = false
    @ObservationIgnored private var templatesLoaded = false
    @ObservationIgnored private var isReady = false
    @ObservationIgnored private var lastSequence: Int = -1
    @ObservationIgnored private var viewSize = CGSize(width: 393, height: 852)
    @ObservationIgnored private var framing = GardenSeat.Framing.match
    @ObservationIgnored private var look = BoardLook.rest
    @ObservationIgnored private var surround: GardenSurround?
    @ObservationIgnored private var surroundTheme: BoardTheme?
    @ObservationIgnored private var surroundFrames: (any Cancellable)?
    @ObservationIgnored private var lastViewer: PlayerColor?
    @ObservationIgnored private var lastThemeKey: ThemeKey?
    @ObservationIgnored private var lastSnapshot: BoardSnapshot?
    @ObservationIgnored private var latestSnapshot: BoardSnapshot?
    @ObservationIgnored private var hapticsEnabled = true
    @ObservationIgnored private var animationGeneration = 0
    @ObservationIgnored private var animationTask: Task<Void, Never>?
    @ObservationIgnored private var flashTasks: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var flashingSquares: Set<Int> = []

    // Phase 7c motion
    @ObservationIgnored var onLanded: ((MoveAnimationBatch, Int) -> Void)?
    @ObservationIgnored private var dustPool: [ModelEntity] = []
    @ObservationIgnored private var nextDust = 0
    @ObservationIgnored private var dyingEntities: [Entity] = []
    @ObservationIgnored private var shownSelection: Square?
    @ObservationIgnored private var lifted: (Entity, Transform)?
    /// The piece that was held last, on its way down.
    @ObservationIgnored private var settling: (model: Entity, base: Float, ends: Date)?
    @ObservationIgnored private var lastRejectSequence = 0
    @ObservationIgnored private var bobTask: Task<Void, Never>?
    @ObservationIgnored private var markerTask: Task<Void, Never>?
    @ObservationIgnored private var shakeTask: Task<Void, Never>?

    // Phase 7d: set while the match-ending move plays; everything here is undone in `clearMotionState`.
    @ObservationIgnored private var finishing: KingFall?
    @ObservationIgnored private var fallenKing: Entity?
    @ObservationIgnored private var toppleTask: Task<Void, Never>?
    /// Red rim on the checked king's square; created on the first check.

    @ObservationIgnored private(set) var isAnimating = false
    @ObservationIgnored private(set) var effects: EffectBoard?
    /// Effects asked for before the board stood.
    @ObservationIgnored private var wantedEffects: (reduceMotion: Bool, veil: EffectVeilState?)?
    @ObservationIgnored private var effectLights: [DirectionalLight] = []

    // MARK: - Build & Lifecycle

    init() {
        FlowTiming.add(.sceneInit, since: initMark)
    }

    func build(into content: inout RealityViewCameraContent, snapshot: BoardSnapshot, hapticsEnabled: Bool) {
        self.hapticsEnabled = hapticsEnabled
        let isNew = !isBuilt
        if isNew { EffectReport.shared?.boardBuilt() }
        assemble(snapshot)
        guard isNew else { return }
        configureCamera()
        content.add(root)
        content.add(cameraAnchor)
    }

    /// Board, lights and pieces without the match's camera. Returns what a renderer has to show.
    @discardableResult
    func assemble(_ snapshot: BoardSnapshot) -> Entity {
        latestSnapshot = snapshot
        guard !isBuilt else { return root }
        isBuilt = true
        let buildMark = FlowTiming.now()

        let boardStyle = BoardThemeStyle.forTheme(snapshot.boardTheme)
        updatePieceMaterials(snapshot.pieceTheme)
        lastThemeKey = ThemeKey(board: snapshot.boardTheme, piece: snapshot.pieceTheme)

        root.addChild(boardRoot)
        root.addChild(coordRoot)
        FlowTiming.measure(.lights) { buildLights() }
        FlowTiming.measure(.frame) { buildFrame(theme: snapshot.boardTheme) }
        FlowTiming.measure(.squares) { buildSquaresAndOverlays(theme: snapshot.boardTheme) }
        FlowTiming.measure(.labels) { buildCoordinateLabels(style: boardStyle) }
        seat(snapshot.viewer, showCoordinates: snapshot.showCoordinates)
        FlowTiming.add(.build, since: buildMark)

        if applyCachedTemplatesIfAvailable() || templatesLoaded {
            finishInitialSync(snapshot)
        }
        return root
    }

    /// Turns the board to a player at once.
    func seat(_ viewer: PlayerColor, showCoordinates: Bool) {
        applyViewer(viewer, animated: false)
        layoutCoordinates(viewer: viewer, show: showCoordinates)
    }

    static func preloadTemplates() async {
        if cachedTemplates.count == PieceKind.allCases.count { return }
        if let existing = preloadTask {
            await existing.value
            return
        }
        let mark = FlowTiming.begin(.preload)
        defer { FlowTiming.end(mark) }
        // Load the six piece kinds concurrently; each load suspends off the main thread.
        let task = Task { @MainActor in
            await withTaskGroup(of: Void.self) { group in
                for kind in PieceKind.allCases where cachedTemplates[kind] == nil {
                    group.addTask { @MainActor in
                        let entity = await loadTemplate(for: kind)
                        if cachedTemplates[kind] == nil { cachedTemplates[kind] = entity }
                    }
                }
            }
        }
        preloadTask = task
        await task.value
        preloadTask = nil
    }

    private static func loadTemplate(for kind: PieceKind) async -> Entity {
        let name = resourceName(for: kind)
        let url = Bundle.main.url(forResource: name, withExtension: "usdz", subdirectory: "Pieces")
            ?? Bundle.main.url(forResource: name, withExtension: "usdz", subdirectory: nil)
        guard let url else {
            logger.warning("Missing USDZ asset for \(name, privacy: .public); using fallback cylinder")
            return makeFallbackTemplate(for: kind)
        }
        do {
            return try await Entity(contentsOf: url)
        } catch {
            logger.error("Failed to load USDZ for \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return makeFallbackTemplate(for: kind)
        }
    }

    private func applyCachedTemplatesIfAvailable() -> Bool {
        guard Self.cachedTemplates.count == PieceKind.allCases.count else { return false }
        if templates.isEmpty {
            templates = Self.cachedTemplates
        }
        templatesLoaded = true
        return true
    }

    func loadTemplates() async {
        if !applyCachedTemplatesIfAvailable() {
            await Self.preloadTemplates()
            _ = applyCachedTemplatesIfAvailable()
        }
    }

    func finishInitialSync(_ snapshot: BoardSnapshot) {
        guard isBuilt, templatesLoaded, !isReady else { return }
        let syncMark = FlowTiming.now()
        defer { FlowTiming.add(.sync, since: syncMark) }
        let current = latestSnapshot ?? snapshot
        isReady = true
        lastSequence = current.batch.sequence
        lastSnapshot = current
        FlowTiming.measure(.spawn) { reconcile(current.drawn) }
        applyOverlays(current)
        applyTheme(board: current.boardTheme, piece: current.pieceTheme)
        applyViewer(current.viewer, animated: false)
        layoutCoordinates(viewer: current.viewer, show: current.showCoordinates)
        if dealInArmed {
            isAnimating = true
            for entity in pieces.values { entity.isEnabled = false }
            onReady?()
            if isRevealed { startDealIn() }
        } else {
            onReady?()
            markSettled()
        }
    }

    // MARK: - Deal-In

    /// Only takes effect before the first sync.
    func configureDealIn(armed: Bool) {
        guard !isReady else { return }
        dealInArmed = armed
    }

    /// A new match on the reused scene: deal again once the intro cover lifts.
    private func rearmDealIn() {
        dealGeneration &+= 1
        isSettled = false
        dealInStarted = false
        guard dealAllowed, !isRevealed else {
            dealInArmed = false
            markSettled()
            return
        }
        dealInArmed = true
        isAnimating = true
        for entity in pieces.values { entity.isEnabled = false }
    }

    func reveal(_ revealed: Bool) {
        isRevealed = revealed
        guard revealed, isReady, dealInArmed, !dealInStarted else { return }
        startDealIn()
    }

    private func markSettled() {
        guard !isSettled else { return }
        isSettled = true
        if let wantedEffects { startEffects(reduceMotion: wantedEffects.reduceMotion, veil: wantedEffects.veil) }
        onSettled?()
    }

    private func startDealIn() {
        dealInStarted = true
        dealGeneration &+= 1
        let generation = dealGeneration
        // Back ranks first, then pawns; files left to right.
        var keyed: [(key: Int, entity: Entity)] = []
        for (id, entity) in pieces {
            guard let meta = pieceMeta[id], let index = square(forEntity: entity)?.index else { continue }
            let colorBand = meta.color == .white ? 0 : 8
            keyed.append(((meta.kind == .pawn ? 16 : 0) + colorBand + (index & 7), entity))
        }
        let order = keyed.sorted { $0.key < $1.key }.map(\.entity)

        dealTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                // A cancelled deal (rematch mid-deal) must not touch the next board.
                if generation == self.dealGeneration { self.finishDealIn() }
            }
            for entity in order {
                if Task.isCancelled { return }
                self.drop(entity)
                try? await Task.sleep(for: .seconds(Anim.dealStagger))
            }
            try? await Task.sleep(for: .seconds(Anim.dealDrop + Anim.dealSquash + 0.02))
        }
    }

    private func finishDealIn() {
        for entity in pieces.values { entity.isEnabled = true }
        isAnimating = false
        if let latest = latestSnapshot {
            reconcile(latest.drawn)
            applyOverlays(latest)
        }
        // A rematch keeps its effects: what they drew on falling pieces comes down with them.
        if !Task.isCancelled { effects?.director.settled(moving: false) }
        markSettled()
    }

    /// One piece: fall from above, then a quick squash on landing.
    private func drop(_ entity: Entity) {
        var landed = entity.transform
        landed.scale = [1, 1, 1]
        var above = landed
        above.translation.y += Anim.dealHeight
        above.scale = SIMD3(repeating: Anim.dealStartScale)
        entity.transform = above
        entity.isEnabled = true
        entity.move(to: landed, relativeTo: entity.parent, duration: Anim.dealDrop, timingFunction: .easeIn)
        Task { @MainActor [weak self, weak entity] in
            try? await Task.sleep(for: .seconds(Anim.dealDrop))
            guard let entity, !Task.isCancelled else { return }
            var squashed = landed
            squashed.scale = [1.06, 0.92, 1.06]
            entity.transform = squashed
            let rise = entity.move(to: landed, relativeTo: entity.parent, duration: Anim.dealSquash, timingFunction: .easeOut)
            self?.noteLanding(of: entity, rise, at: landed.translation)
        }
    }

    /// A piece that has come down gets its full height back by itself. Setting its place or size before the first
    /// frame of that is drawn ends the motion, and its start is written once more: the piece would stay flat.
    private func noteLanding(of entity: Entity, _ rise: AnimationPlaybackController, at target: SIMD3<Float>) {
        landings[ObjectIdentifier(entity)] = (rise, target, Date(timeIntervalSinceNow: 5))
    }

    private func isLanding(_ entity: Entity, at target: SIMD3<Float>) -> Bool {
        guard let landing = landings[ObjectIdentifier(entity)] else { return false }
        if landing.rise.isComplete || landing.until < Date() || simd_distance(landing.target, target) > 0.001 {
            landings[ObjectIdentifier(entity)] = nil
            return false
        }
        return true
    }

    func cancelTasks() {
        wantedEffects = nil
        dealTask?.cancel()
        dealTask = nil
        animationGeneration &+= 1
        animationTask?.cancel()
        animationTask = nil
        for task in flashTasks.values { task.cancel() }
        flashTasks.removeAll()
        flashingSquares.removeAll()
        clearMotionState()
        effects?.director.clear()
        isAnimating = false
    }

    func reset() {
        cancelTasks()

        for entity in pieces.values {
            entity.removeFromParent()
        }
        pieces.removeAll()
        clearCaptured()
        pieceMeta.removeAll()
        slides.removeAll()
        landings.removeAll()
        badges.removeAll()
        lastSequence = -1
        lastSnapshot = nil
    }

    // MARK: - Scene Construction

    private func buildLights() {
        // Sculptural 3-point rig tuned for satin pieces: a ~60 deg front-left key light
        // carves curved form without blowing out white albedo or throwing edge shadows onto
        // the frame; a restrained cool fill deepens tonal contrast; a high back rim lifts
        // top crowns, crosses, and knight profiles on dark pieces.
        let keyLight = DirectionalLight()
        keyLight.light.color = UIColor(red: 1.0, green: 0.975, blue: 0.935, alpha: 1)
        keyLight.light.intensity = 1250
        keyLight.shadow = DirectionalLightComponent.Shadow(maximumDistance: 5.0, depthBias: 0.7)
        keyLight.look(at: [0, 0, 0], from: [-1.45, 3.15, 1.15], relativeTo: nil)
        root.addChild(keyLight)

        let fillLight = DirectionalLight()
        fillLight.light.color = UIColor(red: 0.84, green: 0.91, blue: 1.0, alpha: 1)
        fillLight.light.intensity = 300
        fillLight.shadow = nil
        fillLight.look(at: [0, 0, 0], from: [2.4, 1.6, 1.0], relativeTo: nil)
        root.addChild(fillLight)

        let rimLight = DirectionalLight()
        rimLight.light.color = UIColor(red: 0.98, green: 0.97, blue: 0.95, alpha: 1)
        rimLight.light.intensity = 540
        rimLight.shadow = nil
        rimLight.look(at: [0, 0, 0], from: [0.35, 2.40, -2.30], relativeTo: nil)
        root.addChild(rimLight)
        effectLights = [keyLight, fillLight, rimLight]
    }

    private func buildFrame(theme: BoardTheme) {
        let style = BoardThemeStyle.forTheme(theme)
        let frameMat = BoardTextures.frameMaterial(theme)
        let frameMesh = Self.frameMesh() ?? .generateBox(
            size: [Layout.frameSize, Layout.frameHeight, Layout.frameSize],
            cornerRadius: 0.004
        )
        let frame = ModelEntity(mesh: frameMesh, materials: [frameMat])
        frame.position = [0, Layout.frameTopY - Layout.frameHeight * 0.5, 0]
        boardRoot.addChild(frame)
        frameEntity = frame

        let trimMat = Self.trimMaterial(style: style)
        let outerLen = Layout.boardSize + Layout.trimWidth * 2
        let offset = Layout.boardSize * 0.5 + Layout.trimWidth * 0.5
        let trimY = Layout.frameTopY + Layout.trimHeight * 0.5

        let specs: [(SIMD3<Float>, SIMD3<Float>)] = [
            ([outerLen, Layout.trimHeight, Layout.trimWidth], [0, trimY, -offset]),
            ([outerLen, Layout.trimHeight, Layout.trimWidth], [0, trimY, offset]),
            ([Layout.trimWidth, Layout.trimHeight, Layout.boardSize], [-offset, trimY, 0]),
            ([Layout.trimWidth, Layout.trimHeight, Layout.boardSize], [offset, trimY, 0]),
        ]
        trimBars = specs.map { size, pos in
            let bar = ModelEntity(mesh: .generateBox(size: size), materials: [trimMat])
            bar.position = pos
            boardRoot.addChild(bar)
            return bar
        }
    }

    /// The frame as four strips around the squares, so that a missing square is a real hole. One mesh,
    /// with the wood laid over the whole outer square, so the grain is not squeezed into a strip.
    private static func frameMesh() -> MeshResource? {
        let outer = Layout.frameSize / 2, inner = Layout.boardSize / 2
        let up = SIMD3<Float>(0, Layout.frameHeight / 2, 0)
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = [], indices: [UInt32] = []
        // Corners go counterclockwise as seen from the side the normal points to.
        func quad(_ corners: [SIMD3<Float>], _ normal: SIMD3<Float>) {
            let first = UInt32(positions.count)
            for p in corners {
                positions.append(p)
                normals.append(normal)
                uvs.append(SIMD2<Float>(0.5 + p.x / Layout.frameSize, 0.5 - p.z / Layout.frameSize))
            }
            indices += [first, first + 1, first + 2, first, first + 2, first + 3]
        }
        // Tops: the far and near strips run the full width, the side strips fill in between.
        let strips: [(x0: Float, x1: Float, z0: Float, z1: Float)] = [
            (-outer, outer, -outer, -inner), (-outer, outer, inner, outer),
            (-outer, -inner, -inner, inner), (inner, outer, -inner, inner),
        ]
        for s in strips {
            quad([[s.x0, up.y, s.z1], [s.x1, up.y, s.z1], [s.x1, up.y, s.z0], [s.x0, up.y, s.z0]], [0, 1, 0])
        }
        // Sides: the outer edge faces out, the inner edge faces into the holes.
        let directions: [SIMD3<Float>] = [[0, 0, 1], [0, 0, -1], [1, 0, 0], [-1, 0, 0]]
        for direction in directions {
            for (distance, facing) in [(outer, direction), (inner, -direction)] {
                let middle = direction * distance
                let along = simd_cross(SIMD3<Float>(0, 1, 0), facing) * distance
                let low: SIMD3<Float> = middle - up, high: SIMD3<Float> = middle + up
                quad([low - along, low + along, high + along, high - along], facing)
            }
        }
        var descriptor = MeshDescriptor(name: "frame")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }

    /// A square with a fine bevel round its top, so that neighbours part in a thin line. The sides stay full
    /// width, so nothing shows between two squares.
    private static func tileMesh() -> MeshResource? {
        let half = Layout.squareSize / 2, high = Layout.tileHeight / 2, bevel: Float = 0.0014
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], uvs: [SIMD2<Float>] = [], indices: [UInt32] = []
        func quad(_ corners: [SIMD3<Float>], _ normal: SIMD3<Float>) {
            let first = UInt32(positions.count)
            for p in corners {
                positions.append(p)
                normals.append(simd_normalize(normal))
                uvs.append(SIMD2<Float>(0.5 + p.x / Layout.squareSize, 0.5 - p.z / Layout.squareSize))
            }
            indices += [first, first + 1, first + 2, first, first + 2, first + 3]
        }
        let top = half - bevel, up = SIMD3<Float>(0, 1, 0)
        quad([[-top, high, top], [top, high, top], [top, high, -top], [-top, high, -top]], up)
        quad([[-half, -high, -half], [half, -high, -half], [half, -high, half], [-half, -high, half]], -up)
        let directions: [SIMD3<Float>] = [[0, 0, 1], [0, 0, -1], [1, 0, 0], [-1, 0, 0]]
        for facing in directions {
            let along = simd_cross(up, facing)
            let low = facing * half - up * high, rim = facing * half + up * (high - bevel), edge = facing * top + up * high
            quad([low - along * half, low + along * half, rim + along * half, rim - along * half], facing)
            quad([rim - along * half, rim + along * half, edge + along * top, edge - along * top], facing + up)
        }
        var descriptor = MeshDescriptor(name: "tile")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }

    private func buildSquaresAndOverlays(theme: BoardTheme) {
        let tileMesh = Self.tileMesh() ?? .generateBox(size: [Layout.squareSize, Layout.tileHeight, Layout.squareSize])
        let tileCollision = CollisionComponent(shapes: [.generateBox(size: [Layout.squareSize, Layout.tileHeight, Layout.squareSize])])
        let overlayMesh = MeshResource.generatePlane(width: Layout.overlaySize, depth: Layout.overlaySize)
        let dotMesh = MeshResource.generatePlane(
            width: Layout.moveDotDiameter,
            depth: Layout.moveDotDiameter,
            cornerRadius: Layout.moveDotDiameter * 0.5
        )
        let wideDotMesh = MeshResource.generatePlane(
            width: Layout.occupiedDotDiameter,
            depth: Layout.occupiedDotDiameter,
            cornerRadius: Layout.occupiedDotDiameter * 0.5
        )
        dotMeshes = (small: dotMesh, wide: wideDotMesh)
        let haloMesh = MeshResource.generatePlane(
            width: Layout.haloDiameter,
            depth: Layout.haloDiameter,
            cornerRadius: Layout.haloDiameter * 0.5
        )
        let contactShadowMesh = MeshResource.generatePlane(
            width: Layout.contactShadowDiameter,
            depth: Layout.contactShadowDiameter
        )
        let contactShadowMat = Self.contactShadowMaterial()

        squares.reserveCapacity(64)
        let voidCapMesh = MeshResource.generatePlane(width: Layout.squareSize, depth: Layout.squareSize)
        voidCaps.reserveCapacity(64)
        overlays.reserveCapacity(64)
        captureRings.reserveCapacity(64)
        moveDots.reserveCapacity(64)
        halos.reserveCapacity(64)
        contactShadows.reserveCapacity(64)

        for index in 0..<64 {
            let sq = Square(index: index)
            let pos = Self.squarePosition(sq)
            let isLight = (sq.file + sq.rank) % 2 == 1
            let tileMat = BoardTextures.squareMaterial(theme, isLight: isLight, index: index)

            let tile = ModelEntity(mesh: tileMesh, materials: [tileMat])
            tile.name = "sq-\(index)"
            tile.position = [pos.x, -Layout.tileHeight * 0.5, pos.z]
            tile.components.set(InputTargetComponent())
            tile.components.set(tileCollision)
            boardRoot.addChild(tile)
            squares.append(tile)

            let voidCap = ModelEntity(mesh: voidCapMesh, materials: [overlayMaterials.voidCap])
            voidCap.position = [pos.x, Layout.voidCapY, pos.z]
            voidCap.isEnabled = false
            boardRoot.addChild(voidCap)
            voidCaps.append(voidCap)

            let overlay = ModelEntity(mesh: overlayMesh, materials: [overlayMaterials.selected])
            overlay.position = [pos.x, Layout.overlayY, pos.z]
            overlay.isEnabled = false
            boardRoot.addChild(overlay)
            overlays.append(overlay)

            let ring = Self.makeCaptureRing(material: overlayMaterials.captureRing)
            ring.position = [pos.x, Layout.markerY, pos.z]
            ring.isEnabled = false
            boardRoot.addChild(ring)
            captureRings.append(ring)

            let dot = ModelEntity(mesh: dotMesh, materials: [overlayMaterials.moveDot])
            dot.position = [pos.x, Layout.markerY, pos.z]
            dot.isEnabled = false
            boardRoot.addChild(dot)
            moveDots.append(dot)

            let halo = ModelEntity(mesh: haloMesh, materials: [overlayMaterials.halo])
            halo.position = [pos.x, Layout.haloY, pos.z]
            halo.isEnabled = false
            boardRoot.addChild(halo)
            halos.append(halo)

            let contactShadow = ModelEntity(mesh: contactShadowMesh, materials: [contactShadowMat])
            contactShadow.position = [pos.x, Layout.contactShadowY, pos.z]
            contactShadow.isEnabled = false
            boardRoot.addChild(contactShadow)
            contactShadows.append(contactShadow)
            if dustPool.count < 4 {
                let ring = ModelEntity(mesh: contactShadowMesh, materials: [contactShadowMat])
                ring.isEnabled = false
                boardRoot.addChild(ring)
                dustPool.append(ring)
            }
        }
    }

    private func buildCoordinateLabels(style: BoardThemeStyle) {
        let mesh = MeshResource.generatePlane(width: Layout.coordSize, depth: Layout.coordSize)
        let files = ["a", "b", "c", "d", "e", "f", "g", "h"]
        let ranks = ["1", "2", "3", "4", "5", "6", "7", "8"]

        fileLabels = files.map { text in
            let mat = Self.coordinateMaterial(label: text, ink: style.coordinateInk)
            let entity = ModelEntity(mesh: mesh, materials: [mat])
            coordRoot.addChild(entity)
            return entity
        }
        rankLabels = ranks.map { text in
            let mat = Self.coordinateMaterial(label: text, ink: style.coordinateInk)
            let entity = ModelEntity(mesh: mesh, materials: [mat])
            coordRoot.addChild(entity)
            return entity
        }
    }

    private func configureCamera() {
        camera.camera.fieldOfViewInDegrees = Float(framing.fieldOfViewDegrees)
        camera.camera.fieldOfViewOrientation = .vertical
        cameraAnchor.addChild(camera)
        camera.transform = restingCamera
    }

    /// The player's seat at the garden table, so the board stands on the drawn table, or where the
    /// player has moved the camera from there.
    private var restingCamera: Transform {
        let at = GardenSeat.boardCamera(look, size: viewSize, framing: framing)
        return Transform(
            scale: [1, 1, 1],
            rotation: simd_quatf(angle: Float(at.turn), axis: [0, 1, 0]) * simd_quatf(angle: -Float(at.pitch), axis: [1, 0, 0]),
            translation: [Float(at.x), Float(at.y), Float(at.z)]
        )
    }

    /// Called for every step of a pan or zoom.
    func look(at value: BoardLook) {
        guard value != look else { return }
        let turned = value.turn != look.turn || value.lean != look.lean
        look = value
        restCamera()
        if turned { faceNumbers() }
        surround?.seen(from: value)
        surround?.show(!value.isRest)
        placeSurround()
        effects?.cameraMoved()
    }

    /// Follows the camera's small nudges too, so that table and board keep together.
    private func placeSurround() {
        surround?.stand(behindAllSeenFrom: camera.position(relativeTo: root))
    }

    /// The garden around the board, for when the camera leaves the seat. Built once the board stands still,
    /// in small steps; until it is there the board cannot be moved.
    func buildSurround(theme: BoardTheme) async -> Bool {
        guard surroundTheme != theme else { return surround != nil }
        surroundTheme = theme
        surround?.root.removeFromParent()
        surround = nil
        guard let made = await GardenSurround.make(theme: theme),
              surroundTheme == theme, !Task.isCancelled else { return false }
        root.addChild(made.root)
        surround = made
        made.seen(from: look)
        made.show(!look.isRest)
        placeSurround()
        surroundFrames = root.scene?.subscribe(to: SceneEvents.Update.self) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.look.isRest else { return }
                self.placeSurround()
            }
        }
        return true
    }

    /// The seat depends on the shape of the view.
    func fit(_ size: CGSize) {
        guard size.width > 0, size.height > 0, size != viewSize else { return }
        viewSize = size
        guard finishing == nil else { return }
        restCamera()
    }

    /// The review of a match looks at the same board from another seat: a cut, like the review itself.
    func frame(_ value: GardenSeat.Framing) {
        guard value != framing else { return }
        framing = value
        camera.camera.fieldOfViewInDegrees = Float(value.fieldOfViewDegrees)
        restCamera()
        faceNumbers()
    }

    private func faceNumbers() {
        guard let viewer = lastViewer else { return }
        for badge in badges.values {
            if case .shieldTurns = badge.mark { faceSeat(badge.entity, viewer: viewer) }
        }
    }

    private func restCamera() {
        shakeTask?.cancel()
        shakeTask = nil
        camera.stopAllAnimations()
        camera.transform = restingCamera
    }

    // MARK: - Sync & State Application

    func sync(_ snapshot: BoardSnapshot, hapticsEnabled: Bool) {
        effectWork(.board) { apply(snapshot, hapticsEnabled: hapticsEnabled) }
    }

    private func apply(_ snapshot: BoardSnapshot, hapticsEnabled: Bool) {
        self.hapticsEnabled = hapticsEnabled
        latestSnapshot = snapshot
        guard isReady else { return }
        if lastSnapshot == snapshot { return }
        let previousSnapshot = lastSnapshot
        lastSnapshot = snapshot
        // Another part of the loop, or a pause: the pieces are the effects' own, so the board keeps its hands off.
        if snapshot.loop != nil, previousSnapshot?.loop != nil, previousSnapshot?.matchID == snapshot.matchID {
            effects?.update(snapshot)
            return
        }
        effects?.update(snapshot)
        defer { effects?.director.settled(moving: isAnimating) }

        applyTheme(board: snapshot.boardTheme, piece: snapshot.pieceTheme)
        // Another match (a rematch, a review) starts from its own seat, without a turn.
        applyViewer(snapshot.viewer, animated: previousSnapshot?.matchID == snapshot.matchID)
        layoutCoordinates(viewer: snapshot.viewer, show: snapshot.showCoordinates)

        if snapshot.batch.sequence < lastSequence || (previousSnapshot.map { $0.matchID != snapshot.matchID } ?? false) {
            // Fresh match or rematch on a reused scene.
            reset()
            lastSnapshot = snapshot
            latestSnapshot = snapshot
            lastSequence = snapshot.batch.sequence
            reconcile(snapshot.drawn)
            applyOverlays(snapshot)
            rearmDealIn()
            return
        }

        if snapshot.setsPosition {
            lastSequence = snapshot.batch.sequence
            animationTask?.cancel()
            animationTask = nil
            animationGeneration &+= 1
            isAnimating = false
            for task in flashTasks.values { task.cancel() }
            flashTasks.removeAll()
            flashingSquares.removeAll()
            clearMotionState()
            stopAllSlides()
            reconcile(snapshot.drawn, glides: false, drops: false)
            applyOverlays(snapshot)
            return
        }

        if snapshot.batch.sequence != lastSequence {
            lastSequence = snapshot.batch.sequence
            if snapshot.batch.events.isEmpty {
                if !isAnimating {
                    reconcile(snapshot.drawn, glides: effects?.director.turnsPieces != true)
                }
                applyOverlays(snapshot)
            } else {
                animationTask?.cancel()
                if isAnimating, let prev = previousSnapshot {
                    reconcile(prev.drawn)
                }
                // Before the task starts: another sync must not reconcile (a new Pawn would pop in).
                isAnimating = true
                applyOverlays(snapshot)
                animationGeneration &+= 1
                let generation = animationGeneration
                let batch = snapshot.batch
                let shown = previousSnapshot?.preview?.move
                firstStepShown = shown != nil && shown == batch.events.first?.move
                finishing = snapshot.finish
                if let finish = snapshot.finish { dolly(to: finish.square) }
                animationTask = Task { [weak self] in
                    guard let self else { return }
                    await self.animate(batch, generation: generation)
                }
            }
            return
        }

        if !isAnimating {
            let previewChanged = previousSnapshot?.preview != snapshot.preview
            // A piece that a taken-back step had captured is simply there again.
            reconcile(snapshot.drawn, glides: previewChanged, drops: !previewChanged)
        }
        applyOverlays(snapshot)
    }

    private func applyTheme(board: BoardTheme, piece: PieceTheme) {
        let key = ThemeKey(board: board, piece: piece)
        guard lastThemeKey != key else { return }
        let boardChanged = lastThemeKey?.board != board
        let pieceChanged = lastThemeKey?.piece != piece
        lastThemeKey = key
        effects?.director.skip()
        effects?.willRepaint()
        defer { effects?.didRepaint() }

        if boardChanged {
            let style = BoardThemeStyle.forTheme(board)
            frameEntity?.model?.materials = [BoardTextures.frameMaterial(board)]
            let trimMat = Self.trimMaterial(style: style)
            for bar in trimBars {
                bar.model?.materials = [trimMat]
            }
            for index in 0..<squares.count {
                let sq = Square(index: index)
                let isLight = (sq.file + sq.rank) % 2 == 1
                let mat = BoardTextures.squareMaterial(board, isLight: isLight, index: index)
                squares[index].model?.materials = [mat]
            }
            let files = ["a", "b", "c", "d", "e", "f", "g", "h"]
            let ranks = ["1", "2", "3", "4", "5", "6", "7", "8"]
            for (i, label) in fileLabels.enumerated() {
                label.model?.materials = [Self.coordinateMaterial(label: files[i], ink: style.coordinateInk)]
            }
            for (i, label) in rankLabels.enumerated() {
                label.model?.materials = [Self.coordinateMaterial(label: ranks[i], ink: style.coordinateInk)]
            }
        }

        if pieceChanged {
            updatePieceMaterials(piece)
            for (id, entity) in pieces {
                if let meta = pieceMeta[id] {
                    let mat = meta.color == .white ? whitePieceMaterial : blackPieceMaterial
                    Self.applyMaterial(mat, to: entity)
                }
            }
            clearCaptured()
            if !isAnimating { placeCaptured() }
        }
    }

    private func updatePieceMaterials(_ theme: PieceTheme) {
        let mark = FlowTiming.now()
        defer { FlowTiming.add(.material, since: mark) }
        whitePieceMaterial = BoardTextures.pieceMaterial(theme, white: true)
        blackPieceMaterial = BoardTextures.pieceMaterial(theme, white: false)
    }

    private func applyViewer(_ viewer: PlayerColor, animated: Bool) {
        guard lastViewer != viewer else { return }
        lastViewer = viewer
        let angle: Float = viewer == .black ? .pi : 0
        let target = Transform(rotation: simd_quatf(angle: angle, axis: [0, 1, 0]))
        if animated {
            boardRoot.move(to: target, relativeTo: root, duration: Anim.viewerFlipDuration, timingFunction: .easeInOut)
        } else {
            boardRoot.transform = target
        }
    }

    private func layoutCoordinates(viewer: PlayerColor, show: Bool) {
        coordRoot.isEnabled = show
        guard show else { return }
        for i in 0..<8 {
            let fileSlot = viewer == .white ? i : (7 - i)
            let x = (Float(fileSlot) - 3.5) * Layout.squareSize
            fileLabels[i].position = [x, Layout.coordY, Layout.coordOffset]

            let rankSlot = viewer == .white ? i : (7 - i)
            let z = (3.5 - Float(rankSlot)) * Layout.squareSize
            rankLabels[i].position = [-Layout.coordOffset, Layout.coordY, z]
        }
    }

    // MARK: - Piece Reconciliation

    /// `glides`: pieces that changed squares without a move (a swap, a preview) slide there.
    /// `drops`: a new piece falls in from above.
    func reconcile(_ drawn: [SquareView], glides: Bool = false, drops: Bool = true) {
        var liveIDs = Set<PieceID>()
        // A piece added to a board that already has pieces (Reinforcements) drops in.
        let hadPieces = !pieces.isEmpty

        for sqView in drawn {
            let index = sqView.square.index
            let isVoid = sqView.tile.kind == .void
            if index < squares.count {
                squares[index].isEnabled = !isVoid
                voidCaps[index].isEnabled = isVoid
            }
            if index < contactShadows.count {
                if !isVoid, let piece = sqView.piece {
                    let shadowScale: Float = piece.kind == .pawn ? 0.86 : 1.0
                    contactShadows[index].scale = [shadowScale, 1, shadowScale]
                    contactShadows[index].isEnabled = true
                } else {
                    contactShadows[index].isEnabled = false
                }
            }

            guard let piece = sqView.piece else { continue }
            liveIDs.insert(piece.id)
            let targetPos = Self.squarePosition(sqView.square)
            let expectedMeta = PieceMeta(kind: piece.kind, color: piece.color)

            if let existing = pieces[piece.id], pieceMeta[piece.id] == expectedMeta {
                let changedSquare = existing.name != "pc-\(index)"
                existing.name = "pc-\(index)"
                let onItsWay = !changedSquare && (slides[piece.id]?.ends ?? .distantPast) > Date()
                if existing !== fallenKing, !onItsWay, !isLanding(existing, at: targetPos) {
                    // A stopped slide still writes one more frame, so a new slide has to follow it.
                    let wasSliding = (slides[piece.id]?.ends ?? .distantPast) > Date()
                    stopSlide(of: piece.id, existing)
                    existing.scale = [1, 1, 1]
                    if glides || wasSliding, changedSquare, dealAllowed {
                        slide(existing, id: piece.id, to: targetPos)
                    } else {
                        existing.position = targetPos
                    }
                }
                if piece.kind == .knight, let model = existing.children.first {
                    let facing = Self.knightOrientation(for: piece.color, at: sqView.square)
                    model.orientation = facing
                    // Set down after its selection, it must not turn back to the old square's angle.
                    if lifted?.0 === model { lifted?.1.rotation = facing }
                }
            } else {
                let isArrival = hadPieces && pieces[piece.id] == nil
                pieces[piece.id]?.removeFromParent()
                let spawned = spawnPiece(piece, at: sqView.square)
                if isArrival, drops, dealAllowed { if effects?.director.claims(piece.id) != true { drop(spawned) } }
                pieces[piece.id] = spawned
                pieceMeta[piece.id] = expectedMeta
            }
        }

        let staleIDs = pieces.keys.filter { !liveIDs.contains($0) }
        for id in staleIDs {
            pieces[id]?.removeFromParent()
            pieces.removeValue(forKey: id)
            pieceMeta.removeValue(forKey: id)
            slides.removeValue(forKey: id)
        }
        if !isAnimating { placeCaptured() }
        effects?.didRepaint()
    }

    /// The pieces each player has taken stand along that player's edge of the table. A new one joins once
    /// the move that took it is over.
    private func placeCaptured() {
        guard isBuilt, templatesLoaded, let snapshot = latestSnapshot, snapshot.loop == nil else { return }
        for color in PlayerColor.allCases {
            let player = snapshot.projection.players[color.rawValue]
            let kinds = Array(player.captured.prefix(CapturedRow.room))
            let leavesMiddle = player.pills.contains { $0.id == SixfoldEffects.id }
            let places = CapturedRow.places(kinds.count, leavesMiddle: leavesMiddle)
            var row = captured[color] ?? []
            // Up to the first difference the row stays as it is.
            let kept = zip(row, kinds).prefix { $0.kind == $1 }.count
            for piece in row[kept...] { piece.entity.removeFromParent() }
            row.removeSubrange(kept...)
            let near: Float = color == .white ? 1 : -1
            for index in kinds.indices {
                let position = SIMD3<Float>(near * Float(places[index]), Float(CapturedRow.height), near * Float(CapturedRow.distance))
                if index < kept {
                    row[index].entity.position = position
                    continue
                }
                let entity = capturedPiece(kinds[index], of: color.opponent)
                boardRoot.addChild(entity)
                let stands = Transform(scale: [1, 1, 1], rotation: simd_quatf(angle: 0, axis: [0, 1, 0]), translation: position)
                entity.transform = stands
                if isReady, dealAllowed, !snapshot.setsPosition {
                    entity.scale = [0.01, 0.01, 0.01]
                    entity.move(to: stands, relativeTo: boardRoot, duration: 0.24, timingFunction: .easeOut)
                }
                row.append((kinds[index], entity))
            }
            captured[color] = row
        }
    }

    private func capturedPiece(_ kind: PieceKind, of color: PlayerColor) -> Entity {
        // Any square does: only a knight looks at it, to face the middle.
        let piece = makePiece(kind, color, at: .named(color == .white ? "e1" : "e8"))
        let size = Float(CapturedRow.scale)
        for child in piece.children { child.scale *= size }
        let shade = ModelEntity(mesh: Self.capturedShadowMesh, materials: [Self.contactShadowMaterial()])
        shade.position.y = 0.002
        piece.addChild(shade)
        return piece
    }

    private static let capturedShadowMesh = MeshResource.generatePlane(
        width: Layout.contactShadowDiameter * Float(CapturedRow.scale), depth: Layout.contactShadowDiameter * Float(CapturedRow.scale))

    private func clearCaptured() {
        for piece in captured.values.joined() { piece.entity.removeFromParent() }
        captured.removeAll()
    }

    private func slide(_ entity: Entity, id: PieceID, to target: SIMD3<Float>) {
        let motion = entity.move(to: Transform(translation: target), relativeTo: boardRoot,
                                 duration: Anim.slideDuration, timingFunction: .easeInOut)
        slides[id] = (motion, Date(timeIntervalSinceNow: Anim.slideDuration + 0.03))
    }

    /// A running slide would overwrite every position set while it lasts.
    private func stopSlide(of id: PieceID, _ entity: Entity) {
        guard let slide = slides.removeValue(forKey: id) else { return }
        let now = entity.transform
        slide.motion.stop()
        entity.transform = now
    }

    /// Ends every slide and piece motion before `reconcile` sets a jumped position.
    private func stopAllSlides() {
        landings.removeAll()
        for (id, entity) in pieces {
            stopSlide(of: id, entity)
            entity.stopAllAnimations()
            entity.scale = [1, 1, 1]
            entity.orientation = simd_quatf(angle: 0, axis: [0, 1, 0])
            if let model = entity.children.first {
                model.stopAllAnimations()
                model.position = .zero
                if let meta = pieceMeta[id] {
                    model.scale = Layout.pieceScale(for: meta.kind)
                }
            }
        }
        slides.removeAll()
    }

    /// A move starts from where the pieces stand, so the last preview or swap lands first.
    private func finishSlides() async {
        guard let end = slides.values.map(\.ends).max() else { return }
        let left = end.timeIntervalSinceNow
        if left > 0 { try? await Task.sleep(for: .seconds(left)) }
        if !Task.isCancelled { slides.removeAll() }
    }

    /// "ok", or the squares whose piece is missing, elsewhere, tilted or out of scale.
    func misplaced() -> String {
        guard isReady, let latestSnapshot else { return "loading" }
        guard !isAnimating else { return "moving" }
        var wrong: [String] = []
        for view in latestSnapshot.drawn {
            guard let piece = view.piece else { continue }
            guard let entity = pieces[piece.id], pieceMeta[piece.id] == PieceMeta(kind: piece.kind, color: piece.color),
                  entity.parent === boardRoot, entity.isEnabled,
                  simd_distance(entity.position, Self.squarePosition(view.square)) < 0.001,
                  simd_distance(entity.scale, [1, 1, 1]) < 0.01, abs(entity.orientation.angle) < 0.01
            else {
                let entity = pieces[piece.id]
                let off = entity.map { simd_distance($0.position, Self.squarePosition(view.square)) } ?? -1
                wrong.append("\(view.square.name)(off \(off), scale \(entity?.scale.y ?? 0), turn \(entity?.orientation.angle ?? 0))")
                continue
            }
        }
        if pieces.count != latestSnapshot.drawn.filter({ $0.piece != nil }).count { wrong.append("extra") }
        return wrong.isEmpty ? "ok" : wrong.joined(separator: " ")
    }

    private func spawnPiece(_ piece: Piece, at square: Square) -> Entity {
        let container = makePiece(piece.kind, piece.color, at: square)
        container.name = "pc-\(square.index)"
        container.position = Self.squarePosition(square)

        // Hit testing lives strictly on the coplanar square tiles (y = 0) so tall 3D pieces
        // never occlude taps aimed at squares behind them in the angled 3D view.
        boardRoot.addChild(container)
        return container
    }

    /// The shape of a piece facing as it does on this square, not yet on the board.
    private func makePiece(_ kind: PieceKind, _ color: PlayerColor, at square: Square) -> Entity {
        let container = Entity()
        let template = templates[kind] ?? Self.makeFallbackTemplate(for: kind)
        let model = FlowTiming.measure(.clone) { template.clone(recursive: true) }
        model.scale = Layout.pieceScale(for: kind)
        // Knight USDZ snout points +Z. Aim each knight symmetrically inward toward the center line
        // ahead of its rank so paired knights converge on the same spot with a clear 3/4 profile.
        if kind == .knight {
            model.orientation = Self.knightOrientation(for: color, at: square)
        }
        let mat = color == .white ? whitePieceMaterial : blackPieceMaterial
        FlowTiming.measure(.tint) { Self.applyMaterial(mat, to: model) }
        container.addChild(model)
        return container
    }

    // MARK: - Overlays & Halos

    func applyOverlays(_ snapshot: BoardSnapshot) {
        defer { if effects != nil { hideDrawnHalos(snapshot) } }
        var hintsByTo: [Square: [MoveHint]] = [:]
        if snapshot.showLegalMoves {
            for hint in snapshot.hints {
                hintsByTo[hint.to, default: []].append(hint)
            }
        }


        for sqView in snapshot.drawn {
            let idx = sqView.square.index
            guard idx < overlays.count else { continue }

            let isVoid = sqView.tile.kind == .void
            // A square that falls with this move stays until the move is done; its clip opens it.
            let falls = isVoid && isAnimating && effects != nil && squares[idx].isEnabled
            squares[idx].isEnabled = !isVoid || falls
            voidCaps[idx].isEnabled = isVoid && !falls

            let hasHalo = sqView.hasRing
            halos[idx].isEnabled = hasHalo && !isVoid

            if isVoid {
                overlays[idx].isEnabled = false
                captureRings[idx].isEnabled = false
                moveDots[idx].isEnabled = false
                continue
            }

            if sqView.overlays.contains(.shieldBlocked) && !flashingSquares.contains(idx) {
                flashShield(at: idx)
            }

            if flashingSquares.contains(idx) {
                overlays[idx].model?.materials = [overlayMaterials.shieldFlash]
                overlays[idx].isEnabled = true
                captureRings[idx].isEnabled = false
                moveDots[idx].isEnabled = false
                continue
            }

            let squareHints = hintsByTo[sqView.square]
            let isLegalCapture = squareHints?.contains(where: \.isCapture) == true
            let isLegalMove = squareHints != nil && !isLegalCapture
            let isAugmentMove = squareHints?.contains(where: { $0.origin.augmentID != nil }) == true
            let isLastMove = sqView.overlays.contains(.lastMoveFrom) || sqView.overlays.contains(.lastMoveTo)

            overlays[idx].isEnabled = false
            captureRings[idx].isEnabled = false
            moveDots[idx].isEnabled = false

            // Strict priority order: highest wins.
            // Where effects are drawn, the briar marks a King in check.
            if effects == nil, sqView.overlays.contains(.kingCapturable) {
                overlays[idx].model?.materials = [overlayMaterials.kingCapturable]
                overlays[idx].isEnabled = true
            } else if snapshot.selected == sqView.square || snapshot.stagedOrigin == sqView.square {
                overlays[idx].model?.materials = [overlayMaterials.selected]
                overlays[idx].isEnabled = true
            } else if snapshot.pendingTo == sqView.square || snapshot.stagedLanding == sqView.square {
                overlays[idx].model?.materials = [overlayMaterials.pendingTo]
                overlays[idx].isEnabled = true
            } else if isLegalCapture {
                captureRings[idx].isEnabled = true
            } else if isLegalMove {
                showMoveDot(at: idx, augment: isAugmentMove, occupied: sqView.piece != nil)
            } else if isLastMove {
                overlays[idx].model?.materials = [overlayMaterials.lastMove]
                overlays[idx].isEnabled = true
            } else if sqView.tile.kind == .sanctuary {
                overlays[idx].model?.materials = [overlayMaterials.sanctuary]
                overlays[idx].isEnabled = true
            } else if sqView.tile.kind == .ghost, effects == nil {
                overlays[idx].model?.materials = [overlayMaterials.ghost]
                overlays[idx].isEnabled = true
            }
            // The second Pawn may enter the square the first one is leaving: mark and dot together.
            if isLegalMove, snapshot.stagedStep?.from == sqView.square {
                showMoveDot(at: idx, augment: isAugmentMove, occupied: true)
            }
        }

        updateCardMarks(snapshot)
        updateSelectionMotion(snapshot)
    }

    // MARK: - Card Marks

    private struct PlacedMark: Hashable {
        let mark: CardMark
        let square: Int
    }

    /// Hangs on the piece, so it goes wherever the piece goes.
    private struct PieceBadgeMark {
        let mark: CardMark
        let entity: ModelEntity
        var height: Float
        let onLeft: Bool
    }

    /// Built only while a card needs them, and taken away with the state they show.
    private func updateCardMarks(_ snapshot: BoardSnapshot) {
        var wanted = Set<PlacedMark>()
        for view in snapshot.drawn where view.tile.kind != .void {
            let index = view.square.index
            // The lit cracks of the effects say the same.
            if view.isCracked, effects == nil { wanted.insert(PlacedMark(mark: .crack, square: index)) }
        }
        for square in snapshot.swapMarks {
            wanted.insert(PlacedMark(mark: .swap(partner: snapshot.swapChosen), square: square.index))
        }
        for (key, entity) in cardMarks where !wanted.contains(key) {
            entity.removeFromParent()
            cardMarks[key] = nil
        }
        for key in wanted where cardMarks[key] == nil {
            let entity = cardMarkEntity(key)
            boardRoot.addChild(entity)
            cardMarks[key] = entity
        }
        updateBadges(snapshot)
    }

    /// While a move plays the badges stay as they were; they change once it has landed.
    private func updateBadges(_ snapshot: BoardSnapshot) {
        guard !isAnimating else { return }
        var shown = Set<PieceID>()
        for view in snapshot.drawn {
            guard let piece = view.piece, let mark = view.cardBadge, let holder = pieces[piece.id] else { continue }
            // The effects set a crown on the Pawn itself.
            if mark == .crown, effects != nil { continue }
            shown.insert(piece.id)
            let lift = snapshot.selected == view.square && dealAllowed ? Anim.selectLift : 0
            let counts = if case .shieldTurns = mark { true } else { false }
            let height = (counts ? Layout.countY : Layout.badgeY(above: piece.kind)) + lift
            // Pieces lean outward in the picture; a badge on the outer side stays off the piece.
            let onLeft = (view.square.file < 4) == (snapshot.viewer == .white)
            if let badge = badges[piece.id], badge.mark == mark, badge.onLeft == onLeft, badge.entity.parent === holder {
                if counts { faceSeat(badge.entity, viewer: snapshot.viewer) }
                guard badge.height != height else { continue }
                badges[piece.id]?.height = height
                var raised = badge.entity.transform
                raised.translation = [0, height, 0]
                badge.entity.move(to: raised, relativeTo: holder,
                                  duration: 0.14, timingFunction: .easeInOut)
                continue
            }
            badges[piece.id]?.entity.removeFromParent()
            let mesh = counts ? (onLeft ? Self.leftCountMesh : Self.rightCountMesh) : (onLeft ? Self.leftBadgeMesh : Self.rightBadgeMesh)
            let entity = ModelEntity(mesh: mesh, materials: [cardMarkMaterial(mark)])
            entity.name = Self.badgeName
            entity.position = [0, height, 0]
            if !counts { entity.components.set(BillboardComponent()) }
            holder.addChild(entity)
            if counts { faceSeat(entity, viewer: snapshot.viewer) }
            badges[piece.id] = PieceBadgeMark(mark: mark, entity: entity, height: height, onLeft: onLeft)
        }
        for (id, badge) in badges where !shown.contains(id) {
            badge.entity.removeFromParent()
            badges[id] = nil
        }
    }

    /// Flat to the picture. A billboard turns to the camera's place instead and tilts the numbers near the edges.
    private func faceSeat(_ entity: Entity, viewer: PlayerColor) {
        let board = simd_quatf(angle: viewer == .black ? .pi : 0, axis: [0, 1, 0])
        entity.setOrientation(board.inverse * restingCamera.rotation, relativeTo: boardRoot)
    }

    private static let badgeName = "badge"

    private static let leftBadgeMesh = badgeMesh([-Layout.badgeOffset, 0, 0], size: Layout.badgeSize)
    private static let rightBadgeMesh = badgeMesh([Layout.badgeOffset, 0, 0], size: Layout.badgeSize)
    private static let leftCountMesh = badgeMesh(Layout.countOffset * [-1, 1, 1], size: Layout.countSize)
    private static let rightCountMesh = badgeMesh(Layout.countOffset, size: Layout.countSize)

    /// Off centre: turned to the camera about the piece's own axis, it always stands beside the piece.
    private static func badgeMesh(_ at: SIMD3<Float>, size: Float) -> MeshResource {
        let half = size / 2, x = at.x, y = at.y, z = at.z
        var plane = MeshDescriptor(name: badgeName)
        plane.positions = MeshBuffers.Positions([[x - half, y - half, z], [x + half, y - half, z], [x + half, y + half, z], [x - half, y + half, z]])
        plane.normals = MeshBuffers.Normals([SIMD3<Float>](repeating: [0, 0, 1], count: 4))
        plane.textureCoordinates = MeshBuffers.TextureCoordinates([[0, 0], [1, 0], [1, 1], [0, 1]])
        plane.primitives = .triangles([0, 1, 2, 0, 2, 3])
        return (try? MeshResource.generate(from: [plane])) ?? .generatePlane(width: size, height: size)
    }

    private func cardMarkEntity(_ key: PlacedMark) -> ModelEntity {
        let material = cardMarkMaterial(key.mark)
        var position = Self.squarePosition(Square(index: key.square))
        position.y = key.mark == .crack ? Layout.crackY : Layout.markerY
        let side = key.mark == .crack ? Layout.squareSize : Layout.overlaySize
        let entity = ModelEntity(mesh: .generatePlane(width: side, depth: side), materials: [material])
        entity.position = position
        return entity
    }

    private func cardMarkMaterial(_ mark: CardMark) -> UnlitMaterial {
        if let made = markMaterials[mark] { return made }
        let renderer = ImageRenderer(content: CardMarkView(mark: mark, side: 128))
        renderer.scale = 1
        var material = Self.unlitMaterial(color: .white, opacity: 1)
        if let image = renderer.cgImage, let texture = try? TextureResource(image: image, options: .init(semantic: .color)) {
            material.color = .init(tint: .white, texture: .init(texture))
        } else {
            material.color = .init(tint: .clear)
        }
        markMaterials[mark] = material
        return material
    }

    private func flashShield(at index: Int) {
        guard effects == nil else { return }
        guard index < overlays.count else { return }
        flashTasks[index]?.cancel()
        flashingSquares.insert(index)
        overlays[index].model?.materials = [overlayMaterials.shieldFlash]
        overlays[index].isEnabled = true
        captureRings[index].isEnabled = false
        moveDots[index].isEnabled = false

        flashTasks[index] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Anim.shieldFlashDuration * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.flashingSquares.remove(index)
            self.flashTasks.removeValue(forKey: index)
            if let latest = self.latestSnapshot {
                self.applyOverlays(latest)
            }
        }
    }

    // MARK: - Move Animation

    private func showMoveDot(at index: Int, augment: Bool, occupied: Bool) {
        if let dotMeshes {
            moveDots[index].model?.mesh = occupied ? dotMeshes.wide : dotMeshes.small
        }
        moveDots[index].model?.materials = [augment ? overlayMaterials.augmentDot : overlayMaterials.moveDot]
        moveDots[index].isEnabled = true
    }

    func animate(_ batch: MoveAnimationBatch, generation: Int) async {
        isAnimating = true
        settleLifted()
        markerTask?.cancel()
        shownSelection = nil
        defer {
            if animationGeneration == generation {
                isAnimating = false
                if let latest = latestSnapshot {
                    reconcile(latest.drawn)
                    applyOverlays(latest)
                    effects?.director.settled(moving: false)
                }
            }
        }

        await finishSlides()
        for (index, event) in batch.events.enumerated() {
            if Task.isCancelled { break }
            if index == 0, firstStepShown {
                onLanded?(batch, index)
                effects?.director.landed(step: index)
                continue
            }
            guard let pieceEntity = pieces[event.pieceID] else {
                onLanded?(batch, index)
                effects?.director.landed(step: index)
                continue
            }
            hideContactShadow(at: event.move.from)
            if finishing == nil, let lands = effects?.director.carry(step: index) {
                // The clip carries a castling Rook along with the King.
                if let castling = castlingRook(event) { hideContactShadow(at: castling.from) }
                await carriedStep(event, entity: pieceEntity, index: index, batch: batch, lands: lands)
            } else if dealAllowed {
                await juicyStep(event, entity: pieceEntity, index: index, batch: batch)
            } else {
                await plainStep(event, entity: pieceEntity, index: index, batch: batch)
            }
        }
        // The sleeps above can end a frame before their animation, which would then overwrite the resting pose.
        if finishing == nil { try? await Task.sleep(for: .seconds(Anim.settleMargin)) }
        guard dealAllowed, !Task.isCancelled else { return }
        if let finish = finishing {
            // The king was not taken (mate): it falls where it stands.
            if fallenKing == nil, let king = pieces[finish.king.id] { topple(king, finish, after: (latestSnapshot?.fallDelay ?? 0) - Anim.squashDuration) }
        } else if batch.givesCheck {
            nudgeCamera()
        }
    }

    /// A step whose piece an effect clip carries: the board only waits for the landing and does the rest.
    private func carriedStep(_ event: StepEvent, entity pieceEntity: Entity, index: Int, batch: MoveAnimationBatch, lands: Float) async {
        let start = SIMD3<Float>(pieceEntity.position.x, 0, pieceEntity.position.z), turns = effects?.director.promotes
        try? await Task.sleep(nanoseconds: UInt64(Double(lands) * 1_000_000_000))
        if Task.isCancelled { return }
        onLanded?(batch, index)
        effects?.director.landed(step: index)
        if !event.shieldAbsorbed, let id = event.captured?.id, let victim = pieces.removeValue(forKey: id) {
            pieceMeta.removeValue(forKey: id)
            knockBack(victim, awayFrom: start)
            shakeCamera()
        }
        try? await Task.sleep(nanoseconds: UInt64(Anim.squashDuration * 1_000_000_000))
        guard !Task.isCancelled, let kind = event.move.promotion else { return }
        if let turns {
            // The clip shows the change: the new piece only has to be there in time.
            try? await Task.sleep(nanoseconds: UInt64(Double(max(0, turns - lands - Float(Anim.squashDuration))) * 1_000_000_000))
            if !Task.isCancelled { promote(event, to: kind) }
            return
        }
        await spinPromotion(pieceEntity, at: Self.squarePosition(event.landedOn), square: event.landedOn)
    }

    private func promote(_ event: StepEvent, to kind: PieceKind) {
        effects?.willRepaint()
        pieces[event.pieceID]?.removeFromParent()
        pieces[event.pieceID] = spawnPiece(Piece(kind, event.mover, id: event.pieceID), at: event.landedOn)
        pieceMeta[event.pieceID] = PieceMeta(kind: kind, color: event.mover)
        effects?.didRepaint()
    }

    /// Reduce Motion: the original lift → slide → settle, victim shrinks in place.
    private func plainStep(_ event: StepEvent, entity pieceEntity: Entity, index: Int, batch: MoveAnimationBatch) async {
        let start = pieceEntity.position
        let lift = SIMD3<Float>(start.x, Anim.liftHeight, start.z)
        let end = Self.squarePosition(event.landedOn)
        let hover = SIMD3<Float>(end.x, Anim.liftHeight, end.z)

        pieceEntity.move(to: Transform(translation: lift), relativeTo: boardRoot,
                         duration: Anim.liftDuration, timingFunction: .easeOut)
        try? await Task.sleep(nanoseconds: UInt64(Anim.liftDuration * 1_000_000_000))
        if Task.isCancelled { return }

        let victimID = event.shieldAbsorbed ? nil : event.captured?.id
        if let victimID, let victim = pieces[victimID] {
            victim.move(to: Transform(scale: SIMD3<Float>(repeating: 0.01), translation: victim.position),
                        relativeTo: boardRoot, duration: Anim.captureDuration, timingFunction: .easeIn)
        }
        if event.shieldAbsorbed {
            flashShield(at: event.move.to.index)
        }
        pieceEntity.move(to: Transform(translation: hover), relativeTo: boardRoot,
                         duration: Anim.slideDuration, timingFunction: .easeInOut)
        try? await Task.sleep(nanoseconds: UInt64(Anim.slideDuration * 1_000_000_000))
        if Task.isCancelled { return }

        if let victimID, let victim = pieces.removeValue(forKey: victimID) {
            victim.removeFromParent()
            pieceMeta.removeValue(forKey: victimID)
        }
        pieceEntity.move(to: Transform(translation: end), relativeTo: boardRoot,
                         duration: Anim.settleDuration, timingFunction: .easeIn)
        try? await Task.sleep(nanoseconds: UInt64(Anim.settleDuration * 1_000_000_000))
        if Task.isCancelled { return }
        onLanded?(batch, index)
        effects?.director.landed(step: index)
    }

    /// Phase 7c: arc (knights hop high, sliders skim low and fast), land with squash + dust,
    /// knock the victim away and shake the camera, hop the castling rook, spin a promotion.
    private func juicyStep(_ event: StepEvent, entity pieceEntity: Entity, index: Int, batch: MoveAnimationBatch) async {
        let start = SIMD3<Float>(pieceEntity.position.x, 0, pieceEntity.position.z)
        let end = Self.squarePosition(event.landedOn)
        let kind = event.pieceKind
        let distance = max(abs(event.landedOn.file - event.move.from.file), abs(event.landedOn.rank - event.move.from.rank))
        let flight = Self.flight(kind: kind, squares: distance)

        let pace = finishing == nil ? 1 : FinishSequence.slowMotion
        if let jump = flankJump(event, from: start, to: end) {
            await fly(jump, pieceEntity, pace: pace)
        } else {
            await arc(pieceEntity, from: start, to: end, apex: flight.apex, duration: flight.duration * pace,
                      tilt: kind == .knight ? Anim.knightTilt : 0)
        }
        if Task.isCancelled { return }

        // Impact.
        onLanded?(batch, index)
        effects?.director.landed(step: index)
        let victimID = event.shieldAbsorbed ? nil : event.captured?.id
        if let victimID, let victim = pieces.removeValue(forKey: victimID) {
            pieceMeta.removeValue(forKey: victimID)
            if let finish = finishing, finish.king.id == victimID {
                topple(victim, finish)
            } else {
                knockBack(victim, awayFrom: start)
                shakeCamera()
            }
        }
        if event.shieldAbsorbed {
            flashShield(at: event.move.to.index)
        }
        dust(at: end)
        pieceEntity.move(to: Transform(scale: Anim.squashScale, translation: end), relativeTo: boardRoot,
                         duration: Anim.squashDuration * 0.45, timingFunction: .easeOut)
        try? await Task.sleep(nanoseconds: UInt64(Anim.squashDuration * 0.45 * 1_000_000_000))
        let rise = pieceEntity.move(to: Transform(translation: end), relativeTo: boardRoot,
                                    duration: Anim.squashDuration * 0.55, timingFunction: .easeOut)
        noteLanding(of: pieceEntity, rise, at: end)
        try? await Task.sleep(nanoseconds: UInt64(Anim.squashDuration * 0.55 * 1_000_000_000))
        if Task.isCancelled { return }

        switch event.move.flag {
        case .castleKingside, .castleQueenside, .quickCastle:
            await hopCastlingRook(event)
        default:
            break
        }
        if event.move.promotion != nil {
            await spinPromotion(pieceEntity, at: end, square: event.landedOn)
        }
    }

    /// Flank Guard: the way over the friend, for a step that no effect clip carries (the last move of a match).
    private func flankJump(_ event: StepEvent, from start: SIMD3<Float>, to end: SIMD3<Float>) -> FlankJump? {
        guard event.move.origin.augmentID == FlankGuard.id else { return nil }
        let standing = pieces.compactMap { id, entity -> EffectPiece? in
            guard id != event.pieceID, let meta = pieceMeta[id] else { return nil }
            return EffectPiece(id: id, kind: meta.kind, color: meta.color, x: entity.position.x, z: entity.position.z)
        }
        return FlankJump(from: [start.x, start.z], to: [end.x, end.z], owner: event.mover, pieces: standing)
    }

    /// Moves the Rook along the jump in straight pieces, while the friend under it ducks.
    private func fly(_ jump: FlankJump, _ rook: Entity, pace: Double) async {
        let friend = jump.friend.flatMap { pieces[$0] }
        let segment = Double(FlankJump.lands) * pace / Double(FlankJump.steps)
        for step in 1...FlankJump.steps {
            let t = FlankJump.lands * Float(step) / Float(FlankJump.steps), now = jump.rook(t)
            let rotation = simd_quatf(angle: now.tilt.x, axis: [1, 0, 0]) * simd_quatf(angle: now.tilt.y, axis: [0, 0, 1])
            rook.move(to: Transform(scale: [1, 1, 1], rotation: rotation, translation: now.at), relativeTo: boardRoot,
                      duration: segment, timingFunction: .linear)
            if let friend { duck(friend, jump.duck(t), segment) }
            try? await Task.sleep(nanoseconds: UInt64(segment * 1_000_000_000))
            if Task.isCancelled { return }
        }
        if let friend { duck(friend, 0, segment) }
    }

    private func duck(_ friend: Entity, _ amount: Float, _ seconds: TimeInterval) {
        var pose = friend.transform
        let wide = FlankJump.wide(amount)
        pose.scale = [wide, wide * FlankJump.low(amount), wide]
        friend.move(to: pose, relativeTo: boardRoot, duration: seconds, timingFunction: .linear)
    }

    /// Apex height and travel time for one step.
    private static func flight(kind: PieceKind, squares: Int) -> (apex: Float, duration: TimeInterval) {
        switch kind {
        case .knight:
            return (Anim.knightApex, Anim.hopDuration + 0.02)
        case .rook, .bishop, .queen:
            let duration = min(Anim.slideMax, Anim.slideBase + Anim.slidePerSquare * Double(max(squares, 1)))
            return (Anim.slideApex, duration)
        case .pawn, .king:
            return (Anim.arcApex, Anim.hopDuration)
        }
    }

    /// Travels along a parabola sampled as four `move(to:)` segments (ease out, linear, linear, ease in).
    private func arc(_ entity: Entity, from start: SIMD3<Float>, to end: SIMD3<Float>, apex: Float,
                     duration: TimeInterval, tilt: Float) async {
        let segments = 4
        let travel = end - start
        let flat = SIMD3<Float>(travel.x, 0, travel.z)
        let length = simd_length(flat)
        let axis: SIMD3<Float> = length > 0.0001 ? simd_normalize(SIMD3<Float>(flat.z, 0, -flat.x)) : [1, 0, 0]
        let segment = duration / Double(segments)
        for k in 1...segments {
            let t = Float(k) / Float(segments)
            var p = start + travel * t
            p.y = apex * 4 * t * (1 - t)
            // Lean into the hop, level out for the landing.
            let lean: Float = k == segments ? 0 : tilt * sin(.pi * t)
            let rotation = simd_quatf(angle: lean, axis: axis)
            let timing: AnimationTimingFunction = k == 1 ? .easeOut : (k == segments ? .easeIn : .linear)
            entity.move(to: Transform(scale: [1, 1, 1], rotation: rotation, translation: p), relativeTo: boardRoot,
                        duration: segment, timingFunction: timing)
            try? await Task.sleep(nanoseconds: UInt64(segment * 1_000_000_000))
            if Task.isCancelled { return }
        }
    }

    /// The victim is punched away from the attacker, tips over, sinks and shrinks, then is removed.
    private func knockBack(_ victim: Entity, awayFrom attacker: SIMD3<Float>) {
        var direction = victim.position - attacker
        direction.y = 0
        direction = simd_length(direction) > 0.0001 ? simd_normalize(direction) : [0, 0, 1]
        let axis = simd_normalize(SIMD3<Float>(direction.z, 0, -direction.x))
        var target = victim.position + direction * Anim.knockDistance
        target.y = -0.06
        victim.move(to: Transform(scale: SIMD3<Float>(repeating: 0.01),
                                  rotation: simd_quatf(angle: Anim.knockTip, axis: axis),
                                  translation: target),
                    relativeTo: boardRoot, duration: Anim.knockDuration, timingFunction: .easeOut)
        dyingEntities.append(victim)
        Task { [weak self, weak victim] in
            try? await Task.sleep(nanoseconds: UInt64((Anim.knockDuration + 0.03) * 1_000_000_000))
            guard let self, let victim else { return }
            victim.removeFromParent()
            self.dyingEntities.removeAll { $0 === victim }
        }
    }

    /// Camera micro-shake (±3 mm, three steps over 0.12 s). Shaking the camera, not `boardRoot`,
    /// keeps a pass-and-play viewer flip that runs at the same time intact.
    private func shakeCamera() {
        guard finishing == nil else { return }
        let base = restingCamera
        let a = Anim.shakeAmplitude / Float(look.zoom)
        let offsets: [SIMD3<Float>] = [[a, -a * 0.5, 0], [-a, a * 0.5, 0], [0, 0, 0]]
        shakeTask?.cancel()
        shakeTask = Task { [weak self] in
            for offset in offsets {
                guard let self, !Task.isCancelled else { return }
                var t = base
                t.translation += offset
                self.camera.move(to: t, relativeTo: self.cameraAnchor, duration: 0.04, timingFunction: .easeInOut)
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
        }
    }

    /// The resting camera moved `fraction` of the way towards a square; the square keeps its place on screen.
    private func approach(_ square: Square, by fraction: Float) -> Transform {
        var transform = restingCamera
        var target = Self.squarePosition(square)
        if lastViewer == .black { target = [-target.x, target.y, -target.z] }
        transform.translation += (target - transform.translation) * fraction
        return transform
    }

    /// Check: lean towards the threatened king and back.
    private func nudgeCamera() {
        let threatened = latestSnapshot?.projection.squares.first { $0.overlays.contains(.kingCapturable) }
        guard let square = threatened?.square else { return }
        let near = approach(square, by: Anim.nudgeFraction)
        shakeTask?.cancel()
        shakeTask = Task { [weak self] in
            guard let self else { return }
            self.camera.move(to: near, relativeTo: self.cameraAnchor, duration: Anim.nudgeDuration, timingFunction: .easeInOut)
            try? await Task.sleep(for: .seconds(Anim.nudgeDuration))
            guard !Task.isCancelled else { return }
            self.camera.move(to: self.restingCamera, relativeTo: self.cameraAnchor,
                             duration: Anim.nudgeDuration, timingFunction: .easeInOut)
        }
    }

    /// Checkmate: close in on the losing king while the final move plays.
    private func dolly(to square: Square) {
        // Panned or zoomed, the camera goes home instead; the drawn table does the same (`TableCloseUp`).
        guard dealAllowed, look.isRest else { return }
        let near = approach(square, by: Float(FinishSequence.dollyFraction))
        shakeTask?.cancel()
        shakeTask = nil
        camera.move(to: near, relativeTo: cameraAnchor, duration: FinishSequence.dollyDuration, timingFunction: .easeInOut)
    }

    /// The king tips over its base, rebounds once and stays down until the next match.
    private func topple(_ king: Entity, _ fall: KingFall, after delay: Double = 0) {
        // The briar follows him from the first moment of the fall.
        fallenKing = king
        let base = Self.squarePosition(fall.square)
        let direction = simd_normalize(SIMD3<Float>(Float(fall.fileStep), 0, -Float(fall.rankStep)))
        let axis = SIMD3<Float>(direction.z, 0, -direction.x)
        toppleTask?.cancel()
        toppleTask = Task { [weak self, weak king] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            for (index, frame) in KingFall.keyframes.enumerated() {
                guard let self, let king, !Task.isCancelled else { return }
                let angle = Float(frame.degrees) * .pi / 180
                var position = base + direction * Anim.toppleSlide
                position.y = Anim.toppleRadius * sin(angle)
                let target = Transform(scale: [1, 1, 1], rotation: simd_quatf(angle: angle, axis: axis), translation: position)
                king.move(to: target, relativeTo: self.boardRoot, duration: frame.duration,
                          timingFunction: index == 1 ? .easeOut : .easeIn)
                try? await Task.sleep(for: .seconds(frame.duration))
            }
        }
    }

    private func clearFinish() {
        toppleTask?.cancel()
        toppleTask = nil
        if let king = fallenKing {
            king.stopAllAnimations()
            if pieces.values.contains(where: { $0 === king }) {
                king.orientation = simd_quatf(angle: 0, axis: [0, 1, 0])
            } else {
                king.removeFromParent()
            }
        }
        fallenKing = nil
        guard finishing != nil else { return }
        finishing = nil
        camera.stopAllAnimations()
        camera.transform = restingCamera
    }

    /// A soft ring that spreads from under the landing piece and fades.
    private func dust(at position: SIMD3<Float>) {
        guard !dustPool.isEmpty else { return }
        let ring = dustPool[nextDust]
        nextDust = (nextDust + 1) % dustPool.count
        ring.position = [position.x, Layout.contactShadowY + 0.0004, position.z]
        ring.scale = SIMD3<Float>(repeating: 0.6)
        ring.components.set(OpacityComponent(opacity: 0.7))
        ring.isEnabled = true
        ring.move(to: Transform(scale: SIMD3<Float>(repeating: 1.6), translation: ring.position),
                  relativeTo: boardRoot, duration: Anim.dustDuration, timingFunction: .easeOut)
        Task { [weak ring] in
            for step in 1...5 {
                try? await Task.sleep(nanoseconds: UInt64(Anim.dustDuration / 5 * 1_000_000_000))
                guard let ring else { return }
                ring.components.set(OpacityComponent(opacity: 0.7 * (1 - Float(step) / 5)))
            }
            ring?.isEnabled = false
        }
    }

    /// The rook hops over the king instead of snapping at the end of the batch.
    private func hopCastlingRook(_ event: StepEvent) async {
        guard let castling = castlingRook(event) else { return }
        let rook = castling.rook
        let end = Self.squarePosition(castling.to)
        hideContactShadow(at: castling.from)
        await arc(rook, from: Self.squarePosition(castling.from), to: end, apex: Anim.arcApex, duration: 0.24, tilt: 0)
        if Task.isCancelled { return }
        rook.name = "pc-\(castling.to.index)"
        dust(at: end)
    }

    /// The Rook that goes with a castling King, and its way. Nil for every other move.
    private func castlingRook(_ event: StepEvent) -> (rook: Entity, from: Square, to: Square)? {
        switch event.move.flag {
        case .castleKingside, .castleQueenside, .quickCastle: break
        default: return nil
        }
        let rank = event.move.from.rank
        // The King lands on the g-file (kingside) or c-file (queenside). A quick castle targets the
        // Rook's square, which can be any file.
        let kingside = event.landedOn.file == 6
        let from = event.move.flag == .quickCastle ? event.move.to : Square(index: rank * 8 + (kingside ? 7 : 0))
        let to = Square(index: rank * 8 + (kingside ? 5 : 3))
        guard let entry = pieces.first(where: { $0.value.name == "pc-\(from.index)" }),
              pieceMeta[entry.key]?.kind == .rook else { return nil }
        return (entry.value, from, to)
    }

    /// A piece leaving a square takes its shadow along; `reconcile` sets all shadows right again.
    private func hideContactShadow(at square: Square) {
        guard square.index < contactShadows.count else { return }
        contactShadows[square.index].isEnabled = false
    }

    /// The pawn spins up a little, the square flashes, and the end-of-batch reconcile swaps the model.
    private func spinPromotion(_ entity: Entity, at end: SIMD3<Float>, square: Square) async {
        let steps = 3
        for k in 1...steps {
            let angle = Float(k) * 2 * .pi / Float(steps)
            let rise: Float = k == steps ? 0 : 0.04
            entity.move(to: Transform(rotation: simd_quatf(angle: angle, axis: [0, 1, 0]),
                                      translation: [end.x, rise, end.z]),
                        relativeTo: boardRoot, duration: 0.1, timingFunction: .easeInOut)
            try? await Task.sleep(nanoseconds: 100_000_000)
            if Task.isCancelled { return }
        }
        flashShield(at: square.index)
    }

    // MARK: - Selection motion

    /// Lifts and bobs the selected piece, pops its move markers in, and shakes it on a rejected tap.
    private func updateSelectionMotion(_ snapshot: BoardSnapshot) {
        if snapshot.rejectSequence > lastRejectSequence {
            lastRejectSequence = snapshot.rejectSequence
            if let square = shownSelection { shake(at: square) }
        } else if snapshot.rejectSequence < lastRejectSequence {
            lastRejectSequence = snapshot.rejectSequence
        }
        guard snapshot.selected != shownSelection else { return }
        settleLifted()
        markerTask?.cancel()
        // A cancelled pop can leave markers shrunk; start every change from full size.
        for marker in moveDots where marker.scale.x != 1 { marker.scale = [1, 1, 1] }
        for marker in captureRings where marker.scale.x != 1 { marker.scale = [1, 1, 1] }
        shownSelection = snapshot.selected
        guard let square = snapshot.selected, dealAllowed, !isAnimating else { return }
        if let container = pieceEntity(at: square), let model = container.children.first {
            lift(model)
        }
        popMarkers(around: square)
    }

    private func pieceEntity(at square: Square) -> Entity? {
        pieces.values.first { $0.name == "pc-\(square.index)" }
    }

    private func lift(_ model: Entity) {
        let base = model.transform
        lifted = (model, base)
        bobTask?.cancel()
        bobTask = Task { [weak model] in
            var up = true
            var first = true
            while !Task.isCancelled {
                guard let model else { return }
                var t = base
                t.translation.y += Anim.selectLift + (first ? 0 : (up ? Anim.bobAmplitude : -Anim.bobAmplitude))
                let duration = first ? 0.14 : Anim.bobPeriod / 2
                model.move(to: t, relativeTo: model.parent, duration: duration, timingFunction: .easeInOut)
                first = false
                up.toggle()
                try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            }
        }
    }

    private func settleLifted() {
        bobTask?.cancel()
        bobTask = nil
        guard let current = lifted else { return }
        lifted = nil
        let (model, base) = current
        model.move(to: base, relativeTo: model.parent, duration: 0.1, timingFunction: .easeOut)
        settling = (model, base.translation.y, Date(timeIntervalSinceNow: 0.15))
    }

    /// How far a selected piece is held above its square right now.
    private func heldHeight(of piece: PieceID) -> Float {
        guard let model = pieces[piece]?.children.first else { return 0 }
        if let lifted, lifted.0 === model { return model.position.y - lifted.1.translation.y }
        if let settling, settling.model === model, settling.ends > Date() { return model.position.y - settling.base }
        return 0
    }

    /// Move dots and capture rings pop in (0 → 1.15 → 1), nearest first, 12 ms apart.
    private func popMarkers(around square: Square) {
        let shown = (0..<64).filter { idx in
            (idx < moveDots.count && moveDots[idx].isEnabled) || (idx < captureRings.count && captureRings[idx].isEnabled)
        }
        let ordered = shown.sorted { a, b in
            let sa = Square(index: a), sb = Square(index: b)
            let da = max(abs(sa.file - square.file), abs(sa.rank - square.rank))
            let db = max(abs(sb.file - square.file), abs(sb.rank - square.rank))
            return da == db ? a < b : da < db
        }
        markerTask?.cancel()
        var markers: [Entity] = []
        for idx in ordered {
            let marker: Entity = moveDots[idx].isEnabled ? moveDots[idx] : captureRings[idx]
            marker.scale = SIMD3<Float>(repeating: 0.01)
            markers.append(marker)
        }
        markerTask = Task { [weak self] in
            for (i, marker) in markers.enumerated() {
                guard let self, !Task.isCancelled else { break }
                let pos = marker.position
                marker.move(to: Transform(scale: SIMD3<Float>(repeating: 1.15), translation: pos),
                            relativeTo: self.boardRoot, duration: 0.09, timingFunction: .easeOut)
                Task { [weak self, weak marker] in
                    try? await Task.sleep(nanoseconds: 90_000_000)
                    guard let self, let marker else { return }
                    marker.move(to: Transform(scale: [1, 1, 1], translation: pos),
                                relativeTo: self.boardRoot, duration: 0.07, timingFunction: .easeInOut)
                }
                if i < markers.count - 1 { try? await Task.sleep(nanoseconds: 12_000_000) }
            }
        }
    }

    /// "Nope": the piece that was selected shakes ±8 mm, three cycles over 0.18 s.
    private func shake(at square: Square) {
        guard dealAllowed, !isAnimating, let container = pieceEntity(at: square) else { return }
        let base = Self.squarePosition(square)
        Task { [weak self, weak container] in
            for i in 0..<6 {
                guard let self, let container else { return }
                let dx: Float = i == 5 ? 0 : (i.isMultiple(of: 2) ? Anim.illegalShake : -Anim.illegalShake)
                container.move(to: Transform(translation: base + [dx, 0, 0]), relativeTo: self.boardRoot,
                               duration: 0.03, timingFunction: .easeInOut)
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
        }
    }

    private func clearMotionState() {
        bobTask?.cancel()
        bobTask = nil
        markerTask?.cancel()
        markerTask = nil
        shakeTask?.cancel()
        shakeTask = nil
        clearFinish()
        lifted = nil
        shownSelection = nil
        for entity in dyingEntities { entity.removeFromParent() }
        dyingEntities.removeAll()
        for ring in dustPool { ring.isEnabled = false }
        for marker in moveDots { marker.scale = [1, 1, 1] }
        for marker in captureRings { marker.scale = [1, 1, 1] }
    }

    // MARK: - Card Effects

    /// Once the board stands; nothing is built while effects are off.
    func startEffects(reduceMotion: Bool, veil: EffectVeilState?) {
        guard AppFeatures.showsBoardEffects, effects == nil else { return }
        guard isSettled else {
            // With the piece models in memory this comes before the board is built, or while it deals.
            wantedEffects = (reduceMotion, veil)
            return
        }
        wantedEffects = nil
        let board = EffectBoard(access: EffectBoardAccess(
            boardRoot: boardRoot, cameraAnchor: cameraAnchor, lights: effectLights, veil: veil,
            snapshot: { [unowned self] in self.latestSnapshot ?? self.lastSnapshot },
            pieces: { [unowned self] in self.pieces },
            tile: { [unowned self] square in self.squares.indices.contains(square.index) ? self.squares[square.index] : nil },
            contactShadow: { [unowned self] square in self.contactShadows.indices.contains(square.index) ? self.contactShadows[square.index] : nil },
            voidCap: { [unowned self] square in self.voidCaps.indices.contains(square.index) ? self.voidCaps[square.index] : nil },
            raise: { [unowned self] square, y in
                guard self.squares.indices.contains(square.index), self.contactShadows.indices.contains(square.index) else { return }
                self.squares[square.index].position.y = y - Layout.tileHeight * 0.5
                self.contactShadows[square.index].position.y = y + Layout.contactShadowY
            },
            camera: { [unowned self] in self.restingCamera },
            shadeGarden: { [unowned self] in self.surround?.shade($0) },
            material: { [unowned self] color in color == .white ? self.whitePieceMaterial : self.blackPieceMaterial },
            paint: { entity, material in Self.applyMaterial(material, to: entity) },
            kind: { [unowned self] id in self.pieceMeta[id]?.kind },
            held: { [unowned self] id in self.heldHeight(of: id) },
            slides: { [unowned self] in
                let now = Date()
                return self.lifted != nil || (self.settling?.ends ?? now) > now || self.slides.values.contains { $0.ends > now }
            },
            isAnimating: { [unowned self] in self.isAnimating },
            fallen: { [unowned self] in self.fallenKing?.transform },
            copy: { [unowned self] kind, color, square in self.makePiece(kind, color, at: square) }
        ), reduceMotion: reduceMotion)
        effects = board
        board.start()
        if let snapshot = latestSnapshot ?? lastSnapshot { applyOverlays(snapshot) }
    }

    private func hideDrawnHalos(_ snapshot: BoardSnapshot) {
        for view in snapshot.drawn where halos.indices.contains(view.square.index) && !EffectRegistry.keepsHalo(view) {
            halos[view.square.index].isEnabled = false
        }
    }

    // MARK: - Hit Testing & Helpers

    func square(forEntity entity: Entity) -> Square? {
        var cursor: Entity? = entity
        while let node = cursor {
            if node.name.hasPrefix("pc-") || node.name.hasPrefix("sq-"),
               let idx = Int(node.name.dropFirst(3)),
               (0..<64).contains(idx) {
                return Square(index: idx)
            }
            cursor = node.parent
        }
        return nil
    }

    private static func squarePosition(_ square: Square) -> SIMD3<Float> {
        let x = (Float(square.file) - 3.5) * Layout.squareSize
        let z = (3.5 - Float(square.rank)) * Layout.squareSize
        return [x, 0, z]
    }

    /// Orientation aiming a knight's +Z snout symmetrically inward toward the center line
    /// 1.5 squares ahead of its rank (~59 deg inward on back rank) so paired knights converge
    /// on the exact same focal spot while keeping a readable 3/4 horse-head profile.
    private static func knightOrientation(for color: PlayerColor, at square: Square) -> simd_quatf {
        let pos = squarePosition(square)
        // Never quite straight ahead: from the seat a knight is known by its side.
        let aside = min(1.10, max(0.85, atan2(abs(pos.x), 1.5 * Layout.squareSize))) * (pos.x < 0 ? 1 : -1)
        let yaw = color == .white ? .pi - aside : aside
        return simd_quatf(angle: yaw, axis: [0, 1, 0])
    }

    private static func resourceName(for kind: PieceKind) -> String {
        switch kind {
        case .pawn: "pawn"
        case .knight: "knight"
        case .bishop: "bishop"
        case .rook: "rook"
        case .queen: "queen"
        case .king: "king"
        }
    }

    private static func makeFallbackTemplate(for kind: PieceKind) -> Entity {
        let height: Float = switch kind {
        case .pawn: 0.565
        case .knight: 0.789
        case .bishop: 0.903
        case .rook: 0.638
        case .queen: 0.955
        case .king: 1.000
        }
        let cylinder = ModelEntity(
            mesh: .generateCylinder(height: height, radius: 0.18),
            materials: [PhysicallyBasedMaterial()]
        )
        cylinder.position = [0, height * 0.5, 0]
        let wrapper = Entity()
        wrapper.addChild(cylinder)
        return wrapper
    }

    private static func makeCaptureRing(material: UnlitMaterial) -> Entity {
        let group = Entity()
        let span = Layout.overlaySize
        let bar = Layout.ringBarThickness
        let inner = span - bar * 2
        let offset = (span - bar) * 0.5

        let hMesh = MeshResource.generatePlane(width: span, depth: bar)
        let vMesh = MeshResource.generatePlane(width: bar, depth: inner)

        let placements: [(MeshResource, SIMD3<Float>)] = [
            (hMesh, [0, 0, -offset]),
            (hMesh, [0, 0, offset]),
            (vMesh, [-offset, 0, 0]),
            (vMesh, [offset, 0, 0]),
        ]
        for (mesh, pos) in placements {
            let part = ModelEntity(mesh: mesh, materials: [material])
            part.position = pos
            group.addChild(part)
        }
        return group
    }

    private static func applyMaterial(_ material: PhysicallyBasedMaterial, to entity: Entity) {
        // The mark of a card keeps its own look.
        guard entity.name != badgeName else { return }
        if var model = entity.components[ModelComponent.self] {
            model.materials = Array(repeating: material, count: max(1, model.materials.count))
            entity.components[ModelComponent.self] = model
        }
        for child in entity.children {
            applyMaterial(material, to: child)
        }
    }

    private static func trimMaterial(style: BoardThemeStyle) -> PhysicallyBasedMaterial {
        var mat = PhysicallyBasedMaterial()
        mat.baseColor = .init(tint: style.trimGold)
        mat.roughness = .init(floatLiteral: 0.30)
        mat.metallic = .init(floatLiteral: 0.40)
        return mat
    }

    nonisolated private static func unlitMaterial(color: UIColor, opacity: Float) -> UnlitMaterial {
        var mat = UnlitMaterial()
        mat.color = .init(tint: color)
        mat.blending = .transparent(opacity: .init(floatLiteral: opacity))
        return mat
    }

    private static func coordinateMaterial(label: String, ink: UIColor) -> UnlitMaterial {
        var mat = UnlitMaterial()
        if let tex = BoardTextures.coordinateTexture(label, color: ink) {
            mat.color = .init(tint: .white, texture: .init(tex))
        } else {
            mat.color = .init(tint: ink)
        }
        mat.blending = .transparent(opacity: .init(floatLiteral: 1.0))
        return mat
    }

    private static func contactShadowMaterial() -> UnlitMaterial {
        var mat = UnlitMaterial()
        if let tex = BoardTextures.contactShadowTexture() {
            mat.color = .init(tint: .white, texture: .init(tex))
            mat.blending = .transparent(opacity: .init(floatLiteral: 1.0))
        } else {
            mat.color = .init(tint: UIColor(white: 0.03, alpha: 1))
            mat.blending = .transparent(opacity: .init(floatLiteral: 0.32))
        }
        return mat
    }
}
