// The words and small display rules of an online match. The screens only lay them out.

import Foundation
import ChessCore

public enum OnlineBanner: Hashable, Sendable {
    case friendReconnecting(String)
    case youReconnecting
    case drawOffered(String)
    case drawDeclined(String)

    public var title: String {
        switch self {
        case .friendReconnecting(let name): "\(name) is reconnecting…"
        case .youReconnecting: "Reconnecting…"
        case .drawOffered(let name): "\(name) offers a draw"
        case .drawDeclined(let name): "\(name) declined the draw"
        }
    }

    public var detail: String? {
        switch self {
        case .friendReconnecting: "Their clock keeps running."
        case .youReconnecting: "Your clock keeps running. You can move once you’re back."
        case .drawOffered: nil
        case .drawDeclined: "The game goes on."
        }
    }

    /// A short drop is not worth a banner.
    public var delayMs: Int {
        switch self {
        case .friendReconnecting, .youReconnecting: 1_000
        case .drawOffered, .drawDeclined: 0
        }
    }

    /// How long it stays; nil until its cause is gone.
    public var lifetimeMs: Int? {
        if case .drawDeclined = self { 4_000 } else { nil }
    }

    /// One banner at a time: a lost link matters more than a draw.
    public static func of(phase: OnlinePhase, connection: OnlineConnection?, friend: FriendPresence,
                          draw: OnlineDraw, friendName: String) -> OnlineBanner? {
        guard phase == .playing || phase == .loading else { return nil }
        if case .reconnecting = connection { return .youReconnecting }
        if friend == .away { return .friendReconnecting(friendName) }
        switch draw {
        case .offeredByFriend: return .drawOffered(friendName)
        case .declined: return .drawDeclined(friendName)
        case .none, .offeredByYou: return nil
        }
    }
}

/// What the result screen offers after an online game.
public struct OnlineRematchState: Hashable, Sendable {
    public var note: String?
    public var button: String
    public var enabled: Bool

    public static func of(_ rematch: OnlineRematch, friendName: String, connected: Bool) -> OnlineRematchState {
        switch rematch {
        case .none: OnlineRematchState(note: nil, button: "Rematch", enabled: connected)
        case .offeredByYou:
            OnlineRematchState(note: OnlineMatchCopy.waiting(for: friendName), button: "Rematch sent", enabled: false)
        case .offeredByFriend:
            OnlineRematchState(note: "\(friendName) wants a rematch", button: "Rematch", enabled: connected)
        case .friendLeft: OnlineRematchState(note: "\(friendName) left", button: "Rematch", enabled: false)
        }
    }
}

public enum OnlineMatchCopy {
    public static let starting = "Starting when both boards are ready"
    public static let pickLocked = "Your pick is locked"
    public static let pickLockedDetail = "The game goes on when you have both picked."
    public static let drawSent = "Draw offer sent"
    public static let drawTurnedDown = "You declined the draw"
    /// A move only shows as waiting when the answer takes longer than this.
    public static let sendingDelayMs = 500

    public static func waiting(for name: String) -> String { "Waiting for \(name)" }
    public static func leaveMessage(_ friend: String) -> String {
        "Leaving counts as a resignation. \(friend) wins the game."
    }
    public static func resignMessage(_ friend: String) -> String { "\(friend) wins the game." }
    public static func drawMessage(_ friend: String) -> String { "\(friend) can accept or decline." }

    public static func friendStatus(_ color: PlayerColor, theirTurn: Bool, away: Bool = false) -> String {
        if away { return "Reconnecting…" }
        return theirTurn ? "\(name(color)) · Their turn" : name(color)
    }

    public static func ownStatus(_ color: PlayerColor, yourTurn: Bool, offline: Bool, sending: Bool) -> String {
        if offline { return "Offline" }
        if sending { return "\(name(color)) · Sending move" }
        return yourTurn ? "Your Turn" : name(color)
    }

    public static func headline(_ result: MatchResult) -> String {
        switch result {
        case .win: "You won"
        case .loss: "You lost"
        case .draw: "Draw"
        }
    }

    public static func subtitle(_ reason: EndReason, timeControl: TimeControl) -> String {
        let why = switch reason {
        case .kingCaptured: "king captured"
        case .sixfoldCheck: "sixfold check"
        case .timeout: "on time"
        case .resignation: "by resignation"
        case .drawAgreed: "by agreement"
        case .stalemate: "stalemate"
        case .moveLimit: "move limit"
        case .checkmate: "checkmate"
        case .repetition: "repetition"
        case .fiftyMoves: "50-move rule"
        case .insufficientMaterial: "not enough pieces to mate"
        case .timeoutDraw: "time out, not enough pieces to mate"
        }
        return "\(why) · Friend Duel \(timeControl.label)"
    }

    private static func name(_ color: PlayerColor) -> String { color == .white ? "White" : "Black" }
}
