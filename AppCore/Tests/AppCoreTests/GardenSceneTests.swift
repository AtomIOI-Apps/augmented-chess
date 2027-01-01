import XCTest
@testable import AppCore

final class GardenSceneTests: XCTestCase {
    private let phones = [CGSize(width: 393, height: 852), CGSize(width: 440, height: 956)]

    private var flightTimes: [TimeInterval] {
        (0...135).map { GardenFlight.duration * Double($0) / 135 }
    }

    func testRestCameraStandsBeforeTheClosedGate() {
        for idle in [0.0, 3, 12.5] {
            let camera = GardenFlight.camera(at: nil, idle: idle, size: phones[0])
            XCTAssertEqual(camera.gate, 0)
            XCTAssertEqual(camera.z, -1.6)
            XCTAssertEqual(camera.roll, 0)
            XCTAssertLessThanOrEqual(abs(camera.x), 0.1)
            XCTAssertEqual(camera.y, 1.75, accuracy: 0.031)
        }
        let still = GardenFlight.camera(at: nil, idle: 0, size: phones[0])
        XCTAssertEqual(still, GardenCamera(x: 0, y: 1.75, z: -1.6, centre: 0.5, roll: 0, gate: 0))
    }

    /// The sign-up screen puts the arch between its title and its buttons.
    func testTheArchStandsWhereItIsAskedFor() throws {
        for size in phones + [CGSize(width: 375, height: 667)] {
            let height = Double(size.height)
            for (top, foot) in [(height * 0.29, height * 0.78), (height * 0.27, height * 0.64)] {
                let camera = GardenCamera.framingArch(top: top, foot: foot, gate: 0.6, idle: 0, size: size)
                XCTAssertEqual(camera.gate, 0.6)
                let arch = try XCTUnwrap(GardenScene.visibleProps(camera: camera, size: size)
                    .first { $0.prop.sprite == "garden-arch" }).rect
                XCTAssertEqual(GardenScene.rolled(x: 0, y: Double(arch.minY), roll: 0, size: size).y, top, accuracy: 0.01)
                XCTAssertEqual(GardenScene.rolled(x: 0, y: Double(arch.maxY), roll: 0, size: size).y, foot, accuracy: 0.01)
            }
            // Asked for its place at rest, the camera has not moved.
            let still = GardenCamera.framingArch(top: GardenCamera.archAtRest.top * height,
                                                 foot: GardenCamera.archAtRest.foot * height, gate: 0, idle: 0, size: size)
            let rest = GardenFlight.camera(at: nil, idle: 0, size: size)
            XCTAssertEqual(still.z, rest.z, accuracy: 0.001)
            XCTAssertEqual(still.centre, rest.centre, accuracy: 0.001)
        }
    }

    /// Nothing of the arch is cut off, and it clears the status bar and the start panel.
    func testTheWholeArchIsInViewAtRest() throws {
        for size in phones + [CGSize(width: 375, height: 667)] {
            for idle in [0.0, 3, 9] {
                let camera = GardenFlight.camera(at: nil, idle: idle, size: size)
                let arch = try XCTUnwrap(GardenScene.visibleProps(camera: camera, size: size)
                    .first { $0.prop.sprite == "garden-arch" }).rect
                let top = GardenScene.rolled(x: Double(arch.minX), y: Double(arch.minY), roll: 0, size: size)
                let foot = GardenScene.rolled(x: Double(arch.maxX), y: Double(arch.maxY), roll: 0, size: size)
                XCTAssertGreaterThan(top.y, 65)
                XCTAssertLessThan(foot.y, Double(size.height) * 2 / 3)
                XCTAssertGreaterThan(top.x, 0)
                XCTAssertLessThan(foot.x, Double(size.width))
            }
        }
    }

