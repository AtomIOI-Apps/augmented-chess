import SwiftUI
import AppCore
import ChessCore

/// What the review wants from the match's own 3D board. A review over a finished match goes on with that
/// board: one that is torn down while the next is being built can leave the new one undrawn.
@MainActor
@Observable
final class ReviewStage {
    enum Board: Equatable {
        /// The game is still loading: the board stays as the match left it.
        case waiting
        case shows(BoardSnapshot)
        /// The review is flat or has nothing to show.
        case hidden
    }

    var board: Board = .waiting
}

/// Read-only playback of a finished game in 3D or 2D, reachable from the result screen and History.
struct GameReviewView: View {
    let record: MatchRecord
    var backButtonTitle: String = "Back"
    /// Set when a 3D board and its garden already stand behind this view; it then draws neither.
    var stage: ReviewStage? = nil
    /// The look of that board.
    var stageLook: BoardLookControl? = nil
    /// Where it opens; nil is the last position.
    var startStep: Int? = nil
    var onStep: (Int) -> Void = { _ in }
    let onClose: () -> Void

    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sound) private var sound
    @Environment(\.haptics) private var haptics

    private enum LoadState {
        case loading
        case ready(GameReview)
        case unavailable(String)
    }

    @State private var state: LoadState = .loading
    @State private var showSpinner = false
    @State private var boardView: BoardView = .threeD
    @State private var inspectedAugment: AugmentInfo?
    @State private var boardReady = false
    @State private var analysis: ReviewAnalysis?
    @State private var isClosed = false
    @State private var effectVeil = EffectVeilState()
    @State private var ownLook = BoardLookControl()

    private var look: BoardLookControl { stageLook ?? ownLook }

    private var boardTheme: BoardTheme { BoardTheme(rawValue: store.profile.boardTheme) ?? .courtyard }
    private var pieceTheme: PieceTheme { PieceTheme(rawValue: store.profile.pieceTheme) ?? .classic }

    var body: some View {
        Group {
            switch state {
            case .loading:
                loadingView
            case .ready(let review):
                reviewBody(review)
            case .unavailable(let message):
                unavailableView(message: message)
                    .onAppear { stage?.board = .hidden }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .task(id: record.id) {
            await loadGame()
        }
        .onChange(of: scenePhase) { _, phase in
            guard case .ready(let review) = state else { return }
            if phase == .active {
                analysis?.start()
            } else {
                review.stop()
                analysis?.stop()
                if !isClosed { onStep(review.index) }
            }
        }
        .onDisappear {
            analysis?.stop()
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
        boardView = store.profile.settings.boardView
        showSpinner = false
        state = .loading

        let spinnerTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled, case .loading = state {
                showSpinner = true
            }
        }
        defer { spinnerTask.cancel() }

        if let problem = store.missingMoves(of: record) {
            state = .unavailable(problem.message)
            return
        }
        switch await ReviewGame.load(store.archive.file(for: record.id), record: record) {
        case .failure(let problem):
            state = .unavailable(problem.message)
        case .success(let game):
            let review = GameReview(game, at: startStep)
            let analysis = ReviewAnalysis.of(game, focus: review.index)
            self.analysis = analysis
            state = .ready(review)
            analysis.start()
        }
    }

    private var loadingView: some View {
        ZStack {
            ParchmentBackground()
            VStack(spacing: 0) {
                headerBar(title: "You vs \(record.opponentName)", showModeToggle: false, onBack: onClose)
                Spacer()
                if showSpinner {
                    ProgressView()
                        .tint(Palette.titleInk)
                }
                Spacer()
            }
        }
    }

    // MARK: - Review Screen

    private func reviewBody(_ review: GameReview) -> some View {
        let snapshot = makeSnapshot(for: review)
        let style = BoardThemeStyle.forTheme(boardTheme)

        return GeometryReader { geo in
            reviewScreen(review, snapshot: snapshot, style: style,
                         metrics: ReviewMetrics(size: geo.size, bottomInset: geo.safeAreaInsets.bottom))
        }
        .onChange(of: snapshot, initial: true) { _, now in
            stage?.board = now.boardView == .topDown ? .hidden : .shows(now)
        }
        .onChange(of: review.index, initial: true) { _, index in analysis?.focus = index }
        .task(id: review.index) {
            // It writes a file, so quick taps through the game wait with it until they rest.
            try? await Task.sleep(for: .milliseconds(200))
            if !Task.isCancelled, !isClosed { onStep(review.index) }
        }
        .onChange(of: review.index) { _, _ in
            let spoken = review.step.kind == .start ? "Start position" : review.step.text.spoken
            AccessibilityNotification.Announcement(spoken).post()
        }
    }

    private func reviewScreen(
        _ review: GameReview, snapshot: BoardSnapshot, style: BoardThemeStyle, metrics: ReviewMetrics
    ) -> some View {
        let isTopDown = snapshot.boardView == .topDown
        let isNarrow = metrics.isNarrow, isLow = metrics.isLow
        let boardSide = metrics.boardSide

        return ZStack {
            if stage == nil || isTopDown {
                reviewBackdrop(style: style, isTopDown: isTopDown)
            }

            if !isTopDown, stage == nil {
                if AppFeatures.showsBoardEffects {
                    EffectDuskVeil(state: effectVeil)
                }
                ZStack {
                    ChessBoard3DView(
                        snapshot: snapshot,
                        onTap: { _ in },
                        onReady: { boardReady = true },
                        revealed: true,
                        dealsIn: false,
                        onLanded: { batch, step in land(batch, step: step) },
                        veil: effectVeil,
                        framing: .review,
                        look: look
                    )
                    .ignoresSafeArea()
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("reviewBoard")
            }

            VStack(spacing: 0) {
                headerBar(
                    title: headerTitle(review.game),
                    showModeToggle: true,
                    onBack: {
                        review.stop()
                        isClosed = true
                        onClose()
                    },
                    onFlip: { review.flip() }
                )

                playerRow(review, color: review.bottom.opponent, isNarrow: isNarrow)
                    .padding(.horizontal, 8)

                EvaluationBar(score: analysis?.score(at: review.index), bottom: review.bottom, height: isLow ? 18 : 22)
                    .padding(.horizontal, 12)
                    .padding(.top, isLow ? 4 : 6)

                ZStack {
                    if isTopDown {
                        ZStack {
                            ChessBoard2DView(
                                snapshot: snapshot,
                                onTap: { _ in },
                                onReady: { boardReady = true },
                                revealed: true,
                                dealsIn: false,
                                onLanded: { batch, step in land(batch, step: step) }
                            )
                            .frame(maxWidth: boardSide, maxHeight: boardSide)
                            .padding(.horizontal, 12)
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("reviewBoard")
                    } else {
                        Color.clear
                    }

                    if review.step.kind == .draft {
                        draftOverlay(review, availableWidth: metrics.width, isNarrow: isNarrow)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottomTrailing) {
                    LookHomeButton(look: look, hidden: review.step.kind == .draft)
                        .padding(.trailing, 14)
                        .padding(.bottom, 6)
                }

                playerRow(review, color: review.bottom, isNarrow: isNarrow)
                    .padding(.horizontal, 8)

                bottomPanel(review, isNarrow: isNarrow, isLow: isLow, bottomPadding: metrics.panelBottomPadding)
                    .padding(.top, isLow ? 2 : 6)
            }
        }
    }

    private func reviewBackdrop(style: BoardThemeStyle, isTopDown: Bool) -> some View {
        ZStack {
            themeGradient(style: style)
            if !isTopDown {
                GardenStill(framing: .review)
                    .equatable()
                    .ignoresSafeArea()
                themeGradient(style: style)
                    .opacity(0.4)
            } else {
                FlatGround()
            }
        }
    }

    private func themeGradient(style: BoardThemeStyle) -> some View {
        ZStack {
            LinearGradient(
                colors: [style.backgroundTop, style.backgroundMid, style.backgroundBottom],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [style.ambientGlow.opacity(0.45), .clear],
                center: UnitPoint(x: 0.5, y: 0.28),
                startRadius: 20,
                endRadius: 360
            )
        }
        .ignoresSafeArea()
    }

    private func makeSnapshot(for review: GameReview) -> BoardSnapshot {
        BoardSnapshot(
            matchID: review.matchID,
            projection: review.projection,
            hints: [],
            selected: nil,
            pendingTo: nil,
            stagedStep: nil,
            batch: review.batch,
            viewer: review.bottom,
            boardView: boardView,
            boardTheme: boardTheme,
            pieceTheme: pieceTheme,
            showCoordinates: store.profile.settings.showCoordinates,
            showLegalMoves: false,
            inputLocked: true,
            effectSetting: store.profile.settings.effects,
            setsPosition: review.setsPosition
        )
    }

    private func land(_ batch: MoveAnimationBatch, step: Int) {
        let landing = SoundCues.landing(batch, step: step)
        sound?.schedule(landing.sounds)
        haptics?.schedule(landing.haptics)
    }

    // MARK: - Header

    private func headerBar(title: String, showModeToggle: Bool, onBack: @escaping () -> Void,
                           onFlip: (() -> Void)? = nil) -> some View {
        HStack(spacing: 8) {
            GlassIconButton(systemImage: "chevron.left", tint: Palette.titleInk, size: 44, action: onBack)
                .accessibilityLabel("Back")
                .accessibilityIdentifier("reviewClose")

            VStack(spacing: 1) {
                Text(title)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(Palette.titleInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                HStack(spacing: 4) {
                    Text(record.result.title)
                        .fontWeight(.bold)
                        .foregroundStyle(resultColor(record.result))
                    Text("· \(record.endReason.chip)")
                        .foregroundStyle(Color(hex: 0x5B564B))
                }
                .font(.system(size: 12))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 46)
            .padding(.horizontal, 12)
            .background(Capsule().fill(Color(hex: 0xFDFAF3, opacity: 0.90)))
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.75), lineWidth: 1))
            .shadow(color: Color(hex: 0x6E5424, opacity: 0.16), radius: 6, y: 2)

            if let onFlip {
                GlassIconButton(systemImage: "arrow.up.arrow.down", tint: Palette.titleInk, size: 44, action: onFlip)
                    .accessibilityLabel("Flip board")
                    .accessibilityIdentifier("reviewFlip")
            }

            if showModeToggle {
                GlassIconButton(
                    systemImage: boardView == .topDown ? "cube" : "square.grid.2x2",
                    tint: Palette.titleInk,
                    size: 44
                ) {
                    boardView = boardView == .topDown ? .threeD : .topDown
                }
                .accessibilityLabel(boardView == .topDown ? "Switch to 3D" : "Switch to 2D")
                .accessibilityIdentifier("reviewBoardToggle")
            } else {
                Color.clear
                    .frame(width: 44, height: 44)
            }
        }
        .frame(height: 52)
        .padding(.horizontal, 10)
    }

    private func headerTitle(_ game: ReviewGame) -> String {
        let first = game.viewer
        return "\(displayName(for: first, in: game)) vs \(displayName(for: first.opponent, in: game))"
    }

    private func displayName(for color: PlayerColor, in game: ReviewGame) -> String {
        if game.setup.opponentKind != .samePhone, color == game.viewer {
            return "You"
        }
        return game.playerName(for: color)
    }

    private func resultColor(_ result: MatchResult) -> Color {
        switch result {
        case .win: Color(hex: 0x3D6046)
        case .loss: Color(hex: 0xA33D2E)
        case .draw: Color(hex: 0x665F53)
        }
    }

    // MARK: - Player Rows

    private func playerRow(_ review: GameReview, color: PlayerColor, isNarrow: Bool) -> some View {
        let hud = review.projection.players[color.rawValue]
        let pills = AppFeatures.augmentDrafts ? hud.pills : []
        let capturedGroups = CaptureCount.grouped(hud.captured)
        let wrapCaptured = isNarrow || pills.count >= 2
        let hideAvatar = isNarrow && pills.count >= 2
        let avatarSize: CGFloat = isNarrow ? 27 : 32

        return HStack(spacing: isNarrow ? 4 : 6) {
            if !hideAvatar {
                playerAvatar(for: color, in: review.game, size: avatarSize)
                    .accessibilityHidden(true)
            }

            Text(displayName(for: color, in: review.game))
                .font(.system(size: isNarrow ? 13 : 14, weight: .semibold))
                .foregroundStyle(Palette.titleInk)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .layoutPriority(1)

            if !pills.isEmpty {
                HStack(spacing: 0) {
                    ForEach(pills, id: \.id) { pill in
                        if let info = AugmentLibrary.info(pill.id) {
                            Button {
                                inspectedAugment = info
                            } label: {
                                AugmentArt(info: info)
                                    .frame(width: 34, height: 34)
                                    .background(Color(hex: 0xFFFDF8))
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .strokeBorder(tierBorder(info.tier), lineWidth: 2)
                                    )
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.pressable)
                            .accessibilityLabel(info.name)
                            .accessibilityHint("Shows augment details")
                        }
                    }
                }
            }

            Spacer(minLength: 2)

            if !capturedGroups.isEmpty {
                capturedView(
                    groups: capturedGroups,
                    pieceColor: color.opponent,
                    isNarrow: isNarrow,
                    wrap: wrapCaptured
                )
                .frame(maxWidth: wrapCaptured ? (isNarrow ? 84 : 92) : nil, alignment: .trailing)
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, isNarrow ? 7 : 10)
        .frame(minHeight: 48)
        .background(RoundedRectangle(cornerRadius: 23, style: .continuous).fill(Color(hex: 0xFDFAF3, opacity: 0.90)))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 23, style: .continuous).stroke(Color.white.opacity(0.75), lineWidth: 1))
        .shadow(color: Color(hex: 0x6E5424, opacity: 0.16), radius: 6, y: 2)
    }

    @ViewBuilder
    private func playerAvatar(for color: PlayerColor, in game: ReviewGame, size: CGFloat) -> some View {
        if game.setup.opponentKind == .samePhone {
            if color == (game.setup.playedWhite ? .white : .black) {
                Avatar(profile: store.profile, size: size, ring: 1.5)
            } else {
                let name = game.playerName(for: color)
                let initial = String(name.prefix(1)).uppercased()
                Avatar(content: .monogram(initial.isEmpty ? "P" : initial, hue: 0.56), size: size, ring: 1.5, level: nil)
            }
        } else if color == game.setup.humanColor {
            Avatar(profile: store.profile, size: size, ring: 1.5)
        } else if let bot = game.setup.opponent ?? record.opponentBotID.flatMap(BotRoster.bot(id:)) {
            Avatar(bot: bot, size: size, ring: 1.5, showLevel: false)
        } else {
            Avatar(person: game.playerName(for: color), picture: game.setup.opponentPicture, hue: 0.12, fallback: "O",
                   size: size, ring: 1.5)
        }
    }

    @ViewBuilder
    private func capturedView(
        groups: [CaptureCount.Group],
        pieceColor: PlayerColor,
        isNarrow: Bool,
        wrap: Bool
    ) -> some View {
        let iconSize: CGFloat = isNarrow ? 16 : 19
        let fontSize: CGFloat = isNarrow ? 11.5 : 12.5
        let items = groups.map { group in
            HStack(spacing: 1) {
                ChessPiece2DView(kind: group.kind, color: pieceColor, pieceTheme: pieceTheme)
                    .frame(width: iconSize, height: iconSize)
                if group.count > 1 {
                    Text("\(group.count)")
                        .font(.system(size: fontSize, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x4F4B41))
                        .monospacedDigit()
                }
            }
        }
        if wrap {
            ReviewWrapRow(spacing: 2, lineSpacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, view in view }
            }
        } else {
            HStack(spacing: 2) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, view in view }
            }
        }
    }

    // MARK: - Draft Overlay

    private func draftOverlay(_ review: GameReview, availableWidth: CGFloat, isNarrow: Bool) -> some View {
        let firstColor: PlayerColor = review.game.setup.opponentKind == .samePhone ? .white : review.game.setup.humanColor
        let sides: [PlayerColor] = [firstColor, firstColor.opponent]
        let cardWidth = min(320, max(240, availableWidth - 24))
        let artSize = min(92, (cardWidth - 40) * 0.38)

        return VStack(spacing: 8) {
            Text("Draft")
                .font(Typo.title(20))
                .foregroundStyle(Palette.titleInk)

            HStack(alignment: .top, spacing: 8) {
                ForEach(sides, id: \.self) { color in
                    let picked = draftPick(for: color, in: review)
                    if let info = picked {
                        Button {
                            inspectedAugment = info
                        } label: {
                            VStack(spacing: 4) {
                                Text(displayName(for: color, in: review.game))
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Color(hex: 0x6B665A))
                                    .lineLimit(1)

                                AugmentArt(info: info)
                                    .frame(width: artSize, height: artSize)

                                Text(info.name)
                                    .font(.system(size: isNarrow ? 13 : 14.5, weight: .semibold))
                                    .foregroundStyle(Palette.titleInk)
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.8)
                                    .frame(minHeight: 34)

                                TierBadge(tier: info.tier, small: true)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, isNarrow ? 3 : 6)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(hex: 0xFFFDF8)))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color(hex: 0xE4D3A6), lineWidth: 1))
                        }
                        .buttonStyle(.pressable)
                        .accessibilityLabel("\(displayName(for: color, in: review.game)): \(info.name)")
                        .accessibilityHint("Shows augment details")
                    } else {
                        VStack(spacing: 4) {
                            Text(displayName(for: color, in: review.game))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color(hex: 0x6B665A))
                            Spacer(minLength: 12)
                            Text("No card")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Palette.ink2)
                            Spacer(minLength: 12)
                        }
                        .frame(maxWidth: .infinity, minHeight: artSize + 64)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(hex: 0xFFFDF8)))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color(hex: 0xE4D3A6), lineWidth: 1))
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(width: cardWidth)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(hex: 0xFDFBF6)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color(hex: 0xC59B38, opacity: 0.5), lineWidth: 1))
        .shadow(color: Color(hex: 0x32280F, opacity: 0.32), radius: 15, y: 12)
    }

    private func draftPick(for color: PlayerColor, in review: GameReview) -> AugmentInfo? {
        let pills = review.projection.players[color.rawValue].pills
        guard let last = pills.last else { return nil }
        if review.step.text.text.contains(last.name) {
            return AugmentLibrary.info(last.id)
        }
        let draftIndex = review.game.steps.prefix(through: review.index).filter { $0.kind == .draft }.count - 1
        if draftIndex >= 0, draftIndex < pills.count {
            return AugmentLibrary.info(pills[draftIndex].id)
        }
        return nil
    }

    // MARK: - Bottom Panel

    private func bottomPanel(_ review: GameReview, isNarrow: Bool, isLow: Bool, bottomPadding: CGFloat) -> some View {
        VStack(spacing: 0) {
            stepLine(review, isLow: isLow)
            moveStrip(review, height: isLow ? 46 : 52)
            controlsRow(review, isNarrow: isNarrow, keyHeight: isLow ? 50 : 58)
        }
        .padding(.bottom, bottomPadding)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: 24, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 24, style: .continuous)
                .fill(Color(hex: 0xFDFBF6))
                .ignoresSafeArea(edges: .bottom)
        )
        .overlay(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: 24, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 24, style: .continuous)
                .stroke(Color(hex: 0xC59B38, opacity: 0.45), lineWidth: 1)
                .ignoresSafeArea(edges: .bottom)
        }
        .shadow(color: Color(hex: 0x463719, opacity: 0.16), radius: 9, y: -4)
    }

    private func stepLine(_ review: GameReview, isLow: Bool) -> some View {
        let text = stepLineText(review.step)
        let mark = analysis?.marks[review.index]
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                if let mover = review.step.mover, let piece = review.step.text.steps.first?.piece {
                    ChessPiece2DView(kind: piece, color: mover, pieceTheme: pieceTheme)
                        .frame(width: isLow ? 22 : 26, height: isLow ? 22 : 26)
                        .accessibilityHidden(true)
                }
                Text(text)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Palette.titleInk)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .accessibilityLabel(review.step.kind == .draft ? text : spokenLine(review.step))
                    .accessibilityIdentifier("reviewStep")
                ForEach(review.step.text.cards, id: \.self) { card in
                    if let info = AugmentLibrary.info(card) {
                        AugmentArt(info: info)
                            .frame(width: 22, height: 22)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .accessibilityHidden(true)
                    }
                }
            }
            .frame(minHeight: isLow ? 22 : 30)
            ratingLine(review, mark: mark)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 14)
        .padding(.top, 5)
    }

    /// The rating of the shown move and what would have been better. Its height stays, so nothing jumps.
    private func ratingLine(_ review: GameReview, mark: ReviewAnalysis.Mark?) -> some View {
        ZStack {
            if let mark {
                HStack(spacing: 6) {
                    RatingBadge(rating: mark.rating, size: 17)
                    Text(mark.rating.title)
                        .fontWeight(.bold)
                        .foregroundStyle(mark.rating.ink)
                    if let better = mark.better {
                        betterMove(better, mover: review.step.mover)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(mark.spoken)
                .accessibilityIdentifier("reviewRating")
            } else if review.step.mover != nil, analysis?.isDone == false {
                Text("Rating…")
                    .foregroundStyle(Color(hex: 0x6B665A))
                    .accessibilityHidden(true)
            }
        }
        .font(.system(size: 14, weight: .medium))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(height: 20)
    }

    private func stepLineText(_ step: ReviewGame.Step) -> String {
        switch step.kind {
        case .start: "Start position"
        case .draft: "Draft"
        case .move, .pair, .ability, .end: step.text.plain
        }
    }

    /// For VoiceOver, which also names the cards.
    private func spokenLine(_ step: ReviewGame.Step) -> String {
        step.kind == .start ? "Start position" : step.text.spoken
    }

    /// In words where they fit, otherwise in pictures.
    private func betterMove(_ better: MoveText, mover: PlayerColor?) -> some View {
        ViewThatFits(in: .horizontal) {
            Text("Better: \(better.plain)")
            HStack(spacing: 4) {
                Text("Better:")
                MovePicture(text: better, mover: mover, theme: pieceTheme, size: 13, isLast: false)
            }
        }
        .foregroundStyle(Color(hex: 0x5B564B))
    }

    private func moveStrip(_ review: GameReview, height: CGFloat) -> some View {
        let visibleSteps = Array(review.game.steps.dropFirst())

        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 4) {
                    ForEach(Array(visibleSteps.enumerated()), id: \.element.id) { offset, step in
                        if let numberText = moveNumberPrefix(at: offset, in: visibleSteps) {
                            Text(numberText)
                                .font(.system(size: 14))
                                .foregroundStyle(Color(hex: 0x6B665A))
                                .monospacedDigit()
                                .padding(.leading, 8)
                                .accessibilityHidden(true)
                        }

                        let selected = step.id == review.index
                        Button {
                            review.go(to: step.id)
                        } label: {
                            Group {
                                if step.mover != nil {
                                    MovePicture(text: step.text, mover: step.mover, theme: pieceTheme, size: 16, isLast: false)
                                } else {
                                    Text(stripLabel(for: step))
                                        .font(.system(size: 16, weight: step.kind == .end ? .semibold : .medium))
                                        .lineLimit(1)
                                }
                            }
                            .foregroundStyle(stripForeground(kind: step.kind, selected: selected))
                            .padding(.horizontal, 10)
                            .frame(minWidth: 44, minHeight: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(stripBackground(kind: step.kind, selected: selected))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(selected ? Color(hex: 0x59755E) : .clear, lineWidth: 2)
                            )
                            // On the corner: a rating that arrives late must not push the list along.
                            .overlay(alignment: .topTrailing) {
                                if let rating = analysis?.marks[step.id]?.rating, rating.showsInList {
                                    RatingBadge(rating: rating, size: 15)
                                        .offset(x: 2, y: -1)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .id(step.id)
                        .accessibilityIdentifier("reviewMove-\(step.id)")
                        .accessibilityLabel(step.text.spoken)
                        .accessibilityValue(analysis?.marks[step.id]?.rating.title ?? "")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }

                    if review.game.isCut {
                        Text("The rest of this game can't be shown.")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(Color(hex: 0x8A3324))
                            .padding(.horizontal, 10)
                            .frame(minHeight: 44)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, (height - 44) / 2)
            }
            .frame(height: height)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Color(hex: 0xCEAE6E, opacity: 0.45))
                    .frame(height: 1)
            }
            .onAppear {
                if review.index > 0 {
                    proxy.scrollTo(review.index, anchor: .center)
                }
            }
            .onChange(of: review.index) { _, target in
                let scrollTarget: Int
                let anchor: UnitPoint
                if target > 0 {
                    scrollTarget = target
                    anchor = .center
                } else if let firstID = review.game.steps.dropFirst().first?.id {
                    scrollTarget = firstID
                    anchor = .leading
                } else {
                    return
                }
                if reduceMotion || review.setsPosition {
                    proxy.scrollTo(scrollTarget, anchor: anchor)
                } else {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(scrollTarget, anchor: anchor)
                    }
                }
            }
        }
    }

    private func moveNumberPrefix(at offset: Int, in steps: [ReviewGame.Step]) -> String? {
        let step = steps[offset]
        guard step.kind == .move || step.kind == .pair || step.kind == .ability else { return nil }
        if step.mover == .white {
            return "\(step.number)."
        }
        if offset == 0 {
            return "\(step.number)."
        }
        let previous = steps[offset - 1]
        if previous.mover != .white || previous.number != step.number {
            return "\(step.number)."
        }
        return nil
    }

    private func stripLabel(for step: ReviewGame.Step) -> String {
        switch step.kind {
        case .draft: "Draft"
        case .start: "Start"
        case .move, .pair, .ability, .end: step.text.text
        }
    }

    private func stripBackground(kind: ReviewGame.Step.Kind, selected: Bool) -> Color {
        if selected { return Color(hex: 0xD5E3D5) }
        switch kind {
        case .draft: return Color(hex: 0xFDF5E2)
        case .end: return Color(hex: 0xF2EFE6)
        case .start, .move, .pair, .ability: return .clear
        }
    }

    private func stripForeground(kind: ReviewGame.Step.Kind, selected: Bool) -> Color {
        if selected { return Color(hex: 0x24382B) }
        switch kind {
        case .draft: return Color(hex: 0x5C4408)
        case .end: return Color(hex: 0x2B2720)
        case .start, .move, .pair, .ability: return Palette.ink
        }
    }

    /// The buttons share the whole width: a tap between two of them still hits one. Back and Forward go
    /// on while they are held.
    private func controlsRow(_ review: GameReview, isNarrow: Bool, keyHeight: CGFloat) -> some View {
        let canPlay = review.game.steps.count > 1
        return HStack(spacing: 0) {
            controlButton("backward.end.fill", label: "First", disabled: review.isAtStart, height: keyHeight) { review.first() }
                .accessibilityIdentifier("reviewFirst")

            controlButton("chevron.left", label: "Back", disabled: review.isAtStart, height: keyHeight) { review.back() }
                .buttonRepeatBehavior(.enabled)
                .accessibilityIdentifier("reviewBack")

            controlButton(review.isPlaying ? "pause.fill" : "play.fill", label: review.isPlaying ? "Pause" : "Play",
                          disabled: !canPlay, height: keyHeight, isMain: true) { review.togglePlay() }
                .accessibilityIdentifier("reviewPlay")

            controlButton("chevron.right", label: "Forward", disabled: review.isAtEnd, height: keyHeight) { review.forward() }
                .buttonRepeatBehavior(.enabled)
                .accessibilityIdentifier("reviewForward")

            controlButton("forward.end.fill", label: "Last", disabled: review.isAtEnd, height: keyHeight) { review.last() }
                .accessibilityIdentifier("reviewLast")
        }
        .frame(height: keyHeight + (keyHeight < 58 ? 4 : 14))
        .padding(.horizontal, isNarrow ? 4 : 8)
    }

    private func controlButton(
        _ systemImage: String,
        label: String,
        disabled: Bool,
        height: CGFloat,
        isMain: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 22, weight: .bold))
        }
        .buttonStyle(ReviewControlStyle(height: height, isMain: isMain))
        .disabled(disabled)
        .accessibilityLabel(label)
    }

    // MARK: - Unavailable / Error Card

    private func unavailableView(message: String) -> some View {
        ZStack {
            ParchmentBackground()

            VStack(spacing: 0) {
                headerBar(title: "You vs \(record.opponentName)", showModeToggle: false, onBack: onClose)

                Spacer()

                VStack(spacing: 16) {
                    Image("knight-medallion")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 112, height: 112)
                        .opacity(0.9)
                        .accessibilityHidden(true)

                    Text(message)
                        .font(.system(size: 17))
                        .foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 20)
                        .frame(maxWidth: 330)
                        .cardSurface(.ivory, radius: 22)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("reviewUnavailable")
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 70)

                Spacer()
            }
        }
    }

    // MARK: - Styling Helpers

    private func tierBorder(_ tier: AugmentTier) -> Color {
        switch tier {
        case .silver: Color(hex: 0x8D939A)
        case .gold: Color(hex: 0xC59B38)
        case .prismatic: Color(hex: 0xB3A9C9)
        }
    }
}

