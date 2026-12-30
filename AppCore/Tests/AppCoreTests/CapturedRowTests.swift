import XCTest
@testable import AppCore

final class CapturedRowTests: XCTestCase {
    func testTheRowsFitOnTheTable() {
        for leavesMiddle in [false, true] {
            for count in 0...16 {
                let places = CapturedRow.places(count, leavesMiddle: leavesMiddle)
                XCTAssertEqual(places.count, min(count, 15))
                XCTAssertTrue(places.allSatisfy { abs($0) <= 0.476 })
                for (a, b) in zip(places, places.dropFirst()) { XCTAssertGreaterThan(b - a, 0.051) }
                if leavesMiddle { XCTAssertTrue(places.allSatisfy { abs($0) >= 0.114 }) }
                XCTAssertEqual(Array(CapturedRow.places(count + 1, leavesMiddle: leavesMiddle).prefix(places.count)), places,
                               "a new piece moves none of the others")
            }
        }
    }

    /// Both rows are in view from the seat, clear of the bar and of the player's cards.
    func testTheRowsAreInView() throws {
        for (size, top, bottom) in [(CGSize(width: 393, height: 852), 59.0, 34.0), (CGSize(width: 375, height: 667), 20, 0), (CGSize(width: 440, height: 956), 62, 34)] {
            let layout = MatchLayout(size: size, safeTop: top, safeBottom: bottom)
            XCTAssertEqual(layout.coversFrontRow, size.height < 700, "only on the small phone")
            XCTAssertFalse(layout.homeButton.intersects(layout.flatBoard), "the way home hides no square: \(size)")
            XCTAssertFalse(layout.homeButton.intersects(layout.cards) || layout.homeButton.intersects(layout.bar), "\(size)")
            for z in [-CapturedRow.distance, CapturedRow.distance] {
                for x in CapturedRow.places(15, leavesMiddle: false) {
                    let p = try XCTUnwrap(GardenSeat.screenPoint(boardX: x, boardZ: z, height: CapturedRow.height, size: size))
                    XCTAssertTrue((0.045...0.955).contains(p.x), "\(size) \(p)")
                    let y = p.y * Double(size.height)
                    XCTAssertGreaterThan(y, Double(layout.bar.maxY), "\(size)")
                    if !layout.coversFrontRow { XCTAssertLessThan(y, Double(layout.cards.minY) - 20, "\(size)") }
                }
            }
        }
    }
}
