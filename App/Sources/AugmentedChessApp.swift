import SwiftUI

@main
struct AugmentedChessApp: App {
    @State private var game = GameController(seed: AugmentedChessApp.launchSeed())

    var body: some Scene {
        WindowGroup {
            GameView(game: game)
                .preferredColorScheme(.dark)
        }
    }

    /// `-seed <n>` makes a launch deterministic (UI tests, screenshots).
    static func launchSeed() -> UInt64 {
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-seed"), i + 1 < args.count, let v = UInt64(args[i + 1]) { return v }
        return UInt64.random(in: 1...UInt64.max)
    }
}
