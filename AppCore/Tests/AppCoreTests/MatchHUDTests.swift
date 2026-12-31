import ChessCore
import XCTest
@testable import AppCore

final class MatchHUDTests: XCTestCase {
    // MARK: Places

    private let phones: [(size: CGSize, top: Double, bottom: Double)] = [
        (CGSize(width: 375, height: 667), 20, 0), (CGSize(width: 375, height: 812), 50, 34),
        (CGSize(width: 393, height: 852), 59, 34), (CGSize(width: 402, height: 874), 62, 34),
        (CGSize(width: 440, height: 956), 62, 34)
    ]

    private func layout(_ index: Int) -> MatchLayout {
        MatchLayout(size: phones[index].size, safeTop: phones[index].top, safeBottom: phones[index].bottom)
    }

    /// The word over a King in check hides neither him nor the bar.
    /// The flowers touch neither the bar, the board nor the cards. The iPhone SE has no room for the own one.
    func testSixfoldFlowersHaveRoom() throws {
        for phone in phones.indices {
            let layout = layout(phone)
            let other = try XCTUnwrap(layout.flatFlower(own: false))
            XCTAssertGreaterThanOrEqual(other.minY, layout.bar.maxY)
            XCTAssertLessThan(other.maxY, layout.flatBoard.minY)
            XCTAssertEqual(layout.hidesOwnFlower, phone == 0, "\(phone)")
            XCTAssertEqual(layout.flatFlower(own: true) == nil, phone == 0, "\(phone)")
            guard let own = layout.flatFlower(own: true) else { continue }
            XCTAssertGreaterThan(own.minY, layout.flatBoard.maxY)
            XCTAssertLessThanOrEqual(own.maxY, layout.cards.minY)
        }
    }

    func testTheCheckLabelStaysOnTheBoardOfEveryPhone() {
        for phone in phones.indices {
            let layout = layout(phone)
            for flat in [false, true] {
                for viewer in PlayerColor.allCases {
                    for king in Square.all {
                        let at = layout.checkLabel(over: king, viewer: viewer, flat: flat)
                        XCTAssertGreaterThan(at.y - 14, layout.bar.maxY, "\(phone) \(king) \(flat)")
                        XCTAssertLessThan(at.y + 14, layout.cards.minY, "\(phone) \(king) \(flat)")
                        XCTAssertTrue((76...layout.size.width - 76).contains(at.x), "\(phone) \(king) \(flat)")
                    }
                    let near = Square.named(viewer == .white ? "e1" : "e8"), far = Square.named(viewer == .white ? "e8" : "e1")
                    XCTAssertGreaterThan(layout.checkLabel(over: near, viewer: viewer, flat: flat).y,
                                         layout.checkLabel(over: far, viewer: viewer, flat: flat).y)
                }
            }
        }
    }

    func testPlacesOfTheApprovedMockUp() {
        let tall = layout(2)
        XCTAssertEqual(tall.bar, CGRect(x: 10, y: 59, width: 373, height: 54))
        XCTAssertEqual(tall.menuButton, CGRect(x: 321, y: 770, width: 56, height: 56))
        XCTAssertEqual(tall.actions, CGRect(x: 12, y: 770, width: 297, height: 56))
        XCTAssertEqual([tall.bannerBottom, tall.toastBottom], [670, 670])
        XCTAssertEqual(Double(tall.flatBoard.minY), 239.5, accuracy: 0.01)
        XCTAssertEqual(Double(tall.flatBoard.maxY), 608.5, accuracy: 0.01)

        XCTAssertEqual(tall.cards, CGRect(x: 12, y: 676, width: 369, height: 84))

        let short = layout(0)
        XCTAssertEqual(short.cards, CGRect(x: 12, y: 503, width: 351, height: 84))
        XCTAssertEqual(short.bar, CGRect(x: 10, y: 24, width: 355, height: 54))
        XCTAssertEqual(short.menuButton, CGRect(x: 303, y: 597, width: 56, height: 56))
        XCTAssertEqual([short.bannerBottom, short.toastBottom], [591, 579])
        XCTAssertEqual(Double(short.flatBoard.minY), 144.5, accuracy: 0.01)
        XCTAssertEqual(Double(short.flatBoard.maxY), 495.5, accuracy: 0.01)
    }

    func testTheCaptureCountersHaveRoom() throws {
        for (index, phone) in phones.enumerated() {
            let places = layout(index), flower = try XCTUnwrap(places.flatFlower(own: false))
            for chip in [places.topCaptures, places.bottomCaptures] {
                XCTAssertGreaterThan(chip.minY, places.bar.maxY)
                XCTAssertLessThan(chip.maxY, places.flatBoard.minY)
                XCTAssertLessThan(Double(chip.maxY), try kingsHead(phone.size), "\(phone.size)")
                XCTAssertFalse(chip.intersects(flower), "\(phone.size)")
            }
        }
    }

