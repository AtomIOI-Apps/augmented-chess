import SwiftUI
import AppCore
import ChessCore

/// Play tab hub: choose the game on the start card once, then one tap on Play starts a match with it.
/// The chess garden fills the screen; the controls stand at its foot.
struct PlayHomeView: View {
    /// Coming from the sign-up screen, straight into the first match.
    @Binding var playsAtOnce: Bool
    @Environment(AppStore.self) private var store
    @Environment(SavedMatchStore.self) private var savedMatches
    /// The match being opened or played: set at the tap on Play, cleared when the match is left.
    @State private var trip: MatchEntry?
    /// What the full-screen cover shows.
    @State private var starting: MatchEntry?
    /// The controls have left (or are leaving) the screen for the flight.
    @State private var departed = false
    /// The match draws the garden now.
    @State private var covered = false
    @State private var gardenClock = GardenClock()
    /// False while another tab or a pushed screen hides the hub.
    @State private var visible = false
    /// The opponent picked last and the bot in the middle of the wheel, until the profile has them.
    /// Writing the profile for every bot that passes would make the wheel stutter.
    @State private var pickedRival: Rival?
    @State private var passingBot: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.sound) private var sound

    /// A new match was asked for while another one waits.
    @State private var asksToReplace = false
    /// The launch has looked for a match that was on the screen.
    @State private var launched = false
    /// The start card shows its options and the Play button. It starts small, and is small again after a match.
    @State private var cardOpen = false
    /// A player's name is being typed on the start card.
    @FocusState private var naming: Bool

    private var rival: Rival {
        let prefs = store.profile.prefs
        return pickedRival ?? Rival(mode: prefs.hubMode, place: prefs.duel.place, offersOnline: online != nil)
    }
    private var bot: BotProfile { passingBot.flatMap(BotRoster.bot(id:)) ?? store.profile.prefs.casual.bot }

    private func savePicks() {
        if let pickedRival {
            store.setMode(pickedRival.mode)
            if let place = pickedRival.place, place != store.profile.prefs.duel.place {
                store.updatePrefs { $0.duel.place = place }
            }
            self.pickedRival = nil
        }
        if let passingBot {
            store.updatePrefs { $0.casual.botID = passingBot }
            self.passingBot = nil
        }
    }

    /// The garden only animates while it can be seen: at rest, and in a flight until the match takes over.
    private var gardenPaused: Bool {
        if !visible || onlineEntry != nil || scenePhase != .active { return true }
        guard let trip else { return starting != nil }
        return covered || trip.flight.arrival != .flight
    }

    @Environment(OnlineSession.self) private var online: OnlineSession?
    @State private var onlineEntry: OnlineEntry?
    /// The end of the minute whose result was already asked for, so coming back without an answer
    /// does not ask again by itself.
    @State private var resultAskedFor: Date?

    /// A running online match blocks every new game until it is rejoined or left.
    private var locked: Bool { online?.savedMatch != nil }

    var body: some View {
        GeometryReader { screen in
            // At rest in the middle of the lowest third of the whole screen, right under the gate.
            let height: CGFloat = screen.size.height + screen.safeAreaInsets.top + screen.safeAreaInsets.bottom
            hub(store.profile, middle: naming ? nil : height * 5 / 6 - screen.safeAreaInsets.top)
        }
        .allowsHitTesting(trip == nil)
        .accessibilityHidden(starting != nil)
        .background {
            GardenSceneView(flightStart: trip?.flight.flightStart, paused: gardenPaused, clock: gardenClock,
                            board: GardenBoard.Look(profile: store.profile, viewer: trip?.setup.humanColor ?? .white))
                .ignoresSafeArea()
            if cardOpen {
                // A tap on the garden makes the card small again.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { closeCard() }
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
        }
        .overlay { skipArea }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            visible = true
            reopenAtLaunch()
        }
        .onDisappear {
            visible = false
            cardOpen = false
            savePicks()
        }
        .task(id: GardenBoard.Look(profile: store.profile)) {
            // The table at the end of the flight stands ready before anyone taps Play.
            guard MatchArrival.choose(arguments: ProcessInfo.processInfo.arguments,
                                      reduceMotion: reduceMotion) != .instant else { return }
            await GardenBoard.shared.prepare(GardenBoard.Look(profile: store.profile))
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active { savePicks() } }
        .task(id: [pickedRival.map(\.title), passingBot]) {
            guard pickedRival != nil || passingBot != nil else { return }
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { savePicks() }
        }
        .fullScreenCover(item: $starting) { entry in
            MatchCover(entry: entry, onCovered: { covered = true }, onLeaving: { returnToRest() },
                       onLeft: { withoutAnimation { starting = nil } })
        }
        .alert("Start a new match?", isPresented: $asksToReplace, presenting: waitingMatch) { _ in
            Button("Continue match") { continueMatch() }
                .accessibilityIdentifier("replaceMatchContinue")
            Button("Start new", role: .destructive) { startInstead() }
                .accessibilityIdentifier("replaceMatchStart")
            Button("Cancel", role: .cancel) {}
        } message: { match in
            Text(match.replaceMessage)
        }
    }

    private func hub(_ profile: PlayerProfile, middle: CGFloat?) -> some View {
        HubLayout(middle: middle) {
            header
                .entrance(0)
                .offset(y: departed ? -150 : 0)
            VStack(spacing: 8) {
                if let online, let seat = online.savedMatch {
                    RejoinCard(seat: seat,
                               isOnTop: visible && onlineEntry == nil && scenePhase == .active,
                               onRejoin: { rejoin(seat) },
                               onLeave: {
                                   // The referee's answer comes later, with the result.
                                   let store = store
                                   online.leave { $0.recordIfFinished(into: store) }?.recordIfFinished(into: store)
                               },
                               onMinuteOver: { if resultAskedFor != seat.backBy { rejoin(seat) } })
                        .padding(.horizontal, 14)
                }
                if savedMatches.status != .none, !naming {
                    SavedMatchCard(status: savedMatches.status, onContinue: { continueMatch() },
                                   onDrop: { savedMatches.dropUnreadable() })
                        .padding(.horizontal, 14)
                        // From the middle to above the edge of the tallest iPhone.
                        .offset(y: departed ? -700 : 0)
                }
            }
            VStack(spacing: 0) {
                dock
                if cardOpen {
                    mainButton(profile)
                        .disabled(locked)
                        .layoutPriority(1)
                        .transition(mainButtonMoves)
                }
            }
            .offset(y: departed ? 560 : 0)
            .fullScreenCover(item: $onlineEntry) { entry in
                if let online {
                    OnlineFlowView(entry: entry, session: online, onClose: { onlineEntry = nil })
                }
            }
        }
    }

    /// It belongs to an open card: there is nothing to start before a choice.
    private var mainButtonMoves: AnyTransition {
        let comes: AnyTransition = reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity)
        return .asymmetric(insertion: comes.animation(.easeOut(duration: 0.22).delay(0.06)),
                           removal: .opacity.animation(.easeOut(duration: 0.1)))
    }

    private var waitingMatch: SavedMatchSummary? {
        guard case .waiting(let match) = savedMatches.status else { return nil }
        return match
    }

    /// A tap anywhere skips the flight; the match has its own once it covers the hub.
    @ViewBuilder
    private var skipArea: some View {
        if departed {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { skipFlight() }
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
    }

    private var mainTitle: String {
        switch rival {
        case .ranked: "Play Ranked"
        case .bot: "Play \(bot.name)"
        case .samePhone: "Start Duel"
        case .online: "Create Game"
        }
    }

    /// The start card, alone at rest and on top of the Play button once it is open.
    private var dock: some View {
        StartCard(venues: Venue.choices(offersOnline: online != nil),
                  rival: Binding(get: { rival }, set: { pickedRival = $0 }),
                  bot: Binding(get: { bot.id }, set: { passingBot = $0 }),
                  isOpen: $cardOpen,
                  typing: $naming,
                  visible: trip == nil && starting == nil,
                  onJoin: { open(.join) })
            .disabled(locked)
            .opacity(locked ? 0.55 : 1)
            // Small at rest, the full width with the options.
            .padding(.horizontal, cardOpen ? 14 : 52)
            .padding(.bottom, cardOpen ? 10 : 0)
            .entrance(1)
    }

    private func closeCard() {
        naming = false
        withAnimation(reduceMotion ? Motion.fade : Motion.settle) { cardOpen = false }
    }

    private func open(_ entry: OnlineEntry) {
        savePicks()
        onlineEntry = entry
    }

    /// One button for every opponent, so that only its words change when another one is picked.
    private func mainButton(_ profile: PlayerProfile) -> some View {
        Button {
            if rival == .online { open(.create) } else { play() }
        } label: {
            Label(mainTitle, image: rival == .online || rival == .samePhone ? "icon-duel" : "icon-knight")
                .animation(nil, value: mainTitle)
        }
        .buttonStyle(.primary(height: 66))
        .accessibilityHint(rival == .online ? "" : QuickStart.summary(for: rival.mode, prefs: profile.prefs, profile: profile))
        .accessibilityIdentifier(rival == .online ? "createGame" : "playButton")
        .padding(.horizontal, 14)
        .padding(.bottom, 11)
    }

    /// The one-tap path: build the remembered setup for the selected mode and go.
    private func play() {
        guard trip == nil, !locked else { return }
        if waitingMatch != nil {
            asksToReplace = true
        } else {
            startNow()
        }
    }

    private func startNow() {
        savePicks()
        naming = false
        let setup = QuickStart.setup(for: rival.mode, prefs: store.profile.prefs, profile: store.profile,
                                     augments: AppFeatures.augmentDrafts)
        depart(with: setup)
        coverWhenClear()
    }

    /// The waiting match is given up for a new one.
    private func startInstead() {
        guard trip == nil else { return }
        savedMatches.giveUp()
        startNow()
    }

    /// Back into the online match, or to its result if the minute is over.
    private func rejoin(_ seat: SavedSeat) {
        guard onlineEntry == nil else { return }
        if let end = seat.backBy, end <= Date() { resultAskedFor = end }
        onlineEntry = .rejoin
    }

    /// Back to the board that was on the screen when the app was closed. An online match goes first.
    private func reopenAtLaunch() {
        guard !launched else { return }
        launched = true
        // First: the screens are new, but the app went on running with this match.
        // Not under the match of a UI test: that one is on the screen, over this hub.
        if !ProcessInfo.processInfo.arguments.contains("-uiTestMatch") {
            if let match = savedMatches.matchStillOpen() { return reopen(match) }
            savedMatches.releaseScreen()
        }
        if playsAtOnce {
            playsAtOnce = false
            pickedRival = .bot
            Task { @MainActor in
                // The sign-up screen fades first.
                try? await Task.sleep(for: .milliseconds(450))
                play()
            }
            return
        }
        if let seat = online?.savedMatch { return rejoin(seat) }
        if let match = savedMatches.matchToReopen() { reopen(match) }
    }

    private func reopen(_ match: SavedMatch) {
        withoutAnimation { departed = true }
        open(match, fadesIn: false)
    }

    private func continueMatch() {
        guard trip == nil, starting == nil, let match = savedMatches.matchToContinue() else { return }
        open(match, fadesIn: true)
    }

    private func open(_ match: SavedMatch, fadesIn: Bool) {
        let now = Date()
        covered = false
        let entry = MatchEntry(setup: match.matchSetup,
                               flight: GardenFlightPlan(arrival: .instant, tappedAt: now, idle: gardenClock.time(at: now)),
                               saved: match, fadesIn: fadesIn)
        trip = entry
        withoutAnimation { starting = entry }
    }

    /// The tap on Play: one clock starts here and drives the garden in the hub and in the match.
    private func depart(with setup: MatchSetup) {
        let arrival = MatchArrival.choose(arguments: ProcessInfo.processInfo.arguments, reduceMotion: reduceMotion)
        store.remember(setup)
        FlowTiming.markTap()
        sound?.play(.whoosh)
        let now = Date()
        covered = false
        trip = MatchEntry(setup: setup, flight: GardenFlightPlan(arrival: arrival, tappedAt: now,
                                                                 idle: gardenClock.time(at: now)))
        guard arrival == .flight else { return }
        FlowTiming.markFlight()
        withAnimation(.easeInOut(duration: GardenFlightPlan.controlsExit)) { departed = true }
    }

    /// Opens the match once the controls are off the screen (at once without a flight).
    private func coverWhenClear() {
        guard let trip else { return }
        let wait: TimeInterval = trip.flight.coverWait(at: Date())
        guard wait > 0 else {
            openCover()
            return
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(wait))
            openCover()
        }
    }

    private func openCover() {
        guard let trip, starting == nil else { return }
        withoutAnimation { starting = trip }
    }

    private func skipFlight() {
        guard let trip, starting == nil else { return }
        let skipped: GardenFlightPlan = trip.flight.skipping(at: Date())
        guard skipped != trip.flight else { return }
        self.trip?.flight = skipped
        openCover()
    }

    /// Gate closed and all controls back, under the match while it fades out.
    private func returnToRest() {
        withoutAnimation {
            trip = nil
            departed = false
            cardOpen = false
        }
    }

    private func withoutAnimation(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Spacer()
            MenuButton()
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }
}

