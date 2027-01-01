// A match against a friend online. The referee owns the match: this phone sends an action and the
// board changes only when the referee sends it back.

import Foundation
import ChessCore
import MatchLink

/// What a remote match sends out. `OnlineSession` supplies it.
public struct RemoteOutput {
    public var play: @MainActor (Action) -> Void
    public var resign: @MainActor () -> Void
    public var offerDraw: @MainActor () -> Void

    public init(play: @escaping @MainActor (Action) -> Void, resign: @escaping @MainActor () -> Void,
                offerDraw: @escaping @MainActor () -> Void) {
        self.play = play
        self.resign = resign
        self.offerDraw = offerDraw
    }
}

struct RemoteMatch {
    /// The same for every time this game is seen, so it is recorded once.
    let recordID: UUID
    let output: RemoteOutput
}

extension MatchController {
    /// The match as `replica` has it: names, side and time control are the referee's.
    public convenience init(replica: Replica, recordID: UUID, settings: GameSettings, output: RemoteOutput,
                            engine: ChessEngine = ChessEngine(), startTime: Date = Date()) {
        self.init(setup: Self.setup(for: replica), settings: settings, config: replica.state.config,
                  engine: engine, startTime: startTime)
        remote = RemoteMatch(recordID: recordID, output: output)
        state = replica.state
        adopt(replica)
        seedTimers(replica.thinkingMs)
    }

    private static func setup(for replica: Replica) -> MatchSetup {
        let time = replica.state.config.clock.map {
            TimeControl(minutes: $0.initialMs / 60_000, increment: $0.incrementMs / 1000)
        }
        let me = replica.color
        var setup = MatchSetup(
            mode: .duel, opponent: nil, opponentName: replica.names[me.opponent.rawValue],
            playerName: replica.names[me.rawValue], timeControl: time ?? .untimed, draftStyle: .classic,
            playedWhite: me == .white,
            augmentsEnabled: !replica.state.config.draft.stagesAfterFullTurns.isEmpty)
        setup.isRemote = true
        setup.opponentPicture = replica.pictures[me.opponent.rawValue].flatMap(ProfilePicture.init(rawValue:))
        return setup
    }

    // MARK: - What the screens read

    /// Your pick is locked in and the friend is still choosing.
    public var waitingForFriendDraft: Bool {
        guard remote != nil, !isFinished, let draft = state.draft else { return false }
        return draft[setup.humanColor].locked && !draft[setup.opponentColor].locked
    }

    /// The draft the screen shows: your open pick, and online also your locked one while the
    /// friend is still choosing.
    public var draftOnScreen: DraftView? {
        activeDraftView ?? (waitingForFriendDraft ? projection.draft : nil)
    }

    /// Your online pick is on its way, or in and waiting for the friend's.
    public var draftPickHeld: Bool {
        remote != nil && !isFinished && (awaitingReferee || waitingForFriendDraft)
    }

    /// Time left on the friend's draft timer; nil outside an online draft.
    public var friendDraftRemainingMs: Int? {
        guard remote != nil, !isFinished, let draft = state.draft else { return nil }
        let friend = draft[setup.opponentColor]
        guard !friend.locked else { return 0 }
        return max(0, state.rules.draftTimeLimitMs - friend.elapsedMs - friendDraftElapsedMs)
    }

    var isRemoteInputLocked: Bool { remote != nil && (awaitingReferee || !refereeStarted) }

    /// A rejoined match was not watched from the start, so its length comes from the log.
    var remoteSecondsPlayed: Int {
        guard remote != nil else { return 0 }
        return state.log.reduce(0) { total, entry in
            guard case .action(_, let action, let ms) = entry, !action.isDraftAction else { return total }
            return total + ms
        } / 1000
    }

    // MARK: - Input and time

    /// Sends a legal action to the referee. Nothing moves until it comes back.
    func submit(_ action: Action) {
        clearSelection()
        guard let remote, !awaitingReferee, refereeStarted, !isFinished else { return }
        var probe = state
        guard (try? engine.apply(action, by: setup.humanColor, elapsedMs: 0, to: &probe)) != nil else { return }
        awaitingReferee = true
        remote.output.play(action)
    }

