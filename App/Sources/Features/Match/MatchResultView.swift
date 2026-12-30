import SwiftUI
import AppCore
import ChessCore

/// End-of-match ceremony screen: outcome banner, match summary pills, ranked rating card
/// (from `controller.recordedMatch`), optional augment drawer (when enabled), and actions.
struct MatchResultView: View {
    let controller: MatchController
    /// It was on the screen when the app was closed: no ceremony again.
    var returns = false
    var playAgainTitle = "Play Again"
    /// Set after an online game.
    var rematch: OnlineRematchState? = nil
    let onPlayAgain: () -> Void
    let onHome: () -> Void
    var onReview: (() -> Void)? = nil

    @Environment(AppStore.self) private var store
    @Environment(\.haptics) private var haptics
    @State private var showAugments = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var titleProgress: Double = 0
    @State private var laurelProgress: CGFloat = 0
    @State private var barFilled = false

    private var record: MatchRecord? { controller.recordedMatch }
    private var mode: GameMode { record?.mode ?? controller.setup.mode }
    private var result: MatchResult { record?.result ?? controller.matchResult ?? .draw }
    private var endReason: EndReason { record?.endReason ?? controller.endReason ?? .kingCaptured }
    private var turns: Int { record?.turns ?? controller.state.fullTurnsCompleted }
    private var durationSeconds: Int {
        record?.durationSeconds ?? max(0, Int(Date().timeIntervalSince(controller.startTime)))
    }

    private var tone: CeremonyTone {
        if controller.isPassAndPlay {
            return controller.winnerColor != nil ? .win : .draw
        }
        switch result {
        case .win: return .win
        case .loss: return .loss
        case .draw: return .draw
        }
    }

    private var isOnline: Bool { controller.setup.opponentKind == .remote }

    private var headline: String {
        if isOnline { return OnlineMatchCopy.headline(result) }
        if controller.isPassAndPlay {
            if let winner = controller.winnerColor {
                return "\(controller.playerName(for: winner)) Wins!"
            }
            return "DRAW"
        }
        switch result {
        case .win: return "VICTORY!"
        case .loss: return "DEFEAT"
        case .draw: return "DRAW"
        }
    }

    private var matchupSubtitle: String {
        if isOnline, endReason == .abandoned {
            return OnlineMatchCopy.awayEnding(result, friend: controller.setup.opponentName)
        }
        if isOnline { return OnlineMatchCopy.subtitle(endReason, timeControl: controller.setup.timeControl) }
        if controller.isPassAndPlay {
            return "\(controller.setup.playerName) vs \(controller.setup.opponentName)"
        }
        return "\(mode.title) · vs \(controller.setup.opponentName)"
    }

    private var playerAugments: [AugmentInfo] {
        (record?.playerAugments ?? []).compactMap(AugmentLibrary.info)
    }

    private var opponentAugments: [AugmentInfo] {
        (record?.opponentAugments ?? []).compactMap(AugmentLibrary.info)
    }

    private var showAugmentsDrawer: Bool {
        AppFeatures.augmentDrafts && (!playerAugments.isEmpty || !opponentAugments.isEmpty)
    }

    var body: some View {
        ZStack {
            boardScrim

            if tone == .win, !reduceMotion, !returns {
                ConfettiBurst().zIndex(1)
            }

            // The buttons sit below the scroll view, not over it: nothing can show behind them.
            VStack(spacing: 0) {
                ScrollView {
                    ceremonyContent
                }
                .scrollIndicators(.hidden)
                .mask { scrollFade.ignoresSafeArea(edges: .top) }

                actionButtons
                    .staged(after: delay(.buttons))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if controller.recordedMatch == nil {
                controller.recordIfFinished(into: store)
            }
            startCeremony()
        }
        .onChange(of: appeared) { _, shown in
            guard shown, !returns else { return }
            switch tone {
            case .win: haptics?.play(.win)
            case .loss: haptics?.play(.loss)
            case .draw: haptics?.play(.land(.knight))
            }
        }
    }

    private var ceremonyContent: some View {
        VStack(spacing: 10) {
            wordmark

            emblem
                .scaleEffect(appeared || reduceMotion ? 1 : (isLoss ? 0.88 : 1.7))
                .opacity(appeared ? 1 : 0)

            ceremonyHeader
                .staged(after: delay(.title))

            statPills
                .staged(after: delay(.pills))

            if let record, record.mode == .ranked,
               let before = record.ratingBefore,
               let after = record.ratingAfter {
                rankedCard(before: before, after: after)
                    .staged(after: delay(.rating))
            }

            if showAugmentsDrawer {
                augmentsDrawer
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, Self.fadeHeight + 2)
    }

    private static let fadeHeight: CGFloat = 22

    /// Scrolled content fades out just above the buttons; at the end of the scroll nothing is faded.
    private var scrollFade: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color.black)
            LinearGradient(colors: [Color.black, Color.black.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: Self.fadeHeight)
        }
    }