/// Three views: the header at the top, the start panel, and the waiting match right above the panel. The
/// panel and the match stand around `middle`; what is too high for that stands at the foot and grows upwards.
private struct HubLayout: Layout {
    /// From the top edge of the layout. Nil: at the foot.
    let middle: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let free = ProposedViewSize(width: bounds.width, height: nil)
        let header = subviews[0].sizeThatFits(free).height
        let match = subviews[1].sizeThatFits(free).height
        let gap: CGFloat = match > 0 ? 10 : 0
        let room = max(0, bounds.height - header - match - gap)
        let panel = subviews[2].sizeThatFits(ProposedViewSize(width: bounds.width, height: room)).height

        let group = match + gap + panel
        let foot = bounds.maxY - group
        let top = middle.map { min(bounds.minY + $0 - group / 2, foot) } ?? foot
        let panelY = top + match + gap
        let matchY = max(panelY - gap - match, bounds.minY + header)
        for (view, y, height) in [(subviews[0], bounds.minY, header), (subviews[1], matchY, match),
                                  (subviews[2], panelY, panel)] {
            view.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
        }
    }
}

/// Rank, rating progress and the Play Ranked call to action.
struct RankedHeroCard: View {
    let profile: PlayerProfile
    let streak: Int
    /// False while a match covers the card, so the flame waits until the player can see it.
    let visible: Bool
    let onStreakSeen: (Int) -> Void
    @State private var streakGrew = false

