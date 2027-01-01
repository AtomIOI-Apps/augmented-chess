import SwiftUI
import AppCore

/// Whom to play, as plain words over a fine line. A gold line glides under the chosen word. A finger that
/// slides along the row takes the choice with it.
struct RivalRow: View {
    let choices: [Rival]
    @Binding var pick: Rival
    /// A word was touched, the chosen one too.
    let onTouch: () -> Void

    @State private var width: CGFloat = 1
    @Namespace private var line
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.hapticsOn) private var hapticsOn
    @Environment(\.sound) private var sound

    var body: some View {
        HStack(spacing: 0) {
            ForEach(choices, id: \.self) { rival in
                let chosen: Bool = rival == pick
                Text(rival.title)
                    .font(Typo.display(18))
                    .foregroundStyle(chosen ? Palette.sage900 : Palette.ink2.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .overlay(alignment: .bottom) {
                        if chosen {
                            goldLine.matchedGeometryEffect(id: "chosen", in: line)
                        }
                    }
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(rival.title)
                    .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { choose(rival) }
                    .accessibilityIdentifier("seg-\(rival.title)")
            }
        }
        .background(alignment: .bottom) {
            Rectangle().fill(Palette.divider).frame(height: 1).padding(.horizontal, 6)
        }
        // The card grows: the words and the line move with it as one.
        .geometryGroup()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { value in
            guard abs(value.translation.width) > abs(value.translation.height) else { return }
            choose(rival(at: value.location.x))
        }
        // Not a button for each: the one where a slide begins would take the choice back at its end.
        .exclusively(before: SpatialTapGesture().onEnded { choose(rival(at: $0.location.x)) }))
        .allowsHitTesting(isEnabled)
        .sensoryFeedback(.selection, trigger: pick) { _, _ in hapticsOn }
    }

    /// Thin towards its ends, like the stroke of a pen.
    private var goldLine: some View {
        Capsule()
            .fill(LinearGradient(colors: [Palette.gold.opacity(0), Palette.gold, Palette.gold.opacity(0)],
                                 startPoint: .leading, endPoint: .trailing))
            .frame(width: 92, height: 3)
            .offset(y: 1)
    }

    private func rival(at x: CGFloat) -> Rival {
        choices[min(choices.count - 1, max(0, Int(x / max(1, width) * CGFloat(choices.count))))]
    }

    private func choose(_ rival: Rival) {
        onTouch()
        guard rival != pick else { return }
        sound?.play(.select)
        withAnimation(reduceMotion ? Motion.fade : Motion.settle) { pick = rival }
    }
}
