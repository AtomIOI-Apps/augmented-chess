import SwiftUI
import AppCore
import ChessCore

/// Both players with their clocks, and between them whose turn it is.
struct MatchTopBar: View {
    let controller: MatchController
    let session: OnlineSession?
    /// Says the turns until the next draft here, where no row under the bar does.
    let countsToDraft: Bool

    var body: some View {
        HStack(spacing: 6) {
            MatchBarPlayer(controller: controller, color: controller.topColor, trailing: false)
            TurnStatusView(controller: controller, session: session, countsToDraft: countsToDraft)
                .frame(maxWidth: countsToDraft ? 108 : 100)
            MatchBarPlayer(controller: controller, color: controller.bottomColor, trailing: true)
        }
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity)
        .background(HUDGlass(radius: 27))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hudTop")
    }
}

/// Reads the running clock on its own. It changes ten times a second; read in `MatchView`, every
/// change rebuilt the whole screen, the open match menu included.
private struct MatchBarPlayer: View {
    let controller: MatchController
    let color: PlayerColor
    let trailing: Bool

    var body: some View {
        let ms = controller.liveClockMs(for: color)
        let running = ms != nil && controller.hud(for: color).clockRunning
        let name = controller.playerName(for: color)

        HStack(spacing: 6) {
            if !trailing { MatchAvatar(controller: controller, color: color) }
            VStack(alignment: trailing ? .trailing : .leading, spacing: 2) {
                Text(name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if let ms { ClockChip(ms: ms, running: running) }
            }
            .frame(maxWidth: .infinity, alignment: trailing ? .trailing : .leading)
            if trailing { MatchAvatar(controller: controller, color: color) }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(name, color, ms))
        .accessibilityAddTraits(running ? .updatesFrequently : [])
        .accessibilityIdentifier(trailing ? "playerBottom" : "playerTop")
        .accessibilityShowsLargeContentViewer {
            Text(ms.map { "\(name) \(Format.clock(milliseconds: $0))" } ?? name)
        }
    }

    private static func spoken(_ name: String, _ color: PlayerColor, _ ms: Int?) -> String {
        let time = ms.map {
            Duration.seconds(($0 + 999) / 1000)
                .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
        }
        return [name, color == .white ? "White" : "Black", time].compactMap { $0 }.joined(separator: ", ")
    }
}

/// A player's portrait, 38 across with its ring. There is no room for a level.
private struct MatchAvatar: View {
    let controller: MatchController
    let color: PlayerColor

    @Environment(AppStore.self) private var store

    private var isOwner: Bool {
        color == (controller.isPassAndPlay ? (controller.setup.playedWhite ? .white : .black) : controller.setup.humanColor)
    }

    var body: some View {
        if isOwner {
            Avatar(profile: store.profile, size: 33, ring: 2.5)
        } else if !controller.isPassAndPlay, let bot = controller.setup.opponent {
            Avatar(bot: bot, size: 33, ring: 2.5)
        } else {
            Avatar(person: controller.playerName(for: color), picture: controller.setup.opponentPicture,
                   hue: controller.isPassAndPlay ? 0.56 : 0.12, size: 33, ring: 2.5)
        }
    }
}

/// Whose turn it is, or what keeps the match waiting, over the number of the turn.
private struct TurnStatusView: View {
    let controller: MatchController
    let session: OnlineSession?
    let countsToDraft: Bool

    /// A sent move shows only when the answer is slow.
    @State private var sending = false

    private var isOffline: Bool {
        if case .reconnecting = session?.connection { true } else { false }
    }

    var body: some View {
        let isAway = !controller.isFinished && session?.friend == .away
        TimelineView(.periodic(from: .now, by: isAway ? 0.25 : 60)) { _ in
            lines(TurnStatus.of(
                turn: turn, mover: controller.statusMover, finished: controller.isFinished, offline: isOffline,
                friendAway: isAway,
                secondsLeft: session?.friendBackBy.map { OnlineMatchCopy.secondsLeft(until: $0, now: Date()) },
                sending: sending, drafting: controller.state.draft != nil))
        }
        .task(id: controller.awaitingReferee) {
            sending = false
            guard controller.awaitingReferee else { return }
            try? await Task.sleep(for: .milliseconds(OnlineMatchCopy.sendingDelayMs))
            if !Task.isCancelled { sending = true }
        }
    }

    private var turn: Int { controller.projection.fullTurnsCompleted + 1 }

    @ViewBuilder
    private func lines(_ status: TurnStatus) -> some View {
        let label = TurnStatus.turnLabel(turn, nextDraft: controller.nextDraftFullTurn)
        let first = Text(status.line1)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(status.isYourTurn ? Palette.sage700 : Palette.ink2)
        let countdown = countsToDraft && !status.isFriendAway ? controller.turnsUntilDraft.map(AugmentCountdown.inBar) : nil
        let second = Text([status.line2, countdown].compactMap { $0 }.joined(separator: " · "))
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(Palette.ink2)

        Group {
            if status.isFriendAway {
                VStack(spacing: 1) { first; second }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(status.spoken)
                    .accessibilityIdentifier("friendStatus")
            } else {
                VStack(spacing: 1) {
                    first
                        .accessibilityLabel(status.spoken)
                        .accessibilityIdentifier("turnStatus")
                    second
                        .accessibilityLabel(label)
                        .accessibilityIdentifier("turnPill")
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity)
        .accessibilityShowsLargeContentViewer { Text("\(status.line1) \(status.line2)") }
    }
}