    var body: some View {
        let rank = profile.rank
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                RankBadge(rank: rank, size: 78)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Ranked · Season 1").capsStyle()
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(rank.title)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                        Text(Format.grouped(profile.rating))
                            .font(.system(size: 31, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(Palette.ink)
                            .contentTransition(.numericText(value: Double(profile.rating)))
                    }
                    RatingBar(progress: rank.progress)
                        .padding(.top, 5)
                    HStack {
                        if let next = rank.next, let points = rank.pointsToNext {
                            Text("\(points) to \(next.title)")
                        } else {
                            Text("Top of the ladder")
                        }
                        Spacer()
                        if streak >= 2 {
                            WinStreakLabel(streak: streak, pulses: streakGrew)
                        }
                    }
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink2)
                    .padding(.top, 2)
                }
            }
            Text("\(TimeControl.ranked.longLabel) · 3 augment drafts · Checkmate wins")
                .font(.footnote)
                .foregroundStyle(Palette.ink2)
        }
        .padding(18)
        .cardSurface()
        .task(id: visible ? streak : nil) { await noteStreak() }
    }

    @MainActor
    private func noteStreak() async {
        streakGrew = false
        guard visible, profile.lastSeenStreak != streak else { return }
        let grew = WinStreak.shouldPulse(seen: profile.lastSeenStreak, current: streak)
        // Let the match fade away first.
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        streakGrew = grew
        onStreakSeen(streak)
    }
}
