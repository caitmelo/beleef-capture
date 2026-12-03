import XCTest
@testable import FloorPlanCore

/// An upstairs scanned in the same axes but tagged with the ground floor goes back upstairs.
final class LevelHeightsTests: XCTestCase {
    private func box(story: Int, base: Double) -> [ScanSurface] {
        let c = [Point2(0, 0), Point2(15, 0), Point2(15, 5.4), Point2(0, 5.4)]
        return (0..<4).map { i in
            let a = c[i], b = c[(i + 1) % 4]
            return ScanSurface(kind: .wall, center: (a + b) / 2, axis: (b - a).normalized, width: a.distance(to: b),
                               height: 2.7, centerY: base + 1.35, story: story)
        }
    }

    func testUpstairsTaggedGroundMovesUp() {
        var main = ScanData()
        main.surfaces = box(story: 0, base: 0)
        var piece = ScanData()
        piece.surfaces = box(story: 0, base: 3.1)
        XCTAssertNotNil(LevelHeights.relevel(&piece, against: main))
        XCTAssertTrue(piece.surfaces.allSatisfy { $0.story == 1 })
    }

    func testSameFloorStays() {
        var main = ScanData()
        main.surfaces = box(story: 0, base: 0)
        var piece = ScanData()
        piece.surfaces = box(story: 0, base: 0.3)
        XCTAssertNil(LevelHeights.relevel(&piece, against: main))
        XCTAssertTrue(piece.surfaces.allSatisfy { $0.story == 0 })
    }

    func testTaggedUpstairsButStandingOnGroundGoesDown() {
        var main = ScanData()
        main.surfaces = box(story: 0, base: 0) + box(story: 1, base: 3.0)
        var piece = ScanData()
        piece.surfaces = box(story: 1, base: 0.1)
        XCTAssertNotNil(LevelHeights.relevel(&piece, against: main))
        XCTAssertTrue(piece.surfaces.allSatisfy { $0.story == 0 })
    }
}
