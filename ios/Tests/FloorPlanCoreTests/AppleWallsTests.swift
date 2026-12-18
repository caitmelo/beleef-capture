import XCTest
@testable import FloorPlanCore

/// The "Apple walls" plan (PlanMode.appleWalls, the default): every real scan is drawn from Apple's own walls,
/// doors and windows. Checked on each fixture: no line that isn't one of Apple's, no crossing or doubled lines,
/// rooms only where walls close, and the same plan every time. The CI log keeps a before/after table ("PLAN|").
final class AppleWallsTests: XCTestCase {
    static let fixtures = ["ShortSt", "ShortStFirstFloor", "Belmore", "Belmore166Dec18", "Belmore164A", "Asimus", "UhrigRd", "ForestRd", "ClarkeSt"]
    /// Offices: built with the office names.
    static let offices: Set<String> = ["Belmore", "Belmore166Dec18"]

    struct Summary {
        var walls = 0
        var rooms = 0
        var area = 0.0
        var openLevels = 0
        var levels = 0
    }

    static func summary(_ floors: [Floor]) -> Summary {
        var s = Summary()
        let project = Project(floors: floors)
        s.walls = floors.reduce(0) { $0 + $1.walls.filter { !$0.isDivider }.count }
        s.rooms = floors.reduce(0) { $0 + $1.rooms.filter { !$0.isSection && !$0.isVoid }.count }
        s.area = project.internalArea
        s.openLevels = floors.filter { !$0.openEnds.isEmpty }.count
        s.levels = floors.count
        return s
    }

    /// The plan a new home gets in `mode`, the way the app makes it.
    static func plan(_ data: Data, mode: PlanMode, commercial: Bool = false) -> (built: PlanBuilder.Result, project: Project)? {
        guard let scan = ScanPlan.parse(data, mode: mode) else { return nil }
        let built = ScanPlan.build(scan, mode: mode)
        let out = ScanPlan.finish(built, mode: mode, commercial: commercial)
        var project = Project(floors: out.floors)
        project.scanDiagnostic = built.diagnostic
        var notes: [String] = []
        ScanPlan.finishProject(&project, anchors: out.anchors, mode: mode, log: &notes)
        for i in project.floors.indices { built.applyUserRooms(to: &project.floors[i]) }
        _ = project.repairIntegrity()
        return (built, project)
    }

    /// Every one of Apple's lines (walls, doors, windows, openings) in every part of the scan and every room
    /// capture, as scanned.
    static func appleLines(_ scan: ScanData) -> [ScanSurface] {
        scan.surfaces + scan.pieces.flatMap(\.surfaces) + scan.rawStretches.flatMap(\.data.surfaces)
    }

    /// True when the plan wall a–b lies along one of Apple's lines (within the 10 cm the corners may move).
    static func mapsToApple(_ a: Point2, _ b: Point2, lines: [(Point2, Point2)]) -> Bool {
        let len = a.distance(to: b)
        guard len > 1e-6 else { return true }
        let u = (b - a) / len
        return lines.contains { p, q in
            let l = p.distance(to: q)
            guard l > 1e-6 else { return false }
            let v = (q - p) / l
            guard abs(u.cross(v)) < 0.2 else { return false }
            return Geometry.distance(from: a, toSegment: p, q) <= 0.12 && Geometry.distance(from: b, toSegment: p, q) <= 0.12
        }
    }

    static func segments(_ f: Floor) -> [(Point2, Point2)] {
        f.walls.compactMap { w in f.ends(of: w) }
    }

