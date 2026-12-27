// What the screens in front of an online match need: wording, the code field, and the session
// the app is built with.

import Foundation
import MatchLink

/// The longest name the referee keeps.
public let onlineNameLimit = maxNameLength

extension OnlineCode {
    /// The letters and digits in what was typed or pasted, however it was spaced or cased.
    public static func typed(_ raw: String) -> String {
        normalized(raw).filter { $0.isLetter || $0.isNumber }
    }

    /// What the code field shows once it is sent. While typing it is left alone.
    public static func entry(_ raw: String) -> String { display(String(typed(raw).prefix(8))) }

    /// Exactly 8: a ninth character is shown to the player, not cut off.
    public static func isComplete(_ raw: String) -> Bool { typed(raw).count == 8 }

    /// Letter by letter, with a pause in the middle, for VoiceOver.
    public static func spoken(_ code: String) -> String {
        let letters = normalized(code).map(String.init)
        guard letters.count == 8 else { return letters.joined(separator: " ") }
        return letters[0..<4].joined(separator: " ") + ", " + letters[4...].joined(separator: " ")
    }

    public static func shareText(_ code: String) -> String { "Join my chess game: \(display(code))" }
}

/// Every reason an online game can stop, in words.
public struct OnlineFailureCopy: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        /// The code is wrong or spent: shown under the code field.
        case editCode
        case tryAgain
        case back
        case update
    }

    public let title: String
    public let message: String
    public let action: Action

    /// `whileWaiting`: the game was still waiting for a friend.
    public static func of(_ failure: OnlineFailure, whileWaiting: Bool = false) -> OnlineFailureCopy {
        let spent = "That code has expired or was already used. Ask your friend for a new one."
        return switch failure {
        case .wrongCode:
            .init(title: "No such game", message: "No game has that code. Check it and try again.", action: .editCode)
        case .codeUsed, .codeExpired:
            .init(title: "Code no longer works", message: spent, action: .editCode)
        case .updateNeeded:
            .init(title: "Update the app",
                  message: "Online play needs the latest version. Both players have to be up to date.",
                  action: .update)
        case .busy:
            .init(title: "Server busy", message: "The game server is busy. Try again in a few minutes.",
                  action: .tryAgain)
        case .serverUnreachable:
            .init(title: "Can\u{2019}t reach the server",
                  message: "Check your connection and try again. Same phone still works offline.",
                  action: .tryAgain)
        case .matchGone where whileWaiting:
            .init(title: "That game has expired",
                  message: "A code lasts 1 hour. Create a new game and send the new code.", action: .back)
        case .matchGone:
            .init(title: "That game is gone", message: "It has ended or was closed. You can start a new one.",
                  action: .back)
        case .outOfSync:
            .init(title: "Match out of step", message: "This match got out of step and can\u{2019}t continue.",
                  action: .back)
        }
    }
}

/// The app's one online session, or none when online play is not offered.
@MainActor
public struct OnlineService {
    public let session: OnlineSession
    /// The stand-in referee of a UI test.
    let referee: LocalReferee?

    /// The code of the game that is already open with `-uiTestOnlineJoin`.
    static let uiTestJoinCode = "X2WM2B2C"
    static let uiTestDelayMs = 500
    static let uiTestJoinDelayMs = 10_000
    static let uiTestReadyDelayMs = 3_000

    /// With `-uiTestOnlineMatch`: you play White, the friend joins at once, drafts after you and
    /// answers your moves after a pause. `-uiTestOnlineFriend-<event>` arguments queue what it does instead.
    private static func scriptMatch(_ referee: LocalReferee, arguments: [String]) {
        referee.friendJoinDelayMs = 1_000
        referee.friendDraftDelayMs = 6_000
        // Long enough for a test to see that it is the friend's turn.
        referee.friendMoveDelayMs = 4_000
        let events: [String: LocalFriendEvent] = [
            "move": .move, "offerDraw": .offerDraw, "resign": .resign, "leave": .leave, "offerRematch": .offerRematch,
            "goAway": .goAway, "dropYou": .dropYou,
        ]
        referee.friendEvents = arguments.compactMap { argument in
            guard argument.hasPrefix("-uiTestOnlineFriend-") else { return nil }
            return events[String(argument.dropFirst("-uiTestOnlineFriend-".count))]
        }
    }

    /// The match of an app that was closed: `seats` holds its seat, `referee` its room.
    private static func playBeforeLaunch(_ referee: LocalReferee, seats: SavedSeatStore, settings: GameSettings) {
        let before = OnlineSession(settings: settings, seats: seats, wait: { _, _ in }, link: { referee.makeLink() })
        before.create(name: "Player", timeControl: .rapid10)
        referee.run()
        referee.friendJoins()
        referee.run()
        before.boardReady()
        referee.friendStep()
        referee.run()
        before.enteredBackground()
        referee.run()
    }

    /// `-uiTestOnline` turns online play on against an in-app referee, never the real server:
    /// add `-uiTestOnlineJoin` for a friend's open game, `-uiTestOnlineRejoin` for a saved seat,
    /// `-uiTestOnlineOffline`, `-uiTestOnlineOutdated` or `-uiTestOnlineUsed` for those failures.
    /// `-uiTestOnlineClosed` starts with a running match that the app was closed in, and
    /// `-uiTestOnlineClosedLate` with one it was closed in for a minute. `-uiTestOnlineClock` lets the
    /// referee's time pass; the minute itself is always the real one.
    /// Otherwise it needs the feature switch and a valid address.
    public static func make(enabled: Bool, arguments: [String], address: String?,
                            settings: GameSettings) -> OnlineService? {
        if arguments.contains("-uiTestOnline") {
            let scripted = arguments.contains("-uiTestOnlineMatch")
            let referee = LocalReferee(hostPlaysWhite: scripted ? true : nil,
                                       friend: LocalFriend(name: "Alex", playsRandomly: true))
            let seats = SavedSeatStore(fileURL: nil)
            let late = arguments.contains("-uiTestOnlineClosedLate")
            if late || arguments.contains("-uiTestOnlineClosed") {
                playBeforeLaunch(referee, seats: seats, settings: settings)
                if late { referee.advance(ms: Room.awayGraceMs) }
            }
            if arguments.contains("-uiTestOnlineClock") { referee.runClock() }
            referee.autoDelayMs = uiTestDelayMs
            referee.friendJoinDelayMs = uiTestJoinDelayMs
            referee.friendReadyDelayMs = uiTestReadyDelayMs
            if scripted { scriptMatch(referee, arguments: arguments) }
            if arguments.contains("-uiTestOnlineJoin") { _ = referee.friendCreates(.blitz3) }
            referee.isUnreachable = arguments.contains("-uiTestOnlineOffline")
            if arguments.contains("-uiTestOnlineOutdated") { referee.refuseNext = .wrongVersion }
            if arguments.contains("-uiTestOnlineUsed") { referee.refuseNext = .codeUsed }
            if arguments.contains("-uiTestOnlineRejoin") {
                seats.save(SavedSeat(roomID: "ui-test", token: "ui-test", friendName: "Alex"))
            }
            return OnlineService(session: OnlineSession(settings: settings, seats: seats,
                                                        link: { referee.makeLink() }),
                                 referee: referee)
        }
        guard enabled, let address = RefereeAddress(address) else { return nil }
        return OnlineService(session: OnlineSession(settings: settings, seats: .live(),
                                                    link: { WebSocketLink(url: address.url) }),
                             referee: nil)
    }
}
