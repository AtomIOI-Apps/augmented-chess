// A player that picks random legal actions through `Replica`, drafts included, drops its
// connection when told to, and rejoins.

import ChessCore
import Foundation
import MatchLink

public struct RobotOptions: Sendable {
    public enum Entry: Sendable {
        case create(ClockConfig)
        case join(code: String)
    }

    public var url: String
    public var entry: Entry
    public var name = "Robot"
    /// Thinking time before each action.
    public var delayMs = 100
    /// Chance, per action, of losing the connection around it.
    public var dropChance = 0.0
    public var seed: UInt64 = 1
    /// Matches to play in the room; it offers a rematch until it has played this many.
    public var games = 1
    /// Also accept rematches the other side offers beyond `games`.
    public var acceptRematch = false
    /// Gives up after this long without reaching the server.
    public var patience = Duration.seconds(60)

    public init(url: String, entry: Entry) {
        self.url = url
        self.entry = entry
    }
}

public struct RobotReport: Sendable {
    /// Matches seen through to their end.
    public var games = 0
    public var mismatches = 0
    public var drops = 0
    public var reconnects = 0
    public var refusals = 0
    /// Why the robot gave up, if it did.
    public var failure: String?
    /// The final state's fingerprint of each finished match.
    public var finals: [Int: UInt64] = [:]
    public var wanted = 1

    public var succeeded: Bool { failure == nil && games >= wanted && mismatches == 0 }
}

/// SplitMix64, so a run can be repeated.
private struct Dice: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func chance(_ p: Double) -> Bool { Double.random(in: 0..<1, using: &self) < p }
}

public struct Robot: Sendable {
    private let options: RobotOptions
    private let onCode: @Sendable (String) -> Void
    private let engine = ChessEngine()
    private var dice: Dice
    private var report = RobotReport()
    private var link: ClientLink
    private var replica: Replica?
    private var seat: (roomID: String, token: String)?
    /// An action sent but not yet seen in the log.
    private var pending: ClientMessage?
    private var pendingCounter = 0
    private var resend = false
    /// False between a new connection and its snapshot.
    private var synced = false
    private var readyFor = 0
    private var rematchSentFor = 0
    private var actAt: ContinuousClock.Instant?
    private var lastHeard = ContinuousClock.now
    private var done = false

    public init(options: RobotOptions, onCode: @escaping @Sendable (String) -> Void = { _ in }) {
        self.options = options
        self.onCode = onCode
        dice = Dice(state: options.seed)
        report.wanted = options.games
        link = ClientLink(url: options.url)
    }

    public func run() async -> RobotReport {
        var robot = self
        return await robot.play()
    }

    private mutating func play() async -> RobotReport {
        sendEntry()
        while !done && report.failure == nil && !Task.isCancelled {
            step()
            if done { break }
            var wait = Duration.seconds(30)
            if let actAt { wait = max(.zero, actAt - .now) }
            switch await link.next(timeout: wait) {
            case .message(let message):
                lastHeard = .now
                receive(message)
            case .closed:
                if ContinuousClock.now - lastHeard > options.patience {
                    report.failure = "the server cannot be reached"
                    break
                }
                try? await Task.sleep(for: .milliseconds(200))
                reconnect()
            case .timeout:
                if let due = actAt, due <= .now {
                    actAt = nil
                    await act()
                } else if options.acceptRematch, report.games >= options.games, replica?.isOver == true {
                    done = true
                }
            }
        }
        link.cut()
        if Task.isCancelled, !done { report.failure = "cancelled" }
        return report
    }

    private func sendEntry() {
        if let seat {
            link.send(.resume(versions: .current, roomID: seat.roomID, token: seat.token))
            return
        }
        switch options.entry {
        case .create(let clock): link.send(.create(versions: .current, name: options.name, clock: clock))
        case .join(let code): link.send(.join(versions: .current, code: code, name: options.name))
        }
    }