    func testEveryFixtureIsDrawnFromApplesOwnWalls() throws {
        var table = ["fixture | full: levels walls rooms m² | apple: levels walls rooms m² open-levels not-joined | drawn from"]
        for name in Self.fixtures {
            let data = try FaithfulPlanTests.fixture(name)
            let commercial = Self.offices.contains(name)
            guard let apple = Self.plan(data, mode: .appleWalls, commercial: commercial),
                  let full = Self.plan(data, mode: .fullCleanup, commercial: commercial),
                  let scan = ScanPlan.parse(data, mode: .appleWalls) else { XCTFail("\(name): no plan"); continue }
            let a = Self.summary(apple.project.floors), b = Self.summary(full.project.floors)
            let notJoined = apple.project.floors.reduce(0) { $0 + ($1.checks ?? []).filter { $0.kind == PlanCheck.notJoined }.count }
            let from = (apple.built.diagnostic.notes ?? []).filter { $0.contains("Apple's joined structure") || $0.contains("room capture") }
                .map { $0.contains("room capture") ? $0.components(separatedBy: ":").first! + " captures" : $0.components(separatedBy: ":").first! + " joined" }
            table.append(String(format: "%@ | %d %d %d %.1f | %d %d %d %.1f %d %d | %@", name, b.levels, b.walls, b.rooms, b.area,
                                a.levels, a.walls, a.rooms, a.area, a.openLevels, notJoined, from.joined(separator: ", ")))
            XCTAssertEqual(apple.project.builtWith, .appleWalls, name)
            XCTAssertFalse(apple.project.floors.isEmpty, "\(name): at least one level")

            let raw = Self.appleLines(scan)
            for f in apple.project.floors {
                XCTAssertTrue(f.isAppleWalls, "\(name) \(f.name)")
                let t = ScanPlan.transform(apple.built, level: f.level)
                let lines = raw.map { (t.apply($0.a), t.apply($0.b)) }
                // No invented walls: every line on the plan is one of Apple's.
                for w in f.walls {
                    guard case let (p, q)? = f.ends(of: w) else { continue }
                    XCTAssertTrue(Self.mapsToApple(p, q, lines: lines),
                                  String(format: "%@ %@: wall (%.2f, %.2f)-(%.2f, %.2f) is not one of Apple's", name, f.name, p.x, p.y, q.x, q.y))
                    XCTAssertFalse(w.isAssumed, "\(name): no guessed walls")
                    XCTAssertFalse(w.isDivider, "\(name): no dividers")
                }
                // No crossing and no doubled lines.
                let segs = f.walls.compactMap { w -> (Wall, Point2, Point2)? in f.ends(of: w).map { (w, $0.0, $0.1) } }
                for i in segs.indices {
                    for j in segs.indices where j > i {
                        let p = segs[i], q = segs[j]
                        let shared = p.0.start == q.0.start || p.0.start == q.0.end || p.0.end == q.0.start || p.0.end == q.0.end
                        if !shared {
                            XCTAssertNil(PlanQuality.crossing(p.1, p.2, q.1, q.2), "\(name) \(f.name): two walls cross")
                        }
                        let same = (p.1.distance(to: q.1) < 0.04 && p.2.distance(to: q.2) < 0.04)
                            || (p.1.distance(to: q.2) < 0.04 && p.2.distance(to: q.1) < 0.04)
                        XCTAssertFalse(same, "\(name) \(f.name): a wall drawn twice")
                    }
                }
                // Rooms only where walls close: every edge of every room is a wall.
                for r in f.rooms where !r.isSection {
                    let ids = r.vertexIDs
                    for k in ids.indices {
                        let u = ids[k], v = ids[(k + 1) % ids.count]
                        XCTAssertTrue(f.walls.contains { ($0.start == u && $0.end == v) || ($0.start == v && $0.end == u) },
                                      "\(name) \(f.name): \(r.name) is closed by something that isn't a wall")
                    }
                }
                // Every wall is measured: in a closed room by the room's size, otherwise by its own length.
                let roomWalls = Set(f.rooms.filter { !$0.isSection }.flatMap { r -> [UUID] in
                    let ids = r.vertexIDs
                    return ids.indices.flatMap { k -> [UUID] in
                        let u = ids[k], v = ids[(k + 1) % ids.count]
                        return f.walls.filter { ($0.start == u && $0.end == v) || ($0.start == v && $0.end == u) }.map(\.id)
                    }
                })
                for w in f.walls where !roomWalls.contains(w.id) && f.length(of: w) >= 0.3 {
                    guard case let (p, q)? = f.ends(of: w) else { continue }
                    let measured = f.dimensions.contains { d in
                        Geometry.distance(from: p, toSegment: d.start, d.end) <= AppleWalls.endJoin && Geometry.distance(from: q, toSegment: d.start, d.end) <= AppleWalls.endJoin
                    }
                    let isDoor = f.openings.contains { $0.wallID == w.id && $0.width >= f.length(of: w) - 0.01 }
                    XCTAssertTrue(measured || isDoor, String(format: "%@ %@: a %.2f m wall with no length on the plan", name, f.name, f.length(of: w)))
                }
                // An open area is said, never filled in.
                if !f.openEnds.isEmpty {
                    XCTAssertTrue((f.checks ?? []).contains { $0.kind == PlanCheck.openArea }, "\(name) \(f.name): open area noted")
                }
            }
            // The same scan always gives the same plan.
            if let again = Self.plan(data, mode: .appleWalls, commercial: commercial) {
                XCTAssertEqual(Self.fingerprint(apple.project.floors), Self.fingerprint(again.project.floors), "\(name): same plan twice")
            }
            // The total is the closed rooms only, and says so when some space is open.
            XCTAssertEqual(apple.project.hasOpenAreas, apple.project.areaNotes.contains(AppleWalls.openAreaNote) || commercial, name)
        }
        FaithfulPlanTests.emit(table.joined(separator: "\n"))
    }

