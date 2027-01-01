import ChessCore
import XCTest
@testable import AppCore

final class CheckBriarTests: XCTestCase {
    private func stage(_ viewer: PlayerColor = .white, _ pieces: [Square] = []) -> EffectStage {
        var stage = EffectStage(owner: viewer, viewer: viewer, pieces: [], facts: EffectFacts())
        stage.pieces = pieces.enumerated().map { i, square in
            let at = stage.xz(square)
            return EffectPiece(id: i, kind: .pawn, color: .white, x: at.x, z: at.y)
        }
        return stage
    }

    private func canvas(_ king: String, _ from: [String], mate: Bool = false, t: Float, gone: Float = 1, viewer: PlayerColor = .white,
                        fall: EffectPlace? = nil, still: Bool = false, markers: [SIMD2<Float>] = []) -> EffectCanvas {
        var canvas = EffectCanvas(reduceMotion: still, markers: markers)
        let view = CheckView(king: .named(king), color: .white, attackers: from.map { .named($0) })
        var briar = CheckBriar(view, isMate: mate, stage: stage(viewer))
        briar.fall = fall
        briar.draw(on: &canvas, t: t, gone: gone)
        return canvas
    }

    /// More copies than a batch holds would be dropped without a word.
    func testEveryBriarFitsAndStaysAboveTheBoard() {
        let corners: [Square] = [.named("a1"), .named("h8"), .named("d5"), .named("h1"), .named("a8")]
        for viewer in PlayerColor.allCases {
            for king in Square.all {
                for count in 1...3 {
                    let view = CheckView(king: king, color: .white, attackers: Array(corners.filter { $0 != king }.prefix(count)))
                    for mate in [false, true] {
                        let briar = CheckBriar(view, isMate: mate, stage: stage(viewer))
                        for t in stride(from: Float(0), through: 4, by: 1) {
                            var canvas = EffectCanvas()
                            briar.draw(on: &canvas, t: t, gone: 1)
                            XCTAssertLessThan(canvas.batches.map(\.copies.count).max() ?? 0, EffectCanvas.copyLimit, "\(king) \(count) \(t)")
                            XCTAssertLessThanOrEqual(canvas.triangleCount, 13_000, "\(king) \(count) \(mate) \(t)")
                            XCTAssertTrue(canvas.batches.allSatisfy { $0.copies.allSatisfy { $0.at.y >= 0 } }, "\(king) \(t)")
                        }
                    }
                }
            }
        }
    }

    func testNothingBeforeTheLandingAndNothingOnceItIsGone() {
        XCTAssertTrue(canvas("e1", ["e8"], t: 0).batches.isEmpty)
        XCTAssertTrue(canvas("e1", ["e8"], mate: true, t: 4, gone: 0).batches.isEmpty)
        XCTAssertFalse(canvas("e1", ["e8"], t: 0.2).batches.isEmpty)
    }

    func testTheSameMomentLooksTheSame() {
        XCTAssertEqual(canvas("e1", ["h4"], mate: true, t: 1.7).batches, canvas("e1", ["h4"], mate: true, t: 1.7).batches)
    }

    func testACheckFromNextDoorAndOneFromNowhere() {
        XCTAssertFalse(canvas("e1", ["e2"], t: 2).batches.isEmpty)
        XCTAssertFalse(canvas("e1", [], t: 2).batches.isEmpty, "coil and rose still mark the King")
    }

    func testVinesRiseOverPiecesInTheWay() {
        func arcs(_ king: String, _ from: String, _ between: [String] = []) -> Bool {
            let view = CheckView(king: .named(king), color: .white, attackers: [.named(from)])
            return CheckBriar(view, isMate: false, stage: stage(.white, between.map { .named($0) })).attackers[0].arcs
        }
        XCTAssertTrue(arcs("e1", "f3"), "a Knight")
        XCTAssertFalse(arcs("e1", "e8"))
        XCTAssertTrue(arcs("e1", "e8", ["e4"]), "a Rook over a piece")
        XCTAssertFalse(arcs("e1", "h4", ["e4"]))
    }