    /// Counts down for display only: flag falls and draft timeouts are the referee's.
    func tickRemote(elapsedMs: Int) {
        guard elapsedMs > 0, refereeStarted, !isFinished else { return }
        switch state.phase {
        case .play:
            guard let remaining = state[player: state.sideToMove].clockMs else { return }
            turnElapsedMs = min(remaining, turnElapsedMs + elapsedMs)
        case .draft(let draft):
            let limit = state.rules.draftTimeLimitMs
            if !draft[setup.humanColor].locked { draftElapsedMs = min(limit, draftElapsedMs + elapsedMs) }
            if !draft[setup.opponentColor].locked {
                friendDraftElapsedMs = min(limit, friendDraftElapsedMs + elapsedMs)
            }
        case .over:
            return
        }
    }

    // MARK: - Following the referee

    /// Takes over what the referee sent. `rebuilt` means a snapshot (a rejoin): the new position
    /// appears at once, without replaying anything. Otherwise one new log entry animates.
    func follow(_ replica: Replica, rebuilt: Bool) {
        let old = state
        let next = replica.state
        var entry: LogEntry?
        if next != old {
            state = next
            clearSelection()
            if !rebuilt, next.log.count == old.log.count + 1 {
                entry = next.log.last
            }
            if let entry {
                publish(entry, after: old)
            } else {
                lastStepEvents = []
                lastActionMover = nil
                lastGivesCheck = false
                lastAutoPickedAugment = nil
                moveSequence += 1
            }
        }
        if rebuilt || replica.started != refereeStarted {
            seedTimers(replica.thinkingMs)
        } else if let entry {
            restartTimers(after: entry, stageBefore: old.draft?.stage)
        }
        adopt(replica)
    }

    /// The room's own facts, which are not in the engine state.
    private func adopt(_ replica: Replica) {
        refereeStarted = replica.started
        manualOutcome = replica.result.map { result in
            let reason: EndReason = switch result.reason {
            case .resignation: .resignation
            case .agreedDraw: .drawAgreed
            case .abandoned: .abandoned
            }
            return ManualOutcome(winner: result.winner, reason: reason)
        }
        if isFinished { clearSelection() }
        refreshProjection()
    }

    private func publish(_ entry: LogEntry, after old: MatchState) {
        switch entry {
        case .action(let by, let action, _):
            guard !action.isDraftAction, state.outcome?.reason.isFlagFall != true else { return }
            lastStepEvents = state.lastEvents
            lastActionMover = by
            lastGivesCheck = state.outcome == nil && engine.isInCheck(state, by.opponent)
            moveSequence += 1
        case .timeout(let by):
            let me = setup.humanColor
            guard by == me, old.draft != nil else { return }
            if state.draftHistory.count > old.draftHistory.count, let picks = state.draftHistory.last?.picks,
               me.rawValue < picks.count {
                lastAutoPickedAugment = picks[me.rawValue]
            } else {
                lastAutoPickedAugment = state.draft?[me].pick
            }
        }
    }

    private func seedTimers(_ thinkingMs: [Int]) {
        turnElapsedMs = 0
        draftElapsedMs = 0
        friendDraftElapsedMs = 0
        if state.draft != nil {
            draftElapsedMs = thinkingMs[setup.humanColor.rawValue]
            friendDraftElapsedMs = thinkingMs[setup.opponentColor.rawValue]
        } else if state.phase == .play {
            let side = state.sideToMove
            turnElapsedMs = min(thinkingMs[side.rawValue], state[player: side].clockMs ?? 0)
        }
    }

    /// Within one draft stage only the player who acted starts over.
    private func restartTimers(after entry: LogEntry, stageBefore: Int?) {
        turnElapsedMs = 0
        let actor: PlayerColor = switch entry {
        case .action(let by, _, _): by
        case .timeout(let by): by
        }
        if let draft = state.draft, draft.stage == stageBefore {
            if actor == setup.humanColor { draftElapsedMs = 0 } else { friendDraftElapsedMs = 0 }
        } else {
            draftElapsedMs = 0
            friendDraftElapsedMs = 0
        }
    }
}
