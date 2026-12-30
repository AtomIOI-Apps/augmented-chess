import XCTest
@testable import AppCore

final class GardenSeatTests: XCTestCase {
    private let phone = CGSize(width: 393, height: 852)
    /// Usual, large and short phones, and a tablet.
    private let screens = [CGSize(width: 393, height: 852), CGSize(width: 440, height: 956),
                           CGSize(width: 375, height: 667), CGSize(width: 834, height: 1194)]

    /// Printed by the approved web mock-up (design-refs/match-sim): time, x, y, z, centre, pitch,
    /// focal, roll, gate, then where the point (1, 1.3, 25) lands on a 393 x 852 screen.
    /// Since then the picture's centre stays at 0.5 all the way, so that the whole arch shows at rest.
    /// The mock-up flies for 1.35 s; the app takes the same path in `GardenFlight.duration`.
    private let mockUpLength = 1.35
    private let fittedMockUp: [[Double]] = [
        [0, 0, 1.75, -1.6, 0.5, 0, 560, 0, 0, 217.552632, 435.473684],
        [0.3, 0.245108, 1.974976, 1.586671, 0.5, 0.008695, 560, 0.034468, 0.693323, 214.551672, 437.271864],
        [0.6, 0.060804, 2.094683, 10.279296, 0.5, 0.035912, 560, 0.011971, 1, 232.182436, 436.092204],
        [0.8, -0.07164, 2.085296, 15.895178, 0.5, 0.056024, 560, -0.019233, 1, 262.197914, 442.812875],
        [1, -0.082823, 9.397288, 19.703179, 0.5, 0.948541, 960.996622, -0.034941, 1, 304.144136, 467.319253],
        [1.2, -0.022855, 12.064052, 21.290487, 0.5, 1.210704, 1112.96355, -0.022498, 1, 296.528304, 457.413363],
        [1.35, 0, 11.976189, 21.455151, 0.5, 1.22173, 1114.690839, 0, 1, 295.629928, 457.761533]
    ]
    private let matchMockUp: [[Double]] = [
        [0, 0, 1.75, -1.6, 0.5, 0, 560, 0, 0, 217.552632, 435.473684],
        [0.3, 0.245108, 1.974976, 1.745758, 0.5, 0.008753, 560, 0.034468, 0.693323, 214.675114, 437.349562],
        [0.6, 0.060804, 2.094683, 10.872341, 0.5, 0.037372, 560, 0.011971, 1, 233.676214, 436.539587],
        [0.8, -0.07164, 2.205112, 16.768581, 0.5, 0.075408, 568.687871, -0.019233, 1, 270.136137, 445.405507],
        [1, -0.082823, 11.301317, 20.766687, 0.5, 1.127331, 1234.111553, -0.034941, 1, 319.660218, 479.169168],
        [1.2, -0.022855, 13.632691, 22.433237, 0.5, 1.332047, 1412.940592, -0.022498, 1, 311.293258, 473.425093],
        [1.35, 0, 13.539922, 22.606121, 0.5, 1.343904, 1414.89386, 0, 1, 310.011892, 473.772593]
    ]
    private let framings: [GardenSeat.Framing] = [.match, .fitted]

    func testFlightMatchesTheApprovedMockUp() throws {
        try checkFlight(fittedMockUp, .fitted)
        try checkFlight(matchMockUp, .match)
    }

    private func checkFlight(_ rows: [[Double]], _ framing: GardenSeat.Framing) throws {
        for row in rows {
            let camera = GardenFlight.camera(at: row[0] / mockUpLength * GardenFlight.duration, idle: 0, size: phone,
                                             framing: framing)
            let p = try XCTUnwrap(GardenScene.project(x: 1, y: 1.3, z: 25, camera: camera, size: phone))
            let values = [camera.x, camera.y, camera.z, camera.centre, camera.pitch, camera.focal,
                          camera.roll, camera.gate, p.x, p.y]
            for (index, value) in values.enumerated() {
                XCTAssertEqual(value, row[index + 1], accuracy: 1e-4, "\(framing), t = \(row[0]), value \(index)")
            }
        }
    }

