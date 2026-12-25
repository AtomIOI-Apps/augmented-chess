import SwiftUI
import UIKit
import AppCore

@main
struct AugmentedChessApp: App {
    @State private var store: AppStore
    @State private var showingUITestMatch: Bool
    @State private var sound = SoundBoard()
    @State private var haptics = HapticBoard()
    /// Nil when online play is not offered.
    @State private var online: OnlineService?
    @Environment(\.scenePhase) private var scenePhase

    init() {
        FlowTiming.startMonitoring()
        let args = ProcessInfo.processInfo.arguments
        // The scripted win records a ranked result: never into the real player's save.
        let demo = args.contains("-demo") || args.contains("-uiTestMate")
        let store = demo ? AppStore.demo() : AppStore.live()
        _store = State(initialValue: store)
        _online = State(initialValue: OnlineService.make(
            enabled: AppFeatures.onlineDuel, arguments: args,
            address: Bundle.main.object(forInfoDictionaryKey: "RefereeURL") as? String,
            settings: store.profile.settings))
        _showingUITestMatch = State(initialValue: args.contains("-uiTestMatch"))
        // Inactive tab items in muted taupe; the selected one takes the sage tint.
        UITabBar.appearance().unselectedItemTintColor = UIColor(red: 0.53, green: 0.51, blue: 0.47, alpha: 1)
    }

    /// Which fixed match `-uiTestMatch` opens.
    private static var uiTestSetup: MatchSetup {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-uiTestMate") { return .uiTestMate }
        if let i = args.firstIndex(of: "-uiTestCards"), args.indices.contains(i + 1),
           let setup = MatchSetup.uiTestCards(args[i + 1]) { return setup }
        if args.contains("-uiTestSilver") { return .uiTestSilver }
        return args.contains("-uiTestDraft") ? .uiTestDraft : .uiTest
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                RootView()
                if AppFeatures.showsEffectGallery { EffectGalleryView() }
                if showingUITestMatch {
                    MatchView(setup: Self.uiTestSetup,
                              onExit: { showingUITestMatch = false })
                        .transition(.opacity)
                }
            }
                .environment(store)
                .environment(online?.session)
                .onChange(of: store.profile.settings) { _, settings in online?.session.settings = settings }
                // Background only: `.inactive` (a share sheet, the app switcher) keeps the connection.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { online?.session.enteredBackground() }
                    if phase == .active { online?.session.enteredForeground() }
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
