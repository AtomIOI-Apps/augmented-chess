import SwiftUI
import UIKit
import AppCore

@main
struct AugmentedChessApp: App {
    @State private var store: AppStore

    init() {
        let demo = ProcessInfo.processInfo.arguments.contains("-demo")
        _store = State(initialValue: demo ? AppStore.demo() : AppStore.live())
        // Inactive tab items in muted taupe; the selected one takes the sage tint.
        UITabBar.appearance().unselectedItemTintColor = UIColor(red: 0.53, green: 0.51, blue: 0.47, alpha: 1)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(\.hapticsOn, store.profile.settings.haptics)
                .tint(Palette.sage600)
                .preferredColorScheme(.light)
                .dynamicTypeSize(.xSmall ... .xxLarge)
        }
    }
}