    func testTheBoardLiesOnTheTableOnEveryScreen() throws {
        for framing in framings {
            // In a match the table runs off the sides; only the squares and their frame must be in view.
            let edge = framing == .match ? 0.48 : 0.54
            for size in screens {
                let near = try XCTUnwrap(GardenSeat.screenPoint(boardX: edge, boardZ: edge, size: size, framing: framing))
                let far = try XCTUnwrap(GardenSeat.screenPoint(boardX: -edge, boardZ: -edge, size: size, framing: framing))
                let middle = try XCTUnwrap(GardenSeat.screenPoint(boardX: 0, boardZ: 0, size: size, framing: framing))
                XCTAssertEqual(middle.x, 0.5, accuracy: 1e-9)
                XCTAssertEqual(middle.y, framing.boardCentre(size: size), accuracy: 1e-9)
                XCTAssertTrue(near.x < 1 && far.x > 0, "\(framing), \(size)")
                XCTAssertTrue(far.y > 0.2 && near.y < 0.8, "the board clears the HUD: \(framing), \(size)")
            }
        }
    }

    func testTheBoardsMiddleFollowsTheShapeOfTheScreen() {
        XCTAssertEqual(GardenSeat.Framing.match.boardCentre(size: CGSize(width: 375, height: 667)), 320.0 / 667, accuracy: 1e-9)
        XCTAssertEqual(GardenSeat.Framing.match.boardCentre(size: phone), 424.0 / 852, accuracy: 1e-9)
        for size in screens {
            XCTAssertEqual(GardenSeat.Framing.fitted.boardCentre(size: size), 415.0 / 852, accuracy: 1e-9)
        }
    }

    /// The review and the loop on a card's page keep the seat they were designed for.
    func testTheFittedSeatHasNotMoved() {
        let camera = GardenSeat(size: phone, framing: .fitted).boardCamera
        XCTAssertEqual(camera.y, 3.545396, accuracy: 1e-5)
        XCTAssertEqual(camera.z, 1.328283, accuracy: 1e-5)
    }

    /// The 3D board draws with its own camera: at `boardCamera`, with the framing's tilt and field of view.
    func testBoardCameraAgreesWithTheGarden() throws {
        for framing in framings { try checkBoardCamera(framing) }
    }

    private func checkBoardCamera(_ framing: GardenSeat.Framing) throws {
        for size in screens {
            let seat = GardenSeat(size: size, framing: framing), camera = seat.boardCamera
            let lens = Double(size.height) / 2 / tan(framing.fieldOfViewDegrees / 2 * .pi / 180)
            for (x, z) in [(0.42, 0.42), (-0.42, -0.42), (0.1, -0.3), (0, 0)] {
                let dy = -camera.y, dz = camera.z - z
                let depth = dz * cos(seat.pitch) - dy * sin(seat.pitch)
                let up = dy * cos(seat.pitch) + dz * sin(seat.pitch)
                let p = try XCTUnwrap(GardenSeat.screenPoint(boardX: x, boardZ: z, size: size, framing: framing))
                XCTAssertEqual(p.x * Double(size.width), Double(size.width) / 2 + lens * x / depth, accuracy: 1e-6)
                XCTAssertEqual(p.y * Double(size.height), Double(size.height) / 2 - lens * up / depth, accuracy: 1e-6)
            }
        }
    }

    func testCameraStaysUnderBothArchesAndTheyNeverComeBack() {
        for framing in framings { checkArches(framing) }
    }

    private func checkArches(_ framing: GardenSeat.Framing) {
        for size in screens {
            var passed: Set<Double> = []
            for t in (0...135).map({ Double($0) / 100 }) {
                let camera = GardenFlight.camera(at: t, idle: 0, size: size, framing: framing)
                if camera.z < 17.4 { XCTAssertLessThan(camera.y, 3.2, "t = \(t) on \(size)") }
                let arches = GardenScene.visibleProps(camera: camera, size: size)
                    .filter { $0.prop.sprite.hasPrefix("garden-arch") }.map(\.prop.z)
                XCTAssertTrue(passed.isDisjoint(with: arches), "t = \(t) on \(size)")
                for z in [7, 17.4] where z - camera.z < GardenScene.minimumDepth { passed.insert(z) }
            }
            XCTAssertEqual(passed.count, 2)
        }
    }

