// The referee's logic for one room. A pure value: no sockets, timers, system clock or randomness.
// The host passes in time (`now`, ms), seeds, tokens, codes and the coin flip, sends the returned
// deliveries, and calls `advance` again at `nextDeadline`.

import ChessCore

/// Who a connection is. Colors change on a rematch; seats do not.
public enum Seat: Int, Codable, Hashable, Sendable, CaseIterable {
    /// Created the room.
    case host = 0
    /// Joined with the code.
    case guest = 1

    public var other: Seat { self == .host ? .guest : .host }
}

public struct Delivery: Hashable, Sendable {
    public var seat: Seat
    public var message: ServerMessage

    public init(_ seat: Seat, _ message: ServerMessage) {
        self.seat = seat
        self.message = message
    }
}

/// The card lists a server can play, by rules number. Tests add numbers. ChessCore may already know
/// the next number while it is being built; it is not served before `rulesVersion` reaches it.
enum RulesLists {
    @TaskLocal static var catalog: @Sendable (Int) -> AugmentCatalog? = {
        $0 <= rulesVersion ? AugmentCatalog.forRules($0) : nil
    }
    /// The rules that go with each list.
    @TaskLocal static var config: @Sendable (Int) -> RuleConfig? = { RuleConfig.forRules($0) }
}

extension Versions {
    /// A server can talk to this phone: a protocol it still speaks, and a card list for its rules number.
    public var isServed: Bool {
        (oldestProtocolServed...protocolVersion).contains(protocolNumber) && RulesLists.catalog(rulesNumber) != nil
    }
}

public struct Room: Codable, Sendable {
    public static let startTimeoutMs = 20_000
    /// A player who is away this long in a running match loses.
    public static let awayGraceMs = 60_000
    public static let codeLifetimeMs = 60 * 60 * 1_000
    public static let finishedLifetimeMs = 24 * 60 * 60 * 1_000
    /// Upper limits on a requested clock, so arithmetic on a phone's numbers cannot overflow.
    public static let maxInitialMs = 24 * 60 * 60 * 1_000
    public static let maxIncrementMs = 10 * 60 * 1_000

    public let id: String
    public let code: String
    public let clock: ClockConfig
    public let createdAt: Int
    /// 1 for the first match, +1 for every rematch.
    public private(set) var game = 1
    /// The referee's copy of the match; nil until somebody joins.
    public private(set) var state: MatchState?
    public private(set) var started = false
    public private(set) var result: ManualResult?
    public private(set) var endedAt: Int?
    /// Somebody left before the start.
    public private(set) var isCancelled = false
    /// The creator's rules number. Rooms saved before it existed have none and are number 1.
    private(set) var rulesNumber: Int?
    /// The creator's protocol. Rooms saved before it was kept have none and are protocol 1.
    private(set) var protocolNumber: Int?
    /// False: classic chess, without drafts, rematches included. Rooms saved before it existed have none
    /// and draft.
    private(set) var augments: Bool?

    // Indexed by Seat.rawValue.
    private var tokens: [String]
    private var names: [String]
    /// Nil in rooms saved before pictures were kept.
    private var pictures: [String?]?
    private var ready = [false, false]
    private var counters = [0, 0]
    private var lastDrawOfferTurn: [Int?] = [nil, nil]
    private var rematchOffers = [false, false]
    private var left = [false, false]
    private var online = [true, false]
    /// Since when a seat has no connection; nil while it has one. Missing in rooms saved before it existed.
    private var awaySince: [Int?]?

    private var hostColor: PlayerColor
    private var seed: UInt64
    private var drawOffer: Seat?
    /// The match starts by itself at this time.
    private var startBy = 0
    /// When the side to move was last charged (play).
    private var turnAnchor = 0
    /// When each color's draft timer was last charged (draft). Indexed by PlayerColor.rawValue.
    private var draftAnchors = [0, 0]

