import SwiftUI
import UIKit
import AppCore

@main
struct AugmentedChessApp: App {
    @State private var store: AppStore
    @State private var savedMatches: SavedMatchStore
    @State private var showingUITestMatch: Bool
    @State private var sound = SoundBoard()
    @State private var haptics = HapticBoard()
    /// Nil when online play is not offered.
    @State private var online: OnlineService?
    /// Nil when accounts are not offered.
    @State private var account: AccountSession?
    /// The first launch of a new player, until an account or playing without one is chosen.
    @State private var showsSignUp: Bool
    @State private var playsAtOnce = false
    /// UI tests only: `-uiTestRebuild everything`.
    @State private var screensGone = false
    @Environment(\.scenePhase) private var scenePhase

    init() {
        FlowTiming.startMonitoring()
        let args = ProcessInfo.processInfo.arguments
        // The scripted win records a ranked result: never into the real player's save.
        let demo = args.contains("-demo") || args.contains("-uiTestMate")
        let store = demo ? AppStore.demo()
            : args.contains("-uiTestSignUp") ? AppStore(fileURL: nil) : AppStore.live()
        if demo, args.contains("-uiTestReview") { store.addUITestReviewGame() }
        if demo, args.contains("-uiTestMatch") || args.contains("-uiTestSavedMatch") { Self.applyUITestOptions(args, to: store) }
        _store = State(initialValue: store)
        let savedMatches = SavedMatchStore.forLaunch(arguments: args, history: store)
        _savedMatches = State(initialValue: savedMatches)
        let online = OnlineService.make(
            enabled: AppFeatures.onlineDuel, arguments: args,
            address: Bundle.main.object(forInfoDictionaryKey: "RefereeURL") as? String,
            settings: store.profile.settings)
        _online = State(initialValue: online)
        let account = AccountSession.make(
            enabled: AppFeatures.accounts, arguments: args,
            address: Bundle.main.object(forInfoDictionaryKey: "RefereeURL") as? String, store: store)
        _account = State(initialValue: account)
        _showsSignUp = State(initialValue: account?.isSignedIn == false && store.awaitsFirstPlayer
            && savedMatches.status == .none && online?.session.savedMatch == nil)
        _showingUITestMatch = State(initialValue: args.contains("-uiTestMatch"))
    }

    /// Looks and settings a UI test can start with, on sample data only.
    private static func applyUITestOptions(_ args: [String], to store: AppStore) {
        store.update { profile in
            if let i = args.firstIndex(of: "-uiTestTheme"), args.indices.contains(i + 1) { profile.boardTheme = args[i + 1] }
            if args.contains("-uiTestFlat") { profile.settings.boardView = .topDown }
            if args.contains("-uiTestConfirm") { profile.settings.confirmMoves = true }
            if args.contains("-uiTestPickPromotion") { profile.settings.autoQueen = false }
        }
    }

    /// Which fixed match `-uiTestMatch` opens.
    private static var uiTestSetup: MatchSetup {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-uiTestMate") { return .uiTestMate }
        if let i = args.firstIndex(of: "-uiTestCards"), args.indices.contains(i + 1),
           let setup = MatchSetup.uiTestCards(args[i + 1]) { return setup }
        if args.contains("-uiTestDuel") { return .uiTestDuel }
        if args.contains("-uiTestLongNames") { return .uiTestLongNames }
        if args.contains("-uiTestSilver") { return .uiTestSilver }
        if let i = args.firstIndex(of: "-uiTestDraftStyle"), args.indices.contains(i + 1),
           let style = DraftStyle(rawValue: args[i + 1]) {
            var setup = MatchSetup.uiTestDraft
            setup.draftStyle = style
            return setup
        }
        if args.contains("-uiTestGold") { return .uiTestGold }
        if args.contains("-uiTestPrismatic") { return .uiTestPrismatic }
        return args.contains("-uiTestDraft") ? .uiTestDraft : .uiTest
    }

    private func finishSignUp(plays: Bool) {
        store.update { $0.onboarded = true }
        playsAtOnce = plays
        withAnimation(.easeOut(duration: 0.35)) { showsSignUp = false }
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                if showsSignUp {
                    SignUpView(onDone: finishSignUp)
                        .zIndex(1)
                } else if !screensGone {
                    RootView(playsAtOnce: $playsAtOnce)
                        // At once, under the sign-up screen that fades away.
                        .transition(.identity)
                }
                if AppFeatures.showsEffectGallery { EffectGalleryView() }
                if showingUITestMatch {
                    MatchView(setup: Self.uiTestSetup,
                              onExit: { showingUITestMatch = false })
                        .transition(.opacity)
                }
            }
                .environment(store)
                .environment(savedMatches)
                .environment(online?.session)
                .environment(account)
                .task { account?.syncInBackground() }
                .onChange(of: store.profile.settings) { _, settings in online?.session.settings = settings }
                // Background only: `.inactive` (a share sheet, the app switcher) keeps the connection.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background || phase == .active { account?.syncInBackground() }
                    if phase == .background { online?.session.enteredBackground() }
                    if phase == .active { online?.session.enteredForeground() }
                    if UITestRebuild.everything, phase != .inactive { screensGone = phase == .background }
                }
                .environment(\.hapticsOn, store.profile.settings.haptics)
                .environment(\.sound, sound)
                .environment(\.haptics, haptics)
                .onChange(of: store.profile.settings.haptics, initial: true) { _, on in
                    haptics.enabled = on
                }
                .onChange(of: store.profile.settings.soundVolume, initial: true) { _, volume in
                    sound.volume = Float(volume)
                }
                .tint(Palette.sage600)
                .preferredColorScheme(.light)
                .dynamicTypeSize(.xSmall ... .xxLarge)
        }
    }
}
