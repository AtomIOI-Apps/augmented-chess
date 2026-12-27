// What an online match adds to the match screen.

import SwiftUI
import UIKit
import AppCore
import ChessCore

/// The seam between the match screen and the online session.
@MainActor
struct OnlineMatch {
    let session: OnlineSession
    let entry: OnlineEntry
    let controller: MatchController?

    /// A rejoined match goes straight to the board.
    var skipsCardFloor: Bool { entry == .rejoin }

    /// Reports the board once it is in (or given up on). True when the match has started.
    func started(boardIn: Bool, reported: inout Bool) -> Bool {
        if boardIn, !reported {
            reported = true
            session.boardReady()
        }
        return reported && session.phase != .loading
    }

    /// Leaving on purpose: a running match keeps the seat for a minute, and what finished is recorded.
    func leave(into store: AppStore) {
        controller?.recordIfFinished(into: store)
        session.leave()?.recordIfFinished(into: store)
    }
}

/// Who plays whom. It covers the board until the match has started for both.
struct OnlineJoinedCard: View {
    let setup: MatchSetup
    let entry: OnlineEntry
    let finished: Bool

    var body: some View {
        let white = setup.humanColor == .white
        let friend = setup.opponentName
        let how = entry == .create ? "\(friend) joined" : entry == .join ? "You joined" : "Rejoined"
        VStack(spacing: 12) {
            Text("\(how) · Friend Duel · \(setup.timeControl.label)")
                .capsStyle()
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("friendJoined")
            player(friend, white: !white, hue: 0.08)
            Text("VS").font(Typo.section).foregroundStyle(Palette.goldDeep)
            player("\(setup.playerName) (you)", white: white, hue: 0.33)
            Text(finished ? "This match has ended." : OnlineMatchCopy.starting)
                .font(.footnote)
                .foregroundStyle(Palette.ink2)
        }
        .frame(maxWidth: .infinity)
        .padding(22)
        .cardSurface()
        .padding(.horizontal, 18)
    }

    private func player(_ name: String, white: Bool, hue: Double) -> some View {
        VStack(spacing: 4) {
            Avatar(content: .monogram(String(name.prefix(1)).uppercased(), hue: hue), size: 76)
            Text(name)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(white ? "White" : "Black").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink2)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Connection and draw banners over the controls, never over the board. Also keeps the phone awake.
struct OnlineBannerLayer: View {
    let session: OnlineSession
    let friendName: String
    /// The draft has its button at the bottom.
    let atTop: Bool
    let onToast: (String) -> Void

    @State private var shown: OnlineBanner?

    private var banner: OnlineBanner? {
        OnlineBanner.of(phase: session.phase, connection: session.connection, friend: session.friend,
                        draw: session.draw, friendName: friendName)
    }

    var body: some View {
        VStack {
            if !atTop { Spacer() }
            if let shown, shown == banner { card(shown) }
            if atTop { Spacer() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .task(id: banner) { await show(banner) }
        .onChange(of: session.draw) { _, draw in
            if draw == .offeredByYou { onToast(OnlineMatchCopy.drawSent) }
        }
        .onChange(of: session.phase) { _, _ in UIApplication.shared.isIdleTimerDisabled = true }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func show(_ next: OnlineBanner?) async {
        guard let next else {
            shown = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(next.delayMs))
        if Task.isCancelled { return }
        shown = next
        AccessibilityNotification.Announcement([next.title, next.detail].compactMap { $0 }.joined(separator: ". "))
            .post()
        guard let lifetime = next.lifetimeMs else { return }
        try? await Task.sleep(for: .milliseconds(lifetime))
        if !Task.isCancelled { shown = nil }
    }

    private func card(_ banner: OnlineBanner) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Palette.ink)
                if let detail = banner.detail {
                    Text(detail).font(.system(size: 12.5)).foregroundStyle(Palette.ink2)
                }
            }
            .minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity, alignment: .leading)
            if case .drawOffered = banner {
                Button("Decline") {
                    session.answerDraw(false)
                    onToast(OnlineMatchCopy.drawTurnedDown)
                }
                .buttonStyle(.secondary)
                .frame(width: 100)
                .accessibilityIdentifier("declineDraw")
                Button("Accept") { session.answerDraw(true) }
                    .buttonStyle(.primary)
                    .frame(width: 100)
                    .accessibilityIdentifier("acceptDraw")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 60)
        .cardSurface(radius: 20)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onlineBanner")
    }
}

/// The line under the friend's name; while they are away, with the time they have to come back.
struct OnlineFriendStatus: View {
    let session: OnlineSession
    let controller: MatchController
    let color: PlayerColor

    var body: some View {
        let theirTurn = !controller.isFinished && controller.state.draft == nil && controller.state.sideToMove == color
        let away = !controller.isFinished && session.friend == .away
        TimelineView(.periodic(from: .now, by: away ? 0.25 : 60)) { _ in
            Text(OnlineMatchCopy.friendStatus(
                color, theirTurn: theirTurn, away: away,
                secondsLeft: session.friendBackBy.map { OnlineMatchCopy.secondsLeft(until: $0, now: Date()) }))
                .monospacedDigit()
                .lineLimit(1)
                .accessibilityIdentifier("friendStatus")
        }
    }
}

/// The line under your own name; a sent move shows only when the answer is slow.
struct OnlineOwnStatus: View {
    let session: OnlineSession
    let controller: MatchController

    @State private var sending = false

    private var offline: Bool {
        if case .reconnecting = session.connection { true } else { false }
    }

    var body: some View {
        let color = controller.setup.humanColor
        let yourTurn = !controller.isFinished && controller.state.draft == nil && controller.state.sideToMove == color
        Text(OnlineMatchCopy.ownStatus(color, yourTurn: yourTurn, offline: offline, sending: sending))
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(yourTurn && !offline ? Palette.sage700 : Palette.ink3)
            .lineLimit(1)
            .accessibilityIdentifier("ownStatus")
            .task(id: controller.awaitingReferee) {
                sending = false
                guard controller.awaitingReferee else { return }
                try? await Task.sleep(for: .milliseconds(OnlineMatchCopy.sendingDelayMs))
                if !Task.isCancelled { sending = true }
            }
    }
}

/// Your pick is in; the friend is still choosing. Never what.
struct OnlineDraftWait: View {
    let controller: MatchController

    var body: some View {
        let seconds = controller.friendDraftRemainingMs.map { Int((Double($0) / 1000).rounded(.up)) }
        VStack(spacing: 4) {
            Text(OnlineMatchCopy.pickLocked)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Palette.ink)
            Text(OnlineMatchCopy.waiting(for: controller.setup.opponentName) + (seconds.map { " · \($0)s" } ?? ""))
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Palette.ink2)
            Text(OnlineMatchCopy.pickLockedDetail)
                .font(.footnote)
                .foregroundStyle(Palette.ink2)
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("draftWaiting")
    }
}
