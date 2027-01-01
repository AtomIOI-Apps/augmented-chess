// A minute away loses. Colors: the host is White.

import ChessCore
import Foundation
import XCTest

@testable import MatchLink

private let long = ClockConfig(initialMs: 600_000, incrementMs: 0)
private let grace = Room.awayGraceMs

final class AwayTests: XCTestCase {
    /// In play, White to move, at `table.now`.
    private func playing(_ clock: ClockConfig = long, rules: Int = rulesVersion, protocolNumber: Int = protocolVersion) -> Table {
        var table = Table(clock: clock, rules: rules, protocolNumber: protocolNumber)
        table.pickBoth()
        return table
    }

    private let guestWins = ManualResult(winner: .black, reason: .abandoned)
    private let hostWins = ManualResult(winner: .white, reason: .abandoned)

    func testBackInTheLastMillisecondContinues() {
        XCTAssertEqual(grace, 60_000)
        var table = playing()
        let away = table.now
        table.disconnect(.host)
        XCTAssertEqual(table.room.nextDeadline, away + 60_000)
        table.advance(to: away + 59_999)
        XCTAssertNil(table.room.result)
        table.resume(.host)
        table.advance(to: away + 200_000)
        XCTAssertNil(table.room.result)
        table.move()
        table.assertReplicasMatch()
    }

    func testAFullMinuteLosesWithoutAnyMessage() {
        for seat in Seat.allCases {
            var table = playing()
            let away = table.now
            table.disconnect(seat)
            table.advance(to: away + 60_000)
            let result = seat == .host ? guestWins : hostWins
            XCTAssertEqual(table.room.result, result)
            XCTAssertEqual(table.room.endedAt, away + 60_000)
            XCTAssertNil(table.room.nextDeadline)
            let there = table.phones[seat.other]!.inbox
            XCTAssertEqual(there.last, .ended(game: 1, winner: result.winner, reason: .abandoned))
            table.resume(seat)
            XCTAssertEqual(table.replica(seat).result, result)
            table.advance(to: away + 900_000)
            XCTAssertEqual(table.phones[seat.other]!.inbox.count { if case .ended = $0 { true } else { false } }, 1)
        }
    }

    /// The host's timer may be late; the player who comes back late has still lost, at the right time.
    func testComingBackLateBeforeTheTimerRanIsLost() {
        var table = playing()
        let away = table.now
        table.disconnect(.host)
        table.now = away + 60_000
        table.resume(.host)
        XCTAssertEqual(table.room.result, guestWins)
        XCTAssertEqual(table.replica(.host).result, guestWins)
        XCTAssertEqual(table.replica(.guest).result, guestWins)

        var other = playing()
        other.disconnect(.host)
        other.now += 60_000
        XCTAssertEqual(other.room.connected(.host, now: other.now).first?.message, .ended(game: 1, winner: .black, reason: .abandoned))
    }

    func testShortAbsencesDoNotAddUp() {
        var table = playing()
        for _ in 0..<4 {
            table.disconnect(.guest)
            table.advance(to: table.now + 45_000)
            table.resume(.guest)
            table.advance(to: table.now + 1)
        }
        XCTAssertNil(table.room.result)
        table.disconnect(.guest)
        XCTAssertEqual(table.room.nextDeadline, table.now + 60_000)
    }

    /// A phone often opens its new connection before the server notices that the old one is dead.
    func testANewConnectionOverALiveOneStartsNoMinute() {
        var table = playing()
        table.resume(.host)
        table.advance(to: table.now + 300_000)
        XCTAssertNil(table.room.result)
    }

    func testAPlayerWhoIsThereNeverLosesByAbsence() {
        var table = playing()
        table.advance(to: table.now + 599_999)
        XCTAssertNil(table.room.result)
        XCTAssertFalse(table.room.isOver)
    }

    func testBothAwayTheFirstToRunOutLoses() {
        var table = playing()
        let first = table.now
        table.disconnect(.guest)
        table.now += 10_000
        table.disconnect(.host)
        XCTAssertEqual(table.room.nextDeadline, first + 60_000)
        // Called hours late: still the guest, and only once.
        table.advance(to: first + 5 * 60 * 60_000)
        XCTAssertEqual(table.room.result, hostWins)
        XCTAssertEqual(table.room.endedAt, first + 60_000)

        var back = playing()
        back.disconnect(.guest)
        back.now += 10_000
        back.disconnect(.host)
        let second = back.now
        back.resume(.guest)
        back.advance(to: second + 59_999)
        XCTAssertNil(back.room.result)
        back.advance(to: second + 60_000)
        XCTAssertEqual(back.room.result, guestWins)
    }

