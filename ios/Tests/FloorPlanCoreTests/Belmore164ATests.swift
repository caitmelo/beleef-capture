import XCTest
@testable import FloorPlanCore

/// 164A Belmore Rd (`Belmore164A.json`, 17 Dec, build 202612171700, iPhone 17 Pro): a two-storey house, kitchen,
/// living and stairs on the ground floor, bedrooms and bathrooms upstairs. Three raw stretches: the ground floor in two
/// (6 and 9 walls), the first floor in one (30 walls). The fixture keeps the scan as the phone saved it, without the
/// video, RoomPlan's per-room copies and core models.
final class Belmore164ATests: XCTestCase {
    func testBelmore164APipelineOutput() throws {
        let run = try FaithfulPlanTests.pipeline("Belmore164A", commercial: false)
        RealScanHomeTests.report("164A Belmore Rd", run)
        for f in run.project.floors {
            FaithfulPlanTests.emit((f.checks ?? []).map { "  check \($0.kind): \($0.text)" }.joined(separator: "\n"))
            FaithfulPlanTests.emit(PlanQuality.check(f).map { "  issue \($0.kind): \($0.text)" }.joined(separator: "\n"))
            for r in f.rooms {
                let pts = f.polygon(of: r).map { String(format: "(%.2f, %.2f)", $0.x, $0.y) }.joined(separator: " ")
                FaithfulPlanTests.emit("  outline \(r.name.isEmpty ? r.kind.rawValue : r.name): \(pts)")
            }
        }
        // The stages, for the ground floor: as built, then closed into rooms.
        guard let scan = ScanParser.parse(try FaithfulPlanTests.fixture("Belmore164A")) else { return XCTFail("scan") }
        let built = PlanBuilder.build(scan)
        var text = "== 164A stages\n"
        for f in built.floors where f.level == 0 { text += "built " + FaithfulPlanTests.describe(f, walls: true) }
        for f in PlanPipeline.closed(built) where f.level == 0 { text += "closed " + FaithfulPlanTests.describe(f, walls: true) }
        for u in built.unsureWalls { text += String(format: "unsure L%d (%.2f, %.2f)-(%.2f, %.2f)\n", u.level, u.a.x, u.a.y, u.b.x, u.b.y) }
        FaithfulPlanTests.emit(text)
    }

    // MARK: The rules on their own

    /// A 1.4 m piece standing 0.5 m in front of the top wall, joined to the side wall, where the top wall stops just
    /// past that corner: the piece goes and the side wall runs on to the top wall. A real nib (joined at both ends),
    /// a piece far from the wall, or one with no free wall end beside it, stays.
    func testTheFaceOfSomethingInACornerIsNotAWall() {
        var f = ClarkeStTests.floor([(Point2(0, 7), Point2(0.05, 0.5)), (Point2(0.05, 0.5), Point2(1.45, 0.5)),
                                     (Point2(0, 0), Point2(6, 0)), (Point2(6, 0), Point2(6, 7))])
        XCTAssertEqual(f.dropCornerFaces(), 1)
        XCTAssertEqual(f.walls.count, 3)
        XCTAssertFalse(f.vertices.contains { $0.position.distance(to: Point2(1.45, 0.5)) < 1e-6 })
        XCTAssertTrue(f.walls.contains { w in
            guard case let (a, b)? = f.ends(of: w) else { return false }
            return Set([a, b].map { "\($0.x),\($0.y)" }) == Set(["0.0,7.0", "0.0,0.0"])
        }, "the side wall runs to the top wall's end")

        // Joined at both ends (a nib): stays.
        var nib = ClarkeStTests.floor([(Point2(0, 7), Point2(0.05, 0.5)), (Point2(0.05, 0.5), Point2(1.45, 0.5)),
                                       (Point2(1.45, 0.5), Point2(1.45, 0)), (Point2(0, 0), Point2(6, 0))])
        XCTAssertEqual(nib.dropCornerFaces(), 0)
        // The top wall runs on past the corner (not free there): a real step, stays.
        var step = ClarkeStTests.floor([(Point2(0, 7), Point2(0.05, 0.5)), (Point2(0.05, 0.5), Point2(1.45, 0.5)),
                                        (Point2(-2, 0), Point2(6, 0))])
        XCTAssertEqual(step.dropCornerFaces(), 0)
        // Over 80 cm in front: a room's own wall, stays.
        var far = ClarkeStTests.floor([(Point2(0, 7), Point2(0.05, 1.2)), (Point2(0.05, 1.2), Point2(1.45, 1.2)),
                                       (Point2(0, 0), Point2(6, 0))])
        XCTAssertEqual(far.dropCornerFaces(), 0)
    }

