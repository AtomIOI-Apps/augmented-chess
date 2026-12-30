import Foundation
import XCTest
import ChessCore
@testable import AppCore

@MainActor
final class BigMomentsTests: XCTestCase {
    private func hint(_ controller: MatchController, _ from: String, _ to: String) {
        controller.tapSquare(.named(from))
        controller.tapSquare(.named(to))
    }

    func testCheckmateGivesAFallingKing() {
        let game = duel(fen: mateFEN, rules: 3)
        XCTAssertNil(game.kingFall)
        hint(game, "a1", "a8")
        XCTAssertEqual(game.endReason, .checkmate)
        let fall = game.kingFall
        XCTAssertEqual(fall?.king.kind, .king)
        XCTAssertEqual(fall?.king.color, .black)
        XCTAssertEqual(fall?.square, .named("g8"))
        XCTAssertEqual(game.projection.squares[Square.named("g8").index].piece?.kind, .king, "it is still on the board")
        XCTAssertEqual(FinishSequence.impactStep(game.animationBatch.events), 0)
    }

    func testOtherEndingsKeepTheKingStanding() {
        let resigned = duel(fen: kingCaptureFEN)
        resigned.resign()
        XCTAssertNil(resigned.kingFall)
        let drawn = duel(fen: kingCaptureFEN)
        drawn.agreeDraw()
        XCTAssertNil(drawn.kingFall)

        let stalemate = duel(fen: "7k/8/6K1/8/8/8/8/5Q2 w - - 0 1", rules: 3)
        hint(stalemate, "f1", "f7")
        let bareKings = duel(fen: "7k/8/8/8/8/8/3p4/4K3 w - - 0 1", rules: 3)
        hint(bareKings, "e1", "d2")
        let fifty = duel(fen: "7k/8/8/8/8/8/R7/4K3 w - - 99 80", rules: 3)
        hint(fifty, "a2", "a3")
        let repeated = duel(rules: 3)
        for _ in 0..<2 {
            for (from, to) in [("g1", "f3"), ("g8", "f6"), ("f3", "g1"), ("f6", "g8")] { hint(repeated, from, to) }
        }
        let late = duel(fen: "7k/8/8/8/8/8/R7/4K3 b - - 0 1", time: .bullet1, rules: 3)
        hint(late, "h8", "g8")
        late.tick(elapsedMs: 60_000)
        for (game, reason) in [(stalemate, EndReason.stalemate), (bareKings, .insufficientMaterial),
                               (fifty, .fiftyMoves), (repeated, .repetition), (late, .timeoutDraw)] {
            XCTAssertEqual(game.endReason, reason)
            XCTAssertEqual(game.matchResult, .draw, reason.rawValue)
            XCTAssertNil(game.kingFall, reason.rawValue)
        }
    }

    func testKingFallsAwayFromTheAttackerButStaysOnTheBoard() {
        let king = Piece(.king, .black, id: 5)
        let open = KingFall(king: king, square: .named("d4"), attackedFrom: .named("d1"))
        XCTAssertEqual([open.fileStep, open.rankStep], [0, 1])
        let diagonal = KingFall(king: king, square: .named("d4"), attackedFrom: .named("f6"))
        XCTAssertEqual([diagonal.fileStep, diagonal.rankStep], [-1, -1])
        for index in 0..<64 {
            for attacker in 0..<64 {
                let square = Square(index: index)
                let fall = KingFall(king: king, square: square, attackedFrom: Square(index: attacker))
                XCTAssertFalse(fall.fileStep == 0 && fall.rankStep == 0)
                XCTAssertTrue((0...7).contains(square.file + 2 * fall.fileStep))
                XCTAssertTrue((0...7).contains(square.rank + 2 * fall.rankStep))
            }
        }
        XCTAssertEqual(KingFall.keyframes.last?.degrees, 90)
    }

    private func fall(on square: String, from attacker: String, occupied: [String] = []) -> KingFall {
        KingFall(king: Piece(.king, .black, id: 5), square: .named(square), attackedFrom: .named(attacker),
                 occupied: Set(occupied.map { Square.named($0) }))
    }

