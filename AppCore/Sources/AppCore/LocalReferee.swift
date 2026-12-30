// TEST SUPPORT ONLY: a referee in memory, for unit tests and UI tests. Real matches never use it.
// It runs a real `Room`, with a clock moved by hand, switches that drop either side, and an
// optional friend that plays scripted or random actions.

import Foundation
import ChessCore
import MatchLink

/// The other player, played by `LocalReferee` itself.
public struct LocalFriend: Sendable {
    public var name: String
    public var picture: ProfilePicture?
    /// Played first, in order; an action that is not legal when its turn comes is skipped.
    public var script: [Action]
    /// Afterwards, random legal actions; false leaves the friend waiting.
    public var playsRandomly: Bool
    public var acceptsDraw: Bool
    public var acceptsRematch: Bool

    public init(name: String = "Friend", picture: ProfilePicture? = nil, script: [Action] = [], playsRandomly: Bool = true,
                acceptsDraw: Bool = true, acceptsRematch: Bool = true) {
        self.name = name
        self.picture = picture
        self.script = script
        self.playsRandomly = playsRandomly
        self.acceptsDraw = acceptsDraw
        self.acceptsRematch = acceptsRematch
    }
}

/// What the friend does instead of its next move, for UI tests.
public enum LocalFriendEvent: Hashable, Sendable {
    case move, offerDraw, resign, leave, offerRematch
    /// The friend's phone drops off and stays away.
    case goAway
    /// This phone's link breaks and cannot come back for a few seconds.
    case dropYou
}

@MainActor
public final class LocalReferee {
    /// Milliseconds. Only `advance` moves it.
    public private(set) var now = 1_000_000
    public private(set) var room: Room?
    /// New connections fail at once.
    public var isUnreachable = false
    /// Messages are swallowed: no answer ever comes.
    public var isSilent = false
    /// The next message from a phone is refused with this.
    public var refuseNext: RefusalReason?
    /// Seats that cannot reconnect until removed.
    public var blocked: Set<Seat> = []
    /// Every message that reached the referee from a phone.
    public private(set) var received: [ClientMessage] = []
    /// Delivers by itself and lets the friend act, this many ms apart. Nil: call `run`.
    public var autoDelayMs: Int?
    /// With `autoDelayMs`: how long the friend takes to join, so the code screen can be seen.
    /// Nil joins at once.
    public var friendJoinDelayMs: Int?
    /// The friend's board takes this long.
    public var friendReadyDelayMs: Int?
    /// The friend drafts only this long after you have locked.
    public var friendDraftDelayMs: Int?
    /// The friend takes its turn only after this long.
    public var friendMoveDelayMs: Int?
    public var friendEvents: [LocalFriendEvent] = []
    static let dropMs = 5_000

    private var friendIsAway = false
    private var friendHolds = false
    private var friendDraftDue: Int?
    private var friendIsThinking = false

    private var friend: LocalFriend?
    private var friendSeat: Seat?
    private var friendReplica: Replica?
    private var friendReadyGame = 0
    private var hostPlaysWhite: Bool?
    private var dice: UInt64
    private let engine = ChessEngine()
    private var links: [Seat: LocalLink] = [:]
    private var inbound: [(link: LocalLink, message: ClientMessage?)] = []
    private var outbound: [(link: LocalLink, message: ServerMessage?)] = []
    private var pumpScheduled = false

    /// `hostPlaysWhite` nil = a coin from `seed`.
    public init(seed: UInt64 = 1, hostPlaysWhite: Bool? = nil, friend: LocalFriend? = nil) {
        dice = seed
        self.hostPlaysWhite = hostPlaysWhite
        self.friend = friend
    }

    public func makeLink() -> any OnlineLink { LocalLink(self) }

    // MARK: - Moving things along

    /// Hands the referee everything the phones have sent.
    public func receive() {
        while !inbound.isEmpty {
            let (link, message) = inbound.removeFirst()
            if let message { handle(message, from: link) } else { closed(link) }
        }
    }