    private var rules: Int { rulesNumber ?? 1 }
    private var spoken: Int { protocolNumber ?? 1 }
    /// Protocol 1 phones cannot read the reason or the time left.
    private var tellsAbsence: Bool { spoken >= 2 }
    /// nil if this build has no card list for the room's number: the room is closed.
    private var engine: ChessEngine? { RulesLists.catalog(rules).map { ChessEngine(catalog: $0) } }
    private var isClosed: Bool { isCancelled || RulesLists.catalog(rules) == nil }

    /// Why a phone with a seat here cannot continue with its rules number, if it cannot.
    private func refusalToResume(_ versions: Versions) -> RefusalReason? {
        if RulesLists.catalog(rules) == nil { return .roomClosed }
        // A newer phone cannot go back to this list, so it drops the seat. An older one can update.
        if versions.rulesNumber > rules || versions.protocolNumber > spoken { return .roomClosed }
        if versions.rulesNumber < rules || versions.protocolNumber < spoken { return .wrongVersion }
        return nil
    }

    // MARK: Entering a room

    /// Handles `create`. The room's first delivery is the creator's `seated`.
    public static func open(
        _ message: ClientMessage, roomID: String, code: String, token: String, seed: UInt64,
        hostPlaysWhite: Bool, now: Int
    ) -> Result<(room: Room, deliveries: [Delivery]), RefusalReason> {
        guard case .create(let versions, let name, let clock, let picture, let augments) = message else { return .failure(.badRequest) }
        guard versions.isServed else { return .failure(.wrongVersion) }
        guard let clock else { return .failure(.untimed) }
        guard (1...maxInitialMs).contains(clock.initialMs), (0...maxIncrementMs).contains(clock.incrementMs) else {
            return .failure(.badClock)
        }
        guard !roomID.isEmpty, !code.isEmpty, !token.isEmpty else { return .failure(.badRequest) }
        let room = Room(
            id: roomID, code: code, clock: clock, createdAt: now, tokens: [token], names: [displayName(name)],
            pictures: [pictureID(picture)],
            hostColor: hostPlaysWhite ? .white : .black, seed: seed, versions: versions, augments: augments)
        return .success((room, [Delivery(.host, .seated(roomID: roomID, token: token, code: code, color: nil))]))
    }

    private init(
        id: String, code: String, clock: ClockConfig, createdAt: Int, tokens: [String], names: [String],
        pictures: [String?],
        hostColor: PlayerColor, seed: UInt64, versions: Versions, augments: Bool
    ) {
        self.id = id
        self.code = code
        self.clock = clock
        self.createdAt = createdAt
        self.tokens = tokens
        self.names = names
        self.pictures = pictures
        self.hostColor = hostColor
        self.seed = seed
        rulesNumber = versions.rulesNumber
        protocolNumber = versions.protocolNumber
        self.augments = augments
    }

    /// Handles `join`. On success the sender is the guest seat. A code works once.
    public mutating func join(_ message: ClientMessage, token: String, now: Int) -> Result<[Delivery], RefusalReason> {
        guard case .join(let versions, let code, let name, let picture) = message else { return .failure(.badRequest) }
        guard versions.isServed else { return .failure(.wrongVersion) }
        guard code == self.code else { return .failure(.unknownCode) }
        guard tokens.count == 1 else { return .failure(.codeUsed) }
        guard !isClosed else { return .failure(.roomClosed) }
        guard now < createdAt + Self.codeLifetimeMs else { return .failure(.codeExpired) }
        guard versions.rulesNumber == rules, versions.protocolNumber == spoken else { return .failure(.wrongVersion) }
        guard !token.isEmpty, token != tokens[0], let fresh = newMatch(seed: seed) else { return .failure(.badRequest) }
        tokens.append(token)
        names.append(displayName(name))
        pictures = (pictures ?? [nil]) + [pictureID(picture)]
        online[Seat.guest.rawValue] = true
        state = fresh
        startBy = now + Self.startTimeoutMs
        return .success([
            Delivery(.guest, .seated(roomID: id, token: token, code: self.code, color: color(of: .guest))),
            Delivery(.guest, .snapshot(snapshot(for: .guest, state: fresh, now: now))),
            Delivery(.host, .snapshot(snapshot(for: .host, state: fresh, now: now))),
        ])
    }