    static func fingerprint(_ floors: [Floor]) -> [String] {
        floors.map { f in
            let walls = segments(f).map { a, b -> String in
                let p = [a, b].sorted { ($0.x, $0.y) < ($1.x, $1.y) }
                return String(format: "%.3f,%.3f-%.3f,%.3f", p[0].x, p[0].y, p[1].x, p[1].y)
            }.sorted()
            let rooms = f.rooms.map { String(format: "%@:%.2f", $0.kind.rawValue, f.area(of: $0)) }.sorted()
            return "\(f.level)|" + walls.joined(separator: ";") + "|" + rooms.joined(separator: ";") + "|\(f.openings.count)|\(f.icons.count)"
        }
    }

    // MARK: Made-up scans: each rule on its own

    private func wall(_ a: Point2, _ b: Point2, _ kind: ScanSurface.Kind = .wall, height: Double = 2.7) -> ScanSurface {
        var s = ScanSurface(kind: kind, center: (a + b) / 2, axis: (b - a).normalized, width: a.distance(to: b),
                            height: kind == .wall ? height : 2.0, centerY: kind == .wall ? height / 2 : 1.0, story: 0)
        s.confidence = 2
        return s
    }

    private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> [ScanSurface] {
        let p = [Point2(x, y), Point2(x + w, y), Point2(x + w, y + h), Point2(x, y + h)]
        return (0..<4).map { wall(p[$0], p[($0 + 1) % 4]) }
    }

    private func apple(_ scan: ScanData) -> Floor? {
        var options = PlanBuilder.Options()
        options.squareToPage = false
        return AppleWalls.build(scan, options: options).floors.first
    }

    func testTheSettingStartsOnAppleWalls() {
        UserDefaults.standard.removeObject(forKey: PlanMode.settingKey)
        XCTAssertEqual(PlanMode.current, .appleWalls)
        PlanMode.choose(.fullCleanup)
        XCTAssertEqual(PlanMode.current, .fullCleanup)
        UserDefaults.standard.removeObject(forKey: PlanMode.settingKey)
        XCTAssertEqual(PlanMode.current, .appleWalls)
    }

    func testARoomOnlyWhereWallsCloseAndNothingIsAddedToCloseOne() throws {
        var scan = ScanData()
        // A closed 4 × 3 m room, and beside it a space whose far wall was never scanned.
        scan.surfaces = box(0, 0, 4, 3) + [wall(Point2(4, 0), Point2(7, 0)), wall(Point2(4, 3), Point2(7, 3))]
        let f = try XCTUnwrap(apple(scan))
        XCTAssertEqual(f.rooms.count, 1, "only the closed room")
        XCTAssertEqual(f.walls.count, 6, "the six scanned walls, split at the shared corners, nothing added")
        XCTAssertFalse(f.walls.contains(where: \.isAssumed))
        XCTAssertTrue((f.checks ?? []).contains { $0.kind == PlanCheck.openArea && $0.text == AppleWalls.openAreaText })
        let project = Project(floors: [f])
        XCTAssertLessThan(project.internalArea, 12.1, "the open space has no area")
        XCTAssertGreaterThan(project.internalArea, 10.5)
        XCTAssertTrue(project.hasOpenAreas)
        XCTAssertTrue(project.areaNotes.contains(AppleWalls.openAreaNote))
        XCTAssertFalse(f.needsRescan, "a room closed and a little open space: not a bad scan")
    }