    func testTheNearestThreeAttackersGetAVine() {
        let view = CheckView(king: .named("e1"), color: .white, attackers: ["a1", "e2", "e8", "h1"].map { .named($0) })
        let briar = CheckBriar(view, isMate: false, stage: stage())
        XCTAssertEqual(briar.attackers.count, 3)
        XCTAssertEqual(briar.attackers[0].at, stage().xz(.named("e2")))
        XCTAssertEqual(briar.attackers[1].at, stage().xz(.named("h1")))
    }

    func testMoveMarkersStayFree() {
        func petals(_ markers: [SIMD2<Float>]) -> Int {
            canvas("e1", ["e8"], t: 2, markers: markers).batches.filter { $0.mesh == .petal }.reduce(0) { $0 + $1.copies.count }
        }
        XCTAssertLessThan(petals([stage().xz(.named("e4"))]), petals([]))
    }

    func testStillHasNoLoosePetals() {
        XCTAssertGreaterThan(canvas("e1", ["e8"], mate: true, t: 2.4).flyingCount, 0)
        let still = canvas("e1", ["e8"], mate: true, t: .infinity, still: true)
        XCTAssertEqual(still.flyingCount, 0)
        XCTAssertFalse(still.batches.isEmpty)
        XCTAssertTrue(still.batches.allSatisfy { $0.copies.allSatisfy { $0.at.x.isFinite && $0.at.y.isFinite } })
    }

    /// The roses lie along the fallen King, on the board and not in it.
    func testTheBriarFallsWithHim() {
        let k = stage().xz(.named("e1"))
        let fallen = EffectPlace(EffectBasis(rx: 0, ry: 0, rz: -.pi / 2), at: [k.x, 0.035, k.y])
        let up = canvas("e1", ["e8"], mate: true, t: 3.8), down = canvas("e1", ["e8"], mate: true, t: 3.8, fall: fallen)
        func top(_ canvas: EffectCanvas) -> Float { canvas.batches.filter { $0.mesh == .ball }.flatMap(\.copies).map(\.at.y).max() ?? 0 }
        XCTAssertGreaterThan(top(up), 0.15)
        XCTAssertLessThan(top(down), 0.13)
        XCTAssertTrue(down.batches.allSatisfy { $0.copies.allSatisfy { $0.at.y >= 0 } })
    }
}

final class CheckMarksTests: XCTestCase {
    private let match = UUID()
    private let rook = CheckView(king: .named("e1"), color: .white, attackers: [.named("e8")])
    private let queen = CheckView(king: .named("e8"), color: .black, attackers: [.named("h5")])

    private func batch(_ sequence: Int, steps: Int) -> MoveAnimationBatch {
        let event = StepEvent(mover: .black, move: Move(from: .named("a8"), to: .named("e8")), pieceID: 1, pieceKind: .rook,
                              landedOn: .named("e8"))
        return MoveAnimationBatch(sequence: sequence, events: Array(repeating: event, count: steps), mover: .black)
    }

    private func started() -> CheckMarks {
        var marks = CheckMarks()
        marks.update(match: match, batch: batch(1, steps: 0), checks: [], outcome: nil, at: 0)
        return marks
    }

    func testAMarkBeginsWhenTheLastStepLands() {
        var marks = started()
        marks.update(match: match, batch: batch(2, steps: 2), checks: [rook], outcome: nil, at: 1)
        XCTAssertTrue(marks.shown.isEmpty)
        XCTAssertTrue(marks.isGrowing(at: 1), "the bot waits")
        XCTAssertFalse(marks.landed(step: 0, at: 1.3))
        XCTAssertTrue(marks.shown.isEmpty)
        XCTAssertTrue(marks.landed(step: 1, at: 1.6))
        XCTAssertEqual(marks.shown.map(\.began), [1.6])
        XCTAssertTrue(marks.isGrowing(at: 2.4))
        XCTAssertFalse(marks.isGrowing(at: 2.55))
        XCTAssertTrue(marks.isMoving(at: 2.8))
        XCTAssertFalse(marks.isMoving(at: 2.95))
    }