    func testWhicheverRunsOutFirstCounts() {
        // White's clock ends a second before the minute, at the same time, and a second after it.
        for (clock, flag) in [(59_000, true), (60_000, true), (61_000, false)] {
            for away in Seat.allCases {
                var table = playing(ClockConfig(initialMs: clock, incrementMs: 0))
                let start = table.now
                table.disconnect(away)
                table.advance(to: start + 3 * 60 * 60_000)
                if flag {
                    XCTAssertNil(table.room.result)
                    XCTAssertEqual(table.state.outcome, MatchOutcome(winner: .black, reason: .timeout))
                    XCTAssertEqual(table.room.endedAt, start + clock)
                } else {
                    XCTAssertEqual(table.room.result, away == .host ? guestWins : hostWins)
                    XCTAssertNil(table.state.outcome)
                    XCTAssertEqual(table.room.endedAt, start + 60_000)
                }
            }
        }
    }

    func testAwayDuringADraft() {
        var table = Table(clock: long)
        let start = table.now
        let limit = table.state.rules.draftTimeLimitMs
        table.act(.draftPick(slot: 0), by: .black)
        table.disconnect(.host)
        table.advance(to: start + 59_999)
        XCTAssertNil(table.room.result)
        if limit < grace { XCTAssertNil(table.state.draft, "the draft picks by itself meanwhile") }
        table.advance(to: start + 60_000)
        XCTAssertEqual(table.room.result, guestWins)

        // Nobody calls for hours: the draft expires first, then the minute.
        var late = Table(clock: long)
        late.disconnect(.host)
        late.advance(to: start + 5 * 60 * 60_000)
        XCTAssertEqual(late.room.result, guestWins)
        XCTAssertEqual(late.room.endedAt, start + 60_000)
        XCTAssertEqual(late.state.log.count, limit < grace ? 2 : 0)
    }

    func testARestartInTheMiddleOfTheMinuteStartsBothAgain() {
        var table = playing()
        table.disconnect(.host)
        let saved = table.now + 50_000
        let up = saved + 3 * 60 * 60_000
        table.room = throughJSON(table.room)
        table.room.restored(savedAt: saved, now: up)
        table.phones = [.host: Phone(online: false), .guest: Phone(online: false)]
        XCTAssertEqual(table.room.nextDeadline, up + 60_000)
        table.now = up + 59_999
        table.resume(.host)
        XCTAssertNil(table.room.result)
        // The snapshot tells how long the friend still has.
        XCTAssertEqual(table.replica(.host).awayMsLeft, [nil, 1])
        table.resume(.guest)
        table.advance(to: up + 300_000)
        XCTAssertNil(table.room.result)
        table.move()
        table.assertReplicasMatch()
    }

    /// Restarts again and again never use up anybody's minute.
    func testEveryRestartGivesAFullMinute() {
        var table = playing()
        for _ in 0..<5 {
            table.now += 40_000
            table.room.restored(savedAt: table.now, now: table.now)
            table.advance()
        }
        XCTAssertNil(table.room.result)
        XCTAssertEqual(table.room.nextDeadline, table.now + 60_000)
    }

    func testNobodyBackAfterARestartIsADraw() {
        for (protocolNumber, rules, reason) in [(2, 3, ManualReason.abandoned), (1, 2, .agreedDraw)] {
            var table = playing(rules: rules, protocolNumber: protocolNumber)
            table.room.restored(savedAt: table.now, now: table.now)
            table.advance(to: table.now + 60_000)
            XCTAssertEqual(table.room.result, ManualResult(winner: nil, reason: reason))
        }
    }

