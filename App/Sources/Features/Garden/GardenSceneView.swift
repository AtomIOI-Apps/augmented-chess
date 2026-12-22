import SwiftUI
import AppCore

/// The chess garden behind the Play tab: a closed gate at rest, drifting petals and a slight sway.
/// The math lives in `GardenScene` (AppCore); this view only draws it. Sprites are the
/// `garden-` images in the asset catalog.
struct GardenSceneView: View {
    /// When the flight through the gate began, or `nil` at rest.
    let flightStart: Date?
    /// Freezes the picture while it cannot be seen.
    let paused: Bool
    var showsTable = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var clock = GardenClock()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: paused || reduceMotion)) { timeline in
            canvas(at: timeline.date)
        }
        .onChange(of: paused, initial: true) { _, isPaused in clock.setPaused(isPaused, at: Date()) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func canvas(at date: Date) -> some View {
        // Reduce Motion: one still frame, no sway and no falling petals.
        let idle: TimeInterval = reduceMotion ? 0 : clock.time(at: date)
        let flight: TimeInterval? = reduceMotion ? nil : flightStart.map { date.timeIntervalSince($0) }
        let table = showsTable
        return Canvas(opaque: true) { context, size in
            let painter = GardenPainter(size: size, flight: flight, idle: idle, showsTable: table)
            painter.paint(context)
        }
    }
}

/// Seconds of animation shown so far; time spent paused does not count.
private struct GardenClock {
    private let start = Date()
    private var pausedAt: Date?
    private var resumedAt = Date.distantPast
    private var skipped: TimeInterval = 0

    func time(at date: Date) -> TimeInterval {
        let shown = pausedAt ?? max(date, resumedAt)
        return max(0, shown.timeIntervalSince(start) - skipped)
    }

    mutating func setPaused(_ paused: Bool, at date: Date) {
        if paused {
            if pausedAt == nil { pausedAt = date }
        } else if let since = pausedAt {
            skipped += date.timeIntervalSince(since)
            resumedAt = date
            pausedAt = nil
        }
    }
}

/// A point in the garden.
private struct Spot {
    let x: Double
    let y: Double
    let z: Double

    init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }
}

/// Draws one frame. Contexts are passed by value, so opacity, clips and transforms never leak.
private struct GardenPainter {
    typealias Sprites = [String: GraphicsContext.ResolvedImage]

    private static let doorSprite = "garden-door"
    private static let spriteNames = Set(GardenScene.props.map(\.sprite)).union([doorSprite])
    private static let haze = (r: 238.0, g: 226.0, b: 192.0)

    let size: CGSize
    let flight: TimeInterval?
    let idle: TimeInterval
    let showsTable: Bool
    let camera: GardenCamera

    init(size: CGSize, flight: TimeInterval?, idle: TimeInterval, showsTable: Bool) {
        self.size = size
        self.flight = flight
        self.idle = idle
        self.showsTable = showsTable
        camera = GardenFlight.camera(at: flight, idle: idle)
    }

    private var width: Double { Double(size.width) }
    private var height: Double { Double(size.height) }
    /// Scales the sizes that were tuned at the reference height.
    private var unit: Double { height / GardenScene.referenceHeight }
    private var focal: Double { GardenScene.focalLength * unit }
    private var horizon: Double { camera.horizon * height }

    private func project(_ x: Double, _ y: Double, _ z: Double) -> GardenPoint? {
        GardenScene.project(x: x, y: y, z: z, camera: camera, size: size)
    }

    func paint(_ screen: GraphicsContext) {
        var sprites = Sprites()
        for name in Self.spriteNames {
            sprites[name] = screen.resolve(Image(name))
        }

        var scene = screen
        scene.translateBy(x: width / 2, y: height / 2)
        scene.rotate(by: .radians(camera.roll))
        scene.scaleBy(x: GardenScene.overscan, y: GardenScene.overscan)
        scene.translateBy(x: -width / 2, y: -height / 2)

        sky(scene)
        standing(scene, sprites)
        petals(scene)

        statusScrim(screen)
        arrivalGlow(screen)
    }

    // MARK: - Sky and ground

