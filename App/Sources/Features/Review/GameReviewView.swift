import SwiftUI
import AppCore
import ChessCore

/// Read-only playback of a finished game in 3D or 2D, reachable from the result screen and History.
struct GameReviewView: View {
    let record: MatchRecord
    var backButtonTitle: String = "Back"
    let onClose: () -> Void

    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum LoadState {
        case loading
        case ready(GameReview)
        case unavailable(String)
    }

    @State private var state: LoadState = .loading
    @State private var inspectedAugment: AugmentInfo?
    @State private var boardReady = false

    var body: some View {
        Group {
            switch state {
            case .loading:
                loadingView
            case .ready(let review):
                reviewBody(review)
            case .unavailable(let message):
                unavailableView(message: message)
            }
        }
        .task(id: record.id) {
            await loadGame()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, case .ready(let review) = state {
                review.stop()
            }
        }
        .onChange(of: reduceMotion) { _, reduced in
            if case .ready(let review) = state {
                review.reduceMotion = reduced
            }
        }
        .onDisappear {
            if case .ready(let review) = state {
                review.stop()
            }
        }
        .sheet(item: $inspectedAugment) { info in
            // Never mount a second 3D board inside the sheet while the review board is alive.
            AugmentDetailSheet(info: info, showsLoop: false)
        }
    }

    // MARK: - Loading

    private func loadGame() async {
        let archive = store.archive
        let playerName = store.profile.name
        let initialView = store.profile.boardView
        let missingMessage = store.missingMoves(of: record)

        switch await archive.file(for: record.id) {
        case .failure(let problem):
            state = .unavailable(problem == .missing ? missingMessage : problem.message)
        case .success(let file):
            switch await ReviewGame.load(file, record: record, playerName: playerName) {
            case .failure(let problem):
                state = .unavailable(problem.message)
            case .success(let game):
                state = .ready(GameReview(game: game, boardView: initialView, reduceMotion: reduceMotion))
            }
        }
    }

    private var loadingView: some View {
        ZStack {
            FlatGround()
            ProgressView()
                .tint(.white)
        }
    }

    // MARK: - Review Screen

    private func reviewBody(_ review: GameReview) -> some View {
        let snapshot = makeSnapshot(for: review)
        let isTopDown = review.boardView == .topDown

        return ZStack {
            if isTopDown {
                FlatGround()
            } else {
                ChessBoard3DView(
                    snapshot: snapshot,
                    onTap: { _ in },
                    onReady: { boardReady = true },
                    revealed: true,
                    dealsIn: false
                )
                .ignoresSafeArea()
            }

            VStack(spacing: 8) {
                topBar(review)
                    .padding(.horizontal, 12)
                    .padding(.top, 4)

                playerStrip(review, color: review.topColor)
                    .padding(.horizontal, 12)

                if isTopDown {
                    Spacer(minLength: 4)
                    ChessBoard2DView(
                        snapshot: snapshot,
                        onTap: { _ in },
                        onReady: { boardReady = true },
                        revealed: true,
                        dealsIn: false
                    )
                    .padding(.horizontal, 12)
                    Spacer(minLength: 4)
                } else {
                    Spacer(minLength: 0)
                }

                playerStrip(review, color: review.bottomColor)
                    .padding(.horizontal, 12)

                bottomPanel(review)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
            }
        }
        .onChange(of: review.stepSequence) { _, _ in
            AccessibilityNotification.Announcement(review.spokenStep).post()
        }
    }

    private func makeSnapshot(for review: GameReview) -> BoardSnapshot {
        BoardSnapshot(
            matchID: review.matchID,
            projection: review.projection,
            hints: .empty,
            orientation: review.orientation,
            boardView: review.boardView,
            boardTheme: store.profile.boardTheme,
            pieceTheme: store.profile.pieceTheme,
            animations: store.profile.animations,
            fastMoves: false,
            draftReveal: nil,
            batch: review.effectBatch,
            finish: nil,
            drawn: review.drawnBoard,
            spokenState: review.spokenStep,
            setsPosition: review.setsPosition
        )
    }

    // MARK: - Top Bar