    func testOnlyAStartedUnfinishedMatchRunsTheMinute() {
        // Waiting for a friend.
        let versions = Versions.current
        var lobby = try! Room.open(
            .create(versions: versions, name: "Ada", clock: long), roomID: "r", code: "c", token: "t", seed: 1,
            hostPlaysWhite: true, now: 0
        ).get().room
        XCTAssertEqual(lobby.disconnected(.host, now: 0), [])
        XCTAssertNil(lobby.nextDeadline)
        XCTAssertEqual(lobby.advance(now: 10_000_000), [])
        XCTAssertNil(lobby.result)

        // Joined, not started: the minute begins with the match.
        var table = Table(clock: long, start: false)
        let joined = table.now
        table.now += 5_000
        table.disconnect(.host)
        XCTAssertEqual(table.phones[.guest]!.inbox.last, .presence(color: .white, connected: false))
        XCTAssertEqual(table.room.nextDeadline, joined + Room.startTimeoutMs)
        let start = joined + Room.startTimeoutMs
        table.advance(to: start)
        XCTAssertEqual(
            table.phones[.guest]!.inbox.suffix(2),
            [.started(game: 1), .presence(color: .white, connected: false, awayMsLeft: 60_000)])
        table.advance(to: start + 59_999)
        XCTAssertNil(table.room.result)
        table.advance(to: start + 60_000)
        XCTAssertEqual(table.room.result, guestWins)

        // Over, by a result and by the clock.
        var resigned = playing()
        resigned.send(.resign(game: 1), from: .guest)
        let ended = resigned.room.endedAt
        resigned.disconnect(.host)
        XCTAssertEqual(resigned.phones[.guest]!.inbox.last, .presence(color: .white, connected: false))
        XCTAssertNil(resigned.room.nextDeadline)
        resigned.advance(to: resigned.now + 10_000_000)
        XCTAssertEqual(resigned.room.result, ManualResult(winner: .white, reason: .resignation))
        XCTAssertEqual(resigned.room.endedAt, ended)
        var flagged = playing(ClockConfig(initialMs: 1_000, incrementMs: 0))
        flagged.advance(to: flagged.now + 1_000)
        flagged.disconnect(.guest)
        XCTAssertNil(flagged.room.nextDeadline)
        flagged.advance(to: flagged.now + 10_000_000)
        XCTAssertNil(flagged.room.result)
    }

    func testARematchStartsWithoutAnOldMinute() {
        var table = playing()
        table.send(.resign(game: 1), from: .host)
        table.send(.offerRematch(game: 1), from: .host)
        table.disconnect(.host)
        table.now += 50_000
        table.send(.offerRematch(game: 1), from: .guest)
        XCTAssertEqual(table.room.game, 2)
        let start = table.now + Room.startTimeoutMs
        table.advance(to: start + 59_999)
        XCTAssertTrue(table.room.started)
        XCTAssertNil(table.room.result)
        table.advance(to: start + 60_000)
        // The host is Black now.
        XCTAssertEqual(table.room.result, ManualResult(winner: .white, reason: .abandoned))
    }

    func testTheFriendSeesTheTimeLeft() {
        var table = playing()
        table.disconnect(.host)
        XCTAssertEqual(table.phones[.guest]!.inbox.last, .presence(color: .white, connected: false, awayMsLeft: 60_000))
        XCTAssertEqual(table.replica(.guest).awayMsLeft, [60_000, nil])
        table.now += 18_000
        table.resume(.guest)
        XCTAssertEqual(table.replica(.guest).awayMsLeft, [42_000, nil])
        table.resume(.host)
        XCTAssertEqual(table.replica(.guest).awayMsLeft, [nil, nil])
        XCTAssertEqual(table.replica(.host).awayMsLeft, [nil, nil])
    }

    func testAnActionJustBeforeTheMinuteOfTheFriendCounts() {
        var table = playing()
        let away = table.now
        table.disconnect(.guest)
        table.now = away + 59_999
        table.move()
        table.now = away + 60_000
        XCTAssertEqual(refusal(table.send(.resign(game: 1), from: .host)), .gameOver, "won already")
        XCTAssertEqual(table.room.result, hostWins)
    }
}

/// Phones in use today speak protocol 1 with rules 1 or 2.
final class ProtocolOneTests: XCTestCase {
    /// `ManualReason`, `presence` and `ended` as those phones read them.
    private enum OldReason: String, Codable { case resignation, agreedDraw }
    private struct OldResult: Codable { var winner: PlayerColor?; var reason: OldReason }
    private struct OldEnvelope: Codable {
        var type: String
        var result: OldResult?
        var connected: Connected?
        enum Connected: Codable {
            case one(Bool), both([Bool])
            init(from decoder: any Decoder) throws {
                let c = try decoder.singleValueContainer()
                self = if let one = try? c.decode(Bool.self) { .one(one) } else { .both(try c.decode([Bool].self)) }
            }
            func encode(to encoder: any Encoder) throws {}
        }
    }
    private struct OldEnded: Codable { var game: Int; var winner: PlayerColor?; var reason: OldReason }

