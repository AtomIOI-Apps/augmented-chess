import SwiftUI
import AppCore
import ChessCore

/// S10: augment detail as a native sheet. Swipes to the left and right go through the cards it was opened from.
struct AugmentDetailSheet: View {
    let cards: [AugmentInfo]
    /// Only where no match lies underneath: the player has a 3D board of its own.
    let showsLoop: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.hapticsOn) private var hapticsOn
    @State private var scrolled: String?
    /// The card that came to rest last. Its 3D board stays until another card does.
    @State private var settled: String

    init(info: AugmentInfo, among cards: [AugmentInfo] = [], showsLoop: Bool = false) {
        self.cards = cards.contains(info) ? cards : [info]
        self.showsLoop = showsLoop
        _scrolled = State(initialValue: info.id)
        _settled = State(initialValue: info.id)
    }

    private var place: Int { cards.firstIndex { $0.id == scrolled } ?? 0 }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(cards) { info in
                    AugmentDetailPage(info: info, showsLoop: showsLoop, isCurrent: info.id == settled)
                        .containerRelativeFrame(.horizontal)
                        .accessibilityHidden(info.id != scrolled)
                        .id(info.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $scrolled, anchor: .center)
        .scrollDisabled(cards.count < 2)
        .onScrollPhaseChange { _, phase in
            if phase == .idle, let scrolled { settled = scrolled }
        }
        .ignoresSafeArea(edges: .bottom)
        .overlay(alignment: .topLeading) {
            if cards.count > 1 { counter }
        }
        .overlay(alignment: .topTrailing) {
            GlassIconButton(systemImage: "xmark", tint: Palette.ink2, size: 38) { dismiss() }
                .padding(16)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("closeSheet")
        }
        .sensoryFeedback(.selection, trigger: settled) { _, _ in hapticsOn }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.parchment)
        .presentationCornerRadius(34)
    }

    private var counter: some View {
        Text("\(place + 1) of \(cards.count)")
            .font(.system(size: 14, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(Palette.ink2)
            .frame(height: 38)
            .padding(.leading, 22)
            .padding(.top, 16)
            .accessibilityLabel("Card \(place + 1) of \(cards.count)")
            .accessibilityAdjustableAction { direction in
                let next = place + (direction == .increment ? 1 : -1)
                guard cards.indices.contains(next) else { return }
                withAnimation(reduceMotion ? nil : Motion.settle) { scrolled = cards[next].id }
                settled = cards[next].id
            }
            .accessibilityIdentifier("detailCounter")
    }
}

private struct AugmentDetailPage: View {
    let info: AugmentInfo
    let showsLoop: Bool
    let isCurrent: Bool
    @Environment(AppStore.self) private var store
    @State private var glow = false

    var body: some View {
        let player = showsLoop ? AugmentLoopView(card: info.id, isActive: isCurrent) : nil
        // Smaller art keeps the whole player on the first screen.
        let artScale: CGFloat = player == nil ? 1 : 0.5
        ScrollView {
            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [glowColor.opacity(0.75), glowColor.opacity(0)], center: .center,
                                             startRadius: 10, endRadius: 110))
                        .frame(width: 220, height: 220)
                        .scaleEffect(glow ? 1.06 : 0.94)
                    AugmentArt(info: info)
                        .frame(width: 156, height: 146)
                        .offset(y: glow ? -3 : 3)
                }
                .scaleEffect(artScale)
                .frame(height: 180 * artScale)
                .padding(.top, 14)

                TierBadge(tier: info.tier)
                Text(info.name)
                    .font(Typo.title(31))
                    .foregroundStyle(Palette.titleInk)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("detailTitle")
                HStack(spacing: 6) {
                    ArchetypeIcon(archetype: info.archetype, size: 14)
                        .foregroundStyle(Palette.ink2)
                    Text(info.archetype.title)
                }
                .font(.subheadline)
                .foregroundStyle(Palette.ink2)
                if let player { player.padding(.top, 4) }
                Text(info.rules)
                    .font(.system(size: 17))
                    .foregroundStyle(Color(hex: 0x3D392F))
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .padding(.horizontal, 26)
                    .padding(.top, 6)

                HStack(spacing: 14) {
                    if let spec = AugmentDiagram.diagram(for: info.id) {
                        AugmentDiagram(spec: spec).frame(width: 150, height: 94)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("How it plays").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink)
                        Text(info.howItPlays).font(.system(size: 14)).foregroundStyle(Palette.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .cardSurface(radius: 20)
                .padding(.horizontal, 18)
                .padding(.top, 10)

                statsRow
                    .padding(.horizontal, 18)
                    .padding(.bottom, 52)
            }
        }
        .scrollIndicators(.hidden)
        .onAppear {
            withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) { glow = true }
        }
    }

    private var glowColor: Color {
        switch info.tier {
        case .silver: Color(hex: 0xE3E7EC)
        case .gold: Color(hex: 0xF6D68C)
        case .prismatic: Color(hex: 0xE9D4F4)
        }
    }

    private var statsRow: some View {
        let picked = store.matches.filter { $0.playerAugments.contains(info.id) }
        let wins = picked.filter { $0.result == .win }.count
        let rate = picked.isEmpty ? "\u{2014}" : Format.percent(Double(wins) / Double(picked.count))
        let stages = info.stages.map(String.init).joined(separator: " · ")
        return HStack(spacing: 0) {
            stat("Picked", "\(picked.count)\u{00D7}", Palette.ink)
            Rectangle().fill(Palette.divider).frame(width: 1, height: 34)
            stat("Win rate", rate, picked.isEmpty ? Palette.ink : (wins * 2 >= picked.count ? Palette.success : Palette.loss))
            Rectangle().fill(Palette.divider).frame(width: 1, height: 34)
            stat("Offered at", "Stage \(stages)", Palette.ink, small: true)
        }
        .padding(.vertical, 12)
        .cardSurface(radius: 20)
    }

    private func stat(_ title: String, _ value: String, _ color: Color, small: Bool = false) -> some View {
        VStack(spacing: 3) {
            Text(title).font(.system(size: 12.5)).foregroundStyle(Palette.ink2)
            Text(value).font(.system(size: small ? 15 : 19, weight: .semibold)).monospacedDigit().foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Tiny 8×5 board with an animated move path.
struct AugmentDiagram: View {
    struct Sq: Hashable {
        let f: Int
        let r: Int
    }

    struct Spec {
        var pieces: [(glyph: String, at: Sq, enemy: Bool)]
        var paths: [[Sq]]
        var dots: [Sq]
    }

    let spec: Spec
    @State private var progress: CGFloat = 0

    static func diagram(for id: String) -> Spec? {
        switch id {
        case "ricochetBishops":
            Spec(pieces: [("\u{2657}", Sq(f: 2, r: 0), false)],
                 paths: [[Sq(f: 2, r: 0), Sq(f: 1, r: 1), Sq(f: 0, r: 2), Sq(f: 1, r: 3), Sq(f: 2, r: 4)]],
                 dots: [Sq(f: 1, r: 1), Sq(f: 0, r: 2), Sq(f: 1, r: 3), Sq(f: 2, r: 4)])
        case "forwardMarch":
            Spec(pieces: [("\u{2659}", Sq(f: 4, r: 1), false), ("\u{265E}\u{FE0E}", Sq(f: 4, r: 2), true)],
                 paths: [[Sq(f: 4, r: 1), Sq(f: 4, r: 2)]], dots: [Sq(f: 3, r: 2), Sq(f: 5, r: 2)])
        case "knightlyMajesty":
            Spec(pieces: [("\u{2655}", Sq(f: 3, r: 1), false)], paths: [],
                 dots: [Sq(f: 2, r: 3), Sq(f: 4, r: 3), Sq(f: 1, r: 2), Sq(f: 5, r: 2), Sq(f: 1, r: 0), Sq(f: 5, r: 0)])
        case "flankGuard":
            Spec(pieces: [("\u{2656}", Sq(f: 0, r: 0), false), ("\u{2658}", Sq(f: 1, r: 0), false)],
                 paths: [[Sq(f: 0, r: 0), Sq(f: 1, r: 1), Sq(f: 2, r: 0), Sq(f: 4, r: 0)]],
                 dots: [Sq(f: 2, r: 0), Sq(f: 3, r: 0), Sq(f: 4, r: 0)])
        case "ascendedMonarch":
            Spec(pieces: [("\u{2654}", Sq(f: 4, r: 2), false)], paths: [],
                 dots: [Sq(f: 2, r: 0), Sq(f: 4, r: 0), Sq(f: 6, r: 0), Sq(f: 2, r: 2), Sq(f: 6, r: 2), Sq(f: 2, r: 4), Sq(f: 4, r: 4), Sq(f: 6, r: 4)])
        case "twinStep":
            Spec(pieces: [("\u{2659}", Sq(f: 3, r: 1), false), ("\u{2659}", Sq(f: 4, r: 1), false)],
                 paths: [[Sq(f: 3, r: 1), Sq(f: 3, r: 3)], [Sq(f: 4, r: 1), Sq(f: 4, r: 3)]],
                 dots: [Sq(f: 3, r: 3), Sq(f: 4, r: 3)])
        default:
            nil
        }
    }

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width / 8, g.size.height / 5)
            let center = { (q: Sq) in CGPoint(x: (CGFloat(q.f) + 0.5) * s, y: (4 - CGFloat(q.r) + 0.5) * s) }
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    for f in 0..<8 {
                        for r in 0..<5 {
                            let rect = CGRect(x: CGFloat(f) * s, y: CGFloat(4 - r) * s, width: s, height: s)
                            ctx.fill(Path(rect), with: .color((f + r) % 2 == 0 ? Color(hex: 0xA8B28F) : Color(hex: 0xF1E3C9)))
                        }
                    }
                }
                ForEach(spec.paths.indices, id: \.self) { i in
                    Path { p in
                        let pts = spec.paths[i].map(center)
                        guard let first = pts.first else { return }
                        p.move(to: first)
                        for pt in pts.dropFirst() { p.addLine(to: pt) }
                    }
                    .trim(from: 0, to: progress)
                    .stroke(Palette.teal, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [4, 3]))
                }
                ForEach(spec.dots, id: \.self) { q in
                    Circle().fill(Palette.teal.opacity(0.85)).frame(width: s * 0.28, height: s * 0.28)
                        .position(center(q))
                }
                ForEach(spec.pieces.indices, id: \.self) { i in
                    let piece = spec.pieces[i]
                    Text(piece.glyph)
                        .font(.system(size: s * 0.82))
                        .foregroundStyle(piece.enemy ? Color(hex: 0x2F2C27) : Palette.ink)
                        .shadow(color: .white.opacity(0.8), radius: 0.5)
                        .position(center(piece.at))
                }
            }
            .frame(width: s * 8, height: s * 5)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: false).delay(0.3)) { progress = 1 }
        }
        .accessibilityHidden(true)
    }
}
