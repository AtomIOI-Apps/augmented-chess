import XCTest
@testable import AppCore

final class GardenSceneTests: XCTestCase {
    private let phones = [CGSize(width: 393, height: 852), CGSize(width: 440, height: 956)]

    private var flightTimes: [TimeInterval] {
        (0...230).map { Double($0) / 100 }
    }

    func testRestCameraStandsBeforeTheClosedGate() {
        for idle in [0.0, 3, 12.5] {
            let camera = GardenFlight.camera(at: nil, idle: idle)
            XCTAssertEqual(camera.gate, 0)
            XCTAssertEqual(camera.z, 0)
            XCTAssertEqual(camera.roll, 0)
            XCTAssertLessThanOrEqual(abs(camera.x), 0.1)
            XCTAssertEqual(camera.y, 1.75, accuracy: 0.031)
        }
        let still = GardenFlight.camera(at: nil, idle: 0)
        XCTAssertEqual(still, GardenCamera(x: 0, y: 1.75, z: 0, horizon: 0.335, roll: 0, gate: 0))
    }

    func testFlightEndsThroughTheOpenGate() {
        let end = GardenFlight.camera(at: GardenFlight.duration, idle: 0)
        XCTAssertEqual(end.gate, 1, accuracy: 1e-9)
        XCTAssertEqual(end.z, 19.3, accuracy: 0.05)
        XCTAssertEqual(end.y, 4.6, accuracy: 1e-9)
        XCTAssertEqual(end.horizon, 0.13, accuracy: 1e-9)
        XCTAssertEqual(end.roll, 0, accuracy: 1e-9)
        XCTAssertEqual(end.x, 0, accuracy: 1e-9)
        // Time past the end holds the last frame.
        XCTAssertEqual(GardenFlight.camera(at: 10, idle: 0), end)
    }

    func testCameraNeverMovesBackwards() {
        var last = -1.0
        for t in flightTimes {
            let z = GardenFlight.camera(at: t, idle: 0).z
            XCTAssertGreaterThanOrEqual(z, last, "t = \(t)")
            last = z
        }
    }

    func testNearerObjectsProjectLarger() throws {
        let camera = GardenFlight.camera(at: nil, idle: 0)
        let size = phones[0]
        func width(atZ z: Double) throws -> Double {
            let a = try XCTUnwrap(GardenScene.project(x: -0.5, y: 0, z: z, camera: camera, size: size))
            let b = try XCTUnwrap(GardenScene.project(x: 0.5, y: 0, z: z, camera: camera, size: size))
            return b.x - a.x
        }
        XCTAssertGreaterThan(try width(atZ: 5), try width(atZ: 10))
        XCTAssertEqual(try width(atZ: 5), 560.0 / 5, accuracy: 1e-9)
    }

    func testObjectsBehindTheCameraAreNotProjected() {
        let camera = GardenCamera(x: 0, y: 1.75, z: 10, horizon: 0.335, roll: 0, gate: 1)
        let size = phones[0]
        XCTAssertNil(GardenScene.project(x: 0, y: 0, z: 9, camera: camera, size: size))
        XCTAssertNil(GardenScene.project(x: 0, y: 0, z: 10.34, camera: camera, size: size))
        XCTAssertNotNil(GardenScene.project(x: 0, y: 0, z: 10.36, camera: camera, size: size))
    }

    func testWholeChessTableIsOnScreenAtTheEnd() throws {
        let camera = GardenFlight.camera(at: GardenFlight.duration, idle: 0)
        let half = 4 * GardenScene.tableSquare
        let far = GardenScene.tableZ + 8 * GardenScene.tableSquare
        XCTAssertEqual(half, 1.44, accuracy: 1e-9)
        XCTAssertEqual(far, 26.88, accuracy: 1e-9)
        for size in phones {
            for x in [-half, half] {
                for z in [GardenScene.tableZ, far] {
                    let p = try XCTUnwrap(GardenScene.project(x: x, y: GardenScene.tableTop, z: z,
                                                              camera: camera, size: size))
                    let width = Double(size.width), height = Double(size.height)
                    let drawnX = width / 2 + (p.x - width / 2) * GardenScene.overscan
                    let drawnY = height / 2 + (p.y - height / 2) * GardenScene.overscan
                    XCTAssertTrue((0...width).contains(drawnX), "x \(drawnX) on \(size)")
                    XCTAssertTrue((0...height).contains(drawnY), "y \(drawnY) on \(size)")
                }
            }
        }
    }

    func testPropsAreSortedFarToNear() {
        let depths = GardenScene.props.map(\.z)
        XCTAssertEqual(depths, depths.sorted(by: >))
        XCTAssertEqual(GardenScene.props.first?.sprite, "garden-trees")
        XCTAssertTrue(GardenScene.props.allSatisfy { $0.sprite.hasPrefix("garden-") })
        XCTAssertEqual(GardenScene.props.filter { $0.sprite == "garden-arch" }.map(\.z), [7])
    }

    func testGeneratorIsDeterministic() {
        var a = GardenRandom(seed: 7), b = GardenRandom(seed: 7)
        XCTAssertEqual(a.next(), 7.0 * 16_807 / 2_147_483_647)
        _ = b.next()
        for _ in 0..<1000 {
            let value = a.next()
            XCTAssertEqual(value, b.next())
            XCTAssertTrue((0..<1).contains(value))
        }
        XCTAssertEqual(GardenScene.makePetals(seed: 11), GardenScene.petals)
        XCTAssertEqual(GardenScene.makeDapples(seed: 7), GardenScene.dapples)
        XCTAssertEqual(GardenScene.petals.count, 110)
        XCTAssertEqual(GardenScene.dapples.count, 90)
    }

    func testPetalsStayInTheAirAsTheyFall() {
        for petal in GardenScene.petals {
            for time in [0.0, 1, 100, 800_000_000] {
                XCTAssertTrue((0...6).contains(petal.position(at: time).y))
            }
        }
    }
}