    func testKingFallsWhereNoPieceStands() {
        // Away is free: today's direction, pieces elsewhere don't matter.
        let open = fall(on: "d4", from: "d1", occupied: ["c4", "e4", "d3"])
        XCTAssertEqual([open.fileStep, open.rankStep], [0, 1])
        // The second square is taken: turn to a free neighbour direction.
        let turned = fall(on: "d4", from: "d1", occupied: ["d6"])
        XCTAssertEqual([turned.fileStep, turned.rankStep], [1, 1])
        // Every second square is taken: one free square is enough.
        let ringTwo = ["b2", "d2", "f2", "b4", "f4", "b6", "d6", "f6"]
        let short = fall(on: "d4", from: "d1", occupied: ringTwo + ["d5"])
        XCTAssertEqual([short.fileStep, short.rankStep], [1, 1])
        // Boxed in: away from the attacker regardless.
        let boxed = fall(on: "d4", from: "d1", occupied: ["c3", "c4", "c5", "d3", "d5", "e3", "e4", "e5"])
        XCTAssertEqual([boxed.fileStep, boxed.rankStep], [0, 1])
    }

    func testCornerKingFallsOntoTheBoard() {
        let free = fall(on: "h8", from: "h1")
        XCTAssertEqual([free.fileStep, free.rankStep], [-1, 0])
        let blocked = fall(on: "h8", from: "h1", occupied: ["g8"])
        XCTAssertEqual([blocked.fileStep, blocked.rankStep], [-1, -1])
        XCTAssertEqual(blocked.sideStep, -1)
    }

    func testSidewaysFallPicksTheFreerSide() {
        XCTAssertEqual(fall(on: "d4", from: "f6").sideStep, -1)
        XCTAssertEqual(fall(on: "d4", from: "f6", occupied: ["c4"]).sideStep, 1)
        XCTAssertEqual(fall(on: "d4", from: "f6", occupied: ["b4"]).sideStep, 1)
        XCTAssertEqual(fall(on: "d4", from: "f6", occupied: ["c4", "e4"]).sideStep, -1)
        XCTAssertEqual(fall(on: "d4", from: "d1").sideStep, 1)
    }

    func testMatedKingComesFromTheBoard() {
        let game = duel(fen: kingCaptureFEN)
        let fall = KingFall.find(loser: .black, events: [], squares: game.projection.squares)
        XCTAssertEqual(fall?.square, .named("e8"))
    }

    func testTheBriarHoldsTheFallAndTheResultBack() {
        let mate = FinishSequence(reason: .checkmate, steps: 1, reduceMotion: false, briar: true)
        XCTAssertEqual([mate.fallDelay, mate.impactDelay, mate.resultDelay], [0.6, 0.94, 2.6])
        XCTAssertTrue(mate.kingFalls && mate.tapOpensResult)
        XCTAssertFalse(mate.flashes)
        for reason in [EndReason.kingCaptured, .resignation, .sixfoldCheck, .timeout] {
            XCTAssertEqual(FinishSequence(reason: reason, steps: 1, reduceMotion: false, briar: true),
                           FinishSequence(reason: reason, steps: 1, reduceMotion: false))
        }
        XCTAssertEqual(FinishSequence(reason: .checkmate, steps: 1, reduceMotion: true, briar: true),
                       FinishSequence(reason: .checkmate, steps: 1, reduceMotion: true))
    }

