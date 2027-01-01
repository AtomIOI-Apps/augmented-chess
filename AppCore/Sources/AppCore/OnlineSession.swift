// An online match with a friend: create or join, play, drop, rejoin, rematch. This is the only
// thing the screens talk to; the board is `controller`.

import Foundation
import Observation
import ChessCore
import MatchLink

/// Why a session stopped. The screens word these.
public enum OnlineFailure: Hashable, Sendable, CaseIterable {
    case wrongCode
    case codeUsed
    case codeExpired
    case updateNeeded
    /// A server limit.
    case busy
    case serverUnreachable
    case matchGone
    /// This phone could not follow the referee, even after rejoining.
    case outOfSync
}

public enum OnlinePhase: Hashable, Sendable {
    case idle
    case connecting
    /// `code` is ready to show and share.
    case waitingForFriend(code: String)
    /// Both are in; the match has not started.
    case loading
    case playing
    case finished
    case failed(OnlineFailure)
}

/// This phone's connection to the referee.
public enum OnlineConnection: Hashable, Sendable {
    case connected
    case reconnecting(since: Date)
}

public enum FriendPresence: Hashable, Sendable {
    case here
    case away
    /// Gone for good.
    case left
}

public enum OnlineDraw: Hashable, Sendable {
    case none
    case offeredByYou
    case offeredByFriend
    /// Your offer was just turned down, or lapsed.
    case declined
}

public enum OnlineRematch: Hashable, Sendable {
    case none
    case offeredByYou
    case offeredByFriend
    case friendLeft
}

@MainActor
@Observable
public final class OnlineSession {
    /// Runs `then` after `milliseconds`. Injected so tests drive time by hand.
    public typealias Wait = @MainActor (_ milliseconds: Int, _ then: @escaping @MainActor () -> Void) -> Void

    public nonisolated static let timeControls: [TimeControl] = [.blitz3, .blitz5, .rapid10]
    static let retryWaitsMs = [500, 1_000, 2_000, 4_000, 8_000]
    static let answerTimeoutMs = 10_000

    // MARK: State

    public private(set) var phase: OnlinePhase = .idle
    /// Nil when there is nothing to be connected to.
    public private(set) var connection: OnlineConnection?
    public private(set) var friend: FriendPresence = .away
    /// When the friend's minute is over, by this phone's clock. Nil: here, or no minute is running.
    public private(set) var friendBackBy: Date?
    public private(set) var draw: OnlineDraw = .none
    public private(set) var rematch: OnlineRematch = .none
    /// The match on the board. A rematch brings a new one, with a new setup ID.
    public private(set) var controller: MatchController?
    /// Non-nil when there is a match to rejoin.
    public private(set) var savedMatch: SavedSeat?
    /// The last `matchGone` was a game that nobody had joined.
    public private(set) var lostWhileWaiting = false
    public var settings: GameSettings {
        didSet { controller?.updateSettings(settings) }
    }

    // MARK: Wiring

    @ObservationIgnored private let seats: SavedSeatStore
    @ObservationIgnored private let engine: ChessEngine
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let wait: Wait
    @ObservationIgnored private let makeLink: () -> any OnlineLink

    // MARK: The current attempt

    private enum Opening {
        case create(name: String, picture: String?, clock: ClockConfig?, kind: GameKind)
        case join(code: String, name: String, picture: String?)
        case resume
    }

    private struct Pending {
        var action: Action
        var game: Int
        var counter: Int
        var stage: Int?
        /// Log entries of this player when it was sent; a timeout adds one.
        var ownEntries: Int
    }

