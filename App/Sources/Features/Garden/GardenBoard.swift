import AppCore
import ChessCore
import CoreGraphics
import Metal
import Observation
import OSLog
import RealityKit
import UIKit

/// The match's own 3D board as seen from the garden's camera, as pictures for the garden's canvas.
///
/// The flight draws these instead of painted pieces, so the table the player flies to is the one the
/// match is played on: same models, materials, light and themes. A live `RealityView` would trail the
/// canvas by a frame or two and could not stand behind the arches.
@MainActor
@Observable
final class GardenBoard {
    static let shared = GardenBoard()

    /// What the board of a match looks like before the first move.
    struct Look: Equatable {
        var boardTheme: BoardTheme
        var pieceTheme: PieceTheme
        var viewer: PlayerColor = .white
        var showsCoordinates = true

        init(profile: PlayerProfile, viewer: PlayerColor = .white) {
            boardTheme = BoardTheme(rawValue: profile.boardTheme) ?? .courtyard
            pieceTheme = PieceTheme(rawValue: profile.pieceTheme) ?? .classic
            self.viewer = viewer
            showsCoordinates = profile.settings.showCoordinates
        }
    }

    /// The board on a clear ground, and the camera that saw it.
    struct Picture {
        let image: CGImage
        /// Where it belongs in the level picture of `camera`.
        let area: CGRect
        let camera: GardenCamera
    }

