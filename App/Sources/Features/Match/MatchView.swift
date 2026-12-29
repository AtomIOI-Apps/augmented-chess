import SwiftUI
import AppCore
import ChessCore

/// Live 3D chess match screen: full-bleed RealityKit board, glass player HUDs,
/// turn indicator, camera/menu controls, bot/clock loop, and modal overlays.
struct MatchView: View {
    let setup: MatchSetup
    /// How the player gets here from the Play tab. `nil` opens with the card up at once.
    var flight: GardenFlightPlan? = nil
    /// A match to go on with, as it was left.
    var saved: SavedMatch? = nil
    var onExit: (() -> Void)? = nil
    /// An online match: the session owns the controller.
    var online: OnlineMatch? = nil

    @Environment(AppStore.self) private var store
    @Environment(SavedMatchStore.self) private var savedMatches: SavedMatchStore?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.hapticsOn) private var hapticsOn
    @Environment(\.sound) private var sound
    @Environment(\.haptics) private var haptics

    @State private var controller: MatchController?
    @State private var boardReady = false
    /// Deal-in finished: clocks and bots may start.
    @State private var boardSettled = false
    /// The picked draft stays up briefly while its card flies to the HUD slots (7a2).
    @State private var lingeringDraft: DraftLinger?
    @State private var introShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showResult = false
    @State private var review: MatchRecord?
    /// What the open review shows on this match's 3D board.
    @State private var reviewStage = ReviewStage()
    /// A review was closed: the board and HUD of the match are gone until a rematch.
    @State private var reviewed = false
    @State private var confirmClose = false
    @State private var confirmResign = false
    @State private var confirmDraw = false
    /// The match is being left: nothing is celebrated any more, and a local match stands still.
    @State private var leaving = false
    @State private var showBoardSettings = false
    @State private var cameraHaptic = 0
    @State private var lastTappedSquare: Square?
    @State private var toast: String?
    /// The refused tap the toast is about, so a repeated notice stays up its full time.
    @State private var toastNotice = 0
    /// The intro cover is down: the board is ready and the player has seen who they're playing.
    @State private var introLifted = false
    /// The lifted cover has faded out and can be unmounted.
    @State private var coverGone = false
    /// When a tap cut the flight short in this view.
    @State private var skippedAt: Date?
    /// The camera has reached the table and the card comes in.
    @State private var landed = false
    /// Board and HUD may load. They block the main thread, so they wait for the flight and the card.
    @State private var boardMounted = false
    /// A rematch follows: it opens without the trip through the garden.
    @State private var arrivalOver = false
    @State private var flowReport: String?
    @State private var moments = MatchMoments()
    @State private var effectVeil = EffectVeilState()
    /// Runs from the end of the game to the result screen.
    @State private var finishTask: Task<Void, Never>?

    private let isUITestLaunch = ProcessInfo.processInfo.arguments.contains("-uiTestMatch")
    private let showsPosition = ProcessInfo.processInfo.arguments.contains("-uiTestSavedMatch")
    /// Any UI-test launch (`-uiTestMatch`, `-uiTestDraft`): the intro has no minimum time.
    /// The flight test keeps it, to see what players see.
    private let skipsIntroFloor = ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("-uiTest") }
        && !ProcessInfo.processInfo.arguments.contains("-uiTestFlight")
    /// `-uiTestSlowCover`: only the intro cover fades slowly, so a UI test can tap during the fade.
    private let slowsCover = ProcessInfo.processInfo.arguments.contains("-uiTestSlowCover")
    private var coverSeconds: TimeInterval { slowsCover ? 8 : MatchIntroTiming.coverLift }

    /// The trip that is opening this match, `nil` once it is over or when there is none.
    private var trip: GardenFlightPlan? {
        guard let flight, flight.arrival != .instant, !arrivalOver else { return nil }
        return skippedAt.map { flight.skipping(at: $0) } ?? flight
    }

    /// A saved match comes back without ceremony: no card, no sound, no deal-in. Its rematch has them.
    private var restoring: Bool { saved != nil && !arrivalOver }

    private var showsCard: Bool { landed || trip?.arrival != .flight }
    private var boardAllowed: Bool { boardMounted || trip == nil }

    /// The 2D board is up.
    private var isFlat: Bool {
        (controller?.settings ?? store.profile.settings).boardView == .topDown
    }

    private var boardTheme: BoardTheme {
        BoardTheme(rawValue: store.profile.boardTheme) ?? .courtyard
    }

    private var pieceTheme: PieceTheme {
        PieceTheme(rawValue: store.profile.pieceTheme) ?? .classic
    }

    var body: some View {
        stage
            .modifier(MatchFeedback(controller: controller, ticker: runSoundTicker))
            .onChange(of: boardReady) { _, ready in
                if ready { FlowTiming.markBoardReady() }
            }
            .onChange(of: scenePhase) { _, phase in
                controller?.setPaused(phase != .active)
            }
            .onChange(of: controller?.isFinished ?? false) { _, finished in
                handleMatchFinished(finished)
            }
            .onChange(of: controller?.moveNotice) { old, new in showNotice(new, replacing: old) }
            .onChange(of: controller?.state.draftHistory.count) { old, new in
                // From nil: a saved match opens, and nothing was drafted now.
                guard let old, let new, new > old else { return }
                announceDraft()
            }
            .sensoryFeedback(.selection, trigger: cameraHaptic) { _, _ in hapticsOn }
            .statusBarHidden(false)
            // Only the status bar goes light over the green ground; the controls keep their light look.
            .environment(\.colorScheme, .light)
            .preferredColorScheme(isFlat && introLifted ? .dark : .light)
    }

    /// Board, HUD and intro cover plus the match/intro loops (split from `body` for the type checker).
    private var stage: some View {
        let themeStyle = BoardThemeStyle.forTheme(boardTheme)

        return ZStack {
            themeGradient(style: themeStyle)

            if boardAllowed {
                matchBackdrop(style: themeStyle)
                if let controller {
                    matchContent(controller: controller)
                }
            }

            CheckStamp(trigger: moments.checks)
                .padding(.top, 104)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            FinishFlash(trigger: moments.flashes)

            // Covers the backdrop-only frames, the HUD pop-in and the board load (Phase 6 Fast Flow).
            // It fades while still mounted: a view that is being removed can go on taking taps.
            if !(introLifted && coverGone) {
                introCover(setup: controller?.setup ?? setup, style: themeStyle)
                    .allowsHitTesting(!introLifted)
                    .accessibilityHidden(introLifted)
                    // No scaling: the table under the cover is the same table.
                    .opacity(introLifted ? 0 : 1)
                    .animation(.easeInOut(duration: coverSeconds), value: introLifted)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
                    .zIndex(10)
            }

            onlineLayer

            if slowsCover {
                // `introShown` stays true until the cover has left the screen.
                Text(!introLifted ? "up" : introShown ? "fading" : "gone")
                    .font(.system(size: 1))
                    .opacity(0.01)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("coverFade")
                    .zIndex(11)
            }
        }
        .animation(.easeInOut(duration: MatchIntroTiming.coverLift), value: introLifted)
        .task(id: introLifted) {
            coverGone = false
            guard introLifted else { return }
            try? await Task.sleep(for: .seconds(coverSeconds))
            if !Task.isCancelled { coverGone = true }
        }
        .onAppear {
            FlowTiming.markAppear()
            if controller == nil {
                controller = online?.controller ?? FlowTiming.measure(.matchInit) {
                    saved?.makeController(settings: store.profile.settings)
                        ?? MatchController(setup: setup, settings: store.profile.settings)
                }
            }
        }
        .task(id: controller?.setup.id) {
            await runMatchLoop()
        }
        .task(id: controller?.setup.id) {
            await runIntro()
        }
    }

    @ViewBuilder
    private var onlineLayer: some View {
        if let online, let controller {
            OnlineBannerLayer(session: online.session, friendName: controller.setup.opponentName,
                              atTop: introLifted && controller.draftOnScreen != nil) { text in
                withAnimation(.easeOut(duration: 0.25)) { toast = text }
            }
            .zIndex(11)
        }
    }

    // MARK: - Backdrop

    /// The garden table at the end of the flight, under a veil in the theme's colours that keeps the
    /// HUD readable. The 2D board lies on plain green instead.
    private func matchBackdrop(style: BoardThemeStyle) -> some View {
        ZStack {
            themeGradient(style: style)
            GardenStill(forMatch: true)
                .equatable()
                .modifier(TableCloseUp(fall: isFlat || reduceMotion || review != nil ? nil : controller?.kingFall,
                                       viewer: controller?.viewerColor ?? .white))
                .ignoresSafeArea()
                .modifier(ResultBackdrop(active: showResult && review == nil))
            themeGradient(style: style)
                .opacity(0.4)
            // A flat review brings its own ground.
            FlatGround()
                .opacity(isFlat && review == nil ? 1 : 0)
                .animation(.easeInOut(duration: 0.22), value: isFlat)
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

    // MARK: - Intro Cover

    /// Hides the board until it is ready: the garden (still flying after a tap on Play), then the
    /// "You vs opponent" card over it. A saved match has the empty table there.
    @ViewBuilder
    private func introCover(setup: MatchSetup, style: BoardThemeStyle) -> some View {
        if restoring {
            matchBackdrop(style: style)
                .contentShape(Rectangle())
                .onTapGesture {}
                .accessibilityHidden(true)
        } else {
            openingCover(setup: setup, style: style)
        }
    }

    private func openingCover(setup: MatchSetup, style: BoardThemeStyle) -> some View {
        ZStack {
            // The backdrop lets taps through: nothing under the cover may get them.
            Color.clear
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}
                .accessibilityHidden(true)
            introBackdrop(style: style)
            if showsCard {
                if let online {
                    OnlineJoinedCard(setup: setup, entry: online.entry, finished: online.session.phase == .finished)
                } else {
                    introCard(setup: setup)
                        .transition(.opacity.combined(with: .scale(scale: 0.86)))
                }
            }
        }
        .overlay(alignment: .topLeading) {
            if let online {
                GlassIconButton(systemImage: "xmark", tint: Palette.ink, size: 44) {
                    // Nothing has started yet: nothing to resign.
                    if online.session.phase == .loading { exitMatch() } else { confirmClose = true }
                }
                .accessibilityIdentifier("onlineCoverClose")
                .accessibilityLabel("Leave match")
                .padding(16)
            }
        }
        .onAppear { introShown = true }
        .onDisappear { introShown = false }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("matchIntro")
    }

    @ViewBuilder
    private func introBackdrop(style: BoardThemeStyle) -> some View {
        if let trip {
            if trip.arrival == .flight {
                GardenSceneView(flightStart: trip.flightStart, paused: scenePhase != .active,
                                idleStart: trip.idleStart, landed: landed)
                    .ignoresSafeArea()
                if !landed {
                    Button { skipFlight() } label: {
                        Color.clear.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .ignoresSafeArea()
                    .accessibilityLabel("Skip Flight")
                    .accessibilityIdentifier("skipFlight")
                }
            } else {
                GardenStill(forMatch: false)
                    .equatable()
                    .ignoresSafeArea()
            }
        } else {
            matchBackdrop(style: style)
        }
    }

    /// Ranked shows the matchmaking radar behind the opponent. After a flight the parts are already
    /// in place and the card comes in as a whole.
    private func introCard(setup: MatchSetup) -> some View {
        let profile = store.profile
        let duel = setup.mode == .duel
        // Avatars slide in from the sides, VS stamps in, ranked opponent flips over (all within the readable floor).
        let still = introShown || reduceMotion
        let caption: String = switch setup.mode {
        case .ranked: "Ranked · Matched near \(Format.grouped(profile.rating))"
        case .casual: "Casual · \(setup.timeControl.longLabel)"
        case .duel: "Friend Duel · \(setup.timeControl.longLabel)"
        }
        return VStack(spacing: 18) {
            Text(caption).capsStyle()
            ZStack {
                if setup.mode == .ranked {
                    MatchRadar().frame(width: 260, height: 260).opacity(0.55)
                }
                VStack(spacing: 8) {
                    Group {
                        if let bot = setup.opponent {
                            Avatar(bot: bot, size: 92, ring: 4, showLevel: true)
                        } else {
                            Avatar(content: .monogram(String(setup.opponentName.prefix(1)), hue: 0.08), size: 92, ring: 4)
                        }
                    }
                    .rotation3DEffect(.degrees(still || setup.mode != .ranked ? 0 : 90), axis: (x: 0, y: 1, z: 0))
                    Text(setup.opponentName)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    if let bot = setup.opponent {
                        Text(Format.grouped(bot.rating)).font(.subheadline).monospacedDigit().foregroundStyle(Palette.ink2)
                    }
                }
            }
            .frame(height: 230)
            .offset(x: still ? 0 : 240)
            Text("VS").font(Typo.ceremony(40)).foregroundStyle(Gradients.goldText)
                .scaleEffect(still ? 1 : 2.4)
                .opacity(introShown ? 1 : 0)
                .animation(reduceMotion ? Motion.fade : Motion.pop.delay(0.14), value: introShown)
            HStack(spacing: 12) {
                if duel {
                    Avatar(content: .monogram(String(setup.playerName.prefix(1)), hue: 0.38), size: 54, ring: 2.5)
                } else {
                    Avatar(profile: profile, size: 54, ring: 2.5)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(duel ? setup.playerName : profile.name)
                        .font(.system(size: 18, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text(setup.humanColor == .white ? "Playing White" : "Playing Black")
                        .font(.subheadline).foregroundStyle(Palette.ink2)
                }
            }
            .offset(x: still ? 0 : -240)
        }
        .animation(reduceMotion ? Motion.fade : Motion.hero, value: introShown)
        .padding(.vertical, 26)
        .padding(.horizontal, 30)
        .cardSurface(radius: 30)
        .padding(.horizontal, 24)
    }

    // MARK: - Main Layer Stack

    @ViewBuilder
    private func matchContent(controller: MatchController) -> some View {
        let snapshot = makeSnapshot(for: controller)
        let isTopDown = snapshot.boardView == .topDown
        // Only the board stays behind the result.
        let hudOpacity: Double = showResult ? 0 : 1
        let isReviewing = review != nil

        ZStack {
            if let shown = snapshotOnBoard(match: snapshot) {
                if AppFeatures.showsBoardEffects { EffectDuskVeil(state: effectVeil) }
                ChessBoard3DView(
                    snapshot: shown,
                    onTap: { square in
                        guard !isReviewing else { return }
                        lastTappedSquare = square
                        controller.tapSquare(square)
                    },
                    onReady: { boardReady = true },
                    revealed: introLifted,
                    dealsIn: trip == nil && !restoring,
                    onSettled: { boardSettled = true },
                    onLanded: { batch, step in land(batch, step: step) },
                    veil: effectVeil,
                    onAnyTap: { if controller.isFinished, !showResult { moments.resultRequested = true } }
                )
                .modifier(ResultBackdrop(active: showResult && !isReviewing))
                .ignoresSafeArea()
                .transition(.opacity)
            }

            if !reviewed, !isReviewing {
                VStack(spacing: 10) {
                topBar(controller: controller)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .opacity(hudOpacity)

                turnPill(controller: controller)
                    .opacity(hudOpacity)

                if isTopDown {
                    Spacer(minLength: 4)
                    ChessBoard2DView(
                        snapshot: snapshot,
                        onTap: { square in
                            lastTappedSquare = square
                            controller.tapSquare(square)
                        },
                        onReady: { boardReady = true },
                        revealed: introLifted,
                        dealsIn: !restoring,
                        onSettled: { boardSettled = true },
                        onLanded: { batch, step in land(batch, step: step) }
                    )
                    .modifier(ResultBackdrop(active: showResult))
                    .padding(.horizontal, 12)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    Spacer(minLength: 4)
                } else {
                    Spacer(minLength: 0)
                }

                if controller.keepsCardStrip {
                    // Always one height, so the flat board keeps its size and the table's rim stays clear.
                    ZStack { moveBar(controller: controller) }
                        .frame(minHeight: 44)
                        .padding(.bottom, -4)
                } else {
                    moveBar(controller: controller)
                }

                ownBar(controller: controller)
                    .onChange(of: snapshot.spokenState) { _, text in
                        guard !text.isEmpty else { return }
                        AccessibilityNotification.Announcement(text).post()
                    }
                    .padding(.horizontal, 16)
                    .opacity(hudOpacity)

                controlRow(controller: controller)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                    .opacity(hudOpacity)
                }
                .animation(.easeInOut(duration: 0.2), value: controller.pendingConfirmMove != nil)
            }

            // Modal layer 3: Promotion picker
            if let pending = controller.pendingPromotion,
               !controller.isFinished {
                promotionOverlay(pending: pending, controller: controller)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }

            // Modal layer 2.5: Augment draft (above promotion)
            // Online the draft waits for the joined card to go: a card under it must not be pickable.
            if controller.setup.augmentsEnabled, online == nil || introLifted,
               lingeringDraft != nil || controller.draftOnScreen != nil {
                DraftOverlayView(controller: controller, visible: introLifted, linger: lingeringDraft) { view, pick in
                    beginDraftLinger(view, pick: pick)
                }
                // Offline it is already there under the "You vs" card, out of reach.
                .allowsHitTesting(introLifted)
                .accessibilityHidden(!introLifted)
                .transition(.opacity)
            }

            // Toast layer: draft notices and refused moves
            if let toast {
                VStack {
                    MatchToast(text: toast) { withAnimation(.easeOut(duration: 0.25)) { self.toast = nil } }
                        .id(toastNotice)
                        .padding(.top, 70)
                        .padding(.horizontal, 24)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Modal layer 1: Match Result ceremony
            if showResult, controller.isFinished, review == nil {
                let reviewAction: (() -> Void)? = if let recorded = controller.recordedMatch,
                                                     store.missingMoves(of: recorded) == nil {
                    {
                        var noAnimation = Transaction()
                        noAnimation.disablesAnimations = true
                        withTransaction(noAnimation) {
                            reviewStage = ReviewStage()
                            review = recorded
                        }
                    }
                } else {
                    nil
                }
                MatchResultView(
                    controller: controller,
                    playAgainTitle: QuickStart.nextTitle(for: controller.setup.mode),
                    rematch: online.map {
                        OnlineRematchState.of($0.session.rematch, friendName: controller.setup.opponentName,
                                              connected: $0.session.connection == .connected)
                    },
                    onPlayAgain: {
                        if let online { online.session.offerRematch() } else { startRematch(from: controller) }
                    },
                    onHome: exitMatch,
                    onReview: reviewAction
                )
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }

            if let reviewRecord = review {
                GameReviewView(
                    record: reviewRecord,
                    backButtonTitle: "Back to Result",
                    stage: reviewStage,
                    onClose: {
                        var noAnimation = Transaction()
                        noAnimation.disablesAnimations = true
                        withTransaction(noAnimation) {
                            reviewed = true
                            review = nil
                        }
                    }
                )
            }
        }
        .animation(.easeInOut(duration: 0.22), value: isTopDown)
        .animation(.easeOut(duration: 0.22), value: controller.pendingPromotion != nil)
        .animation(.easeOut(duration: 0.22), value: lingeringDraft != nil || controller.draftOnScreen != nil)
        // Not a confirmationDialog: iOS draws that as a bubble without its cancel button.
        .alert("Leave Match?", isPresented: $confirmClose) {
            Button("Leave", role: .destructive) { exitMatch() }
            Button("Stay", role: .cancel) {}
        } message: {
            Text(OnlineMatchCopy.leaveMessage)
        }
        .confirmationDialog("Resign Match?", isPresented: $confirmResign, titleVisibility: .visible) {
            Button(online == nil ? "Resign Match" : "Resign", role: .destructive) {
                controller.resign()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(resignMessage(controller))
        }
        .confirmationDialog("Offer Draw?", isPresented: $confirmDraw, titleVisibility: .visible) {
            Button(online == nil ? "Accept Draw" : "Offer Draw") {
                controller.agreeDraw()
            }
            Button(online == nil ? "Decline" : "Cancel", role: .cancel) {}
        } message: {
            Text(drawMessage(controller))
        }
        .sheet(isPresented: $showBoardSettings) {
            MatchBoardSettingsSheet(controller: controller)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.light)
        }
    }

    private func resignMessage(_ controller: MatchController) -> String {
        if online != nil { return OnlineMatchCopy.resignMessage(controller.setup.opponentName) }
        return "This will immediately end the match as a resignation."
    }

    private func drawMessage(_ controller: MatchController) -> String {
        if online != nil { return OnlineMatchCopy.drawMessage(controller.setup.opponentName) }
        let other = controller.playerName(for: controller.activeHumanColor.opponent)
        return "\(other) taps Accept Draw to agree."
    }

    /// What the 3D board shows: the match, or the open review of it on the same board. Nil: no 3D board.
    private func snapshotOnBoard(match snapshot: BoardSnapshot) -> BoardSnapshot? {
        if review != nil {
            switch reviewStage.board {
            case .waiting: break
            case .shows(let step): return step
            case .hidden: return nil
            }
        }
        return reviewed || snapshot.boardView == .topDown ? nil : snapshot
    }

    private func makeSnapshot(for controller: MatchController) -> BoardSnapshot {
        let inputLocked = !controller.isHumanTurn
            || controller.botThinking
            || controller.isFinished
            || controller.pendingPromotion != nil

        return BoardSnapshot(
            matchID: controller.setup.id,
            projection: controller.projection,
            hints: controller.moveHints,
            selected: controller.selectedSquare,
            pendingTo: controller.pendingConfirmMove?.to,
            stagedStep: controller.twinStep?.first,
            batch: controller.animationBatch,
            viewer: controller.viewerColor,
            boardView: controller.settings.boardView,
            boardTheme: boardTheme,
            pieceTheme: pieceTheme,
            showCoordinates: controller.settings.showCoordinates,
            showLegalMoves: controller.settings.showLegalMoves,
            inputLocked: inputLocked,
            rejectSequence: controller.rejectedTaps,
            finish: controller.kingFall,
            effectsHeld: lingeringDraft != nil || controller.draftOnScreen != nil,
            effectSetting: controller.settings.effects,
            lastingID: controller.lastingID,
            effectAudience: controller.effectAudience,
            preview: controller.drawnStep,
            previewSquares: controller.previewSquares,
            swapMarks: controller.swapMarks,
            swapChosen: controller.swapInput?.chosen != nil
        )
    }

    /// A board step landed: its sound and haptic, then the check bell after the last step.
    private func land(_ batch: MoveAnimationBatch, step: Int) {
        if review == nil { noteLanding(batch, step: step) }
        let landing = SoundCues.landing(batch, step: step)
        sound?.schedule(landing.sounds)
        haptics?.schedule(landing.haptics)
    }

    // MARK: - Top Bar & Opponent HUD

    private func topBar(controller: MatchController) -> some View {
        let color = controller.topColor
        let hud = controller.hud(for: color)
        let isBotSide = !controller.isPassAndPlay && color == controller.setup.opponentColor
        let showThinking = isBotSide && controller.botThinking

        return HStack(spacing: 10) {
            GlassIconButton(systemImage: "xmark", tint: Palette.ink, size: 42) {
                // A local match waits on the Play tab; an online one waits for a minute.
                if online == nil { exitMatch() } else { confirmClose = true }
            }
            .accessibilityIdentifier("matchClose")
            .accessibilityLabel("Close Match")

            HStack(spacing: 10) {
                playerAvatar(for: color, controller: controller, size: 40)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(controller.playerName(for: color))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        if hud.kingCapturable {
                            checkChip
                        }
                    }

                    HStack(spacing: 6) {
                        if showThinking {
                            thinkingPill
                        } else if controller.setup.mode == .ranked,
                                  let rank = playerRank(for: color, controller: controller) {
                            compactRankPill(rank: rank)
                        } else {
                            sideLabel(color, controller: controller)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Palette.ink2)
                        }

                        if AppFeatures.augmentDrafts && !hud.pills.isEmpty {
                            HStack(spacing: 3) {
                                ForEach(hud.pills.prefix(3), id: \.id) { pill in
                                    TierGem(tier: pill.tier, size: 15)
                                }
                            }
                        }
                    }
                }

                Spacer(minLength: 4)

                if hud.clockMs != nil {
                    LiveClock(controller: controller, color: color, style: .plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(hudGlassSurface)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("hudTop")
        }
    }

    // MARK: - Centre Turn Pill

    private func turnPill(controller: MatchController) -> some View {
        let turnNumber = controller.projection.fullTurnsCompleted + 1
        let label: String = {
            if let nextDraft = controller.nextDraftFullTurn {
                return "Turn \(turnNumber) · Next Draft: Turn \(nextDraft)"
            }
            return "Turn \(turnNumber)"
        }()

        return Text(label)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(Palette.ink2)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule(style: .continuous).fill(Color(hex: 0xFAF6EA, opacity: 0.78)))
                    .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.75), lineWidth: 1))
                    .shadow(color: Palette.shadow.opacity(0.1), radius: 6, y: 2)
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityIdentifier("turnPill")
    }

    // MARK: - Bottom Player HUD

    @ViewBuilder
    private func ownBar(controller: MatchController) -> some View {
        if let online {
            onlineHUD(controller: controller, session: online.session)
        } else {
            bottomHUD(controller: controller)
        }
    }

    /// The mock-up's bar (name over status, clock at the end), with the augment slots on their
    /// own line: beside them there is no room for the time.
    private func onlineHUD(controller: MatchController, session: OnlineSession) -> some View {
        let color = controller.bottomColor

        return VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 8) {
                playerAvatar(for: color, controller: controller, size: 42)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(controller.playerName(for: color))
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        if controller.hud(for: color).kingCapturable {
                            checkChip
                        }
                    }
                    OnlineOwnStatus(session: session, controller: controller)
                }

                Spacer(minLength: 0)

                LiveClock(controller: controller, color: color, style: .capsule)
                    .fixedSize()
            }

            if AppFeatures.augmentDrafts, controller.setup.augmentsEnabled {
                AugmentSlotsRow(controller: controller, color: color)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(hudGlassSurface)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hudBottom")
    }

    private func bottomHUD(controller: MatchController) -> some View {
        let color = controller.bottomColor
        let hud = controller.hud(for: color)
        let isTurn = controller.projection.sideToMove == color && !controller.isFinished

        return HStack(spacing: 8) {
            playerAvatar(for: color, controller: controller, size: 42)
                .padding(.trailing, 4)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(controller.playerName(for: color))
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    if hud.kingCapturable {
                        checkChip
                    }
                }

                if hud.clockMs != nil {
                    LiveClock(controller: controller, color: color, style: .capsule)
                } else {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(isTurn ? Palette.sage600 : Palette.ink3.opacity(0.4))
                            .frame(width: 7, height: 7)
                        Text(isTurn ? "Your Turn" : (color == .white ? "White" : "Black"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isTurn ? Palette.sage700 : Palette.ink3)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
            }

            Spacer(minLength: 0)

            if AppFeatures.augmentDrafts, controller.setup.augmentsEnabled {
                AugmentSlotsRow(controller: controller, color: color)
            } else if controller.setup.mode == .ranked,
                      let rank = playerRank(for: color, controller: controller) {
                compactRankPill(rank: rank)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(hudGlassSurface)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hudBottom")
    }

    // MARK: - Bottom Control Row

    private func controlRow(controller: MatchController) -> some View {
        let is3D = controller.settings.boardView == .threeD

        return HStack(spacing: 12) {
            GlassIconButton(
                systemImage: is3D ? "square.grid.2x2" : "cube",
                tint: Palette.ink,
                size: 44
            ) {
                let next: BoardView = is3D ? .topDown : .threeD
                store.update { $0.settings.boardView = next }
                controller.updateSettings(store.profile.settings)
                cameraHaptic += 1
            }
            .accessibilityIdentifier("cameraToggle")
            .accessibilityLabel(is3D ? "Switch to Top-Down View" : "Switch to 3D View")

            Spacer(minLength: 0)

            if showsPosition {
                Text(controller.state.position.fen)
                    .font(.system(size: 1))
                    .opacity(0.01)
                    .accessibilityIdentifier("uiTestPosition")
            }

            if isUITestLaunch {
                HStack(spacing: 4) {
                    Text(lastTappedSquare?.description ?? "none")
                        .font(.system(size: 1))
                        .opacity(0.01)
                        .accessibilityIdentifier("uiTestLastTap")
                    Text(boardSettled && introLifted ? "ready" : "loading")
                        .font(.system(size: 1))
                        .opacity(0.01)
                        .accessibilityIdentifier("uiTestBoardReady")
                    Button {
                        controller.tapSquare(.named("e2"))
                        controller.tapSquare(.named("e4"))
                        if controller.pendingConfirmMove != nil {
                            controller.confirmPendingMove()
                        }
                    } label: {
                        Color.white.opacity(0.01)
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("uiTestPlayE2E4")
                    .accessibilityLabel("Play e2 to e4")
                    if ProcessInfo.processInfo.arguments.contains("-uiTestCards") {
                        Button { playQuickPair(controller) } label: {
                            Color.white.opacity(0.01).frame(width: 24, height: 36)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("uiTestQuickPair")
                        .accessibilityLabel("Play a quick pair")
                    }
                }
            }

            if let report = EffectReport.shared { EffectReportProbe(report: report) }

            if FlowTiming.enabled {
                FlowTimingProbe(report: flowReport)
                // -flowTiming only: ends the match without the animated menu (flaky hit points in XCUITest).
                Button { controller.resign() } label: {
                    Color.white.opacity(0.01).frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("uiTestResign")
                .accessibilityLabel("Test Resign")
            }

            Spacer(minLength: 0)

            Menu {
                Button("Board Settings", systemImage: "slider.horizontal.3") {
                    showBoardSettings = true
                }
                if controller.setup.mode == .duel {
                    Button("Offer Draw", systemImage: "equal.circle") {
                        confirmDraw = true
                    }
                    .disabled(online.map { !$0.session.canOfferDraw } ?? false)
                }
                Button("Resign", systemImage: "flag", role: .destructive) {
                    confirmResign = true
                }
                if online != nil {
                    Button("Leave match", systemImage: "rectangle.portrait.and.arrow.right") {
                        confirmClose = true
                    }
                }
            } label: {
                GlassIcon(systemImage: "gearshape.fill", tint: Palette.ink, size: 44)
            }
            .accessibilityIdentifier("matchMenu")
            .accessibilityLabel("Match Menu")
        }
    }

    /// UI tests only: first move, Undo, another first move and the second, each before the last slide ends.
    private func playQuickPair(_ controller: MatchController) {
        func tap(_ from: String, _ to: String) {
            controller.tapSquare(.named(from))
            controller.tapSquare(.named(to))
        }
        Task { @MainActor in
            tap("g1", "f3")
            try? await Task.sleep(for: .milliseconds(90))
            controller.takeBackFirstStep()
            try? await Task.sleep(for: .milliseconds(90))
            tap("b1", "c3")
            try? await Task.sleep(for: .milliseconds(90))
            tap("c3", "d5")
        }
    }

    // MARK: - Confirm Move Bar & Promotion Picker

    /// The strip above the player's HUD: the confirm bar, else the Twin Step prompt and pill.
    @ViewBuilder
    private func moveBar(controller: MatchController) -> some View {
        if controller.pendingPromotion == nil,
           !controller.isFinished {
            if let pendingMove = controller.pendingConfirmMove {
                confirmMoveBar(move: pendingMove, controller: controller)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let input = controller.twinStep {
                HStack(spacing: 8) {
                    cardPrompt(input.first == nil ? "Move the first pawn" : "Move a second pawn", id: "twinStepPrompt")
                    TwinStepPill(controller: controller)
                }
            } else if let input = controller.swapInput {
                HStack(spacing: 8) {
                    cardPrompt(input.chosen == nil ? "Choose a piece to swap" : "Choose its neighbour", id: "swapPrompt")
                    CardPill(title: "Cancel", systemImage: "xmark", identifier: "swapPill",
                             spoken: "Cancel Vanguard Swap") { controller.cancelSwap() }
                }
            } else {
                cardPills(controller: controller)
            }
        }
    }

    /// Double Time's prompt and buttons, and the pills that open Twin Step and Vanguard Swap.
    @ViewBuilder
    private func cardPills(controller: MatchController) -> some View {
        let double = controller.twoStep
        if let double, double.first != nil {
            ViewThatFits(in: .horizontal) {
                secondMoveRow("Now your second move", controller: controller)
                secondMoveRow("Your second move", controller: controller)
                secondMoveRow("Second move", controller: controller)
            }
            .padding(.horizontal, 12)
        } else if double != nil || controller.twinStepAvailable || controller.swapAvailable {
            ViewThatFits(in: .horizontal) {
                turnStartRow(double == nil ? nil : "Double Time: move twice", controller: controller)
                turnStartRow(double == nil ? nil : "Move twice", controller: controller)
            }
            .padding(.horizontal, 12)
        }
    }

    private func turnStartRow(_ prompt: String?, controller: MatchController) -> some View {
        HStack(spacing: 8) {
            if let prompt { cardPrompt(prompt, id: "doubleTimePrompt") }
            if controller.twinStepAvailable { TwinStepPill(controller: controller) }
            if controller.swapAvailable {
                CardPill(title: "Swap", systemImage: "arrow.left.arrow.right", identifier: "swapPill",
                         spoken: "Vanguard Swap, swap two neighbours") { controller.beginSwap() }
            }
        }
    }

    private func secondMoveRow(_ prompt: String, controller: MatchController) -> some View {
        HStack(spacing: 8) {
            cardPrompt(prompt, id: "doubleTimePrompt")
            CardPill(title: "Just one move", systemImage: "checkmark", identifier: "justOneMove") {
                controller.playJustOneMove()
            }
            CardPill(title: "Undo", systemImage: "arrow.uturn.backward", identifier: "undoFirstMove",
                     spoken: "Undo the first move") { controller.takeBackFirstStep() }
        }
    }

    private func cardPrompt(_ text: String, id: String) -> some View {
        Text(text)
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(hudGlassSurface)
            .accessibilityIdentifier(id)
            .transition(.opacity)
    }

    private func confirmMoveBar(move: MoveHint, controller: MatchController) -> some View {
        HStack(spacing: 8) {
            Text(move.confirmTitle)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityIdentifier("confirmTitle")

            Spacer(minLength: 0)

            Button("Cancel") {
                controller.cancelPendingMove()
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Palette.ink2)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color.white.opacity(0.75)))
            .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
            .accessibilityIdentifier("cancelMove")

            Button("Confirm") {
                controller.confirmPendingMove()
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Capsule().fill(Gradients.sageButton))
            .accessibilityIdentifier("confirmMove")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, controller.keepsCardStrip ? 5 : 10)
        .background(hudGlassSurface)
    }

    private func promotionOverlay(pending: PendingPromotion, controller: MatchController) -> some View {
        let moverColor = controller.projection.sideToMove

        return ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture { controller.cancelPromotion() }

            VStack(spacing: 14) {
                Text("PROMOTE PAWN")
                    .capsStyle(Palette.ink2)

                HStack(spacing: 10) {
                    ForEach(pending.choices, id: \.self) { kind in
                        Button {
                            controller.choosePromotion(kind)
                        } label: {
                            VStack(spacing: 4) {
                                ChessPiece2DView(kind: kind, color: moverColor, pieceTheme: pieceTheme)
                                    .frame(width: 36, height: 36)
                                Text(promotionTitle(kind))
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(Palette.ink2)
                            }
                            .frame(width: 64, height: 72)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color.white.opacity(0.85))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Palette.goldRim.opacity(0.6), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.pressable)
                        .accessibilityIdentifier("promote-\(promotionTitle(kind).lowercased())")
                    }
                }

                Button("Cancel") {
                    controller.cancelPromotion()
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.ink2)
                .padding(.top, 2)
            }
            .padding(20)
            .cardSurface(.ivory, radius: 22)
            .padding(.horizontal, 24)
        }
    }

    // MARK: - HUD Subviews

    private var hudGlassSurface: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(.ultraThinMaterial)
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color(hex: 0xFAF6EA, opacity: 0.72))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.75), lineWidth: 1)
            )
            .shadow(color: Palette.shadow.opacity(0.14), radius: 10, y: 4)
    }

    private var thinkingPill: some View {
        HStack(spacing: 5) {
            ProgressView()
                .controlSize(.mini)
                .tint(Palette.sage600)
            Text("Thinking...")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.sage700)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(Palette.sageTint))
    }

    private var checkChip: some View {
        Text("CHECK")
            .font(.system(size: 9.5, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(Palette.loss)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Palette.lossTint))
    }

    private func compactRankPill(rank: Rank) -> some View {
        HStack(spacing: 4) {
            RankBadge(rank: rank, size: 17)
            Text(rank.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.ink2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(
            Capsule()
                .fill(Color.white.opacity(0.65))
                .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
        )
    }

    @ViewBuilder
    private func sideLabel(_ color: PlayerColor, controller: MatchController) -> some View {
        if let online {
            OnlineFriendStatus(session: online.session, controller: controller, color: color)
        } else {
            Text(color == .white ? "White" : "Black")
        }
    }

    @ViewBuilder
    private func playerAvatar(for color: PlayerColor, controller: MatchController, size: CGFloat) -> some View {
        if controller.isPassAndPlay {
            if color == (controller.setup.playedWhite ? .white : .black) {
                Avatar(profile: store.profile, size: size, ring: 2.5, showLevel: true)
            } else {
                let name = controller.playerName(for: color)
                let initial = String(name.prefix(1)).uppercased()
                Avatar(content: .monogram(initial.isEmpty ? "P" : initial, hue: 0.56), size: size, ring: 2.5, level: nil)
            }
        } else if color == controller.setup.humanColor {
            Avatar(profile: store.profile, size: size, ring: 2.5, showLevel: true)
        } else if let bot = controller.setup.opponent {
            Avatar(bot: bot, size: size, ring: 2.5, showLevel: true)
        } else {
            let name = controller.playerName(for: color)
            let initial = String(name.prefix(1)).uppercased()
            Avatar(content: .monogram(initial.isEmpty ? "O" : initial, hue: 0.12), size: size, ring: 2.5, level: nil)
        }
    }

    private func playerRank(for color: PlayerColor, controller: MatchController) -> Rank? {
        guard !controller.isPassAndPlay else { return nil }
        if color == controller.setup.humanColor {
            return store.profile.rank
        }
        return controller.setup.opponent?.rank
    }

    private func promotionTitle(_ kind: PieceKind) -> String {
        switch kind {
        case .queen: return "Queen"
        case .rook: return "Rook"
        case .bishop: return "Bishop"
        case .knight: return "Knight"
        default: return "Piece"
        }
    }

    // MARK: - Loop, Lifecycle & Actions

    @MainActor
    private func runMatchLoop() async {
        guard let controller else { return }
        if online == nil { savedMatches?.open(controller) }
        let clock = ContinuousClock()
        var lastTick = clock.now
        var clocksRan = false
        var botTask: Task<Void, Never>?
        defer { botTask?.cancel() }

        while !Task.isCancelled {
            try? await clock.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { break }
            if online == nil, leaving { break }

            let now = clock.now
            let elapsed = lastTick.duration(to: now)
            lastTick = now
            // Online clocks are the referee's: they run while this board still loads.
            guard online != nil || (boardSettled && introLifted) else { continue }
            let ms = Int(elapsed.components.seconds) * 1000
                + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
            if ms > 0 {
                controller.runClock(elapsedMs: ms)
            }
            if online == nil, !clocksRan {
                clocksRan = true
                savedMatches?.clocksRun(in: controller)
            }

            if controller.needsBotAction
                && !controller.botThinking
                && !controller.isPaused
                && !controller.isFinished {
                controller.setBotThinking(true)
                botTask?.cancel()
                botTask = Task { @MainActor in
                    let delayMs = isUITestLaunch ? 1600 : Int.random(in: 450...800)
                    try? await Task.sleep(for: .milliseconds(delayMs))
                    // The bot's move would cut off the clip of a card just picked or used.
                    let patience = clock.now + .seconds(5)
                    while !Task.isCancelled, effectVeil.isBusy(), clock.now < patience {
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                    guard !Task.isCancelled else {
                        controller.setBotThinking(false)
                        return
                    }
                    guard controller.needsBotAction,
                          !controller.isFinished,
                          !controller.isPaused,
                          let request = controller.botSearchRequest() else {
                        controller.setBotThinking(false)
                        return
                    }
                    EffectReport.shared?.meter.search(true)
                    let action = await Task.detached(priority: .userInitiated) {
                        MatchController.searchBotAction(request)
                    }.value
                    EffectReport.shared?.meter.search(false)
                    guard !Task.isCancelled else {
                        controller.setBotThinking(false)
                        return
                    }
                    if let action {
                        _ = controller.applyBotAction(action, for: request)
                    }
                    controller.setBotThinking(false)
                }
            }
        }
    }

    /// Check stamp and the start of the checkmate impact follow the board's landings.
    private func noteLanding(_ batch: MoveAnimationBatch, step: Int) {
        guard let controller, batch.sequence == controller.animationBatch.sequence else { return }
        if controller.isFinished {
            if step == FinishSequence.impactStep(batch.events) { moments.finalLanding = true }
        } else if batch.givesCheck, step == batch.events.count - 1 {
            moments.checks += 1
        }
    }

    private func handleMatchFinished(_ finished: Bool) {
        finishTask?.cancel()
        finishTask = nil
        guard finished, !leaving, let controller, let reason = controller.endReason else { return }
        if online == nil, let savedMatches {
            savedMatches.finish(controller)
        } else {
            controller.recordIfFinished(into: store)
            online?.session.noteRecorded()
        }
        let sequence = FinishSequence(reason: reason, steps: controller.animationBatch.events.count,
                                      reduceMotion: reduceMotion, fullEffects: showsFullEffects(controller))
        finishTask = Task { @MainActor in
            await playFinish(sequence, of: controller)
        }
    }

    /// The 3D board is on screen and draws its effects at the full level.
    private func showsFullEffects(_ controller: MatchController) -> Bool {
        AppFeatures.showsBoardEffects && controller.settings.boardView == .threeD && !EffectMemory.shared.isRough
            && EffectLevel.now(setting: controller.settings.effects, reduceMotion: reduceMotion) == .full
    }

    /// Final landing → flash, sound and rumble → result. Cancelled by a rematch or leaving the match.
    @MainActor
    private func playFinish(_ sequence: FinishSequence, of finished: MatchController) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(sequence.landingTimeout))
        func tapped() -> Bool { sequence.tapOpensResult && moments.resultRequested }
        while !moments.finalLanding, !tapped(), clock.now < deadline {
            try? await clock.sleep(for: .milliseconds(16))
            if Task.isCancelled { return }
        }
        let landed = clock.now
        if sequence.kingFalls {
            try? await clock.sleep(for: .seconds(sequence.impactDelay))
            if Task.isCancelled { return }
            if sequence.flashes { moments.flashes += 1 }
            sound?.play(.checkmate)
            // Long rumble: heavy landings close enough to run together.
            for _ in 0..<6 {
                haptics?.play(.land(.king))
                try? await clock.sleep(for: .milliseconds(80))
                if Task.isCancelled { return }
            }
        }
        let opening = landed.advanced(by: .seconds(sequence.resultDelay))
        while sequence.tapOpensResult, !tapped(), clock.now < opening {
            try? await clock.sleep(for: .milliseconds(16))
            if Task.isCancelled { return }
        }
        if !tapped() { try? await clock.sleep(until: opening, tolerance: nil) }
        guard !Task.isCancelled, controller === finished else { return }
        sound?.play(resultCue(for: finished))
        withAnimation(reduceMotion ? Motion.fade : Motion.hero) { showResult = true }
    }

    private func resultCue(for controller: MatchController) -> SoundCue {
        switch controller.matchResult {
        case .draw?: .draw
        case .win?: .win
        default: controller.isPassAndPlay ? .win : .loss
        }
    }

    /// Keeps the picked draft on screen: pop + glow, hold 0.45 s, fly to the slots, fade.
    /// Runs before the pick reaches the controller, so the active player is still the picker.
    /// In Same phone the next player's cards follow once it is done.
    private func beginDraftLinger(_ view: DraftView, pick: AugmentID) {
        guard let picker = controller?.activeHumanColor else { return }
        lingeringDraft = DraftLinger(view: view, pick: pick, picker: picker)
        let setupID = controller?.setup.id
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 250 : 450))
            // Online the card stays until the referee has the pick and the friend has chosen.
            while controller?.setup.id == setupID, controller?.draftPickHeld == true {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard controller?.setup.id == setupID, lingeringDraft?.pick == pick else { return }
            // A pick that never arrived: the cards open again.
            if online != nil, controller?.activeDraftView != nil {
                lingeringDraft = nil
                return
            }
            withAnimation(reduceMotion ? Motion.fade : Motion.settle) { lingeringDraft?.flying = true }
            if !reduceMotion { try? await Task.sleep(for: .milliseconds(320)) }
            guard controller?.setup.id == setupID else { return }
            withAnimation(.easeOut(duration: 0.2)) { lingeringDraft = nil }
        }
    }

    /// One tap from the result to the next game: Ranked re-matchmakes, Casual and Duel rematch.
    private func startRematch(from current: MatchController) {
        let nextSetup = QuickStart.next(after: current.setup, profile: store.profile)
        store.remember(nextSetup)
        FlowTiming.markTap()
        withAnimation(reduceMotion ? Motion.fade : Motion.hero) { showResult = false }
        if reviewed { boardReady = false }
        review = nil
        reviewed = false
        finishTask?.cancel()
        finishTask = nil
        moments = MatchMoments()
        lingeringDraft = nil
        boardSettled = false
        arrivalOver = true
        introLifted = false
        controller = MatchController(setup: nextSetup, settings: store.profile.settings)
    }

    /// Waits for the flight, brings the card in and lets the board load under it, then lifts the
    /// cover once the board is ready and a short readable floor has passed (1 s, none in UI tests).
    /// `MatchIntroTiming` holds the rules, with a backstop for a board that never reports.
    @MainActor
    private func runIntro() async {
        guard controller != nil else { return }
        let clock = ContinuousClock()
        if trip?.arrival == .flight, !landed {
            while let trip, !trip.hasLanded(at: Date()) {
                try? await clock.sleep(for: .milliseconds(16))
                if Task.isCancelled { return }
            }
            FlowTiming.markCard()
            withAnimation(.easeOut(duration: MatchIntroTiming.cardEntrance)) { landed = true }
        }
        let start = clock.now
        if !restoring { sound?.schedule([TimedCue(cue: .matchFound, delay: 0.25)], gain: 0.8) }
        let heldBoard = !boardAllowed
        if heldBoard {
            try? await clock.sleep(for: .seconds(MatchIntroTiming.boardDelay))
            if Task.isCancelled { return }
            boardMounted = true
        }
        let floor: TimeInterval = skipsIntroFloor || restoring || online?.skipsCardFloor == true ? 0 : MatchIntroTiming.readableFloor
        var reported = false
        while !Task.isCancelled {
            let elapsed = Double(PhaseTimeline.ms(start.duration(to: clock.now))) / 1000
            if let online {
                let boardIn = MatchIntroTiming.canLift(elapsed: elapsed, boardReady: boardReady, floor: 0,
                                                       heldBoard: heldBoard)
                if online.started(boardIn: boardIn, reported: &reported), elapsed >= floor { break }
            } else if MatchIntroTiming.canLift(elapsed: elapsed, boardReady: boardReady, floor: floor,
                                               heldBoard: heldBoard) {
                break
            }
            try? await clock.sleep(for: .milliseconds(50))
        }
        guard !Task.isCancelled else { return }
        introLifted = true
        FlowTiming.markPlayable()
        flowReport = FlowTiming.lastReport
    }

    private func skipFlight() {
        guard let trip, !trip.hasLanded(at: Date()) else { return }
        skippedAt = Date()
    }

    /// Says why a move was refused; the next tap takes the text away or replaces it.
    private func showNotice(_ notice: MoveNotice?, replacing old: MoveNotice?) {
        withAnimation(reduceMotion ? Motion.fade : Motion.pop) {
            if let notice {
                toastNotice = notice.number
                toast = notice.text
            } else if toast == old?.text {
                toast = nil
            }
        }
        if let notice { AccessibilityNotification.Announcement(notice.text).post() }
    }

    /// Shows a toast after a draft stage resolves: skipped stage or an auto-pick on timeout.
    private func announceDraft() {
        guard let controller, controller.setup.augmentsEnabled,
              let record = controller.state.draftHistory.last else { return }
        let idx = controller.activeHumanColor.rawValue
        let pick: AugmentID? = record.picks.indices.contains(idx) ? record.picks[idx] : nil
        let message: String?
        if pick == nil {
            message = "No \(record.tier.description) augments left. Stage skipped"
        } else if let auto = controller.lastAutoPickedAugment {
            message = "Auto-picked \(AugmentLibrary.info(auto)?.name ?? auto.rawValue)"
        } else {
            message = nil
        }
        guard let message else { return }
        withAnimation(reduceMotion ? Motion.fade : Motion.pop) { toast = message }
        sound?.play(.toast)
        haptics?.play(.snap)
    }

    /// Clock ticks each second under 10 s on the human's clock; ticks and beeps in the last 5 s of a draft.
    @MainActor
    private func runSoundTicker() async {
        var lastClockSecond = -1
        var lastDraftSecond = -1
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
            guard let controller, introLifted, !controller.isFinished else { continue }
            if controller.activeDraftView != nil {
                guard controller.setup.timeControl.minutes != nil else { continue }
                let second = Int((Double(controller.liveDraftRemainingMs) / 1000).rounded(.up))
                if second != lastDraftSecond, let cue = DraftCountdown.cue(second: second) {
                    sound?.play(cue.cue, pitch: cue.pitch)
                }
                lastDraftSecond = second
            } else if controller.isHumanTurn,
                      let ms = controller.liveClockMs(for: controller.activeHumanColor), ms > 0, ms < 10_000 {
                let second = Int((Double(ms) / 1000).rounded(.up))
                if second != lastClockSecond {
                    sound?.play(.clockTick)
                    haptics?.play(.heartbeat)
                }
                lastClockSecond = second
            }
        }
    }

    private func exitMatch() {
        finishTask?.cancel()
        leaving = true
        if let online {
            online.leave(into: store)
        } else if let controller {
            savedMatches?.close(controller)
        }
        if let onExit {
            onExit()
        } else {
            dismiss()
        }
    }
}

