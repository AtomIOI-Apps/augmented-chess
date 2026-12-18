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
    case lobby(LobbyMode)
    case settings
    case themes
    case licenses
}

struct RootView: View {
    @State private var tab: AppTab = AppTab.launchTab
    @Environment(\.hapticsOn) private var hapticsOn

    var body: some View {
        TabView(selection: $tab) {
            Tab("Play", image: "tab-pawn", value: AppTab.play) {
                NavigationStack { PlayHomeView(tab: $tab).appRoutes() }
            }
            Tab("Augments", image: "tab-augments", value: AppTab.augments) {
                NavigationStack { AugmentsView().appRoutes() }
            }
            Tab("History", systemImage: "clock.arrow.circlepath", value: AppTab.history) {
                NavigationStack { HistoryView(tab: $tab).appRoutes() }
            }
            Tab("Profile", systemImage: "person.crop.circle", value: AppTab.profile) {
                NavigationStack { ProfileView().appRoutes() }
            }
        }
        .sensoryFeedback(.selection, trigger: tab) { _, _ in hapticsOn }
    }
}

extension View {
    func appRoutes() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .lobby(let mode): LobbyView(initial: mode)
            case .settings: SettingsView()
            case .themes: ThemesView()
            case .licenses: LicensesView()
            }
        }
    }

    /// Hides the system bar on tab roots, which draw their own header.
    func rootScreen() -> some View {
        toolbar(.hidden, for: .navigationBar)
            .background(ParchmentBackground())
            .statusBarFade()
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
