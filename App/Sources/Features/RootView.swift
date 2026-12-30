import SwiftUI
import AppCore

/// The main screens, in the drawer's order. The system's tab bar is never shown.
enum AppTab: String, CaseIterable, Hashable {
    case play, augments, history, profile, settings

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
    /// The Play button is pressed for the player as soon as the hub is there.
    var playsAtOnce = false
    @State private var tab: AppTab = AppTab.launchTab
    @State private var menuOpen = false
    @Environment(\.hapticsOn) private var hapticsOn
    @Environment(\.sound) private var sound

    var body: some View {
        TabView(selection: $tab) {
            Tab(value: AppTab.play) { screen { PlayHomeView(playsAtOnce: playsAtOnce) } }
            Tab(value: AppTab.augments) { screen { AugmentsView() } }
            Tab(value: AppTab.history) { screen { HistoryView(tab: $tab) } }
            Tab(value: AppTab.profile) { screen { ProfileView() } }
            Tab(value: AppTab.settings) {
                screen {
                    SettingsView().toolbar {
                        ToolbarItem(placement: .topBarTrailing) { MenuButton(size: 38) }
                            .sharedBackgroundVisibility(.hidden)
                    }
                }
            }
        }
        .accessibilityHidden(menuOpen)
        .environment(\.openMenu) { menuOpen = true }
        .environment(\.openTab) { tab = $0 }
        .overlay { MenuDrawer(isOpen: $menuOpen, tab: $tab) }
        .sensoryFeedback(.selection, trigger: tab) { _, _ in hapticsOn }
        .onChange(of: tab) { _, _ in sound?.play(.tabSwitch) }
        // Warm the 3D piece cache at launch so the first match board is ready on tap.
        .task { await BoardScene.preloadTemplates() }
    }

    private func screen(@ViewBuilder _ content: () -> some View) -> some View {
        NavigationStack {
            content()
                .appRoutes()
                .toolbar(.hidden, for: .tabBar)
        }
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

    /// Hides the system bar on tab roots, which draw their own header, and keeps the menu button in
    /// place while they scroll.
    func rootScreen() -> some View {
        toolbar(.hidden, for: .navigationBar)
            .background(ParchmentBackground())
            .statusBarFade()
            .overlay(alignment: .topTrailing) {
                MenuButton().padding(.trailing, 18).padding(.top, 12)
            }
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
