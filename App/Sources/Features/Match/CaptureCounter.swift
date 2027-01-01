import SwiftUI
import AppCore
import ChessCore

/// How many points a player is ahead or behind. Over the flat board also what that player has taken, by
/// kind and number; beside the 3D board the pieces themselves stand on the table.
/// Nothing is there until there is something to count.
struct CaptureCounter: View {
    let controller: MatchController
    let color: PlayerColor
    let pieceTheme: PieceTheme
    let showsPieces: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isTop: Bool { color == controller.topColor }

    var body: some View {
        let count = controller.projection.captureCount(of: color)
        let spoken = count.spoken(controller.playerName(for: color))

        ZStack(alignment: isTop ? .leading : .trailing) {
            Color.clear
            if showsPieces ? !count.isEmpty : count.balance != 0 {
                ViewThatFits(in: .horizontal) {
                    row(count, icon: 19)
                    row(count, icon: 16)
                    row(count, icon: 13)
                    // Beside three cards on a short phone.
                    Text(count.signed ?? "=")
                        .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(count.balance > 0 ? Palette.sage700 : Palette.ink2)
                }
                .padding(.horizontal, 7)
                .frame(maxHeight: .infinity)
                .background(HUDGlass(radius: 12))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
                .accessibilityIdentifier(isTop ? "capturesTop" : "capturesBottom")
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        // The piece that takes is still on its way.
        .motion(Motion.settle.delay(0.25), reduceMotion: reduceMotion, value: count)
        .allowsHitTesting(false)
    }

    private func row(_ count: CaptureCount, icon: CGFloat) -> some View {
        let small = icon < 16
        return HStack(spacing: small ? 0 : 1) {
            ForEach(showsPieces ? count.groups : []) { group in
                HStack(spacing: small ? -1 : 0) {
                    ChessPiece2DView(kind: group.kind, color: color.opponent, pieceTheme: pieceTheme)
                        .frame(width: icon, height: icon)
                    if group.count > 1 {
                        Text("\(group.count)")
                            .font(.system(size: small ? 10.5 : 11.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Palette.ink2)
                    }
                }
            }
            if let signed = count.signed {
                Text(signed)
                    .font(.system(size: small ? 11.5 : 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(count.balance > 0 ? Palette.sage700 : Palette.ink2)
                    .padding(.leading, count.groups.isEmpty || !showsPieces ? 0 : small ? 2 : 4)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}
