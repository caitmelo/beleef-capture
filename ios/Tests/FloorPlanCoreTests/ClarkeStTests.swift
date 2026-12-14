import XCTest
@testable import FloorPlanCore

/// 93 Clarke St, Peakhurst (`ClarkeSt.json`, 14 Dec): an office on one floor with matte black walls and black
/// joinery, glass partitions and floor-to-ceiling windows in strong sun. The fixture keeps the scan as the phone
/// saved it, without the video, RoomPlan's per-room copies and core models.
final class ClarkeStTests: XCTestCase {
    func testClarkeStPipelineOutput() throws {
        let run = try FaithfulPlanTests.pipeline("ClarkeSt", commercial: true)
        RealScanHomeTests.report("93 Clarke St", run)
        for f in run.project.floors {
            FaithfulPlanTests.emit((f.checks ?? []).map { "  check \($0.kind): \($0.text)" }.joined(separator: "\n"))
        }
    }

    // MARK: The rules on their own

    /// A RoomPlan wall from `a` to `b` (x, z), as the scan file writes it.
    static func wallItem(_ a: Point2, _ b: Point2, height: Double = 3) -> [String: Any] {
        let d = (b - a).normalized, c = (a + b) / 2
        return ["transform": [d.x, 0, d.y, 0, 0, 1, 0, 0, -d.y, 0, d.x, 0, c.x, height / 2, c.y, 1],
                "dimensions": [a.distance(to: b), height, 0], "identifier": UUID().uuidString, "confidence": ["high": [String: Any]()]]
    }

    static func surface(_ a: Point2, _ b: Point2) -> ScanSurface {
        ScanSurface(kind: .wall, center: (a + b) / 2, axis: (b - a).normalized, width: a.distance(to: b), height: 3, centerY: 1.5, story: 0)
    }

    /// The office's far end, kept "outside": its side walls carry on the office's two long walls, 5 m apart.
    func testAStretchTakenForOutsideThatCarriesOnTheHouseIsInside() {
        let house = [Self.surface(Point2(-4, 0), Point2(6, 0)), Self.surface(Point2(5, -5), Point2(7, -5))]
        let end: [String: Any] = ["room": ["walls": [Self.wallItem(Point2(5, 0.05), Point2(11, 0.05)), Self.wallItem(Point2(6.5, -4.95), Point2(10, -4.95)),
                                      Self.wallItem(Point2(11, 0), Point2(11, -5))]]]
        XCTAssertEqual(RawStretches.insideAfterAll([end], house: house), [0])
    }

    /// A yard or balcony meets the house along one wall (or not at all): it stays outside.
    func testAYardAgainstOneWallStaysOutside() {
        let house = [Self.surface(Point2(0, 0), Point2(10, 0)), Self.surface(Point2(0, 0), Point2(0, 8))]
        // A balcony off the long wall: its wall against the house carries on that wall, the rest stand outside.
        let balcony: [String: Any] = ["room": ["walls": [Self.wallItem(Point2(9, 0.1), Point2(13, 0.1)), Self.wallItem(Point2(13, 0), Point2(13, -3)),
                                          Self.wallItem(Point2(9, -3), Point2(13, -3))]]]
        // A fence across the yard: nothing to do with the house's walls.
        let yard: [String: Any] = ["room": ["walls": [Self.wallItem(Point2(-3, -6), Point2(12, -6)), Self.wallItem(Point2(-3, -2), Point2(12, -2))]]]
        XCTAssertEqual(RawStretches.insideAfterAll([balcony, yard], house: house), [])
    }

    /// A scrap's wall that a kept wall already covers is not drawn twice; one nothing covers stays.
    func testAScrapKeepsOnlyTheWallsNothingCovers() {
        var scrap = ScanData()
        scrap.surfaces = [Self.surface(Point2(2, 0.1), Point2(3, 0.1)), Self.surface(Point2(2, -3), Point2(3.4, -3.3)),
                          Self.surface(Point2(5, 5), Point2(5.3, 5))]
        let kept = [Self.surface(Point2(0, 0), Point2(6, 0))]
        let left = RawStretches.uncovered(scrap, kept: kept)
        XCTAssertEqual(left.count, 1, "the wall on the kept wall's line goes, and so does a 30 cm piece")
        XCTAssertEqual(left.first?.center.y ?? 0, -3.15, accuracy: 1e-9)
    }

    /// A wall kept from a scrap is asked about on the plan: Remove takes it away.
    func testAKeptScrapWallIsAskedAbout() {
        var f = Floor(name: "Ground Floor", level: 0)
        let a = Vertex(position: Point2(0, 0)), b = Vertex(position: Point2(2, 0)), c = Vertex(position: Point2(2, 3))
        f.vertices = [a, b, c]
        let w1 = Wall(start: a.id, end: b.id), w2 = Wall(start: b.id, end: c.id)
        f.walls = [w1, w2]
        XCTAssertEqual(f.flagUnsureWalls([UnsureWall(level: 0, a: Point2(0.1, 0.05), b: Point2(1.9, 0.05)),
                                          UnsureWall(level: 1, a: Point2(2, 0), b: Point2(2, 3))]), 1)
        guard let check = f.checks?.first else { return XCTFail("a check") }
        XCTAssertEqual(check.wallID, w1.id)
        f.removeCheck(check.id)
        XCTAssertNil(f.wall(w1.id))
        XCTAssertNotNil(f.wall(w2.id))
    }
}
