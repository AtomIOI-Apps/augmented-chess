import SwiftUI
import AppCore
import ChessCore

/// The other player's cards, always in view under the bar. A tap opens the full rules.
struct FoeCards: View {
    let controller: MatchController
    /// Pictures alone, for the short phone.
    let compact: Bool
    /// Opens the full rules of the card in this slot.
    let onOpen: (Int) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Item: Identifiable, Equatable {
        let id: Int
        let pill: AugmentPill
        let status: String
    }

    private var items: [Item] {
        guard AppFeatures.augmentDrafts, controller.setup.augmentsEnabled else { return [] }
        return controller.augmentRows(for: controller.topColor, showsNextDraft: false).compactMap { row in
            guard case .card(let stage, let pill, let status) = row else { return nil }
            return Item(id: stage, pill: pill, status: status)
        }
    }

    var body: some View {
        let items = items
        HStack(spacing: compact ? 3 : 5) {
            ForEach(items) { item in
                Button { onOpen(item.id) } label: { label(item) }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("\(controller.playerName(for: controller.topColor))'s \(item.pill.name)")
                    .accessibilityValue(item.status)
                    .accessibilityHint("Shows the full rules")
                    .accessibilityIdentifier("foeCard-\(item.id)")
                    .accessibilityShowsLargeContentViewer { Text("\(item.pill.name): \(item.status)") }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .frame(maxHeight: .infinity)
        .motion(Motion.settle, reduceMotion: reduceMotion, value: items.map(\.id))
    }

    @ViewBuilder
    private func label(_ item: Item) -> some View {
        let info = AugmentLibrary.info(item.pill.id)
        let shape = RoundedRectangle(cornerRadius: compact ? 8 : 12, style: .continuous)
        HStack(spacing: 4) {
            if let info { AugmentArt(info: info).frame(width: 20, height: 20) }
            if !compact {
                Text(info?.slotName ?? item.pill.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .minimumScaleFactor(0.72)
                if let progress = item.pill.progress {
                    Text("\(progress.value)/\(progress.goal)")
                        .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(Palette.sage700)
                        .fixedSize()
                }
            }
        }
        .lineLimit(1)
        .padding(.horizontal, compact ? 2 : 6)
        .frame(maxHeight: .infinity)
        .background(HUDGlass(radius: compact ? 8 : 12))
        .overlay(shape.strokeBorder(edge(item.pill.tier), lineWidth: 1.5))
        // Taps count up to the middle of the gaps above and below, not beside: another card is there.
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .padding(.vertical, -2)
    }

    private func edge(_ tier: AugmentTier) -> Color {
        switch tier {
        case .silver: Color(hex: 0x8D939A)
        case .gold: Palette.gold
        case .prismatic: Color(hex: 0xB3A9C9)
        }
    }
}

/// How many turns are left until both players draft again; golden in the last one.
struct AugmentCountdownChip: View {
    let controller: MatchController

    var body: some View {
        if let turns = controller.turnsUntilDraft {
            let isNext = turns == 1
            HStack(spacing: 4) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                Text(AugmentCountdown.short(turns))
                    .font(.system(size: 12, weight: .bold).monospacedDigit())
                    .contentTransition(.numericText(countsDown: true))
            }
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(Palette.goldInk)
            .padding(.horizontal, 9)
            .frame(maxHeight: .infinity)
            .background {
                if isNext {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.goldPale)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.gold, lineWidth: 1.5))
                } else {
                    HUDGlass(radius: 12)
                }
            }
            .animation(.easeOut(duration: 0.24), value: turns)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AugmentCountdown.spoken(turns))
            .accessibilityIdentifier("augmentCountdown")
            .accessibilityShowsLargeContentViewer { Text(AugmentCountdown.short(turns)) }
        }
    }
}
