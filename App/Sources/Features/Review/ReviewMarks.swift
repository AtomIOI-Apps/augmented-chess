import SwiftUI
import AppCore
import ChessCore

/// Who is ahead: White's share from the left, Black's from the right, and the lead on the leader's side.
struct EvaluationBar: View {
    /// nil until the first score is there.
    let score: PositionScore?
    /// The side at the bottom of the board; its share comes from the left.
    let bottom: PlayerColor
    var height: CGFloat = 22

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let bottomIsWhite = bottom == .white
        let whiteShare = score?.whiteShare ?? 0.5
        let share = CGFloat(bottomIsWhite ? whiteShare : 1 - whiteShare)
        // The number stands on the larger part, which is the leader's.
        let leftLeads = score?.leader.map { $0 == bottom } ?? true
        let numberOnWhite = leftLeads == bottomIsWhite

        GeometryReader { geo in
            ZStack(alignment: .leading) {
                color(bottomIsWhite ? .black : .white)
                color(bottomIsWhite ? .white : .black)
                    .frame(width: geo.size.width * share)
                Rectangle()
                    .fill(Color(hex: 0xC59B38, opacity: 0.8))
                    .frame(width: 1.5, height: geo.size.height)
                    .offset(x: geo.size.width / 2 - 0.75)
                if let score {
                    Text(score.text)
                        .font(.system(size: height < 22 ? 12 : 13, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(numberOnWhite ? Color(hex: 0x2B2720) : .white)
                        .padding(.horizontal, 9)
                        .frame(maxWidth: .infinity, alignment: leftLeads ? .leading : .trailing)
                }
            }
        }
        .frame(height: height)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Color(hex: 0xC59B38, opacity: 0.75), lineWidth: 1.5))
        .shadow(color: Color(hex: 0x6E5424, opacity: 0.2), radius: 4, y: 2)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: score)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Evaluation")
        .accessibilityValue(score?.spoken ?? "Working it out")
        .accessibilityIdentifier("reviewEvaluation")
    }

    private func color(_ side: PlayerColor) -> Color {
        side == .white ? Color(hex: 0xFFFDF8) : Color(hex: 0x3A3633)
    }
}

extension MoveRating {
    var symbol: String {
        switch self {
        case .best: "star.fill"
        case .excellent: "hand.thumbsup.fill"
        case .good: "checkmark"
        case .inaccuracy: "?!"
        case .mistake: "?"
        case .blunder: "??"
        case .onlyMove: "arrow.right"
        }
    }

    var isText: Bool { hasBetter }

    /// The list marks what stands out; ordinary moves stay plain.
    var showsInList: Bool { hasBetter || self == .best }

    var fill: Color {
        switch self {
        case .best: Color(hex: 0x3F7A4E)
        case .excellent: Color(hex: 0x59855F)
        case .good: Color(hex: 0x6E8A72)
        case .inaccuracy: Color(hex: 0xB9820F)
        case .mistake: Color(hex: 0xC2621B)
        case .blunder: Color(hex: 0xB3312A)
        case .onlyMove: Color(hex: 0x77736A)
        }
    }

    /// Dark enough for text on the ivory panel.
    var ink: Color {
        switch self {
        case .best, .excellent, .good: Color(hex: 0x35603F)
        case .inaccuracy: Color(hex: 0x805805)
        case .mistake: Color(hex: 0x96450C)
        case .blunder: Color(hex: 0x9C2820)
        case .onlyMove: Color(hex: 0x5B564B)
        }
    }
}

struct RatingBadge: View {
    let rating: MoveRating
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(rating.fill)
            if rating.isText {
                Text(rating.symbol).font(.system(size: size * 0.66, weight: .heavy))
            } else {
                Image(systemName: rating.symbol).font(.system(size: size * 0.52, weight: .heavy))
            }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A key of the review's control row. It fills its share of the row and shows a press at once: the
/// key goes dark the moment the finger is down and only lets go softly.
struct ReviewControlStyle: ButtonStyle {
    let height: CGFloat
    var isMain = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.hapticsOn) private var hapticsOn
    @Environment(\.sound) private var sound

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .foregroundStyle(isMain ? Color.white : Color(hex: 0x2B2720))
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(fill(pressed: pressed))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color(hex: 0xC59B38, opacity: isMain ? 0.9 : 0.5), lineWidth: isMain ? 1.5 : 1)
                    )
                    .shadow(color: Color(hex: 0x6E5424, opacity: pressed ? 0 : 0.16), radius: 3, y: 2)
            }
            .scaleEffect(pressed ? 0.93 : 1)
            .opacity(isEnabled ? 1 : 0.36)
            .animation(pressed ? nil : .easeOut(duration: 0.16), value: pressed)
            .padding(.horizontal, 3)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onChange(of: pressed) { _, down in
                if down { sound?.play(.tap, gain: 0.85) }
            }
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: pressed) { _, down in
                down && hapticsOn
            }
    }

    private func fill(pressed: Bool) -> AnyShapeStyle {
        if isMain { return AnyShapeStyle(pressed ? Gradients.sageButtonDeep : Gradients.sageButton) }
        return AnyShapeStyle(pressed ? Color(hex: 0xE3D6B4) : Color(hex: 0xFFFDF8))
    }
}