    func testFinishTimingByReason() {
        let mate = FinishSequence(reason: .checkmate, steps: 1, reduceMotion: false)
        XCTAssertEqual(mate, FinishSequence(reason: .kingCaptured, steps: 1, reduceMotion: false))
        XCTAssertTrue(mate.kingFalls && mate.flashes)
        XCTAssertGreaterThan(mate.landingTimeout, 0.34 * FinishSequence.slowMotion)
        XCTAssertGreaterThan(mate.resultDelay, KingFall.keyframes.reduce(0) { $0 + $1.duration })

        let calm = FinishSequence(reason: .checkmate, steps: 1, reduceMotion: true)
        XCTAssertTrue(calm.kingFalls)
        XCTAssertFalse(calm.flashes)

        for reason in EndReason.allCases where ![.checkmate, .kingCaptured].contains(reason) {
            let beat = FinishSequence(reason: reason, steps: 3, reduceMotion: false)
            XCTAssertFalse(beat.kingFalls || beat.flashes)
            XCTAssertEqual(beat.landingTimeout, 0)
            XCTAssertLessThanOrEqual(beat.resultDelay, 0.55)
            XCTAssertFalse(beat.tapOpensResult)
        }
    }

    /// The sixth check's flower is seen before the result, but only where it is drawn in full.
    func testTheWinningFlowerHoldsTheResult() {
        let flower = FinishSequence(reason: .sixfoldCheck, steps: 1, reduceMotion: false, fullEffects: true)
        XCTAssertEqual(flower.resultDelay, 2)
        XCTAssertGreaterThan(flower.landingTimeout, 0.52, "the flower opens when the move has landed")
        XCTAssertTrue(flower.tapOpensResult)
        XCTAssertFalse(flower.kingFalls || flower.flashes)

        for (still, full) in [(true, true), (true, false), (false, false)] {
            let plain = FinishSequence(reason: .sixfoldCheck, steps: 1, reduceMotion: still, fullEffects: full)
            XCTAssertEqual(plain.resultDelay, 0.55)
            XCTAssertEqual(plain.landingTimeout, 0)
            XCTAssertFalse(plain.tapOpensResult)
        }
        for reason in EndReason.allCases where reason != .sixfoldCheck {
            for still in [true, false] {
                XCTAssertEqual(FinishSequence(reason: reason, steps: 2, reduceMotion: still, fullEffects: true),
                               FinishSequence(reason: reason, steps: 2, reduceMotion: still))
            }
        }
    }

    func testCeremonyOrder() {
        for loss in [false, true] {
            let delays = ResultCeremony.Part.allCases.map { ResultCeremony.delay($0, loss: loss) }
            XCTAssertEqual(delays, delays.sorted())
            XCTAssertLessThan(delays.last ?? 9, 1)
        }
        XCTAssertEqual(ResultCeremony.delay(.title, loss: false), 0.12, accuracy: 0.0001)
    }

    func testRatingCountUp() {
        XCTAssertEqual(RatingCountUp.values(delta: 3), [1, 2, 3])
        XCTAssertEqual(RatingCountUp.values(delta: 0), [])
        for delta in [18, -12, -31, 1, 40] {
            let values = RatingCountUp.values(delta: delta)
            XCTAssertEqual(values.last, delta)
            XCTAssertLessThanOrEqual(values.count, RatingCountUp.maxTicks)
            XCTAssertEqual(Set(values).count, values.count)
            XCTAssertEqual(Double(values.count) * RatingCountUp.interval(delta: delta), 0.8, accuracy: 0.0001)
        }
        let floor = RankTier.crown.floor
        XCTAssertTrue(RatingCountUp.isRankUp(before: floor - 5, after: floor + 5))
        XCTAssertFalse(RatingCountUp.isRankUp(before: floor + 5, after: floor - 5))
        XCTAssertFalse(RatingCountUp.isRankUp(before: floor + 5, after: floor + 15))
        XCTAssertEqual(RatingCountUp.barStart(before: floor - 60, after: floor - 40), 0.4, accuracy: 0.0001)
        XCTAssertEqual(RatingCountUp.barStart(before: floor - 105, after: floor - 90), 0)
        XCTAssertEqual(RatingCountUp.barStart(before: floor - 90, after: floor - 105), 1)
    }

