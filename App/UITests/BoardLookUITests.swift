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
        // The garden around the board is built after the start; before that the board stays put.
        pause(3)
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
        guard parts.count == 5 else { return BoardLook(zoom: -1) }
        return BoardLook(x: parts[0], z: parts[1], zoom: parts[2], turn: parts[3], lean: parts[4])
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

    func testTurnPinchTapAndHome() {
        open("sixfold")
        shot("90-look-rest")
        XCTAssertFalse(app.buttons["boardLookHome"].exists)

        // The smallest swing there is: the drawn garden gives way to the real one, and nothing else may change.
        pan(from: (0.5, 0.5), to: (0.53, 0.5))
        let first = settledLook()
        XCTAssertLessThan(first.turn, 0)
        XCTAssertGreaterThan(first.turn, -0.3)
        shot("91-look-barely")

        let before = label("uiTestLastTap")
        pan(from: (0.4, 0.55), to: (0.7, 0.35))
        let turned = settledLook()
        XCTAssertLessThan(turned.turn, first.turn - 0.4)
        XCTAssertLessThan(turned.lean, -0.3)
        XCTAssertEqual(label("uiTestLastTap"), before, "a swing is no tap")
        shot("92-look-turned")

        // A move, played from here.
        tap("f1", turned)
        shot("93-look-selected")
        tap("b5", turned)
        wait("the reply has come", 12) { self.label("uiTestPlacement") == "ok" }
        shot("94-look-played")
        XCTAssertEqual(settledLook(), turned, "moves leave the view alone")

        element("board3D").pinch(withScale: 1.8, velocity: 2)
        XCTAssertGreaterThan(settledLook().zoom, 1.3)
        shot("95-look-near")

        app.buttons["boardLookHome"].tap()
        XCTAssertEqual(settledLook(), .rest)
        XCTAssertFalse(app.buttons["boardLookHome"].exists)
        shot("96-look-home")
    }

    /// Pictures from all around, close and far, low and from above.
    func testAllAround() {
        open("sixfold")
        for _ in 0..<3 { element("board3D").pinch(withScale: 0.6, velocity: -2) }
        XCTAssertEqual(settledLook().zoom, 0.6, accuracy: 0.02)
        shot("100-look-far-above")
        for _ in 0..<2 { pan(from: (0.5, 0.75), to: (0.5, 0.2)) }
        for i in 1...5 {
            let low = settledLook()
            XCTAssertEqual(low.lean, (28 - 77) * Double.pi / 180, accuracy: 0.02)
            shot("101-look-far-low-\(i)")
            pan(from: (0.25, 0.5), to: (0.72, 0.5))
        }
        element("board3D").pinch(withScale: 2, velocity: 2)
        _ = settledLook()
        shot("102-look-low")
        element("board3D").pinch(withScale: 2, velocity: 2)
        _ = settledLook()
        shot("103-look-low-near")
        for _ in 0..<2 { pan(from: (0.5, 0.2), to: (0.5, 0.75)) }
        _ = settledLook()
        shot("104-look-above-near")
    }

    /// The mate is seen from the seat, wherever the player looked before.
    func testMateBringsTheCameraHome() {
        open("sixthmate")
        pan(from: (0.5, 0.5), to: (0.58, 0.42))
        let there = settledLook()
        XCTAssertFalse(there.isRest)
        shot("97-look-before-mate")
        tap("a1", there)
        tap("a8", there)
        for i in 1...4 { shot("98-look-mate-\(i)") }
        XCTAssertTrue(element("resultTitle").waitForExistence(timeout: 20), "result")
        XCTAssertEqual(look, .rest)
        pause(1)
        shot("99-look-result")
    }
}
