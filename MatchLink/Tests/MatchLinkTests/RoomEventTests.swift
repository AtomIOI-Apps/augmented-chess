// Dropping and returning, resign, draw, rematch, leaving, restarts and expiry.

import ChessCore
import XCTest

@testable import MatchLink

final class ResumeTests: XCTestCase {
    func testDropAndResumeMidTurnKeepsTheClockRunning() {
        var table = Table()
        table.pickBoth()
        let began = table.now
        table.disconnect(.host)
        XCTAssertEqual(table.phones[.guest]!.inbox.last,
                       .presence(color: .white, connected: false, awayMsLeft: Room.awayGraceMs))
        XCTAssertEqual(table.replica(.guest).connected, [false, true])
        table.now = began + 20_000
        table.resume(.host)
        XCTAssertEqual(table.replica(.host).thinkingMs, [20_000, 0])
        XCTAssertEqual(table.replica(.guest).connected, [true, true])
        table.assertReplicasMatch()
        table.now = began + 25_000
        table.move()
        XCTAssertEqual(table.state[player: .white].clockMs, 60_000 - 25_000 + 3_000)
        table.assertReplicasMatch()
    }

    func testDropAndResumeMidDraftWithOnePlayerLocked() {
        var table = Table()
        let opened = table.now
        table.now = opened + 4_000
        table.act(.draftPick(slot: 0), by: .white)
        table.disconnect(.guest)
        table.disconnect(.host)
        table.now = opened + 9_000
        table.resume(.host)
        table.resume(.guest)
        XCTAssertEqual(table.replica(.guest).thinkingMs, [0, 9_000])
        XCTAssertEqual(table.replica(.host).lastCounter, 1)
        XCTAssertTrue(table.state.draft![.white].locked)
        table.assertReplicasMatch()
        XCTAssertEqual(table.room.nextDeadline, opened + 25_001)
        table.act(.draftPick(slot: 0), by: .black)
        XCTAssertNil(table.state.draft)
        table.assertReplicasMatch()
    }

    func testResumeAfterTheEnd() {
        var table = Table()
        table.pickBoth()
        table.send(.resign(game: 1), from: .guest)
        table.disconnect(.host)
        table.now += 3_600_000
        table.resume(.host)
        XCTAssertEqual(table.replica(.host).result, ManualResult(winner: .white, reason: .resignation))
        XCTAssertTrue(table.replica(.host).isOver)
        table.assertReplicasMatch()
    }

    func testBothOfflineThenBothBack() {
        var table = Table()
        table.pickBoth()
        table.move()
        let began = table.now
        table.disconnect(.host)
        table.disconnect(.guest)
        table.now = began + 10_000
        table.resume(.guest)
        XCTAssertEqual(table.replica(.guest).connected, [false, true])
        table.resume(.host)
        XCTAssertEqual(table.replica(.guest).connected, [true, true])
        XCTAssertEqual(table.replica(.host).connected, [true, true])
        table.move()
        XCTAssertEqual(table.state[player: .black].clockMs, 60_000 - 10_000 + 3_000)
        table.assertReplicasMatch()
    }

    func testAReplicaThatMissedAnEntryAsksForASnapshotAndRecovers() {
        var table = Table()
        table.pickBoth()
        table.phones[.guest]!.online = false
        table.move()
        table.phones[.guest]!.online = true
        table.move()
        XCTAssertTrue(table.replica(.guest).needsResume)
        table.send(.resume(versions: .current, roomID: "room", token: "guest-token"), from: .guest)
        table.assertReplicasMatch()
    }

    func testAReplicaRejectsABadEntry() {
        let table = Table()
        let before = table.replica(.host).state
        let clocks = [60_000, 60_000]
        for bad in [
            ServerMessage.entry(game: 1, index: 0, entry: .timeout(.white), clocks: clocks, fingerprint: 1),
            .entry(
                game: 1, index: 0, entry: .action(.white, .draftPick(slot: 9), elapsedMs: 0), clocks: clocks,
                fingerprint: 1),
        ] {
            var replica = table.replica(.host)
            replica.receive(bad)
            XCTAssertTrue(replica.needsResume)
            XCTAssertEqual(replica.state, before)
        }
    }