    func testStreakPulsesOnlyWhenItGrows() {
        XCTAssertTrue(WinStreak.shouldPulse(seen: 1, current: 2))
        XCTAssertTrue(WinStreak.shouldPulse(seen: 2, current: 4))
        XCTAssertFalse(WinStreak.shouldPulse(seen: 0, current: 1))
        XCTAssertFalse(WinStreak.shouldPulse(seen: 3, current: 3))
        XCTAssertFalse(WinStreak.shouldPulse(seen: 3, current: 0))
        XCTAssertFalse(WinStreak.shouldPulse(seen: nil, current: 5))
    }

    func testOldProfileWithoutLastSeenStreakDecodes() throws {
        var profile = PlayerProfile()
        profile.lastSeenStreak = 4
        let data = try JSONEncoder().encode(profile)
        XCTAssertEqual(try JSONDecoder().decode(PlayerProfile.self, from: data).lastSeenStreak, 4)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old.removeValue(forKey: "lastSeenStreak")
        let stripped = try JSONSerialization.data(withJSONObject: old)
        XCTAssertNil(try JSONDecoder().decode(PlayerProfile.self, from: stripped).lastSeenStreak)
    }

    func testDraftCountdown() {
        XCTAssertEqual(DraftCountdown.pulse(remainingMs: 5_000), 1)
        XCTAssertEqual(DraftCountdown.pulse(remainingMs: 0), 1)
        XCTAssertEqual(DraftCountdown.pulse(remainingMs: 4_000), 1.18, accuracy: 0.0001)
        XCTAssertLessThan(DraftCountdown.pulse(remainingMs: 3_100), 1.01)
        XCTAssertNil(DraftCountdown.cue(second: 6))
        XCTAssertNil(DraftCountdown.cue(second: 0))
        XCTAssertEqual((1...5).compactMap { DraftCountdown.cue(second: $0) }.count, 5)
    }

    func testConfettiIsBoundedAndRepeatable() {
        XCTAssertEqual(ConfettiPiece.burst(count: 500).count, ConfettiPiece.limit)
        XCTAssertEqual(ConfettiPiece.burst(), ConfettiPiece.burst())
        XCTAssertEqual(ConfettiPiece.opacity(at: ConfettiPiece.duration), 0)
        XCTAssertEqual(ConfettiPiece.opacity(at: 0.2), 1)
    }

    /// The script behind `BigMomentsUITests`: check, the only reply, mate, ranked win.
    @MainActor
    func testUITestMateScriptWinsByCheckmate() throws {
        let setup = MatchSetup.uiTestMate
        let c = MatchController(setup: setup, settings: settings())
        XCTAssertEqual(c.state.position.fen, setup.scenario?.startFEN)

        tapMove(c, "h5", "f7")
        XCTAssertTrue(c.animationBatch.givesCheck)
        XCTAssertFalse(c.isFinished)
        XCTAssertTrue(c.performBotActionIfNeeded())
        XCTAssertEqual(c.lastStepEvents.last?.landedOn, .named("d8"))
        XCTAssertEqual(c.projection.fullTurnsCompleted, 1)
        XCTAssertTrue(c.isHumanTurn)

        tapMove(c, "f7", "f8")
        XCTAssertTrue(c.isFinished)
        XCTAssertEqual(c.endReason, .checkmate)
        XCTAssertEqual(c.matchResult, .win)
        // c8, c7 and d7 are taken: the King falls over e7, in 2D towards e8.
        let fall = try XCTUnwrap(c.kingFall)
        XCTAssertEqual(fall.square, .named("d8"))
        XCTAssertEqual([fall.fileStep, fall.rankStep], [1, -1])
        XCTAssertEqual(fall.sideStep, 1)

        let store = AppStore(fileURL: nil)
        let record = try XCTUnwrap(c.recordIfFinished(into: store))
        XCTAssertGreaterThan(try XCTUnwrap(record.ratingAfter), try XCTUnwrap(record.ratingBefore))
        XCTAssertNil(QuickStart.next(after: setup, profile: store.profile).scenario)
        XCTAssertNil(setup.rematch().scenario)
        XCTAssertNil(MatchSetup.uiTest.scenario)
    }
}
