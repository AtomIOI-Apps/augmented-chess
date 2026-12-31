import SwiftUI
import AppCore

/// The hedge figures of the garden on a row of board squares, one for each kind of opponent. The chosen
/// one hops onto its square, which turns to gold, and stands out over the edge of the card. A finger
/// that slides along the row takes the choice with it.
struct RivalStatues: View {
    /// How far the chosen figure reaches above the row.
    static let overhang: CGFloat = 22
    static let height: CGFloat = 86

    let choices: [Rival]
    @Binding var pick: Rival

    @State private var width: CGFloat = 1
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.haptics) private var haptics
    @Environment(\.sound) private var sound

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(choices.enumerated()), id: \.element) { place, rival in
                RivalSquare(rival: rival, chosen: rival == pick, light: place % 2 == 1)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(rival.title)
                    .accessibilityAddTraits(rival == pick ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { choose(rival) }
                    .accessibilityIdentifier("seg-\(rival.title)")
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { value in
            guard abs(value.translation.width) > abs(value.translation.height) else { return }
            choose(rival(at: value.location.x))
        }
        // Not a button for each: the one where a slide begins would take the choice back at its end.
        .exclusively(before: SpatialTapGesture().onEnded { choose(rival(at: $0.location.x)) }))
        .allowsHitTesting(isEnabled)
    }

    private func rival(at x: CGFloat) -> Rival {
        choices[min(choices.count - 1, max(0, Int(x / max(1, width) * CGFloat(choices.count))))]
    }

    private func choose(_ rival: Rival) {
        guard rival != pick else { return }
        sound?.play(.select)
        haptics?.play(.pickup)
        haptics?.schedule([TimedHaptic(cue: .land(.knight), delay: reduceMotion ? 0 : RivalSquare.landing)])
        withAnimation(reduceMotion ? Motion.fade : Motion.settle) { pick = rival }
    }
}

private struct RivalSquare: View {
    /// From the tap until the figure is down again.
    static let landing: TimeInterval = 0.3

    let rival: Rival
    let chosen: Bool
    /// The colour of its square on the board.
    let light: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Counts the hops: one for each time it is chosen.
    @State private var hops = 0

    private struct Hop {
        var rise: CGFloat = 0
        var stretch: CGFloat = 1
        var ring: CGFloat = 1
    }

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .bottom) {
                Color.clear
                square
                figure
            }
            Text(rival.title)
                .font(.system(size: 13, weight: chosen ? .bold : .semibold))
                .foregroundStyle(chosen ? Palette.sage900 : Palette.ink2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .frame(height: RivalStatues.height)
        .contentShape(Rectangle())
        .onChange(of: chosen) { _, chosen in
            if chosen, !reduceMotion { hops += 1 }
        }
    }

    private var square: some View {
        BoardSquare()
            .fill(light ? Self.cream : Self.sage)
            .overlay { BoardSquare().fill(Self.gold).opacity(chosen ? 1 : 0) }
            .overlay { BoardSquare().stroke(chosen ? Palette.goldDeep : Palette.hairline, lineWidth: 1) }
            .frame(height: 24)
            .padding(.horizontal, 3)
    }

    private var figure: some View {
        ZStack(alignment: .bottom) {
            ForEach(Array(rival.statues.enumerated()), id: \.offset) { i, name in
                let pair: Bool = rival.statues.count > 1
                Image(name)
                    .resizable()
                    .scaledToFit()
                    .frame(height: pair && i == 1 ? 68 : 80)
                    .offset(x: pair ? (i == 0 ? -13 : 15) : 0)
            }
        }
        .shadow(color: Palette.shadow.opacity(chosen ? 0.35 : 0), radius: 4, y: 3)
        .scaleEffect(chosen ? 1 : 0.68, anchor: .bottom)
        .saturation(chosen ? 1 : 0.8)
        .opacity(chosen ? 1 : 0.92)
        .keyframeAnimator(initialValue: Hop(), trigger: hops) { figure, hop in
            figure
                .scaleEffect(x: 2 - hop.stretch, y: hop.stretch, anchor: .bottom)
                .offset(y: -hop.rise)
                .background(alignment: .bottom) {
                    // Where it lands, a ring runs outwards.
                    Ellipse()
                        .stroke(Palette.goldPale, lineWidth: 2)
                        .frame(width: 30 + 70 * hop.ring, height: 9 + 15 * hop.ring)
                        .opacity(Double(1 - hop.ring))
                        .offset(y: 6)
                }
        } keyframes: { _ in
            KeyframeTrack(\.rise) {
                CubicKeyframe(22, duration: 0.16)
                CubicKeyframe(0, duration: 0.14)
            }
            KeyframeTrack(\.stretch) {
                CubicKeyframe(1.08, duration: 0.16)
                CubicKeyframe(1.02, duration: 0.14)
                CubicKeyframe(0.86, duration: 0.07)
                SpringKeyframe(1, duration: 0.4, spring: .bouncy)
            }
            KeyframeTrack(\.ring) {
                LinearKeyframe(1, duration: 0.29)
                MoveKeyframe(0)
                CubicKeyframe(1, duration: 0.42)
            }
        }
        .padding(.bottom, 7)
        // It stands out over the row without making the row taller.
        .frame(height: 0, alignment: .bottom)
        .accessibilityHidden(true)
    }

    private static let sage = LinearGradient(colors: [Color(hex: 0x9DB793), Color(hex: 0x7E9C78)], startPoint: .top, endPoint: .bottom)
    private static let cream = LinearGradient(colors: [Color(hex: 0xE9DBB8), Color(hex: 0xCFBC8C)], startPoint: .top, endPoint: .bottom)
    private static let gold = LinearGradient(colors: [Color(hex: 0xF6D88E), Color(hex: 0xC99B45)], startPoint: .top, endPoint: .bottom)
}

/// One square of a board, seen from the player's seat.
private struct BoardSquare: Shape {
    func path(in r: CGRect) -> Path {
        let inset: CGFloat = r.width * 0.09
        return Path { p in
            p.move(to: CGPoint(x: r.minX + inset, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - inset, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
        }
    }
}