    /// Glass the mesh saw standing loose in a room, near no wall at either end, is not drawn as a glass wall.
    func testLooseGlassInARoomIsAReflection() {
        var f = ClarkeStTests.floor([(Point2(0, 0), Point2(6, 0)), (Point2(6, 0), Point2(6, 4)), (Point2(6, 4), Point2(0, 4)), (Point2(0, 4), Point2(0, 0))])
        f.adoptNewRooms()
        XCTAssertEqual(f.rooms.count, 1)
        XCTAssertTrue(MeshGridPass.looseInRoom(Point2(3, 1), Point2(3, 3), f), "loose in the middle")
        XCTAssertFalse(MeshGridPass.looseInRoom(Point2(3, 0.1), Point2(3, 2.5), f), "from a wall: a glass partition")
        XCTAssertFalse(MeshGridPass.looseInRoom(Point2(7, 1), Point2(7, 3), f), "outside the rooms")
    }

    // MARK: The scan

    static func ground() throws -> Floor {
        let run = try FaithfulPlanTests.pipeline("Belmore164A", commercial: false)
        guard let f = run.project.floors.first(where: { $0.level == 0 }) else { throw NSError(domain: "floor", code: 1) }
        return f
    }

    /// The kitchen has one top wall: no wall across the plan runs alongside another under 0.8 m away for a metre or more.
    func testTheKitchenHasOneTopWall() throws {
        let f = try Self.ground()
        let lines = f.walls.filter { !$0.isDivider }.compactMap { w -> (Point2, Point2)? in f.ends(of: w).map { ($0.0, $0.1) } }
        for (i, p) in lines.enumerated() {
            for q in lines[(i + 1)...] {
                let lp = p.0.distance(to: p.1), lq = q.0.distance(to: q.1)
                guard lp > 1e-6, lq > 1e-6 else { continue }
                let u = (p.1 - p.0) / lp
                guard abs(u.y) < 0.1, RawStretches.lineTurn(u, (q.1 - q.0) / lq) <= 5 else { continue }
                let gap = abs(((q.0 + q.1) / 2 - p.0).dot(u.perpendicular))
                guard gap > 0.05, gap < 0.8 else { continue }
                let t1 = (q.0 - p.0).dot(u), t2 = (q.1 - p.0).dot(u)
                let overlap = min(max(t1, t2), lp) - max(min(t1, t2), 0)
                XCTAssertLessThan(overlap, 1.0, "two walls side by side \(gap) m apart: \(p) and \(q)")
            }
        }
    }

    /// No tangled room, and no glass standing loose in the living room.
    func testNoTangledRoomAndNoLooseGlass() throws {
        let f = try Self.ground()
        XCTAssertFalse(PlanQuality.check(f).contains { $0.kind == .badRoomShape })
        XCTAssertTrue(f.rooms.contains { $0.kind == .kitchen })
        // The mesh's glass beside the living room's sliding door (reflections) is not drawn as walls in the room.
        guard let living = f.rooms.first(where: { $0.kind == .living }) else { return XCTFail("a living room") }
        let poly = f.polygon(of: living)
        for w in f.walls where w.isGlass {
            guard case let (a, b)? = f.ends(of: w) else { continue }
            let mid = (a + b) / 2
            XCTAssertFalse(Geometry.contains(poly, mid) && Geometry.distance(from: mid, toPolygon: poly) > 0.3,
                           "glass standing in the living room: \(a)-\(b)")
        }
        // The kitchen takes in the strip that was left outside it, and is no longer an estimate.
        guard let kitchen = f.rooms.first(where: { $0.kind == .kitchen }) else { return XCTFail("a kitchen") }
        XCTAssertGreaterThan(f.area(of: kitchen), 16)
        XCTAssertFalse(kitchen.isApproximate)
    }
}

