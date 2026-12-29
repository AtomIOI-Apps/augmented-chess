import SwiftUI
import AppCore
import ChessCore

/// The player's own cards, always in view under the board: what each one does and how it is doing.
struct MatchCards: View {
    let controller: MatchController
    /// Seconds from a new card in the match to its arrival from the draft.
    let landsAfter: Double
    /// Opens the full rules of the card in this slot.
    let onOpen: (Int) -> Void

    @State private var popped = false
    @Environment(\.sound) private var sound
    @Environment(\.haptics) private var haptics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Item: Identifiable {
        let id: Int
        let pill: AugmentPill
        let status: String
        let usable: Bool
    }

    private var items: [Item] {
        guard AppFeatures.augmentDrafts, controller.setup.augmentsEnabled else { return [] }
        let usable = usableCards
        return controller.augmentRows(for: controller.bottomColor, showsNextDraft: false).compactMap { row in
            guard case .card(let stage, let pill, let status) = row else { return nil }
            return Item(id: stage, pill: pill, status: status, usable: usable.contains(pill.id))
        }
    }

    /// Asks what the buttons below ask, so the green edge and the buttons always agree.
    private var usableCards: Set<AugmentID> {
        // Between the two steps of a card nothing else can be used.
        if let step = controller.twoStep, step.first != nil { return [step.source] }
        var usable = Set(controller.tapAbilities(for: controller.bottomColor).map(\.source))
        if let step = controller.twoStep { usable.insert(step.source) }
        if controller.twinStepAvailable { usable.insert(TwinStep.id) }
        if controller.swapAvailable { usable.insert(VanguardSwap.id) }
        return usable
    }

    /// Both players of a shared phone count: the sides swap right after a pick.
    private var picked: Int {
        let players: [PlayerColor] = controller.isPassAndPlay ? [.white, .black] : [controller.bottomColor]
        return players.reduce(0) { $0 + controller.ownedAugments(of: $1) }
    }

    var body: some View {
        let items = items
        let size: CGFloat = items.count > 2 ? 11.5 : items.count == 2 ? 12.5 : 14
        HStack(spacing: MatchLayout.cardGap) {
            ForEach(items) { item in
                // On a shared phone the row already shows the other player's cards.
                let pops = popped && !controller.isPassAndPlay && item.id == items.last?.id
                Button { onOpen(item.id) } label: { card(item, size: size, glows: pops) }
                    .buttonStyle(.pressable)
                    .scaleEffect(pops ? 1.08 : 1)
                    .accessibilityLabel(item.pill.name)
                    .accessibilityValue([item.status, text(item.pill)].joined(separator: ". "))
                    .accessibilityHint("Shows the full rules")
                    .accessibilityIdentifier("ownCard-\(item.id)")
                    .accessibilityShowsLargeContentViewer { Text("\(item.pill.name): \(text(item.pill))") }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: picked) { old, new in
            guard new > old else { return }
            // Lands as the drafted card arrives from the overlay.
            let delay = reduceMotion ? 0.25 : landsAfter
            sound?.schedule([TimedCue(cue: .slotFill, delay: delay)])
            haptics?.schedule([TimedHaptic(cue: .snap, delay: delay)])
            guard !reduceMotion else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(delay))
                withAnimation(Motion.pop) { popped = true }
                try? await Task.sleep(for: .milliseconds(500))
                withAnimation(Motion.settle) { popped = false }
            }
        }
    }

    private func text(_ pill: AugmentPill) -> String {
        AugmentLibrary.info(pill.id)?.cardText ?? pill.summary
    }

    private func card(_ item: Item, size: CGFloat, glows: Bool) -> some View {
        let info = AugmentLibrary.info(item.pill.id)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                if let info { AugmentArt(info: info).frame(width: 17, height: 17) }
                Text(info?.slotName ?? item.pill.name)
                    .font(.system(size: size + 0.5, weight: .bold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(height: 17)
            rule(item)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(Palette.ink2)
                .lineLimit(4)
                .minimumScaleFactor(0.85)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(HUDGlass(radius: 14))
        .overlay(shape.strokeBorder(Palette.sage600, lineWidth: 2).opacity(item.usable ? 1 : 0))
        .overlay(shape.strokeBorder(Palette.goldLight, lineWidth: 3).opacity(glows ? 1 : 0))
        .contentShape(shape)
    }

    /// The state leads where there is one to tell; a card that simply works says only what it does.
    private func rule(_ item: Item) -> Text {
        let rule = Text(text(item.pill))
        guard item.status != AugmentStatus.active else { return rule }
        let state = Text(item.status).bold().foregroundStyle(Palette.sage700)
        return Text("\(state) · \(rule)")
    }
}