    /// Handles `resume` on a new connection: finds the seat by its token and sends it everything.
    public mutating func resume(
        _ message: ClientMessage, now: Int
    ) -> Result<(seat: Seat, deliveries: [Delivery]), RefusalReason> {
        guard case .resume(let versions, let roomID, let token) = message else { return .failure(.badRequest) }
        guard versions.isServed else { return .failure(.wrongVersion) }
        guard roomID == id, let index = tokens.firstIndex(of: token), let seat = Seat(rawValue: index), !left[index]
        else { return .failure(.badToken) }
        if let reason = refusalToResume(versions) { return .failure(reason) }
        let earlier = advance(now: now)
        guard !isCancelled, !isExpired(now: now) else { return .failure(.roomClosed) }
        // The snapshot covers anything `advance` had for this seat.
        return .success((seat, earlier.filter { $0.seat != seat } + welcomeBack(seat, now: now)))
    }

    public func seat(forToken token: String) -> Seat? {
        tokens.firstIndex(of: token).flatMap(Seat.init(rawValue:))
    }

    public func color(of seat: Seat) -> PlayerColor { seat == .host ? hostColor : hostColor.opponent }

    private func seat(of color: PlayerColor) -> Seat { color == hostColor ? .host : .guest }

    private var hasGuest: Bool { tokens.count == 2 }

    public var isOver: Bool { result != nil || state?.isOver == true }

    // MARK: Messages from a seated phone

    /// `freshSeed` is a new random number on every call; it is used if this message starts a rematch.
    public mutating func handle(_ message: ClientMessage, from seat: Seat, now: Int, freshSeed: UInt64) -> [Delivery] {
        var out = advance(now: now)
        func refuse(_ reason: RefusalReason) -> [Delivery] { out + [Delivery(seat, .refused(reason))] }
        let me = seat.rawValue
        guard me < tokens.count, !left[me] else { return refuse(.badRequest) }
        guard !isClosed, let engine else { return refuse(.roomClosed) }

        switch message {
        case .create, .join:
            return refuse(.badRequest)

        case .resume(let versions, let roomID, let token):
            guard versions.isServed else { return refuse(.wrongVersion) }
            guard roomID == id, token == tokens[me] else { return refuse(.badToken) }
            if let reason = refusalToResume(versions) { return refuse(reason) }
            return out.filter { $0.seat != seat } + welcomeBack(seat, now: now)

        case .ready(let number):
            guard number == game else { return refuse(.wrongGame) }
            guard hasGuest else { return refuse(.notStarted) }
            guard !started else { return out }
            ready[me] = true
            if ready.allSatisfy({ $0 }) { out += start(at: now) }
            return out

        case .act(let number, let counter, let action):
            guard number == game else { return refuse(.wrongGame) }
            // A resend after a drop: already played, say nothing.
            if counter > 0, counter <= counters[me] { return out }
            guard started, var next = state else { return refuse(.notStarted) }
            guard !isOver else { return refuse(.gameOver) }
            guard counter == counters[me] + 1 else { return refuse(.badCounter) }
            let color = color(of: seat)
            let anchor = next.draft == nil ? turnAnchor : draftAnchors[color.rawValue]
            do {
                try engine.apply(action, by: color, elapsedMs: max(0, now - anchor), to: &next)
            } catch ActionError.notYourTurn {
                return refuse(.notYourTurn)
            } catch ActionError.wrongPhase {
                return refuse(.wrongPhase)
            } catch {
                return refuse(.illegalAction)
            }
            counters[me] = counter
            return out + commit(next, actor: color, at: now)

        case .resign(let number):
            if let reason = blocked(number) { return refuse(reason) }
            return out + finish(ManualResult(winner: color(of: seat.other), reason: .resignation), at: now)

        case .offerDraw(let number):
            if let reason = blocked(number) { return refuse(reason) }
            guard drawOffer == nil else { return refuse(.drawOpen) }
            guard let turn = state?.turnsTaken, lastDrawOfferTurn[me] != turn else { return refuse(.drawLimit) }
            lastDrawOfferTurn[me] = turn
            drawOffer = seat
            return out + toBoth(.drawOffered(game: game, by: color(of: seat)))

        case .answerDraw(let number, let accept):
            if let reason = blocked(number) { return refuse(reason) }
            guard drawOffer == seat.other else { return refuse(.noDrawOffer) }
            if accept { return out + finish(ManualResult(winner: nil, reason: .agreedDraw), at: now) }
            drawOffer = nil
            return out + toBoth(.drawDeclined(game: game))

        case .offerRematch(let number):
            guard number == game else { return refuse(.wrongGame) }
            guard isOver else { return refuse(.notOver) }
            guard !left[seat.other.rawValue] else { return refuse(.opponentLeft) }
            guard !rematchOffers[me] else { return out }
            rematchOffers[me] = true
            guard rematchOffers[seat.other.rawValue] else {
                return out + toBoth(.rematchOffered(game: game, by: color(of: seat)))
            }
            return out + rematch(freshSeed: freshSeed, now: now)

        case .leave:
            return out + leave(seat, at: now)
        }
    }

