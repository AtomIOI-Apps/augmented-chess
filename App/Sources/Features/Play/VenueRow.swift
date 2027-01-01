import SwiftUI
import AppCore

/// Where to play, as plain words. At rest they are all there is on the start screen; once one is chosen,
/// a gold line glides under it.
struct VenueRow: View {
    let choices: [Venue]
    @Binding var pick: Venue
    let isOpen: Bool
    /// A word was touched, the chosen one too.
    let onTouch: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(choices, id: \.self) { venue in
                let chosen: Bool = isOpen && venue == pick
                Text(venue.title)
                    .font(Typo.display(20))
                    .foregroundStyle(chosen || !isOpen ? Palette.sage900 : Palette.ink2.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
                    .frame(height: isOpen ? 46 : 64)
                    .overlay(alignment: .leading) {
                        if venue != choices.first {
                            Rectangle().fill(Palette.divider)
                                .frame(width: 1, height: 26)
                                .opacity(isOpen ? 0 : 1)
                        }
                    }
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(venue.title)
                    .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("seg-\(venue.title)")
            }
        }
        .background(alignment: .bottom) {
            Rectangle().fill(Palette.divider).frame(height: 1)
                .padding(.horizontal, 6)
                .opacity(isOpen ? 1 : 0)
        }
        .overlay {
            // Always there, so that it stays under its word while the card changes its width.
            GeometryReader { row in
                let share: CGFloat = row.size.width / CGFloat(max(1, choices.count))
                let place = CGFloat(choices.firstIndex(of: pick) ?? 0)
                goldLine
                    .frame(width: share, height: row.size.height, alignment: .bottom)
                    .offset(x: place * share, y: 1)
                    .opacity(isOpen ? 1 : 0)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        // The card grows: the words and the line move with it as one.
        .geometryGroup()
        .slideChoice(choices, pick: $pick, onTouch: onTouch)
    }

    /// Thin towards its ends, like the stroke of a pen.
    private var goldLine: some View {
        Capsule()
            .fill(LinearGradient(colors: [Palette.gold.opacity(0), Palette.gold, Palette.gold.opacity(0)],
                                 startPoint: .leading, endPoint: .trailing))
            .frame(width: 92, height: 3)
    }
}

/// Against a bot or against a second player on this phone.
struct RivalSwitch: View {
    let choices: [Rival]
    @Binding var pick: Rival

    var body: some View {
        let position = CGFloat(choices.firstIndex(of: pick) ?? 0)
        HStack(spacing: 0) {
            ForEach(choices, id: \.self) { rival in
                label(rival)
                    .foregroundStyle(Palette.ink2)
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(rival.title)
                    .accessibilityAddTraits(rival == pick ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("seg-\(rival.title)")
            }
        }
        .background { SlidingCapsule(position: position, count: choices.count) }
        .overlay {
            HStack(spacing: 0) { ForEach(choices, id: \.self) { label($0) } }
                .litUnderCapsule(position: position, count: choices.count)
        }
        .slideChoice(choices, pick: $pick)
        .padding(3)
        .background { SegmentTrack() }
    }

    private func label(_ rival: Rival) -> some View {
        Text(rival.title)
            .font(.system(size: 14, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
    }
}

extension View {
    /// Choices of equal width side by side: a tap picks one, and a finger that slides along them takes the
    /// choice with it.
    func slideChoice<Choice: Hashable>(_ choices: [Choice], pick: Binding<Choice>,
                                       onTouch: @escaping () -> Void = {}) -> some View {
        modifier(SlideChoice(choices: choices, pick: pick, onTouch: onTouch))
    }
}

private struct SlideChoice<Choice: Hashable>: ViewModifier {
    let choices: [Choice]
    @Binding var pick: Choice
    let onTouch: () -> Void

    @State private var width: CGFloat = 1
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.hapticsOn) private var hapticsOn
    @Environment(\.sound) private var sound

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                choose(at: value.location.x)
            }
            // Not a button for each: the one where a slide begins would take the choice back at its end.
            .exclusively(before: SpatialTapGesture().onEnded { choose(at: $0.location.x) }))
            .allowsHitTesting(isEnabled)
            .sensoryFeedback(.selection, trigger: pick) { _, _ in hapticsOn }
    }

    private func choose(at x: CGFloat) {
        guard !choices.isEmpty else { return }
        let place = Int(x / max(1, width) * CGFloat(choices.count))
        let choice = choices[min(choices.count - 1, max(0, place))]
        onTouch()
        guard choice != pick else { return }
        sound?.play(.select)
        withAnimation(reduceMotion ? Motion.fade : Motion.settle) { pick = choice }
    }
}