    /// A picture the GPU is working on.
    private struct Shot {
        let camera: GardenCamera
        let area: CGRect
        let size: CGSize
        let density: Double
        let look: Look
        let ticket: UInt64
        let texture: any MTLTexture
        var time: TimeInterval = 0
    }

    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "AugmentedChess", category: "GardenBoard")
    /// While the camera flies, a picture this coarse (pixels per point) is sharp enough.
    private static let movingDensity: Double = 2
    /// Longest waits for the GPU in milliseconds: for one frame of the flight, and for a picture that
    /// is not part of a flight.
    private static let flightPatience: UInt64 = 25
    private static let patience: UInt64 = 250

    /// The board stands and can be drawn.
    private(set) var isReady = false

    @ObservationIgnored private let scene = BoardScene()
    @ObservationIgnored private let eye = PerspectiveCamera()
    @ObservationIgnored private var renderer: RealityRenderer?
    @ObservationIgnored private var light: EnvironmentResource?
    @ObservationIgnored private var event: (any MTLSharedEvent)?
    @ObservationIgnored private var tickets: UInt64 = 0
    @ObservationIgnored private var texture: (any MTLTexture)?
    @ObservationIgnored private var look: Look?
    @ObservationIgnored private var last: (picture: Picture, size: CGSize, density: Double, look: Look)?
    /// The next frame of the flight, already on the GPU.
    @ObservationIgnored private var ahead: Shot?
    /// The frame of the flight that is on the screen.
    @ObservationIgnored private var shown: (time: TimeInterval, picture: Picture, size: CGSize, look: Look)?

    // MARK: - Setting up

    /// Builds the board, or changes its themes. It takes the main thread for a moment, so the start
    /// screen calls it long before the flight.
    func prepare(_ look: Look) async {
        await scene.loadTemplates()
        if light == nil {
            do { light = try await StudioLight.make() } catch {
                Self.logger.error("No light for the garden board: \(error.localizedDescription, privacy: .public)")
            }
        }
        guard !Task.isCancelled else { return }
        if renderer == nil { build(look) }
        guard isReady else { return }
        show(look)
        // The first picture compiles the materials.
        let phone = CGSize(width: 393, height: 852)
        _ = picture(from: GardenFlight.camera(at: GardenFlight.duration, idle: 0, size: phone), size: phone,
                    density: 1, look: look)
    }

    private func build(_ look: Look) {
        do {
            let renderer = try RealityRenderer()
            renderer.cameraSettings.colorBackground = .color(UIColor.clear.cgColor)
            renderer.lighting.resource = light
            event = MTLCreateSystemDefaultDevice()?.makeSharedEvent()
            guard event != nil else { return }
            scene.reveal(true)
            renderer.entities.append(scene.assemble(Self.snapshot(look)))
            eye.camera.fieldOfViewOrientation = .vertical
            renderer.entities.append(eye)
            renderer.activeCamera = eye
            self.renderer = renderer
            self.look = look
            isReady = true
        } catch {
            Self.logger.error("No garden board: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func show(_ new: Look) {
        guard let look, new != look else { return }
        if new.boardTheme != look.boardTheme || new.pieceTheme != look.pieceTheme {
            scene.sync(Self.snapshot(new), hapticsEnabled: false)
        }
        scene.seat(new.viewer, showCoordinates: new.showsCoordinates)
        self.look = new
        ahead = nil
        shown = nil
    }

    private static let matchID = UUID()
    private static let start = MatchController(
        setup: MatchSetup(id: matchID, mode: .duel, opponent: nil, opponentName: "", playerName: "",
                          timeControl: .untimed, draftStyle: .classic, augmentsEnabled: false),
        settings: GameSettings())

    private static func snapshot(_ look: Look) -> BoardSnapshot {
        BoardSnapshot(
            matchID: matchID, projection: start.projection, hints: [], selected: nil, pendingTo: nil,
            stagedStep: nil, batch: start.animationBatch, viewer: look.viewer, boardView: .threeD,
            boardTheme: look.boardTheme, pieceTheme: look.pieceTheme, showCoordinates: look.showsCoordinates,
            showLegalMoves: false, inputLocked: true, setsPosition: true)
    }

    // MARK: - Pictures

    /// The picture made last, for a garden that stands still.
    var latest: Picture? { last?.picture }

    /// The board for one frame of the flight, and the moment of the flight it shows: the rest of the
    /// garden has to be drawn for that same moment, or the board would slip on the table.
    ///
    /// Each frame starts the picture for the next one, so the GPU works while the main thread draws the
    /// garden. A picture that is late holds the flight for a frame instead of blocking the main thread.
    func frame(at time: TimeInterval, size: CGSize, displayScale: Double, look: Look,
               camera: (TimeInterval) -> GardenCamera) -> (time: TimeInterval, picture: Picture?) {
        guard isReady, time > 0 else { return (time, nil) }
        show(look)
        let end = GardenFlight.duration, step = 1.0 / 60
        // Left over from another flight.
        if let shown, shown.size != size || shown.look != look || shown.time > min(time, end) + step { self.shown = nil }
        if let ahead, ahead.size != size || ahead.look != look || ahead.time > min(time, end) + 2 * step { self.ahead = nil }

        if let shot = ahead {
            if let picture = finish(shot, within: Self.flightPatience) {
                shown = (shot.time, picture, size, look)
                ahead = nil
            }
        }
        if ahead == nil, shown?.time != end {
            let next = min(end, time + step)
            let density = next == end ? displayScale : min(displayScale, Self.movingDensity)
            ahead = shoot(from: camera(next), size: size, density: density, look: look)
            ahead?.time = next
        }
        // Nothing to show yet: this is behind the closed gate, before the table can be seen.
        guard let shown else { return (time, nil) }
        return (shown.time == end ? time : shown.time, shown.picture)
    }

    /// The board from one place. The same place again costs nothing.
    /// - Parameter slack: how much the camera may differ from the last picture's before a new one is made.
    func picture(from camera: GardenCamera, size: CGSize, density: Double, look: Look, slack: Double = 0) -> Picture? {
        guard isReady else { return nil }
        let camera = Self.level(camera)
        if let last, last.size == size, last.density == density, last.look == look,
           last.picture.camera.isClose(to: camera, within: slack) { return last.picture }
        show(look)
        ahead = nil
        guard let shot = shoot(from: camera, size: size, density: density, look: look) else { return nil }
        guard let picture = finish(shot, within: Self.patience) else {
            Self.logger.error("The board's picture came too late")
            return latest
        }
        return picture
    }

    /// Roll and gate change nothing here, and the canvas puts the picture at the height of `centre`.
    private static func level(_ camera: GardenCamera) -> GardenCamera {
        var level = camera
        level.centre = 0.5
        level.roll = 0
        level.gate = 1
        return level
    }

    private func shoot(from camera: GardenCamera, size: CGSize, density: Double, look: Look) -> Shot? {
        // The GPU is off limits in the background.
        guard let renderer, let event, size.width > 0, size.height > 0,
              UIApplication.shared.applicationState != .background else { return nil }
        let camera = Self.level(camera)
        // Pixels fall on the screen's own once the canvas has enlarged the garden.
        let screen = (width: (size.width * density).rounded(), height: (size.height * density).rounded())
        func enlarged(_ pixels: Double) -> Int { Int(pixels) + 2 * Int((pixels * (GardenScene.overscan - 1) / 2).rounded(.up)) }
        let width = enlarged(screen.width), height = enlarged(screen.height)
        let scale = density * GardenScene.overscan
        guard let whole = GardenScene.boardArea(camera: camera, size: size),
              let target = target(width: width, height: height) else { return nil }

        // The board's part of the texture, in whole pixels around the common centre.
        let left = Double(width) / 2 - size.width / 2 * scale, top = Double(height) / 2 - size.height / 2 * scale
        let pixels = CGRect(x: whole.minX * scale + left, y: whole.minY * scale + top,
                            width: whole.width * scale, height: whole.height * scale)
            .integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !pixels.isEmpty else { return nil }
        let area = CGRect(x: (pixels.minX - left) / scale, y: (pixels.minY - top) / scale,
                          width: pixels.width / scale, height: pixels.height / scale)

        let at = camera.onBoard
        eye.camera.fieldOfViewInDegrees = Float(camera.fieldOfViewDegrees(heights: Double(height) / (size.height * scale)))
        eye.transform = Transform(rotation: simd_quatf(angle: -Float(camera.pitch), axis: [1, 0, 0]),
                                  translation: [Float(at.x), Float(at.y), Float(at.z)])
        tickets += 1
        do {
            let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: target))
            try renderer.updateAndRender(deltaTime: 1.0 / 60, cameraOutput: output,
                                         actionsAfterRender: [.signal(event, value: tickets)])
        } catch {
            Self.logger.error("No picture of the board: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        return Shot(camera: camera, area: area, size: size, density: density, look: look, ticket: tickets, texture: target)
    }

    /// `nil` if the GPU is not done in time.
    private func finish(_ shot: Shot, within patience: UInt64) -> Picture? {
        guard let event, event.wait(untilSignaledValue: shot.ticket, timeoutMS: patience) else { return nil }
        let texture = shot.texture
        let scale = shot.density * GardenScene.overscan
        let left = Double(texture.width) / 2 - shot.size.width / 2 * scale
        let top = Double(texture.height) / 2 - shot.size.height / 2 * scale
        let x = Int((shot.area.minX * scale + left).rounded()), y = Int((shot.area.minY * scale + top).rounded())
        let width = Int((shot.area.width * scale).rounded()), height = Int((shot.area.height * scale).rounded())
        let row = width * 4
        var bytes = Data(count: row * height)
        bytes.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            texture.getBytes(base, bytesPerRow: row, from: MTLRegionMake2D(x, y, width, height), mipmapLevel: 0)
        }
        let layout = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
            .union(.byteOrder32Little)
        guard let provider = CGDataProvider(data: bytes as CFData),
              // The colours a `RealityView` shows: the same numbers are Display P3 there.
              let space = CGColorSpace(name: CGColorSpace.displayP3),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: row, space: space, bitmapInfo: layout, provider: provider,
                                  decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let picture = Picture(image: image, area: shot.area, camera: shot.camera)
        last = (picture, shot.size, shot.density, shot.look)
        return picture
    }

    /// One texture, made anew when the size changes: a picture is copied out before the next one starts.
    private func target(width: Int, height: Int) -> (any MTLTexture)? {
        if let texture, texture.width == width, texture.height == height { return texture }
        let format = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width,
                                                              height: height, mipmapped: false)
        format.usage = [.renderTarget, .shaderRead]
        format.storageMode = .shared
        texture = (event?.device ?? MTLCreateSystemDefaultDevice())?.makeTexture(descriptor: format)
        return texture
    }
}

private extension GardenCamera {
    func isClose(to other: GardenCamera, within slack: Double) -> Bool {
        if self == other { return true }
        guard slack > 0, pitch == other.pitch, focal == other.focal else { return false }
        return abs(x - other.x) <= slack && abs(y - other.y) <= slack && abs(z - other.z) <= slack
    }
}