    func testFlightEndsThroughTheOpenGate() {
        let end = GardenFlight.camera(at: GardenFlight.duration, idle: 0, size: phones[0])
        XCTAssertEqual(end.gate, 1, accuracy: 1e-9)
        let seat = GardenSeat(size: phones[0])
        XCTAssertEqual(end.z, seat.z, accuracy: 1e-9)
        XCTAssertEqual(end.y, seat.y, accuracy: 1e-9)
        XCTAssertEqual(end.pitch, seat.pitch, accuracy: 1e-9)
        XCTAssertEqual(end.centre, 0.5, accuracy: 1e-9)
        XCTAssertEqual(end.roll, 0, accuracy: 1e-9)
        XCTAssertEqual(end.x, 0, accuracy: 1e-9)
        // Time past the end holds the last frame.
        XCTAssertEqual(GardenFlight.camera(at: 10, idle: 0, size: phones[0]), end)
    }

    func testCameraNeverMovesBackwards() {
        var last = -1.6
        for t in flightTimes {
            let z = GardenFlight.camera(at: t, idle: 0, size: phones[0]).z
            XCTAssertGreaterThanOrEqual(z, last, "t = \(t)")
            last = z
        }
    }

    func testNearerObjectsProjectLarger() throws {
        let camera = GardenFlight.camera(at: nil, idle: 0, size: phones[0])
        let size = phones[0]
        func width(atZ z: Double) throws -> Double {
            let a = try XCTUnwrap(GardenScene.project(x: -0.5, y: 0, z: z, camera: camera, size: size))
            let b = try XCTUnwrap(GardenScene.project(x: 0.5, y: 0, z: z, camera: camera, size: size))
            return b.x - a.x
        }
        XCTAssertGreaterThan(try width(atZ: 5), try width(atZ: 10))
        XCTAssertEqual(try width(atZ: 5), 560.0 / 6.6, accuracy: 1e-9)
    }

    func testObjectsBehindTheCameraAreNotProjected() {
        let camera = GardenCamera(x: 0, y: 1.75, z: 10, centre: 0.335, roll: 0, gate: 1)
        let size = phones[0]
        XCTAssertNil(GardenScene.project(x: 0, y: 0, z: 9, camera: camera, size: size))
        XCTAssertNil(GardenScene.project(x: 0, y: 0, z: 10.34, camera: camera, size: size))
        XCTAssertNotNil(GardenScene.project(x: 0, y: 0, z: 10.36, camera: camera, size: size))
    }

