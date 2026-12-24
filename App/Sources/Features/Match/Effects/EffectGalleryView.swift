import AppCore
import SwiftUI

/// Frozen effect moments for screenshots. UI-test launches only:
/// `-fxFreeze <card>:<moment>:<seconds>` shows one, `-fxGallery` steps through `EffectRegistry.gallery`,
/// `-fxGallery 2/3` through one share of it.
struct EffectGalleryView: View {
    private struct Item {
        let number: Int
        let freeze: EffectFreeze
        let controller: MatchController
    }

    private static let pictures: [EffectFreeze] = {
        let args = ProcessInfo.processInfo.arguments
        func value(after flag: String) -> String? {
            args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        }
        if let one = value(after: "-fxFreeze").flatMap({ EffectFreeze($0) }) { return [one] }
        return EffectRegistry.gallery(part: value(after: "-fxGallery"))
    }()

    /// Only the picture on screen has a match; building all of them takes long.
    @State private var item: Item?
    @State private var boardReady = false
    @State private var veil = EffectVeilState()

    var body: some View {
        ZStack {
            GardenStill(forMatch: true)
                .ignoresSafeArea()
            EffectDuskVeil(state: veil)
            if let item {
                ChessBoard3DView(snapshot: snapshot(item), onTap: { _ in }, onReady: { boardReady = true }, dealsIn: false, veil: veil)
                    .ignoresSafeArea()
                VStack {
                    HStack(spacing: 8) {
                        Text(item.freeze.text)
                            .accessibilityIdentifier("fx.name")
                        Text("\(item.number)/\(Self.pictures.count)")
                            .accessibilityIdentifier("fx.count")
                    }
                    .font(.caption2)
                    Spacer()
                    if boardReady {
                        Button { show(item.number + 1) } label: {
                            Text("Next")
                                .font(.headline)
                                .frame(width: 120, height: 48)
                                .background(.thinMaterial, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("fx.next")
                        .padding(.bottom, 12)
                    }
                }
                .zIndex(1)
            }
        }
        .onAppear { if item == nil { show(1) } }
    }

    private func show(_ number: Int) {
        guard Self.pictures.indices.contains(number - 1) else { return }
        let freeze = Self.pictures[number - 1]
        item = Item(number: number, freeze: freeze,
                    controller: MatchController(setup: .effectGallery(freeze), settings: AppStore.demo().profile.settings))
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
