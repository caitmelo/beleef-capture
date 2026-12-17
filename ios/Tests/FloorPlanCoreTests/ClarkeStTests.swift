import XCTest
@testable import FloorPlanCore

/// 93 Clarke St, Peakhurst (`ClarkeSt.json`, 14 Dec): an office on one floor with matte black walls, a black ceiling
/// and black joinery, glass partitions and floor-to-ceiling windows in strong sun. The fixture keeps the scan as the
/// phone saved it, without the video, RoomPlan's per-room copies and core models.
///
/// What was lost, and where. RoomPlan itself saw only 17 walls in the whole walk (the black walls and the glass gave
/// the laser little to read). Of those the app then threw away: the far end of the office (5 walls, among them the
/// end wall with the 4.5 m window), because from 217 s the phone took the sunny, ceiling-less view (nothing comes back
/// off a black ceiling) for open sky and kept that stretch "outside"; and two small stretches as scraps (2 walls
/// scanned just before the scanner lost its place at 50 s, and 1 wall the far end already has). The plan was then a
/// 10.4 m box; the end window, left without its wall, came out as glass walls with a slanted closing wall that stood
/// apart as a "Store" building. The diagonal across the office was a 2 m slanted piece RoomPlan read off the black
/// kitchen joinery, run on 4 m by the last-resort gap closing to the far wall.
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

    /// A wall kept from a scrap is drawn where it was scanned, on its own, and asked about: the tidy leaves it,
    /// Remove takes it away.
    func testAKeptScrapWallIsDrawnAndAskedAbout() {
        var f = Self.floor([(Point2(0, 0), Point2(6, 0)), (Point2(6, 0), Point2(6, 4)), (Point2(6, 4), Point2(0, 4)), (Point2(0, 4), Point2(0, 0))])
        XCTAssertEqual(f.addUnsureWalls([UnsureWall(level: 0, a: Point2(6.2, 1), b: Point2(7.5, 1.3)),
                                         UnsureWall(level: 1, a: Point2(2, 0), b: Point2(2, 3))]), 1)
        guard let check = f.checks?.first, let wid = check.wallID else { return XCTFail("a check") }
        XCTAssertEqual(check.kind, PlanCheck.unsureWall)
        XCTAssertEqual(f.walls.count, 5)
        _ = f.tidyScanLeftovers()
        XCTAssertNotNil(f.wall(wid), "the tidy neither joins nor clears it")
        f.removeCheck(check.id)
        XCTAssertNil(f.wall(wid))
        XCTAssertEqual(f.walls.count, 4)
    }

    /// 164A Belmore Rd (15 Dec): the kitchen's top wall was drawn twice, solid and again 0.4 m inside it. A scrap's
    /// wall beside a wall the plan has (under 0.8 m, alongside it), or reaching inside a room, is not drawn; one
    /// that adds a wall nothing covers, outside the rooms, still is.
    func testAScrapWallBesideAWallOrInsideARoomIsNotDrawn() {
        var f = Self.floor([(Point2(0, 0), Point2(6, 0)), (Point2(6, 0), Point2(6, 4)), (Point2(6, 4), Point2(0, 4)), (Point2(0, 4), Point2(0, 0))])
        let corners = [Point2(0, 0), Point2(6, 0), Point2(6, 4), Point2(0, 4)].compactMap { p in
            f.vertices.first { $0.position.distance(to: p) < 1e-9 }?.id
        }
        f.rooms = [Room(name: "Kitchen", kind: .kitchen, vertexIDs: corners)]
        let before = f.walls.count
        let unsure = [
            // The top wall seen again 0.4 m inside the kitchen, and 0.45 m outside it.
            UnsureWall(level: 0, a: Point2(0.2, 3.6), b: Point2(5.8, 3.6)),
            UnsureWall(level: 0, a: Point2(-0.3, 4.45), b: Point2(5.5, 4.45)),
            // Across the middle of the kitchen.
            UnsureWall(level: 0, a: Point2(3, 0.5), b: Point2(3, 3.5)),
            // Outside the house, 1.5 m off its side: a wall nothing covers.
            UnsureWall(level: 0, a: Point2(7.5, 0.5), b: Point2(7.5, 3)),
            // The same outside wall twice: drawn once.
            UnsureWall(level: 0, a: Point2(7.8, 0.6), b: Point2(7.8, 2.8)),
        ]
        XCTAssertEqual(f.addUnsureWalls(unsure), 1)
        XCTAssertEqual(f.walls.count, before + 1)
        XCTAssertEqual(f.unsureWallIDs.count, 1)
        guard let id = f.unsureWallIDs.first, let w = f.wall(id), case let (a, b)? = f.ends(of: w) else { return XCTFail("one kept") }
        XCTAssertEqual(a.x, 7.5, accuracy: 1e-9)
        XCTAssertEqual(b.x, 7.5, accuracy: 1e-9)
        // A wall at an angle to the house, near it but not alongside it, still adds something.
        XCTAssertFalse(f.unsureWallAddsNothing(Point2(6.2, 1), Point2(7.5, 1.3)))
        // Beside a wall but only touching its end (under half alongside): something new.
        XCTAssertFalse(f.unsureWallAddsNothing(Point2(5.5, -0.5), Point2(9, -0.5)))
    }

    /// Walls from `points` pairs, on a new floor.
    static func floor(_ lines: [(Point2, Point2)]) -> Floor {
        var f = Floor(name: "Ground Floor", level: 0)
        for (a, b) in lines {
            let va = f.vertices.first(where: { $0.position.distance(to: a) < 1e-9 }) ?? Vertex(position: a)
            let vb = f.vertices.first(where: { $0.position.distance(to: b) < 1e-9 }) ?? Vertex(position: b)
            if !f.vertices.contains(where: { $0.id == va.id }) { f.vertices.append(va) }
            if !f.vertices.contains(where: { $0.id == vb.id }) { f.vertices.append(vb) }
            f.walls.append(Wall(start: va.id, end: vb.id))
        }
        return f
    }

    /// The last-resort run-on carries a square wall metres to the wall ahead, never a slanted piece.
    func testALongRunOnNeverCarriesASlantedPiece() {
        let box = [(Point2(0, 0), Point2(10, 0)), (Point2(0, 0), Point2(0, 6)), (Point2(0, 6), Point2(10, 6))]
        var slanted = Self.floor(box + [(Point2(8, 3), Point2(6.2, 2.2))])
        slanted.autoClose(maxGap: Floor.Reach.lastResort, longRuns: true)
        // Run on, it would meet the bottom wall at (1.25, 0), 5.4 m away.
        XCTAssertFalse(slanted.vertices.contains { $0.position.distance(to: Point2(1.25, 0)) < 0.3 }, "no diagonal across the room")
        XCTAssertTrue(slanted.vertices.contains { $0.position.distance(to: Point2(6.2, 2.2)) < 1e-6 }, "the scanned piece is left as it is")
        var square = Self.floor(box + [(Point2(8, 3), Point2(6, 3))])
        square.autoClose(maxGap: Floor.Reach.lastResort, longRuns: true)
        XCTAssertTrue(square.vertices.contains { $0.position.distance(to: Point2(0, 3)) < 0.05 }, "a square wall is still run on to the wall ahead")
    }

    // MARK: The scan

    static func ground() throws -> (floor: Floor, notes: [String], floors: Int) {
        let run = try FaithfulPlanTests.pipeline("ClarkeSt", commercial: true)
        guard let f = run.project.floors.first(where: { $0.level == 0 }) else { throw NSError(domain: "floor", code: 1) }
        return (f, run.notes, run.project.floors.count)
    }

    /// The far end of the office, kept "outside" by the phone, is in the plan: the office runs about 15.9 m to its
    /// end wall, with the big window in it; nothing stands apart as a building of its own.
    func testTheFarEndOfTheOfficeIsInThePlan() throws {
        let g = try Self.ground()
        XCTAssertTrue(g.notes.contains { $0.contains("took for outside") }, "\(g.notes)")
        XCTAssertEqual(g.floors, 1, "no separate building")
        let xs = g.floor.vertices.map(\.position.x)
        XCTAssertGreaterThan((xs.max() ?? 0) - (xs.min() ?? 0), 15.5)
        XCTAssertTrue(g.floor.openings.contains { $0.kind == .window && $0.width > 4 }, "the big window")
    }

    /// The small stretch scanned on its own is kept where it was scanned, and asked about.
    func testTheSmallStretchIsKeptAndAskedAbout() throws {
        let g = try Self.ground()
        let asks = (g.floor.checks ?? []).filter { $0.kind == PlanCheck.unsureWall }
        XCTAssertEqual(asks.count, 2)
        for a in asks { XCTAssertNotNil(a.wallID.flatMap { g.floor.wall($0) }) }
    }

    /// No wall the app drew itself runs slanted across the office.
    func testNoDiagonalIsDrawnAcrossTheOffice() throws {
        let f = try Self.ground().floor
        guard let main = PlanQuality.mainDirection(f) else { return XCTFail("walls") }
        for w in f.walls where w.isAssumed && !w.isDivider {
            guard case let (a, b)? = f.ends(of: w), a.distance(to: b) > 0.5 else { continue }
            let t = abs(PlanQuality.turn(PlanQuality.folded(b - a), from: main))
            XCTAssertLessThanOrEqual(t, 10, "assumed wall \(a)-\(b) turned \(t)°")
        }
    }
}