    /// Hands the phones everything the referee has sent.
    public func deliver() {
        while !outbound.isEmpty {
            let (link, message) = outbound.removeFirst()
            guard !link.isClosed else { continue }
            if message == nil { link.isClosed = true }
            link.events?(message)
        }
    }

    public func run() {
        while !inbound.isEmpty || !outbound.isEmpty {
            receive()
            deliver()
        }
    }

    public func advance(ms: Int) {
        now += ms
        send(room?.advance(now: now) ?? [])
        schedulePump()
    }

    /// Time passes by itself, as on the real server. Without it a UI test's clocks stand still.
    public func runClock() {
        Task { @MainActor [weak self] in
            var last = ContinuousClock.now
            while true {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self else { return }
                let passed = Int((ContinuousClock.now - last) / .milliseconds(1))
                last += .milliseconds(passed)
                self.advance(ms: passed)
            }
        }
    }

    /// The connection of `seat` breaks; whatever is in flight either way is lost.
    public func drop(_ seat: Seat) {
        guard let link = links.removeValue(forKey: seat) else { return }
        inbound.removeAll { $0.link === link }
        outbound.removeAll { $0.link === link }
        if !link.isClosed {
            link.isClosed = true
            link.events?(nil)
        }
        send(room?.disconnected(seat, now: now) ?? [])
        schedulePump()
    }

    // MARK: - The friend

    /// The friend opens a room for the phone to join, and returns its code.
    public func friendCreates(_ timeControl: TimeControl) -> String {
        let opened = open(.create(versions: .current, name: friend?.name ?? "Friend", clock: timeControl.clock,
                                  picture: friend?.picture?.rawValue))
        if case .success(let deliveries) = opened {
            friendSeat = .host
            send(deliveries)
        }
        return room?.code ?? ""
    }

    /// The friend joins the room the phone created.
    public func friendJoins() {
        guard var joined = room else { return }
        let message = ClientMessage.join(versions: .current, code: joined.code, name: friend?.name ?? "Friend",
                                         picture: friend?.picture?.rawValue)
        guard case .success(let deliveries) = joined.join(message, token: hex(32), now: now) else { return }
        room = joined
        friendSeat = .guest
        send(deliveries)
        schedulePump()
    }

    /// Something the friend does outside the script: resign, offer a draw, leave.
    public func friendSends(_ message: ClientMessage) {
        guard let friendSeat else { return }
        handle(message, seat: friendSeat)
        schedulePump()
    }

    /// The friend does one thing, if there is anything to do.
    @discardableResult
    public func friendStep() -> Bool {
        guard !friendIsAway, let friend, let replica = friendReplica else { return false }
        let other = replica.color.opponent
        if replica.isOver {
            if let event = friendEvents.first, event == .leave || event == .offerRematch {
                friendEvents.removeFirst()
                friendSends(event == .leave ? .leave : .offerRematch(game: replica.game))
                return true
            }
            guard friend.acceptsRematch, replica.rematchOffers.contains(other),
                  !replica.rematchOffers.contains(replica.color) else { return false }
            friendSends(.offerRematch(game: replica.game))
        } else if !replica.started {
            guard friendReadyGame != replica.game else { return false }
            friendReadyGame = replica.game
            let ready = ClientMessage.ready(game: replica.game)
            guard let delay = friendReadyDelayMs else { friendSends(ready); return true }
            friendLater(delay) { $0.friendSends(ready) }
        } else if replica.drawOffer == other {
            friendSends(.answerDraw(game: replica.game, accept: friend.acceptsDraw))
        } else {
            guard !(friendHolds && replica.drawOffer == replica.color),
                  engine.actors(replica.state).contains(replica.color) else { return false }
            if replica.state.draft != nil, let delay = friendDraftDelayMs { return draftAfterYou(replica, delay) }
            if replica.state.draft == nil, let delay = friendMoveDelayMs { return moveLater(delay) }
            return takeTurn(replica)
        }
        return true
    }

