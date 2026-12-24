import AppCore
import SwiftUI

/// Frozen effect moments for screenshots. UI-test launches only:
/// `-fxFreeze <card>:<moment>:<seconds>` shows one, `-fxGallery` steps through `EffectRegistry.gallery`.
struct EffectGalleryView: View {
    private struct Item {
        let freeze: EffectFreeze
        let controller: MatchController
    }

    @State private var items: [Item] = Self.makeItems()
    @State private var index = 0
    @State private var veil = EffectVeilState()

    var body: some View {
        ZStack {
            GardenStill(forMatch: true)
                .ignoresSafeArea()
            EffectDuskVeil(state: veil)
            if index < items.count {
                ChessBoard3DView(snapshot: snapshot(items[index]), onTap: { _ in }, dealsIn: false, veil: veil)
                    .ignoresSafeArea()
                VStack {
                    Text(items[index].freeze.text)
                        .font(.caption2)
                        .accessibilityIdentifier("fx.name")
                    Spacer()
                    Button("Next") { index = min(index + 1, items.count - 1) }
                        .opacity(0.02)
                        .accessibilityIdentifier("fx.next")
                }
            }
        }
    }

    private static func makeItems() -> [Item] {
        let args = ProcessInfo.processInfo.arguments
        var list = EffectRegistry.gallery
        if let flag = args.firstIndex(of: "-fxFreeze"), flag + 1 < args.count, let one = EffectFreeze(args[flag + 1]) { list = [one] }
        let settings = AppStore.demo().profile.settings
        return list.map { Item(freeze: $0, controller: MatchController(setup: .effectGallery($0), settings: settings)) }
    }

    private func snapshot(_ item: Item) -> BoardSnapshot {
        BoardSnapshot(
            matchID: item.controller.setup.id,
            projection: item.controller.projection,
            hints: [],
            selected: nil,
            pendingTo: nil,
            stagedStep: nil,
            batch: item.controller.animationBatch,
            viewer: .white,
            boardView: item.controller.settings.boardView,
            boardTheme: .courtyard,
            pieceTheme: .classic,
            showCoordinates: true,
            showLegalMoves: false,
            inputLocked: true,
            moment: item.freeze
        )
    }
}
