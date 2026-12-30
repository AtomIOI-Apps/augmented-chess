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
    func testAtRestNothingChanges() {
        for size in phones {
            for framing in framings {
                let camera = GardenFlight.camera(at: GardenFlight.duration, idle: 0, size: size, framing: framing)
                XCTAssertEqual(camera.looking(.rest, size: size, framing: framing), camera)
                let seat = GardenSeat(size: size, framing: framing).boardCamera
                let at = GardenSeat.boardCamera(.rest, size: size, framing: framing)
                XCTAssertEqual(at.x, 0)
                XCTAssertEqual(at.y, seat.y, accuracy: 1e-12)
                XCTAssertEqual(at.z, seat.z, accuracy: 1e-12)
            }
        }
    }

    /// What lies under the middle of the fingers stays there while they pan and pinch.
    func testTheBoardStaysUnderTheFingers() throws {
        for size in phones {
            for framing in framings {
                var motion = zoomed(2, size: size, framing: framing)
                let lens = BoardLens(size: size, framing: framing)
                var finger = on(size, 0.45, 0.5)
                let held = lens.boardPoint(finger, look: motion.look)
                for (dx, dy, spread) in [(6.0, -9.0, 1.05), (-10.0, 4.0, 1.04), (5.0, 7.0, 0.97)] {
                    let next = CGPoint(x: Double(finger.x) + dx, y: Double(finger.y) + dy)
                    motion.drag(from: finger, to: next, spread: spread, size: size, framing: framing)
                    finger = next
                    let seen = try XCTUnwrap(GardenSeat.screenPoint(boardX: held.x, boardZ: held.z, size: size,
                                                                    framing: framing, look: motion.look))
                    XCTAssertEqual(seen.x * Double(size.width), Double(finger.x), accuracy: 0.01)
                    XCTAssertEqual(seen.y * Double(size.height), Double(finger.y), accuracy: 0.01)
                }
            }
        }
    }

    func testPullsGiveWayButStop() {
        let size = phones[0], feel = BoardLookFeel.standard
        var motion = BoardLookMotion()
        motion.grab()
        // The whole board is in view: the pan only gives a little.
        for _ in 0..<200 { motion.drag(from: on(size, 0.5, 0.5), to: on(size, 0.6, 0.6), size: size) }
        XCTAssertLessThan(motion.look.x, -0.05)
        XCTAssertGreaterThanOrEqual(motion.look.x, -feel.panGive)
        for _ in 0..<200 { motion.drag(from: on(size, 0.5, 0.5), to: on(size, 0.5, 0.5), spread: 1.2, size: size) }
        XCTAssertGreaterThan(motion.look.zoom, feel.maxZoom)
        XCTAssertLessThanOrEqual(motion.look.zoom, feel.maxZoom * exp(feel.zoomGive))
        for _ in 0..<400 { motion.drag(from: on(size, 0.5, 0.5), to: on(size, 0.5, 0.5), spread: 0.8, size: size) }
        XCTAssertLessThan(motion.look.zoom, 1)
        XCTAssertGreaterThanOrEqual(motion.look.zoom, exp(-feel.zoomGive))
        motion.release(at: on(size, 0.5, 0.5), size: size)
        settle(&motion)
        XCTAssertEqual(motion.look, .rest)
    }

    func testAFlickRunsOnAndEndsInside() {
        let size = phones[0], feel = BoardLookFeel.standard
        for rate in [60.0, 120] {
            var motion = zoomed(2.5, size: size)
            let before = motion.look
            motion.release(at: on(size, 0.5, 0.5), speed: CGPoint(x: -300, y: 0), size: size)
            settle(&motion, rate: rate)
            XCTAssertGreaterThan(motion.look.x, before.x + 0.02, "the board runs on to the left")
            for _ in 0..<3 {
                motion.grab()
                motion.release(at: on(size, 0.5, 0.5), speed: CGPoint(x: -90_000, y: 90_000), size: size)
                settle(&motion, rate: rate)
            }
            let limit = feel.limit(zoom: motion.look.zoom)
            XCTAssertEqual(motion.look.x, limit, accuracy: 1e-9)
            XCTAssertEqual(motion.look.z, -limit, accuracy: 1e-9)
            XCTAssertEqual(motion.look.zoom, 2.5, accuracy: 1e-9)
        }
    }

    /// Every square can be brought to where nothing covers it.
    func testCornersCanBeSeenZoomedIn() throws {
        for size in phones {
            for zoom in [1.5, 2, 3] {
                let limit = BoardLookFeel.standard.limit(zoom: zoom)
                for (x, z) in [(-1.0, -1.0), (1, -1), (-1, 1), (1, 1)] {
                    let look = BoardLook(x: x * limit, z: z * limit, zoom: zoom)
                    let p = try XCTUnwrap(GardenSeat.screenPoint(boardX: x * 0.42, boardZ: z * 0.42, size: size, look: look))
                    XCTAssertTrue((0.05...0.95).contains(p.x), "\(p)")
                    XCTAssertTrue((0.14...0.80).contains(p.y), "\(p)")
                }
            }
        }
    }

    func testGoingHome() {
        let size = phones[0]
        var motion = zoomed(2.5, size: size)
        motion.release(at: on(size, 0.5, 0.5), size: size)
        settle(&motion)
        XCTAssertFalse(motion.look.isRest)
        var calm = motion
        calm.goHome(reduceMotion: true)
        XCTAssertEqual(calm.look, .rest)
        XCTAssertFalse(calm.isMoving)
        motion.goHome()
        var last = motion.look.zoom
        while motion.isMoving {
            motion.step(1.0 / 60)
            XCTAssertLessThanOrEqual(motion.look.zoom, last)
            last = motion.look.zoom
        }
        XCTAssertEqual(motion.look, .rest)
    }

    func testAFingerStopsTheView() {
        let size = phones[0]
        var motion = zoomed(2, size: size)
        motion.release(at: on(size, 0.5, 0.5), speed: CGPoint(x: 800, y: 0), size: size)
        motion.step(1.0 / 60)
        motion.grab()
        let held = motion.look
        motion.step(1)
        XCTAssertEqual(motion.look, held)
    }
}