    func testTheSameCheckDoesNotGrowAgain() {
        var marks = started()
        marks.update(match: match, batch: batch(2, steps: 1), checks: [rook], outcome: nil, at: 1)
        marks.settled(at: 1.5)
        for now in [2.0, 3.0] { marks.update(match: match, batch: batch(2, steps: 1), checks: [rook], outcome: nil, at: now) }
        XCTAssertEqual(marks.shown.map(\.began), [1.5])
    }

    func testTheAnswerEndsTheOldMarkAsItLands() {
        var marks = started()
        marks.update(match: match, batch: batch(2, steps: 1), checks: [rook], outcome: nil, at: 1)
        marks.settled(at: 1)
        marks.update(match: match, batch: batch(3, steps: 1), checks: [queen], outcome: nil, at: 5)
        XCTAssertNil(marks.shown[0].ends)
        XCTAssertTrue(marks.landed(step: 0, at: 5.4))
        XCTAssertEqual(marks.shown.map(\.view), [rook, queen])
        XCTAssertEqual(marks.shown[0].ends, 5.4)
        XCTAssertTrue(marks.isMoving(at: 5.8))
    }

    func testAnAbilityChangesTheMarkAtOnce() {
        var marks = started()
        marks.update(match: match, batch: batch(2, steps: 0), checks: [rook], outcome: nil, at: 2)
        XCTAssertEqual(marks.shown.map(\.began), [2])
    }

    func testJumpsAndNewMatchesShowTheGrownMark() {
        for (other, sequence) in [(match, 5), (match, 0), (UUID(), 2)] {
            var marks = started()
            marks.update(match: other, batch: batch(sequence, steps: 1), checks: [rook], outcome: nil, at: 3)
            XCTAssertEqual(marks.shown.count, 1)
            XCTAssertFalse(marks.isMoving(at: 3))
        }
        var first = CheckMarks()
        first.update(match: match, batch: batch(9, steps: 1), checks: [rook], outcome: .checkmate, at: 0)
        XCTAssertFalse(first.isMoving(at: 0))
        XCTAssertTrue(first.shown[0].isMate)
    }

    func testBackFromTheBackgroundItStands() {
        var marks = started()
        marks.update(match: match, batch: batch(2, steps: 1), checks: [rook], outcome: nil, at: 1)
        marks.standStill(at: 1.1)
        XCTAssertEqual(marks.shown.count, 1)
        XCTAssertFalse(marks.isMoving(at: 1.1))
        marks.update(match: match, batch: batch(3, steps: 1), checks: [queen], outcome: nil, at: 4)
        XCTAssertEqual(marks.shown.map(\.view), [queen])
        XCTAssertFalse(marks.isMoving(at: 4))
    }

    func testATapFinishesACheckButNotAMate() {
        var marks = started()
        marks.update(match: match, batch: batch(2, steps: 0), checks: [rook], outcome: nil, at: 1)
        XCTAssertTrue(marks.skip(at: 1.2))
        XCTAssertFalse(marks.isMoving(at: 1.2))
        XCTAssertFalse(marks.skip(at: 1.3))
        marks = started()
        marks.update(match: match, batch: batch(2, steps: 0), checks: [rook], outcome: .checkmate, at: 1)
        XCTAssertFalse(marks.skip(at: 1.2))
        XCTAssertTrue(marks.isMoving(at: 4.7))
        XCTAssertFalse(marks.isMoving(at: 4.85))
        XCTAssertFalse(marks.isGrowing(at: 1.1), "nobody moves after a mate")
    }