    private func takeTurn(_ replica: Replica) -> Bool {
        if let event = friendEvents.first {
            friendEvents.removeFirst()
            return play(event, replica)
        }
        guard let action = friendAction(replica) else { return false }
        friendSends(replica.act(action))
        return true
    }

    private func moveLater(_ delay: Int) -> Bool {
        guard !friendIsThinking else { return false }
        friendIsThinking = true
        friendLater(delay) { referee in
            referee.friendIsThinking = false
            // The game may have ended while the friend was thinking.
            guard let current = referee.friendReplica, !current.isOver,
                  referee.engine.actors(current.state).contains(current.color) else { return }
            _ = referee.takeTurn(current)
        }
        return false
    }

    private func draftAfterYou(_ replica: Replica, _ delay: Int) -> Bool {
        guard room?.state?.draft?[replica.color.opponent].locked == true,
              friendDraftDue != replica.state.log.count else { return false }
        friendDraftDue = replica.state.log.count
        friendLater(delay) { referee in
            guard let current = referee.friendReplica else { return }
            referee.friendSends(current.act(.draftPick(slot: 0)))
        }
        return false
    }

    private func play(_ event: LocalFriendEvent, _ replica: Replica) -> Bool {
        switch event {
        case .move:
            guard let action = friendAction(replica) else { return false }
            friendSends(replica.act(action))
        case .offerDraw:
            friendHolds = true
            friendSends(.offerDraw(game: replica.game))
        case .resign: friendSends(.resign(game: replica.game))
        case .leave: friendSends(.leave)
        case .offerRematch: friendSends(.offerRematch(game: replica.game))
        case .goAway:
            guard let friendSeat else { return false }
            friendIsAway = true
            send(room?.disconnected(friendSeat, now: now) ?? [])
        case .dropYou:
            guard let friendSeat else { return false }
            blocked = [friendSeat.other]
            drop(friendSeat.other)
            friendLater(Self.dropMs) { $0.blocked = [] }
            return false
        }
        return true
    }

