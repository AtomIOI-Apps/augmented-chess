import XCTest

/// Panning and zooming the 3D board with real touches.
final class BoardLookUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
    }

    // MARK: Helpers

    /// XCUITest cannot swipe with two fingers, so some tests start with the camera elsewhere.
    private func open(_ match: String, from start: BoardLook? = nil) {
        app.launchArguments = ["-demo", "-uiTestMatch", "-uiTestCards", match]
        if let s = start { app.launchArguments += ["-uiTestLook", "\(s.x) \(s.z) \(s.zoom) \(s.turn) \(s.lean)"] }
        app.launch()
        wait("the board is ready", 25) { self.label("uiTestBoardReady") == "ready" }
        // The table is built after the start; before that the board stays put.
        pause(3.5)
        // The report has four decimals.
        let now = look, wanted = start ?? .rest
        for (part, a, b) in [("x", now.x, wanted.x), ("z", now.z, wanted.z), ("zoom", now.zoom, wanted.zoom), ("turn", now.turn, wanted.turn),
                             ("lean", now.lean, wanted.lean)] {
            XCTAssertEqual(a, b, accuracy: 0.0002, part)
        }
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

    func testOneFingerLeavesTheViewAlone() {
        open("sixfold")
        pan(from: (0.4, 0.55), to: (0.7, 0.35))
        XCTAssertEqual(settledLook(), .rest)
        tap("f1", .rest)
        shot("90-look-rest")
    }

    func testPinchTwistAndHome() {
        open("sixfold")
        XCTAssertFalse(app.buttons["boardLookHome"].exists)
        element("board3D").pinch(withScale: 4, velocity: 4)
        let near = settledLook()
        XCTAssertGreaterThan(near.zoom, 1.3)
        // The fingers of a test start close together and turn a little as they part.
        XCTAssertEqual(near.turn, 0, accuracy: 0.3)
        shot("92-look-near")
        element("board3D").rotate(0.8, withVelocity: 1)
        XCTAssertGreaterThan(abs(settledLook().turn), 0.3)
        shot("93-look-twisted")
        app.buttons["boardLookHome"].tap()
        XCTAssertEqual(settledLook(), .rest)
        XCTAssertFalse(app.buttons["boardLookHome"].exists)
        shot("94-look-home")
    }

    /// The drawn garden has given way to the real table; nothing else may have changed.
    func testBarelyMoved() {
        open("sixfold", from: BoardLook(turn: 0.002))
        shot("91-look-barely")
    }

    func testPlayingFromTheSide() {
        let side = BoardLook(turn: 0.7, lean: -0.5)
        open("sixfold", from: side)
        tap("f1", side)
        shot("95-look-selected")
        tap("b5", side)
        wait("the reply has come", 12) { self.label("uiTestPlacement") == "ok" }
        pause(1)
        shot("96-look-played")
        XCTAssertEqual(settledLook(), side, "moves leave the view alone")
    }

    /// The taken pieces along both edges, and one more.
    func testCapturedPieces() {
        open("captured")
        shot("110-captured-rest")
        tap("e4", .rest)
        tap("d5", .rest)
        pause(1)
        shot("111-captured-one-more")
        XCTAssertTrue(label("capturesBottom").contains("ahead") || label("capturesTop").contains("ahead"), "the balance stays in the bar")
    }

    func testCapturedPiecesUpClose() {
        open("captured", from: BoardLook(zoom: 1.4, turn: 0.4, lean: -0.8))
        shot("112-captured-side")
    }

    func testCapturedPiecesBesideTheFlowers() {
        open("sixfold", from: BoardLook(zoom: 0.8, turn: -2.4, lean: -0.7))
        shot("113-behind")
    }

    // MARK: Shattered Board

    /// The deep under a missing square is dark, from wherever it is seen: about 120 to 330 with the colours
    /// in it. The table's stone reads about 650, a green square 430.
    private func assertDeep(_ squares: [String], _ look: BoardLook, line: UInt = #line) {
        for name in squares {
            guard let light = light(name, look) else { XCTFail("\(name) is in view", line: line); continue }
            XCTAssertLessThan(light, Self.deep, "\(name) shows the deep", line: line)
        }
    }

    private static let deep = 400

    /// Red, green and blue in the middle of a square, added up.
    private func light(_ name: String, _ look: BoardLook) -> Int? {
        let p = place(name, look)
        guard (0.02...0.98).contains(p.x), (0.15...0.80).contains(p.y), let image = XCUIScreen.main.screenshot().image.cgImage,
              let part = image.cropping(to: CGRect(x: p.x * Double(image.width) - 6, y: p.y * Double(image.height) - 6, width: 12, height: 12))
        else { return nil }
        var pixel = [UInt8](repeating: 255, count: 4)
        pixel.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.interpolationQuality = .medium
            context?.draw(part, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2])
    }

    /// Ends when the squares are gone, however long a busy machine takes over it.
    private func collapse(from look: BoardLook) {
        tap("a2", look)
        tap("a3", look)
        wait("the reply has come", 25) { self.label("turnPill").contains("Turn 2") }
        pause(2.5)
        wait("the square has fallen", 20) { self.light("d1", look).map { $0 < Self.deep } ?? true }
        pause(1.5)
    }

    /// The squares fall while the camera stands elsewhere.
    func testSquaresFallAwayFromTheSeat() {
        let side = BoardLook(turn: -0.35, lean: -0.5)
        open("collapse", from: side)
        collapse(from: side)
        shot("120-deep-side")
        assertDeep(["d1", "e1"], side)
    }

    /// The camera moves when the squares are already gone.
    func testTheDeepFollowsTheCamera() {
        open("collapse")
        collapse(from: .rest)
        shot("121-deep-rest")
        assertDeep(["d1", "e1"], .rest)
        element("board3D").rotate(0.6, withVelocity: 1)
        let turned = settledLook()
        XCTAssertGreaterThan(abs(turned.turn), 0.2)
        shot("122-deep-turned")
        assertDeep(["d1", "e1"], turned)
        app.buttons["boardLookHome"].tap()
        XCTAssertEqual(settledLook(), .rest)
        shot("123-deep-home")
        assertDeep(["d1", "e1"], .rest)
    }

    /// From low down and far off, where the holes reach below the table and the ground.
    func testTheDeepFromLowDown() {
        let low = BoardLook(zoom: 0.8, turn: -0.6, lean: -0.75)
        open("collapse", from: low)
        collapse(from: low)
        shot("124-deep-low")
        assertDeep(["d1"], low)
    }

    /// The table from all around at the limits of the view.
    func testFarAndLow() {
        open("captured", from: BoardLook(zoom: 0.62, turn: 1.2, lean: (28 - 77) * .pi / 180))
        shot("100-look-far-low")
    }

    func testNearAndLow() {
        open("captured", from: BoardLook(zoom: 3, turn: 2.5, lean: (28 - 77) * .pi / 180))
        shot("101-look-near-low")
    }

    func testFarAbove() {
        open("captured", from: BoardLook(zoom: 0.62, lean: 0.19))
        shot("102-look-far-above")
    }

    /// The mate is seen from the seat, wherever the player looked before.
    func testMateBringsTheCameraHome() {
        let side = BoardLook(turn: -0.3, lean: -0.3)
        open("sixthmate", from: side)
        tap("a1", side)
        tap("a8", side)
        for i in 1...4 { shot("98-look-mate-\(i)") }
        XCTAssertTrue(element("resultTitle").waitForExistence(timeout: 20), "result")
        XCTAssertEqual(look, .rest)
        pause(1)
        shot("99-look-result")
    }
}