    private func sky(_ context: GraphicsContext) {
        let all = Path(CGRect(x: -60, y: -60, width: width + 120, height: height + 120))
        let air = Gradient(stops: [
            .init(color: Color(hex: 0xA9C9CD), location: 0),
            .init(color: Color(hex: 0xE3E2C6), location: 0.5),
            .init(color: Color(hex: 0xFAE9BD), location: 1),
        ])
        context.fill(all, with: .linearGradient(air,
                                                startPoint: CGPoint(x: 0, y: horizon - 330 * unit),
                                                endPoint: CGPoint(x: 0, y: horizon + 20 * unit)))
        let sun = Gradient(stops: [
            .init(color: Color(hex: 0xFFFBE6), location: 0),
            .init(color: Color(hex: 0xFFF0C2, opacity: 0.67), location: 0.3),
            .init(color: Color(hex: 0xFFF0C2, opacity: 0), location: 1),
        ])
        context.fill(all, with: .radialGradient(sun,
                                                center: CGPoint(x: width * 0.42, y: horizon - 90 * unit),
                                                startRadius: 5 * unit, endRadius: 300 * unit))
    }

    private func ground(_ context: GraphicsContext) {
        let lawn = Gradient(stops: [
            .init(color: Color(hex: 0xDCD7AB), location: 0),
            .init(color: Color(hex: 0xB2BD84), location: 0.12),
            .init(color: Color(hex: 0x8BA468), location: 0.45),
            .init(color: Color(hex: 0x6A8A54), location: 1),
        ])
        context.fill(Path(CGRect(x: -60, y: horizon, width: width + 120, height: height * 1.6)),
                     with: .linearGradient(lawn, startPoint: CGPoint(x: 0, y: horizon),
                                           endPoint: CGPoint(x: 0, y: horizon + height * 0.75)))
        // The tiled path, far to near.
        let near = camera.z + GardenScene.minimumDepth + 0.001
        for row in stride(from: 31, through: 0, by: -1) {
            let b = Double(row + 1)
            if b <= near { continue }
            let a = max(Double(row), near)
            let k = GardenMath.clamp((Double(row) - camera.z) / 30) * 0.75
            quad(context, Spot(-1.95, 0, b), Spot(1.95, 0, b), Spot(1.95, 0, a), Spot(-1.95, 0, a),
                 hazed(190, 170, 130, k))
            for i in 0..<4 {
                let x = -1.8 + Double(i) * 0.9
                let color = (i + row) % 2 == 1 ? hazed(244, 232, 204, k) : hazed(126, 152, 124, k)
                quad(context, Spot(x + 0.02, 0, b), Spot(x + 0.88, 0, b),
                     Spot(x + 0.88, 0, a), Spot(x + 0.02, 0, a), color)
            }
        }
    }

    /// Tree dapples on the ground, then a contact shadow under everything that stands on it.
    private func shade(_ context: GraphicsContext) {
        let dapple = Color(hex: 0x34482C, opacity: 0.07)
        for patch in GardenScene.dapples {
            guard let p = project(patch.x, 0, patch.z), p.depth >= 0.6 else { continue }
            let rx = patch.radius * focal / p.depth
            ellipse(context, p.x, p.y, rx, rx * camera.y / p.depth * 0.9, dapple)
        }
        let contact = Color(hex: 0x283824, opacity: 0.15)
        for prop in GardenScene.props where prop.z <= 40 {
            guard let p = project(prop.x, 0, prop.z), p.depth >= 0.6 else { continue }
            let k = focal / p.depth
            let flat = camera.y / p.depth * 0.6
            if prop.w > 6 {
                // Arches and the far hedge touch the ground at their two ends.
                for side in [-1.0, 1.0] {
                    guard let foot = project(prop.x + side * 2.1, 0, prop.z) else { continue }
                    ellipse(context, foot.x, foot.y, 0.62 * k, 0.62 * k * flat, contact)
                }
            } else {
                ellipse(context, p.x + 0.08 * k, p.y, prop.w * 0.5 * k, prop.w * 0.5 * k * flat, contact)
            }
        }
    }

    // MARK: - Standing objects

