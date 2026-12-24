import Foundation
import XCTest
import ChessCore
@testable import AppCore

final class EffectTrackerTests: XCTestCase {
    private func sq(_ name: String) -> Square { .named(name) }
    private func step(_ from: String, _ to: String, id: Int = 1, kind: PieceKind = .pawn, by mover: PlayerColor = .white, card: AugmentID? = nil,
                      flag: MoveFlag = .normal, captured: Piece? = nil, landed: String? = nil) -> StepEvent {
        StepEvent(mover: mover, move: Move(from: sq(from), to: sq(to), flag: flag, origin: card.map { .augment($0) } ?? .classic),
                  pieceID: PieceID(id), pieceKind: kind, captured: captured, capturedOn: captured == nil ? nil : sq(to), landedOn: sq(landed ?? to))
    }
    private func facts(_ card: AugmentID, counter: HUDProgress? = nil, uses: Int? = nil) -> EffectFacts {
        var f = EffectFacts()
        f.cards = [.white: [card]]
        if let counter { f.counters = [.white: [card: counter]] }
        if let uses { f.usesLeft = [.white: [card: uses]] }
        f.kings = [.white: PieceID(50), .black: PieceID(60)]
        return f
    }
    private func effect(_ kind: GameEffect.Kind, _ source: AugmentID, step: Int = 1, _ square: String? = nil, piece: Piece? = nil,
                        owner: PlayerColor = .white) -> GameEffect {
        GameEffect(kind: kind, step: step, source: source, owner: owner, square: square.map(sq), piece: piece)
    }

    /// Cards whose work is a special move: one cue with the whole way.
    func testMoveCards() {
        let cards: [AugmentID] = ["forwardMarch", "flankGuard", "sidestep", "crossover", "knightlyMajesty", "ricochetBishops", "ascendedMonarch"]
        for card in cards {
            let cues = EffectTracker.moves([step("d3", "f3", id: 7, kind: .king, card: card)], effects: [], before: facts(card), after: facts(card))
            XCTAssertEqual(cues, [EffectCue(card, .use, owner: .white, step: 0, piece: PieceID(7), from: sq("d3"), to: sq("f3"))])
        }
        let plain = EffectTracker.moves([step("d3", "d4")], effects: [], before: facts("forwardMarch"), after: facts("forwardMarch"))
        XCTAssertTrue(plain.isEmpty)
    }

    /// `Move.to` is the Rook's square; the cue ends where the King does.
    func testQuickCastling() {
        let event = step("f1", "h1", id: 4, kind: .king, card: "quickCastling", flag: .quickCastle, landed: "g1")
        let cues = EffectTracker.moves([event], effects: [], before: facts("quickCastling", uses: 1), after: facts("quickCastling", uses: 0))
        XCTAssertEqual(cues.map(\.to), [sq("g1")])
        XCTAssertEqual(cues.map(\.card), ["quickCastling"])
    }

    func testTwinStepCountsBothPawns() {
        let events = [step("c2", "c4", id: 1), step("f2", "f3", id: 2)]
        let cues = EffectTracker.moves(events, effects: [], before: facts("twinStep", uses: 1), after: facts("twinStep", uses: 0))
        XCTAssertEqual(cues.map(\.card), ["twinStep", "twinStep"])
        XCTAssertEqual(cues.map(\.step), [0, 1])
        XCTAssertEqual(cues.map(\.progress), [HUDProgress(value: 1, goal: 2), HUDProgress(value: 2, goal: 2)])
        XCTAssertEqual(cues.map(\.squares), [[sq("f2")], [sq("c4")]], "where the other Pawn stands")
    }

