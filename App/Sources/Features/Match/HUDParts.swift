import SwiftUI
import AppCore
import ChessCore

/// The milky glass under the parts of the match screen.
struct HUDGlass: View {
    let radius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape
            .fill(.ultraThinMaterial)
            .overlay(shape.fill(Color(hex: 0xFAF6EA, opacity: 0.72)))
            .overlay(shape.strokeBorder(Color.white.opacity(0.75), lineWidth: 1))
            .shadow(color: Palette.shadow.opacity(0.14), radius: 10, y: 4)
    }
}

/// Hands out the places of the match screen's parts. Its content is laid out over the whole screen,
/// safe areas included, from the top left corner.
struct MatchLayoutReader<Content: View>: View {
    @ViewBuilder let content: (MatchLayout) -> Content

    var body: some View {
        GeometryReader { geo in
            let inset = geo.safeAreaInsets
            let full = CGSize(width: geo.size.width + inset.leading + inset.trailing,
                              height: geo.size.height + inset.top + inset.bottom)
            ZStack(alignment: .topLeading) {
                content(MatchLayout(size: full, safeTop: inset.top, safeBottom: inset.bottom))
            }
            .frame(width: full.width, height: full.height, alignment: .topLeading)
            .offset(x: -inset.leading, y: -inset.top)
        }
    }
}

extension View {
    /// Fills `place` of a `MatchLayoutReader`.
    func placed(in place: CGRect, alignment: Alignment = .center) -> some View {
        frame(width: place.width, height: place.height, alignment: alignment)
            .offset(x: place.minX, y: place.minY)
    }

    /// Across the whole width of a `MatchLayoutReader`, growing upwards from `bottom`.
    func placed(above bottom: Double) -> some View {
        frame(maxWidth: .infinity)
            .frame(height: bottom, alignment: .bottom)
    }
}

/// The time in the top bar.
struct ClockChip: View {
    let ms: Int
    let running: Bool

    @State private var lowBeat = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isLow: Bool { ms < 10_000 }

    private var ink: Color {
        if running { return .white }
        return isLow ? Palette.loss : Palette.ink2
    }

    private var ground: Color {
        if running { return isLow ? Palette.loss : Palette.sage600 }
        return isLow ? Palette.lossTint : Color(hex: 0xEFE8D6)
    }

    var body: some View {
        Text(Format.clock(milliseconds: ms))
            .font(.system(size: 15, weight: .semibold).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .foregroundStyle(ink)
            .padding(.horizontal, 8)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ground))
            // Under 10 s the chip throbs once a second with the heartbeat haptic.
            .scaleEffect(lowBeat ? 1.12 : 1)
            .onChange(of: isLow && running ? (ms + 999) / 1000 : -1) { _, second in
                guard second > 0, !reduceMotion else { return }
                withAnimation(.spring(response: 0.12, dampingFraction: 0.45)) { lowBeat = true }
                withAnimation(.easeOut(duration: 0.35).delay(0.12)) { lowBeat = false }
            }
    }
}
