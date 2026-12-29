import SwiftUI
import AppCore
import ChessCore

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

/// Dark notice above the match controls; dismisses itself after 2.2 s.
struct MatchToast: View {
    let text: String
    var onDismiss: () -> Void = {}

    var body: some View {
        Text(text)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Palette.ink.opacity(0.93)))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("matchToast")
            .task(id: text) {
                try? await Task.sleep(for: .seconds(2.2))
                guard !Task.isCancelled else { return }
                onDismiss()
            }
    }
}

// MARK: - Twin Step

/// Turns the two-Pawn mode on and off.
struct TwinStepPill: View {
    let controller: MatchController

    var body: some View {
        let active = controller.twinStep != nil
        CardPill(title: active ? "Cancel" : "Twin Step", systemImage: active ? "xmark" : "bolt.fill",
                 identifier: "twinStepPill", spoken: active ? "Cancel Twin Step" : "Twin Step, move two pawns",
                 quiet: active) {
            if active { controller.cancelTwinStep() } else { controller.beginTwinStep() }
        }
    }
}