    /// Bar, path, the other player's cards, taken pieces: one under the other, clear of each other.
    func testTheRowsUnderTheBar() throws {
        for (index, phone) in phones.enumerated() {
            let places = layout(index)
            XCTAssertEqual(places.foeCards == nil, index == 0, "only the iPhone SE is short, \(phone.size)")
            guard let foe = places.foeCards else {
                XCTAssertGreaterThan(places.path.minY, places.cards.maxY)
                XCTAssertLessThan(places.path.maxX, places.menuButton.minX)
                XCTAssertEqual(places.foeCardsRow, 0)
                continue
            }
            XCTAssertGreaterThan(places.path.minY, places.bar.maxY)
            XCTAssertGreaterThanOrEqual(places.path.height, 42, "room for the arch of the next augment")
            XCTAssertGreaterThan(foe.minY, places.path.maxY)
            XCTAssertGreaterThan(places.topCaptures.minY, foe.maxY)
            XCTAssertGreaterThan(try XCTUnwrap(places.flatFlower(own: false)).minY, foe.maxY)
            // Without cards the counters take their row.
            XCTAssertEqual(Double(places.topCaptures.minY) - places.foeCardsRow, Double(foe.minY), accuracy: 0.01)
        }
    }

    func testCardsShareTheRow() {
        let row = layout(2)
        XCTAssertEqual(row.card(0, of: 1), row.cards)
        XCTAssertEqual(row.card(0, of: 0), row.cards)
        let three = (0..<3).map { row.card($0, of: 3) }
        XCTAssertEqual(three.map(\.width), [119, 119, 119])
        XCTAssertEqual(three.map(\.minX), [12, 137, 262])
        XCTAssertEqual(three[2].maxX, row.cards.maxX)
    }

    /// From the top: bar, board, notices, controls. Notices may cover each other.
    func testNothingCoversTheBoardOnAnyPhone() throws {
        for (index, phone) in phones.enumerated() {
            let places = layout(index), height = Double(phone.size.height)
            let barEnd = Double(places.bar.maxY)
            XCTAssertLessThan(barEnd, Double(places.flatBoard.minY), "\(phone.size)")
            XCTAssertLessThan(barEnd, try kingsHead(phone.size), "the far King, \(phone.size)")

            // The nearest squares end here on the 3D board.
            let squares = try XCTUnwrap(GardenSeat.screenPoint(boardX: 0, boardZ: 0.48, size: phone.size)).y * height
            // One line of a toast is about 34 high; the banner is 60.
            for (name, top) in [("toast", places.toastBottom - 34), ("banner", places.bannerBottom - 60),
                                ("cards", Double(places.cards.minY))] {
                XCTAssertGreaterThan(top, squares, "\(name), \(phone.size)")
                XCTAssertGreaterThan(top, Double(places.flatBoard.maxY), "\(name), \(phone.size)")
            }
            // Two rows of actions, a slim prompt over the buttons, stay under the cards.
            XCTAssertGreaterThanOrEqual(places.actions.maxY - 46 - 1 - 18, places.cards.maxY, "\(phone.size)")

            XCTAssertLessThanOrEqual(places.bannerBottom, Double(places.menuButton.minY))
            XCTAssertLessThan(places.actions.maxX, places.menuButton.minX)
            XCTAssertEqual(places.actions.maxY, places.menuButton.maxY)
            XCTAssertLessThanOrEqual(Double(places.menuButton.maxY), height - 14)
        }
    }

    /// Top of the far King, 0.238 over the back rank, as the match camera sees it.
    private func kingsHead(_ size: CGSize) throws -> Double {
        let back = GardenSeat.squareCentre(file: 4, rank: 7)
        let camera = GardenFlight.camera(at: GardenFlight.duration, idle: 0, size: size)
        let point = try XCTUnwrap(GardenScene.project(
            x: back.x * GardenSeat.boardScale, y: GardenScene.boardSurface + 0.238 * GardenSeat.boardScale,
            z: GardenScene.tableZ - back.z * GardenSeat.boardScale, camera: camera, size: size))
        return GardenScene.rolled(x: point.x, y: point.y, roll: 0, size: size).y
    }

    // MARK: Turn

    private func lines(_ status: TurnStatus) -> [String] { [status.line1, status.line2] }