    func testTheSixthCheckClearsTheWay() {
        var marks = started()
        marks.update(match: match, batch: batch(2, steps: 0), checks: [rook], outcome: .augmentWin(SixfoldCheck.id), at: 1)
        XCTAssertEqual(marks.shown[0].ends, 1 + CheckMarks.sixthEnds)
        XCTAssertFalse(marks.isMoving(at: 2.6))
        marks.update(match: match, batch: batch(2, steps: 0), checks: [rook], outcome: .augmentWin(SixfoldCheck.id), at: 3)
        XCTAssertFalse(marks.isMoving(at: 3), "it does not come back")
    }
}

final class SixfoldFlowerTests: XCTestCase {
    private func draw(_ change: (inout EffectFacts) -> Void) throws -> EffectCanvas {
        let look = try XCTUnwrap(SixfoldEffects.card.owned)
        var stage = EffectStage(owner: .white, viewer: .white, pieces: [], facts: EffectFacts()), canvas = EffectCanvas()
        for owner in PlayerColor.allCases { stage.facts.counters[owner] = [SixfoldEffects.id: HUDProgress(value: 3, goal: 6)] }
        change(&stage.facts)
        for owner in PlayerColor.allCases {
            stage.owner = owner
            look.draw(&canvas, stage, 0)
        }
        return canvas
    }

    func testBothPlayersHaveTheirOwnFlower() throws {
        let canvas = try draw { _ in }
        XCTAssertEqual(canvas.numbers.map(\.value), [3, 3])
        XCTAssertEqual(canvas.numbers.map { $0.at.z > 0 }, [true, false])
        XCTAssertEqual(canvas.batches.filter { $0.mesh == .disc }.reduce(0) { $0 + $1.copies.count }, 6)
        // Three lit petals under glass and three plain ones for each.
        XCTAssertEqual(canvas.batches.filter { $0.mesh == .glasspetal }.reduce(0) { $0 + $1.copies.count }, 18)
    }

    func testAFlowerWithoutRoomStaysAway() throws {
        let canvas = try draw { $0.hiddenFlowers = [.white] }
        XCTAssertEqual(canvas.numbers.count, 1)
        XCTAssertTrue(canvas.batches.allSatisfy { $0.copies.allSatisfy { $0.at.z < 0 } })
    }

    /// Every clip ends on the look that stays.
    func testClipsEndOnTheLastingFlower() throws {
        let card = SixfoldEffects.card
        for (moment, value) in [(EffectMoment.pick, 0), (.use, 3), (.echo, 4), (.extra("sixth"), 6)] {
            let clip = try XCTUnwrap(card.clips[moment])
            var stage = EffectStage(owner: .white, viewer: .white, pieces: [], facts: EffectFacts()), end = EffectCanvas(), rest = EffectCanvas()
            stage.facts.counters[.white] = [SixfoldEffects.id: HUDProgress(value: value, goal: 6)]
            card.owned?.draw(&rest, stage, 0)
            clip.pose(&end, &stage, card.demo.cue(moment), clip.length)
            XCTAssertEqual(end.numbers.map(\.value), [value], moment.name)
            XCTAssertEqual(try XCTUnwrap(end.numbers.first).scale, try XCTUnwrap(rest.numbers.first).scale, accuracy: 1e-4, moment.name)
            for batch in rest.batches {
                let same = end.batches.first { $0.mesh == batch.mesh && $0.style == batch.style && $0.copies.count == batch.copies.count }
                for (a, b) in zip(batch.copies, try XCTUnwrap(same, "\(moment.name) \(batch.mesh)").copies) {
                    XCTAssertEqual(Fx.length(a.basis.x - b.basis.x) + Fx.length(a.at - b.at), 0, accuracy: 1e-4, moment.name)
                }
            }
        }
    }
}
