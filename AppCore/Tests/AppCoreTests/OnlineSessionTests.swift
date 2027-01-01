import Foundation
import XCTest
import ChessCore
import MatchLink
@testable import AppCore

// MARK: - Fixtures

/// One referee and one driven clock for the phones' own waits.
@MainActor
private final class Harness {
    let referee: LocalReferee
    private(set) var time = 0
    /// What the phones' own clocks show.
    var date: Date { Date(timeIntervalSince1970: 1_000_000 + Double(time) / 1000) }
    private var timers: [(due: Int, run: @MainActor () -> Void)] = []
    /// Every wait the phones asked for, except the answer timeout.
    private(set) var retryWaits: [Int] = []

    init(seed: UInt64 = 1, hostPlaysWhite: Bool? = true, friend: LocalFriend? = nil) {
        referee = LocalReferee(seed: seed, hostPlaysWhite: hostPlaysWhite, friend: friend)
    }

    func session(_ seats: SavedSeatStore = SavedSeatStore(fileURL: nil),
                 link: (@MainActor () -> any OnlineLink)? = nil) -> OnlineSession {
        let referee = referee
        return OnlineSession(
            settings: settings(), seats: seats, now: { [unowned self] in date },
            wait: { [unowned self] ms, then in
                if ms != OnlineSession.answerTimeoutMs { retryWaits.append(ms) }
                timers.append((time + ms, then))
            },
            link: link ?? { referee.makeLink() })
    }

    func advance(_ ms: Int) {
        time += ms
        referee.advance(ms: ms)
        let due = timers.filter { $0.due <= time }
        timers.removeAll { $0.due <= time }
        for timer in due { timer.run() }
        referee.run()
    }

    /// The app was killed: its connection is gone and none of its timers fire.
    func kill(_ seat: Seat) {
        referee.drop(seat)
        timers = []
        referee.run()
    }

    /// Host and guest, both boards ready.
    func match(_ time: TimeControl = .blitz3, hostSeats: SavedSeatStore = SavedSeatStore(fileURL: nil),
               guestSeats: SavedSeatStore = SavedSeatStore(fileURL: nil)) -> (OnlineSession, OnlineSession) {
        let host = session(hostSeats)
        let guest = session(guestSeats)
        host.create(name: "Rowan", timeControl: time)
        referee.run()
        guest.join(code: referee.room?.code ?? "", name: "Morgan")
        referee.run()
        host.boardReady()
        guest.boardReady()
        referee.run()
        return (host, guest)
    }

    var state: MatchState { referee.room!.state! }

    /// The session whose color may act next (the first one, in a draft with both open).
    func actor(_ sessions: [OnlineSession]) -> OnlineSession {
        let color = ChessEngine().actors(state)[0]
        return sessions.first { $0.controller!.setup.humanColor == color }!
    }

    /// Submits the first legal action of the actor and delivers it.
    @discardableResult
    func step(_ sessions: [OnlineSession]) -> Action {
        let session = actor(sessions)
        let action = firstLegal(session.controller!)
        session.controller!.submit(action)
        referee.run()
        return action
    }

    func playUntilTurn(_ sessions: [OnlineSession]) {
        while state.phase != .play { step(sessions) }
    }
}

@MainActor
private func firstLegal(_ c: MatchController) -> Action {
    let legal = ChessEngine().legalActions(c.state, for: c.setup.humanColor)
    return legal.first { if case .draftReroll = $0 { false } else { true } }!
}

private func seatFile() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("seat-\(UUID().uuidString).json")
}

@MainActor
private func acts(_ referee: LocalReferee) -> Int {
    referee.received.count { if case .act = $0 { true } else { false } }
}

/// The shipping catalog has no activated ability.
private struct SwapAbility: AugmentBehavior {
    static let id: AugmentID = "test.swapAbility"
    var definition = AugmentDefinition(
        id: SwapAbility.id, name: "Swap", tier: .gold, archetype: .tempoEconomy, summary: "test augment")
    func abilities(owner: PlayerColor, state: MatchState, engine: ChessEngine) -> [AbilityActivation] {
        [AbilityActivation(source: Self.id)]
    }
}

/// A link the test feeds by hand.
private final class StubLink: OnlineLink {
    var events: (@MainActor (ServerMessage?) -> Void)?
    var sent: [ClientMessage] = []
    func connect(_ receive: @escaping @MainActor (ServerMessage?) -> Void) { events = receive }
    func send(_ message: ClientMessage) { sent.append(message) }
    func close() {}
}

// MARK: - Playing

@MainActor
final class OnlineMatchTests: XCTestCase {
    func testCreateJoinAndStart() {
        let h = Harness()
        let host = h.session(), guest = h.session()
        host.create(name: "Rowan", timeControl: .blitz5)
        XCTAssertEqual(host.phase, .connecting)
        h.referee.run()
        let code = h.referee.room!.code
        XCTAssertEqual(host.phase, .waitingForFriend(code: OnlineCode.display(code)))
        XCTAssertNotNil(host.savedMatch)
        XCTAssertNil(host.controller)

        guest.join(code: " \(code.prefix(4).lowercased())-\(code.suffix(4)) ", name: "Morgan")
        h.referee.run()
        XCTAssertEqual(host.phase, .loading)
        XCTAssertEqual(guest.phase, .loading)
        XCTAssertEqual(host.friend, .here)
        XCTAssertEqual(host.savedMatch?.friendName, "Morgan")
        XCTAssertEqual(guest.savedMatch?.friendName, "Rowan")
        let c = guest.controller!
        XCTAssertEqual(c.setup.opponentKind, .remote)
        XCTAssertEqual(c.setup.playerName, "Morgan")
        XCTAssertEqual(c.setup.opponentName, "Rowan")
        XCTAssertEqual(c.setup.timeControl, .blitz5)
        XCTAssertEqual(c.setup.humanColor, .black)
        XCTAssertFalse(c.isPassAndPlay)
        XCTAssertFalse(c.isHumanTurn)
        XCTAssertFalse(c.setup.rematch(swapSides: true).isRemote)

        host.boardReady()
        h.referee.run()
        XCTAssertEqual(host.phase, .loading)
        guest.boardReady()
        h.referee.run()
        XCTAssertEqual(host.phase, .playing)
        XCTAssertEqual(guest.phase, .playing)
    }

    func testThirtyRandomMatchesStayInStep() {
        var finished = 0
        var drafted = 0
        for seed in 1...30 as ClosedRange<UInt64> {
            let h = Harness(seed: seed, hostPlaysWhite: nil)
            let (host, guest) = h.match()
            var dice = SeededDice(seed: seed)
            var steps = 0
            while !h.state.isOver, steps < 80 {
                let color = ChessEngine().actors(h.state).randomElement(using: &dice)!
                let session = [host, guest].first { $0.controller!.setup.humanColor == color }!
                let c = session.controller!
                let action = ChessEngine().legalActions(h.state, for: color).randomElement(using: &dice)!
                if h.state.draft != nil { drafted += 1 }
                let before = c.state
                c.submit(action)
                XCTAssertEqual(c.state, before, "nothing moves before the referee answers")
                XCTAssertTrue(c.awaitingReferee)
                h.advance(50)
                XCTAssertFalse(c.awaitingReferee)
                for phone in [host.controller!, guest.controller!] {
                    let me = phone.setup.humanColor
                    XCTAssertEqual(phone.state, h.state, "seed \(seed) step \(steps)")
                    XCTAssertEqual(phone.viewerColor, me)
                    XCTAssertEqual(phone.activeHumanColor, me)
                    XCTAssertEqual(phone.projection.draft, phone.engine.projection(phone.state, viewer: me).draft)
                    XCTAssertFalse(phone.needsBotAction)
                }
                steps += 1
            }
            if h.state.isOver {
                finished += 1
                XCTAssertEqual(host.phase, .finished)
                XCTAssertEqual(guest.phase, .finished)
            }
        }
        XCTAssertGreaterThan(drafted, 30)
        XCTAssertGreaterThan(finished, 0)
    }

