import OSLog
import RealityKit
import SwiftUI
import UIKit

/// Pawnie, the mascot, on a clear background. Stands and blinks; once `waves` turns true, waves and stands again.
/// Always drawn at `size`: whoever shows it scales it, and keeps one view, since a new 3D view starts slowly.
struct PawnieView: View {
    let waves: Bool

    /// Room for the raised hand and the tip of the crown.
    static let size = CGSize(width: 224, height: 280)
    private static let shownHeight: Float = 1.1

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var figure: Entity?
    @State private var isShown = false

    private struct Cue: Equatable {
        let isReady: Bool, waves: Bool, still: Bool
    }

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            guard let pawnie = await Pawnie.load() else { return }
            content.add(Self.stage())
            content.add(pawnie.figure)
            figure = pawnie.figure
        } placeholder: {
            Color.clear
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(alignment: .bottom) {
            ZStack {
                Ellipse().fill(Color(hex: 0x283824, opacity: 0.42)).frame(width: 164, height: 30).blur(radius: 6)
                // Darker where the boots touch the ground.
                Ellipse().fill(Color(hex: 0x283824, opacity: 0.5)).frame(width: 112, height: 14).blur(radius: 3)
            }
            .offset(y: 5)
        }
        .opacity(isShown ? 1 : 0)
        .animation(Motion.fade, value: isShown)
        .task(id: Cue(isReady: figure != nil, waves: waves, still: reduceMotion)) {
            guard let figure, let pawnie = await Pawnie.load() else { return }
            if reduceMotion {
                // The first frame of the idle clip; without a clip every eyelid and mouth would show.
                figure.playAnimation(pawnie.idle).speed = 0
            } else {
                figure.playAnimation(waves ? pawnie.waveThenIdle : pawnie.idle, transitionDuration: isShown ? 0.25 : 0)
            }
            isShown = true
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The camera and the board's three lights.
    private static func stage() -> Entity {
        let stage = Entity()
        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = 20
        camera.camera.fieldOfViewOrientation = .vertical
        let distance = shownHeight / 2 / tan(10 * .pi / 180)
        camera.look(at: [0, 0.5, 0], from: [0, 0.6, distance], relativeTo: nil)
        stage.addChild(camera)

        let lights: [(UIColor, Float, SIMD3<Float>)] = [
            (UIColor(red: 1.0, green: 0.965, blue: 0.90, alpha: 1), 1550, [-1.2, 2.4, 2.4]),
            (UIColor(red: 0.84, green: 0.91, blue: 1.0, alpha: 1), 450, [2.4, 1.2, 1.6]),
            (UIColor(red: 0.98, green: 0.97, blue: 0.95, alpha: 1), 640, [0.35, 2.4, -2.3]),
        ]
        for (color, intensity, position) in lights {
            let light = DirectionalLight()
            light.light.color = color
            light.light.intensity = intensity
            light.look(at: [0, 0.5, 0], from: position, relativeTo: nil)
            stage.addChild(light)
        }
        return stage
    }
}

/// The model with its clips, loaded once.
@MainActor
struct Pawnie {
    let figure: Entity
    let idle: AnimationResource
    let waveThenIdle: AnimationResource

    private static var loading: Task<Pawnie?, Never>?

    static func load() async -> Pawnie? {
        let task = loading ?? Task {
            do {
                return try await Pawnie()
            } catch {
                Logger(subsystem: Bundle.main.bundleIdentifier ?? "AugmentedChess", category: "Pawnie")
                    .error("Pawnie did not load: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
        loading = task
        return await task.value
    }

    private init() async throws {
        guard let url = Bundle.main.url(forResource: "pawnie", withExtension: "usdz") else {
            throw CocoaError(.fileNoSuchFile)
        }
        figure = try await Entity(contentsOf: url)
        guard let timeline = figure.availableAnimations.first else { throw CocoaError(.fileReadCorruptFile) }
        // One timeline in the file: idle from 0 to 3 s, the wave from 3.2 to 5.7 s.
        func clip(_ name: String, from start: TimeInterval, to end: TimeInterval) throws -> AnimationResource {
            try .generate(with: AnimationView(source: timeline.definition, name: name, trimStart: start, trimEnd: end))
        }
        idle = try clip("idle", from: 0, to: 3).repeat()
        waveThenIdle = try .sequence(with: [clip("wave", from: 3.2, to: 5.7), idle])
    }
}