    func testResumeNeedsTheRightTokenAndVersions() {
        var table = Table()
        let now = table.now
        func refused(_ message: ClientMessage) -> RefusalReason? {
            guard case .failure(let reason) = table.room.resume(message, now: now) else { return nil }
            return reason
        }
        XCTAssertEqual(refused(.resume(versions: .current, roomID: "room", token: "guess")), .badToken)
        XCTAssertEqual(refused(.resume(versions: .current, roomID: "other", token: "host-token")), .badToken)
        let old = Versions(protocolNumber: protocolVersion, rulesNumber: rulesVersion + 1)
        XCTAssertEqual(refused(.resume(versions: old, roomID: "room", token: "host-token")), .wrongVersion)
        XCTAssertEqual(table.room.seat(forToken: "guest-token"), .guest)
        XCTAssertNil(table.room.seat(forToken: "guess"))
    }
}

final class ResignAndDrawTests: XCTestCase {
    func testResignOnTheOpponentsTurn() {
        var table = Table()
        table.pickBoth()
        table.send(.resign(game: 1), from: table.seat(.black))
        XCTAssertEqual(table.room.result, ManualResult(winner: .white, reason: .resignation))
        XCTAssertFalse(table.state.isOver)
        XCTAssertNil(table.room.nextDeadline)
        XCTAssertEqual(table.state.log.count, 2)
        table.assertReplicasMatch()
    }

    func testDrawAccepted() {
        var table = Table()
        table.send(.offerDraw(game: 1), from: .host)
        XCTAssertEqual(table.replica(.guest).drawOffer, .white)
        XCTAssertEqual(refusal(table.send(.answerDraw(game: 1, accept: true), from: .host)), .noDrawOffer)
        table.send(.answerDraw(game: 1, accept: true), from: .guest)
        XCTAssertEqual(table.room.result, ManualResult(winner: nil, reason: .agreedDraw))
        table.assertReplicasMatch()
    }

    func testDrawDeclinedAndTheOfferLimit() {
        var table = Table()
        table.pickBoth()
        table.send(.offerDraw(game: 1), from: .host)
        XCTAssertEqual(refusal(table.send(.offerDraw(game: 1), from: .guest)), .drawOpen)
        table.send(.answerDraw(game: 1, accept: false), from: .guest)
        XCTAssertNil(table.replica(.host).drawOffer)
        XCTAssertFalse(table.room.isOver)
        XCTAssertEqual(refusal(table.send(.offerDraw(game: 1), from: .host)), .drawLimit)
        // The other seat has its own allowance, and a new turn gives a new one.
        XCTAssertNil(refusal(table.send(.offerDraw(game: 1), from: .guest)))
        table.send(.answerDraw(game: 1, accept: false), from: .host)
        table.move()
        XCTAssertNil(refusal(table.send(.offerDraw(game: 1), from: .host)))
    }

    func testAnOfferStandsThroughTheOfferersMoveAndLapsesOnTheOthers() {
        var table = Table()
        table.pickBoth()
        table.send(.offerDraw(game: 1), from: table.seat(.white))
        table.move()
        XCTAssertEqual(table.replica(table.seat(.black)).drawOffer, .white)
        table.move()
        XCTAssertNil(table.replica(.host).drawOffer)
        XCTAssertNil(table.replica(.guest).drawOffer)
        XCTAssertEqual(table.phones[table.seat(.white)]!.inbox.last, .drawDeclined(game: 1))
        XCTAssertEqual(refusal(table.send(.answerDraw(game: 1, accept: true), from: table.seat(.black))), .noDrawOffer)
    }
}