    private var replica: Replica?
    @ObservationIgnored private var opening: Opening = .resume
    @ObservationIgnored private var link: (any OnlineLink)?
    /// Changes with every link, so a late event from an old one is ignored.
    @ObservationIgnored private var generation = 0
    /// Changes to cancel a scheduled retry.
    @ObservationIgnored private var retryToken = 0
    @ObservationIgnored private var retries = 0
    @ObservationIgnored private var answered = false
    /// This link has delivered where the match stands.
    @ObservationIgnored private var synced = false
    @ObservationIgnored private var backgrounded = false
    @ObservationIgnored private var roomID: String?
    @ObservationIgnored private var pending: Pending?
    @ObservationIgnored private var mismatches = 0
    @ObservationIgnored private var controllerGame = 0
    @ObservationIgnored private var readyGame: Int?
    @ObservationIgnored private var resignGame: Int?
    private var drawOfferTurn: Int?

    public init(settings: GameSettings, seats: SavedSeatStore, engine: ChessEngine = ChessEngine(),
                now: @escaping () -> Date = { Date() }, wait: @escaping Wait = OnlineSession.sleep,
                link: @escaping () -> any OnlineLink) {
        self.settings = settings
        self.seats = seats
        self.engine = engine
        self.now = now
        self.wait = wait
        makeLink = link
        // Its result is in History: there is nothing to come back to.
        if seats.seat?.isRecorded == true { seats.clear() }
        savedMatch = seats.seat
    }