    func testBountyHunterNeedsTheCounter() {
        let victim = Piece(.knight, .black, id: PieceID(9)), take = step("c3", "d5", kind: .knight, captured: victim)
        let before = facts("bountyHunter", counter: .init(value: 0, goal: 2)), after = facts("bountyHunter", counter: .init(value: 1, goal: 2))
        let cues = EffectTracker.moves([take], effects: [], before: before, after: after)
        XCTAssertEqual(cues.map(\.progress), [HUDProgress(value: 1, goal: 2)])
        XCTAssertEqual(cues.first?.other, PieceID(9))
        XCTAssertEqual(cues.first?.otherAt, sq("d5"))
        // Both bounties are used up: a later capture shows nothing.
        XCTAssertTrue(EffectTracker.moves([take], effects: [], before: after, after: after).isEmpty)
    }

    func testSixfoldCheckAndTheSixth() {
        func cues(_ a: Int, _ b: Int) -> [EffectCue] {
            EffectTracker.moves([step("f1", "f8", kind: .rook)], effects: [], before: facts("sixfoldCheck", counter: .init(value: a, goal: 6)),
                                after: facts("sixfoldCheck", counter: .init(value: b, goal: 6)))
        }
        XCTAssertEqual(cues(2, 3).map(\.moment), [.use])
        XCTAssertEqual(cues(2, 3).first?.other, PieceID(60))
        XCTAssertEqual(cues(5, 6).map(\.moment), [.extra("sixth")])
        XCTAssertTrue(cues(3, 3).isEmpty)
    }

    func testSanctuaryUsedByTheArrivingPiece() {
        let knight = Piece(.knight, .white, id: PieceID(3))
        let effects = [effect(.shieldGained, "sanctuaryTiles", "f5", piece: knight), effect(.sanctuaryUsed, "sanctuaryTiles", "f5")]
        let arriving = EffectTracker.moves([step("g3", "f5", id: 3, kind: .knight)], effects: effects, before: facts("sanctuaryTiles"), after: facts("sanctuaryTiles"))
        XCTAssertEqual(arriving, [EffectCue("sanctuaryTiles", .use, owner: .white, step: 0, piece: PieceID(3), from: sq("g3"), to: sq("f5"), squares: [sq("f5")])])
        let waiting = EffectTracker.moves([step("a2", "a3")], effects: effects, before: facts("sanctuaryTiles"), after: facts("sanctuaryTiles"))
        XCTAssertEqual(waiting.map(\.from), [sq("f5")])
        XCTAssertEqual(waiting.map(\.piece), [PieceID(3)])
    }

    func testABrokenShieldBeatsTheMoveCard() {
        var hit = step("c8", "f5", id: 8, kind: .bishop, by: .black, card: "ricochetBishops", landed: "e6")
        hit.shieldAbsorbed = true
        hit.shieldedPiece = PieceID(3)
        let cues = EffectTracker.moves([hit], effects: [effect(.shieldBroken, "ricochetBishops", step: 0, "f5")], before: facts("sanctuaryTiles"), after: facts("sanctuaryTiles"))
        XCTAssertEqual(cues, [EffectCue("sanctuaryTiles", .extra("break"), owner: .white, step: 0, piece: PieceID(8), from: sq("c8"), to: sq("e6"),
                                        other: PieceID(3), otherAt: sq("f5"), squares: [sq("f5")])])
    }

    func testReinforcements() {
        let pawn = Piece(.pawn, .white, id: PieceID(40)), acquired = effect(.cardAcquired, "reinforcements", step: 0)
        let summoned = effect(.pieceSummoned, "reinforcements", step: 0, "e2", piece: pawn)
        XCTAssertEqual(EffectTracker.picks([acquired, summoned], viewer: .white), [EffectCue("reinforcements", .pick, owner: .white, piece: PieceID(40), to: sq("e2"))])
        XCTAssertEqual(EffectTracker.picks([acquired], viewer: .white).map(\.moment), [.extra("waiting")])
        let late = EffectTracker.moves([step("e2", "e4", id: 5)], effects: [effect(.pieceSummoned, "reinforcements", "e2", piece: pawn)],
                                       before: facts("reinforcements"), after: facts("reinforcements"))
        XCTAssertEqual(late.map(\.moment), [.extra("late")])
        XCTAssertEqual(late.first?.piece, PieceID(40))
        XCTAssertEqual(late.first?.other, PieceID(5))
    }

