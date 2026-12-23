import XCTest
import ChessCore
@testable import AppCore

@MainActor
final class SoundCuesTests: XCTestCase {
    private func event(_ kind: PieceKind = .pawn, flag: MoveFlag = .normal, promotion: PieceKind? = nil,
                       captured: Piece? = nil, shield: Bool = false) -> StepEvent {
        let move = Move(from: .named("e2"), to: .named("e4"), promotion: promotion, flag: flag)
        var ev = StepEvent(mover: .white, move: move, pieceID: 1, pieceKind: kind, landedOn: .named("e4"))
        ev.captured = captured
        ev.capturedOn = captured == nil ? nil : .named("e4")
        ev.shieldAbsorbed = shield
        return ev
    }

    func testCuePriority() {
        let pawn = Piece(.pawn, .black, id: 20)
        XCTAssertEqual(SoundCues.cue(for: event()), .move)
        XCTAssertEqual(SoundCues.cue(for: event(.queen)), .moveHeavy)
        XCTAssertEqual(SoundCues.cue(for: event(.rook)), .moveHeavy)
        XCTAssertEqual(SoundCues.cue(for: event(.knight)), .move)
        XCTAssertEqual(SoundCues.cue(for: event(.king, flag: .castleKingside)), .castle)
        XCTAssertEqual(SoundCues.cue(for: event(.king, flag: .castleQueenside)), .castle)
        XCTAssertEqual(SoundCues.cue(for: event(.king, flag: .quickCastle)), .castle)
        XCTAssertEqual(SoundCues.cue(for: event(promotion: .queen)), .promote)
        XCTAssertEqual(SoundCues.cue(for: event(promotion: .queen, captured: pawn)), .capture, "capture beats promotion")
        XCTAssertEqual(SoundCues.cue(for: event(flag: .enPassant, captured: pawn)), .capture)
        XCTAssertEqual(SoundCues.cue(for: event(shield: true)), .shieldBlock)
    }

    func testLandingPerStepAndCheckAfterLast() {
        let pawn = Piece(.pawn, .black, id: 20)
        let batch = MoveAnimationBatch(sequence: 7, events: [event(captured: pawn), event(.queen)], mover: .white,
                                       givesCheck: true)
        let first = SoundCues.landing(batch, step: 0)
        XCTAssertEqual(first.sounds.map(\.cue), [.capture])
        XCTAssertEqual(first.haptics.map(\.cue), [.capture])
        let last = SoundCues.landing(batch, step: 1)
        XCTAssertEqual(last.sounds.map(\.cue), [.moveHeavy, .check])
        XCTAssertEqual(last.haptics.map(\.cue), [.land(.queen), .check])
        XCTAssertEqual(last.sounds[0].delay, 0)
        XCTAssertEqual(last.sounds[1].delay, SoundCues.checkDelay)
        XCTAssertEqual(first.sounds[0].pitch, last.sounds[0].pitch, "one jitter per batch")
        XCTAssertEqual(last.sounds[1].pitch, 1)
        XCTAssertEqual(SoundCues.landing(batch, step: 2), Landing(), "out of range is silent")
    }

    func testHapticMappingAndWeights() {
        XCTAssertEqual(SoundCues.haptic(for: event(shield: true)), .shieldBlock)
        XCTAssertEqual(SoundCues.haptic(for: event(captured: Piece(.knight, .black, id: 30))), .capture)
        XCTAssertEqual(SoundCues.haptic(for: event(.rook)), .land(.rook))
        let order: [PieceKind] = [.pawn, .knight, .rook, .queen, .king]
        let weights = order.map(HapticCue.landIntensity)
        XCTAssertEqual(weights, weights.sorted(), "heavier pieces land harder")
        XCTAssertEqual(HapticCue.landIntensity(.bishop), HapticCue.landIntensity(.knight))
    }

    func testEmptyBatchIsSilent() {
        XCTAssertEqual(SoundCues.landing(MoveAnimationBatch(sequence: 3, events: [], mover: nil, givesCheck: true),
                                         step: 0), Landing())
    }

    func testPitchJitterBoundsAndDeterminism() {
        var seen = Set<Float>()
        for seq in -50...500 {
            let p = SoundCues.jitter(seq)
            XCTAssertGreaterThanOrEqual(p, 1 - SoundCues.pitchJitter)
            XCTAssertLessThanOrEqual(p, 1 + SoundCues.pitchJitter)
            XCTAssertEqual(p, SoundCues.jitter(seq))
            seen.insert(p)
        }
        XCTAssertGreaterThan(seen.count, 100, "repeated moves should not sound identical")
    }

    func testControllerFlagsCheck() {
        // Rd2-e2 puts the rook on the open e-file against the black king on e8.
        let c = duel(fen: "4k3/8/8/8/8/8/3R4/4K3 w - - 0 1")
        c.tapSquare(.named("d2"))
        c.tapSquare(.named("e2"))
        XCTAssertTrue(c.animationBatch.givesCheck)
        XCTAssertEqual(SoundCues.landing(c.animationBatch, step: 0).sounds.map(\.cue), [.moveHeavy, .check])
        c.tapSquare(.named("e8"))
        c.tapSquare(.named("d8"))
        XCTAssertFalse(c.animationBatch.givesCheck)
    }

    func testCaptureBatchFromController() {
        let c = duel(fen: captureFEN)
        c.tapSquare(.named("e4"))
        c.tapSquare(.named("d5"))
        XCTAssertEqual(SoundCues.landing(c.animationBatch, step: 0).sounds.map(\.cue), [.capture])
    }

    func testRejectedTapsCountOnlyFailedMoveAttempts() {
        let c = duel()
        c.tapSquare(.named("e5"))                 // nothing selected: plain miss, no "nope"
        XCTAssertEqual(c.rejectedTaps, 0)
        c.tapSquare(.named("e2"))
        c.tapSquare(.named("e5"))                 // pawn can't go there
        XCTAssertEqual(c.rejectedTaps, 1)
        c.tapSquare(.named("g1"))
        c.tapSquare(.named("b1"))                 // switching to another own piece is not a rejection
        XCTAssertEqual(c.rejectedTaps, 1)
        c.tapSquare(.named("b1"))                 // tapping the selected piece again just deselects
        XCTAssertEqual(c.rejectedTaps, 1)
        c.tapSquare(.named("b1"))
        c.tapSquare(.named("c3"))                 // a legal move
        XCTAssertEqual(c.rejectedTaps, 1)
    }

    func testEveryCueHasAFile() {
        let names = Set(SoundCue.allCases.map(\.fileName))
        XCTAssertEqual(names.count, SoundCue.allCases.count)
        XCTAssertTrue(names.allSatisfy { $0.hasPrefix("sfx-") })
    }
}
