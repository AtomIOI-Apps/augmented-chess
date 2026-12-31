import SwiftUI
import AppCore
import ChessCore

/// The buttons beside the menu button. They are there only while they can be used.
struct MatchActions: View {
    let controller: MatchController

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What is on offer; a change brings the new buttons in.
    private enum Offer: Hashable {
        case none, confirm, twinStep, swap, secondMove
        case cards(double: Bool, twinStep: Bool, swap: Bool, abilities: Int)
    }

    /// Nothing is on offer, so the row is free for the moves.
    var isIdle: Bool { offer == .none }

    private var abilities: [AbilityActivation] {
        guard AppFeatures.augmentDrafts, controller.setup.augmentsEnabled else { return [] }
        return controller.tapAbilities(for: controller.bottomColor)
    }

    private var offer: Offer {
        guard controller.pendingPromotion == nil, !controller.isFinished else { return .none }
        if controller.pendingConfirmMove != nil { return .confirm }
        if controller.twinStep != nil { return .twinStep }
        if controller.swapInput != nil { return .swap }
        if controller.twoStep?.first != nil { return .secondMove }
        let cards = Offer.cards(double: controller.twoStep != nil, twinStep: controller.twinStepAvailable,
                                swap: controller.swapAvailable, abilities: abilities.count)
        return cards == .cards(double: false, twinStep: false, swap: false, abilities: 0) ? .none : cards
    }

    var body: some View {
        let offer = offer
        ZStack(alignment: .bottomTrailing) {
            if offer != .none {
                content(offer)
                    .id(offer)
                    .transition(reduceMotion ? .opacity : .offset(y: 14).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.24), value: offer)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("matchActions")
    }

    @ViewBuilder
    private func content(_ offer: Offer) -> some View {
        switch offer {
        case .none:
            EmptyView()
        case .confirm:
            if let move = controller.pendingConfirmMove { confirmBar(move) }
        case .twinStep:
            let first = controller.twinStep?.first == nil
            row([first ? "Move the first pawn" : "Move a second pawn"], id: "twinStepPrompt") {
                TwinStepPill(controller: controller)
            }
        case .swap:
            let first = controller.swapInput?.chosen == nil
            row([first ? "Choose a piece to swap" : "Choose its neighbour"], id: "swapPrompt") {
                CardPill(title: "Cancel", systemImage: "xmark", identifier: "swapPill",
                         spoken: "Cancel Vanguard Swap", quiet: true) { controller.cancelSwap() }
            }
        case .secondMove:
            row(["Now your second move", "Your second move", "Second move"], id: "doubleTimePrompt") {
                CardPill(title: "Just one move", systemImage: "checkmark", identifier: "justOneMove") {
                    controller.playJustOneMove()
                }
                CardPill(title: "Undo", systemImage: "arrow.uturn.backward", identifier: "undoFirstMove",
                         spoken: "Undo the first move", quiet: true) { controller.takeBackFirstStep() }
            }
        case .cards(let double, let twinStep, let swap, _):
            row(double ? ["Double Time: move twice", "Move twice"] : [], id: "doubleTimePrompt") {
                abilityPill
                if twinStep { TwinStepPill(controller: controller) }
                if swap {
                    CardPill(title: "Swap", systemImage: "arrow.left.arrow.right", identifier: "swapPill",
                             spoken: "Vanguard Swap, swap two neighbours") { controller.beginSwap() }
                }
            }
        }
    }

    /// The prompt beside the buttons, in ever shorter words; where nothing fits, in a slim line
    /// above them. The player's cards start right over that line, so the buttons never stack.
    private func row(_ prompts: [String], id: String, @ViewBuilder _ content: () -> some View) -> some View {
        let buttons = content()
        return ViewThatFits(in: .horizontal) {
            ForEach(prompts, id: \.self) { text in
                HStack(spacing: 8) {
                    prompt(text, id: id)
                    buttons
                }
            }
            VStack(alignment: .trailing, spacing: 1) {
                if let text = prompts.first { prompt(text, id: id, slim: true) }
                HStack(spacing: 8) { buttons }
            }
            VStack(alignment: .trailing, spacing: 1) {
                if let text = prompts.first { prompt(text, id: id, slim: true) }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { buttons }
                }
                .frame(height: 46)
                .defaultScrollAnchor(.trailing)
            }
        }
        .frame(minHeight: 56)
    }

    private func prompt(_ text: String, id: String, slim: Bool = false) -> some View {
        Text(text)
            .font(.system(size: slim ? 12 : 14, weight: .semibold))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, slim ? 10 : 14)
            .padding(.vertical, slim ? 1.5 : 7)
            .background(HUDGlass(radius: slim ? 9 : 16))
            .accessibilityIdentifier(id)
    }

    private func confirmBar(_ move: MoveHint) -> some View {
        HStack(spacing: 6) {
            Text(move.confirmTitle)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("confirmTitle")
            PillButton(title: "Cancel", identifier: "cancelMove", quiet: true) { controller.cancelPendingMove() }
            PillButton(title: "Confirm", identifier: "confirmMove") { controller.confirmPendingMove() }
        }
        .padding(.leading, 16)
        .padding(.trailing, 5)
        .frame(height: 56)
        .background(HUDGlass(radius: 28))
    }

    @ViewBuilder
    private var abilityPill: some View {
        let abilities = abilities
        if abilities.count > 1 {
            Menu {
                ForEach(Array(abilities.enumerated()), id: \.offset) { _, ability in
                    Button(name(of: ability)) { controller.activateAbility(ability) }
                }
            } label: {
                PillLabel(title: "Abilities", systemImage: "bolt.fill")
            }
            .accessibilityIdentifier("abilityPill")
        } else if let ability = abilities.first {
            CardPill(title: name(of: ability), systemImage: "bolt.fill", identifier: "abilityPill") {
                controller.activateAbility(ability)
            }
        }
    }

    private func name(of ability: AbilityActivation) -> String {
        AugmentLibrary.info(ability.source)?.name ?? ability.source.rawValue
    }
}