    /// Light on the darkened board; the tight shadow keeps the thin letters readable over pale squares.
    private var wordmark: some View {
        Wordmark(size: 18, tint: Palette.parchmentTop)
            .shadow(color: Color(hex: 0x1C160E).opacity(0.7), radius: 2, y: 1)
    }

    // MARK: - Ceremony

    private var isLoss: Bool { tone == .loss }

    private func delay(_ part: ResultCeremony.Part) -> Double { ResultCeremony.delay(part, loss: isLoss) }

    /// Darkens the live board, which `MatchView` blurs (`ResultBackdrop`). The glow stays around the crown.
    private var boardScrim: some View {
        ZStack {
            Color(hex: 0x1C160E).opacity(tone.dim)
            RadialGradient(colors: [tone.backgroundGlow.opacity(0.28), tone.backgroundGlow.opacity(0)],
                           center: UnitPoint(x: 0.5, y: 0.22), startRadius: 20, endRadius: 120)
        }
        .ignoresSafeArea()
    }

    private func startCeremony() {
        guard !reduceMotion, !returns else {
            titleProgress = 1
            laurelProgress = 1
            barFilled = true
            withAnimation(Motion.fade) { appeared = true }
            return
        }
        withAnimation(isLoss ? .easeOut(duration: 0.6) : Motion.pop) { appeared = true }
        withAnimation(.linear(duration: isLoss ? 0.7 : 0.45).delay(delay(.title))) { titleProgress = 1 }
        withAnimation(.easeOut(duration: isLoss ? 0.9 : 0.6).delay(delay(.laurel))) { laurelProgress = 1 }
        withAnimation(.easeOut(duration: RatingCountUp.duration).delay(delay(.bar))) { barFilled = true }
    }

    /// Reveals the wreath from its foot up both sides.
    private var laurelMask: some View {
        ZStack {
            laurelArc
            laurelArc.scaleEffect(x: -1, y: 1)
        }
    }

    private var laurelArc: some View {
        Circle()
            .trim(from: 0, to: laurelProgress * 0.5)
            .stroke(Color.black, style: StrokeStyle(lineWidth: 100))
            .frame(width: 100, height: 100)
            .rotationEffect(.degrees(90))
    }

