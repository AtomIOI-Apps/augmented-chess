import AppCore
import XCTest

/// Panning and zooming the 3D board with real touches.
final class BoardLookUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
    }

    // MARK: Helpers

    private func open(_ match: String) {
        app.launchArguments = ["-demo", "-uiTestMatch", "-uiTestCards", match]
        app.launch()
        wait("the board is ready", 25) { self.label("uiTestBoardReady") == "ready" }
        pause(0.5)
        XCTAssertEqual(look, .rest)
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    private func label(_ id: String) -> String { element(id).exists ? element(id).label : "" }
    private func pause(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    private func wait(_ what: String, _ timeout: TimeInterval = 5, line: UInt = #line, until done: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !done() {
            guard Date() < end else { return XCTFail(what, line: line) }
            pause(0.1)
        }
    }

    private var look: BoardLook {
        let parts = label("uiTestLook").split(separator: " ").compactMap { Double($0) }
        guard parts.count == 3 else { return BoardLook(zoom: -1) }
        return BoardLook(x: parts[0], z: parts[1], zoom: parts[2])
    }

    /// The report comes four times a second.
    private func settledLook() -> BoardLook {
        pause(1.2)
        return look
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func at(_ x: Double, _ y: Double) -> XCUICoordinate {
        element("board3D").coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    private func pan(from a: (Double, Double), to b: (Double, Double), hold: TimeInterval = 0.3) {
        at(a.0, a.1).press(forDuration: 0.02, thenDragTo: at(b.0, b.1), withVelocity: .slow, thenHoldForDuration: hold)
    }

    private func place(_ name: String, _ look: BoardLook) -> (x: Double, y: Double) {
        let codes = Array(name.utf8)
        let square = GardenSeat.squareCentre(file: Int(codes[0]) - 97, rank: Int(codes[1]) - 49)
        return GardenSeat.screenPoint(boardX: square.x, boardZ: square.z, size: element("board3D").frame.size, look: look) ?? (0, 0)
    }

    private func tap(_ name: String, _ look: BoardLook, line: UInt = #line) {
        let p = place(name, look)
        XCTAssertTrue((0.02...0.98).contains(p.x) && (0.15...0.75).contains(p.y), "\(name) is in view: \(p)", line: line)
        at(p.x, p.y).tap()
        wait("the tap reaches \(name), not \(label("uiTestLastTap"))", 2, line: line) { self.label("uiTestLastTap") == name }
    }

    // MARK: Tests

    func testPinchPanTapAndHome() {
        open("sixfold")
        shot("90-look-rest")
        XCTAssertFalse(app.buttons["boardLookHome"].exists)
        element("board3D").pinch(withScale: 2, velocity: 2)
        let near = settledLook()
        XCTAssertGreaterThan(near.zoom, 1.4)
        shot("91-look-near")

        // What was under the finger is where the finger went.
        let before = label("uiTestLastTap")
        pan(from: (0.5, 0.45), to: (0.35, 0.33))
        let moved = settledLook()
        XCTAssertGreaterThan(moved.x, near.x + 0.02)
        XCTAssertGreaterThan(moved.z, near.z + 0.02)
        XCTAssertEqual(moved.zoom, near.zoom, accuracy: 0.001)
        XCTAssertEqual(label("uiTestLastTap"), before, "a pan is no tap")
        shot("92-look-panned")

        // A move, found and played zoomed in.
        tap("f1", moved)
        shot("93-look-selected")
        pan(from: (0.4, 0.4), to: (0.75, 0.62))
        let there = settledLook()
        tap("b5", there)
        wait("the reply has come", 12) { self.label("uiTestPlacement") == "ok" }
        shot("94-look-played")
        XCTAssertEqual(settledLook(), there, "moves leave the view alone")

        app.buttons["boardLookHome"].tap()
        XCTAssertEqual(settledLook(), .rest)
        XCTAssertFalse(app.buttons["boardLookHome"].exists)
        shot("95-look-home")
    }

    func testPullsAtTheSeatSpringBack() {
        open("sixfold")
        pan(from: (0.5, 0.45), to: (0.8, 0.6), hold: 0)
        XCTAssertEqual(settledLook(), .rest)
        element("board3D").pinch(withScale: 0.5, velocity: -2)
        XCTAssertEqual(settledLook(), .rest)
        tap("f1", .rest)
    }

    /// The mate is seen from the seat, wherever the player looked before.
    func testMateBringsTheCameraHome() {
        open("sixthmate")
        element("board3D").pinch(withScale: 1.6, velocity: 1.5)
        XCTAssertGreaterThan(settledLook().zoom, 1.2)
        // To the near left corner, then up to the far one.
        pan(from: (0.3, 0.6), to: (0.8, 0.3))
        tap("a1", settledLook())
        pan(from: (0.3, 0.3), to: (0.4, 0.65))
        let there = settledLook()
        XCTAssertFalse(there.isRest)
        shot("96-look-before-mate")
        tap("a8", there)
        for i in 1...4 { shot("97-look-mate-\(i)") }
        XCTAssertTrue(element("resultTitle").waitForExistence(timeout: 20), "result")
        XCTAssertEqual(look, .rest)
        pause(1)
        shot("98-look-result")
    }
}
