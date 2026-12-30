import SwiftUI
import AppCore

/// The chess garden behind the Play tab: a closed gate at rest, drifting petals and a slight sway.
/// The math lives in `GardenScene` (AppCore); this view only draws it. Sprites are the
/// `garden-` images in the asset catalog; ground, table top and pedestal are Metal fills (`GardenFloor.metal`).
struct GardenSceneView: View {
    /// When the flight through the gate began, or `nil` at rest.
    let flightStart: Date?
    /// Freezes the picture while it cannot be seen.
    let paused: Bool
    /// When the petal clock read zero. Set when the match takes the garden over from the Play tab;
    /// otherwise the view's own `clock` runs.
    var idleStart: Date?
    /// The camera has arrived; only petals move from here.
    var landed = false
    /// Pass one in to read the idle time from outside.
    var clock: GardenClock?
    /// The match's board on the table. Without it the table stays empty.
    var board: GardenBoard.Look?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @State private var ownClock = GardenClock()

    var body: some View {
        // With the camera still, only petals and a slow sway move: half the frame rate is enough.
        let interval: TimeInterval = flightStart == nil || landed ? 1.0 / 30 : 1.0 / 60
        GeometryReader { g in
            TimelineView(.animation(minimumInterval: interval, paused: paused || reduceMotion)) { timeline in
                canvas(at: timeline.date, size: g.size)
            }
        }
        .onChange(of: paused, initial: true) { _, isPaused in
            (clock ?? ownClock).setPaused(isPaused, at: Date())
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func canvas(at date: Date, size: CGSize) -> some View {
        let running: TimeInterval = idleStart.map { date.timeIntervalSince($0) } ?? (clock ?? ownClock).time(at: date)
        // Reduce Motion: one still frame, no sway and no falling petals.
        let idle: TimeInterval = reduceMotion ? 0 : running
        var flight: TimeInterval? = flightStart.map { date.timeIntervalSince($0) }
        if reduceMotion, flight != nil { flight = GardenFlight.duration }
        var picture: GardenBoard.Picture?
        if board != nil, paused || flight == nil {
            picture = GardenBoard.shared.latest
        } else if reduceMotion, let board, flight != nil {
            let seat = GardenFlight.camera(at: GardenFlight.duration, idle: 0, size: size)
            picture = GardenBoard.shared.picture(from: seat, size: size, density: displayScale, look: board)
        } else if let board, let time = flight {
            let frame = FlowTiming.measure(.gardenBoard) {
                GardenBoard.shared.frame(at: time, size: size, displayScale: displayScale, look: board) {
                    GardenFlight.camera(at: $0, idle: 0, size: size)
                }
            }
            flight = frame.time
            picture = frame.picture
        }
        let (moment, shown) = (flight, picture)
        let style = board.map { BoardThemeStyle.forTheme($0.boardTheme) }
        return Canvas(opaque: true) { context, size in
            let painter = GardenPainter(size: size, flight: moment, idle: idle, board: shown, veil: style)
            FlowTiming.measure(.gardenPaint) { painter.paint(context) }
        }
    }
}

/// The last frame of the flight as a still picture, with an empty table for the 3D board. Use it with
/// `.equatable()`: it is then drawn once, however often the view around it updates.
struct GardenStill: View, Equatable {
    var framing: GardenSeat.Framing = .match

    var body: some View {
        let framing = framing
        Canvas(opaque: true) { context, size in
            let painter = GardenPainter(size: size, flight: GardenFlight.duration, idle: 0, framing: framing)
            painter.paint(context)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    nonisolated static func == (lhs: GardenStill, rhs: GardenStill) -> Bool {
        lhs.framing == rhs.framing
    }
}

/// The garden at the gate, with the first arch between two heights on the screen (points from the top).
/// Changes of the three numbers can be animated.
struct GardenArchView: View, Animatable {
    var top: Double
    var foot: Double
    /// 0 (closed) to 1.
    var gate: Double
    /// The match's board on the table behind the open gate.
    let board: GardenBoard.Look

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @State private var clock = GardenClock()

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, Double> {
        get { AnimatablePair(AnimatablePair(top, foot), gate) }
        set { (top, foot, gate) = (newValue.first.first, newValue.first.second, newValue.second) }
    }

    var body: some View {
        GeometryReader { g in
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
                let idle: TimeInterval = reduceMotion ? 0 : clock.time(at: timeline.date)
                let camera = GardenCamera.framingArch(top: top, foot: foot, gate: gate, idle: idle, size: g.size)
                // From this far away the sway and small steps change nothing but the size and the place.
                let picture = GardenBoard.shared.picture(from: camera, size: g.size, density: displayScale,
                                                         look: board, slack: 0.3)
                Canvas(opaque: true) { context, size in
                    GardenPainter(size: size, idle: idle, camera: camera, board: picture).paint(context)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Seconds of animation shown so far; time spent paused does not count.
@MainActor
final class GardenClock {
    private let start = Date()
    private var pausedAt: Date?
    private var resumedAt = Date.distantPast
    private var skipped: TimeInterval = 0

    func time(at date: Date) -> TimeInterval {
        let shown = pausedAt ?? max(date, resumedAt)
        return max(0, shown.timeIntervalSince(start) - skipped)
    }

    func setPaused(_ paused: Bool, at date: Date) {
        if paused {
            if pausedAt == nil { pausedAt = date }
        } else if let since = pausedAt {
            skipped += date.timeIntervalSince(since)
            resumedAt = date
            pausedAt = nil
        }
    }
}

/// Draws one frame. Contexts are passed by value, so opacity, clips and transforms never leak.
private struct GardenPainter {
    typealias Sprites = [String: GraphicsContext.ResolvedImage]

    private static let doorSprite = "garden-door"
    private static let apronSprite = "garden-apron"

    private static let dappleShade = softShade(0x34482C, 0.05)
    private static let pedestalShade = softShade(0x222C1A, 0.6)

    /// Strongest in the middle, gone at the edge.
    private static func softShade(_ hex: UInt32, _ strength: Double) -> Gradient {
        Gradient(stops: [
            .init(color: Color(hex: hex, opacity: strength), location: 0),
            .init(color: Color(hex: hex, opacity: strength * 0.5), location: 0.5),
            .init(color: Color(hex: hex, opacity: 0), location: 1),
        ])
    }

    let size: CGSize
    let flight: TimeInterval?
    let idle: TimeInterval
    let camera: GardenCamera
    /// The match's board on the table, if there is one yet.
    let board: GardenBoard.Picture?
    /// The match lays these colours over its garden; the end of the flight fades to that.
    let veil: BoardThemeStyle?

    init(size: CGSize, flight: TimeInterval?, idle: TimeInterval, framing: GardenSeat.Framing = .match,
         board: GardenBoard.Picture? = nil, veil: BoardThemeStyle? = nil) {
        self.size = size
        self.flight = flight
        self.idle = idle
        self.board = board
        self.veil = veil
        camera = GardenFlight.camera(at: flight, idle: idle, size: size, framing: framing)
    }

    /// At rest, seen from a place of its own.
    init(size: CGSize, idle: TimeInterval, camera: GardenCamera, board: GardenBoard.Picture?) {
        self.size = size
        flight = nil
        self.idle = idle
        self.camera = camera
        self.board = board
        veil = nil
    }

    private var width: Double { Double(size.width) }
    private var height: Double { Double(size.height) }
    /// Scales the sizes that were tuned at the reference height.
    private var unit: Double { height / GardenScene.referenceHeight }
    private var focal: Double { camera.focal * unit }
    private var horizon: Double { camera.horizon * height }

    private func project(_ x: Double, _ y: Double, _ z: Double) -> GardenPoint? {
        GardenScene.project(x: x, y: y, z: z, camera: camera, size: size)
    }

    func paint(_ screen: GraphicsContext) {
        let props: [GardenSprite] = GardenScene.visibleProps(camera: camera, size: size)
        let tableOpacity: Double = GardenScene.tableOpacity(camera: camera)
        let doorsVisible: Bool = GardenScene.gateZ - camera.z >= 0.2

        // Each image once per frame, and only those this frame draws.
        var names = Set(props.map(\.prop.sprite))
        if doorsVisible { names.insert(Self.doorSprite) }
        if tableOpacity > 0 { names.insert(Self.apronSprite) }
        var sprites = Sprites()
        FlowTiming.measure(.gardenResolve) {
            for name in names {
                sprites[name] = screen.resolve(Image(name))
            }
        }

        var scene = screen
        scene.translateBy(x: width / 2, y: height / 2)
        scene.rotate(by: .radians(camera.roll))
        scene.scaleBy(x: GardenScene.overscan, y: GardenScene.overscan)
        scene.translateBy(x: -width / 2, y: -height / 2)

        sky(scene)
        ground(screen)
        shade(scene)

        // Standing objects, far to near.
        var tableDrawn = tableOpacity <= 0
        var doorsDrawn = !doorsVisible
        for item in props {
            if !tableDrawn && item.prop.z < GardenScene.tableZ {
                table(screen: screen, scene: scene, sprites, opacity: tableOpacity)
                tableDrawn = true
            }
            if !doorsDrawn && item.prop.z <= GardenScene.archZ {
                doors(scene, sprites)
                doorsDrawn = true
            }
            guard let image = sprites[item.prop.sprite] else { continue }
            var faded = scene
            faded.opacity = item.opacity
            faded.draw(image, in: item.rect)
        }
        if !tableDrawn { table(screen: screen, scene: scene, sprites, opacity: tableOpacity) }
        if !doorsDrawn { doors(scene, sprites) }

        if arrival > 0 {
            // Nothing stands before the table any more. As in the match, the board is over the veil.
            arrivalVeil(screen)
            boardPicture(scene)
        }
        petals(scene)
        if flight == nil { warmUp(screen) }

        statusScrim(screen)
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

    /// Path and lawn in one fill. The shader wants the canvas' own space, so this takes the
    /// context without the camera roll; the filled area is rolled instead.
    private func ground(_ screen: GraphicsContext) {
        // The horizon is far above the screen when the camera looks down.
        let top: Double = max(-60, horizon)
        let area: Path = rolledArea([
            CGPoint(x: -60, y: top), CGPoint(x: width + 60, y: top),
            CGPoint(x: width + 60, y: height + 60), CGPoint(x: -60, y: height + 60),
        ])
        let floor: Shader = ShaderLibrary.gardenFloor(
            .image(Image("garden-floor")),
            cameraArgument, viewArgument(screen), lensArgument, tiltArgument,
            tileArgument(GardenAtlas.path), tileArgument(GardenAtlas.lawn),
            .float2(GardenAtlas.width, GardenAtlas.height))
        screen.fill(area, with: .shader(floor))
    }

    private var cameraArgument: Shader.Argument {
        .float4(camera.x, camera.y, camera.z, focal)
    }

    private func viewArgument(_ screen: GraphicsContext) -> Shader.Argument {
        let pixels: Double = GardenScene.overscan * max(1, Double(screen.environment.displayScale))
        return .float4(width, height, camera.centre * height, 1 / pixels)
    }

    private var lensArgument: Shader.Argument {
        let roll: Double = camera.roll
        let unused: Double = 0
        return .float4(cos(roll), sin(roll), GardenScene.overscan, unused)
    }

    private var tiltArgument: Shader.Argument {
        .float2(sin(camera.pitch), cos(camera.pitch))
    }

    private func tileArgument(_ tile: GardenAtlas.Tile) -> Shader.Argument {
        .float4(tile.x, tile.y, tile.width, tile.height)
    }

    /// Corners given in the level picture, as a shape in the canvas' own space.
    private func rolledArea(_ corners: [CGPoint]) -> Path {
        let points: [CGPoint] = corners.map { corner in
            let at = GardenScene.rolled(x: Double(corner.x), y: Double(corner.y), roll: camera.roll, size: size)
            return CGPoint(x: at.x, y: at.y)
        }
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        return path
    }

    /// Tree dapples on the ground, then a contact shadow under everything that stands on it.
    private func shade(_ context: GraphicsContext) {
        for patch in GardenScene.dapples {
            guard let p = project(patch.x, 0, patch.z), p.depth >= 0.6 else { continue }
            let rx: Double = patch.radius * focal / p.depth * 1.7
            soft(context, p.x, p.y, rx, rx * camera.y / p.depth * 0.9, Self.dappleShade)
        }
        let contact = Color(hex: 0x283824, opacity: 0.15)
        for prop in GardenScene.props where prop.z <= 40 {
            guard let p = project(prop.x, 0, prop.z), p.depth >= 0.6 else { continue }
            let k: Double = focal / p.depth
            let flat: Double = camera.y / p.depth * 0.6
            if prop.sprite.hasPrefix("garden-arch") {
                // An arch touches the ground at its two pillars.
                for side in [-1.0, 1.0] {
                    guard let foot = project(prop.x + side * 2.2, 0, prop.z) else { continue }
                    ellipse(context, foot.x, foot.y, 0.62 * k, 0.62 * k * flat, contact)
                }
            } else {
                let rx: Double = prop.w * 0.5 * k
                guard p.x + rx > -60, p.x - rx < width + 60 else { continue }
                ellipse(context, p.x + 0.08 * k, p.y, rx, rx * flat, contact)
            }
        }
    }

    // MARK: - Gate

    /// Both doors swing away from the viewer, drawn in vertical strips. The right door is the
    /// left one mirrored strip by strip, which keeps the scrollwork smooth.
    private func doors(_ context: GraphicsContext, _ sprites: Sprites) {
        guard let door = sprites[Self.doorSprite] else { return }
        let half = GardenScene.gateHalfWidth
        let angle = camera.gate * 1.75
        let strips = camera.gate > 0 ? 36 : 1  // a closed door is flat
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

    private func table(screen: GraphicsContext, scene: GraphicsContext, _ sprites: Sprites, opacity: Double) {
        let front: Double = GardenScene.tableFront
        let back: Double = GardenScene.tableBack
        let top: Double = GardenScene.tableTop
        let halfWidth: Double = GardenScene.tableHalfWidth
        guard let foot = project(0, 0, GardenScene.tableZ),
              let left = project(-halfWidth, top, front), let right = project(halfWidth, top, front),
              let farLeft = project(-halfWidth, top, back), let farRight = project(halfWidth, top, back)
        else { return }
        var context = scene
        context.opacity = opacity
        var flat = screen
        flat.opacity = opacity

        let shadow: Double = 2.5 * focal / foot.depth
        soft(context, foot.x + shadow * 0.04, foot.y, shadow, shadow * max(0.12, sin(camera.pitch)), Self.pedestalShade)
        pedestal(flat)
        if let apron = sprites[Self.apronSprite] {
            let edge: Double = 0.2 * focal / left.depth * cos(camera.pitch)
            context.draw(apron, in: CGRect(x: left.x, y: left.y, width: right.x - left.x, height: edge))
        }

        let area: Path = rolledArea([
            CGPoint(x: farLeft.x, y: farLeft.y), CGPoint(x: farRight.x, y: farRight.y),
            CGPoint(x: right.x, y: right.y), CGPoint(x: left.x, y: left.y),
        ])
        let surface: Shader = ShaderLibrary.gardenTableTop(
            .image(Image("garden-table")),
            cameraArgument, viewArgument(screen), lensArgument, tiltArgument,
            .float4(halfWidth, top, front, back))
        flat.fill(area, with: .shader(surface))

        boardShade(context)
        if arrival <= 0 { boardPicture(context) }
    }

    private func pedestal(_ screen: GraphicsContext) {
        guard let area = GardenScene.pedestalArea(camera: camera, size: size) else { return }
        let column: Shader = ShaderLibrary.gardenPedestal(
            .image(Image("garden-stone")),
            cameraArgument, viewArgument(screen), lensArgument, tiltArgument,
            .float(GardenScene.tableZ))
        let corners: [CGPoint] = [
            CGPoint(x: area.minX, y: area.minY), CGPoint(x: area.maxX, y: area.minY),
            CGPoint(x: area.maxX, y: area.maxY), CGPoint(x: area.minX, y: area.maxY),
        ]
        screen.fill(rolledArea(corners), with: .shader(column))
    }

    /// The joint around the 3D board that lies in the stone.
    private func boardShade(_ context: GraphicsContext) {
        let half = GardenScene.boardShadeHalfWidth
        var corners: [CGPoint] = []
        for (x, z) in [(-half, -half), (half, -half), (half, half), (-half, half)] {
            guard let p = project(x, GardenScene.tableTop, GardenScene.tableZ + z) else { return }
            corners.append(CGPoint(x: p.x, y: p.y))
        }
        var joint = Path()
        joint.addLines(corners)
        joint.closeSubpath()
        var blurred = context
        blurred.addFilter(.blur(radius: 3 * unit))
        blurred.fill(joint, with: .color(Color(hex: 0x3A3018, opacity: 0.5)))
    }

    /// Too faint and small to see. The first picture of the board a canvas draws holds up the screen for a
    /// moment, so that happens here and not in the flight.
    private func warmUp(_ screen: GraphicsContext) {
        guard let board else { return }
        var faint = screen
        faint.opacity = 0.004
        faint.draw(Image(decorative: board.image, scale: 1), in: CGRect(x: 0, y: 0, width: 2, height: 2))
    }

    private func boardPicture(_ context: GraphicsContext) {
        guard let board, let place = place(of: board) else { return }
        context.draw(Image(decorative: board.image, scale: 1), in: place)
    }

    /// Where the picture belongs. One from a place close by is moved and scaled to fit.
    private func place(of board: GardenBoard.Picture) -> CGRect? {
        let middle = (x: 0.0, y: GardenScene.boardSurface, z: GardenScene.tableZ)
        guard let here = project(middle.x, middle.y, middle.z),
              let there = GardenScene.project(x: middle.x, y: middle.y, z: middle.z, camera: board.camera, size: size)
        else { return nil }
        let scale = there.depth / here.depth * camera.focal / board.camera.focal
        return CGRect(x: here.x + (board.area.minX - there.x) * scale, y: here.y + (board.area.minY - there.y) * scale,
                      width: board.area.width * scale, height: board.area.height * scale)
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

    /// 0 until the camera has nearly reached the seat, 1 at the end.
    private var arrival: Double {
        veil == nil ? 0 : GardenMath.smoothstep(0.8, 1, GardenFlight.progress(at: flight))
    }

    /// The veil of `MatchView.matchBackdrop`, so that the match opens on the same picture.
    private func arrivalVeil(_ screen: GraphicsContext) {
        guard let veil else { return }
        // One after the other: SwiftUI gives a stack's opacity to each view in it.
        var context = screen
        context.opacity = arrival * MatchVeil.opacity
        let all = Path(CGRect(x: 0, y: 0, width: width, height: height))
        context.fill(all, with: .linearGradient(
            Gradient(colors: [veil.backgroundTop, veil.backgroundMid, veil.backgroundBottom]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: height)))
        context.fill(all, with: .radialGradient(
            Gradient(colors: [veil.ambientGlow.opacity(MatchVeil.glow), .clear]),
            center: CGPoint(x: width * MatchVeil.glowCentre.x, y: height * MatchVeil.glowCentre.y),
            startRadius: MatchVeil.glowRadii.lowerBound, endRadius: MatchVeil.glowRadii.upperBound))
    }

    // MARK: - Shapes

    private func soft(_ context: GraphicsContext, _ x: Double, _ y: Double,
                      _ rx: Double, _ ry: Double, _ shade: Gradient) {
        guard rx > 0, ry > 0, x + rx > -60, x - rx < width + 60, y - ry < height + 60 else { return }
        let radius: Double = 32
        var blob = context
        blob.translateBy(x: x, y: y)
        blob.scaleBy(x: rx / radius, y: ry / radius)
        blob.fill(Path(CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius)),
                  with: .radialGradient(shade, center: .zero, startRadius: 0, endRadius: radius))
    }

    private func ellipse(_ context: GraphicsContext, _ x: Double, _ y: Double,
                         _ rx: Double, _ ry: Double, _ color: Color) {
        context.fill(Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2)),
                     with: .color(color))
    }
}
