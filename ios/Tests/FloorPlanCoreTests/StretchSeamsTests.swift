import XCTest
@testable import FloorPlanCore

/// One wall seen in two stretches of the walk (the capture was saved and started again partway along it) is one wall
/// in the plan: never a step, a second line beside it, or a new wall from the point the capture restarted.
final class StretchSeamsTests: XCTestCase {
    private func piece(_ a: Point2, _ b: Point2, stretch: Int?, height: Double = 2.7) -> ScanSurface {
        var s = ScanSurface(kind: .wall, center: (a + b) / 2, axis: (b - a).normalized, width: a.distance(to: b),
                            height: height, centerY: height / 2, story: 0)
        s.stretch = stretch
        return s
    }

    func testPiecesEndToEndFromTwoStretchesAreOneWall() {
        let out = StretchSeams.join([piece(Point2(0, 0), Point2(8, 0), stretch: 0),
                                     piece(Point2(8.2, 0.06), Point2(14, 0.1), stretch: 1)])
        XCTAssertEqual(out.joined, 1)
        XCTAssertEqual(out.walls.count, 1)
        guard let w = out.walls.first else { return }
        XCTAssertEqual(min(w.a.x, w.b.x), 0, accuracy: 0.02)
        XCTAssertEqual(max(w.a.x, w.b.x), 14, accuracy: 0.02)
        XCTAssertEqual(w.width, 14, accuracy: 0.02)
    }

    func testOverlappingPiecesAreOneWallWhereMergingDoublesLeftTwo() {
        // The next capture saw the last 1.5 m again, 8 cm off: too little overlap to be a double.
        let p = piece(Point2(0, 0), Point2(8, 0), stretch: 0), q = piece(Point2(6.5, 0.08), Point2(12, 0.1), stretch: 1)
        XCTAssertEqual(ScanDoubles.mergeWalls([p, q]).count, 2, "not a double")
        let out = StretchSeams.join([p, q])
        XCTAssertEqual(out.walls.count, 1)
        XCTAssertEqual(out.walls.first?.width ?? 0, 12, accuracy: 0.02)
    }

    func testAPieceTurnedAFewDegreesCarriesTheWallOn() {
        // 3° turned, meeting at the end: drawn as one straight wall between the two.
        let turn = 3 * Double.pi / 180
        let q = piece(Point2(8.1, 0.02), Point2(8.1 + 5 * cos(turn), 0.02 + 5 * sin(turn)), stretch: 1)
        let out = StretchSeams.join([piece(Point2(0, 0), Point2(8, 0), stretch: 0), q])
        XCTAssertEqual(out.walls.count, 1)
        guard let w = out.walls.first else { return }
        XCTAssertLessThan(abs(w.axis.y), sin(2 * Double.pi / 180), "turned less than either piece's difference")
    }

    func testThreeStretchesAlongAnOfficeWallAreOneWall() {
        let out = StretchSeams.join([piece(Point2(0, 0), Point2(7.9, 0.02), stretch: 0),
                                     piece(Point2(7.5, 0.05), Point2(14, 0.07), stretch: 1),
                                     piece(Point2(14.1, 0.04), Point2(18.5, 0.03), stretch: 2)])
        XCTAssertEqual(out.joined, 2)
        XCTAssertEqual(out.walls.count, 1)
        XCTAssertEqual(out.walls.first?.width ?? 0, 18.5, accuracy: 0.05)
    }

    func testWhatIsNotASeamStaysAsItIs() {
        let long = piece(Point2(0, 0), Point2(8, 0), stretch: 0)
        // Split by the room scanner itself, in one stretch.
        XCTAssertEqual(StretchSeams.join([long, piece(Point2(8.1, 0), Point2(12, 0), stretch: 0)]).joined, 0)
        // A doorway's width apart.
        XCTAssertEqual(StretchSeams.join([long, piece(Point2(8.9, 0), Point2(12, 0), stretch: 1)]).joined, 0)
        // A wall 40 cm off the line: a step in the wall, or the next room.
        XCTAssertEqual(StretchSeams.join([long, piece(Point2(8.1, 0.4), Point2(12, 0.4), stretch: 1)]).joined, 0)
        // Turned 10°: a wall of its own.
        let turn = 10 * Double.pi / 180
        XCTAssertEqual(StretchSeams.join([long, piece(Point2(8.1, 0), Point2(8.1 + 4 * cos(turn), 4 * sin(turn)), stretch: 1)]).joined, 0)
        // A low wall carrying on from a full one.
        XCTAssertEqual(StretchSeams.join([long, piece(Point2(8.1, 0), Point2(12, 0), stretch: 1, height: 1.0)]).joined, 0)
        // A piece lying within the other is a double, for mergeWalls.
        XCTAssertEqual(StretchSeams.join([long, piece(Point2(2, 0.2), Point2(5, 0.2), stretch: 1)]).joined, 0)
        // A scan with no stretches kept.
        XCTAssertEqual(StretchSeams.join([piece(Point2(0, 0), Point2(8, 0), stretch: nil),
                                          piece(Point2(8.1, 0), Point2(12, 0), stretch: nil)]).joined, 0)
        // A glass wall carrying on a solid one.
        var glass = piece(Point2(8.1, 0), Point2(12, 0), stretch: 1)
        glass.glass = true
        XCTAssertEqual(StretchSeams.join([long, glass]).joined, 0)
    }