final class RematchAndLeaveTests: XCTestCase {
    func testRematchNeedsBothAndStartsClean() {
        var table = Table()
        table.pickBoth()
        table.move()
        XCTAssertEqual(refusal(table.send(.offerRematch(game: 1), from: .host)), .notOver)
        table.send(.resign(game: 1), from: .host)
        let seed = table.state.config.seed
        table.send(.offerRematch(game: 1), from: .host)
        XCTAssertEqual(table.send(.offerRematch(game: 1), from: .host), [])
        XCTAssertEqual(table.room.game, 1)
        XCTAssertEqual(table.replica(.guest).rematchOffers, [.white])

        table.send(.offerRematch(game: 1), from: .guest)
        XCTAssertEqual(table.room.game, 2)
        XCTAssertEqual(table.room.color(of: .host), .black)
        XCTAssertNotEqual(table.state.config.seed, seed)
        XCTAssertNil(table.room.result)
        XCTAssertNil(table.room.endedAt)
        XCTAssertEqual(table.state.log, [])
        XCTAssertEqual(table.state.players.map(\.clockMs), [60_000, 60_000])
        XCTAssertEqual(table.replica(.host).lastCounter, 0)
        XCTAssertEqual(table.replica(.host).names, ["Bo", "Ada"])
        XCTAssertFalse(table.room.started)
        table.assertReplicasMatch()

        table.send(.ready(game: 2), from: .host)
        table.send(.ready(game: 2), from: .guest)
        table.pickBoth()
        table.move()
        table.assertReplicasMatch()
    }

    func testNoRematchOnceTheOtherLeft() {
        var table = Table()
        table.pickBoth()
        table.send(.resign(game: 1), from: .host)
        table.send(.leave, from: .guest)
        XCTAssertTrue(table.replica(.host).opponentLeft)
        XCTAssertEqual(refusal(table.send(.offerRematch(game: 1), from: .host)), .opponentLeft)
        XCTAssertEqual(table.room.result, ManualResult(winner: .black, reason: .resignation))
    }

    func testLeavingDuringPlayResigns() {
        var table = Table()
        table.pickBoth()
        table.send(.leave, from: .guest)
        XCTAssertEqual(table.room.result, ManualResult(winner: .white, reason: .resignation))
        XCTAssertEqual(table.replica(.host).result, table.room.result)
        XCTAssertTrue(table.replica(.host).opponentLeft)
        guard case .failure(.badToken) = table.room.resume(
            .resume(versions: .current, roomID: "room", token: "guest-token"), now: table.now)
        else { return XCTFail("a seat that left came back") }
    }

    func testLosingTheConnectionNeverResigns() {
        var table = Table()
        table.disconnect(.guest)
        XCTAssertNil(table.room.result)
        XCTAssertFalse(table.room.isOver)
    }

    func testLeavingBeforeTheStartCancels() {
        var table = Table(start: false)
        table.send(.leave, from: .host)
        XCTAssertTrue(table.room.isCancelled)
        XCTAssertTrue(table.room.isExpired(now: table.now))
        XCTAssertNil(table.room.nextDeadline)
        XCTAssertNil(table.room.result)
        XCTAssertEqual(table.phones[.guest]!.inbox.last, .opponentLeft)
        XCTAssertEqual(refusal(table.send(.ready(game: 1), from: .guest)), .roomClosed)
    }
}

final class RestartAndExpiryTests: XCTestCase {
    func testDowntimeIsNotCharged() throws {
        var table = Table()
        table.pickBoth()
        let began = table.now
        let saved = try JSONEncoder().encode(table.room)
        table.room = try JSONDecoder().decode(Room.self, from: saved)
        table.room.restored(savedAt: began + 2_000, now: began + 502_000)
        XCTAssertEqual(table.room.nextDeadline, began + 560_000)
        table.now = began + 502_000
        table.resume(.host)
        table.resume(.guest)
        XCTAssertEqual(table.replica(.host).thinkingMs, [2_000, 0])
        table.now = began + 503_000
        table.move()
        XCTAssertEqual(table.state[player: .white].clockMs, 60_000 - 3_000 + 3_000)
        table.assertReplicasMatch()
    }