/// The sizes of the review for one screen. Plain sums with written types: inside a view they are too
/// much for the compiler.
private struct ReviewMetrics {
    let width: CGFloat
    let isNarrow: Bool
    /// On a low screen (iPhone SE) the panel gives way, or the flat board would get small.
    let isLow: Bool
    let panelBottomPadding: CGFloat
    /// The flat board.
    let boardSide: CGFloat

    init(size: CGSize, bottomInset: CGFloat) {
        width = size.width
        isNarrow = size.width < 350
        isLow = size.height < 700
        panelBottomPadding = bottomInset > 0 ? 0 : 8
        let bar: CGFloat = isLow ? 22 : 28
        let gap: CGFloat = isLow ? 2 : 6
        let stepLine: CGFloat = isLow ? 47 : 55
        let moves: CGFloat = isLow ? 46 : 52
        let keys: CGFloat = isLow ? 54 : 72
        let headerAndPlayers: CGFloat = 148
        let panel: CGFloat = gap + stepLine + moves + keys + panelBottomPadding
        let free: CGFloat = size.height - headerAndPlayers - bar - panel
        // A little air above and below its frame.
        boardSide = max(180, min(size.width - 14, free - 6))
    }
}

/// Right-aligned wrapping row for captured pieces on narrow screens or when multiple cards are shown.
private struct ReviewWrapRow: Layout {
    var spacing: CGFloat = 2
    var lineSpacing: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = layoutRows(maxWidth: maxWidth, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(CGFloat(0)) { $0 + $1.height } + CGFloat(max(0, rows.count - 1)) * lineSpacing
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = layoutRows(maxWidth: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            var x = bounds.maxX - row.width
            for (index, size) in row.items {
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var items: [(Int, CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func layoutRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            let added = current.items.isEmpty ? size.width : spacing + size.width
            if !current.items.isEmpty, current.width + added > maxWidth {
                rows.append(current)
                current = Row(items: [(index, size)], width: size.width, height: size.height)
            } else {
                current.items.append((index, size))
                current.width += added
                current.height = max(current.height, size.height)
            }
        }
        if !current.items.isEmpty { rows.append(current) }
        return rows
    }
}
