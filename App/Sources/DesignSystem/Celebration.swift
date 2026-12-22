import SwiftUI
import AppCore
import ChessCore

/// Triggers for the match screen's one-shot effects. Replaced whole for every new match.
struct MatchMoments: Equatable {
    /// Counts checks as they land.
    var checks = 0
    /// Counts checkmate flashes.
    var flashes = 0
    /// The move that ended the match has landed on the board.
    var finalLanding = false
}

// MARK: - Match screen

/// "CHECK" slams in with the check bell, holds 0.6 s and fades.
struct CheckStamp: View {
    let trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale: CGFloat = 1.6
    @State private var opacity: Double = 0

    var body: some View {
        Text("CHECK")
            .font(Typo.ceremony(24))
            .tracking(3)
            .foregroundStyle(Palette.loss)
            .padding(.horizontal, 16)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.parchment.opacity(0.92)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.loss, lineWidth: 2.5))
            .fixedSize()
            .rotationEffect(.degrees(-4))
            .shadow(color: Palette.loss.opacity(0.35), radius: 10, y: 3)
            .scaleEffect(scale)
            .opacity(opacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: trigger) { await stamp() }
    }

    @MainActor
    private func stamp() async {
        opacity = 0
        scale = reduceMotion ? 1 : 1.6
        guard trigger > 0 else { return }
        try? await Task.sleep(for: .seconds(SoundCues.checkDelay))
        guard !Task.isCancelled else { return }
        withAnimation(reduceMotion ? Motion.fade : Motion.pop) {
            scale = 1
            opacity = 1
        }
        try? await Task.sleep(for: .milliseconds(850))
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.25)) { opacity = 0 }
    }
}

/// A white flash over the whole match when the king falls.
struct FinishFlash: View {
    let trigger: Int
    @State private var opacity: Double = 0

    var body: some View {
        Color.white
            .opacity(opacity)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: trigger) { await flash() }
    }

    @MainActor
    private func flash() async {
        opacity = 0
        guard trigger > 0 else { return }
        withAnimation(.easeOut(duration: 0.05)) { opacity = 0.8 }
        try? await Task.sleep(for: .milliseconds(60))
        withAnimation(.easeOut(duration: 0.3)) { opacity = 0 }
    }
}

// MARK: - Result ceremony

/// Gold confetti from behind the emblem; removes itself after 1.6 s.
struct ConfettiBurst: View {
    @State private var start = Date()
    @State private var finished = false

    private static let pieces = ConfettiPiece.burst()
    private static let colors: [Color] = [Palette.gold, Palette.goldLight, Palette.goldPale, Palette.sage400, Palette.goldDeep]

    var body: some View {
        ZStack {
            if !finished {
                TimelineView(.animation) { timeline in
                    let t = max(0, timeline.date.timeIntervalSince(start))
                    Canvas { context, size in
                        Self.draw(at: t, in: context, size: size)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            start = Date()
            try? await Task.sleep(for: .seconds(ConfettiPiece.duration))
            finished = true
        }
    }

    private static func draw(at t: Double, in context: GraphicsContext, size: CGSize) {
        let origin = CGPoint(x: size.width * 0.5, y: size.height * 0.27)
        for piece in pieces {
            let offset = piece.offset(at: t)
            let w = piece.size * size.width
            // Tumbling: the strip narrows and widens as it spins.
            let h = w * 0.6 * max(0.15, abs(cos(piece.spin * t)))
            var layer = context
            layer.opacity = ConfettiPiece.opacity(at: t)
            layer.translateBy(x: origin.x + offset.x * size.width, y: origin.y + offset.y * size.width)
            layer.rotate(by: .radians(piece.spin * t))
            let rect = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
            layer.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(colors[piece.color % colors.count]))
        }
    }
}

/// Draws the title letter by letter as `progress` runs from 0 to 1.
struct LetterReveal: TextRenderer {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var count = 0
        for line in layout {
            for run in line { count += run.count }
        }
        let overlap = 3.0
        var index = 0
        for line in layout {
            for run in line {
                for glyph in run {
                    let t = min(1, max(0, (progress * (Double(count) + overlap) - Double(index)) / overlap))
                    var copy = context
                    copy.opacity = t
                    copy.translateBy(x: 0, y: (1 - t) * 14)
                    copy.draw(glyph)
                    index += 1
                }
            }
        }
    }
}

private struct StagedModifier: ViewModifier {
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        let moving = !shown && !reduceMotion
        content
            .opacity(shown ? 1 : 0)
            .offset(y: moving ? 18 : 0)
            .scaleEffect(moving ? 0.96 : 1)
            .onAppear {
                withAnimation(reduceMotion ? Motion.fade : Motion.hero.delay(delay)) { shown = true }
            }
    }
}

