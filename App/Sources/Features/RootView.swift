import SwiftUI
import AppCore

enum AppTab: String, Hashable {
    case play, augments, history, profile

    /// `-startTab history` launch argument (UI tests) or Play.
    static var launchTab: AppTab {
        UserDefaults.standard.string(forKey: "startTab").flatMap(AppTab.init(rawValue:)) ?? .play
    }
}

/// Pushed destinations shared by every tab's navigation stack.
enum Route: Hashable {
    case settings
    case themes
    case licenses
}

struct RootView: View {
    @State private var tab: AppTab = AppTab.launchTab
    @Environment(\.hapticsOn) private var hapticsOn
    @Environment(\.sound) private var sound

    var body: some View {
        TabView(selection: $tab) {
            Tab("Play", image: "tab-pawn", value: AppTab.play) {
                NavigationStack { PlayHomeView(tab: $tab).appRoutes() }
            }
            Tab("Augments", image: "tab-augments", value: AppTab.augments) {
                NavigationStack { AugmentsView().appRoutes() }
            }
            Tab("History", image: "tab-history", value: AppTab.history) {
                NavigationStack { HistoryView(tab: $tab).appRoutes() }
            }
            Tab("Profile", image: "tab-profile", value: AppTab.profile) {
                NavigationStack { ProfileView().appRoutes() }
            }
        }
        .sensoryFeedback(.selection, trigger: tab) { _, _ in hapticsOn }
        .onChange(of: tab) { _, _ in sound?.play(.tabSwitch, gain: 0.7) }
        // Warm the 3D piece cache at launch so the first match board is ready on tap.
        .task { await BoardScene.preloadTemplates() }
    }
}

extension View {
    func appRoutes() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .settings: SettingsView()
            case .themes: ThemesView()
            case .licenses: LicensesView()
            }
        }
    }

    /// Hides the system bar on tab roots, which draw their own header.
    /// Pass `bottomFade: false` on a screen with a `PinnedAction`: it brings its own fade,
    /// and the shared one would be drawn on top of the button.
    func rootScreen(bottomFade: Bool = true) -> some View {
        toolbar(.hidden, for: .navigationBar)
            .background(ParchmentBackground())
            .statusBarFade()
            .bottomBarFade(visible: bottomFade)
    }

    /// Pushed screen chrome: native glass back button, crowned title, parchment ground.
    func pushedScreen(_ title: String) -> some View {
        background(ParchmentBackground())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { NavTitle(title: title) }
            }
            .toolbar(.hidden, for: .tabBar)
    }
}