// MARK: - Clock Badge

/// Reads the running clock on its own. It changes ten times a second; read in `MatchView`, every
/// change rebuilt the whole screen, the open match menu included.
private struct LiveClock: View {
    let controller: MatchController
    let color: PlayerColor
    let style: ClockBadge.Style

    var body: some View {
        if let ms = controller.liveClockMs(for: color) {
            ClockBadge(ms: ms, running: controller.hud(for: color).clockRunning, style: style)
        }
    }
}

private struct ClockBadge: View {
    enum Style { case plain, capsule }

    let ms: Int
    let running: Bool
    let style: Style

    @State private var pulse = false
    @State private var lowBeat = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isLow: Bool { ms < 10_000 }

    private var foreground: Color {
        if isLow { return Palette.loss }
        return running ? Palette.sage700 : Palette.ink2
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: running ? "stopwatch.fill" : "hourglass")
                .font(.system(size: 11, weight: .semibold))
                .opacity(running && pulse ? 0.45 : 1.0)
            Text(Format.clock(milliseconds: ms))
                .font(.system(size: style == .plain ? 15.5 : 12.5, weight: .bold).monospacedDigit())
                .lineLimit(1)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, style == .capsule ? 9 : 4)
        .padding(.vertical, style == .capsule ? 3.5 : 2)
        // Under 10 s the badge throbs once a second with the heartbeat haptic.
        .scaleEffect(lowBeat ? 1.12 : 1)
        .onChange(of: isLow && running ? (ms + 999) / 1000 : -1) { _, second in
            guard second > 0, !reduceMotion else { return }
            withAnimation(.spring(response: 0.12, dampingFraction: 0.45)) { lowBeat = true }
            withAnimation(.easeOut(duration: 0.35).delay(0.12)) { lowBeat = false }
        }
        .background {
            if style == .capsule {
                Capsule(style: .continuous)
                    .fill(isLow ? Palette.lossTint : (running ? Palette.sageTint : Color.white.opacity(0.6)))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(isLow ? Palette.loss.opacity(0.5) : (running ? Palette.teal.opacity(0.5) : Palette.hairline), lineWidth: 1)
                    )
            }
        }
        .onAppear { updatePulse(running) }
        .onChange(of: running) { _, nowRunning in updatePulse(nowRunning) }
    }

    private func updatePulse(_ active: Bool) {
        if active {
            withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true)) {
                pulse = true
            }
        } else {
            withAnimation(.default) {
                pulse = false
            }
        }
    }
}

