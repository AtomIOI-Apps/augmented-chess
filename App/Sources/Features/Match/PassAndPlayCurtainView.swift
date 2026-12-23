import SwiftUI
import AppCore
import ChessCore

/// Opaque hand-off screen shown between turns in Friend Duel (pass-and-play) so the
/// next player takes the phone before the board or any draft choices are revealed.
struct PassAndPlayCurtainView: View {
    let controller: MatchController
    let nextPlayer: PlayerColor

    @Environment(\.hapticsOn) private var hapticsOn
    @State private var revealPulse = 0

    init(controller: MatchController, nextPlayer: PlayerColor? = nil) {
        self.controller = controller
        self.nextPlayer = nextPlayer ?? controller.passAndPlayCurtainFor ?? controller.activeHumanColor
    }

    private var nextName: String { controller.playerName(for: nextPlayer) }

    private var lastMoveSummary: String? {
        let events = controller.lastStepEvents
        guard let last = events.last, last.mover != nextPlayer else { return nil }
        return Self.describe(events: events, actor: controller.playerName(for: last.mover))
    }

    var body: some View {
        ZStack {
            ParchmentBackground()

            VStack(spacing: 0) {
                Spacer()

                VStack(spacing: 14) {
                    CrownOrnament(width: 170, crown: 24)

                    Text("Pass to \(nextName)")
                        .font(Typo.title(32))
                        .foregroundStyle(Palette.titleInk)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)

                    sidePill

                    if let summary = lastMoveSummary {
                        Text(summary)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Palette.ink2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .cardSurface(.ivory, radius: 14)
                            .padding(.top, 6)
                    } else {
                        Text("Hand the device over before revealing the board.")
                            .font(.subheadline)
                            .foregroundStyle(Palette.ink2)
                            .multilineTextAlignment(.center)
                            .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 28)

                Spacer()

                Button {
                    revealPulse += 1
                    controller.revealCurtain()
                } label: {
                    Label("Tap to Reveal", systemImage: "eye")
                        .labelStyle(ButtonLabelStyle())
                }
                .buttonStyle(.primary)
                .padding(.horizontal, 24)
                .padding(.bottom, 28)
                .sensoryFeedback(.impact(flexibility: .soft), trigger: revealPulse) { _, _ in hapticsOn }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .accessibilityIdentifier("curtain")
    }

    private var sidePill: some View {
        let isWhite = nextPlayer == .white
        return HStack(spacing: 7) {
            Circle()
                .fill(isWhite ? Color.white : Color(hex: 0x2F2B24))
                .frame(width: 11, height: 11)
                .overlay(Circle().strokeBorder(Palette.hairline, lineWidth: 1))
            Text(isWhite ? "Playing White" : "Playing Black")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.ink2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color(hex: 0xFCFAF6)))
        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 0.9))
    }

    /// Formats the previous player's step events into plain English (e.g. "Black moved the Knight to f6").
    static func describe(events: [StepEvent], actor: String) -> String? {
        guard !events.isEmpty else { return nil }
        return events.map { event in
            let piece = pieceName(event.pieceKind)
            let dest = event.landedOn.name
            switch event.move.flag {
            case .castleKingside:
                return "\(actor) castled kingside"
            case .castleQueenside:
                return "\(actor) castled queenside"
            case .quickCastle:
                return "\(actor) castled"
            case .normal, .doublePush, .enPassant:
                if let promo = event.move.promotion {
                    let promoName = pieceName(promo)
                    if let captured = event.captured {
                        return "\(actor) captured the \(pieceName(captured.kind)) on \(dest) and promoted to \(promoName)"
                    }
                    return "\(actor) promoted a Pawn to \(promoName) on \(dest)"
                }
                if event.shieldAbsorbed {
                    return "\(actor) struck a shielded piece on \(event.move.to.name) with the \(piece)"
                }
                if let captured = event.captured {
                    return "\(actor) moved the \(piece) to \(dest), capturing the \(pieceName(captured.kind))"
                }
                return "\(actor) moved the \(piece) to \(dest)"
            }
        }.joined(separator: " · ")
    }

    private static func pieceName(_ kind: PieceKind) -> String {
        switch kind {
        case .pawn: "Pawn"
        case .knight: "Knight"
        case .bishop: "Bishop"
        case .rook: "Rook"
        case .queen: "Queen"
        case .king: "King"
        }
    }
}