    func testAnAbsenceEndsAsAResignationTheyCanRead() throws {
        for rules in [1, 2] {
            for away in Seat.allCases {
                var table = Table(clock: long, rules: rules, protocolNumber: 1)
                let start = table.now
                table.pickBoth()
                table.move()
                table.disconnect(away)
                table.advance(to: start + 30_000)
                table.resume(away)
                table.disconnect(away)
                table.advance(to: start + 90_000)
                let winner = table.room.color(of: away.other)
                XCTAssertEqual(table.room.result, ManualResult(winner: winner, reason: .resignation))
                let stayed = table.phones[away.other]!.inbox
                table.resume(away)
                let messages = stayed + table.phones[away]!.inbox
                XCTAssertGreaterThan(messages.count { if case .presence = $0 { true } else { false } }, 2)
                for message in messages {
                    let data = try JSONEncoder().encode(message)
                    let text = String(decoding: data, as: UTF8.self)
                    XCTAssertFalse(text.contains("away") || text.contains("abandoned"), text)
                    let old = try JSONDecoder().decode(OldEnvelope.self, from: data)
                    if old.type == "ended" {
                        let ended = try JSONDecoder().decode(OldEnded.self, from: data)
                        XCTAssertEqual(ended.reason, .resignation)
                        XCTAssertEqual(ended.winner, winner)
                    }
                }
                table.assertReplicasMatch()
            }
        }
    }

    func testNoExtraMessageWhenAMatchStartsWithSomebodyAway() {
        var table = Table(clock: long, start: false, rules: 2, protocolNumber: 1)
        table.disconnect(.host)
        table.advance(to: table.now + Room.startTimeoutMs)
        XCTAssertEqual(table.phones[.guest]!.inbox.last, .started(game: 1))
    }

    private func room(_ versions: Versions) throws -> Room {
        try Room.open(
            .create(versions: versions, name: "Ada", clock: long), roomID: "room", code: "CODE", token: "host-token",
            seed: 1, hostPlaysWhite: true, now: 0
        ).get().room
    }

    func testOldAndNewPhonesDoNotMeet() throws {
        let one = Versions(protocolNumber: 1, rulesNumber: 1), old = Versions(protocolNumber: 1, rulesNumber: 2)
        let new = Versions(protocolNumber: 2, rulesNumber: 3)
        XCTAssertEqual(new, .current)
        for served in [one, old, new] { XCTAssertTrue(served.isServed) }
        for bad in [0, 3] { XCTAssertFalse(Versions(protocolNumber: bad, rulesNumber: 2).isServed) }

        func join(_ room: inout Room, _ versions: Versions) -> RefusalReason? {
            if case .failure(let reason) = room.join(
                .join(versions: versions, code: "CODE", name: "Bo"), token: "guest-token", now: 0) { reason } else { nil }
        }
        func resume(_ room: inout Room, _ versions: Versions) -> RefusalReason? {
            if case .failure(let reason) = room.resume(
                .resume(versions: versions, roomID: "room", token: "host-token"), now: 0) { reason } else { nil }
        }
        // The same rules with another protocol do not meet either.
        let odd = Versions(protocolNumber: 2, rulesNumber: 2)
        var oldRoom = try room(old), newRoom = try room(new)
        XCTAssertEqual(join(&oldRoom, new), .wrongVersion)
        XCTAssertEqual(join(&oldRoom, odd), .wrongVersion)
        XCTAssertEqual(join(&newRoom, old), .wrongVersion)
        XCTAssertNil(join(&oldRoom, old))
        XCTAssertNil(join(&newRoom, new))
        // An app updated in the middle of a match drops its seat; an older one is asked to update.
        XCTAssertEqual(resume(&oldRoom, new), .roomClosed)
        XCTAssertEqual(resume(&oldRoom, odd), .roomClosed)
        XCTAssertEqual(resume(&newRoom, old), .wrongVersion)
        XCTAssertNil(resume(&oldRoom, old))
        XCTAssertNil(resume(&newRoom, new))
    }

    /// Written by a server from before the minute: no protocol number, nobody's absence.
    func testAnOldSavedRoomIsProtocolOneAndGetsTheMinute() throws {
        let data = try Data(contentsOf: recordedFolder.appendingPathComponent("room-without-rules-number.json"))
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("awaySince") || text.contains("protocolNumber"))
        var room = try JSONDecoder().decode(Room.self, from: data)
        XCTAssertNil(room.protocolNumber)
        XCTAssertEqual(room.advance(now: 0), [])
        let now = 5_000_000_000_000
        room.restored(savedAt: now, now: now)
        let deadline = try XCTUnwrap(room.nextDeadline)
        XCTAssertLessThanOrEqual(deadline, now + 60_000)
        XCTAssertEqual(throughJSON(room).nextDeadline, deadline)
    }
}