// MARK: - In-Match Board Settings Sheet

private struct MatchBoardSettingsSheet: View {
    let controller: MatchController

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private var selectedTheme: BoardTheme {
        BoardTheme(rawValue: store.profile.boardTheme) ?? .courtyard
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("THEME")
                            .capsStyle()
                            .padding(.leading, 4)
                        HStack(spacing: 10) {
                            ForEach(BoardTheme.allCases, id: \.self) { theme in
                                Button {
                                    store.update { $0.boardTheme = theme.rawValue }
                                } label: {
                                    Text(theme.title)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(selectedTheme == theme ? Palette.sage700 : Palette.ink2)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(selectedTheme == theme ? Palette.sageTint : Color.white.opacity(0.7))
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(selectedTheme == theme ? Palette.sage600 : Palette.hairline, lineWidth: 1.2)
                                        )
                                }
                                .buttonStyle(.pressable)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("BOARD")
                            .capsStyle()
                            .padding(.leading, 4)
                        VStack(spacing: 0) {
                            HStack(spacing: 12) {
                                IconTile(systemImage: "cube", color: Palette.sage600)
                                Text("View")
                                    .font(.system(size: 16))
                                    .foregroundStyle(Palette.ink)
                                Spacer()
                                PillSegmented(options: BoardView.allCases, selection: setting(\.boardView), compact: true) {
                                    $0.title
                                }
                                .frame(width: 164)
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 54)

                            Divider().overlay(Palette.divider).padding(.leading, 56)
                            toggleRow("Legal Move Hints", icon: "eye", tile: Palette.sage500, key: \.showLegalMoves)
                            Divider().overlay(Palette.divider).padding(.leading, 56)
                            toggleRow("Coordinates", icon: "character", tile: Color(hex: 0xA89E8A), key: \.showCoordinates)
                            Divider().overlay(Palette.divider).padding(.leading, 56)
                            toggleRow("Confirm Moves", icon: "checkmark", tile: Palette.sage600, key: \.confirmMoves)
                            Divider().overlay(Palette.divider).padding(.leading, 56)
                            toggleRow("Auto-Queen", icon: "crown.fill", tile: Palette.gold, key: \.autoQueen)
                        }
                        .cardSurface(radius: 20)
                    }
                }
                .padding(20)
            }
            .background(ParchmentBackground())
            .navigationTitle("Board Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.sage700)
                }
            }
        }
    }

    private func setting<T>(_ key: WritableKeyPath<GameSettings, T>) -> Binding<T> {
        Binding(
            get: { store.profile.settings[keyPath: key] },
            set: { value in
                store.update { $0.settings[keyPath: key] = value }
                controller.updateSettings(store.profile.settings)
            }
        )
    }

    private func toggleRow(_ title: String, icon: String, tile: Color, key: WritableKeyPath<GameSettings, Bool>) -> some View {
        HStack(spacing: 12) {
            IconTile(systemImage: icon, color: tile)
            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(Palette.ink)
            Spacer()
            Toggle("", isOn: setting(key))
                .labelsHidden()
                .tint(Palette.sage600)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 54)
    }
}

/// Selection / illegal-tap feedback and the clock ticker, split out of `MatchView.body`
/// to keep its modifier chain small enough for the type checker.
private struct MatchFeedback: ViewModifier {
    let controller: MatchController?
    let ticker: @MainActor () async -> Void

    @Environment(\.sound) private var sound
    @Environment(\.haptics) private var haptics

    func body(content: Content) -> some View {
        content
            .task(id: controller?.setup.id) {
                await ticker()
            }
            .onChange(of: controller?.selectedSquare) { _, square in
                guard square != nil else { return }
                sound?.play(.select)
                haptics?.play(.pickup)
            }
            .onChange(of: controller?.rejectedTaps) { old, new in
                guard let old, let new, new > old else { return }
                sound?.play(.illegal)
                haptics?.play(.illegal)
            }
    }
}
