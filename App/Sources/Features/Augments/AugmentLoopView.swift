import AppCore
import ChessCore
import SwiftUI

/// Every animation of one card in a loop, like a video, drawn live by the real clips on a small board.
/// Never on top of a match: a second 3D board would run beside the first.
struct AugmentLoopView: View {
    private let loop: EffectLoop
    /// Its page is the one in view. Only that one has a 3D board.
    private let isActive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    /// Built once the sheet is up.
    @State private var controller: MatchController?
    @State private var boardReady = false
    /// The board has faded in. The loop waits for it, or its first moments would pass unseen.
    @State private var boardShown = false
    @State private var veil = EffectVeilState()
    @State private var held: EffectMoment?
    /// The player asked for it. With Reduce Motion nothing starts by itself.
    @State private var started = false

    private static let height: CGFloat = 300
    /// The camera is made for a whole match screen. The board is drawn on one of this height, and the
    /// player shows the middle of it, where the table just fits.
    private var screenHeight: CGFloat { Self.height / (hasStone ? 0.52 : 0.45) }
    /// The table's middle lies a little above the middle of that screen.
    private var shift: CGFloat { hasStone ? -21 : screenHeight * 0.013 }
    /// The Sixfold flower lies in front of the board and needs more of the table.
    private var hasStone: Bool { loop.card == SixfoldEffects.id }

    /// Nil when this card has nothing to show.
    init?(card: String, isActive: Bool = true) {
        guard AppFeatures.showsBoardEffects, let loop = EffectLoop(AugmentID(card)) else { return nil }
        self.loop = loop
        self.isActive = isActive
    }

    private var plays: Bool { started || !reduceMotion }

    private var title: String {
        let moment = held ?? veil.loopMoment
        return (loop.parts.first { $0.moment == moment } ?? loop.parts.first)?.title ?? ""
    }

    var body: some View {
        VStack(spacing: 8) {
            player
                .padding(.horizontal, 18)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .accessibilityIdentifier("loop.title")
            FadingScrollRow(spacing: 7) {
                Chip(title: "All", selected: held == nil) { show(nil) }
                    .accessibilityIdentifier("loop.all")
                ForEach(loop.parts) { part in
                    Chip(title: part.title, selected: held == part.moment) { show(part.moment) }
                        .accessibilityIdentifier("loop.part.\(part.moment.name)")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("augmentLoop")
        .task(id: isActive) {
            guard isActive else { return clear() }
            guard controller == nil else { return }
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            controller = MatchController(setup: .effectGallery(EffectFreeze(card: loop.card, moment: .pick, seconds: 0)),
                                         settings: GameSettings())
        }
        // The board reports ready whether or not the loop runs.
        .task(id: boardReady) {
            guard boardReady, !boardShown else { return }
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { boardShown = true }
        }
    }

    private var player: some View {
        Color.clear
            .frame(height: Self.height)
            .overlay {
                ZStack {
                    GardenStill(forMatch: true, framing: .fitted)
                    EffectDuskVeil(state: veil)
                    if let controller {
                        ChessBoard3DView(snapshot: snapshot(controller), onTap: { _ in }, onReady: { boardReady = true },
                                         dealsIn: false, veil: veil, framing: .fitted)
                            .opacity(boardReady ? 1 : 0)
                            .animation(.easeOut(duration: 0.25), value: boardReady)
                    }
                }
                .frame(height: screenHeight)
                .offset(y: shift)
                // Swipes over the board scroll the sheet.
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
            .overlay {
                if !plays {
                    Button { started = true } label: {
                        Label("Play", systemImage: "play.fill")
                            .font(.headline)
                            .foregroundStyle(Palette.ink)
                            .frame(width: 120, height: 48)
                            .background(.thinMaterial, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("loop.play")
                }
            }
    }

    /// Back to the empty table, for the next time the page comes into view.
    private func clear() {
        controller = nil
        boardReady = false
        boardShown = false
        veil = EffectVeilState()
        held = nil
        started = false
    }

    private func show(_ moment: EffectMoment?) {
        held = moment
        started = true
    }

    private func snapshot(_ controller: MatchController) -> BoardSnapshot {
        BoardSnapshot(
            matchID: controller.setup.id,
            projection: controller.projection,
            hints: [],
            selected: nil,
            pendingTo: nil,
            stagedStep: nil,
            batch: controller.animationBatch,
            viewer: .white,
            boardView: .threeD,
            boardTheme: .courtyard,
            pieceTheme: .classic,
            showCoordinates: false,
            showLegalMoves: false,
            inputLocked: true,
            // Already when the app turns inactive: in the background no view update would tell the board.
            loop: EffectLoopState(card: loop.card, held: held, isRunning: plays && boardShown && scenePhase == .active)
        )
    }
}