    private var emblem: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [tone.glowColor.opacity(0.55), .clear],
                                     center: .center, startRadius: 8, endRadius: 68))
                .frame(width: 136, height: 136)
            LaurelWreath(colors: tone.wreathColors)
                .frame(width: 142, height: 118)
                .mask { laurelMask }
                .offset(y: 4)
            CrownGlyph(fill: tone.crownFill, stroke: tone.crownStroke, shadow: tone.crownShadow)
                .frame(width: 54, height: 38)
        }
        .frame(height: 122)
        .accessibilityHidden(true)
    }

    private var ceremonyHeader: some View {
        VStack(spacing: 6) {
            DiamondRule(width: 200, color: tone.ruleColor, diamondFill: tone.crownFill)
            Text(headline)
                .font(Typo.ceremony(controller.isPassAndPlay && controller.winnerColor != nil ? 34 : 40))
                .tracking(controller.isPassAndPlay && controller.winnerColor != nil ? 1.0 : 2.6)
                .foregroundStyle(tone.titleGradient)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.62)
                .textRenderer(LetterReveal(progress: titleProgress))
                .accessibilityIdentifier("resultTitle")
            DiamondRule(width: 200, color: tone.ruleColor, diamondFill: tone.crownFill)
            Text(matchupSubtitle)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Palette.ink2)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .cardSurface(.ivory)
    }

    // MARK: - Summary pills

    private var statPills: some View {
        HStack(spacing: 8) {
            summaryPill(systemImage: endReasonIcon, text: endReason.chip)
            summaryPill(systemImage: "arrow.triangle.2.circlepath", text: Format.turns(turns))
            summaryPill(systemImage: "clock", text: Format.duration(seconds: durationSeconds))
        }
    }

    private var endReasonIcon: String {
        switch endReason {
        case .checkmate, .kingCaptured: "crown.fill"
        case .sixfoldCheck: "bolt.fill"
        case .timeout: "hourglass"
        case .resignation: "flag.fill"
        case .abandoned: "wifi.slash"
        case .drawAgreed, .stalemate, .moveLimit, .repetition, .fiftyMoves, .insufficientMaterial, .timeoutDraw:
            "equal.circle.fill"
        }
    }

    private func summaryPill(systemImage: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.goldDeep)
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 11)
        .frame(height: 34)
        .background(Capsule().fill(Color(hex: 0xFCFAF6)))
        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 0.9))
        .shadow(color: Palette.shadow.opacity(0.08), radius: 6, y: 3)
    }

    // MARK: - Ranked standing card

    private func rankedCard(before: Int, after: Int) -> some View {
        let rank = Rank(rating: after)
        let countDelay = delay(.rating) + 0.25
        let barStart = RatingCountUp.barStart(before: before, after: after)
        return VStack(spacing: 10) {
            HStack(spacing: 14) {
                RankUpBadge(before: before, after: after, size: 70,
                            delay: countDelay + RatingCountUp.duration + 0.15)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ranked Standing").capsStyle()
                    Text(rank.title)
                        .font(Typo.title(24))
                        .foregroundStyle(Palette.titleInk)
                    RatingCountRow(before: before, after: after, delay: countDelay)
                }
                Spacer(minLength: 0)
            }

            RatingBar(progress: barFilled ? rank.progress : barStart, height: 12)

            HStack {
                Text(Format.grouped(rank.divisionFloor))
                Spacer()
                if let next = rank.next, let nextFloor = rank.nextFloor {
                    Text("\(max(0, nextFloor - after)) to \(next.title)")
                        .foregroundStyle(Palette.sage700)
                        .fontWeight(.semibold)
                } else {
                    Text("Top Tier")
                        .foregroundStyle(Palette.goldDeep)
                        .fontWeight(.semibold)
                }
                Spacer()
                if let nextFloor = rank.nextFloor {
                    Text(Format.grouped(nextFloor))
                }
            }
            .font(.caption)
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .cardSurface(.ivory)
    }

    // MARK: - Expandable augments drawer (Phase 4 / D1 gated)

    private var augmentsDrawer: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.25)) { showAugments.toggle() }
            } label: {
                HStack {
                    Label("Match Details & Augments", systemImage: "sparkles")
                        .labelStyle(ButtonLabelStyle(iconColor: Palette.goldDeep))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.ink2)
                        .rotationEffect(.degrees(showAugments ? 180 : 0))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showAugments {
                Divider().overlay(Palette.divider).padding(.horizontal, 16)
                VStack(alignment: .leading, spacing: 14) {
                    if !playerAugments.isEmpty {
                        augmentGroup(title: controller.setup.playerName, items: playerAugments)
                    }
                    if !opponentAugments.isEmpty {
                        augmentGroup(title: controller.setup.opponentName, items: opponentAugments)
                    }
                }
                .padding(16)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .cardSurface(.ivory)
    }

    private func augmentGroup(title: String, items: [AugmentInfo]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).capsStyle()
            ForEach(items) { info in
                HStack(spacing: 12) {
                    AugmentArt(info: info)
                        .frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.ink)
                        Text(info.cardText)
                            .font(.caption)
                            .foregroundStyle(Palette.ink2)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    TierGem(tier: info.tier, size: 17)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.field))
            }
        }
    }

    // MARK: - Actions

    private var actionButtons: some View {
        VStack(spacing: 10) {
            if let note = rematch?.note {
                Text(note)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .cardSurface(radius: 16)
                    .accessibilityIdentifier("rematchNote")
            }
            Button(action: onPlayAgain) {
                Label(rematch?.button ?? playAgainTitle,
                      systemImage: controller.setup.mode == .ranked ? "arrow.right" : "arrow.counterclockwise")
                    .labelStyle(ButtonLabelStyle())
            }
            .buttonStyle(.primary)
            .disabled(rematch?.enabled == false)
            .opacity(rematch?.enabled == false ? 0.55 : 1)
            .accessibilityIdentifier("playAgain")

            if let onReview {
                HStack(spacing: 10) {
                    Button("Review", action: onReview)
                        .buttonStyle(.secondary)
                        .accessibilityIdentifier("resultReview")
                    Button(rematch == nil ? "Home" : "Back to Play", action: onHome)
                        .buttonStyle(.secondary)
                        .accessibilityIdentifier("resultHome")
                }
            } else {
                Button(rematch == nil ? "Home" : "Back to Play", action: onHome)
                    .buttonStyle(.secondary)
                    .accessibilityIdentifier("resultHome")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background {
            LinearGradient(colors: [Color(hex: 0x1C160E).opacity(0), Color(hex: 0x1C160E).opacity(0.4)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }
}

private enum CeremonyTone {
    case win, loss, draw

    var wreathColors: [Color] {
        switch self {
        case .win: [Color(hex: 0xF6DD9C), Color(hex: 0xD2A552), Color(hex: 0xA97F38)]
        case .loss: [Color(hex: 0xDFE3E8), Color(hex: 0xB3B9C2), Color(hex: 0x868D96)]
        case .draw: [Palette.sage400, Palette.sage600, Palette.sage700]
        }
    }

    var crownFill: LinearGradient {
        switch self {
        case .win:
            Gradients.gold
        case .loss:
            LinearGradient(colors: [Color(hex: 0xECEEF1), Color(hex: 0xB5BCC5), Color(hex: 0x838A94)],
                           startPoint: .top, endPoint: .bottom)
        case .draw:
            LinearGradient(colors: [Color(hex: 0xA7C0AA), Palette.sage600, Palette.sage700],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    var crownStroke: Color {
        switch self {
        case .win: Color(hex: 0xA97F38)
        case .loss: Color(hex: 0x7A8089)
        case .draw: Palette.sage900.opacity(0.65)
        }
    }

    var crownShadow: Color {
        switch self {
        case .win: Palette.goldDeep.opacity(0.32)
        case .loss: Color(hex: 0x5B6068).opacity(0.24)
        case .draw: Palette.sage900.opacity(0.24)
        }
    }

    var titleGradient: LinearGradient {
        switch self {
        case .win:
            Gradients.goldText
        case .loss:
            LinearGradient(colors: [Color(hex: 0x8F959E), Color(hex: 0x6E7378), Color(hex: 0x52575C)],
                           startPoint: .top, endPoint: .bottom)
        case .draw:
            LinearGradient(colors: [Palette.sage500, Palette.sage700, Palette.sage900],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    var ruleColor: Color {
        switch self {
        case .win: Palette.gold
        case .loss: Color(hex: 0xB4BAC3)
        case .draw: Palette.sage500
        }
    }

    var glowColor: Color {
        switch self {
        case .win: Palette.goldPale
        case .loss: Color(hex: 0xDCE0E6)
        case .draw: Palette.sageTint
        }
    }

    /// How much the board behind the ceremony darkens.
    var dim: Double {
        switch self {
        case .win: 0.44
        case .loss: 0.56
        case .draw: 0.48
        }
    }

    var backgroundGlow: Color {
        switch self {
        case .win: Color(hex: 0xFFF9E6)
        case .loss: Color(hex: 0xF7F8FA)
        case .draw: Color(hex: 0xF4F8F2)
        }
    }
}