    func testTheSameWallsInAnyOrderJoinTheSame() {
        let list = [piece(Point2(0, 0), Point2(7.9, 0.02), stretch: 0), piece(Point2(7.5, 0.05), Point2(14, 0.07), stretch: 1),
                    piece(Point2(0, 6), Point2(14, 6), stretch: 0), piece(Point2(14.1, 0.04), Point2(18.5, 0.03), stretch: 2)]
        let a = StretchSeams.join(list).walls, b = StretchSeams.join(list.reversed()).walls
        XCTAssertEqual(a.count, b.count)
        for w in a {
            XCTAssertTrue(b.contains { $0.center.distance(to: w.center) < 1e-6 && abs($0.width - w.width) < 1e-6 })
        }
    }

    // MARK: Through the scan file

    /// An office 18.5 × 6 m scanned in two captures cut partway along both long walls: each long wall comes in two
    /// pieces, the second 6 cm off the first and overlapping it by a metre and a half. The plan draws each as one
    /// straight wall.
    func testAnOfficeCutPartwayAlongItsWallsIsDrawnWithStraightWalls() throws {
        let first = [ClarkeStTests.wallItem(Point2(0, 0), Point2(9.5, 0)), ClarkeStTests.wallItem(Point2(0, 0), Point2(0, 6)),
                     ClarkeStTests.wallItem(Point2(0, 6), Point2(9.5, 6))]
        let second = [ClarkeStTests.wallItem(Point2(8, 0.06), Point2(18.5, 0.08)), ClarkeStTests.wallItem(Point2(18.5, 0.08), Point2(18.5, 6.06)),
                      ClarkeStTests.wallItem(Point2(8, 6.06), Point2(18.5, 6.06))]
        let root: [String: Any] = [
            "structure": ["walls": first + second],
            "beleef": ["rawStretches": [["room": ["walls": first], "level": 0, "part": 0],
                                        ["room": ["walls": second], "level": 0, "part": 0]]],
        ]
        let data = try JSONSerialization.data(withJSONObject: root)
        guard let scan = ScanParser.parse(data) else { return XCTFail("parsed") }
        XCTAssertEqual(Set(scan.surfaces.compactMap(\.stretch)), [0, 1])
        let built = PlanBuilder.build(scan)
        guard let floor = built.floors.first else { return XCTFail("a floor") }
        XCTAssertTrue((built.diagnostic.notes ?? []).contains { $0.hasPrefix("Joined 2 wall pieces split between stretches") },
                      "\(built.diagnostic.notes ?? [])")
        var long: [(Point2, Point2)] = []
        for w in floor.walls {
            guard case let (a, b)? = floor.ends(of: w), abs(b.x - a.x) > 5 * abs(b.y - a.y) else { continue }
            long.append((a, b))
        }
        let ys = long.flatMap { [$0.0.y, $0.1.y] }
        guard let top = ys.min(), let bottom = ys.max() else { return XCTFail("long walls") }
        for side in [top, bottom] {
            let run = long.filter { abs($0.0.y - side) < 0.3 && abs($0.1.y - side) < 0.3 }
            let points = run.flatMap { [$0.0, $0.1] }
            guard let west = points.min(by: { $0.x < $1.x }), let east = points.max(by: { $0.x < $1.x }) else { return XCTFail("a side") }
            let line = (east - west).normalized
            let off = points.map { abs(($0 - west).cross(line)) }.max() ?? 0
            XCTAssertLessThan(off, 0.03, "one straight line, no step: \(run)")
            let xs = run.flatMap { [$0.0.x, $0.1.x] }
            let extent = (xs.max() ?? 0) - (xs.min() ?? 0)
            let total = run.reduce(0.0) { $0 + $1.0.distance(to: $1.1) }
            XCTAssertEqual(extent, 18.5, accuracy: 0.3)
            XCTAssertEqual(total, extent, accuracy: 0.05, "no second line beside it")
        }
    }
}