    func testWholeChessTableIsOnScreenAtTheEnd() throws {
        let camera = GardenFlight.camera(at: GardenFlight.duration, idle: 0, size: phones[0])
        let half = 4 * GardenScene.tableSquare
        let near = GardenScene.tableZ - half, far = GardenScene.tableZ + half
        XCTAssertEqual(GardenScene.tableTop, 1.3)
        XCTAssertEqual(half, 1.44, accuracy: 1e-9)
        for size in phones {
            for x in [-half, half] {
                for z in [near, far] {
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

    func testVisiblePropsKeepTheOrderAndSkipWhatCannotBeSeen() throws {
        for size in phones {
            for t in flightTimes {
                let camera = GardenFlight.camera(at: t, idle: 0, size: phones[0])
                let visible = GardenScene.visibleProps(camera: camera, size: size)
                let depths = visible.map(\.prop.z)
                XCTAssertEqual(depths, depths.sorted(by: >), "t = \(t)")
                XCTAssertTrue(visible.allSatisfy { $0.rect.width > 0 && $0.rect.height > 0 })
                XCTAssertTrue(visible.allSatisfy { $0.opacity > 0 && $0.opacity <= 1 })
            }
        }
        let rest = GardenScene.visibleProps(camera: GardenFlight.camera(at: nil, idle: 0, size: phones[0]), size: phones[0])
        let arch = try XCTUnwrap(rest.first { $0.prop.sprite == "garden-arch" })
        XCTAssertEqual(arch.opacity, 1)
        XCTAssertEqual(Double(arch.rect.midX), 196.5, accuracy: 1e-9)
        XCTAssertEqual(Double(arch.rect.width), 5.5 * 560 / 8.6, accuracy: 1e-9)
        // It stands on the ground: 1.75 below the eye.
        XCTAssertEqual(Double(arch.rect.maxY), 0.5 * 852 + 1.75 * 560 / 8.6, accuracy: 1e-9)
    }

    func testTableIsSkippedBehindTheClosedGate() {
        XCTAssertEqual(GardenScene.tableOpacity(camera: GardenFlight.camera(at: nil, idle: 3, size: phones[0])), 0)
        XCTAssertEqual(GardenScene.tableOpacity(camera: GardenFlight.camera(at: GardenFlight.duration, idle: 0, size: phones[0])), 1)
        var last = 0.0
        for t in flightTimes {
            let opacity = GardenScene.tableOpacity(camera: GardenFlight.camera(at: t, idle: 0, size: phones[0]))
            XCTAssertGreaterThanOrEqual(opacity, last)
            last = opacity
        }
    }

    func testTheFlightEndsAtTheMatchCamera() {
        for size in phones {
            let camera = GardenFlight.camera(at: GardenFlight.duration, idle: 0, size: size)
            let seat = GardenSeat(size: size)
            XCTAssertEqual(camera.onBoard.x, 0, accuracy: 1e-9)
            XCTAssertEqual(camera.onBoard.y, seat.boardCamera.y, accuracy: 1e-9)
            XCTAssertEqual(camera.onBoard.z, seat.boardCamera.z, accuracy: 1e-9)
            XCTAssertEqual(camera.pitch, seat.pitch, accuracy: 1e-9)
            // The garden is drawn enlarged; the 3D board's camera is not.
            XCTAssertEqual(camera.fieldOfViewDegrees(heights: 1 / GardenScene.overscan),
                           GardenSeat.Framing.match.fieldOfViewDegrees, accuracy: 1e-9)
        }
    }

    func testBoardAreaHoldsTheBoardAndItsPieces() throws {
        for size in phones {
            let view = CGRect(origin: .zero, size: size)
            for t in flightTimes {
                let camera = GardenFlight.camera(at: t, idle: 0, size: size)
                let area = try XCTUnwrap(GardenScene.boardArea(camera: camera, size: size), "at \(t)")
                XCTAssertTrue(view.contains(area))
                for x in [-0.42, 0.42] {
                    for z in [-0.42, 0.42] {
                        for y in [0, 0.238] {
                            let p = try XCTUnwrap(GardenScene.project(
                                x: x * GardenSeat.boardScale, y: GardenScene.boardSurface + y * GardenSeat.boardScale,
                                z: GardenScene.tableZ + z * GardenSeat.boardScale, camera: camera, size: size))
                            let at = CGPoint(x: p.x, y: p.y)
                            XCTAssertTrue(area.contains(at) || !view.contains(at), "\(at) at \(t)")
                        }
                    }
                }
            }
        }
    }

    func testUnrollingUndoesTheCameraRoll() {
        for size in phones {
            for roll in [-0.05, 0, 0.08] {
                let there = GardenScene.rolled(x: 31, y: 700, roll: roll, size: size)
                let back = GardenScene.unrolled(x: there.x, y: there.y, roll: roll, size: size)
                XCTAssertEqual(back.x, 31, accuracy: 1e-9)
                XCTAssertEqual(back.y, 700, accuracy: 1e-9)
            }
        }
        // Positive roll turns clockwise on screen, like GraphicsContext.rotate.
        let right = GardenScene.rolled(x: 393, y: 426, roll: 0.1, size: phones[0])
        XCTAssertGreaterThan(right.y, 426)
    }

    func testSurfacePointInvertsTheProjection() throws {
        for t in [0, 0.7, GardenFlight.duration] {
            let camera = GardenFlight.camera(at: t, idle: 0, size: phones[0])
            for y in [0, GardenScene.tableTop] {
                let z = camera.z + 4
                let p = try XCTUnwrap(GardenScene.project(x: 0.7, y: y, z: z, camera: camera, size: phones[0]))
                let back = try XCTUnwrap(GardenScene.surfacePoint(screenX: p.x, screenY: p.y, y: y,
                                                                  camera: camera, size: phones[0]))
                XCTAssertEqual(back.x, 0.7, accuracy: 1e-9)
                XCTAssertEqual(back.z, z, accuracy: 1e-9)
            }
            // Nothing above the horizon is ground, wherever the horizon is.
            let sky = camera.horizon * Double(phones[0].height) - 1
            XCTAssertNil(GardenScene.surfacePoint(screenX: 100, screenY: sky, y: 0, camera: camera, size: phones[0]))
        }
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
