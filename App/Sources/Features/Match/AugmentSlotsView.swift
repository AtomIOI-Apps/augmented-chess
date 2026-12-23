import SwiftUI
import AppCore
import ChessCore

// MARK: - Augment Slots Row (bottom HUD)

/// Three compact augment slots for one player, plus an ability pill when an owned augment
/// exposes an activation. Owned slots open the augment's detail sheet.
struct AugmentSlotsRow: View {
    let controller: MatchController
    let color: PlayerColor

    @State private var detail: AugmentInfo?
    @State private var pulsing: Set<Int> = []
    @Environment(\.sound) private var sound
    @Environment(\.haptics) private var haptics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static func ownedCount(_ slots: [AugmentSlot]) -> Int {
        slots.reduce(0) { count, slot in
            if case .owned = slot { return count + 1 }
            return count
        }
    }

    var body: some View {
        let slots = controller.augmentSlots(for: color)
        let abilities = controller.hud(for: color).abilities

        HStack(spacing: 6) {
            // Availability stays true while the mode is on; the label follows `twinStep`.
            if color == controller.projection.sideToMove,
               controller.twinStep != nil || controller.twinStepAvailable {
                twinStepPill
            }
            if !abilities.isEmpty {
                abilityPill(abilities)
            }
            ForEach(Array(slots.prefix(3).enumerated()), id: \.offset) { index, slot in
                slotView(slot)
                    .overlay(
                        RoundedRectangle(cornerRadius: SlotMetrics.corner, style: .continuous)
                            .strokeBorder(Palette.goldLight, lineWidth: 2.5)
                            .opacity(pulsing.contains(index) ? 1 : 0)
                    )
                    .scaleEffect(pulsing.contains(index) ? 1.18 : 1)
                    .accessibilityIdentifier("augmentSlot-\(index)")
            }
        }
        .onChange(of: Self.ownedCount(slots)) { old, new in
            guard new > old else { return }
            sound?.schedule([TimedCue(cue: .slotFill, delay: reduceMotion ? 0.25 : 0.7)])
            haptics?.schedule([TimedHaptic(cue: .snap, delay: reduceMotion ? 0.25 : 0.7)])
            guard !reduceMotion else { return }
            let index = new - 1
            Task { @MainActor in
                // Lands as the drafted card arrives from the overlay.
                try? await Task.sleep(for: .milliseconds(700))
                withAnimation(Motion.pop) { _ = pulsing.insert(index) }
                try? await Task.sleep(for: .milliseconds(240))
                withAnimation(Motion.settle) { _ = pulsing.remove(index) }
            }
        }
        .sheet(item: $detail) { AugmentDetailSheet(info: $0).preferredColorScheme(.light) }
    }

    @ViewBuilder
    private func slotView(_ slot: AugmentSlot) -> some View {
        switch slot {
        case .owned(let pill):
            Button {
                detail = AugmentLibrary.info(pill.id)
            } label: {
                // A counter needs a third row: tighten so it fits the slot's height.
                VStack(spacing: pill.counterText == nil ? 2 : 1) {
                    TierGem(tier: pill.tier, size: pill.counterText == nil ? 14 : 12)
                    Text(pill.name)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    if let counter = pill.counterText {
                        Text(counter)
                            .font(.system(size: 9, weight: .bold).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .foregroundStyle(Palette.sage700)
                    }
                }
                .frame(width: SlotMetrics.width, height: SlotMetrics.height)
                .background(
                    RoundedRectangle(cornerRadius: SlotMetrics.corner, style: .continuous)
                        .fill(Color.white.opacity(0.55))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: SlotMetrics.corner, style: .continuous)
                        .strokeBorder(Palette.hairline, lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("\(pill.name), \(pill.tier.description) augment")

        case .upcoming(let stage, let turn, let tier):
            VStack(spacing: 2) {
                if let tier {
                    TierGem(tier: tier, size: 12).opacity(0.55)
                }
                Text("Stage \(stage)")
                    .font(.system(size: 9, weight: .semibold))
                Text("Turn \(turn)")
                    .font(.system(size: 9, weight: .medium))
            }
            .foregroundStyle(Palette.ink3)
            .frame(width: SlotMetrics.width, height: SlotMetrics.height)
            .overlay(
                RoundedRectangle(cornerRadius: SlotMetrics.corner, style: .continuous)
                    .strokeBorder(Palette.ink3.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Stage \(stage) · Turn \(turn)")

        case .skipped:
            Text("No augments")
                .font(.system(size: 9, weight: .semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(Palette.ink3.opacity(0.8))
                .frame(width: SlotMetrics.width, height: SlotMetrics.height)
                .background(
                    RoundedRectangle(cornerRadius: SlotMetrics.corner, style: .continuous)
                        .fill(Palette.ink3.opacity(0.12))
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("No augments")
        }
    }

    @ViewBuilder
    private func abilityPill(_ abilities: [AbilityActivation]) -> some View {
        let first = abilities[0]
        let title = AugmentLibrary.info(first.source)?.name ?? first.source.rawValue
        let label = HStack(spacing: 4) {
            Image(systemName: "bolt.fill").font(.system(size: 10, weight: .bold))
            Text(abilities.count > 1 ? "Abilities" : title)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Capsule().fill(Palette.sage600))

        if abilities.count > 1 {
            Menu {
                ForEach(Array(abilities.enumerated()), id: \.offset) { _, ability in
                    Button(AugmentLibrary.info(ability.source)?.name ?? ability.source.rawValue) {
                        controller.activateAbility(ability)
                    }
                }
            } label: { label }
            .accessibilityIdentifier("abilityPill")
        } else {
            Button { controller.activateAbility(first) } label: { label }
                .buttonStyle(.plain)
                .accessibilityIdentifier("abilityPill")
        }
    }

    private var twinStepPill: some View {
        let active = controller.twinStep != nil
        return Button {
            if active { controller.cancelTwinStep() } else { controller.beginTwinStep() }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: active ? "xmark" : "bolt.fill").font(.system(size: 10, weight: .bold))
                Text(active ? "Cancel" : "Twin Step")
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Capsule().fill(Palette.sage600))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("twinStepPill")
        .accessibilityLabel(active ? "Cancel Twin Step" : "Twin Step, move two pawns")
    }

    private enum SlotMetrics {
        static let width: CGFloat = 54
        static let height: CGFloat = 50
        static let corner: CGFloat = 10
    }
}

// MARK: - Coming Soon Tag

/// Small capsule marking catalog entries and draft styles that aren't playable yet.
struct ComingSoonTag: View {
    var text = "Coming soon"

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Palette.ink3)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Palette.hairline))
            .fixedSize()
    }
}

// MARK: - Match Toast

/// Glass capsule notice shown at the top of the match screen; dismisses itself after 2.2 s.
struct MatchToast: View {
    let text: String
    var onDismiss: () -> Void = {}

    var body: some View {
        Text(text)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(Palette.ink)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule().fill(Color(hex: 0xFAF6EA, opacity: 0.72)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.75), lineWidth: 1))
                    .shadow(color: Palette.shadow.opacity(0.16), radius: 10, y: 4)
            )
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("matchToast")
            .task(id: text) {
                try? await Task.sleep(for: .seconds(2.2))
                guard !Task.isCancelled else { return }
                onDismiss()
            }
    }
}