    private mutating func reconnect() {
        link.cut()
        link = ClientLink(url: options.url)
        report.reconnects += 1
        synced = false
        readyFor = 0
        rematchSentFor = 0
        actAt = nil
        resend = pending != nil
        sendEntry()
    }

    private mutating func drop() {
        report.drops += 1
        reconnect()
    }

    /// Sends whatever the current state calls for.
    private mutating func step() {
        guard synced, let replica else { return }
        if replica.isOver {
            actAt = nil
            pending = nil
            if report.finals[replica.game] == nil {
                report.finals[replica.game] = replica.state.fingerprint
                report.games += 1
            }
            let offered = replica.rematchOffers.contains(replica.color.opponent)
            let want = replica.game < options.games || (options.acceptRematch && offered)
            if want, rematchSentFor != replica.game, !replica.rematchOffers.contains(replica.color) {
                rematchSentFor = replica.game
                link.send(.offerRematch(game: replica.game))
            }
            if replica.opponentLeft || (!options.acceptRematch && report.games >= options.games) { done = true }
        } else if !replica.started {
            if readyFor != replica.game {
                readyFor = replica.game
                link.send(.ready(game: replica.game))
            }
        } else if actAt == nil, pending == nil, engine.actors(replica.state).contains(replica.color) {
            actAt = .now + .milliseconds(options.delayMs)
        }
    }

    private mutating func act() async {
        guard synced, let replica, replica.started, !replica.isOver, pending == nil,
            let action = engine.legalActions(replica.state, for: replica.color).randomElement(using: &dice)
        else { return }
        let message = replica.act(action)
        let dropping = dice.chance(options.dropChance)
        // Before sending, the action is lost; after, it may or may not have arrived.
        if dropping, dice.chance(0.3) {
            drop()
            return
        }
        pending = message
        pendingCounter = replica.lastCounter + 1
        link.send(message)
        if dropping {
            try? await Task.sleep(for: .milliseconds(Int.random(in: 0...20, using: &dice)))
            drop()
        }
    }

    private mutating func receive(_ message: ServerMessage) {
        switch message {
        case .seated(let roomID, let token, let code, _):
            if seat == nil, case .create = options.entry { onCode(code) }
            seat = (roomID, token)

        case .snapshot(let snapshot):
            let sameGame = replica?.game == snapshot.game
            if replica == nil {
                do { replica = try Replica(snapshot: snapshot) } catch { report.mismatches += 1 }
            } else {
                replica?.receive(message)
                if replica?.needsResume == true { report.mismatches += 1 }
            }
            synced = replica != nil && replica?.needsResume == false
            actAt = nil
            if !sameGame {
                pending = nil
                resend = false
            } else if resend, let pending {
                // The same message again: the referee plays it at most once.
                resend = false
                link.send(pending)
                if snapshot.lastCounter >= pendingCounter { self.pending = nil }
            }
            if report.mismatches > 3 { report.failure = "the state cannot be rebuilt" }

        case .refused(let reason):
            report.refusals += 1
            switch reason {
            case .tryLater:
                lastHeard = .now
                report.refusals -= 1
                if seat == nil { report.failure = "refused: \(reason.rawValue)" }
            case .notYourTurn, .wrongPhase, .illegalAction, .badCounter, .gameOver, .wrongGame, .notStarted,
                .notOver:
                pending = nil
            case .opponentLeft:
                done = true
            default:
                report.failure = "refused: \(reason.rawValue)"
            }

        default:
            guard var next = replica else { return }
            let counter = next.lastCounter
            let wasLost = next.needsResume
            next.receive(message)
            replica = next
            if next.lastCounter != counter { pending = nil }
            if next.needsResume, !wasLost {
                report.mismatches += 1
                synced = false
                sendEntry()
            }
            // Also lose the connection while the other side is moving.
            if case .entry = message, synced, !next.isOver, dice.chance(options.dropChance / 3) { drop() }
        }
    }
}
