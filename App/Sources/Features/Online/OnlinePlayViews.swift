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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .cardSurface()
    }
}

/// The local match that waits, or the note that it cannot go on.
struct SavedMatchCard: View {
    let status: SavedMatchStore.Status
    let onContinue: () -> Void
    let onDrop: () -> Void

    var body: some View {
        switch status {
        case .none:
            EmptyView()
        case .waiting(let match):
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Match in progress").capsStyle()
                    title(match.title)
                    note(match.turn)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("continueMatchCard")
                Button("Continue", action: onContinue)
                    .buttonStyle(.primary)
                    .accessibilityIdentifier("continueMatch")
            }
            .padding(14)
            .cardSurface(.gold)
        case .unreadable(let name):
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    title(name.map { "Match vs \($0)" } ?? "Match in progress")
                    note("This match can't be continued. The app was updated and its cards have changed. "
                        + "Your history and rating are safe.")
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("savedMatchUnreadable")
                Button("OK", action: onDrop)
                    .buttonStyle(.secondary)
                    .accessibilityIdentifier("savedMatchDrop")
            }
            .padding(14)
            .cardSurface(.gold)
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(Palette.ink)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Palette.ink2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A match is still running: the way back into it, or out of it.
struct RejoinCard: View {
    let seat: SavedSeat
    /// The card can be seen and nothing covers it.
    let isOnTop: Bool
    let onRejoin: () -> Void
    let onLeave: () -> Void
    /// The minute is over: the referee has the result.
    let onMinuteOver: () -> Void

    @State private var confirming = false

    private var friendName: String? { seat.friendName }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Match in progress").capsStyle()
                Text(friendName.map { "vs \($0)" } ?? "Your online game")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Palette.ink)
                    .accessibilityIdentifier("rejoinTitle")
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    Text(OnlineMatchCopy.rejoinNote(
                        hasFriend: friendName != nil,
                        secondsLeft: seat.backBy.map { OnlineMatchCopy.secondsLeft(until: $0, now: Date()) }))
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("rejoinNote")
                }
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
        .task(id: isOnTop && !confirming ? seat.resultDue : nil) {
            guard isOnTop, !confirming, let due = seat.resultDue else { return }
            try? await Task.sleep(for: .seconds(max(0, due.timeIntervalSinceNow)))
            if !Task.isCancelled { onMinuteOver() }
        }
        .alert("Leave this match?", isPresented: $confirming) {
            Button("Leave and lose", role: .destructive, action: onLeave)
            Button("Keep playing", role: .cancel) {}
        } message: {
            Text(friendName == nil ? "If your friend has already joined, it counts as a loss."
                                   : "It counts as a loss.")
        }
    }
}