    func testCheckmateEndsTheMatchForBothSeats() throws {
        // White's card here, Quick Castling, is no way out of this mate; most Silver cards are.
        let h = Harness(seed: 12)
        let (host, guest) = h.match()
        h.playUntilTurn([host, guest])
        XCTAssertEqual(h.state.rules, RuleConfig.forRules(3))
        for (session, from, to) in [(host, "f2", "f3"), (guest, "e7", "e5"), (host, "g2", "g4"), (guest, "d8", "h4")] {
            tapMove(session.controller!, from, to)
            h.referee.run()
        }
        for (session, result) in [(host, MatchResult.loss), (guest, .win)] {
            let c = try XCTUnwrap(session.controller)
            XCTAssertEqual(session.phase, .finished)
            XCTAssertEqual(c.endReason, .checkmate)
            XCTAssertEqual(c.matchResult, result)
            XCTAssertEqual(c.kingFall?.square, .named("e1"))
        }
    }

    func testInputLocksWhileWaitingAndADoubleTapSendsOneAction() {
        let h = Harness()
        let (host, guest) = h.match()
        h.playUntilTurn([host, guest])
        let c = host.controller!
        let sent = acts(h.referee), sequence = c.moveSequence
        XCTAssertTrue(c.isHumanTurn)
        XCTAssertFalse(guest.controller!.isHumanTurn)
        tapMove(c, "e2", "e4")
        XCTAssertTrue(c.awaitingReferee)
        XCTAssertFalse(c.isHumanTurn)
        tapMove(c, "d2", "d4")
        h.referee.run()
        XCTAssertEqual(acts(h.referee), sent + 1)
        for phone in [c, guest.controller!] {
            XCTAssertEqual(phone.lastActionMover, .white)
            XCTAssertFalse(phone.lastStepEvents.isEmpty)
            XCTAssertFalse(phone.lastGivesCheck)
        }
        XCTAssertEqual(c.moveSequence, sequence + 1)
        XCTAssertFalse(c.needsBotAction)
        XCTAssertFalse(guest.controller!.needsBotAction)
    }

    func testDraftWaitingTimersAndTimeout() {
        let h = Harness()
        let (host, guest) = h.match()
        let c = host.controller!, other = guest.controller!
        XCTAssertNotNil(c.state.draft, "the ladder starts with a draft")
        let limit = c.state.rules.draftTimeLimitMs
        c.tick(elapsedMs: 1000)
        XCTAssertEqual(c.liveDraftRemainingMs, limit - 1000)
        XCTAssertEqual(c.friendDraftRemainingMs, limit - 1000)
        c.setPaused(true)
        XCTAssertFalse(c.isPaused)

        c.pickDraft(slot: 0)
        XCTAssertTrue(c.awaitingReferee)
        XCTAssertNil(other.state.draft.map { $0[.white].pick } ?? nil)
        h.referee.run()
        XCTAssertFalse(c.awaitingReferee)
        XCTAssertTrue(c.waitingForFriendDraft)
        XCTAssertFalse(other.waitingForFriendDraft)
        XCTAssertNil(c.activeDraftView)
        XCTAssertNotNil(other.activeDraftView)
        XCTAssertEqual(other.projection.draft?.opponentLocked, true)
        // The locked pick stays on screen until the friend has chosen too.
        XCTAssertEqual(c.draftOnScreen?.locked, true)
        XCTAssertTrue(c.draftPickHeld)
        XCTAssertEqual(other.draftOnScreen?.locked, false)
        XCTAssertFalse(other.draftPickHeld)

        c.tick(elapsedMs: limit * 2)
        XCTAssertEqual(c.friendDraftRemainingMs, 0)
        XCTAssertNotNil(c.state.draft, "a phone never picks for the friend")
        XCTAssertNil(other.lastAutoPickedAugment)
        h.advance(limit + 1000)
        XCTAssertNil(c.state.draft)
        XCTAssertNotNil(other.lastAutoPickedAugment)
        XCTAssertNil(c.lastAutoPickedAugment)
        XCTAssertEqual(other.state, h.state)
    }

    func testDisplayClocksNeverFlagAndAreCorrected() {
        let h = Harness()
        let (host, guest) = h.match()
        h.playUntilTurn([host, guest])
        let c = host.controller!
        let full = c.liveClockMs(for: .white)!
        h.advance(5000)
        c.tick(elapsedMs: 10 * 60_000)
        XCTAssertEqual(c.liveClockMs(for: .white), 0)
        XCTAssertFalse(c.isFinished)
        h.step([host, guest])
        XCTAssertEqual(c.liveClockMs(for: .white), h.state[player: .white].clockMs)
        XCTAssertLessThan(c.liveClockMs(for: .white)!, full)
        XCTAssertEqual(c.liveClockMs(for: .black), h.state[player: .black].clockMs)

        h.advance(7000)
        h.referee.drop(.host)
        h.advance(500)
        XCTAssertEqual(host.connection, .connected)
        XCTAssertEqual(c.liveClockMs(for: .black), h.state[player: .black].clockMs! - 7500)
    }

    func testPlayingBlack() {
        let h = Harness()
        let (host, guest) = h.match()
        h.playUntilTurn([host, guest])
        let c = guest.controller!
        XCTAssertEqual(c.setup.humanColor, .black)
        XCTAssertEqual(c.viewerColor, .black)
        XCTAssertEqual(c.bottomColor, .black)
        c.tapSquare(.named("e7"))
        XCTAssertNil(c.selectedSquare, "not your turn yet")
        h.step([host, guest])
        c.tapSquare(.named("e7"))
        XCTAssertEqual(c.selectedSquare, .named("e7"))
        XCTAssertFalse(c.moveHints.isEmpty)
        c.tapSquare(.named("e5"))
        h.referee.run()
        XCTAssertEqual(c.state, h.state)
        host.resign()
        h.referee.run()
        XCTAssertEqual(c.matchResult, .win)
        XCTAssertEqual(host.controller!.matchResult, .loss)
    }