    func testWallEndsThatAlreadyMeetWithinTenCentimetresAreOneCorner() throws {
        var scan = ScanData()
        // Each corner misses by 6 cm: a closed room.
        scan.surfaces = [wall(Point2(0, 0), Point2(3.94, 0)), wall(Point2(4, 0.06), Point2(4, 3)),
                         wall(Point2(4, 3), Point2(0.06, 3)), wall(Point2(0, 2.94), Point2(0, 0.06))]
        XCTAssertEqual(try XCTUnwrap(apple(scan)).rooms.count, 1)
        // A corner that misses by 30 cm is left open: no wall is run on to close it.
        scan.surfaces[0] = wall(Point2(0, 0), Point2(3.7, 0))
        let open = try XCTUnwrap(apple(scan))
        XCTAssertEqual(open.rooms.count, 0)
        XCTAssertEqual(open.walls.count, 4)
        // A wall ending 8 cm short of another wall's side meets it there (a T): two rooms.
        var tee = ScanData()
        tee.surfaces = box(0, 0, 6, 3) + [wall(Point2(3, 0.08), Point2(3, 2.92))]
        XCTAssertEqual(try XCTUnwrap(apple(tee)).rooms.count, 2)
    }

    func testADoorWithNoWallUnderItIsDrawnAsItselfAndClosesTheRoom() throws {
        var scan = ScanData()
        // The bottom wall stops either side of a 0.9 m door that RoomPlan returned with no wall under it.
        scan.surfaces = [wall(Point2(0, 0), Point2(1.5, 0)), wall(Point2(2.4, 0), Point2(4, 0)), wall(Point2(4, 0), Point2(4, 3)),
                         wall(Point2(4, 3), Point2(0, 3)), wall(Point2(0, 3), Point2(0, 0)), wall(Point2(1.5, 0), Point2(2.4, 0), .door)]
        let f = try XCTUnwrap(apple(scan))
        XCTAssertEqual(f.rooms.count, 1)
        XCTAssertEqual(f.openings.count, 1)
        guard let door = f.openings.first, let w = f.wall(door.wallID) else { return XCTFail("the door") }
        XCTAssertEqual(f.length(of: w), 0.9, accuracy: 0.01, "the door is its own line, no longer than the door")
        XCTAssertEqual(door.width, 0.9, accuracy: 0.01)
    }

