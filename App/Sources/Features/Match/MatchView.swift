import SwiftUI
import AppCore
import ChessCore

/// Live 3D chess match screen: full-bleed RealityKit board, one bar at the top, the menu button and
/// the actions below, bot/clock loop, and modal overlays.
struct MatchView: View {
    let setup: MatchSetup
    /// How the player gets here from the Play tab. `nil` opens with the card up at once.
    var flight: GardenFlightPlan? = nil
    /// A match to go on with, as it was left.
    var saved: SavedMatch? = nil
    /// The system rebuilt this screen while the app went on running: the match that was on it.
    @State private var stillOpen: SavedMatch?
    private var resumed: SavedMatch? { stillOpen ?? saved }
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
    /// The picked draft stays up briefly while its card flies down (7a2).
    @State private var lingeringDraft: DraftLinger?
    @State private var introShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showResult = false
    @State private var review: MatchRecord?
    /// Where a review opens that was on the screen when the app was closed.
    @State private var reviewStart: Int?
    /// What the open review shows on this match's 3D board.
    @State private var reviewStage = ReviewStage()
    /// Where the player has panned and zoomed the 3D board.
    @State private var look = BoardLookControl()
    /// A review was closed: the board and HUD of the match are gone until a rematch.
    @State private var reviewed = false
    @State private var confirmClose = false
    @State private var confirmResign = false
    @State private var confirmDraw = false
    /// The match is being left: nothing is celebrated any more, and a local match stands still.
    @State private var leaving = false
    @State private var showBoardSettings = false
    @State private var showMenu = false
    @State private var showMoves = false
    /// The card the menu opens with, by its row's identifier.
    @State private var menuCard: String?
    @State private var screenHeight: CGFloat = 667
    @State private var hidesOwnFlower = false
    /// Picked in the menu; done once the menu has closed.
    @State private var menuChoice: MatchMenuChoice?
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
        guard let flight, flight.arrival != .instant, !arrivalOver, stillOpen == nil else { return nil }
        return skippedAt.map { flight.skipping(at: $0) } ?? flight
    }

    /// A saved match comes back without ceremony: no card, no sound, no deal-in. Its rematch has them.
    private var restoring: Bool { resumed != nil && !arrivalOver }

    private var showsCard: Bool { landed || trip?.arrival != .flight }
    private var boardAllowed: Bool { boardMounted || trip == nil }

    /// The 2D board is up.
    private var isFlat: Bool {
        (controller?.settings ?? store.profile.settings).boardView == .topDown
    }

    /// The dark ground of the draft is up.
    private var drafting: Bool {
        controller?.draftOnScreen != nil || lingeringDraft?.flying == false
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
            // Only the status bar goes light over the green ground and the draft; the controls keep their light look.
            .environment(\.colorScheme, .light)
            .preferredColorScheme(introLifted && (isFlat || drafting) ? .dark : .light)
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

            if let check = moments.check, !showResult, let controller {
                MatchLayoutReader { layout in
                    CheckLabel(check: check)
                        .position(layout.checkLabel(over: check.king, viewer: controller.viewerColor, flat: isFlat,
                                                    look: look.look))
                }
                .allowsHitTesting(false)
            }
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

            // Over the online banner: both stand at the same place, and the toast soon goes.
            if let toast, !showResult {
                MatchLayoutReader { layout in
                    MatchToast(text: toast) { withAnimation(.easeOut(duration: 0.25)) { self.toast = nil } }
                        .id(toastNotice)
                        .frame(maxWidth: MatchLayout.toastMaxWidth)
                        .placed(above: layout.toastBottom)
                }
                .allowsHitTesting(false)
                .transition(reduceMotion ? .opacity : .offset(y: 14).combined(with: .opacity))
                .zIndex(12)
            }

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
        .onGeometryChange(for: CGFloat.self) { geo in
            geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
        } action: { screenHeight = $0 }
        .onGeometryChange(for: Bool.self) { geo in
            let inset = geo.safeAreaInsets
            return MatchLayout(size: CGSize(width: geo.size.width + inset.leading + inset.trailing,
                                            height: geo.size.height + inset.top + inset.bottom),
                               safeTop: inset.top, safeBottom: inset.bottom).hidesOwnFlower
        } action: { hidesOwnFlower = $0 }
        .task(id: introLifted) {
            coverGone = false
            guard introLifted else { return }
            try? await Task.sleep(for: .seconds(coverSeconds))
            if !Task.isCancelled { coverGone = true }
        }
        .onAppear {
            FlowTiming.markAppear()
            if controller == nil {
                if online == nil { stillOpen = savedMatches?.matchStillOpen() }
                controller = online?.controller ?? FlowTiming.measure(.matchInit) {
                    resumed?.makeController(settings: store.profile.settings)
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
            // The review of this match keeps its own seat; board and table change together.
            GardenStill(framing: review == nil ? .match : .fitted)
                .equatable()
                .modifier(TableCloseUp(king: isFlat || reduceMotion || review != nil ? nil : controller?.kingFall,
                                       look: look,
                                       viewer: controller?.viewerColor ?? .white))
                .ignoresSafeArea()
                .modifier(ResultBackdrop(active: showResult && review == nil))
            themeGradient(style: style)
                .opacity(MatchVeil.opacity)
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
                colors: [style.ambientGlow.opacity(MatchVeil.glow), .clear],
                center: MatchVeil.glowCentre,
                startRadius: MatchVeil.glowRadii.lowerBound,
                endRadius: MatchVeil.glowRadii.upperBound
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
            let flies = trip.arrival == .flight
            GardenSceneView(flightStart: flies ? trip.flightStart : .distantPast, paused: scenePhase != .active,
                            idleStart: trip.idleStart, landed: landed || !flies,
                            board: GardenBoard.Look(profile: store.profile, viewer: controller?.viewerColor ?? setup.humanColor))
                .ignoresSafeArea()
            if flies {
                if !landed {
                    Button { skipFlight() } label: {
                        Color.clear.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .ignoresSafeArea()
                    .accessibilityLabel("Skip Flight")
                    .accessibilityIdentifier("skipFlight")
                }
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
                    framing: isReviewing ? .fitted : .match,
                    onAnyTap: { if controller.isFinished, !showResult { moments.resultRequested = true } },
                    look: look,
                    canLook: isReviewing || (introLifted && !controller.isFinished)
                )
                .modifier(ResultBackdrop(active: showResult && !isReviewing))
                .ignoresSafeArea()
                .transition(.opacity)
                .accessibilitySortPriority(1)
            }

            if !reviewed, !isReviewing {
                MatchLayoutReader { layout in
                    if isTopDown {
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
                        .placed(in: layout.flatBoard)
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        .accessibilitySortPriority(1)
                    }
                    if isTopDown {
                        ForEach(flowers(controller), id: \.isOwn) { flower in
                            if let place = layout.flatFlower(own: flower.isOwn) {
                                SixfoldFlowerView(count: flower.count)
                                    .placed(in: place)
                                    .accessibilityElement()
                                    .accessibilityHidden(!isUITestLaunch)
                                    .accessibilityLabel(flower.spoken)
                                    .accessibilityIdentifier(flower.isOwn ? "sixfoldFlower-own" : "sixfoldFlower-other")
                            }
                        }
                        .opacity(hudOpacity)
                    }
                    hud(controller: controller, layout: layout)
                        .opacity(hudOpacity)
                }
                .onChange(of: snapshot.spokenState) { _, text in
                    guard !text.isEmpty else { return }
                    AccessibilityNotification.Announcement(text).post()
                }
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

            // Modal layer 1: Match Result ceremony
            if showResult, controller.isFinished, review == nil {
                let reviewAction: (() -> Void)? = if let recorded = controller.recordedMatch,
                                                     store.missingMoves(of: recorded) == nil {
                    {
                        var noAnimation = Transaction()
                        noAnimation.disablesAnimations = true
                        withTransaction(noAnimation) {
                            reviewStage = ReviewStage()
                            reviewStart = nil
                            review = recorded
                        }
                    }
                } else {
                    nil
                }
                MatchResultView(
                    controller: controller,
                    returns: restoring && resumed?.isFinished == true,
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
                    stageLook: look,
                    startStep: reviewStart,
                    onStep: { savedMatches?.noteReview(step: $0, of: controller) },
                    onClose: {
                        savedMatches?.noteReview(step: nil, of: controller)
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
        .modifier(LookResets(look: look, match: controller.setup.id, viewer: controller.viewerColor,
                             finished: controller.isFinished, reviewing: isReviewing, flat: isFlat))
        .animation(.easeInOut(duration: 0.22), value: isTopDown)
        .animation(.easeOut(duration: 0.22), value: controller.pendingPromotion != nil)
        .animation(.easeOut(duration: 0.22), value: lingeringDraft != nil || controller.draftOnScreen != nil)
        // Alerts, not confirmationDialogs: iOS draws those as bubbles without their cancel button.
        .alert("Leave Match?", isPresented: $confirmClose) {
            Button("Leave", role: .destructive) { exitMatch() }
            Button("Stay", role: .cancel) {}
        } message: {
            Text(OnlineMatchCopy.leaveMessage)
        }
        .alert("Resign Match?", isPresented: $confirmResign) {
            Button(online == nil ? "Resign Match" : "Resign", role: .destructive) {
                controller.resign()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(resignMessage(controller))
        }
        .alert("Offer Draw?", isPresented: $confirmDraw) {
            Button(online == nil ? "Accept Draw" : "Offer Draw") {
                controller.agreeDraw()
            }
            Button(online == nil ? "Decline" : "Cancel", role: .cancel) {}
        } message: {
            Text(drawMessage(controller))
        }
        .sheet(isPresented: $showMenu, onDismiss: runMenuChoice) { [menuCard] in
            MatchMenu(
                controller: controller,
                canOfferDraw: controller.setup.mode == .duel ? online?.session.canOfferDraw ?? true : nil,
                maxHeight: screenHeight * 0.92,
                openRow: menuCard,
                onBoardView: { view in
                    showBoard(view, controller: controller)
                    showMenu = false
                },
                onChoice: { choice in
                    menuChoice = choice
                    showMenu = false
                }
            )
        }
        // What comes up now must not wait unseen under the menu.
        .onChange(of: menuBlocker(controller)) { _, _ in
            menuChoice = nil
            showMenu = false
            showMoves = false
        }
        .sheet(isPresented: $showMoves) { MoveListSheet(controller: controller) }
        .sheet(isPresented: $showBoardSettings) {
            MatchBoardSettingsSheet(controller: controller)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.light)
        }
    }

    /// Changes when a draft opens, the friend offers a draw, the match ends or the next one starts.
    private func menuBlocker(_ controller: MatchController) -> MenuBlocker {
        MenuBlocker(match: controller.setup.id, drafting: controller.draftOnScreen != nil,
                    drawOffered: online?.session.draw == .offeredByFriend, finished: controller.isFinished)
    }

    private struct MenuBlocker: Equatable {
        let match: UUID
        let drafting: Bool
        let drawOffered: Bool
        let finished: Bool
    }

    private func runMenuChoice() {
        let choice = menuChoice
        menuChoice = nil
        switch choice {
        case .moves: showMoves = true
        case .boardSettings: showBoardSettings = true
        case .offerDraw: confirmDraw = true
        case .resign: confirmResign = true
        // A local match waits on the Play tab; an online one waits for a minute.
        case .leave: if online == nil { exitMatch() } else { confirmClose = true }
        case nil: break
        }
    }

    private func showBoard(_ view: BoardView, controller: MatchController) {
        guard view != controller.settings.boardView else { return }
        store.update { $0.settings.boardView = view }
        controller.updateSettings(store.profile.settings)
        cameraHaptic += 1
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
            fallDelay: finishSequence(controller)?.fallDelay ?? 0,
            hidesOwnFlower: hidesOwnFlower,
            spokenFlowers: flowers(controller).map(\.spoken),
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

    // MARK: - Bar, menu button and actions

    @ViewBuilder
    private func hud(controller: MatchController, layout: MatchLayout) -> some View {
        MatchTopBar(controller: controller, session: online?.session, countsToDraft: layout.foeCards == nil)
            .placed(in: layout.bar)
            .accessibilitySortPriority(2)

        let openFoeCard = { (slot: Int) in
            menuCard = "foeAugment-\(slot)"
            showMenu = true
        }
        if let row = layout.foeCards {
            HStack(spacing: 6) {
                FoeCards(controller: controller, compact: false, onOpen: openFoeCard)
                Spacer(minLength: 0)
                AugmentCountdownChip(controller: controller)
            }
            .placed(in: row)
        }
        // Without cards the counters take the free row.
        let shift = controller.setup.augmentsEnabled ? 0 : -layout.foeCardsRow
        HStack(spacing: 4) {
            if layout.foeCards == nil { FoeCards(controller: controller, compact: true, onOpen: openFoeCard) }
            CaptureCounter(controller: controller, color: controller.topColor, pieceTheme: pieceTheme, showsPieces: isFlat)
        }
        .placed(in: layout.topCaptures.offsetBy(dx: 0, dy: shift))
        CaptureCounter(controller: controller, color: controller.bottomColor, pieceTheme: pieceTheme,
                       showsPieces: isFlat || layout.coversFrontRow && controller.ownedAugments(of: controller.bottomColor) > 0)
            .placed(in: layout.bottomCaptures.offsetBy(dx: 0, dy: shift))

        testControls(controller: controller)
            // Over the counter on the right, which takes no touches.
            .frame(width: layout.bar.width, alignment: .trailing)
            .offset(x: layout.bar.minX, y: layout.bottomCaptures.minY)

        let actions = MatchActions(controller: controller)
        if layout.foeCards != nil || actions.isIdle {
            MoveStrip(controller: controller) { showMoves = true }
                .placed(in: layout.moves)
                .transition(.opacity)
        }

        actions
            .frame(width: layout.actions.width, height: layout.actions.maxY, alignment: .bottomTrailing)
            .offset(x: layout.actions.minX)

        // Online the card is there once both have picked, as its flight starts.
        MatchCards(controller: controller, landsAfter: online == nil ? 0.7 : 0.5) { slot in
            menuCard = "augmentSlot-\(slot)"
            showMenu = true
        }
        .placed(in: layout.cards)

        LookHomeButton(look: look, hidden: controller.isFinished)
            .placed(in: layout.homeButton)

        MatchMenuButton {
            menuCard = nil
            showMenu = true
        }
            .placed(in: layout.menuButton)
    }

    /// Invisible controls and reports, in UI tests only.
    private func testControls(controller: MatchController) -> some View {
        HStack(spacing: 4) {
            if showsPosition {
                Text(controller.state.position.fen)
                    .font(.system(size: 1))
                    .opacity(0.01)
                    .accessibilityIdentifier("uiTestPosition")
            }

            if isUITestLaunch {
                HStack(spacing: 4) {
                    Button {
                        showBoard(controller.settings.boardView == .threeD ? .topDown : .threeD, controller: controller)
                    } label: {
                        Color.white.opacity(0.01).frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("uiTestSwitchBoard")
                    .accessibilityLabel("Switch board")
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

    // MARK: - Promotion Picker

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

    /// The word "CHECK" and the start of the checkmate impact follow the board's landings.
    private func noteLanding(_ batch: MoveAnimationBatch, step: Int) {
        guard let controller, batch.sequence == controller.animationBatch.sequence else { return }
        if controller.isFinished {
            if step == FinishSequence.impactStep(batch.events) { moments.finalLanding = true }
            guard controller.endReason == .checkmate, step == batch.events.count - 1 else { return }
            showCheck(controller, isMate: true)
        } else if batch.givesCheck, step == batch.events.count - 1 {
            showCheck(controller, isMate: false)
        }
    }

    private struct Flower {
        let isOwn: Bool
        let count: Int
        let spoken: String
    }

    /// The Sixfold counters of both players.
    private func flowers(_ controller: MatchController) -> [Flower] {
        PlayerColor.allCases.compactMap { color in
            guard let progress = controller.hud(for: color).pills.first(where: { $0.id == SixfoldEffects.id })?.progress else { return nil }
            let isOwn = color == controller.viewerColor
            let whose = isOwn && !controller.isPassAndPlay ? "Your" : "\(controller.playerName(for: color))'s"
            return Flower(isOwn: isOwn, count: progress.value, spoken: BoardSpeech.sixfold(whose, progress))
        }
    }

    private func showCheck(_ controller: MatchController, isMate: Bool) {
        guard let king = controller.projection.checks.first?.king else { return }
        moments.check = MatchMoments.Check(count: (moments.check?.count ?? 0) + 1, king: king, isMate: isMate)
    }

    /// How the ending of this match plays; nil while it runs.
    private func finishSequence(_ controller: MatchController) -> FinishSequence? {
        guard let reason = controller.endReason else { return nil }
        let level = EffectLevel.now(setting: controller.settings.effects, reduceMotion: reduceMotion)
        return FinishSequence(reason: reason, steps: controller.animationBatch.events.count,
                              reduceMotion: reduceMotion, fullEffects: showsFullEffects(controller),
                              briar: AppFeatures.showsBoardEffects && controller.settings.boardView == .threeD && level != .still)
    }

    private func handleMatchFinished(_ finished: Bool) {
        finishTask?.cancel()
        finishTask = nil
        if finished, let controller, let resumed, resumed.isFinished, restoring { return reopenEnd(of: controller, resumed) }
        guard finished, !leaving, let controller, let sequence = finishSequence(controller) else { return }
        if online == nil, let savedMatches {
            savedMatches.finish(controller)
        } else {
            controller.recordIfFinished(into: store)
            online?.session.noteRecorded()
        }
        finishTask = Task { @MainActor in
            await playFinish(sequence, of: controller)
        }
    }

    /// The app was closed on the result or in the review: the same page again, without ceremony.
    private func reopenEnd(of controller: MatchController, _ saved: SavedMatch) {
        savedMatches?.finish(controller)
        var noAnimation = Transaction()
        noAnimation.disablesAnimations = true
        withTransaction(noAnimation) {
            showResult = true
            guard let step = saved.reviewStep, let recorded = controller.recordedMatch,
                  store.missingMoves(of: recorded) == nil else { return }
            reviewStart = step
            review = recorded
            if isFlat {
                // The review brings its own flat board, so none of the match's reports.
                boardReady = true
                boardSettled = true
            }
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

    /// Keeps the picked draft on screen: pop + glow, hold 0.2 s, fly to the card row.
    /// Runs before the pick reaches the controller, so the active player is still the picker.
    /// In Same phone the next player's cards follow once it is done.
    private func beginDraftLinger(_ view: DraftView, pick: AugmentID) {
        guard let picker = controller?.activeHumanColor else { return }
        lingeringDraft = DraftLinger(view: view, pick: pick, picker: picker)
        let setupID = controller?.setup.id
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 250 : 200))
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
            withAnimation(reduceMotion ? Motion.fade : .easeInOut(duration: 0.5)) { lingeringDraft?.flying = true }
            if !reduceMotion { try? await Task.sleep(for: .milliseconds(500)) }
            guard controller?.setup.id == setupID else { return }
            withAnimation(.easeOut(duration: reduceMotion ? 0.2 : 0.02)) { lingeringDraft = nil }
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