    func testSpecialMovesAreOneActionEach() {
        let h = Harness()
        let seats = SavedSeatStore(fileURL: nil)
        let (host, _) = h.match(hostSeats: seats)
        let base = host.controller!
        var replica = try! Replica(snapshot: snapshot(of: h, token: seats.seat!.token))
        _ = replica.receive(.started(game: 1))

        let engine = ChessEngine(catalog: AugmentCatalog.standard.adding([SwapAbility()]))
        func phone(fen: String, settings s: GameSettings = settings(), prepare: (MatchController) -> Void = { _ in })
            -> (MatchController, () -> [Action]) {
            var sent: [Action] = []
            let output = RemoteOutput(play: { sent.append($0) }, resign: {}, offerDraw: {})
            let c = MatchController(replica: replica, recordID: UUID(), settings: s, output: output, engine: engine)
            var config = base.state.config
            config.startFEN = fen
            config.draft = .none
            c.state = try! c.engine.newMatch(config)
            c.refereeStarted = true
            prepare(c)
            c.refreshProjection()
            return (c, { sent })
        }

        let (promo, promoSent) = phone(fen: promotionFEN, settings: settings(autoQueen: false))
        tapMove(promo, "a7", "a8")
        XCTAssertNotNil(promo.pendingPromotion)
        promo.choosePromotion(.knight)
        XCTAssertEqual(promoSent().count, 1)
        XCTAssertEqual(promoSent().first?.steps.first?.promotion, .knight)
        XCTAssertTrue(promo.awaitingReferee)

        let (confirm, confirmSent) = phone(fen: captureFEN, settings: settings(confirm: true))
        tapMove(confirm, "e4", "d5")
        XCTAssertEqual(confirmSent().count, 0)
        confirm.confirmPendingMove()
        confirm.confirmPendingMove()
        XCTAssertEqual(confirmSent().count, 1)

        let twinFEN = "4k3/8/8/8/8/8/3PP3/4K3 w - - 0 1"
        let (twin, twinSent) = phone(fen: twinFEN) { c in
            c.state[player: .white].augments = [OwnedAugment(id: TwinStep.id, stage: 0)]
            c.state.updateAugment(TwinStep.id, owner: .white) { $0.usesRemaining = 1 }
        }
        twin.beginTwinStep()
        tapMove(twin, "e2", "e3")
        XCTAssertEqual(twinSent().count, 0)
        tapMove(twin, "d2", "d3")
        XCTAssertEqual(twinSent().count, 1)
        XCTAssertEqual(twinSent().first?.steps.count, 2)

        let (ability, abilitySent) = phone(fen: twinFEN) { c in
            c.state[player: .white].augments = [OwnedAugment(id: SwapAbility.id, stage: 0)]
        }
        ability.activateAbility(AbilityActivation(source: TwinStep.id))
        XCTAssertEqual(abilitySent().count, 0, "an illegal action is never sent")
        let swap = AbilityActivation(source: SwapAbility.id)
        ability.activateAbility(swap)
        ability.activateAbility(swap)
        XCTAssertEqual(abilitySent(), [.ability(swap)])
        XCTAssertTrue(ability.awaitingReferee)
    }

    private func snapshot(of h: Harness, token: String) -> Snapshot {
        var room = h.referee.room!
        let resume = ClientMessage.resume(versions: .current, roomID: room.id, token: token)
        guard case .success(let result) = room.resume(resume, now: h.referee.now) else {
            fatalError("resume failed")
        }
        for delivery in result.deliveries {
            if case .snapshot(let snapshot) = delivery.message { return snapshot }
        }
        fatalError("no snapshot")
    }

    // MARK: Ending

    func testResignAndDraws() {
        let h = Harness()
        let (host, guest) = h.match()
        let c = host.controller!
        h.playUntilTurn([host, guest])

        c.agreeDraw()
        XCTAssertFalse(c.isFinished)
        h.referee.run()
        XCTAssertEqual(host.draw, .offeredByYou)
        XCTAssertEqual(guest.draw, .offeredByFriend)
        guest.answerDraw(false)
        h.referee.run()
        XCTAssertEqual(host.draw, .declined)
        XCTAssertEqual(guest.draw, .none)
        XCTAssertFalse(host.canOfferDraw, "one offer a turn")

        h.step([host, guest])
        XCTAssertEqual(host.draw, .none)
        guest.offerDraw()
        h.referee.run()
        XCTAssertEqual(host.draw, .offeredByFriend)
        h.step([host, guest])
        h.step([host, guest])
        XCTAssertEqual(host.draw, .none, "playing on turns an offer down")
        XCTAssertEqual(guest.draw, .declined)

        h.playUntilTurn([host, guest])
        host.offerDraw()
        h.referee.run()
        guest.answerDraw(true)
        h.referee.run()
        XCTAssertEqual(host.phase, .finished)
        XCTAssertEqual(c.matchResult, .draw)
        XCTAssertEqual(c.endReason, .drawAgreed)
        XCTAssertEqual(guest.controller!.matchResult, .draw)
    }

    func testResignGoesThroughTheReferee() {
        let h = Harness()
        let (host, guest) = h.match()
        host.controller!.resign()
        XCTAssertFalse(host.controller!.isFinished)
        h.referee.run()
        XCTAssertEqual(host.phase, .finished)
        XCTAssertEqual(host.controller!.matchResult, .loss)
        XCTAssertEqual(guest.controller!.matchResult, .win)
        XCTAssertEqual(guest.controller!.endReason, .resignation)
    }

    func testResignWhileDisconnectedIsSentAfterRejoin() {
        let h = Harness()
        let (host, guest) = h.match()
        h.referee.drop(.host)
        host.resign()
        h.advance(500)
        XCTAssertEqual(host.phase, .finished)
        XCTAssertEqual(guest.controller!.matchResult, .win)
    }

    /// Leave keeps the seat for a minute. Too late: a loss for the one who left, a win for the friend.
    func testLeaveAndFriendLeft() {
        let h = Harness()
        let (host, guest) = h.match(.rapid10)
        h.playUntilTurn([host, guest])
        let store = AppStore(fileURL: nil)
        let left = host.leave()
        XCTAssertNotNil(left)
        XCTAssertNil(left?.matchResult, "the phone does not decide the loss")
        XCTAssertNil(left?.recordIfFinished(into: store))
        XCTAssertEqual(host.phase, .idle)
        XCTAssertNil(host.controller)
        XCTAssertEqual(host.savedMatch?.friendName, "Morgan")
        XCTAssertEqual(host.savedMatch?.backBy, h.date.addingTimeInterval(60))
        h.referee.run()
        XCTAssertFalse(h.referee.received.contains { message in
            switch message {
            case .leave, .resign: true
            default: false
            }
        })
        XCTAssertEqual(guest.phase, .playing)
        XCTAssertEqual(guest.friend, .away)
        XCTAssertEqual(guest.friendBackBy, h.date.addingTimeInterval(60))

        h.advance(59_999)
        XCTAssertEqual(guest.phase, .playing)
        h.advance(1)
        XCTAssertEqual(guest.phase, .finished)
        XCTAssertEqual(guest.controller!.matchResult, .win)
        XCTAssertEqual(guest.controller!.endReason, .abandoned)
        XCTAssertNil(guest.friendBackBy)
        XCTAssertTrue(store.matches.isEmpty)
        XCTAssertNotNil(host.savedMatch, "the result is still to be fetched")

        host.rejoin()
        h.referee.run()
        XCTAssertEqual(host.phase, .finished)
        XCTAssertEqual(host.controller!.matchResult, .loss)
        XCTAssertEqual(host.controller!.endReason, .abandoned)
        host.leave()
        XCTAssertNotNil(host.savedMatch, "not in History yet")
        host.rejoin()
        h.referee.run()
        XCTAssertEqual(host.controller!.recordIfFinished(into: store)?.result, .loss)
        host.leave()
        XCTAssertNil(host.savedMatch)
        XCTAssertEqual(store.matches.count, 1)
        h.referee.run()
        XCTAssertEqual(guest.friend, .left)
        XCTAssertEqual(guest.rematch, .friendLeft)
        guest.offerRematch()
        h.referee.run()
        XCTAssertEqual(guest.rematch, .friendLeft)
    }