    private func standing(_ context: GraphicsContext, _ sprites: Sprites) {
        var groundDrawn = false
        var tableDrawn = !showsTable
        var doorsDrawn = false
        for prop in GardenScene.props {
            if !groundDrawn && prop.z < 50 {
                ground(context)
                shade(context)
                groundDrawn = true
            }
            if !tableDrawn && prop.z < GardenScene.tableZ {
                table(context)
                tableDrawn = true
            }
            if !doorsDrawn && prop.z <= GardenScene.archZ {
                if let door = sprites[Self.doorSprite] { doors(context, door) }
                doorsDrawn = true
            }
            guard let top = project(prop.x, prop.h, prop.z), let image = sprites[prop.sprite] else { continue }
            let k = focal / top.depth
            let rect = CGRect(x: top.x - prop.w * k / 2, y: top.y, width: prop.w * k, height: prop.h * k)
            guard rect.maxX > -60, rect.minX < size.width + 60 else { continue }
            var faded = context
            faded.opacity = GardenMath.clamp((top.depth - GardenScene.minimumDepth) / 0.7)
            faded.draw(image, in: rect)
        }
    }

    /// Both doors swing away from the viewer, drawn in vertical strips. The right door is the
    /// left one mirrored strip by strip, which keeps the scrollwork smooth.
    private func doors(_ context: GraphicsContext, _ door: GraphicsContext.ResolvedImage) {
        guard GardenScene.gateZ - camera.z >= 0.2 else { return }
        let half = GardenScene.gateHalfWidth
        let angle = camera.gate * 1.75
        let strips = 36
        for side in [-1.0, 1.0] {
            for i in 0..<strips {
                let u = Double(i) / Double(strips)
                let v = Double(i + 1) / Double(strips)
                let x0: Double = side * (half - half * u * cos(angle))
                let x1: Double = side * (half - half * v * cos(angle))
                let z: Double = GardenScene.gateZ + half * u * sin(angle)
                guard let top = project(x0, GardenScene.gateHeight, z),
                      let foot = project(x0, 0, z),
                      let next = project(x1, GardenScene.gateHeight, z) else { continue }
                let x = min(top.x, next.x)
                let w = abs(next.x - top.x) + 0.6
                let h = foot.y - top.y
                var strip = context
                if side > 0 {
                    strip.translateBy(x: 2 * x + w, y: 0)
                    strip.scaleBy(x: -1, y: 1)
                }
                strip.clip(to: Path(CGRect(x: x, y: top.y, width: w, height: h)))
                strip.draw(door, in: CGRect(x: x - Double(i) * w, y: top.y,
                                            width: w * Double(strips), height: h))
            }
        }
    }

    // MARK: - Chess table

    private func table(_ context: GraphicsContext) {
        let z0 = GardenScene.tableZ
        let s = GardenScene.tableSquare
        let y = GardenScene.tableTop
        let left = -4 * s
        guard z0 - camera.z >= 0.4 else { return }

        quad(context, Spot(-1.9, 0.9, z0 + 3.4), Spot(1.9, 0.9, z0 + 3.4),
             Spot(1.9, 0.9, z0 - 0.45), Spot(-1.9, 0.9, z0 - 0.45), Color(hex: 0xCDB88E))
        quad(context, Spot(-1.9, 0.9, z0 - 0.45), Spot(1.9, 0.9, z0 - 0.45),
             Spot(1.9, 0.72, z0 - 0.45), Spot(-1.9, 0.72, z0 - 0.45), Color(hex: 0xA8926A))
        for side in [-1.0, 1.0] {
            let x: Double = side * 1.55
            quad(context, Spot(x - 0.28, 0.72, z0 - 0.4), Spot(x + 0.28, 0.72, z0 - 0.4),
                 Spot(x + 0.34, 0, z0 - 0.4), Spot(x - 0.34, 0, z0 - 0.4), Color(hex: 0xC2AD84))
        }
        let back: Double = z0 + 8 * s + 0.12
        quad(context, Spot(left - 0.12, y, back), Spot(-left + 0.12, y, back),
             Spot(-left + 0.12, y, z0 - 0.12), Spot(left - 0.12, y, z0 - 0.12), Color(hex: 0xC49A47))

        for row in stride(from: 7, through: 0, by: -1) {
            for column in 0..<8 {
                let x: Double = left + Double(column) * s
                let z: Double = z0 + Double(row) * s
                let color = (row + column) % 2 == 1 ? Color(hex: 0xF5EAD0) : Color(hex: 0x7E9C80)
                quad(context, Spot(x, y, z + s), Spot(x + s, y, z + s),
                     Spot(x + s, y, z), Spot(x, y, z), color)
            }
        }
        pieces(context)
    }

