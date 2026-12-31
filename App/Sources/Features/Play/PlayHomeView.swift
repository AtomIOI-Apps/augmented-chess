import SwiftUI
import AppCore
import ChessCore

/// Play tab hub: pick a mode once, then one tap on Play starts a match with the remembered setup.
/// The chess garden fills the screen; the controls stand in its bottom third.
struct PlayHomeView: View {
    /// Coming from the sign-up screen, straight into the first match.
    @Binding var playsAtOnce: Bool
    @Environment(AppStore.self) private var store
    @Environment(SavedMatchStore.self) private var savedMatches
    @State private var editing: GameMode?
    /// The match being opened or played: set at the tap on Play, cleared when the match is left.
    @State private var trip: MatchEntry?
    /// Play was tapped in the setup sheet, which is still closing.
    @State private var awaitingSheet = false
    /// What the full-screen cover shows.
    @State private var starting: MatchEntry?
    /// The controls have left (or are leaving) the screen for the flight.
    @State private var departed = false
    /// The match draws the garden now.
    @State private var covered = false
    @State private var gardenClock = GardenClock()
    /// False while another tab or a pushed screen hides the hub.
    @State private var visible = false
    /// The mode picked last, until the profile has it. Writing the profile in the middle of a swipe
    /// would make the cards stutter.
    @State private var pickedMode: GameMode?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.sound) private var sound

    /// A new match was asked for while another one waits.
    @State private var asksToReplace = false
    /// The setup from the sheet that waits for the answer; nil for the Play button's own.
    @State private var setupToStart: MatchSetup?
    /// The launch has looked for a match that was on the screen.
    @State private var launched = false

    private var mode: GameMode { pickedMode ?? store.profile.prefs.hubMode }
    private var modeBinding: Binding<GameMode> {
        Binding(get: { mode },
                set: { m in withAnimation(reduceMotion ? Motion.fade : Motion.settle) { pickedMode = m } })
    }

    private func saveMode() {
        guard let pickedMode else { return }
        store.setMode(pickedMode)
        self.pickedMode = nil
    }

    /// The garden only animates while it can be seen: at rest, and in a flight until the match takes over.
    private var gardenPaused: Bool {
        if !visible || editing != nil || onlineEntry != nil || scenePhase != .active { return true }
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

    private var playsOnline: Bool {
        online != nil && mode == .duel && store.profile.prefs.duel.place == .online
    }

    private var placeBinding: Binding<DuelPlace> {
        Binding(get: { store.profile.prefs.duel.place }, set: { v in store.updatePrefs { $0.duel.place = v } })
    }

    var body: some View {
        let profile = store.profile
        ThirdsLayout {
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
                if savedMatches.status != .none {
                    SavedMatchCard(status: savedMatches.status, onContinue: { continueMatch() },
                                   onDrop: { savedMatches.dropUnreadable() })
                        .padding(.horizontal, 14)
                        // From the middle to above the edge of the tallest iPhone.
                        .offset(y: departed ? -700 : 0)
                }
            }
            VStack(spacing: 0) {
                dock(profile)
                Group {
                    if playsOnline { onlineButtons } else { playButton(profile) }
                }
                .disabled(locked)
                .saturation(locked ? 0 : 1)
                .opacity(locked ? 0.55 : 1)
                .entrance(3)
                .layoutPriority(1)
            }
            .offset(y: departed ? 470 : 0)
            .fullScreenCover(item: $onlineEntry) { entry in
                if let online {
                    OnlineFlowView(entry: entry, session: online, onClose: { onlineEntry = nil })
                }
            }
        }
        .allowsHitTesting(trip == nil)
        .accessibilityHidden(starting != nil)
        .background {
            GardenSceneView(flightStart: trip?.flight.flightStart, paused: gardenPaused, clock: gardenClock,
                            board: GardenBoard.Look(profile: store.profile, viewer: trip?.setup.humanColor ?? .white))
                .ignoresSafeArea()
        }
        .overlay { skipArea }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            visible = true
            reopenAtLaunch()
        }
        .onDisappear {
            visible = false
            saveMode()
        }
        .task(id: GardenBoard.Look(profile: store.profile)) {
            // The table at the end of the flight stands ready before anyone taps Play.
            guard MatchArrival.choose(arguments: ProcessInfo.processInfo.arguments,
                                      reduceMotion: reduceMotion) != .instant else { return }
            await GardenBoard.shared.prepare(GardenBoard.Look(profile: store.profile))
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active { saveMode() } }
        .task(id: pickedMode) {
            guard pickedMode != nil else { return }
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { saveMode() }
        }
        .sheet(item: $editing, onDismiss: {
            // Present the match only once the sheet is fully gone (SwiftUI drops overlapping presentations).
            if awaitingSheet { awaitingSheet = false; coverWhenClear() }
            if setupToStart != nil { asksToReplace = true }
        }) { m in
            MatchSetupSheet(mode: m) { setup in
                guard trip == nil else { return }
                if waitingMatch != nil {
                    setupToStart = setup
                    editing = nil
                    return
                }
                awaitingSheet = true
                depart(with: setup)
                editing = nil
            }
        }
        .fullScreenCover(item: $starting) { entry in
            MatchCover(entry: entry, onCovered: { covered = true }, onLeaving: { returnToRest() },
                       onLeft: { withoutAnimation { starting = nil } })
        }
        .alert("Start a new match?", isPresented: $asksToReplace, presenting: waitingMatch) { _ in
            Button("Continue match") {
                setupToStart = nil
                continueMatch()
            }
            .accessibilityIdentifier("replaceMatchContinue")
            Button("Start new", role: .destructive) { startInstead() }
                .accessibilityIdentifier("replaceMatchStart")
            Button("Cancel", role: .cancel) { setupToStart = nil }
        } message: { match in
            Text(match.replaceMessage)
        }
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

    @ViewBuilder
    private func modeCard(_ mode: GameMode, _ profile: PlayerProfile) -> some View {
        let prefs = profile.prefs
        let summary = QuickStart.summary(for: mode, prefs: prefs, profile: profile)
        Group {
            switch mode {
            case .ranked:
                RankedHeroCard(profile: profile, streak: store.stats.currentStreak, visible: trip == nil && starting == nil) { seen in
                    store.update { $0.lastSeenStreak = seen }
                }
            case .casual:
                Button { editing = .casual } label: { CasualModeCard(bot: prefs.casual.bot, summary: summary) }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("modeCard")
            case .duel:
                if online != nil {
                    DuelHubCard(names: prefs.duel.names(profileName: profile.name), summary: summary,
                                place: placeBinding, onChange: { editing = .duel })
                } else {
                    Button { editing = .duel } label: {
                        DuelModeCard(names: prefs.duel.names(profileName: profile.name), summary: summary)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("modeCard")
                }
            }
        }
        .disabled(locked)
    }

    private func playLabel(_ profile: PlayerProfile) -> some View {
        switch mode {
        case .ranked: Label("Play Ranked", image: "icon-knight")
        case .casual: Label("Play \(profile.prefs.casual.bot.name)", image: "icon-knight")
        case .duel: Label("Start Duel", image: "icon-duel")
        }
    }

    /// Picker and mode card, on top of the Play button. They scroll only when they do not fit.
    private func dock(_ profile: PlayerProfile) -> some View {
        ViewThatFits(in: .vertical) {
            dockContent(profile)
            ScrollView { dockContent(profile) }
                .scrollIndicators(.hidden)
        }
    }

    private func dockContent(_ profile: PlayerProfile) -> some View {
        VStack(spacing: 8) {
            if AppFeatures.augmentDrafts {
                GameKindPicker()
                    .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
                    .padding(.horizontal, 14)
                    .entrance(1)
                    .disabled(locked)
                    .opacity(locked ? 0.55 : 1)
            }
            ModePager(mode: modeBinding) { modeCard($0, profile) }
        }
        .padding(.top, 8)
        .padding(.bottom, 11)
    }

    private func playButton(_ profile: PlayerProfile) -> some View {
        Button { play() } label: { playLabel(profile) }
            .buttonStyle(.primary(height: 66))
            .accessibilityIdentifier("playButton")
            .padding(.horizontal, 14)
            .padding(.bottom, 11)
    }

    private var onlineButtons: some View {
        VStack(spacing: 8) {
            Button { onlineEntry = .create } label: { Label("Create Game", image: "icon-duel") }
                .buttonStyle(.primary(height: 66))
                .accessibilityIdentifier("createGame")
            Button("Join with a code") { onlineEntry = .join }
                .buttonStyle(.secondary)
                .accessibilityIdentifier("joinWithCode")
        }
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
        saveMode()
        let setup = QuickStart.setup(for: mode, prefs: store.profile.prefs, profile: store.profile,
                                     augments: AppFeatures.augmentDrafts)
        depart(with: setup)
        coverWhenClear()
    }

    /// The waiting match is given up for a new one.
    private func startInstead() {
        guard trip == nil else { return }
        savedMatches.giveUp()
        guard let setup = setupToStart else { return startNow() }
        setupToStart = nil
        depart(with: setup)
        coverWhenClear()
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
            store.setMode(.casual)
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

    /// Never while the setup sheet is still closing: SwiftUI would drop the cover.
    private func openCover() {
        guard let trip, starting == nil, !awaitingSheet else { return }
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
            ProfileButton()
            MenuButton()
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }
}

/// Three views: the header at the top, the waiting match in the middle third and the start panel in
/// the bottom third. A panel taller than its third grows upwards and moves the match up with it.
private struct ThirdsLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let free = ProposedViewSize(width: bounds.width, height: nil)
        let header = subviews[0].sizeThatFits(free).height
        let match = subviews[1].sizeThatFits(free).height
        let room = max(0, bounds.height - header - match)
        let panel = subviews[2].sizeThatFits(ProposedViewSize(width: bounds.width, height: room)).height

        let panelY = min(bounds.minY + bounds.height * 5 / 6 - panel / 2, bounds.maxY - panel)
        let matchY = max(min(bounds.midY - match / 2, panelY - match), bounds.minY + header)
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

/// Casual mode card: the remembered bot and setup. Tapping it opens the setup sheet.
struct CasualModeCard: View {
    let bot: BotProfile
    let summary: String

    var body: some View {
        HStack(spacing: 14) {
            Avatar(bot: bot, size: 62, ring: 3, showLevel: true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Casual · Unrated").capsStyle()
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(bot.name)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Text(Format.grouped(bot.rating))
                        .font(.subheadline).monospacedDigit()
                        .foregroundStyle(Palette.ink2)
                }
                StrengthPips(filled: bot.strength)
                Text(summary)
                    .font(.footnote).monospacedDigit()
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            ChangeHint()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .cardSurface()
        .contentShape(Rectangle())
    }
}

/// Friend Duel mode card: the remembered names and clock.
struct DuelModeCard: View {
    let names: (white: String, black: String)
    let summary: String

    var body: some View {
        DuelCardRow(names: names, summary: summary)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .cardSurface()
            .contentShape(Rectangle())
    }
}

struct DuelMedal: View {
    var body: some View {
        Image("icon-duel")
            .renderingMode(.template)
            .foregroundStyle(Palette.goldDeep)
            .frame(width: 62, height: 62)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.goldTint))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
    }
}

struct DuelCardRow: View {
    let names: (white: String, black: String)
    let summary: String

    var body: some View {
        HStack(spacing: 14) {
            DuelMedal()
            VStack(alignment: .leading, spacing: 4) {
                Text("Friend Duel · Pass & play").capsStyle().lineLimit(1).minimumScaleFactor(0.7)
                Text("\(names.white) vs \(names.black)")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(summary)
                    .font(.footnote).monospacedDigit()
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            ChangeHint()
        }
    }
}

private struct ChangeHint: View {
    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: "slider.horizontal.3").font(.system(size: 17, weight: .semibold))
            Text("Change").font(.caption2.weight(.medium))
        }
        .foregroundStyle(Palette.sage600)
    }
}

extension GameMode {
    /// Hub switcher title (also the `seg-<title>` accessibility id).
    var hubTitle: String { self == .duel ? "Friend Duel" : title }
}