    func testBackWithinTheMinuteGoesOnAndTheNextAbsenceGetsAFullOne() {
        let h = Harness()
        let (host, guest) = h.match(.rapid10)
        h.playUntilTurn([host, guest])
        for _ in 0..<2 {
            host.stepAway()
            h.referee.run()
            XCTAssertEqual(host.phase, .idle)
            h.advance(59_999)
            host.rejoin()
            h.referee.run()
            XCTAssertEqual(host.phase, .playing)
            XCTAssertEqual(host.controller!.state, h.state)
            XCTAssertNil(host.savedMatch?.backBy)
            XCTAssertEqual(guest.friend, .here)
            XCTAssertNil(guest.friendBackBy)
        }
        h.advance(100_000)
        XCTAssertEqual(host.phase, .playing, "a player who is there never loses by absence")
        XCTAssertEqual(guest.phase, .playing)
        h.step([host, guest])
        XCTAssertEqual(guest.controller!.state, h.state)
    }

    func testALostLinkThatComesBackLeavesNoMinuteBehind() {
        let h = Harness()
        let (host, guest) = h.match(.rapid10)
        h.playUntilTurn([host, guest])
        h.referee.drop(.host)
        XCTAssertNotNil(host.savedMatch?.backBy)
        h.advance(500)
        XCTAssertEqual(host.connection, .connected)
        XCTAssertNil(host.savedMatch?.backBy)
        h.advance(120_000)
        XCTAssertEqual(host.phase, .playing)
        XCTAssertEqual(guest.phase, .playing)
    }

    /// The minute starts when the link is lost, not again with every failed attempt or new launch.
    func testTheShownMinuteDoesNotStartAgain() {
        let h = Harness()
        let file = seatFile()
        let (host, _) = h.match(.rapid10, hostSeats: SavedSeatStore(fileURL: file))
        let end = h.date.addingTimeInterval(60)
        h.referee.blocked = [.host]
        h.referee.drop(.host)
        for _ in 0..<5 { h.advance(4_000) }
        XCTAssertEqual(host.savedMatch?.backBy, end)
        h.kill(.host)
        let again = h.session(SavedSeatStore(fileURL: file))
        XCTAssertEqual(again.savedMatch?.backBy, end)
        again.rejoin()
        h.referee.run()
        XCTAssertEqual(again.savedMatch?.backBy, end)
        h.referee.blocked = []
        h.advance(500)
        XCTAssertEqual(again.phase, .playing)
        XCTAssertNil(again.savedMatch?.backBy)
    }

    func testLeavingFromTheCardLosesAtOnceAndIsRecordedWhenTheRefereeAnswers() {
        for (away, reason) in [(5_000, EndReason.resignation), (90_000, .abandoned)] {
            let h = Harness()
            let (host, guest) = h.match(.rapid10)
            h.playUntilTurn([host, guest])
            let store = AppStore(fileURL: nil)
            host.stepAway()
            h.referee.run()
            h.advance(away)
            var answers = 0
            XCTAssertNil(host.leave { match in
                answers += 1
                match.recordIfFinished(into: store)
            })
            XCTAssertNil(host.savedMatch, "a new game can start at once")
            XCTAssertTrue(store.matches.isEmpty)
            h.referee.run()
            h.advance(OnlineSession.answerTimeoutMs)
            XCTAssertEqual(answers, 1)
            XCTAssertEqual(store.matches.map(\.result), [.loss])
            XCTAssertEqual(store.matches.first?.endReason, reason)
            XCTAssertEqual(guest.phase, .finished)
            XCTAssertEqual(guest.controller!.matchResult, .win)
            XCTAssertEqual(guest.controller!.endReason, reason)
            XCTAssertEqual(guest.friend, .left)
        }
    }

    func testAGoneRoomKeepsTheResultOnScreen() {
        let h = Harness()
        let (host, _) = h.match()
        host.resign()
        h.referee.run()
        h.referee.drop(.host)
        h.referee.refuseNext = .roomClosed
        h.advance(500)
        for _ in 0..<2 {
            XCTAssertEqual(host.phase, .finished)
            XCTAssertEqual(host.rematch, .friendLeft)
            XCTAssertNil(host.savedMatch)
            XCTAssertNil(host.connection)
            host.enteredBackground()
            host.enteredForeground()
            h.referee.run()
        }
    }

    func testFriendCancelsBeforeTheStart() {
        let h = Harness()
        let host = h.session(), guest = h.session()
        host.create(name: "Rowan", timeControl: .blitz3)
        h.referee.run()
        guest.join(code: h.referee.room!.code, name: "Morgan")
        h.referee.run()
        host.cancel()
        h.referee.run()
        XCTAssertEqual(guest.phase, .failed(.matchGone))
        XCTAssertNil(guest.savedMatch)
    }

    func testTheRefereeRunsByItselfForUITests() async throws {
        let referee = LocalReferee(hostPlaysWhite: false, friend: LocalFriend())
        referee.autoDelayMs = 1
        let session = OnlineSession(
            settings: settings(), seats: SavedSeatStore(fileURL: nil), link: { referee.makeLink() })
        session.create(name: "Rowan", timeControl: .blitz3)
        for _ in 0..<1000 where session.controller == nil { try await Task.sleep(for: .milliseconds(2)) }
        session.boardReady()
        for _ in 0..<1000 where session.controller?.state.log.isEmpty != false {
            try await Task.sleep(for: .milliseconds(2))
        }
        XCTAssertEqual(session.phase, .playing)
        XCTAssertFalse(session.controller?.state.log.isEmpty ?? true)
    }

    func testCancelWhileWaitingClosesTheRoom() {
        let h = Harness()
        let host = h.session(), guest = h.session()
        host.create(name: "Rowan", timeControl: .blitz3)
        h.referee.run()
        let code = h.referee.room!.code
        host.cancel()
        h.referee.run()
        XCTAssertEqual(host.phase, .idle)
        XCTAssertNil(host.savedMatch)
        guest.join(code: code, name: "Morgan")
        h.referee.run()
        guard case .failed = guest.phase else { return XCTFail("\(guest.phase)") }
    }