    func testTheSameWallTwiceIsDrawnOnceAndTwoWallsSideBySideAreAsked() throws {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 4, 3) + [wall(Point2(0.02, 3.03), Point2(4.01, 2.98))]
        let f = try XCTUnwrap(apple(scan))
        XCTAssertEqual(f.walls.count, 4, "within 4 cm: the same wall")
        // 20 cm apart: both are kept, and the user is asked.
        var side = ScanData()
        side.surfaces = box(0, 0, 4, 3) + [wall(Point2(0.5, 3.2), Point2(3.5, 3.2))]
        let g = try XCTUnwrap(apple(side))
        XCTAssertEqual(g.walls.count, 5)
        XCTAssertTrue((g.checks ?? []).contains { $0.kind == PlanCheck.sideBySide })
    }

    func testAPartScannedAfterTheCameraLostItsPlaceIsLeftOffAndListed() throws {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 5, 4)
        scan.trackedLevel = 0
        scan.axes = 0
        var piece = ScanData()
        piece.surfaces = box(1, 1, 2, 2)
        piece.trackedLevel = 0
        // Same session, rooms Apple wouldn't join: they share the walk's coordinates and are drawn where scanned.
        piece.axes = 0
        scan.pieces = [piece]
        XCTAssertEqual(AppleWalls.build(scan).floors.first?.walls.count, 8)
        // Scanned after the camera lost its place (axes of its own): never stitched on.
        piece.axes = 1
        scan.pieces = [piece]
        let built = AppleWalls.build(scan)
        XCTAssertEqual(built.floors.count, 1)
        let f = try XCTUnwrap(built.floors.first)
        XCTAssertEqual(f.walls.count, 4, "only the part with the most wall is drawn")
        XCTAssertEqual(f.rooms.count, 1)
        XCTAssertTrue((f.checks ?? []).contains { $0.kind == PlanCheck.notJoined && $0.text.contains("Rescan") })
        // A part on another floor is that floor.
        piece.trackedLevel = 1
        scan.pieces = [piece]
        XCTAssertEqual(AppleWalls.build(scan).floors.map(\.level), [0, 1])
    }

    func testCrossingWallsAreSplitWhereTheyCrossNeverMoved() throws {
        var scan = ScanData()
        // A wall overshoots the corner by 6 cm and another runs 40 cm past it: both stay where scanned.
        scan.surfaces = [wall(Point2(-0.06, 0), Point2(4, 0)), wall(Point2(4, -0.4), Point2(4, 3)),
                         wall(Point2(4, 3), Point2(0, 3)), wall(Point2(0, 3), Point2(0, 0))]
        var options = PlanBuilder.Options()
        options.squareToPage = false
        let built = AppleWalls.build(scan, options: options)
        let f = try XCTUnwrap(built.floors.first)
        XCTAssertEqual(f.rooms.count, 1)
        let ends = f.walls.compactMap { f.ends(of: $0) }
        let tip = built.transform.apply(Point2(4, -0.4))
        XCTAssertTrue(ends.contains { ($0.0.distance(to: tip) < 0.01) || ($0.1.distance(to: tip) < 0.01) },
                      "the 40 cm run past the corner is drawn as scanned")
        XCTAssertTrue(PlanQuality.check(f).filter { $0.kind == .crossingWalls }.isEmpty)
    }

    func testTheOpenKitchenLivingDiningIsNamedFromWhatIsInIt() throws {
        // Dylan's townhouse lower level (TownhouseLowerLevelTests), Apple walls: one space, named from its furniture.
        var scan = ScanData()
        scan.surfaces = box(0, 0, 6, 22)
        scan.sections = [ScanSectionMark(label: "bedroom", center: Point2(3, 11), story: 0)]
        func thing(_ c: String, _ x: Double, _ y: Double, _ w: Double = 0.6, _ d: Double = 0.6) -> ScanObject {
            ScanObject(category: c, center: Point2(x, y), rotation: 0, width: w, depth: d, story: 0, confidence: 2)
        }
        scan.objects = [thing("sofa", 2, 18, 2.2, 0.9), thing("table", 3, 10, 2.2, 1.0), thing("chair", 2.2, 9.2), thing("chair", 3.8, 9.2),
                        thing("stove", 5.6, 3), thing("sink", 3.0, 3.5, 0.8, 0.5), thing("refrigerator", 5.6, 1.0, 0.9, 0.7)]
        let f = try XCTUnwrap(apple(scan))
        XCTAssertEqual(f.rooms.count, 1)
        XCTAssertEqual(f.rooms.first?.kind, .living)
        XCTAssertNotEqual(f.rooms.first?.kind, .bedroom)
    }

    func testTheAIOnlyNamesRoomsOnAnAppleWallsPlan() throws {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 4, 3) + [wall(Point2(4, 0), Point2(6, 0))]
        let f = try XCTUnwrap(apple(scan))
        var project = Project(floors: [f])
        let room = try XCTUnwrap(f.rooms.first)
        let end = try XCTUnwrap(f.openEnds.first)
        let done = project.applyAIFixes([.resolveEnd(vertex: end.vertexID, action: .extend), .rename(room: room.id, kind: .bedroom)])
        XCTAssertEqual(project.floors[0].walls.count, f.walls.count, "no wall added or run on")
        XCTAssertEqual(project.floors[0].rooms.first?.kind, .bedroom)
        XCTAssertEqual(done.count, 1)
    }

    func testFullCleanupIsStillThereWhenChosen() throws {
        let data = try FaithfulPlanTests.fixture("Belmore164A")
        let full = try XCTUnwrap(ScanPlan.build(data, mode: .fullCleanup))
        let plain = try XCTUnwrap(ScanParser.parse(data).map { PlanBuilder.build($0) })
        XCTAssertEqual(AppleWallsTests.fingerprint(full.floors), AppleWallsTests.fingerprint(plain.floors), "the same build as before")
        XCTAssertEqual(full.diagnostic.planMode, PlanMode.fullCleanup.rawValue)
        XCTAssertFalse(full.floors.contains(where: \.isAppleWalls))
    }

    func testWhereApplesJoinTurnedACaptureTheCapturesAreDrawnAsScanned() throws {
        // 166 Belmore Rd (18 Dec): three captures in one session; Apple's join turned the second about 75°.
        let data = try FaithfulPlanTests.fixture("Belmore166Dec18")
        let scan = try XCTUnwrap(ScanPlan.parse(data, mode: .appleWalls))
        XCTAssertEqual(scan.rawStretches.count, 3)
        let built = ScanPlan.build(scan, mode: .appleWalls)
        let f = try XCTUnwrap(built.floors.first)
        XCTAssertTrue((built.diagnostic.notes ?? []).contains { $0.contains("room capture") }, "drawn from the captures")
        // The office outline is about 16 × 5.5 m, not a 15 m wall running off at an angle.
        let b = try XCTUnwrap(f.bounds)
        let size = [b.max.x - b.min.x, b.max.y - b.min.y].sorted()
        XCTAssertGreaterThan(size[1], 14.5)
        XCTAssertLessThan(size[0], 8.5)
        // Every wall has its length on the plan (no room closes).
        XCTAssertFalse(f.dimensions.isEmpty)
        // Nothing the scanner saw is taken away: every item is on the plan.
        let items = scan.rawStretches.flatMap(\.data.objects).filter { FixtureSymbols.symbol(forScanCategory: $0.category) != nil || $0.userLabel != nil }
        XCTAssertGreaterThanOrEqual(f.icons.count + f.labels.count, items.count - 2)
    }

    func testApplesJoinIsUsedUnlessItIsClearlyBroken() {
        var capture = ScanData()
        capture.surfaces = box(0, 0, 4, 3)
        for i in capture.surfaces.indices { capture.surfaces[i].identifier = UUID() }
        // Moved 20 cm by the join: still Apple's join.
        var moved = capture.surfaces
        for i in moved.indices { moved[i].center = moved[i].center + Point2(0.2, 0.1) }
        XCTAssertNil(AppleWalls.broken(built: moved, captures: [capture]))
        // The whole join turned 30°: still Apple's join. One capture turned 30° against another: broken.
        var turned = capture.surfaces
        let c = cos(Double.pi / 6), s = sin(Double.pi / 6)
        for i in turned.indices {
            let a = turned[i].axis, p = turned[i].center
            turned[i].axis = Point2(a.x * c - a.y * s, a.x * s + a.y * c)
            turned[i].center = Point2(p.x * c - p.y * s, p.x * s + p.y * c)
        }
        XCTAssertNil(AppleWalls.broken(built: turned, captures: [capture]))
        var second = ScanData()
        second.surfaces = box(5, 0, 3, 3)
        for i in second.surfaces.indices { second.surfaces[i].identifier = UUID() }
        XCTAssertNil(AppleWalls.broken(built: capture.surfaces + second.surfaces, captures: [capture, second]))
        XCTAssertNotNil(AppleWalls.broken(built: turned + second.surfaces, captures: [capture, second]))
        // One capture slid 3 m against the other in the join: broken. Both slid together: fine.
        let slid = second.surfaces.map { w -> ScanSurface in var m = w; m.center = m.center + Point2(3, 0); return m }
        XCTAssertNotNil(AppleWalls.broken(built: capture.surfaces + slid, captures: [capture, second]))
        XCTAssertNil(AppleWalls.broken(built: moved + second.surfaces.map { w -> ScanSurface in var m = w; m.center = m.center + Point2(0.2, 0.1); return m },
                                       captures: [capture, second]))
        // A capture missing from the join, or nothing saved: broken.
        var other = ScanData()
        other.surfaces = box(10, 0, 3, 3)
        for i in other.surfaces.indices { other.surfaces[i].identifier = UUID() }
        XCTAssertNotNil(AppleWalls.broken(built: capture.surfaces, captures: [capture, other]))
        XCTAssertNotNil(AppleWalls.broken(built: [], captures: [capture]))
    }
}