    /// Why a message about the running match cannot be taken, if it cannot.
    private func blocked(_ number: Int) -> RefusalReason? {
        if number != game { return .wrongGame }
        if !started { return .notStarted }
        if isOver { return .gameOver }
        return nil
    }

    // MARK: Time

    /// The next moment at which `advance` has something to do.
    public var nextDeadline: Int? {
        guard !isClosed, hasGuest, result == nil, let state, !state.isOver else { return nil }
        if !started { return startBy }
        return ([clockDeadline(in: state)] + Seat.allCases.map(awayDeadline)).compactMap { $0 }.min()
    }

    /// When the running clock or draft timer ends.
    private func clockDeadline(in state: MatchState) -> Int? {
        switch state.phase {
        case .over:
            return nil
        case .play:
            return state[player: state.sideToMove].clockMs.map { turnAnchor + $0 }
        case .draft(let draft):
            return PlayerColor.allCases.filter { !draft[$0].locked }
                .map { draftDeadline($0, in: state) }.min()
        }
    }

    /// When an absence loses the running match. A player who is back in time never reaches it.
    private func awayDeadline(_ seat: Seat) -> Int? {
        awaySince?[seat.rawValue].map { $0 + Self.awayGraceMs }
    }

    /// The time left to come back, for phones that can read it.
    private func awayMsLeft(_ seat: Seat, now: Int) -> Int? {
        guard tellsAbsence, started, !isOver, let deadline = awayDeadline(seat) else { return nil }
        return max(0, deadline - now)
    }

    /// The engine accepts an action that uses exactly the limit, so expiry is 1 ms later.
    private func draftDeadline(_ color: PlayerColor, in state: MatchState) -> Int {
        let used = state.draft?[color].elapsedMs ?? 0
        return draftAnchors[color.rawValue] + max(0, state.rules.draftTimeLimitMs - used) + 1
    }

    /// Start timeout, draft expiry, flag falls and absences that are due, each taking effect at its own
    /// deadline however late the host calls.
    public mutating func advance(now: Int) -> [Delivery] {
        var out: [Delivery] = []
        while let due = nextDeadline, due <= now {
            if !started {
                out += start(at: due)
                continue
            }
            guard var next = state else { break }
            // The clock goes first when both are due.
            guard clockDeadline(in: next) == due else {
                out += abandon(at: due)
                continue
            }
            let color: PlayerColor
            if let draft = next.draft {
                guard
                    let expired = PlayerColor.allCases.first(where: {
                        !draft[$0].locked && draftDeadline($0, in: next) == due
                    })
                else { break }
                color = expired
            } else {
                color = next.sideToMove
            }
            guard let engine, engine.timeout(color, state: &next) else { break }
            out += commit(next, actor: color, at: due)
        }
        return out
    }