    func testOneLineForEveryState() {
        XCTAssertEqual(lines(.of(turn: 12, mover: .you, finished: true)), ["Game over", "Turn 12"])
        XCTAssertEqual(lines(.of(turn: 12, mover: .you, offline: true)), ["Offline", "Turn 12"])
        XCTAssertEqual(lines(.of(turn: 12, mover: .you, friendAway: true, secondsLeft: 42)), ["Reconnecting…", "0:42"])
        XCTAssertEqual(lines(.of(turn: 12, mover: .you, friendAway: true)), ["Reconnecting…", "Turn 12"])
        XCTAssertEqual(lines(.of(turn: 12, mover: .you, sending: true)), ["Sending…", "Turn 12"])
        XCTAssertEqual(lines(.of(turn: 12, mover: .you, drafting: true)), ["Draft", "Turn 12"])
        XCTAssertEqual(lines(.of(turn: 12, mover: .you)), ["Your turn", "Turn 12"])
        XCTAssertEqual(lines(.of(turn: 12, mover: .other("Elena"))), ["Elena's turn", "Turn 12"])
        XCTAssertEqual(lines(.of(turn: 12, mover: .samePhone("Sam", .black))), ["Sam's turn", "Turn 12"])
    }

    func testLongNamesAreOnlyShortenedOnScreen() {
        XCTAssertEqual(TurnStatus.of(turn: 1, mover: .other("Bartholome")).line1, "Bartholome's turn")
        let long = TurnStatus.of(turn: 1, mover: .other("Bartholomew"))
        XCTAssertEqual([long.line1, long.spoken], ["Their turn", "Bartholomew's turn"])
        XCTAssertEqual(TurnStatus.of(turn: 1, mover: .samePhone("Bartholomew", .white)).line1, "White's turn")
        XCTAssertEqual(TurnStatus.of(turn: 1, mover: .samePhone("Bartholomew", .black)).line1, "Black's turn")
    }

    func testTheFirstStateWins() {
        func line(_ finished: Bool, _ offline: Bool, _ away: Bool, _ sending: Bool, _ drafting: Bool) -> String {
            TurnStatus.of(turn: 3, mover: .you, finished: finished, offline: offline, friendAway: away,
                          sending: sending, drafting: drafting).line1
        }
        XCTAssertEqual(line(true, true, true, true, true), "Game over")
        XCTAssertEqual(line(false, true, true, true, true), "Offline")
        XCTAssertEqual(line(false, false, true, true, true), "Reconnecting…")
        XCTAssertEqual(line(false, false, false, true, true), "Sending…")
        XCTAssertEqual(line(false, false, false, false, true), "Draft")
    }

    func testOnlyYourOwnTurnIsMarked() {
        XCTAssertTrue(TurnStatus.of(turn: 1, mover: .you).isYourTurn)
        XCTAssertFalse(TurnStatus.of(turn: 1, mover: .you, sending: true).isYourTurn)
        XCTAssertFalse(TurnStatus.of(turn: 1, mover: .other("Elena")).isYourTurn)
        XCTAssertEqual(TurnStatus.of(turn: 1, mover: .you, friendAway: true, secondsLeft: 9).spoken, "Reconnecting… 0:09")
        XCTAssertEqual(TurnStatus.turnLabel(2, nextDraft: 7), "Turn 2 · Next Draft: Turn 7")
        XCTAssertEqual(TurnStatus.turnLabel(9, nextDraft: nil), "Turn 9")
    }

    // MARK: Cards

    func testAWordForEveryCard() {
        func text(_ id: AugmentID, counter: String?, progress: HUDProgress? = nil, usable: Bool = false) -> String {
            AugmentStatus.text(id, counter: counter, progress: progress, usable: usable)
        }
        XCTAssertEqual(text(SixfoldCheck.id, counter: "3/6", progress: HUDProgress(value: 3, goal: 6)), "3 of 6 checks")
        XCTAssertEqual(text(DoubleTime.id, counter: "Move twice"), "Move twice")
        XCTAssertEqual(text(TwinStep.id, counter: nil, usable: true), "Ready")
        XCTAssertEqual(text(TwinStep.id, counter: nil), "Active")
    }

    @MainActor
    func testRowsOfAMatchWithCards() throws {
        let match = MatchController(setup: try XCTUnwrap(MatchSetup.uiTestCards("hud")), settings: GameSettings())
        let rows = match.augmentRows(for: .white, showsNextDraft: true)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(match.ownedAugments(of: .white), 3)
        XCTAssertEqual(rows.enumerated().filter { index, row in
            if case .card(let stage, _, _) = row { stage == index } else { false }
        }.count, 3)
        XCTAssertEqual(match.statusMover, .you)
    }

    @MainActor
    func testBeforeTheFirstPick() {
        let match = MatchController(setup: .uiTestDraft, settings: GameSettings())
        let own = match.augmentRows(for: .white, showsNextDraft: true)
        XCTAssertEqual(own.count, 1, "only the next draft")
        guard case .nextDraft(0, _)? = own.first else { return XCTFail("\(own)") }
        XCTAssertEqual(match.augmentRows(for: .black, showsNextDraft: false), [.empty])
        XCTAssertEqual(match.ownedAugments(of: .white), 0)
    }
}