extension View {
    /// Rises in `delay` seconds after appearing (all at once with Reduce Motion).
    func staged(after delay: Double) -> some View { modifier(StagedModifier(delay: delay)) }
}

/// New rating and its change, counting up with ticks before the chip bounces.
struct RatingCountRow: View {
    let before: Int
    let after: Int
    let delay: Double

    @Environment(\.sound) private var sound
    @Environment(\.haptics) private var haptics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0
    @State private var bounce = false

    private var delta: Int { after - before }

    var body: some View {
        HStack(spacing: 8) {
            Text(Format.grouped(before + shown))
                .font(.system(size: 20, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Palette.ink)
            ZStack(alignment: .leading) {
                DeltaChip(delta: delta).hidden()
                DeltaChip(delta: shown, sign: delta)
            }
            .scaleEffect(bounce ? 1.22 : 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Format.grouped(after)), \(Format.deltaChip(delta))")
        .task { await count() }
    }

    @MainActor
    private func count() async {
        guard shown != delta else { return }
        try? await Task.sleep(for: .seconds(delay))
        let values = RatingCountUp.values(delta: delta)
        let pause = RatingCountUp.interval(delta: delta)
        for (index, value) in values.enumerated() {
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled else { return }
            shown = value
            sound?.play(.clockTick, pitch: 1 + Float(index) * (delta > 0 ? 0.03 : -0.02), gain: 0.5)
        }
        haptics?.play(.snap)
        guard !reduceMotion else { return }
        withAnimation(.easeOut(duration: 0.1)) { bounce = true }
        try? await Task.sleep(for: .milliseconds(100))
        withAnimation(Motion.pop) { bounce = false }
    }
}

/// The rank badge; when the tier went up it flips from the old badge to the new one with a chord.
struct RankUpBadge: View {
    let before: Int
    let after: Int
    var size: CGFloat = 70
    let delay: Double

    @Environment(\.sound) private var sound
    @Environment(\.haptics) private var haptics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flipped = false
    @State private var angle: Double = 0

    private var rankUp: Bool { RatingCountUp.isRankUp(before: before, after: after) }

    var body: some View {
        RankBadge(rank: Rank(rating: rankUp && !flipped ? before : after), size: size)
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            .task { await flip() }
    }

    @MainActor
    private func flip() async {
        guard rankUp, !flipped else { return }
        try? await Task.sleep(for: .seconds(delay))
        guard !Task.isCancelled else { return }
        if !reduceMotion {
            withAnimation(.easeIn(duration: 0.18)) { angle = 90 }
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
        }
        sound?.play(.promote)
        haptics?.play(.land(.queen))
        guard !reduceMotion else {
            withAnimation(Motion.fade) { flipped = true }
            return
        }
        flipped = true
        angle = -90
        // Let the edge-on frame commit before turning to the front.
        try? await Task.sleep(for: .milliseconds(20))
        withAnimation(Motion.pop) { angle = 0 }
    }
}

// MARK: - Draft

/// Extra reveal for Gold (sheen sweep, sparkles) and Prismatic (rainbow border and glow, pop) cards.
/// Silver cards are left alone. With Reduce Motion only the still border remains.
struct TierFlourish: ViewModifier {
    let tier: AugmentTier
    /// A reroll shows a new offer and plays again.
    let offer: AugmentID
    let revealed: Bool
    /// When this card's flip-in is done.
    let delay: Double
    var radius: CGFloat = 16

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep = false
    @State private var sparkle = false
    @State private var glow = false
    @State private var pop = false

    func body(content: Content) -> some View {
        content
            .overlay { decoration.allowsHitTesting(false).accessibilityHidden(true) }
            .background { halo.allowsHitTesting(false).accessibilityHidden(true) }
            .scaleEffect(pop ? 1.1 : 1)
            .task(id: revealed ? offer : nil) { await play() }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    @ViewBuilder
    private var decoration: some View {
        switch tier {
        case .silver:
            EmptyView()
        case .gold:
            if !reduceMotion {
                ZStack {
                    sheen
                    sparkles
                }
            }
        case .prismatic:
            ZStack {
                shape.strokeBorder(rainbow, lineWidth: 2.5)
                if !reduceMotion {
                    PrismaticSheen().mask { shape.strokeBorder(lineWidth: 6) }
                }
            }
        }
    }

    private var sheen: some View {
        GeometryReader { geo in
            LinearGradient(colors: [.white.opacity(0), .white.opacity(0.75), Palette.goldPale.opacity(0.5), .white.opacity(0)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: geo.size.width * 0.5, height: geo.size.height * 1.4)
                .rotationEffect(.degrees(18))
                .offset(x: geo.size.width * (sweep ? 1.4 : -0.9), y: -geo.size.height * 0.2)
        }
        .clipShape(shape)
    }

    private var sparkles: some View {
        GeometryReader { geo in
            star(14).position(x: geo.size.width * 0.14, y: geo.size.height * 0.10)
            star(10).position(x: geo.size.width * 0.86, y: geo.size.height * 0.46)
            star(12).position(x: geo.size.width * 0.20, y: geo.size.height * 0.80)
        }
    }

    private func star(_ size: CGFloat) -> some View {
        Image(systemName: "sparkle")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(Palette.goldLight)
            .scaleEffect(sparkle ? 1 : 0.1)
            .opacity(sparkle ? 1 : 0)
    }

    @ViewBuilder
    private var halo: some View {
        if tier == .prismatic {
            shape.fill(rainbow)
                .padding(-4)
                .blur(radius: 12)
                .opacity(glow ? 0.85 : 0.3)
        }
    }

    private var rainbow: AngularGradient {
        AngularGradient(colors: [Color(hex: 0xF29CC6), Color(hex: 0xA9B2F5), Color(hex: 0x8FDCC6),
                                 Color(hex: 0xF3D27C), Color(hex: 0xF29CC6)], center: .center)
    }

    @MainActor
    private func play() async {
        sweep = false
        sparkle = false
        glow = false
        pop = false
        guard revealed, !reduceMotion, tier != .silver else { return }
        try? await Task.sleep(for: .seconds(delay))
        guard !Task.isCancelled else { return }
        if tier == .prismatic {
            // An odd, finite count ends on the lit state.
            withAnimation(.easeInOut(duration: 0.7).repeatCount(5, autoreverses: true)) { glow = true }
            withAnimation(.easeOut(duration: 0.12)) { pop = true }
            try? await Task.sleep(for: .milliseconds(130))
            withAnimation(Motion.pop) { pop = false }
        } else {
            withAnimation(.easeInOut(duration: 0.7)) { sweep = true }
            withAnimation(Motion.pop.delay(0.15)) { sparkle = true }
            try? await Task.sleep(for: .milliseconds(750))
            withAnimation(.easeOut(duration: 0.35)) { sparkle = false }
        }
    }
}

// MARK: - Win streak

/// "3 win streak"; the flame flares once when the streak has grown since the player last saw it.
struct WinStreakLabel: View {
    let streak: Int
    let pulses: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flare = false

    var body: some View {
        Label {
            Text("\(streak) win streak")
        } icon: {
            Image(systemName: "flame.fill")
                .scaleEffect(flare ? 1.6 : 1, anchor: .bottom)
                .shadow(color: Color.orange.opacity(flare ? 0.9 : 0), radius: 8)
        }
        .symbolRenderingMode(.multicolor)
        .labelStyle(ButtonLabelStyle())
        .task(id: pulses) { await play() }
    }

    @MainActor
    private func play() async {
        guard pulses, !reduceMotion else { return }
        for _ in 0..<2 {
            withAnimation(Motion.pop) { flare = true }
            try? await Task.sleep(for: .milliseconds(260))
            withAnimation(Motion.settle) { flare = false }
            try? await Task.sleep(for: .milliseconds(320))
        }
    }
}

// MARK: - Result backdrop

/// Softens the live board while the result shows over it; the pieces stay readable as shapes.
struct ResultBackdrop: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        content.blur(radius: active ? 5 : 0)
    }
}

/// Feathered parchment behind text that sits directly on the dimmed board.
struct SoftPanel: View {
    /// How far the panel reaches past the text.
    var spread: CGFloat = 20

    var body: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(Palette.parchmentTop.opacity(0.95))
            .padding(-spread)
            .blur(radius: 7)
            .accessibilityHidden(true)
    }
}
