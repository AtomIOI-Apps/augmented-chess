import XCTest
@testable import AppCore

final class BoardLookTests: XCTestCase {
    private let phones = [CGSize(width: 393, height: 852), CGSize(width: 375, height: 667), CGSize(width: 440, height: 956)]
    private let framings: [GardenSeat.Framing] = [.match, .fitted]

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
            XCTAssertLessThan(motion.look.x, -feel.limit(zoom: 1))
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
            motion.release(at: on(size, 0.5, 0.5), size: size, framing: framing)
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
            motion.release(at: on(size, 0.5, 0.5), flick: CGPoint(x: -300, y: 0), size: size)
            settle(&motion, rate: rate)
            XCTAssertGreaterThan(motion.look.x, before.x + 0.02, "the board runs on to the left")
            for _ in 0..<3 {
                motion.grab()
                motion.release(at: on(size, 0.5, 0.5), flick: CGPoint(x: -90_000, y: 90_000), size: size)
                settle(&motion, rate: rate)
            }
            let limit = feel.limit(zoom: motion.look.zoom)
            XCTAssertEqual(motion.look.x, limit, accuracy: 1e-9)
            XCTAssertEqual(motion.look.z, -limit, accuracy: 1e-9)
            motion.grab()
            motion.release(at: on(size, 0.5, 0.5), flick: CGPoint(x: 600, y: -90_000), swings: true, size: size)
            settle(&motion, rate: rate)
            XCTAssertLessThan(motion.look.turn, -0.5)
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

    /// The camera stays over the garden: clear of the pieces and inside the ring of trees.
    func testTheCameraStaysInTheGarden() {
        let feel = BoardLookFeel.standard
        for size in phones {
            for framing in framings {
                let seat = GardenSeat(size: size, framing: framing).pitch
                for zoom in [feel.minZoom, 1, feel.maxZoom] {
                    for pitch in [feel.lowest, feel.highest] {
                        let at = GardenSeat.boardCamera(BoardLook(zoom: zoom, lean: pitch - seat), size: size, framing: framing)
                        XCTAssertGreaterThan(at.y, 0.4)
                        XCTAssertLessThan(abs(at.z) * GardenSeat.boardScale, 29)
                    }
                }
            }
        }
    }

    func testGoingHome() {
        let size = phones[0]
        var motion = zoomed(2.5, size: size)
        for _ in 0..<5 { motion.swing(from: .zero, to: CGPoint(x: -390, y: -30), size: size) }
        XCTAssertGreaterThan(motion.look.turn, 2 * .pi)
        motion.release(at: on(size, 0.5, 0.5), size: size)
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
        motion.release(at: on(size, 0.5, 0.5), flick: CGPoint(x: 800, y: 0), swings: true, size: size)
        motion.step(1.0 / 60)
        motion.grab()
        let held = motion.look
        motion.step(1)
        XCTAssertEqual(motion.look, held)
    }
}
