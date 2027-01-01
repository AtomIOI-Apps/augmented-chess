// A phone's copy of the match. It changes only on what the referee sends, so both phones hold the
// referee's state and nothing is ever rolled back. When it cannot follow, it sets `needsResume`;
// the phone then sends `resume` and the next snapshot repairs it.

import ChessCore

public struct Replica: Sendable {
    public enum Failure: Error, Equatable {
        /// The rebuilt state is not the referee's.
        case fingerprintMismatch
    }

    private let engine: ChessEngine

    public private(set) var game: Int
    public private(set) var state: MatchState
    public private(set) var color: PlayerColor
    /// Two-element arrays are indexed by `PlayerColor.rawValue`.
    public private(set) var names: [String]
    /// `pictureID`s; nil where the server passed none on.
    public private(set) var pictures: [String?]
    public private(set) var started: Bool
    /// As of the last snapshot; zeroed for whoever the latest entry charged. The app counts on.
    public private(set) var thinkingMs: [Int]
    public private(set) var drawOffer: PlayerColor?
    public private(set) var rematchOffers: Set<PlayerColor>
    public private(set) var connected: [Bool]
    /// As of the message that brought it, like `thinkingMs`. nil: here, or no minute is running.
    public private(set) var awayMsLeft: [Int?]
    public private(set) var result: ManualResult?
    public private(set) var lastCounter: Int
    public private(set) var opponentLeft: Bool
    public private(set) var needsResume = false

    public var isOver: Bool { result != nil || state.isOver }

    public init(snapshot: Snapshot, engine: ChessEngine = ChessEngine()) throws {
        let rebuilt = try engine.replay(config: snapshot.config, log: snapshot.log)
        guard rebuilt.fingerprint == snapshot.fingerprint else { throw Failure.fingerprintMismatch }
        self.engine = engine
        game = snapshot.game
        state = rebuilt
        color = snapshot.color
        names = snapshot.names
        pictures = snapshot.pictures ?? [nil, nil]
        started = snapshot.started
        thinkingMs = snapshot.thinkingMs
        drawOffer = snapshot.drawOffer
        rematchOffers = Set(snapshot.rematchOffers)
        connected = snapshot.connected
        awayMsLeft = snapshot.awayMsLeft ?? [nil, nil]
        result = snapshot.result
        lastCounter = snapshot.lastCounter
        opponentLeft = snapshot.opponentLeft
    }

    /// The message that plays `action`. The counter moves on only when the referee sends the entry
    /// back, so asking twice is harmless.
    public func act(_ action: Action) -> ClientMessage {
        .act(game: game, counter: lastCounter + 1, action: action)
    }

    public mutating func receive(_ message: ServerMessage) {
        switch message {
        case .snapshot(let snapshot):
            do {
                self = try Replica(snapshot: snapshot, engine: engine)
            } catch {
                needsResume = true
            }
        case .entry(let number, let index, let entry, let clocks, let fingerprint):
            if number > game { needsResume = true }
            guard number == game, !needsResume else { return }
            apply(entry, index: index, clocks: clocks, fingerprint: fingerprint)
        case .started(let number) where number == game:
            started = true
            thinkingMs = [0, 0]
        case .ended(let number, let winner, let reason) where number == game:
            result = ManualResult(winner: winner, reason: reason)
            drawOffer = nil
        case .drawOffered(let number, let by) where number == game:
            drawOffer = by
        case .drawDeclined(let number) where number == game:
            drawOffer = nil
        case .rematchOffered(let number, let by) where number == game:
            rematchOffers.insert(by)
        case .presence(let who, let online, let left):
            connected[who.rawValue] = online
            awayMsLeft[who.rawValue] = online ? nil : left
        case .opponentLeft:
            opponentLeft = true
            connected[color.opponent.rawValue] = false
            rematchOffers = []
        case .seated, .refused, .started, .ended, .drawOffered, .drawDeclined, .rematchOffered:
            break
        }
    }

    private mutating func apply(_ entry: LogEntry, index: Int, clocks: [Int], fingerprint: UInt64) {
        // Already have it (it was part of a snapshot).
        if index >= 0, index < state.log.count { return }
        guard index == state.log.count else {
            needsResume = true
            return
        }
        var next = state
        let actor: PlayerColor
        var ownAction = false
        switch entry {
        case .action(let by, let action, let ms):
            actor = by
            ownAction = by == color
            do {
                try engine.apply(action, by: by, elapsedMs: ms, to: &next)
            } catch {
                needsResume = true
                return
            }
        case .timeout(let by):
            actor = by
            guard engine.timeout(by, state: &next) else {
                needsResume = true
                return
            }
        }
        guard next.fingerprint == fingerprint, next.players.map({ $0.clockMs ?? 0 }) == clocks else {
            needsResume = true
            return
        }
        if let draft = next.draft, draft.stage == state.draft?.stage {
            thinkingMs[actor.rawValue] = 0
        } else {
            thinkingMs = [0, 0]
        }
        state = next
        if ownAction { lastCounter += 1 }
        if state.isOver { drawOffer = nil }
    }
}