    public static let sleep: Wait = { milliseconds, then in
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(milliseconds))
            then()
        }
    }

    public var canOfferDraw: Bool {
        guard phase == .playing, draw == .none || draw == .declined, let replica else { return false }
        return drawOfferTurn != replica.state.turnsTaken
    }

    private var canBegin: Bool {
        switch phase {
        case .idle, .failed: true
        default: false
        }
    }

    // MARK: - Commands

    /// `picture`: raw value of a `ProfilePicture`, for the friend to see.
    public func create(name: String, picture: String? = nil, timeControl: TimeControl,
                       kind: GameKind = .augmented) {
        guard canBegin else { return }
        begin(.create(name: name, picture: picture, clock: timeControl.clock, kind: kind))
    }

    public func join(code: String, name: String, picture: String? = nil) {
        guard canBegin else { return }
        let code = OnlineCode.normalized(code)
        guard !code.isEmpty else { return fail(.wrongCode) }
        begin(.join(code: code, name: name, picture: picture))
    }

    public func rejoin() {
        guard canBegin, savedMatch != nil else { return }
        begin(.resume)
    }

    /// The board is on screen. Call it for every new `controller`.
    public func boardReady() {
        guard let replica else { return }
        readyGame = replica.game
        if synced, !replica.started, !replica.isOver { link?.send(.ready(game: replica.game)) }
    }

    public func resign() {
        guard phase == .playing, let replica else { return }
        resignGame = replica.game
        if synced { link?.send(.resign(game: replica.game)) }
    }

    public func offerDraw() {
        guard canOfferDraw, synced, let replica else { return }
        drawOfferTurn = replica.state.turnsTaken
        link?.send(.offerDraw(game: replica.game))
    }

    public func answerDraw(_ accept: Bool) {
        guard draw == .offeredByFriend, synced, let replica else { return }
        link?.send(.answerDraw(game: replica.game, accept: accept))
    }

    public func offerRematch() {
        guard phase == .finished, rematch == .none || rematch == .offeredByFriend, synced, let replica else { return }
        link?.send(.offerRematch(game: replica.game))
    }

    /// Leaves a running match but keeps the seat: the referee gives a minute to come back.
    public func stepAway() {
        guard phase == .playing else { return }
        markAway()
        reset()
    }

    /// Leaves on purpose. A running match goes on without this phone for a minute; a seat with
    /// nothing on the board is given up, which loses. Returns the match that was on the board, so it
    /// can still be recorded; `late` gets a match given up from the card, once the referee has
    /// answered with its result.
    @discardableResult
    public func leave(late: @escaping @MainActor (MatchController) -> Void = { _ in }) -> MatchController? {
        let match = controller
        switch phase {
        case .playing:
            stepAway()
        case .waitingForFriend, .loading:
            giveUpSeat()
        case .finished:
            // Not recorded yet: keep the seat, so rejoining can still record it.
            if match?.recordIsOnDisk == true { giveUpSeat() }
        case .idle, .failed:
            abandonSavedMatch(late)
        case .connecting:
            if case .resume = opening { abandonSavedMatch(late) }
        }
        reset()
        return match
    }

    /// Stops waiting. Giving up a room nobody has started closes it; a rejoin that is still
    /// trying keeps its seat.
    public func cancel() {
        switch phase {
        case .waitingForFriend, .loading: leave()
        case .connecting, .failed: reset()
        case .idle, .playing, .finished: break
        }
    }

    /// The finished match on the board is in History. A new launch does not open it again.
    public func noteRecorded() {
        guard phase == .finished, controller?.recordIsOnDisk == true, var seat = savedMatch, seat.roomID == roomID
        else { return }
        seat.isRecorded = true
        save(seat)
    }

    public func enteredBackground() {
        backgrounded = true
        // Without a seat there is nothing to come back to, so the first answer is left to arrive.
        // No connection at all: the room is gone and the result stays up.
        guard case .resume = opening, !canBegin, connection != nil else { return }
        retryToken += 1
        closeLink()
        noteReconnecting()
    }

    /// Retries at once.
    public func enteredForeground() {
        backgrounded = false
        guard case .resume = opening, !canBegin, connection != nil, link == nil else { return }
        retryToken += 1
        retries = 0
        open()
    }

    // MARK: - Connection

    private func begin(_ opening: Opening) {
        reset()
        self.opening = opening
        phase = .connecting
        if case .resume = opening {
            roomID = savedMatch?.roomID
            connection = .reconnecting(since: now())
        }
        open()
    }

    private func reset() {
        retryToken += 1
        closeLink()
        phase = .idle
        connection = nil
        friend = .away
        friendBackBy = nil
        draw = .none
        rematch = .none
        controller = nil
        replica = nil
        roomID = nil
        pending = nil
        mismatches = 0
        retries = 0
        controllerGame = 0
        readyGame = nil
        resignGame = nil
        drawOfferTurn = nil
        lostWhileWaiting = false
    }

    private func open() {
        let first: ClientMessage
        switch opening {
        case .create(let name, let picture, let clock, let kind):
            first = .create(versions: .current, name: name, clock: clock, picture: picture,
                            augments: kind == .augmented)
        case .join(let code, let name, let picture):
            first = .join(versions: .current, code: code, name: name, picture: picture)
        case .resume:
            guard let seat = savedMatch else { return fail(.matchGone) }
            first = .resume(versions: .current, roomID: seat.roomID, token: seat.token)
        }
        closeLink()
        let current = generation
        let opened = makeLink()
        link = opened
        answered = false
        opened.connect { [weak self] message in
            guard let self, current == self.generation else { return }
            if let message { self.receive(message) } else { self.linkLost() }
        }
        guard current == generation else { return }
        opened.send(first)
        wait(Self.answerTimeoutMs) { [weak self] in
            guard let self, current == self.generation, !self.answered else { return }
            self.linkLost()
        }
    }

    private func closeLink() {
        generation += 1
        synced = false
        link?.close()
        link = nil
    }

    private func linkLost() {
        closeLink()
        // A repeated `create` would make a second room, so only a seat is retried.
        guard case .resume = opening else { return fail(.serverUnreachable) }
        noteReconnecting()
        if !backgrounded { retryLater() }
    }

    /// For the countdown on the rejoin card only.
    private func markAway() {
        guard phase == .playing, var seat = savedMatch, seat.roomID == roomID, seat.awaySince == nil else { return }
        seat.awaySince = now()
        save(seat)
    }

    private func noteReconnecting() {
        markAway()
        if case .reconnecting = connection { return }
        connection = .reconnecting(since: now())
    }

    private func retryLater() {
        let delay = Self.retryWaitsMs[min(retries, Self.retryWaitsMs.count - 1)]
        retries += 1
        retryToken += 1
        let token = retryToken
        wait(delay) { [weak self] in
            guard let self, token == self.retryToken else { return }
            self.open()
        }
    }

    private func inSync() {
        synced = true
        retries = 0
        connection = .connected
    }

    private func fail(_ failure: OnlineFailure) {
        retryToken += 1
        closeLink()
        unlock()
        connection = nil
        phase = .failed(failure)
    }

    /// Rejoins once to repair; twice in a row is not going to get better.
    private func mismatch() {
        mismatches += 1
        guard mismatches < 2 else { return fail(.outOfSync) }
        closeLink()
        noteReconnecting()
        open()
    }

    // MARK: - Messages

    private func receive(_ message: ServerMessage) {
        answered = true
        switch message {
        case .seated(let room, let token, let code, let color):
            let name = savedMatch?.roomID == room ? savedMatch?.friendName : nil
            roomID = room
            opening = .resume
            var seat = SavedSeat(roomID: room, token: token, friendName: name)
            if let old = savedMatch, old.roomID == room {
                // The snapshot that follows needs these.
                seat.awaySince = old.awaySince
                seat.startedAt = old.startedAt
                seat.startedGame = old.startedGame
            }
            save(seat)
            if color == nil {
                inSync()
                phase = .waitingForFriend(code: OnlineCode.display(code))
            } else if replica == nil {
                phase = .loading
            }
        case .snapshot(let snapshot):
            take(snapshot)
        case .refused(let reason):
            refused(reason)
        case .entry, .started, .ended, .drawOffered, .drawDeclined, .rematchOffered, .presence, .opponentLeft:
            follow(message)
        }
    }

    private func take(_ snapshot: Snapshot) {
        let rebuilt: Replica
        do {
            rebuilt = try Replica(snapshot: snapshot, engine: engine)
        } catch {
            return mismatch()
        }
        replica = rebuilt
        inSync()
        drawOfferTurn = nil
        if draw == .declined { draw = .none }
        if let controller, controllerGame == rebuilt.game {
            controller.follow(rebuilt, rebuilt: true)
        } else {
            controllerGame = rebuilt.game
            controller = newController(rebuilt)
        }
        if var seat = savedMatch, seat.roomID == roomID {
            seat.friendName = rebuilt.names[rebuilt.color.opponent.rawValue]
            seat.awaySince = nil
            if !rebuilt.isOver {
                seat.isRecorded = nil
                if seat.startedGame != rebuilt.game || seat.startedAt == nil {
                    seat.startedAt = now()
                    seat.startedGame = rebuilt.game
                }
            }
            save(seat)
        }
        timeTheFriend()
        settlePending()
        resendPending()
        if resignGame == rebuilt.game, rebuilt.started, !rebuilt.isOver { link?.send(.resign(game: rebuilt.game)) }
        if readyGame == rebuilt.game, !rebuilt.started, !rebuilt.isOver { link?.send(.ready(game: rebuilt.game)) }
        derive()
    }

    private func follow(_ message: ServerMessage) {
        // Until this link's snapshot is here, the snapshot will cover it.
        guard synced, var next = replica else { return }
        let old = next
        next.receive(message)
        replica = next
        if next.needsResume { return mismatch() }
        if next.state.log.count > old.state.log.count {
            mismatches = 0
            if draw == .declined { draw = .none }
        }
        if case .drawDeclined = message, old.drawOffer == old.color { draw = .declined }
        controller?.follow(next, rebuilt: false)
        settlePending()
        if case .presence = message { timeTheFriend() }
        derive()
    }

    /// The referee says how long is left, not when: the two clocks need not agree.
    private func timeTheFriend() {
        friendBackBy = replica.flatMap { $0.awayMsLeft[$0.color.opponent.rawValue] }
            .map { now().addingTimeInterval(Double($0) / 1000) }
    }

    private func refused(_ reason: RefusalReason) {
        switch reason {
        case .wrongVersion, .untimed, .badClock:
            fail(.updateNeeded)
        case .unknownCode:
            fail(.wrongCode)
        case .codeUsed:
            fail(.codeUsed)
        case .codeExpired:
            fail(.codeExpired)
        case .roomClosed, .badToken:
            lostWhileWaiting = replica == nil && savedMatch?.roomID == roomID && savedMatch?.friendName == nil
            clearSeat()
            // A finished result stays on screen; only the rematch is gone.
            guard phase == .finished else { return fail(.matchGone) }
            retryToken += 1
            closeLink()
            connection = nil
            friend = .left
            rematch = .friendLeft
        case .tryLater:
            guard phase != .connecting else { return fail(.busy) }
            closeLink()
            noteReconnecting()
            retryLater()
        case .opponentLeft:
            friend = .left
            rematch = .friendLeft
        case .drawLimit:
            drawOfferTurn = replica?.state.turnsTaken
        case .drawOpen, .noDrawOffer, .notOver:
            break
        case .badRequest where phase == .connecting:
            fail(.updateNeeded)
        case .badRequest, .notStarted, .gameOver, .wrongGame, .notYourTurn, .wrongPhase, .illegalAction, .badCounter:
            // With nothing waiting, it answered a resign or a late message: nothing to repair.
            guard pending != nil else { return }
            unlock()
            mismatch()
        }
    }

    private func derive() {
        guard let replica else { return }
        let me = replica.color
        friend = replica.opponentLeft ? .left : replica.connected[me.opponent.rawValue] ? .here : .away
        if replica.opponentLeft {
            rematch = .friendLeft
        } else if replica.rematchOffers.contains(me) {
            rematch = .offeredByYou
        } else {
            rematch = replica.rematchOffers.contains(me.opponent) ? .offeredByFriend : .none
        }
        if replica.isOver {
            resignGame = nil
            draw = .none
            friendBackBy = nil
            phase = .finished
            return
        }
        if replica.opponentLeft, !replica.started {
            clearSeat()
            return fail(.matchGone)
        }
        switch replica.drawOffer {
        case me?: draw = .offeredByYou
        case me.opponent?: draw = .offeredByFriend
        default: if draw != .declined { draw = .none }
        }
        phase = replica.started ? .playing : .loading
    }

    // MARK: - Actions

    private func newController(_ replica: Replica) -> MatchController {
        let game = replica.game
        let output = RemoteOutput(
            play: { [weak self] in self?.play($0, in: game) },
            resign: { [weak self] in self?.resign() },
            offerDraw: { [weak self] in self?.offerDraw() })
        return MatchController(
            replica: replica, recordID: Self.recordID(roomID: roomID ?? "", game: game), settings: settings,
            output: output, engine: engine,
            startTime: startTime(of: replica, seat: savedMatch?.roomID == roomID ? savedMatch : nil, wasOver: replica.isOver))
    }

    /// When the game on the board began, so that a rejoined match shows its whole length. One that
    /// ended while this phone was away ended within its minute, whenever the player looks.
    private func startTime(of replica: Replica, seat: SavedSeat?, wasOver: Bool) -> Date {
        let now = now()
        guard let seat, seat.startedGame == replica.game, let began = seat.startedAt, began <= now else { return now }
        guard wasOver else { return began }
        // Killed in the middle of the match: nobody knows when it ended.
        guard let backBy = seat.backBy else { return now }
        return now.addingTimeInterval(-max(0, min(now, backBy).timeIntervalSince(began)))
    }

    private func play(_ action: Action, in game: Int) {
        guard phase == .playing, pending == nil, let replica, replica.game == game, !replica.isOver else {
            controller?.awaitingReferee = pending != nil
            return
        }
        pending = Pending(
            action: action, game: game, counter: replica.lastCounter + 1, stage: replica.state.draft?.stage,
            ownEntries: Self.entries(of: replica.color, in: replica.state))
        if synced { link?.send(replica.act(action)) }
    }

    /// Unlocks once the referee counted the action, or the match moved past it.
    private func settlePending() {
        guard let pending, let replica else { return unlock() }
        if replica.game != pending.game || replica.lastCounter >= pending.counter || replica.isOver
            || replica.state.draft?.stage != pending.stage
            || Self.entries(of: replica.color, in: replica.state) != pending.ownEntries {
            unlock()
        } else {
            controller?.awaitingReferee = true
        }
    }

    /// After a rejoin: the referee never saw it. Send it again if it still can be played.
    private func resendPending() {
        guard let pending, let replica else { return }
        var probe = replica.state
        guard (try? engine.apply(pending.action, by: replica.color, elapsedMs: 0, to: &probe)) != nil else {
            return unlock()
        }
        link?.send(replica.act(pending.action))
    }

    private func unlock() {
        pending = nil
        controller?.awaitingReferee = false
    }

    private static func entries(of color: PlayerColor, in state: MatchState) -> Int {
        state.log.count { entry in
            switch entry {
            case .action(let by, _, _): by == color
            case .timeout(let by): by == color
            }
        }
    }

    // MARK: - Saved seat

    private func save(_ seat: SavedSeat) {
        seats.save(seat)
        savedMatch = seats.seat
    }

    /// Only this session's own seat: a failed join leaves an older match rejoinable.
    private func clearSeat() {
        guard let roomID, savedMatch?.roomID == roomID else { return }
        seats.clear()
        savedMatch = nil
    }

    /// Nothing on the board (a fresh launch, or a rejoin still trying): the seat goes at once,
    /// so an unreachable server cannot lock the player in, and the referee is told if it answers.
    /// A running match is resigned, and `late` gets the match with the result the referee gave it.
    private func abandonSavedMatch(_ late: @escaping @MainActor (MatchController) -> Void) {
        guard let seat = savedMatch else { return }
        seats.clear()
        savedMatch = nil
        let farewell = makeLink()
        var last: Replica?
        var wasOver = true
        var done = false
        // Holds the link until it is closed.
        func close() {
            guard !done else { return }
            done = true
            farewell.send(.leave)
            farewell.close()
        }
        farewell.connect { [engine, settings, startTime] message in
            guard !done else { return }
            switch message {
            case nil, .refused?:
                return close()
            case .snapshot(let snapshot)?:
                last = try? Replica(snapshot: snapshot, engine: engine)
                wasOver = last?.isOver ?? true
                if let last, last.started, !last.isOver { farewell.send(.resign(game: last.game)) }
            case .seated?:
                // The snapshot follows, unless nobody has joined yet.
                if case .seated(_, _, _, nil)? = message { close() }
                return
            case let message?:
                last?.receive(message)
            }
            guard let last, !last.needsResume, last.started || last.isOver else { return close() }
            guard last.isOver else { return }
            late(MatchController(
                replica: last, recordID: Self.recordID(roomID: seat.roomID, game: last.game), settings: settings,
                output: RemoteOutput(play: { _ in }, resign: {}, offerDraw: {}), engine: engine,
                startTime: startTime(last, seat, wasOver)))
            close()
        }
        farewell.send(.resume(versions: .current, roomID: seat.roomID, token: seat.token))
        wait(Self.answerTimeoutMs) { close() }
    }

    private func giveUpSeat() {
        if synced { link?.send(.leave) }
        clearSeat()
    }

    /// The same for one game of one room, however often it is seen (two FNV-1a hashes).
    static func recordID(roomID: String, game: Int) -> UUID {
        var bytes: [UInt8] = []
        for offset: UInt64 in [0xCBF2_9CE4_8422_2325, 0x8422_2325_CBF2_9CE4] {
            var hash = offset
            for byte in "\(roomID)#\(game)".utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01B3 }
            bytes += (0..<8).map { UInt8(truncatingIfNeeded: hash >> ($0 * 8)) }
        }
        bytes[6] = bytes[6] & 0x0F | 0x80
        bytes[8] = bytes[8] & 0x3F | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}
