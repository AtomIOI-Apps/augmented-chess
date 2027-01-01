// Old and new card lists served side by side. `second` is the first number this build does not
// ship, served with a made-up list of filler cards that the tests inject.

import ChessCore
import ChessCoreTestSupport
import Foundation
import XCTest

@testable import MatchLink

private let first = 1
private let second = 4
private let secondList = AugmentCatalog(TestAugments.fillers(perTier: 4))

private func versions(_ rules: Int, protocolNumber: Int = protocolVersion) -> Versions {
    Versions(protocolNumber: protocolNumber, rulesNumber: rules)
}

private func servingBoth<T>(_ body: () throws -> T) rethrows -> T {
    try RulesLists.$catalog.withValue({ $0 == second ? secondList : AugmentCatalog.forRules($0) }) {
        try RulesLists.$config.withValue({ $0 == second ? .current : RuleConfig.forRules($0) }, operation: body)
    }
}

private let clock = ClockConfig(initialMs: 60_000, incrementMs: 0)

private func open(_ rules: Int) throws -> Room {
    try Room.open(
        .create(versions: versions(rules), name: "Ada", clock: clock), roomID: "room", code: "CODE",
        token: "host-token", seed: 1, hostPlaysWhite: true, now: 0
    ).get().room
}

private func join(_ room: inout Room, _ rules: Int) -> RefusalReason? {
    switch room.join(.join(versions: versions(rules), code: "CODE", name: "Bo"), token: "guest-token", now: 0) {
    case .success: nil
    case .failure(let reason): reason
    }
}

private func resume(_ room: inout Room, _ rules: Int, token: String = "host-token") -> RefusalReason? {
    let message = ClientMessage.resume(versions: versions(rules), roomID: "room", token: token)
    let onNewConnection: RefusalReason? =
        switch room.resume(message, now: 0) {
        case .success: nil
        case .failure(let reason): reason
        }
    if token == "host-token" {
        let onOldConnection = refusal(room.handle(message, from: .host, now: 0, freshSeed: 9).map(\.message))
        XCTAssertEqual(onOldConnection, onNewConnection)
    }
    return onNewConnection
}

final class CardListTests: XCTestCase {
    func testNumberOneIsTheseCardsInThisOrder() throws {
        XCTAssertEqual(
            try XCTUnwrap(AugmentCatalog.forRules(1)).ids.map(\.rawValue),
            [
                "forwardMarch", "flankGuard", "sidestep", "crossover", "bountyHunter", "sanctuaryTiles",
                "quickCastling", "reinforcements", "twinStep", "knightlyMajesty", "ricochetBishops", "sixfoldCheck",
                "ascendedMonarch",
            ])
        XCTAssertNil(AugmentCatalog.forRules(0))
        XCTAssertNil(AugmentCatalog.forRules(4))
    }

    func testNumberTwoAddsTheGoldCardsAfterNumberOne() throws {
        let one = try XCTUnwrap(AugmentCatalog.forRules(1)).ids.map(\.rawValue)
        XCTAssertEqual(
            try XCTUnwrap(AugmentCatalog.forRules(2)).ids.map(\.rawValue), one + [
                "phantomCavalry", "heirApparent", "necromancersToll", "vanguardSwap", "recombobulator", "glassCannon",
                "shatteredBoard", "doubleTime",
            ])
    }

    func testNumberThreeHasTheCardsOfNumberTwo() throws {
        XCTAssertEqual(AugmentCatalog.forRules(3)?.ids, AugmentCatalog.forRules(2)?.ids)
    }

    func testTheAppPlaysTheCurrentNumber() throws {
        let current = try XCTUnwrap(AugmentCatalog.forRules(rulesVersion))
        XCTAssertEqual(AugmentCatalog.standard.ids, current.ids)
        XCTAssertEqual(AugmentCatalog.standard.definitions, current.definitions)
    }
}

final class RulesNumberRoomTests: XCTestCase {
    private func assertOffers(_ table: Table, from list: AugmentCatalog, file: StaticString = #filePath, line: UInt = #line) {
        let offered = PlayerColor.allCases.flatMap { table.state.draft?[$0].offers.map(\.current) ?? [] }
        XCTAssertFalse(offered.isEmpty, file: file, line: line)
        XCTAssertTrue(offered.allSatisfy(list.ids.contains), "\(offered)", file: file, line: line)
    }

    private func playDraftMovesAndRematch(_ rules: Int, list: AugmentCatalog) {
        var table = Table(rules: rules)
        assertOffers(table, from: list)
        table.pickBoth()
        for _ in 0..<4 { table.move() }
        table.assertReplicasMatch()

        table.send(.resign(game: 1), from: .host)
        table.send(.offerRematch(game: 1), from: .host)
        table.send(.offerRematch(game: 1), from: .guest)
        XCTAssertEqual(table.room.game, 2)
        XCTAssertEqual(table.room.rulesNumber, rules)
        assertOffers(table, from: list)
        table.send(.ready(game: 2), from: .host)
        table.send(.ready(game: 2), from: .guest)
        table.pickBoth()
        table.move()
        table.assertReplicasMatch()
        XCTAssertEqual(throughJSON(table.room).rulesNumber, rules)
    }

    func testEachNumberPlaysDraftMovesAndRematchWithItsOwnList() throws {
        try servingBoth {
            playDraftMovesAndRematch(first, list: try XCTUnwrap(AugmentCatalog.forRules(1)))
            playDraftMovesAndRematch(second, list: secondList)
        }
    }

