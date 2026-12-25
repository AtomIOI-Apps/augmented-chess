import SwiftUI
import AppCore
import ChessCore

/// Marks of the cards on squares and pieces. The 2D board shows these views; the 3D board uses
/// them as textures, so both always look alike.
enum CardMark: Hashable {
    case crack
    case swap(partner: Bool)
    case crown
    case shieldTurns(Int)
}

extension SquareView {
    /// The mark a piece carries: a crown for an Heir, or the turns until its shield is back.
    var cardBadge: CardMark? {
        if let turns = shieldTurnsLeft { return .shieldTurns(turns) }
        return isHeir ? .crown : nil
    }
}

struct CardMarkView: View {
    let mark: CardMark
    let side: CGFloat

    private static let teal = Color(red: 0.10, green: 0.48, blue: 0.50)

    var body: some View {
        switch mark {
        case .crack:
            ZStack {
                CrackShape().stroke(Color.white.opacity(0.55), style: line(0.075)).offset(y: side * 0.018)
                CrackShape().stroke(Color.black.opacity(0.72), style: line(0.040))
            }
            .frame(width: side, height: side)
        case .swap(let partner):
            let frame = RoundedRectangle(cornerRadius: side * 0.16, style: .continuous)
            ZStack(alignment: .topLeading) {
                if partner { frame.fill(Self.teal.opacity(0.24)) }
                frame.strokeBorder(Self.teal, style: StrokeStyle(
                    lineWidth: side * 0.07, dash: partner ? [] : [side * 0.17, side * 0.09]))
                if partner {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: side * 0.15, weight: .bold))
                        .foregroundStyle(Color.white)
                        .padding(side * 0.05)
                        .background(Circle().fill(Self.teal))
                }
            }
            .frame(width: side * 0.94, height: side * 0.94)
            .frame(width: side, height: side)
        case .crown:
            Image(systemName: "crown.fill")
                .font(.system(size: side * 0.60, weight: .bold))
                .foregroundStyle(Palette.goldLight)
                .frame(width: side, height: side)
                .background(Circle().fill(Palette.ink))
        case .shieldTurns(let turns):
            Image(systemName: "shield.fill")
                .font(.system(size: side * 0.80))
                .foregroundStyle(Palette.ink)
                // A pale edge, so that it also stands out from a black piece.
                .background(Image(systemName: "shield.fill").font(.system(size: side * 0.96)).foregroundStyle(Color.white))
                .overlay(
                    Text("\(turns)")
                        .font(.system(size: side * 0.54, weight: .bold).monospacedDigit())
                        .foregroundStyle(Color.white)
                )
                .frame(width: side, height: side)
        }
    }

    private func line(_ width: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: side * width, lineCap: .round, lineJoin: .round)
    }
}

/// Most of it lies in the corners and along the edges, where it shows around a standing piece.
struct CrackShape: Shape {
    private static let lines: [[(CGFloat, CGFloat)]] = [
        [(0.02, 0.30), (0.18, 0.36), (0.26, 0.28), (0.42, 0.44), (0.60, 0.40), (0.72, 0.56), (0.98, 0.62)],
        [(0.42, 0.44), (0.36, 0.62), (0.46, 0.76), (0.40, 0.98)],
        [(0.60, 0.40), (0.66, 0.22), (0.58, 0.02)],
        [(0.72, 0.56), (0.82, 0.74), (0.78, 0.97)],
        [(0.18, 0.36), (0.10, 0.55), (0.16, 0.72), (0.06, 0.84), (0.14, 0.98)],
        [(0.40, 0.98), (0.27, 0.90), (0.16, 0.72)],
        [(0.78, 0.97), (0.90, 0.86), (0.86, 0.73), (0.98, 0.62)],
        [(0.26, 0.28), (0.14, 0.16), (0.20, 0.02)],
        [(0.72, 0.56), (0.88, 0.38), (0.82, 0.18), (0.98, 0.08)],
    ]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for line in Self.lines {
            path.addLines(line.map { CGPoint(x: rect.minX + $0.0 * rect.width, y: rect.minY + $0.1 * rect.height) })
        }
        return path
    }
}

/// A small button in the look of the Twin Step pill.
struct CardPill: View {
    let title: String
    let systemImage: String
    let identifier: String
    var spoken: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage).font(.system(size: 10, weight: .bold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Capsule().fill(Palette.sage600))
            .fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(spoken ?? title)
    }
}
