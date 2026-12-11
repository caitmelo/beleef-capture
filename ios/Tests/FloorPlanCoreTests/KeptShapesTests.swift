import XCTest
@testable import FloorPlanCore

/// Curved walls, bay windows, angled walls with a window and raked ceilings are kept as the house has them,
/// never squared off.
final class KeptShapesTests: XCTestCase {
    /// Walls joining `pts` in order (closed), then a room inside at `inside`.
    private func ring(_ f: inout Floor, _ pts: [Point2], inside: Point2, kind: RoomKind = .living) {
        for i in pts.indices { _ = f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.01) }
        _ = f.addRoom(at: inside, kind: kind)
    }

    private func hasCorner(_ f: Floor, near p: Point2, within tol: Double = 0.02) -> Bool {
        f.vertices.contains { $0.position.distance(to: p) <= tol }
    }

    private func wallID(_ f: Floor, _ p: Point2, _ q: Point2) -> UUID? {
        f.walls.first { w in
            guard case let (a, b)? = f.ends(of: w) else { return false }
            return (a.distance(to: p) < 0.02 && b.distance(to: q) < 0.02) || (a.distance(to: q) < 0.02 && b.distance(to: p) < 0.02)
        }?.id
    }

    // MARK: Curved walls

    /// A 4 × 3 room whose front wall is an arc bulging 1 m out.
    private func curvedRoom(markCurved: Bool) -> (Floor, [Point2]) {
        var f = Floor(name: "Ground")
        let arc = ScanCurve.points(from: Point2(0, 0), to: Point2(4, 0), radius: 2.5, side: -1)
        let pts = arc + [Point2(4, 3), Point2(0, 3)]
        for i in pts.indices {
            let id = f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.01)
            if markCurved, i < arc.count - 1, let id = id, let k = f.walls.firstIndex(where: { $0.id == id }) {
                f.walls[k].curved = true
                f.walls[k].scanConfidence = 2
            }
        }
        _ = f.addRoom(at: Point2(2, 1.5), kind: .living)
        return (f, arc)
    }

    func testACurvedWallIsNeverSquared() {
        let made = curvedRoom(markCurved: true)
        var f = made.0
        let arc = made.1
        XCTAssertGreaterThanOrEqual(f.walls.filter(\.isCurved).count, 6)
        XCTAssertEqual(f.keptShapeWalls().count, f.walls.filter(\.isCurved).count)
        _ = f.squareToMainDirections(within: FloorRepair.squareWithin)
        _ = f.straighten(within: 5)
        _ = f.repairScan()
        for p in arc { XCTAssertTrue(hasCorner(f, near: p), "arc point \(p) kept") }
        // The deepest point of the bulge is still 1 m out.
        let lowest = f.vertices.map(\.position.y).min() ?? 0
        XCTAssertEqual(lowest, -1.0, accuracy: 0.03)

        // The same walls not marked curved: the squaring flattens the middle of the arc (what it used to do).
        var plain = curvedRoom(markCurved: false).0
        _ = plain.squareToMainDirections(within: FloorRepair.squareWithin)
        XCTAssertFalse(arc.allSatisfy { hasCorner(plain, near: $0) })
    }

    func testACurvedWallFromTheScanStaysAnArc() throws {
        func surface(_ p: Point2, _ q: Point2, curve: [String: Any]? = nil) -> [String: Any] {
            let m = (p + q) / 2, u = (q - p).normalized
            var s: [String: Any] = ["identifier": UUID().uuidString,
                                    "transform": [u.x, 0, u.y, 0, 0, 1, 0, 0, -u.y, 0, u.x, 0, m.x, 1.3, m.y, 1],
                                    "dimensions": [p.distance(to: q), 2.6, 0], "confidence": ["high": [String: Any]()]]
            if let curve = curve { s["curve"] = curve }
            return s
        }
        let a = Point2(0, 0), b = Point2(4, 0), c = Point2(4, 3), d = Point2(0, 3)
        // The curve's centre is 1.5 m into the room: the wall bulges 1 m out of it.
        let walls = [surface(a, b, curve: ["radius": 2.5, "center": [0, 1.5]]), surface(b, c), surface(c, d), surface(d, a)]
        let root: [String: Any] = ["structure": ["walls": walls, "doors": [], "windows": [], "openings": [], "objects": []]]
        let scan = try XCTUnwrap(ScanParser.parse(try JSONSerialization.data(withJSONObject: root)))
        XCTAssertGreaterThanOrEqual(scan.surfaces.filter(\.curved).count, 6)
        let floor = try XCTUnwrap(PlanPipeline.finish(PlanBuilder.build(scan), commercial: false).floors.first)
        let curved = floor.walls.filter(\.isCurved)
        XCTAssertGreaterThanOrEqual(curved.count, 6, "the curved wall is drawn as an arc of short walls")
        // No piece of the arc was turned flat: each keeps its own direction (at most one runs straight across).
        let flat = curved.filter { w in
            guard case let (p, q)? = floor.ends(of: w) else { return false }
            let d = (q - p).normalized
            return abs(d.x) < 0.01 || abs(d.y) < 0.01
        }
        XCTAssertLessThanOrEqual(flat.count, 1)
        // 4 m wide, 3 m deep and the 1 m bulge.
        let xs = floor.vertices.map(\.position.x), ys = floor.vertices.map(\.position.y)
        XCTAssertEqual((xs.max() ?? 0) - (xs.min() ?? 0), 4.0, accuracy: 0.15)
        XCTAssertEqual((ys.max() ?? 0) - (ys.min() ?? 0), 4.0, accuracy: 0.15, "bulge kept")
    }

    // MARK: Bay windows

    func testASymmetricBayIsLeftAlone() {
        var f = Floor(name: "Ground")
        // A 45° bay 0.6 m deep out of the front wall of a 6 × 4 room.
        let pts = [Point2(0, 0), Point2(1.5, 0), Point2(2.1, -0.6), Point2(3.9, -0.6), Point2(4.5, 0), Point2(6, 0),
                   Point2(6, 4), Point2(0, 4)]
        ring(&f, pts, inside: Point2(3, 2))
        let bay = f.bayWalls()
        XCTAssertEqual(bay.count, 2)
        XCTAssertTrue(wallID(f, pts[1], pts[2]).map { bay.contains($0) } ?? false)
        XCTAssertTrue(wallID(f, pts[3], pts[4]).map { bay.contains($0) } ?? false)
        _ = f.repairScan()
        _ = f.tidyForQuality()
        for p in pts { XCTAssertTrue(hasCorner(f, near: p, within: 0.05), "corner \(p) kept") }
    }

    func testAThirtyDegreeBayIsNotTakenForAScanningMistake() {
        var f = Floor(name: "Ground")
        let depth = tan(30 * Double.pi / 180)
        let pts = [Point2(0, 0), Point2(2, 0), Point2(3, -depth), Point2(4, 0), Point2(6, 0), Point2(6, 4), Point2(0, 4)]
        ring(&f, pts, inside: Point2(3, 2))
        XCTAssertEqual(f.bayWalls().count, 2)
        XCTAssertTrue(f.junkDiagonals().isEmpty)
        _ = f.repairScan()
        XCTAssertNotNil(wallID(f, pts[1], pts[2]))
        XCTAssertNotNil(wallID(f, pts[2], pts[3]))
    }

    func testALopsidedOrTooDeepBayIsNotABay() {
        // Sides at 30° and 60°: not mirrored.
        var f = Floor(name: "Ground")
        let pts = [Point2(0, 0), Point2(2, 0), Point2(2 + 0.6 / tan(30 * Double.pi / 180), -0.6),
                   Point2(4.5 - 0.6 / tan(60 * Double.pi / 180), -0.6), Point2(4.5, 0), Point2(6, 0), Point2(6, 4), Point2(0, 4)]
        ring(&f, pts, inside: Point2(3, 2))
        XCTAssertTrue(f.bayWalls().isEmpty)
        // Standing 2 m out: a wing, not a bay.
        var g = Floor(name: "Ground")
        let deep = [Point2(0, 0), Point2(1, 0), Point2(3, -2), Point2(5, 0), Point2(8, 0), Point2(8, 4), Point2(0, 4)]
        ring(&g, deep, inside: Point2(4, 2))
        XCTAssertTrue(g.bayWalls().isEmpty)
    }

    func testAnAngledWallWithAWindowIsKept() {
        var f = Floor(name: "Ground")
        let drop = 2 * tan(35 * Double.pi / 180)
        let pts = [Point2(0, 0), Point2(6, 0), Point2(6, 3), Point2(2, 3), Point2(0, 3 - drop)]
        ring(&f, pts, inside: Point2(3, 1.5))
        guard let angled = wallID(f, pts[3], pts[4]) else { return XCTFail("angled wall") }
        XCTAssertFalse(f.keptShapeWalls().contains(angled), "no window yet")
        XCTAssertNotNil(f.addOpening(.window, near: (pts[3] + pts[4]) / 2))
        XCTAssertTrue(f.keptShapeWalls().contains(angled))
        XCTAssertFalse(f.junkDiagonals().contains(angled))
        _ = f.repairScan()
        XCTAssertNotNil(wallID(f, pts[3], pts[4]))
        XCTAssertTrue(f.openings.contains { $0.kind == .window })
    }

    // MARK: Raked ceilings

    private func rakedRoom(_ heights: [Double]) -> Floor {
        var f = Floor(name: "Ground")
        ring(&f, [Point2(0, 0), Point2(5, 0), Point2(5, 4), Point2(0, 4)], inside: Point2(2.5, 2))
        for (i, h) in heights.enumerated() where i < f.walls.count {
            f.walls[i].height = h
            f.walls[i].scanConfidence = 2
        }
        return f
    }

    func testARoomWithWallsOfDifferentHeightsHasARakedCeiling() throws {
        let f = rakedRoom([2.4, 3.0, 3.6, 3.0])
        let range = try XCTUnwrap(f.rakedCeiling(of: f.rooms[0]))
        XCTAssertEqual(range.lowerBound, 2.4, accuracy: 1e-9)
        XCTAssertEqual(range.upperBound, 3.6, accuracy: 1e-9)
        XCTAssertEqual(KeptShapes.rakedText(range, units: .metric), "Raked ceiling 2.4–3.6 m")
        // A floor above it: the ceiling is flat whatever the walls say.
        XCTAssertNil(f.rakedCeiling(of: f.rooms[0], covered: true))

        var p = Project(floors: [f])
        XCTAssertEqual(p.markRakedCeilings().count, 1)
        XCTAssertEqual(p.floors[0].rooms[0].rakedRange, 2.4...3.6)
        // Survives saving.
        let back = try JSONDecoder().decode(Project.self, from: try JSONEncoder().encode(p))
        XCTAssertEqual(back.floors[0].rooms[0].rakedRange, 2.4...3.6)

        var upper = rakedRoom([2.4, 2.4, 2.4, 2.4])
        upper.level = 1
        var twoLevels = Project(floors: [f, upper])
        twoLevels.markRakedCeilings()
        XCTAssertNil(twoLevels.floors[0].rooms[0].rakedRange, "a room under the level above has a flat ceiling")
    }

    func testAFlatCeilingOrAStairwellIsNotRaked() {
        let flat = rakedRoom([2.4, 2.6, 2.45, 2.7])
        XCTAssertNil(flat.rakedCeiling(of: flat.rooms[0]))
        var stairwell = rakedRoom([2.4, 4.0, 4.0, 2.4])
        stairwell.icons.append(PlacedIcon(symbol: "stairs", position: Point2(2.5, 2), rotation: 0, width: 1, depth: 3))
        XCTAssertNil(stairwell.rakedCeiling(of: stairwell.rooms[0]))
        // A balustrade (a low wall) is not a ceiling height.
        let rail = rakedRoom([2.4, 1.0, 2.4, 2.5])
        XCTAssertNil(rail.rakedCeiling(of: rail.rooms[0]))
    }

    func testOneTallWallIsNotASlope() {
        // One side wall standing tall (a stairwell or void beside it): the walls don't slope across the room.
        let side = rakedRoom([2.4, 3.6, 2.4, 2.4])
        XCTAssertNil(side.rakedCeiling(of: side.rooms[0]))
        // The far wall tall but the end walls low: not a slope either.
        let far = rakedRoom([2.4, 2.4, 3.6, 2.4])
        XCTAssertNil(far.rakedCeiling(of: far.rooms[0]))
        // A slope, but the high wall is the one it shares with the stairs: left out, the rest is flat.
        var f = Floor(name: "Ground")
        ring(&f, [Point2(0, 0), Point2(5, 0), Point2(5, 4), Point2(0, 4)], inside: Point2(2.5, 2))
        ring(&f, [Point2(0, 4), Point2(5, 4), Point2(5, 7), Point2(0, 7)], inside: Point2(2.5, 5.5), kind: .stairs)
        guard let room = f.rooms.first(where: { $0.kind != .stairs }) else { return XCTFail("room") }
        for i in f.walls.indices {
            guard case let (a, b)? = f.ends(of: f.walls[i]) else { continue }
            f.walls[i].scanConfidence = 2
            let y = (a.y + b.y) / 2
            f.walls[i].height = y >= 4 ? 4.0 : (y > 0.5 ? 3.2 : 2.4)
        }
        XCTAssertNil(f.rakedCeiling(of: room))
    }

    // MARK: The real scans

    private func lines(_ name: String, commercial: Bool, rooms only: Bool) throws -> [String] {
        let run = try FaithfulPlanTests.pipeline(name, commercial: commercial)
        let text = run.project.floors.map { FaithfulPlanTests.describe($0, walls: !only) }.joined()
        let all = text.split(separator: "\n").map(String.init)
        // Rooms only: kind, size and place (numbering of equal rooms may swap).
        let rooms = all.filter { $0.hasPrefix("  room") }.map { line -> String in
            guard let i = line.firstIndex(of: "[") else { return line }
            return String(line[i...])
        }
        return (only ? rooms : all).sorted()
    }

    /// Keeping curves, bays and angled window walls changes nothing on the real scans that have none, and on
    /// 8 Asimus Cct (which has a curved wall) changes no room.
    func testKeptShapesChangeNothingElseOnTheRealScans() throws {
        for (name, commercial, roomsOnly) in [("ShortSt", false, false), ("ShortStFirstFloor", false, false), ("UhrigRd", false, false),
                                              ("Belmore", true, false), ("Asimus", false, true)] {
            KeptShapes.enabled = false
            let without = try lines(name, commercial: commercial, rooms: roomsOnly)
            KeptShapes.enabled = true
            let kept = try lines(name, commercial: commercial, rooms: roomsOnly)
            let changed = Set(without).symmetricDifference(Set(kept)).sorted().prefix(8)
            guard !changed.isEmpty else { continue }
            // Some steps break ties by the ids the build makes up, so a scan can come out two ways: a run
            // without the kept shapes that matches is the same plan.
            KeptShapes.enabled = false
            var again: [[String]] = []
            for _ in 0..<3 { again.append(try lines(name, commercial: commercial, rooms: roomsOnly)) }
            KeptShapes.enabled = true
            if again.contains(kept) { continue }
            // Which rule made the difference, for the log.
            var by: [String] = []
            for (bays, windows, rule) in [(true, false, "bays"), (false, true, "windows")] {
                KeptShapes.bays = bays
                KeptShapes.windows = windows
                let one = try lines(name, commercial: commercial, rooms: roomsOnly)
                by.append("\(rule): \(Set(without).symmetricDifference(Set(one)).count)")
            }
            KeptShapes.bays = true
            KeptShapes.windows = true
            XCTFail("\(name) [\(by.joined(separator: ", "))]: \(changed.joined(separator: " | "))")
        }
        KeptShapes.enabled = true
        KeptShapes.bays = true
        KeptShapes.windows = true
    }

    func testTheRealScansKeepTheirCurveAndFlatCeilingsStayFlat() throws {
        // None of these homes has a raked ceiling: 8 Short St's first floor (Bath, BIR, Bed 1) and 166 Belmore
        // Rd's first-floor corridor have taller walls beside the stairs and voids, not a slope.
        for (name, commercial) in [("Asimus", false), ("UhrigRd", false), ("ShortSt", false), ("ShortStFirstFloor", false), ("Belmore", true)] {
            let run = try FaithfulPlanTests.pipeline(name, commercial: commercial)
            for f in run.project.floors {
                for r in f.rooms { XCTAssertNil(r.rakedRange, "\(name) \(f.name) \(r.name)") }
            }
            if name == "Asimus" {
                let curved = run.project.floors.flatMap(\.walls).filter(\.isCurved)
                XCTAssertGreaterThanOrEqual(curved.count, 3, "8 Asimus Cct's curved wall is drawn as an arc")
            }
        }
    }

}