    func testRematchTwiceSwapsSidesAndRecordsEachGame() {
        let h = Harness()
        let (host, guest) = h.match()
        let store = AppStore(fileURL: nil)
        var setups: Set<UUID> = []
        for game in 1...3 {
            let c = host.controller!
            XCTAssertEqual(c.setup.humanColor, game == 2 ? .black : .white)
            XCTAssertTrue(setups.insert(c.setup.id).inserted)
            host.resign()
            h.referee.run()
            let record = c.recordIfFinished(into: store)
            XCTAssertEqual(record?.online, true)
            XCTAssertEqual(store.matches.count, game)
            guard game < 3 else { break }
            host.offerRematch()
            h.referee.run()
            XCTAssertEqual(host.rematch, .offeredByYou)
            XCTAssertEqual(guest.rematch, .offeredByFriend)
            guest.offerRematch()
            h.referee.run()
            XCTAssertEqual(host.phase, .loading)
            XCTAssertEqual(host.rematch, .none)
            host.boardReady()
            guest.boardReady()
            h.referee.run()
            XCTAssertEqual(host.phase, .playing)
        }
    }

    func testAScriptedFriendPlaysByItself() {
        let h = Harness(friend: LocalFriend(playsRandomly: true))
        let host = h.session()
        host.create(name: "Rowan", timeControl: .blitz3)
        h.referee.run()
        h.referee.friendJoins()
        h.referee.run()
        host.boardReady()
        while h.referee.friendStep() { h.referee.run() }
        h.referee.run()
        XCTAssertEqual(host.phase, .playing)
        for _ in 0..<6 {
            while h.referee.friendStep() { h.referee.run() }
            guard let c = host.controller, ChessEngine().actors(c.state).contains(.white) else { break }
            c.submit(firstLegal(c))
            h.referee.run()
        }
        XCTAssertEqual(host.controller!.state, h.state)
        XCTAssertGreaterThan(h.state.log.count, 6)
    }

    func testJoiningAScriptedFriendsRoom() {
        let h = Harness(friend: LocalFriend(playsRandomly: false))
        let code = h.referee.friendCreates(.rapid10)
        let guest = h.session()
        guest.join(code: code, name: "Rowan")
        h.referee.run()
        XCTAssertEqual(guest.phase, .loading)
        XCTAssertEqual(guest.controller?.setup.opponentName, "Friend")
    }
}

// MARK: - Dropping, rejoining, failing

@MainActor
final class OnlineConnectionTests: XCTestCase {
    /// `inDraft`: a draft pick, otherwise a move. `heard`: the referee had the action when the link broke.
    private func dropBeforeEntry(inDraft: Bool, heard: Bool, line: UInt = #line) {
        let h = Harness()
        let (host, guest) = h.match()
        if !inDraft { h.playUntilTurn([host, guest]) }
        XCTAssertEqual(h.state.draft != nil, inDraft, line: line)
        let c = host.controller!
        let sent = acts(h.referee), count = h.state.log.count
        c.submit(firstLegal(c))
        if heard { h.referee.receive() }
        h.referee.drop(.host)
        XCTAssertTrue(c.awaitingReferee, line: line)
        guard case .reconnecting = host.connection else { return XCTFail("still connected", line: line) }
        h.advance(500)
        XCTAssertEqual(host.connection, .connected, line: line)
        XCTAssertEqual(acts(h.referee), sent + 1, line: line)
        XCTAssertEqual(h.state.log.count, count + 1, line: line)
        XCTAssertEqual(c.state, h.state, line: line)
        XCTAssertEqual(guest.controller!.state, h.state, line: line)
        XCTAssertFalse(c.awaitingReferee, line: line)
        XCTAssertTrue(host.controller === c, line: line)
    }

    func testDropBeforeTheEntryArrives() {
        for inDraft in [true, false] {
            for heard in [true, false] { dropBeforeEntry(inDraft: inDraft, heard: heard) }
        }
    }

    func testARejoinDoesNotReplayAnimations() {
        let h = Harness()
        let (host, guest) = h.match()
        h.playUntilTurn([host, guest])
        let c = host.controller!
        h.step([host, guest])
        let sequence = c.moveSequence
        h.referee.drop(.host)
        h.step([guest])
        h.advance(500)
        XCTAssertEqual(c.state, h.state)
        XCTAssertEqual(c.moveSequence, sequence + 1)
        XCTAssertTrue(c.lastStepEvents.isEmpty)
    }

    func testBackgroundAndForeground() {
        let h = Harness()
        let waiting = h.session()
        waiting.create(name: "Rowan", timeControl: .blitz3)
        h.referee.run()
        let phase = waiting.phase
        waiting.enteredBackground()
        h.referee.run()
        h.advance(60_000)
        guard case .reconnecting = waiting.connection else { return XCTFail() }
        waiting.enteredForeground()
        h.referee.run()
        XCTAssertEqual(waiting.phase, phase)
        XCTAssertEqual(waiting.connection, .connected)

        for yourTurn in [true, false] {
            let h = Harness()
            let (host, guest) = h.match()
            h.playUntilTurn([host, guest])
            if !yourTurn { h.step([host, guest]) }
            host.enteredBackground()
            h.referee.run()
            XCTAssertEqual(guest.friend, .away)
            if !yourTurn { h.step([guest]) }
            h.advance(5000)
            guard case .reconnecting = host.connection else { return XCTFail() }
            host.enteredForeground()
            h.referee.run()
            XCTAssertEqual(host.connection, .connected)
            XCTAssertEqual(guest.friend, .here)
            XCTAssertEqual(host.controller!.state, h.state)
            XCTAssertTrue(host.controller!.isHumanTurn)
        }
    }

    func testFlagFallsWhileAwayAndIsRecordedOnce() {
        recordsOneLoss(.timeout, .blitz3, thereFor: 130_000)
    }

    func testFourMinutesAwayIsRecordedOnce() {
        recordsOneLoss(.abandoned, .rapid10, thereFor: 0)
    }

    /// White is there, then away for four minutes, and sees the result after that and after a relaunch.
    private func recordsOneLoss(_ reason: EndReason, _ time: TimeControl, thereFor: Int, line: UInt = #line) {
        let h = Harness()
        let file = seatFile()
        let (host, guest) = h.match(time, hostSeats: SavedSeatStore(fileURL: file))
        h.playUntilTurn([host, guest])
        h.advance(thereFor)
        XCTAssertEqual(host.phase, .playing, line: line)
        host.enteredBackground()
        h.referee.run()
        h.advance(4 * 60_000)
        XCTAssertEqual(guest.phase, .finished, line: line)
        XCTAssertEqual(guest.controller!.endReason, reason, line: line)
        host.enteredForeground()
        h.referee.run()
        XCTAssertEqual(host.phase, .finished, line: line)
        XCTAssertEqual(host.controller!.matchResult, .loss, line: line)
        XCTAssertEqual(host.controller!.endReason, reason, line: line)

        let store = AppStore(fileURL: nil)
        XCTAssertNotNil(host.controller!.recordIfFinished(into: store), line: line)
        let xp = store.profile
        // Killed before the session heard that it is in History.
        h.kill(.host)
        let again = h.session(SavedSeatStore(fileURL: file))
        XCTAssertNotNil(again.savedMatch, "kept until the result is known to be in History", line: line)
        again.rejoin()
        h.referee.run()
        XCTAssertEqual(again.phase, .finished, line: line)
        again.controller!.recordIfFinished(into: store)
        XCTAssertEqual(store.matches.count, 1, line: line)
        XCTAssertEqual(store.profile, xp, line: line)
        again.leave()
        XCTAssertNil(again.savedMatch, line: line)
        XCTAssertNil(SavedSeatStore(fileURL: file).seat, line: line)
    }

