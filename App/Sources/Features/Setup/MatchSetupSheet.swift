import SwiftUI
import AppCore
import ChessCore

/// Optional setup sheet off the Play hub's mode card. Edits the remembered setup for one mode;
/// its own Play button starts the match straight away.
struct MatchSetupSheet: View {
    let mode: GameMode
    let onPlay: (MatchSetup) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Text(mode == .duel ? "Friend Duel" : "Casual Game")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .overlay(alignment: .trailing) {
                    GlassIconButton(systemImage: "xmark", tint: Palette.ink2, size: 38) { dismiss() }
                        .padding(.trailing, 16)
                        .accessibilityLabel("Close")
                        .accessibilityIdentifier("closeSheet")
                }
                .padding(.top, 8)
            switch mode {
            case .duel: DuelSetupView(onStart: onPlay)
            default: CasualSetupView(onStart: onPlay)
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.parchment)
        .presentationCornerRadius(34)
    }
}

/// Small frosted chip: "Time Control: 5+3 Blitz • Checkmate wins".
struct InfoChip: View {
    let systemImage: String
    let text: String

    var body: some View {
        Label(text, systemImage: systemImage)
            .labelStyle(ButtonLabelStyle(iconColor: Palette.ink2))
            .font(.system(size: 14))
            .monospacedDigit()
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(Capsule().fill(Color(hex: 0xFCFAF6)))
            .overlay(Capsule().strokeBorder(Color.white, lineWidth: 1))
            .shadow(color: Palette.shadow.opacity(0.1), radius: 8, y: 4)
    }
}

/// Bottom-pinned primary action over a parchment fade.
struct PinnedAction<Label: View>: View {
    let action: () -> Void
    @ViewBuilder var label: Label

    var body: some View {
        Button(action: action) { label }
            .buttonStyle(.primary)
            .padding(.horizontal, 18)
            .padding(.top, 38)
            .padding(.bottom, 8)
            .background {
                LinearGradient(stops: [.init(color: Palette.parchmentDeep.opacity(0), location: 0),
                                       .init(color: Palette.parchmentDeep, location: 0.45),
                                       .init(color: Palette.parchmentDeep, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            }
    }
}
