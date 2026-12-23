import XCTest
@testable import AppCore

final class GardenAtlasTests: XCTestCase {
    private let tiles = [GardenAtlas.path, GardenAtlas.lawn]

    private var regions: [CGRect] {
        tiles.flatMap { tile in (0..<GardenAtlas.levels).map { GardenAtlas.region(of: tile, level: $0) } }
    }

    func testRegionsWithTheirGuttersFitWithoutOverlap() {
        let gutter = CGFloat(GardenAtlas.gutter)
        let padded = regions.map { $0.insetBy(dx: -gutter, dy: -gutter) }
        let atlas = CGRect(x: 0, y: 0, width: GardenAtlas.width, height: GardenAtlas.height)
        for (i, region) in padded.enumerated() {
            XCTAssertTrue(atlas.contains(region), "\(region)")
            for other in padded.dropFirst(i + 1) {
                let shared = region.intersection(other)
                XCTAssertTrue(shared.isNull || shared.width == 0 || shared.height == 0, "\(region) \(other)")
            }
        }
    }

    func testRegionsSitWhereTheImageHasThem() {
        XCTAssertEqual(regions, [
            CGRect(x: 8, y: 8, width: 640, height: 1600),
            CGRect(x: 8, y: 1624, width: 160, height: 400),
            CGRect(x: 8, y: 2040, width: 40, height: 100),
            CGRect(x: 664, y: 8, width: 640, height: 640),
            CGRect(x: 664, y: 664, width: 160, height: 160),
            CGRect(x: 664, y: 840, width: 40, height: 40),
        ])
    }

    func testWrapStaysInsideThePattern() {
        for u in [-7.3, -1, -0.001, 0, 0.4, 1, 2.75, 1e6 + 0.5] {
            XCTAssertTrue((0..<1).contains(GardenAtlas.wrap(u)), "\(u)")
        }
        XCTAssertEqual(GardenAtlas.wrap(-0.25), 0.75)
        XCTAssertEqual(GardenAtlas.wrap(3.25), 0.25)
    }

    func testCoordinatesRepeatAndStayInTheirRegion() {
        for tile in tiles {
            for level in 0..<GardenAtlas.levels {
                let region = GardenAtlas.region(of: tile, level: level)
                for u in [-2.9, -0.2, 0, 0.3, 0.999] {
                    let a = GardenAtlas.coordinate(of: tile, u: u, v: u, level: level)
                    let b = GardenAtlas.coordinate(of: tile, u: u + 3, v: u - 2, level: level)
                    XCTAssertEqual(a.x, b.x, accuracy: 1e-6)
                    XCTAssertEqual(a.y, b.y, accuracy: 1e-6)
                    XCTAssertTrue(region.contains(CGPoint(x: a.x, y: a.y)))
                }
            }
        }
    }

    func testFartherGroundReadsSmallerCopies() {
        XCTAssertEqual(GardenAtlas.level(texelsPerPixel: 0.2), 0)
        XCTAssertEqual(GardenAtlas.level(texelsPerPixel: 1), 0)
        XCTAssertEqual(GardenAtlas.level(texelsPerPixel: 4), 1, accuracy: 1e-12)
        XCTAssertEqual(GardenAtlas.level(texelsPerPixel: 16), 2, accuracy: 1e-12)
        XCTAssertEqual(GardenAtlas.level(texelsPerPixel: 5000), 2)
    }
}