    // MARK: The moves and the length of a finished match

    /// Both phones keep the moves, once, however often the result is opened again.
    func testAFinishedMatchKeepsItsMovesOnce() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ac-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let games = dir.appendingPathComponent("games")
        let store = AppStore(fileURL: dir.appendingPathComponent("history.json"), games: games)
        let h = Harness()
        let file = seatFile()
        let (host, guest) = h.match(.rapid10, hostSeats: SavedSeatStore(fileURL: file))
        h.playUntilTurn([host, guest])
        for _ in 0..<4 { h.step([host, guest]) }
        guest.resign()
        h.referee.run()
        let record = try XCTUnwrap(host.controller!.recordIfFinished(into: store))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: games.path), ["\(record.id.uuidString).json"])
        // Killed before the session heard of it.
        h.kill(.host)
        let again = h.session(SavedSeatStore(fileURL: file))
        again.rejoin()
        h.referee.run()
        again.controller!.recordIfFinished(into: store)
        XCTAssertEqual(store.matches, [record])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: games.path), ["\(record.id.uuidString).json"])

        guard case .success(let review) = await ReviewGame.load(store.archive.file(for: record.id), record: record) else {
            return XCTFail("no review")
        }
        XCTAssertFalse(review.isCut)
        XCTAssertEqual(review.setup.opponentKind, .remote)
        XCTAssertEqual(review.viewer, .white)
        XCTAssertEqual(review.state(at: review.steps.count - 1), h.state)
        XCTAssertEqual(review.steps.last?.text.text, "Black resigned")
        let draft = try XCTUnwrap(review.steps.first { $0.kind == .draft }?.text.text)
        XCTAssertTrue(draft.hasPrefix("Draft · You: ") && draft.contains(" · Morgan: "), draft)

        // The friend's phone tells it from the other side.
        let other = AppStore(fileURL: nil)
        let theirs = try XCTUnwrap(guest.controller!.recordIfFinished(into: other))
        guard case .success(let mirrored) = await ReviewGame.load(other.archive.file(for: theirs.id), record: theirs) else {
            return XCTFail("no review")
        }
        XCTAssertEqual(mirrored.viewer, .black)
        XCTAssertEqual(mirrored.steps.last?.text.text, "Black resigned")
    }

    func testAMatchGivenUpFromTheCardKeepsItsMovesAndItsLength() {
        for (away, seconds) in [(5_000, 25), (90_000, 80)] {
            let h = Harness()
            let (host, guest) = h.match(.rapid10)
            h.playUntilTurn([host, guest])
            h.advance(20_000)
            let store = AppStore(fileURL: nil)
            host.stepAway()
            h.referee.run()
            h.advance(away)
            host.leave { $0.recordIfFinished(into: store, now: h.date) }
            h.referee.run()
            XCTAssertEqual(store.matches.count, 1)
            XCTAssertEqual(store.matches.first.map { store.archive.has($0.id) }, true)
            XCTAssertEqual(store.matches.first?.durationSeconds, seconds)
        }
    }

    func testARejoinedMatchCountsFromItsStart() throws {
        let h = Harness()
        let file = seatFile()
        let (host, guest) = h.match(.rapid10, hostSeats: SavedSeatStore(fileURL: file))
        h.playUntilTurn([host, guest])
        h.advance(30_000)
        var phone = host
        for _ in 0..<2 {
            phone.enteredBackground()
            h.kill(.host)
            h.advance(20_000)
            phone = h.session(SavedSeatStore(fileURL: file))
            phone.rejoin()
            h.referee.run()
            phone.boardReady()
            h.referee.run()
            XCTAssertEqual(phone.phase, .playing)
        }
        h.advance(10_000)
        guest.resign()
        h.referee.run()
        let store = AppStore(fileURL: nil)
        let record = try XCTUnwrap(phone.controller!.recordIfFinished(into: store, now: h.date))
        XCTAssertEqual(record.durationSeconds, 80, "no move was made, so the log knows nothing")

        // Opened again much later: the record stays as it is.
        h.kill(.host)
        h.advance(600_000)
        let late = h.session(SavedSeatStore(fileURL: file))
        late.rejoin()
        h.referee.run()
        late.controller?.recordIfFinished(into: store, now: h.date)
        XCTAssertEqual(store.matches, [record])
    }

    /// It ended within the minute, whenever the player looks. Without the time of leaving, only the log counts.
    func testAMatchLostWhileAwayEndsWithItsMinute() throws {
        for (wasSeenLeaving, seconds) in [(true, 90), (false, 0)] {
            let h = Harness()
            let file = seatFile()
            let (host, guest) = h.match(.rapid10, hostSeats: SavedSeatStore(fileURL: file))
            h.playUntilTurn([host, guest])
            h.advance(30_000)
            let seat = try Data(contentsOf: file)
            host.enteredBackground()
            h.kill(.host)
            // A crash leaves the file as it was.
            if !wasSeenLeaving { try seat.write(to: file) }
            h.advance(240_000)
            let again = h.session(SavedSeatStore(fileURL: file))
            again.rejoin()
            h.referee.run()
            XCTAssertEqual(again.phase, .finished)
            let record = again.controller!.recordIfFinished(into: AppStore(fileURL: nil), now: h.date)
            XCTAssertEqual(record?.durationSeconds, seconds)
        }
    }

    func testARematchCountsFromItsOwnStart() throws {
        let h = Harness()
        let file = seatFile()
        let (host, guest) = h.match(.rapid10, hostSeats: SavedSeatStore(fileURL: file))
        h.advance(200_000)
        host.resign()
        h.referee.run()
        host.offerRematch()
        h.referee.run()
        guest.offerRematch()
        h.referee.run()
        host.boardReady()
        guest.boardReady()
        h.referee.run()
        h.advance(15_000)
        host.enteredBackground()
        h.kill(.host)
        let again = h.session(SavedSeatStore(fileURL: file))
        again.rejoin()
        h.referee.run()
        again.boardReady()
        h.referee.run()
        again.resign()
        h.referee.run()
        let record = again.controller!.recordIfFinished(into: AppStore(fileURL: nil), now: h.date)
        XCTAssertEqual(record?.durationSeconds, 15)
    }

    /// A seat written before the start was kept still opens its match.
    func testASeatWithoutAStart() throws {
        let old = try JSONDecoder().decode(SavedSeat.self, from: Data(#"{"roomID":"r","token":"t","friendName":"Morgan"}"#.utf8))
        XCTAssertNil(old.startedAt)
        XCTAssertNil(old.startedGame)
    }

    /// Once the result is in History, a new launch has nothing to open and Play is free.
    func testARecordedResultIsNotOpenedAgainByTheNextLaunch() {
        let h = Harness()
        let file = seatFile()
        let (host, guest) = h.match(.rapid10, hostSeats: SavedSeatStore(fileURL: file))
        host.noteRecorded()
        host.stepAway()
        h.referee.run()
        h.advance(60_000)
        host.rejoin()
        h.referee.run()
        host.noteRecorded()
        XCTAssertNotNil(SavedSeatStore(fileURL: file).seat)
        XCTAssertNotNil(h.session(SavedSeatStore(fileURL: file)).savedMatch, "it is not in History yet")
        host.controller!.recordIfFinished(into: AppStore(fileURL: nil))
        host.noteRecorded()
        XCTAssertNotNil(host.savedMatch, "a rematch still needs the seat")

        // A rematch is a match to come back to again.
        host.offerRematch()
        h.referee.run()
        guest.offerRematch()
        h.referee.run()
        XCTAssertEqual(host.phase, .loading)
        XCTAssertNotNil(h.session(SavedSeatStore(fileURL: file)).savedMatch)

        host.boardReady()
        guest.boardReady()
        h.referee.run()
        host.resign()
        h.referee.run()
        host.controller!.recordIfFinished(into: AppStore(fileURL: nil))
        host.noteRecorded()
        h.kill(.host)
        XCTAssertNil(h.session(SavedSeatStore(fileURL: file)).savedMatch)
        XCTAssertNil(SavedSeatStore(fileURL: file).seat)
    }

    /// The history file could not be written: the seat stays, so the result can still be fetched.
    func testAResultThatDidNotReachTheDiskKeepsTheSeat() {
        let h = Harness()
        let file = seatFile()
        let (host, _) = h.match(.rapid10, hostSeats: SavedSeatStore(fileURL: file))
        host.stepAway()
        h.referee.run()
        h.advance(60_000)
        host.rejoin()
        h.referee.run()
        host.controller!.recordIfFinished(into: AppStore(fileURL: URL(fileURLWithPath: "/dev/null/history.json")))
        host.noteRecorded()
        host.leave()
        let again = h.session(SavedSeatStore(fileURL: file))
        XCTAssertNotNil(again.savedMatch)
        again.rejoin()
        h.referee.run()
        let store = AppStore(fileURL: nil)
        XCTAssertEqual(again.controller!.recordIfFinished(into: store)?.endReason, .abandoned)
        again.leave()
        XCTAssertNil(SavedSeatStore(fileURL: file).seat)
        XCTAssertEqual(store.matches.count, 1)
    }

    func testKillAndReopenInEachPhase() {
        enum Point: CaseIterable { case waiting, loading, draft, turn, finished }
        for point in Point.allCases {
            let h = Harness()
            let file = seatFile()
            let host = h.session(SavedSeatStore(fileURL: file)), guest = h.session()
            host.create(name: "Rowan", timeControl: .blitz3)
            h.referee.run()
            if point != .waiting {
                guest.join(code: h.referee.room!.code, name: "Morgan")
                h.referee.run()
            }
            if point != .waiting && point != .loading {
                host.boardReady()
                guest.boardReady()
                h.referee.run()
            }
            if point == .turn { h.playUntilTurn([host, guest]) }
            if point == .finished {
                guest.resign()
                h.referee.run()
            }
            let phase = host.phase
            h.kill(.host)

            let again = h.session(SavedSeatStore(fileURL: file))
            XCTAssertNotNil(again.savedMatch, "\(point)")
            again.rejoin()
            h.referee.run()
            XCTAssertEqual(again.phase, phase, "\(point)")
            XCTAssertEqual(again.connection, .connected)
            if point != .waiting {
                XCTAssertEqual(again.controller!.state, h.state)
                XCTAssertEqual(again.savedMatch?.friendName, "Morgan")
            }
            if point == .loading {
                again.boardReady()
                guest.boardReady()
                h.referee.run()
                XCTAssertEqual(again.phase, .playing)
            }
        }
    }

    func testReadyIsSentAgainAfterAReconnect() {
        let h = Harness()
        let host = h.session(), guest = h.session()
        host.create(name: "Rowan", timeControl: .blitz3)
        h.referee.run()
        guest.join(code: h.referee.room!.code, name: "Morgan")
        h.referee.run()
        host.boardReady()
        h.referee.drop(.host)
        h.advance(500)
        guest.boardReady()
        h.referee.run()
        XCTAssertEqual(host.phase, .playing)
    }

    func testReconnectWaitsAndForegroundRetriesAtOnce() {
        let h = Harness()
        let (host, _) = h.match()
        h.referee.isUnreachable = true
        h.referee.drop(.host)
        guard case .reconnecting(let since) = host.connection else { return XCTFail() }
        for wait in [500, 1000, 2000, 4000, 8000, 8000] {
            h.referee.run()
            h.advance(wait)
        }
        h.referee.run()
        XCTAssertEqual(Array(h.retryWaits.prefix(6)), [500, 1000, 2000, 4000, 8000, 8000])
        XCTAssertEqual(host.connection, .reconnecting(since: since))
        XCTAssertEqual(host.phase, .playing)
        h.referee.isUnreachable = false
        host.enteredForeground()
        h.referee.run()
        XCTAssertEqual(host.connection, .connected)
    }

    func testAnEventFromAnOldConnectionIsIgnored() {
        let h = Harness()
        let file = seatFile()
        let seats = SavedSeatStore(fileURL: file)
        seats.save(SavedSeat(roomID: "room", token: "token", friendName: nil))
        var links: [StubLink] = []
        let session = h.session(seats) {
            links.append(StubLink())
            return links.last!
        }
        session.rejoin()
        links[0].events?(nil)
        h.advance(500)
        XCTAssertEqual(links.count, 2)
        links[0].events?(.refused(.badToken))
        links[0].events?(nil)
        XCTAssertEqual(session.phase, .connecting)
        XCTAssertNotNil(session.savedMatch)
        links[1].events?(.refused(.badToken))
        XCTAssertEqual(session.phase, .failed(.matchGone))
        XCTAssertNil(session.savedMatch)
    }

    func testEveryFailure() {
        func join(_ h: Harness, _ code: String) -> OnlinePhase {
            let session = h.session()
            session.join(code: code, name: "Rowan")
            h.referee.run()
            return session.phase
        }
        let h = Harness()
        XCTAssertEqual(join(h, "ZZZZ-ZZZZ"), .failed(.wrongCode))
        XCTAssertEqual(join(h, " - "), .failed(.wrongCode))
        let (host, _) = h.match()
        XCTAssertEqual(join(h, h.referee.room!.code), .failed(.codeUsed))
        XCTAssertEqual(host.phase, .playing)

        let old = Harness()
        let waiting = old.session()
        waiting.create(name: "Rowan", timeControl: .blitz3)
        old.referee.run()
        old.advance(Room.codeLifetimeMs + 1000)
        XCTAssertEqual(join(old, old.referee.room!.code), .failed(.codeExpired))

        for (reason, failure) in [(RefusalReason.wrongVersion, OnlineFailure.updateNeeded), (.tryLater, .busy)] {
            let h = Harness()
            h.referee.refuseNext = reason
            XCTAssertEqual(join(h, "ABCD-EFGH"), .failed(failure))
        }

        for silent in [false, true] {
            let h = Harness()
            h.referee.isSilent = silent
            h.referee.isUnreachable = !silent
            let session = h.session()
            session.create(name: "Rowan", timeControl: .blitz3)
            h.referee.run()
            h.advance(OnlineSession.answerTimeoutMs)
            h.advance(60_000)
            XCTAssertEqual(session.phase, .failed(.serverUnreachable))
            XCTAssertEqual(h.retryWaits, [], "a repeated create would make a second room")
            XCTAssertLessThanOrEqual(h.referee.received.count, 1)
        }
    }

    func testARoomWithOtherRulesAsksForAnUpdate() throws {
        let h = Harness()
        let old = Versions(protocolNumber: protocolVersion, rulesNumber: rulesVersion - 1)
        let olderPhone = h.referee.makeLink()
        olderPhone.connect { _ in }
        h.referee.run()
        olderPhone.send(.create(versions: old, name: "Morgan", clock: TimeControl.blitz3.clock))
        h.referee.run()
        let session = h.session()
        session.join(code: try XCTUnwrap(h.referee.room).code, name: "Rowan")
        h.referee.run()
        XCTAssertEqual(session.phase, .failed(.updateNeeded))
    }

    /// The app was updated in the middle of a match: its room speaks the old protocol. That seat
    /// cannot be played any more, and it must not keep the player out of a new game.
    func testASeatFromBeforeTheUpdateIsDropped() throws {
        let h = Harness()
        let old = Versions(protocolNumber: 1, rulesNumber: 1)
        let olderPhone = h.referee.makeLink()
        var token = ""
        olderPhone.connect { if case .seated(_, let given, _, _)? = $0 { token = given } }
        olderPhone.send(.create(versions: old, name: "Rowan", clock: TimeControl.blitz3.clock))
        h.referee.run()
        // As that version of the app wrote it: without the newer fields.
        let file = seatFile()
        let room = try XCTUnwrap(h.referee.room).id
        try Data(#"{"roomID":"\#(room)","token":"\#(token)","friendName":"Morgan"}"#.utf8).write(to: file)
        let session = h.session(SavedSeatStore(fileURL: file))
        XCTAssertEqual(session.savedMatch?.friendName, "Morgan")
        XCTAssertNil(session.savedMatch?.backBy)
        session.rejoin()
        h.referee.run()
        XCTAssertEqual(session.phase, .failed(.matchGone))
        XCTAssertNil(session.savedMatch)
        XCTAssertNil(SavedSeatStore(fileURL: file).seat)
        session.cancel()
        session.create(name: "Rowan", timeControl: .blitz3)
        h.referee.run()
        guard case .waitingForFriend = session.phase else { return XCTFail("\(session.phase)") }
    }

    func testAnOlderSeatSurvivesAFailedJoinAndAGoneRoomIsReported() {
        let h = Harness()
        let seats = SavedSeatStore(fileURL: nil)
        seats.save(SavedSeat(roomID: "gone", token: "token", friendName: "Morgan"))
        let session = h.session(seats)
        session.join(code: "ZZZZ-ZZZZ", name: "Rowan")
        h.referee.run()
        XCTAssertNotNil(session.savedMatch)
        session.rejoin()
        h.referee.run()
        XCTAssertEqual(session.phase, .failed(.matchGone))
        XCTAssertNil(session.savedMatch)
    }

    func testARefusedActionRejoinsOnceThenGivesUp() {
        let h = Harness()
        let (host, guest) = h.match()
        h.playUntilTurn([host, guest])
        let c = host.controller!
        h.referee.refuseNext = .illegalAction
        c.submit(firstLegal(c))
        h.referee.run()
        XCTAssertEqual(host.phase, .playing)
        XCTAssertEqual(host.connection, .connected)
        XCTAssertFalse(c.awaitingReferee)
        XCTAssertTrue(c.isHumanTurn)
        h.referee.refuseNext = .illegalAction
        c.submit(firstLegal(c))
        h.referee.run()
        XCTAssertEqual(host.phase, .failed(.outOfSync))
        XCTAssertFalse(c.awaitingReferee)
        XCTAssertNotNil(host.savedMatch)
    }

    func testOldRecordsLoadAndAKnownIDIsIgnored() throws {
        var record = MatchRecord(
            date: Date(), mode: .duel, opponentName: "Morgan", opponentBotID: nil, playedWhite: true,
            result: .win, ratingBefore: 0, ratingAfter: 0, turns: 1, durationSeconds: 1,
            endReason: .resignation, timeControl: .blitz3, playerAugments: [], opponentAugments: [],
            stageTiers: [])
        let data = try JSONEncoder().encode(record)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("online"))
        XCTAssertNil(try JSONDecoder().decode(MatchRecord.self, from: data).online)
        record.online = true
        let store = AppStore(fileURL: nil)
        store.record(record)
        store.record(record)
        XCTAssertEqual(store.matches.count, 1)
    }

    func testRecordIDs() {
        XCTAssertEqual(OnlineSession.recordID(roomID: "ab", game: 1), OnlineSession.recordID(roomID: "ab", game: 1))
        XCTAssertNotEqual(OnlineSession.recordID(roomID: "ab", game: 1), OnlineSession.recordID(roomID: "ab", game: 2))
        XCTAssertNotEqual(OnlineSession.recordID(roomID: "ab", game: 1), OnlineSession.recordID(roomID: "ac", game: 1))
    }
}

private struct SeededDice: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: - Double Time online

@MainActor
final class OnlineDoubleTimeTests: XCTestCase {
    private func ready(_ h: Harness) -> (OnlineSession, OnlineSession) {
        let (host, guest) = h.match()
        h.playUntilTurn([host, guest])
        let c = host.controller!
        c.state[player: .white].augments = [OwnedAugment(id: DoubleTime.id, stage: 0)]
        c.state.updateAugment(DoubleTime.id, owner: .white) { $0.counters[DoubleTime.turnsKey] = 4 }
        return (host, guest)
    }

    func testOneSubmissionPerTurnAndNoneDuringThePreview() {
        let h = Harness()
        let (host, _) = ready(h)
        let c = host.controller!
        let sent = acts(h.referee)
        tapMove(c, "e2", "e4")
        h.referee.run()
        XCTAssertEqual(acts(h.referee), sent)
        tapMove(c, "d2", "d4")
        XCTAssertTrue(c.awaitingReferee)
        XCTAssertNil(c.twoStep)
        h.referee.run()
        XCTAssertEqual(acts(h.referee), sent + 1)
    }

    func testAnUnansweredOrRefusedTurnLeavesAWorkingMode() {
        let h = Harness()
        let (host, _) = ready(h)
        let c = host.controller!
        tapMove(c, "e2", "e4")
        tapMove(c, "d2", "d4")
        XCTAssertNil(c.twoStep)
        // What the session does once the referee turns an action down.
        c.awaitingReferee = false
        XCTAssertEqual(c.twoStep?.source, DoubleTime.id)
        XCTAssertNil(c.twoStep?.first)
        tapMove(c, "e2", "e4")
        XCTAssertEqual(c.twoStep?.first?.uci, "e2e4")
    }

    func testTimeRunningOutDropsThePreview() {
        let h = Harness()
        let (host, _) = ready(h)
        let c = host.controller!
        let sent = acts(h.referee)
        tapMove(c, "e2", "e4")
        h.advance(200_000)
        XCTAssertEqual(c.endReason, .timeout)
        XCTAssertNil(c.twoStep)
        XCTAssertNil(c.previewedStep)
        XCTAssertEqual(acts(h.referee), sent)
    }
}