    private func topBar(_ review: GameReview) -> some View {
        HStack(spacing: 8) {
            GlassIconButton(systemImage: "chevron.left", label: "Back", size: 36) {
                review.stop()
                onClose()
            }
            .accessibilityIdentifier("reviewClose")

            VStack(spacing: 1) {
                Text(review.game.title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.titleInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(review.counterText)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.ink2)
                    .monospacedDigit()
                    .lineLimit(1)
                    .accessibilityIdentifier("reviewStepCounter")
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.white.opacity(0.78)))
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.55), lineWidth: 1))
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)

            GlassIconButton(systemImage: "arrow.up.arrow.down", label: "Flip board", size: 36) {
                review.flip()
            }
            .accessibilityIdentifier("reviewFlip")

            GlassIconButton(
                systemImage: review.boardView == .topDown ? "cube" : "square.grid.2x2",
                label: review.boardView == .topDown ? "Switch to 3D" : "Switch to 2D",
                size: 36
            ) {
                review.boardView = review.boardView == .topDown ? .threeD : .topDown
            }
            .accessibilityIdentifier("reviewBoardToggle")
        }
    }

    // MARK: - Player Strips

    private func playerStrip(_ review: GameReview, color: PlayerColor) -> some View {
        let augs = review.augments(for: color)
        let captured = review.sortedCapturedBy(color)

        return HStack(spacing: 7) {
            Circle()
                .fill(color == .white ? Color(hex: 0xFAF4E6) : Color(hex: 0x2D2B27))
                .frame(width: 10, height: 10)
                .overlay(Circle().stroke(Palette.ink.opacity(0.35), lineWidth: 1.5))
                .accessibilityHidden(true)

            Text(review.name(for: color))
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Palette.titleInk)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            if !captured.isEmpty {
                HStack(spacing: -3) {
                    ForEach(Array(captured.prefix(5).enumerated()), id: \.offset) { _, kind in
                        ChessPiece2DView(kind: kind, color: color.opposite, pieceTheme: store.profile.pieceTheme)
                            .frame(width: 14, height: 14)
                    }
                }
                .accessibilityHidden(true)
            }

            Spacer(minLength: 4)

            if AppFeatures.augmentDrafts {
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { slot in
                        if slot < augs.count, let info = AugmentLibrary.info(id: augs[slot]) {
                            Button {
                                inspectedAugment = info
                            } label: {
                                Text(shortAugmentName(info.name))
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Palette.titleInk)
                                    .lineLimit(1)
                                    .padding(.horizontal, 6)
                                    .frame(height: 22)
                                    .frame(maxWidth: 62)
                                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tierGradient(info.tier)))
                                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(tierBorder(info.tier), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(info.name)
                            .accessibilityHint("Shows augment details")
                        } else {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Palette.ink.opacity(0.08))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.ink.opacity(0.14), lineWidth: 1))
                                .frame(width: 26, height: 22)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.76)))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.55), lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }

    // MARK: - Bottom Panel

    private func bottomPanel(_ review: GameReview) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(review.stepCaption)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.titleInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityIdentifier("reviewCaption")

                Spacer(minLength: 4)

                if let badge = review.stepBadge {
                    stepBadgePill(badge, kind: review.step.kind)
                }
            }
            .padding(.horizontal, 4)

            moveStrip(review)

            transportBar(review)
        }
        .padding(.horizontal, 10)
        .padding(.top, 9)
        .padding(.bottom, 10)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white.opacity(0.86)))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(0.65), lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
    }

    private func moveStrip(_ review: GameReview) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 5) {
                    ForEach(review.game.steps, id: \.index) { step in
                        let selected = step.index == review.index
                        Button {
                            review.go(to: step.index)
                        } label: {
                            Text(GameReview.pillLabel(for: step))
                                .font(.system(size: 12, weight: .semibold))
                                .monospacedDigit()
                                .lineLimit(1)
                                .foregroundStyle(pillForeground(kind: step.kind, selected: selected))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(pillBackground(kind: step.kind, selected: selected)))
                                .overlay(Capsule().stroke(pillBorder(kind: step.kind, selected: selected), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .id(step.index)
                        .accessibilityIdentifier("reviewMove-\(step.index)")
                        .accessibilityLabel(step.move.spoken)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 2)
            }
            .onChange(of: review.index) { _, target in
                if reduceMotion || review.setsPosition {
                    proxy.scrollTo(target, anchor: .center)
                } else {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(target, anchor: .center)
                    }
                }
            }
        }
    }

    private func transportBar(_ review: GameReview) -> some View {
        HStack(spacing: 6) {
            transportButton(systemImage: "backward.end.fill", label: "Start", disabled: review.isAtStart) {
                review.first()
            }
            .accessibilityIdentifier("reviewFirst")

            transportButton(systemImage: "chevron.left", label: "Previous move", disabled: review.isAtStart) {
                review.back()
            }
            .accessibilityIdentifier("reviewBack")

            Button {
                review.togglePlay()
            } label: {
                Image(systemName: review.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color(hex: 0x241C0C))
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Gradients.goldButton))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color(hex: 0xB78529), lineWidth: 1))
                    .shadow(color: Color(hex: 0xB0822D).opacity(0.28), radius: 6, y: 2)
            }
            .buttonStyle(TactileButtonStyle())
            .disabled(!review.isPlayable)
            .opacity(review.isPlayable ? 1 : 0.34)
            .accessibilityLabel(review.isPlaying ? "Pause" : "Play")
            .accessibilityIdentifier("reviewPlay")

            transportButton(systemImage: "chevron.right", label: "Next move", disabled: review.isAtEnd) {
                review.forward()
            }
            .accessibilityIdentifier("reviewForward")

            transportButton(systemImage: "forward.end.fill", label: "End", disabled: review.isAtEnd) {
                review.last()
            }
            .accessibilityIdentifier("reviewLast")
        }
    }

    private func transportButton(systemImage: String, label: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.titleInk)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color(hex: 0xDFD8C7), lineWidth: 1))
        }
        .buttonStyle(TactileButtonStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.34 : 1)
        .accessibilityLabel(label)
    }

    // MARK: - Unavailable / Error Card

    private func unavailableView(message: String) -> some View {
        ZStack {
            ParchmentBackground()

            VStack(spacing: 0) {
                HStack {
                    GlassIconButton(systemImage: "chevron.left", label: "Back", size: 36, action: onClose)
                        .accessibilityIdentifier("reviewClose")
                    Spacer()
                    Text("vs \(record.opponentName)")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Palette.titleInk)
                        .lineLimit(1)
                    Spacer()
                    Color.clear.frame(width: 36, height: 36)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                Spacer()

                VStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(Color(hex: 0xF4EFE2))
                            .frame(width: 54, height: 54)
                        Image(systemName: "eye")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(Color(hex: 0x7A705E))
                    }
                    .accessibilityHidden(true)

                    Text("vs \(record.opponentName)")
                        .font(Typo.title(22))
                        .foregroundStyle(Palette.titleInk)
                        .multilineTextAlignment(.center)

                    HStack(spacing: 6) {
                        summaryPill(record.mode.title)
                        summaryPill(record.endReason.subtitle)
                        summaryPill("\(record.turns) \(record.turns == 1 ? "turn" : "turns")")
                    }

                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(Palette.ink2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)

                    Button(action: onClose) {
                        Text(backButtonTitle)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Capsule().fill(Palette.titleInk))
                    }
                    .buttonStyle(TactileButtonStyle())
                    .padding(.top, 6)
                    .accessibilityIdentifier("reviewUnavailableBack")
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 28)
                .cardSurface(radius: 24)
                .padding(.horizontal, 16)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("reviewUnavailable")

                Spacer()
            }
        }
    }

    private func summaryPill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Palette.ink2)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color(hex: 0xF4EFE2)))
    }

    // MARK: - Styling Helpers

    private func shortAugmentName(_ name: String) -> String {
        name.split(separator: " ").first.map(String.init) ?? name
    }

    private func tierGradient(_ tier: AugmentTier) -> LinearGradient {
        switch tier {
        case .silver:
            return LinearGradient(colors: [Color(hex: 0xF5F6F8), Color(hex: 0xDDE1E6)], startPoint: .top, endPoint: .bottom)
        case .gold:
            return LinearGradient(colors: [Color(hex: 0xFDF2D4), Color(hex: 0xECD18D)], startPoint: .top, endPoint: .bottom)
        case .prismatic:
            return LinearGradient(colors: [Color(hex: 0xF0E8FF), Color(hex: 0xD8C8F5)], startPoint: .top, endPoint: .bottom)
        }
    }

    private func tierBorder(_ tier: AugmentTier) -> Color {
        switch tier {
        case .silver: Color(hex: 0xA5ACB5)
        case .gold: Color(hex: 0xC49743)
        case .prismatic: Color(hex: 0x9E84CF)
        }
    }

    private func stepBadgePill(_ text: String, kind: ReviewGame.Kind) -> some View {
        let colors: (Color, Color) = switch kind {
        case .draft: (Color(hex: 0xEFE5FF), Color(hex: 0x6541A8))
        case .ability: (Color(hex: 0xFDF0D2), Color(hex: 0x8C6115))
        default: (Color(hex: 0xEBE7DC), Color(hex: 0x4A453B))
        }
        return Text(text)
            .font(.system(size: 10, weight: .bold))
            .tracking(0.5)
            .textCase(.uppercase)
            .foregroundStyle(colors.1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(colors.0))
    }

    private func pillBackground(kind: ReviewGame.Kind, selected: Bool) -> Color {
        switch kind {
        case .draft: selected ? Color(hex: 0x5E3CA0) : Color(hex: 0xF6F1FF)
        case .ability: selected ? Color(hex: 0x8C6115) : Color(hex: 0xFDF7E7)
        case .end: selected ? Palette.titleInk : Color(hex: 0xF0ECE0)
        case .start, .move: selected ? Palette.titleInk : Color(hex: 0xFAF7EF)
        }
    }

    private func pillForeground(kind: ReviewGame.Kind, selected: Bool) -> Color {
        if selected { return .white }
        switch kind {
        case .draft: return Color(hex: 0x5E3CA0)
        case .ability: return Color(hex: 0x7C5412)
        case .end, .start, .move: return Color(hex: 0x494338)
        }
    }

    private func pillBorder(kind: ReviewGame.Kind, selected: Bool) -> Color {
        switch kind {
        case .draft: selected ? Color(hex: 0x5E3CA0) : Color(hex: 0xCCB9EE)
        case .ability: selected ? Color(hex: 0x8C6115) : Color(hex: 0xE2C686)
        case .end: selected ? Palette.titleInk : Color(hex: 0xCDC5B1)
        case .start, .move: selected ? Palette.titleInk : Color(hex: 0xDFD8C7)
        }
    }
}