    func testDowntimeIsNotChargedToADraft() {
        var table = Table()
        let opened = table.now
        table.room = throughJSON(table.room)
        table.room.restored(savedAt: opened + 5_000, now: opened + 105_000)
        XCTAssertEqual(table.room.nextDeadline, opened + 125_001)
    }

    func testAnUnusedCodeExpiresAfterAnHour() {
        let (room, _) = try! Room.open(
            .create(versions: .current, name: "Ada", clock: .rapid5plus3), roomID: "r", code: "C", token: "a", seed: 1,
            hostPlaysWhite: true, now: 0
        ).get()
        XCTAssertFalse(room.isExpired(now: 3_599_999))
        XCTAssertTrue(room.isExpired(now: 3_600_000))
        let join = ClientMessage.join(versions: .current, code: "C", name: "Bo")
        var late = room
        XCTAssertEqual(late.join(join, token: "b", now: 3_600_000), .failure(.codeExpired))
        var inTime = room
        XCTAssertNoThrow(try inTime.join(join, token: "b", now: 3_599_999).get())
        XCTAssertFalse(inTime.isExpired(now: 3_600_000))
        XCTAssertEqual(inTime.join(join, token: "c", now: 3_599_999), .failure(.codeUsed))
    }

    func testAFinishedRoomExpiresAfterADayEvenAcrossARestart() {
        var table = Table()
        table.send(.resign(game: 1), from: .host)
        let ended = table.now
        XCTAssertFalse(table.room.isExpired(now: ended + 86_399_999))
        table.room.restored(savedAt: ended, now: ended + 50_000_000)
        XCTAssertTrue(table.room.isExpired(now: ended + 86_400_000))
    }
}

final class EntryTests: XCTestCase {
    private func create(_ versions: Versions = .current, clock: ClockConfig?) -> RefusalReason? {
        let result = Room.open(
            .create(versions: versions, name: "Ada", clock: clock), roomID: "r", code: "C", token: "a", seed: 1,
            hostPlaysWhite: true, now: 0)
        guard case .failure(let reason) = result else { return nil }
        return reason
    }

    func testWrongVersionsAndClocksAreRefused() {
        let newer = Versions(protocolNumber: protocolVersion + 1, rulesNumber: rulesVersion)
        let otherRules = Versions(protocolNumber: protocolVersion, rulesNumber: rulesVersion + 1)
        XCTAssertNil(create(clock: .rapid5plus3))
        XCTAssertEqual(create(newer, clock: .rapid5plus3), .wrongVersion)
        XCTAssertEqual(create(otherRules, clock: .rapid5plus3), .wrongVersion)
        XCTAssertEqual(create(clock: nil), .untimed)
        XCTAssertEqual(create(clock: ClockConfig(initialMs: 0, incrementMs: 0)), .badClock)
        XCTAssertEqual(create(clock: ClockConfig(initialMs: 1_000, incrementMs: -1)), .badClock)
        XCTAssertEqual(create(clock: ClockConfig(initialMs: .max, incrementMs: .max)), .badClock)

        var (room, _) = try! Room.open(
            .create(versions: .current, name: "Ada", clock: .rapid5plus3), roomID: "r", code: "C", token: "a", seed: 1,
            hostPlaysWhite: true, now: 0
        ).get()
        XCTAssertEqual(room.join(.join(versions: newer, code: "C", name: "Bo"), token: "b", now: 0), .failure(.wrongVersion))
        XCTAssertEqual(room.join(.join(versions: .current, code: "D", name: "Bo"), token: "b", now: 0), .failure(.unknownCode))
        XCTAssertNil(room.state)
    }

    func testTheMatchUsesTheLadder() {
        let table = Table()
        XCTAssertEqual(table.state.tierPattern, [.silver, .gold, .prismatic])
        XCTAssertEqual(table.state.config.draft.stagesAfterFullTurns, [0, 7, 14])
        XCTAssertEqual(table.state.draft?.tier, .silver)
        XCTAssertNil(table.state.config.augmentPool)
    }
}