    private func pieces(_ context: GraphicsContext) {
        let s = GardenScene.tableSquare
        for row in [7, 6, 1, 0] {
            for column in 0..<8 {
                let kind: GardenPiece = row == 1 || row == 6 ? .pawn : GardenPiece.backRank[column]
                let x: Double = (Double(column) + 0.5 - 4) * s
                let z: Double = GardenScene.tableZ + (Double(row) + 0.4) * s
                guard let p = project(x, GardenScene.tableTop, z) else { continue }
                let w = (kind == .pawn ? 0.3 : 0.38) * focal / p.depth
                var piece = context
                piece.translateBy(x: p.x - w / 2, y: p.y - w * 1.31)
                piece.scaleBy(x: w / 200, y: w / 200)
                let dark = row > 3
                let outline = Color(hex: dark ? 0x22362A : 0xB79C66)
                let body = Color(hex: dark ? 0x3D5A47 : 0xFFF6E2)
                let parts = kind.parts
                for part in parts { piece.stroke(part, with: .color(outline), lineWidth: 7) }
                for part in parts { piece.fill(part, with: .color(body)) }
            }
        }
    }

    // MARK: - Air and light

    private func petals(_ context: GraphicsContext) {
        // During the flight petals streak past.
        let streak: Double = sin(GardenFlight.progress(at: flight) * .pi) * 0.22
        for petal in GardenScene.petals {
            let at = petal.position(at: idle)
            guard let q = project(at.x, at.y, petal.z), q.depth >= 1.1 else { continue }
            let r = min(5 * unit, petal.radius * focal / q.depth)
            let color = Color(hex: petal.isWhite ? 0xFFF7EA : 0xF3C9C2)
            var drawing = context
            drawing.opacity = 0.8 * GardenMath.clamp((q.depth - 1.1) / 1.5)
            if streak > 0.05, let tail = project(at.x, at.y, petal.z + streak) {
                var line = Path()
                line.move(to: CGPoint(x: q.x, y: q.y))
                line.addLine(to: CGPoint(x: tail.x, y: tail.y))
                drawing.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: r, lineCap: .round))
            } else {
                drawing.translateBy(x: q.x, y: q.y)
                drawing.rotate(by: .radians((idle + petal.phase).truncatingRemainder(dividingBy: 2 * .pi)))
                ellipse(drawing, 0, 0, r, r * 0.6, color)
            }
        }
    }

    /// Soft light behind the status bar so the time stays readable. Fades as the flight starts.
    private func statusScrim(_ context: GraphicsContext) {
        let strength = 1 - GardenMath.clamp((flight ?? 0) / 0.4)
        guard strength > 0 else { return }
        let light = Gradient(colors: [Color(hex: 0xFFF9E6, opacity: 0.85 * strength),
                                      Color(hex: 0xFFF9E6, opacity: 0)])
        context.fill(Path(CGRect(x: 0, y: 0, width: width, height: 130 * unit)),
                     with: .linearGradient(light, startPoint: .zero, endPoint: CGPoint(x: 0, y: 130 * unit)))
    }

    /// Warm wash at the very end of the flight.
    private func arrivalGlow(_ context: GraphicsContext) {
        let glow = GardenMath.smoothstep(0.86, 1, GardenFlight.progress(at: flight))
        guard glow > 0 else { return }
        context.fill(Path(CGRect(x: 0, y: 0, width: width, height: height)),
                     with: .color(Color(hex: 0xFFF8E2, opacity: glow * 0.62)))
    }

    // MARK: - Shapes

    /// A flat four-cornered face; skipped if any corner is behind the camera.
    private func quad(_ context: GraphicsContext, _ a: Spot, _ b: Spot, _ c: Spot, _ d: Spot, _ color: Color) {
        var path = Path()
        for (index, spot) in [a, b, c, d].enumerated() {
            guard let p = project(spot.x, spot.y, spot.z) else { return }
            let point = CGPoint(x: p.x, y: p.y)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        context.fill(path, with: .color(color))
    }

    private func ellipse(_ context: GraphicsContext, _ x: Double, _ y: Double,
                         _ rx: Double, _ ry: Double, _ color: Color) {
        context.fill(Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2)),
                     with: .color(color))
    }

    /// A ground colour that fades into the horizon haze with distance.
    private func hazed(_ r: Double, _ g: Double, _ b: Double, _ k: Double) -> Color {
        Color(.sRGB,
              red: GardenMath.lerp(r, Self.haze.r, k) / 255,
              green: GardenMath.lerp(g, Self.haze.g, k) / 255,
              blue: GardenMath.lerp(b, Self.haze.b, k) / 255)
    }
}