    private func friendLater(_ milliseconds: Int, _ then: @escaping @MainActor (LocalReferee) -> Void) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(milliseconds))
            guard let self else { return }
            then(self)
            self.schedulePump()
        }
    }

    private func friendAction(_ replica: Replica) -> Action? {
        let legal = engine.legalActions(replica.state, for: replica.color)
        while friend?.script.isEmpty == false {
            if let next = friend?.script.removeFirst(), legal.contains(next) { return next }
        }
        guard friend?.playsRandomly == true, !legal.isEmpty else { return nil }
        return legal[Int(random() % UInt64(legal.count))]
    }

    // MARK: - The referee

    fileprivate func enqueue(_ link: LocalLink, _ message: ClientMessage?) {
        inbound.append((link, message))
        schedulePump()
    }

    fileprivate func refuseConnection(_ link: LocalLink) {
        outbound.append((link, nil))
        schedulePump()
    }

    private func handle(_ message: ClientMessage, from link: LocalLink) {
        guard !isSilent else { return }
        received.append(message)
        if let reason = refuseNext {
            refuseNext = nil
            return refuse(link, reason)
        }
        if let seat = link.seat {
            // A replaced connection is no longer heard.
            if links[seat] === link { handle(message, seat: seat) }
            return
        }
        switch message {
        case .create:
            switch open(message) {
            case .success(let deliveries):
                attach(link, to: .host)
                send(deliveries)
                if friend != nil, autoDelayMs != nil { scheduleFriendJoin() }
            case .failure(let reason):
                refuse(link, reason)
            }
        case .join:
            guard var joined = room else { return refuse(link, .unknownCode) }
            switch joined.join(message, token: hex(32), now: now) {
            case .success(let deliveries):
                room = joined
                attach(link, to: .guest)
                send(deliveries)
            case .failure(let reason):
                refuse(link, reason)
            }
        case .resume:
            guard var resumed = room else { return refuse(link, .badToken) }
            switch resumed.resume(message, now: now) {
            case .success(let result):
                guard !blocked.contains(result.seat) else { return outbound.append((link, nil)) }
                room = resumed
                attach(link, to: result.seat)
                send(result.deliveries)
            case .failure(let reason):
                refuse(link, reason)
            }
        case .ready, .act, .resign, .offerDraw, .answerDraw, .offerRematch, .leave:
            refuse(link, .badRequest)
        }
    }

    private func handle(_ message: ClientMessage, seat: Seat) {
        guard var changed = room else { return }
        let deliveries = changed.handle(message, from: seat, now: now, freshSeed: random())
        room = changed
        send(deliveries)
    }

    private func open(_ message: ClientMessage) -> Result<[Delivery], RefusalReason> {
        let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
        let code = String((0..<8).map { _ in alphabet[Int(random() % UInt64(alphabet.count))] })
        let white = hostPlaysWhite ?? (random() & 1 == 0)
        let opened = Room.open(
            message, roomID: hex(32), code: code, token: hex(32), seed: random(), hostPlaysWhite: white, now: now)
        return opened.map { result in
            room = result.room
            links = [:]
            friendSeat = nil
            friendReplica = nil
            return result.deliveries
        }
    }

    private func refuse(_ link: LocalLink, _ reason: RefusalReason) {
        outbound.append((link, .refused(reason)))
        // Like the server: a refused first message ends the connection.
        if link.seat == nil { outbound.append((link, nil)) }
    }

    private func attach(_ link: LocalLink, to seat: Seat) {
        if let old = links[seat], old !== link { outbound.append((old, nil)) }
        link.seat = seat
        links[seat] = link
    }

    private func closed(_ link: LocalLink) {
        guard let seat = link.seat, links[seat] === link else { return }
        links[seat] = nil
        send(room?.disconnected(seat, now: now) ?? [])
    }

    private func send(_ deliveries: [Delivery]) {
        for delivery in deliveries {
            if delivery.seat == friendSeat {
                friendHears(delivery.message)
            } else if let link = links[delivery.seat] {
                outbound.append((link, delivery.message))
            }
        }
    }

    private func friendHears(_ message: ServerMessage) {
        if case .snapshot(let snapshot) = message {
            friendReplica = try? Replica(snapshot: snapshot)
        } else {
            friendReplica?.receive(message)
        }
    }

    private func scheduleFriendJoin() {
        guard let delay = friendJoinDelayMs else { return friendJoins() }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(delay))
            self?.friendJoins()
        }
    }

    private func schedulePump() {
        guard let delay = autoDelayMs, !pumpScheduled else { return }
        pumpScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(delay))
            guard let self else { return }
            self.pumpScheduled = false
            self.run()
            if self.friendStep() { self.schedulePump() }
        }
    }

    // MARK: - Randomness (SplitMix64)

    private func random() -> UInt64 {
        dice &+= 0x9E37_79B9_7F4A_7C15
        var z = dice
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    private func hex(_ count: Int) -> String {
        let digits = Array("0123456789abcdef")
        return String((0..<count).map { _ in digits[Int(random() % 16)] })
    }
}

private final class LocalLink: OnlineLink {
    weak var referee: LocalReferee?
    var events: (@MainActor (ServerMessage?) -> Void)?
    var seat: Seat?
    var isClosed = false

    init(_ referee: LocalReferee) { self.referee = referee }

    func connect(_ receive: @escaping @MainActor (ServerMessage?) -> Void) {
        events = receive
        if referee?.isUnreachable != false { referee?.refuseConnection(self) }
    }

    func send(_ message: ClientMessage) {
        guard !isClosed, referee?.isUnreachable == false else { return }
        referee?.enqueue(self, message)
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        referee?.enqueue(self, nil)
    }
}
