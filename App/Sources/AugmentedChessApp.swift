import SwiftUI
import AppCore

@main
struct AugmentedChessApp: App {
    @State private var store: AppStore

    init() {
        let demo = ProcessInfo.processInfo.arguments.contains("-demo")
        _store = State(initialValue: demo ? AppStore.demo() : AppStore.live())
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
