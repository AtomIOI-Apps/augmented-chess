import SwiftUI
import AppCore

/// The Friend Duel card when online play is offered: the Same phone / Online switch.
struct DuelHubCard: View {
    let names: (white: String, black: String)
    let summary: String
    @Binding var place: DuelPlace
    let onChange: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            if place == .samePhone {
                Button(action: onChange) {
                    DuelCardRow(names: names, summary: summary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("modeCard")
            } else {
                HStack(spacing: 14) {
                    DuelMedal()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Friend Duel · Unrated").capsStyle()
                        Text("Play a friend")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text("Send a code. Always timed.")
                            .font(.footnote)
                            .foregroundStyle(Palette.ink2)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("onlineCard")
            }
            PillSegmented(options: DuelPlace.allCases, selection: $place) { $0.title }
                .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .cardSurface()
    }
}

/// A match is still running: the way back into it, or out of it.
struct RejoinCard: View {
    let friendName: String?
    let onRejoin: () -> Void
    let onLeave: () -> Void

    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Match in progress").capsStyle()
                Text(friendName.map { "vs \($0)" } ?? "Your online game")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Palette.ink)
                    .accessibilityIdentifier("rejoinTitle")
                Text(friendName == nil ? "Your game is still open." : "Your clock keeps running while you are away.")
                    .font(.footnote)
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Rejoin Match", action: onRejoin)
                .buttonStyle(.primary)
                .accessibilityIdentifier("rejoinMatch")
            Button("Leave match") { confirming = true }
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Palette.ink2)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityIdentifier("leaveMatch")
        }
        .padding(14)
        .cardSurface(.gold)
        .alert("Leave this match?", isPresented: $confirming) {
            Button("Leave and lose", role: .destructive, action: onLeave)
            Button("Keep playing", role: .cancel) {}
        } message: {
            Text(friendName == nil ? "If your friend has already joined, it counts as a loss."
                                   : "It counts as a loss.")
        }
    }
}