    /// Call after loading a saved room: the time the server was down is charged to nobody.
    /// Expiry times stay where they were. Nobody has a connection yet, so both get a full minute to
    /// come back.
    public mutating func restored(savedAt: Int, now: Int) {
        let down = max(0, now - savedAt)
        turnAnchor += down
        draftAnchors = draftAnchors.map { $0 + down }
        startBy += down
        online = [false, false]
        awaySince = [now, now]
    }

    /// The host may delete the room.
    public func isExpired(now: Int) -> Bool {
        if isClosed { return true }
        if !hasGuest { return now >= createdAt + Self.codeLifetimeMs }
        if let endedAt { return now >= endedAt + Self.finishedLifetimeMs }
        return false
    }

    // MARK: Presence

    public mutating func connected(_ seat: Seat, now: Int) -> [Delivery] {
        // Back too late is lost, however late the host's timer is.
        advance(now: now) + setOnline(seat, true, now: now)
    }

    public mutating func disconnected(_ seat: Seat, now: Int) -> [Delivery] { setOnline(seat, false, now: now) }

    private mutating func setOnline(_ seat: Seat, _ value: Bool, now: Int) -> [Delivery] {
        let me = seat.rawValue
        guard me < tokens.count, !left[me], online[me] != value else { return [] }
        online[me] = value
        var since = awaySince ?? [nil, nil]
        since[me] = value ? nil : now
        awaySince = since
        guard hasGuest, !left[seat.other.rawValue] else { return [] }
        return [presence(of: seat, now: now)]
    }

    private func presence(of seat: Seat, now: Int) -> Delivery {
        Delivery(
            seat.other,
            .presence(
                color: color(of: seat), connected: online[seat.rawValue], awayMsLeft: awayMsLeft(seat, now: now)))
    }

    /// The minute of one or both players ran out at `time`.
    private mutating func abandon(at time: Int) -> [Delivery] {
        let gone = Seat.allCases.filter { awayDeadline($0) == time }
        // Both at the same moment happens after a server restart: nobody loses then.
        let winner = gone.count == 1 ? color(of: gone[0].other) : nil
        let reason: ManualReason = tellsAbsence ? .abandoned : winner == nil ? .agreedDraw : .resignation
        return finish(ManualResult(winner: winner, reason: reason), at: time)
    }

    // MARK: Changes

    private func newMatch(seed: UInt64) -> MatchState? {
        guard let rules = RulesLists.config(self.rules) else { return nil }
        var draft = augments == false ? DraftConfig.none : DraftConfig()
        draft.tierPatterns = [TierPattern([.silver, .gold, .prismatic], weight: 1)]
        return try? engine?.newMatch(MatchConfig(seed: MatchSeed(seed), rules: rules, clock: clock, draft: draft))
    }

    private mutating func start(at time: Int) -> [Delivery] {
        started = true
        turnAnchor = time
        draftAnchors = [time, time]
        // Whoever is already away gets the full minute from here.
        let away = Seat.allCases.filter { !online[$0.rawValue] }
        awaySince = Seat.allCases.map { away.contains($0) ? time : nil }
        return toBoth(.started(game: game)) + (tellsAbsence ? away.map { presence(of: $0, now: time) } : [])
    }

    /// Takes over a state with one more log entry, made by `actor`.
    private mutating func commit(_ next: MatchState, actor: PlayerColor, at time: Int) -> [Delivery] {
        guard let entry = next.log.last else { return [] }
        let stageBefore = state?.draft?.stage
        state = next
        if let draft = next.draft {
            if draft.stage == stageBefore {
                draftAnchors[actor.rawValue] = time
            } else {
                draftAnchors = [time, time]
            }
        } else {
            turnAnchor = time
        }
        var out = toBoth(
            .entry(
                game: game, index: next.log.count - 1, entry: entry,
                clocks: next.players.map { $0.clockMs ?? 0 }, fingerprint: next.fingerprint))
        // An offer lapses when the other side plays a move.
        if let offer = drawOffer, case .action(let color, let action, _) = entry, !action.isDraftAction,
            seat(of: color) != offer
        {
            drawOffer = nil
            out += toBoth(.drawDeclined(game: game))
        }
        if next.isOver {
            endedAt = time
            drawOffer = nil
        }
        return out
    }