    /// Every card has a pick, the viewer's own comes first, and new Sanctuaries travel with it.
    func testPicks() {
        let effects = [effect(.cardAcquired, "sanctuaryTiles", step: 0), effect(.sanctuaryPlaced, "sanctuaryTiles", step: 0, "c4"),
                       effect(.sanctuaryPlaced, "sanctuaryTiles", step: 0, "c5"), effect(.cardAcquired, "ascendedMonarch", step: 0, owner: .black)]
        let cues = EffectTracker.picks(effects, viewer: .black)
        XCTAssertEqual(cues.map(\.card), ["ascendedMonarch", "sanctuaryTiles"])
        XCTAssertEqual(cues.last?.squares, [sq("c4"), sq("c5")])
        XCTAssertEqual(cues.map(\.moment), [.pick, .pick])
    }

    // MARK: What counts as new

    private func projection(drafting: Bool = false, effects: [GameEffect] = []) throws -> MatchProjection {
        let setup = makeSetup(), engine = richEngine()
        var p = engine.projection(try engine.newMatch(makeConfig(setup, drafts: drafting)), viewer: .white)
        XCTAssertEqual(p.draft != nil, drafting)
        p.effects = effects
        return p
    }
    private func batch(_ sequence: Int, _ events: [StepEvent] = []) -> MoveAnimationBatch { MoveAnimationBatch(sequence: sequence, events: events, mover: .white) }

    func testReplaysNothing() throws {
        let match = UUID(), move = step("d3", "f3", kind: .king, card: "ascendedMonarch"), board = try projection()
        var tracker = EffectTracker()
        XCTAssertEqual(tracker.update(match: match, batch: batch(3, [move]), projection: board), .adopt)
        XCTAssertEqual(tracker.update(match: match, batch: batch(3, [move]), projection: board), .none)
        guard case .play(let cues) = tracker.update(match: match, batch: batch(4, [move]), projection: board) else { return XCTFail("a new move plays") }
        XCTAssertEqual(cues.count, 1)
        XCTAssertEqual(tracker.update(match: match, batch: batch(6, [move]), projection: board), .adopt, "a jump")
        XCTAssertEqual(tracker.update(match: match, batch: batch(7), projection: board), .adopt, "a rejoin")
        XCTAssertEqual(tracker.update(match: UUID(), batch: batch(8, [move]), projection: board), .adopt, "another match")
    }

    /// The last move stays in the event list during a draft; only the open picks are new.
    func testADraftPlaysOnlyItsPicks() throws {
        let match = UUID(), move = step("d3", "f3", kind: .king, card: "ascendedMonarch")
        var tracker = EffectTracker()
        _ = tracker.update(match: match, batch: batch(3, [move]), projection: try projection(drafting: true))
        XCTAssertEqual(tracker.update(match: match, batch: batch(3, [move]), projection: try projection(drafting: true)), .none, "one player has locked")
        let picked = [effect(.cardAcquired, "ascendedMonarch", step: 0)]
        XCTAssertEqual(tracker.update(match: match, batch: batch(3, [move]), projection: try projection(effects: picked)),
                       .play([EffectCue("ascendedMonarch", .pick, owner: .white)]))
        XCTAssertEqual(tracker.update(match: match, batch: batch(3, [move]), projection: try projection(effects: picked)), .none)
    }

    func testFactsReadCountersFromText() {
        XCTAssertEqual(EffectFacts.progress("1/2"), HUDProgress(value: 1, goal: 2))
        XCTAssertNil(EffectFacts.progress("Waiting"))
        XCTAssertNil(EffectFacts.progress(nil))
    }
}