    func testEachRoomPlaysByTheRulesOfItsNumber() throws {
        try servingBoth {
            for (number, isNew) in [(1, false), (2, false), (3, true)] {
                var table = Table(rules: number)
                for game in 1...2 {
                    XCTAssertEqual(table.state.config.rules, RuleConfig.forRules(number))
                    XCTAssertEqual(table.state.config.rules.isStandard, isNew)
                    for seat in Seat.allCases {
                        let snapshots = table.phones[seat]!.inbox.filter { if case .snapshot = $0 { true } else { false } }
                        let sent = String(decoding: try JSONEncoder().encode(try XCTUnwrap(snapshots.last)), as: UTF8.self)
                        XCTAssertEqual(sent.contains("standardEndings"), isNew)
                    }
                    table.pickBoth()
                    // The shuffle that is a draw under rules 3 only.
                    for uci in ["g1f3", "g8f6", "f3g1", "f6g8", "g1f3", "g8f6", "f3g1", "f6g8"] {
                        let from = Square.named(String(uci.prefix(2)))
                        let to = Square.named(String(uci.suffix(2)))
                        let move = try XCTUnwrap(table.engine.resolveMove(table.state, from: from, to: to), uci)
                        XCTAssertNil(refusal(table.act(move, by: table.state.sideToMove)))
                    }
                    table.assertReplicasMatch()
                    XCTAssertEqual(
                        table.state.outcome, isNew ? MatchOutcome(winner: nil, reason: .threefoldRepetition) : nil)
                    XCTAssertEqual(table.room.isOver, isNew)
                    if game == 2 { break }
                    if !isNew { table.send(.resign(game: 1), from: .host) }
                    table.send(.offerRematch(game: 1), from: .host)
                    table.send(.offerRematch(game: 1), from: .guest)
                    XCTAssertEqual(table.room.game, 2)
                    table.send(.ready(game: 2), from: .host)
                    table.send(.ready(game: 2), from: .guest)
                }
            }
        }
    }

    func testJoiningNeedsTheRoomsNumber() throws {
        try servingBoth {
            for (own, other) in [(first, second), (second, first), (2, 3), (3, 2)] {
                var room = try open(own)
                XCTAssertEqual(join(&room, other), .wrongVersion)
                XCTAssertNil(room.state)
                XCTAssertNil(join(&room, own))
            }
        }
    }

    func testResumingWithAnotherNumber() throws {
        try servingBoth {
            var old = try open(first)
            XCTAssertNil(join(&old, first))
            XCTAssertEqual(resume(&old, second), .roomClosed)
            XCTAssertEqual(resume(&old, second, token: "nobody"), .badToken)
            XCTAssertNil(resume(&old, first))

            var new = try open(second)
            XCTAssertNil(join(&new, second))
            XCTAssertEqual(resume(&new, first), .wrongVersion)
            XCTAssertNil(resume(&new, second))
        }
    }

    func testAnUnservedNumberIsRefusedBeforeAnythingElse() throws {
        var room = try open(first)
        for bad in [versions(second), versions(1, protocolNumber: protocolVersion + 1)] {
            XCTAssertThrowsError(
                try Room.open(
                    .create(versions: bad, name: "Ada", clock: nil), roomID: "r", code: "c", token: "t", seed: 1,
                    hostPlaysWhite: true, now: 0
                ).get()
            ) { XCTAssertEqual($0 as? RefusalReason, .wrongVersion) }
            let wrongCode = room.join(.join(versions: bad, code: "NOPE", name: "Bo"), token: "g", now: 0)
            XCTAssertThrowsError(try wrongCode.get()) { XCTAssertEqual($0 as? RefusalReason, .wrongVersion) }
            let wrongToken = ClientMessage.resume(versions: bad, roomID: "nope", token: "nobody")
            XCTAssertThrowsError(try room.resume(wrongToken, now: 0).get()) {
                XCTAssertEqual($0 as? RefusalReason, .wrongVersion)
            }
            XCTAssertEqual(refusal(room.handle(wrongToken, from: .host, now: 0, freshSeed: 9).map(\.message)), .wrongVersion)
        }
    }

    func testARoomWhoseListIsGoneIsClosed() throws {
        var running = try servingBoth {
            var room = try open(second)
            XCTAssertNil(join(&room, second))
            return room
        }
        var waiting = try servingBoth { try open(second) }

        XCTAssertEqual(join(&waiting, first), .roomClosed)
        XCTAssertEqual(resume(&running, first), .roomClosed)
        XCTAssertEqual(
            refusal(running.handle(.ready(game: 1), from: .host, now: 0, freshSeed: 9).map(\.message)), .roomClosed)
        XCTAssertNil(running.nextDeadline)
        XCTAssertEqual(running.advance(now: 10_000_000), [])
        XCTAssertTrue(running.isExpired(now: 0))
    }

    /// The file was written by the server before rooms had a rules number.
    func testASavedRoomWithoutANumberContinues() throws {
        let data = try Data(contentsOf: recordedFolder.appendingPathComponent("room-without-rules-number.json"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("rulesNumber"))
        var table = Table(rules: first)
        table.room = try JSONDecoder().decode(Room.self, from: data)
        XCTAssertNil(table.room.rulesNumber)
        let count = table.state.log.count
        table.resume(.host)
        table.resume(.guest)
        table.move()
        table.move()
        XCTAssertEqual(table.state.log.count, count + 2)
        table.assertReplicasMatch()
    }
}