    private mutating func finish(_ manual: ManualResult, at time: Int) -> [Delivery] {
        result = manual
        endedAt = time
        drawOffer = nil
        return toBoth(.ended(game: game, winner: manual.winner, reason: manual.reason))
    }

    private mutating func rematch(freshSeed: UInt64, now: Int) -> [Delivery] {
        let nextSeed = freshSeed == seed ? freshSeed &+ 1 : freshSeed
        guard let fresh = newMatch(seed: nextSeed) else { return [] }
        seed = nextSeed
        game += 1
        hostColor = hostColor.opponent
        state = fresh
        started = false
        result = nil
        endedAt = nil
        drawOffer = nil
        startBy = now + Self.startTimeoutMs
        ready = [false, false]
        counters = [0, 0]
        lastDrawOfferTurn = [nil, nil]
        rematchOffers = [false, false]
        return Seat.allCases.map { Delivery($0, .snapshot(snapshot(for: $0, state: fresh, now: now))) }
    }

    private mutating func leave(_ seat: Seat, at time: Int) -> [Delivery] {
        let inPlay = started && !isOver
        left[seat.rawValue] = true
        online[seat.rawValue] = false
        rematchOffers = [false, false]
        var out: [Delivery] = []
        if inPlay {
            out += finish(ManualResult(winner: color(of: seat.other), reason: .resignation), at: time)
        } else if !started {
            isCancelled = true
        }
        if hasGuest { out += toBoth(.opponentLeft) }
        return out
    }

    // MARK: Sending

    /// To every seat that is taken and has not left.
    private func toBoth(_ message: ServerMessage) -> [Delivery] {
        Seat.allCases.filter { $0.rawValue < tokens.count && !left[$0.rawValue] }.map { Delivery($0, message) }
    }

    private mutating func welcomeBack(_ seat: Seat, now: Int) -> [Delivery] {
        let presence = setOnline(seat, true, now: now)
        var out = [
            Delivery(
                seat,
                .seated(
                    roomID: id, token: tokens[seat.rawValue], code: code,
                    color: hasGuest ? color(of: seat) : nil))
        ]
        if hasGuest, let state { out.append(Delivery(seat, .snapshot(snapshot(for: seat, state: state, now: now)))) }
        return out + presence
    }

    private func snapshot(for seat: Seat, state: MatchState, now: Int) -> Snapshot {
        let colors = PlayerColor.allCases
        var thinking = [0, 0]
        if started, result == nil, !state.isOver {
            if let draft = state.draft {
                for color in colors where !draft[color].locked {
                    thinking[color.rawValue] = max(0, now - draftAnchors[color.rawValue])
                }
            } else {
                thinking[state.sideToMove.rawValue] = max(0, now - turnAnchor)
            }
        }
        return Snapshot(
            game: game, config: state.config, log: state.log, fingerprint: state.fingerprint,
            names: colors.map { names[self.seat(of: $0).rawValue] }, color: color(of: seat), started: started,
            thinkingMs: thinking, drawOffer: drawOffer.map { color(of: $0) },
            rematchOffers: colors.filter { rematchOffers[self.seat(of: $0).rawValue] },
            connected: colors.map { online[self.seat(of: $0).rawValue] }, result: result,
            lastCounter: counters[seat.rawValue], opponentLeft: left[seat.other.rawValue],
            awayMsLeft: tellsAbsence ? colors.map { awayMsLeft(self.seat(of: $0), now: now) } : nil,
            pictures: pictures.map { known in colors.map { known[self.seat(of: $0).rawValue] } })
    }
}
