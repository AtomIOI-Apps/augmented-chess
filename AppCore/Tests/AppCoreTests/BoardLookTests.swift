import XCTest
@testable import AppCore

final class BoardLookTests: XCTestCase {
    private let phones = [CGSize(width: 393, height: 852), CGSize(width: 375, height: 667), CGSize(width: 440, height: 956)]
    private let framings: [GardenSeat.Framing] = [.match, .fitted, .review]

    private func on(_ size: CGSize, _ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: x * Double(size.width), y: y * Double(size.height))
    }

    /// Zoomed in at the middle of the board.
    private func zoomed(_ spread: Double, size: CGSize, framing: GardenSeat.Framing = .match) -> BoardLookMotion {
        var motion = BoardLookMotion()
        motion.grab()
        let middle = on(size, 0.5, framing.boardCentre(size: size))
        motion.drag(from: middle, to: middle, spread: spread, size: size, framing: framing)
        return motion
    }

    private func settle(_ motion: inout BoardLookMotion, rate: Double = 60) {
        for _ in 0..<Int(rate * 5) where motion.isMoving { motion.step(1 / rate) }
        XCTAssertFalse(motion.isMoving, "the view comes to rest")
    }

    /// The first frame of a match must be the last one of the flight.
    func testAtRestTheCameraIsTheSeat() {
        for size in phones {
            for framing in framings {
                let seat = GardenSeat(size: size, framing: framing), at = GardenSeat.boardCamera(.rest, size: size, framing: framing)
                XCTAssertEqual(at.x, 0, accuracy: 1e-12)
                XCTAssertEqual(at.y, seat.boardCamera.y, accuracy: 1e-12)
                XCTAssertEqual(at.z, seat.boardCamera.z, accuracy: 1e-12)
                XCTAssertEqual(at.pitch, seat.pitch)
                XCTAssertEqual(at.turn, 0)
            }
        }
    }

    /// Right beside rest, the board's own projection and the drawn garden's agree.
    func testScreenPointsRunOnFromTheSeat() throws {
        let near = BoardLook(turn: 1e-9)
        for size in phones {
            for framing in framings {
                for (x, z, height) in [(-0.42, -0.42, 0.0), (0.42, 0.1, 0.2), (0.1, 0.42, 0.0)] {
                    let a = try XCTUnwrap(GardenSeat.screenPoint(boardX: x, boardZ: z, height: height, size: size, framing: framing))
                    let b = try XCTUnwrap(GardenSeat.screenPoint(boardX: x, boardZ: z, height: height, size: size, framing: framing, look: near))
                    XCTAssertEqual(a.x, b.x, accuracy: 1e-6)
                    XCTAssertEqual(a.y, b.y, accuracy: 1e-6)
                }
            }
        }
    }

    /// What lies under the middle of two fingers stays there while they move, pinch and twist, from any side.
    func testTheBoardStaysUnderTwoFingers() throws {
        for size in phones {
            for framing in framings {
                for (across, down) in [(0.0, 0.0), (150, 0), (-90, -120)] {
                    var motion = zoomed(2, size: size, framing: framing)
                    motion.swing(from: .zero, to: CGPoint(x: across, y: down), size: size, framing: framing)
                    let lens = BoardLens(size: size, framing: framing)
                    var finger = on(size, 0.45, 0.5)
                    let held = lens.boardPoint(finger, look: motion.look)
                    for (dx, dy, spread, twist) in [(6.0, -9.0, 1.05, 0.1), (-10.0, 4.0, 1.04, -0.3), (5.0, 7.0, 0.97, 0.05)] {
                        let next = CGPoint(x: Double(finger.x) + dx, y: Double(finger.y) + dy)
                        motion.drag(from: finger, to: next, spread: spread, twist: twist, size: size, framing: framing)
                        finger = next
                        let seen = try XCTUnwrap(GardenSeat.screenPoint(boardX: held.x, boardZ: held.z, size: size,
                                                                        framing: framing, look: motion.look))
                        XCTAssertEqual(seen.x * Double(size.width), Double(finger.x), accuracy: 0.01)
                        XCTAssertEqual(seen.y * Double(size.height), Double(finger.y), accuracy: 0.01)
                    }
                }
            }
        }
    }

    /// The near side of the board follows a finger to the right; a twist turns the board with the fingers.
    func testDirections() throws {
        let size = phones[0]
        func corner(_ look: BoardLook) throws -> (x: Double, y: Double) {
            try XCTUnwrap(GardenSeat.screenPoint(boardX: 0, boardZ: 0.4, size: size, look: look))
        }
        let before = try corner(.rest)
        var motion = BoardLookMotion()
        motion.grab()
        motion.swing(from: .zero, to: CGPoint(x: 30, y: 0), size: size)
        XCTAssertGreaterThan(try corner(motion.look).x, before.x + 0.02)
        var twisted = BoardLookMotion()
        twisted.grab()
        let middle = on(size, 0.5, 0.5)
        twisted.drag(from: middle, to: middle, twist: 0.3, size: size)
        XCTAssertLessThan(try corner(twisted.look).x, before.x - 0.02, "clockwise: the near side goes left")
        // Pulling up lowers the camera.
        var low = BoardLookMotion()
        low.grab()
        low.swing(from: .zero, to: CGPoint(x: 0, y: -100), size: size)
        XCTAssertLessThan(GardenSeat.boardCamera(low.look, size: size, framing: .match).pitch, GardenSeat(size: size).pitch - 0.2)
    }

    func testPullsGiveWayButStop() {
        let size = phones[0], feel = BoardLookFeel.standard
        for framing in framings {
            var motion = BoardLookMotion()
            motion.grab()
            for _ in 0..<200 { motion.drag(from: on(size, 0.5, 0.5), to: on(size, 0.6, 0.6), size: size, framing: framing) }
            XCTAssertLessThan(motion.look.x, -0.05)
            XCTAssertGreaterThanOrEqual(motion.look.x, -feel.limit(zoom: 1) - feel.panGive)
            for _ in 0..<200 { motion.drag(from: on(size, 0.5, 0.5), to: on(size, 0.5, 0.5), spread: 1.2, size: size, framing: framing) }
            XCTAssertGreaterThan(motion.look.zoom, feel.maxZoom)
            XCTAssertLessThanOrEqual(motion.look.zoom, feel.maxZoom * exp(feel.zoomGive))
            for _ in 0..<400 { motion.drag(from: on(size, 0.5, 0.5), to: on(size, 0.5, 0.5), spread: 0.8, size: size, framing: framing) }
            XCTAssertLessThan(motion.look.zoom, feel.minZoom)
            XCTAssertGreaterThanOrEqual(motion.look.zoom, feel.minZoom * exp(-feel.zoomGive))
            for (way, end) in [(-90.0, feel.lowest), (90, feel.highest)] {
                for _ in 0..<(way < 0 ? 60 : 160) { motion.swing(from: .zero, to: CGPoint(x: 0, y: way), size: size, framing: framing) }
                let pitch = GardenSeat.boardCamera(motion.look, size: size, framing: framing).pitch
                XCTAssertEqual(pitch, end, accuracy: feel.leanGive + 1e-9)
                XCTAssertGreaterThan((pitch - end) * way, 0, "a little past the end")
            }
            motion.release(size: size, framing: framing)
            settle(&motion)
            XCTAssertEqual(motion.look.zoom, feel.minZoom, accuracy: 1e-9)
            XCTAssertEqual(motion.look.x, 0, accuracy: 1e-9)
            XCTAssertEqual(GardenSeat.boardCamera(motion.look, size: size, framing: framing).pitch, feel.highest, accuracy: 1e-9)
        }
    }

    func testFlicksRunOnAndEndInside() {
        let size = phones[0], feel = BoardLookFeel.standard
        for rate in [60.0, 120] {
            var motion = zoomed(2.5, size: size)
            let before = motion.look
            motion.release(flick: CGPoint(x: -300, y: 0), size: size)
            settle(&motion, rate: rate)
            XCTAssertGreaterThan(motion.look.turn, before.turn + 0.2, "the board turns on")
            XCTAssertEqual(motion.look.zoom, 2.5, accuracy: 1e-9)
            motion.grab()
            motion.release(flick: CGPoint(x: 600, y: -90_000), size: size)
            settle(&motion, rate: rate)
            XCTAssertEqual(GardenSeat.boardCamera(motion.look, size: size, framing: .match).pitch, feel.lowest, accuracy: 1e-9)
        }
    }

    /// Every square can be brought to where nothing covers it.
    func testCornersCanBeSeenZoomedIn() throws {
        for size in phones {
            for zoom in [1.5, 2, 3] {
                let limit = BoardLookFeel.standard.limit(zoom: zoom)
                for (x, z) in [(-1.0, -1.0), (1, -1), (-1, 1), (1, 1)] {
                    let look = BoardLook(x: x * min(limit, 0.42), z: z * min(limit, 0.42), zoom: zoom)
                    let p = try XCTUnwrap(GardenSeat.screenPoint(boardX: x * 0.42, boardZ: z * 0.42, size: size, look: look))
                    XCTAssertTrue((0.05...0.95).contains(p.x), "\(p)")
                    XCTAssertTrue((0.14...0.80).contains(p.y), "\(p)")
                }
            }
        }
    }

    /// The camera stays clear of the pieces.
    func testTheCameraStaysOverThePieces() {
        let feel = BoardLookFeel.standard
        for size in phones {
            for framing in framings {
                let lean = feel.lowest - GardenSeat(size: size, framing: framing).pitch
                XCTAssertGreaterThan(GardenSeat.boardCamera(BoardLook(zoom: feel.maxZoom, lean: lean), size: size, framing: framing).y, 0.4)
            }
        }
    }

    // MARK: Two fingers

    func testASwipeWithUnsteadyFingersOnlyTurns() {
        var fingers = BoardLookFingers(), moved = 0.0
        for i in 0..<20 {
            let step = fingers.take(.init(swipe: CGPoint(x: 6, y: 1), spread: i % 2 == 0 ? 1.01 : 0.995, twist: 0.004))
            XCTAssertEqual(step.spread, 1)
            XCTAssertEqual(step.twist, 0)
            moved += Double(step.swipe.x)
        }
        XCTAssertTrue(fingers.swipes)
        XCTAssertFalse(fingers.pinches)
        XCTAssertEqual(moved, 120 - 10 * 6 / 37.0.squareRoot(), accuracy: 0.001, "all but the first 10 points")
    }

    func testAPinchThatDriftsOnlyZooms() {
        var fingers = BoardLookFingers()
        for _ in 0..<20 { XCTAssertEqual(fingers.take(.init(swipe: CGPoint(x: 1.5, y: 1), spread: 1.03)).swipe, .zero) }
        XCTAssertTrue(fingers.pinches)
        XCTAssertFalse(fingers.swipes)
    }

    /// Without lifting the fingers, a pinch can go over into a swipe and the other way round.
    func testBothTogether() {
        var fingers = BoardLookFingers()
        for _ in 0..<10 { _ = fingers.take(.init(spread: 1.03)) }
        for _ in 0..<10 { _ = fingers.take(.init(swipe: CGPoint(x: 8, y: 0))) }
        XCTAssertTrue(fingers.swipes && fingers.pinches)
        XCTAssertEqual(fingers.take(.init(swipe: CGPoint(x: 8, y: 2), spread: 1.02, twist: 0.01)),
                       .init(swipe: CGPoint(x: 8, y: 2), spread: 1.02, twist: 0.01))
    }

    /// Touches can come in a few large steps when the phone is busy.
    func testAQuickPinchIsNotLost() {
        var fingers = BoardLookFingers()
        let first = fingers.take(.init(swipe: CGPoint(x: 3, y: 2), spread: 1.6, twist: 0.05))
        XCTAssertEqual(first.spread, 1.6 * exp(-0.06), accuracy: 1e-9)
        XCTAssertEqual(first.twist, 0)
        XCTAssertEqual(first.swipe, .zero)
        XCTAssertEqual(fingers.take(.init(spread: 1.1)).spread, 1.1)
    }

    func testATwistTurns() {
        var fingers = BoardLookFingers(), turned = 0.0
        for _ in 0..<20 { turned += fingers.take(.init(twist: 0.03)).twist }
        XCTAssertGreaterThan(turned, 0.4)
    }

    func testGoingHome() {
        let size = phones[0]
        var motion = zoomed(2.5, size: size)
        for _ in 0..<5 { motion.swing(from: .zero, to: CGPoint(x: -390, y: -30), size: size) }
        XCTAssertGreaterThan(motion.look.turn, 2 * .pi)
        motion.release(size: size)
        settle(&motion)
        var calm = motion
        calm.goHome(reduceMotion: true)
        XCTAssertEqual(calm.look, .rest)
        XCTAssertFalse(calm.isMoving)
        motion.goHome()
        XCTAssertLessThanOrEqual(abs(motion.look.turn), .pi, "the short way round")
        settle(&motion)
        XCTAssertEqual(motion.look, .rest)
    }

    func testAFingerStopsTheView() {
        let size = phones[0]
        var motion = zoomed(2, size: size)
        motion.release(flick: CGPoint(x: 800, y: 0), size: size)
        motion.step(1.0 / 60)
        motion.grab()
        let held = motion.look
        motion.step(1)
        XCTAssertEqual(motion.look, held)
    }
}