    func testSquareCentresRunFromA1AtTheFrontLeft() {
        let a1 = GardenSeat.squareCentre(file: 0, rank: 0)
        XCTAssertEqual(a1.x, -0.42, accuracy: 1e-9)
        XCTAssertEqual(a1.z, 0.42, accuracy: 1e-9)
        let black = GardenSeat.squareCentre(file: 0, rank: 0, flipped: true)
        XCTAssertEqual(black.x, 0.42, accuracy: 1e-9)
        XCTAssertEqual(black.z, -0.42, accuracy: 1e-9)
    }

    /// The drawn table must follow the 3D camera: compared with a camera that really moves.
    func testCloseUpMatchesTheMovedCamera() {
        for framing in framings { checkCloseUp(framing) }
    }

    private func checkCloseUp(_ framing: GardenSeat.Framing) {
        for (width, height) in [(375.0, 667.0), (393.0, 852.0), (440.0, 956.0)] {
            let size = CGSize(width: width, height: height)
            let seat = GardenSeat(size: size, framing: framing)
            let lens = 0.5 / tan(framing.fieldOfViewDegrees * .pi / 360) * height
            func see(_ x: Double, _ z: Double, from c: (x: Double, y: Double, z: Double)) -> (x: Double, y: Double) {
                let ahead = c.z - z
                let depth = c.y * sin(seat.pitch) + ahead * cos(seat.pitch)
                let up = ahead * sin(seat.pitch) - c.y * cos(seat.pitch)
                return (width / 2 + (x - c.x) / depth * lens, height / 2 - up / depth * lens)
            }
            let rest = (x: 0.0, y: seat.boardCamera.y, z: seat.boardCamera.z)
            for (file, rank) in [(4, 7), (0, 0), (7, 3)] {
                let king = GardenSeat.squareCentre(file: file, rank: rank)
                for fraction in [0.0, 0.07, 0.2] {
                    let near = (x: king.x * fraction, y: rest.y * (1 - fraction),
                                z: rest.z + (king.z - rest.z) * fraction)
                    let move = GardenSeat.closeUp(boardX: king.x, boardZ: king.z, by: fraction, size: size,
                                                   framing: framing)
                    for (x, z) in [(-0.54, -0.54), (0.54, -0.54), (0.54, 0.54), (-0.54, 0.54), (king.x, king.z)] {
                        let before = see(x, z, from: rest), after = see(x, z, from: near)
                        let drawn = move.apply(x: before.x, y: before.y)
                        XCTAssertEqual(drawn.x, after.x, accuracy: 1e-6)
                        XCTAssertEqual(drawn.y, after.y, accuracy: 1e-6)
                    }
                    // The picture still covers the whole view.
                    let topLeft = move.apply(x: 0, y: 0), bottomRight = move.apply(x: width, y: height)
                    XCTAssertLessThanOrEqual(max(topLeft.x, topLeft.y), 1e-9)
                    XCTAssertGreaterThanOrEqual(bottomRight.x, width - 1e-9)
                    XCTAssertGreaterThanOrEqual(bottomRight.y, height - 1e-9)
                }
            }
        }
    }

    func testPedestalAreaStartsAtTheNearTableEdge() throws {
        let size = CGSize(width: 393, height: 852)
        for time in [0.63, 0.77, GardenFlight.duration] {
            let camera = GardenFlight.camera(at: time, idle: 0, size: size)
            let edge = try XCTUnwrap(GardenScene.project(x: 0, y: GardenScene.tableTop, z: GardenScene.tableFront,
                                                         camera: camera, size: size))
            guard let area = GardenScene.pedestalArea(camera: camera, size: size) else { continue }
            XCTAssertEqual(area.minY, edge.y, accuracy: 1e-6)
            XCTAssertGreaterThan(area.width, 0)
        }
    }
}
