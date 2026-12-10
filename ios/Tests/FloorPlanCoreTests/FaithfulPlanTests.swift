import XCTest
@testable import FloorPlanCore

/// The plan must match what the scanner saw. 166 Belmore Rd (a two-storey office, 10 Dec phone test): the raw
/// RoomPlan scan showed a meeting room and a powder room with a wall between them, a corridor and stairs on both
/// levels; the clean-up passes merged the two rooms, dropped the corridor, turned the stairs into cupboards and
/// named the whole first floor KITCHENETTE. These tests run the real scan through the app's pipeline.
final class FaithfulPlanTests: XCTestCase {
    static func fixture(_ name: String) throws -> Data {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name).json")
        return try Data(contentsOf: url)
    }

    static func describe(_ f: Floor, walls: Bool = false) -> String {
        var out = "\(f.name) (level \(f.level)): \(f.rooms.count) rooms, real \(PlanGate.realRoomCount(f)), \(f.walls.count) walls, \(f.openings.count) openings\n"
        for r in f.rooms {
            let poly = f.polygon(of: r)
            let p = poly.isEmpty ? Point2(0, 0) : (Floor.insidePoint(poly) ?? Geometry.centroid(poly))
            let size = f.size(of: r).map { String(format: "%.1fx%.1f", $0.length, $0.width) } ?? "?"
            out += String(format: "  room %@ [%@/%@%@] %.1f m² %@ at (%.1f, %.1f)%@%@\n", r.name.isEmpty ? "-" : r.name, r.kind.rawValue,
                          r.commercial?.rawValue ?? "", r.isSection ? " section" : "", f.area(of: r), size, p.x, p.y,
                          r.isApproximate ? " approx" : "", r.isVoid ? " void" : "")
        }
        if walls {
            for w in f.walls {
                guard case let (a, b)? = f.ends(of: w) else { continue }
                out += String(format: "  wall (%.2f, %.2f)-(%.2f, %.2f) c%d%@%@%@\n", a.x, a.y, b.x, b.y, w.scanConfidence ?? -1,
                              w.isAssumed ? " assumed" : "", w.isDivider ? " divider" : "", w.isGlass ? " glass" : "")
            }
            for o in f.openings {
                guard let at = FaithfulGuard.position(of: o, in: f) else { continue }
                out += String(format: "  opening %@ %.2f at (%.2f, %.2f)\n", o.kind.rawValue, o.width, at.x, at.y)
            }
        }
        out += "  icons: " + f.icons.map { String(format: "%@(%.1f,%.1f %.1fx%.1f)", $0.symbol, $0.position.x, $0.position.y, $0.width, $0.depth) }
            .joined(separator: " ") + "\n"
        for l in f.labels { out += "  label \(l.text)\n" }
        return out
    }

    /// The whole automatic pipeline, as a new office scan gets it.
    static func pipeline(_ name: String, commercial: Bool) throws -> (raw: [Floor], project: Project, notes: [String]) {
        guard let scan = ScanParser.parse(try fixture(name)) else { throw NSError(domain: "fixture", code: 1) }
        let built = PlanBuilder.build(scan)
        let raw = PlanPipeline.closed(built)
        let out = PlanPipeline.finish(built, commercial: commercial)
        var project = Project(floors: out.floors)
        if commercial { project.setProperty(.commercial) }
        var notes = (built.diagnostic.notes ?? []) + out.notes
        PlanPipeline.finishProject(&project, anchors: out.anchors, log: &notes)
        return (raw, project, notes)
    }

    /// Lines the CI log keeps ("PLAN|" is let through its filter), to read what the pipeline made of a real scan.
    static func emit(_ text: String) {
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) { print("PLAN| " + line) }
    }

    func testPrintBelmore() throws {
        let run = try Self.pipeline("Belmore", commercial: true)
        Self.emit("BELMORE RAW\n" + run.raw.map { Self.describe($0, walls: true) }.joined())
        Self.emit("BELMORE FINAL\n" + run.project.floors.map { Self.describe($0, walls: true) }.joined())
        Self.emit("BELMORE NOTES\n" + run.notes.joined(separator: "\n"))
    }

    func testPrintShortSt() throws {
        let run = try Self.pipeline("ShortStFirstFloor", commercial: false)
        Self.emit("SHORTST RAW\n" + run.raw.map { Self.describe($0, walls: true) }.joined())
        Self.emit("SHORTST FINAL\n" + run.project.floors.map { Self.describe($0) }.joined())
        Self.emit("SHORTST NOTES\n" + run.notes.joined(separator: "\n"))
    }

    /// The smallest room or zone holding `p`.
    static func place(_ f: Floor, _ p: Point2) -> Room? {
        f.rooms.filter { !$0.isVoid && Geometry.contains(f.polygon(of: $0), p) }.min { f.area(of: $0) < f.area(of: $1) }
    }

    func testBelmoreMatchesWhatTheScannerSaw() throws {
        let run = try Self.pipeline("Belmore", commercial: true)
        let floors = run.project.floors
        guard let ground = floors.first(where: { $0.level == 0 }), let first = floors.first(where: { $0.level == 1 }) else {
            return XCTFail("both levels")
        }
        // Stairs on both floors, never turned into cupboards.
        XCTAssertTrue(ground.icons.contains { $0.symbol.hasPrefix("stairs") }, "stairs on the ground floor")
        XCTAssertTrue(first.icons.contains { $0.symbol.hasPrefix("stairs") }, "stairs on the first floor")
        XCTAssertFalse(run.notes.contains { $0.contains("stair that was too small") })
        // The meeting room (the big table) and the powder room (the toilet) are not one room.
        guard let table = ground.icons.filter({ $0.symbol.hasPrefix("table") }).max(by: { $0.width * $0.depth < $1.width * $1.depth }),
              let toilet = ground.icons.first(where: { $0.symbol == "toilet.fill" }) else { return XCTFail("table and toilet") }
        let meeting = Self.place(ground, table.position), powder = Self.place(ground, toilet.position)
        XCTAssertNotNil(meeting)
        XCTAssertNotNil(powder)
        XCTAssertNotEqual(meeting?.id, powder?.id, "meeting room and powder room stay separate")
        XCTAssertTrue(meeting?.commercial == .meetingRoom || meeting?.commercial == .boardroom, "\(meeting?.name ?? "-")")
        XCTAssertTrue(powder?.kind == .wc || powder?.commercial == .powderRoom, "\(powder?.name ?? "-")")
        // The corridor is kept and named.
        XCTAssertTrue(floors.contains { f in f.rooms.contains { $0.commercial == .corridor } }, "a corridor")
        // The first floor is an office, with a kitchenette corner: never all "Kitchenette".
        XCTAssertFalse(first.rooms.contains { $0.commercial == .kitchenette && first.area(of: $0) > 20 })
        let biggest = first.rooms.filter { !$0.isSection }.max { first.area(of: $0) < first.area(of: $1) }
        XCTAssertEqual(biggest?.commercial, .openPlan)
        // As many rooms as the scan's walls make, level by level.
        for f in floors {
            guard let raw = run.raw.first(where: { $0.level == f.level }) else { continue }
            XCTAssertEqual(FaithfulGuard.spaceCount(f), FaithfulGuard.spaceCount(raw), f.name)
        }
    }

    func testShortStMatchesTheScanAndIsNotTurned() throws {
        let run = try Self.pipeline("ShortStFirstFloor", commercial: false)
        let floors = run.project.floors
        XCTAssertEqual(Set(floors.map(\.level)), [0, 1])
        for f in floors {
            XCTAssertTrue(f.icons.contains { $0.symbol.hasPrefix("stairs") }, "stairs on \(f.name)")
            guard let raw = run.raw.first(where: { $0.level == f.level }) else { continue }
            XCTAssertEqual(FaithfulGuard.spaceCount(f), FaithfulGuard.spaceCount(raw), f.name)
        }
        // The old 31° turn of the first floor (fixed by RawStretches.rejoin) stays fixed.
        guard let first = floors.first(where: { $0.level == 1 }), let main = PlanQuality.mainDirection(first) else { return XCTFail("first floor") }
        let worst = first.walls.filter { !$0.isDivider }.compactMap { first.repairTurn($0, main: main) }.map(abs).max() ?? 0
        XCTAssertLessThan(worst, 5)
        if let ground = floors.first(where: { $0.level == 0 }), let g = PlanQuality.mainDirection(ground) {
            let d = abs(PlanQuality.turn(main, from: g))
            XCTAssertLessThan(d, 5, "both floors square with each other")
        }
    }

    // MARK: The guard on made-up plans

    private func walls(_ f: inout Floor, _ pts: [Point2], closed: Bool = true) {
        let n = closed ? pts.count : pts.count - 1
        for i in 0..<n { _ = f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.05) }
    }

    private func rect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [Point2] {
        [Point2(x0, y0), Point2(x1, y0), Point2(x1, y1), Point2(x0, y1)]
    }

    func testAStepThatTakesAwayAScannedWallIsPutBack() {
        var f = Floor(name: "Ground Floor")
        walls(&f, rect(0, 0, 8, 4))
        _ = f.addWall(from: Point2(5, 0), to: Point2(5, 4), snap: 0.05)
        f.adoptNewRooms()
        XCTAssertEqual(f.rooms.count, 2)
        let anchor = FaithfulAnchor(f)
        var log: [String] = []
        let before = f
        f.faithfulStep("a merge", anchor: anchor, log: &log) { g in
            if let w = g.walls.first(where: { w in
                guard case let (a, b)? = g.ends(of: w) else { return false }
                return abs(a.x - 5) < 0.01 && abs(b.x - 5) < 0.01
            }) { g.deleteWall(w.id) }
            g.adoptNewRooms()
            return ["Merged"]
        }
        XCTAssertEqual(f, before, "the step is put back")
        XCTAssertEqual(log.count, 1)
        XCTAssertTrue(log[0].contains("Kept as scanned"), log[0])
    }

    func testSquaringANearlySquareWallIsKept() {
        var f = Floor(name: "Ground Floor")
        walls(&f, [Point2(0, 0), Point2(6, 0), Point2(6 + 4 * tan(6 * Double.pi / 180), 4), Point2(0, 4)])
        f.adoptNewRooms()
        let anchor = FaithfulAnchor(f)
        var log: [String] = []
        let lines = f.faithfulStep("squaring", anchor: anchor, log: &log) { g in
            let n = g.squareToMainDirections(within: 15)
            return n > 0 ? ["Squared"] : []
        }
        XCTAssertEqual(lines, ["Squared"])
        XCTAssertTrue(log.isEmpty)
    }

    func testStairsAndDoorsCannotBeTakenAway() {
        var f = Floor(name: "Ground Floor")
        walls(&f, rect(0, 0, 6, 4))
        f.adoptNewRooms()
        _ = f.addOpening(.door, near: Point2(3, 0))
        f.icons.append(PlacedIcon(symbol: "stairs", position: Point2(1, 2), width: 0.6, depth: 1.2))
        let anchor = FaithfulAnchor(f)
        var log: [String] = []
        f.faithfulStep("cupboards", anchor: anchor, log: &log) { g in
            g.icons[0].symbol = "cabinet.fill"
            g.openings.removeAll()
            return ["Changed"]
        }
        XCTAssertEqual(f.icons.first?.symbol, "stairs")
        XCTAssertEqual(f.openings.count, 1)
        XCTAssertTrue(log.first?.contains("stairs") == true)
    }

    func testACorridorBetweenTwoWallsIsNotADoubledWall() {
        var f = Floor(name: "Ground Floor")
        // Two offices with a 1.2 m corridor between them.
        walls(&f, rect(0, 0, 10, 4))
        walls(&f, rect(0, 5.2, 10, 9.2))
        f.adoptNewRooms()
        let count = f.walls.count
        XCTAssertEqual(FaithfulGuard.spaceCount(f), 2)
        XCTAssertEqual(f.mergeDoubleWalls(), 0)
        XCTAssertEqual(f.walls.count, count)
        XCTAssertTrue(PlanQuality.duplicateWalls(f).isEmpty)
    }

    func testTheStairRuleKeepsSmallStairs() {
        var f = Floor(name: "Ground Floor")
        walls(&f, rect(0, 0, 6, 4))
        f.adoptNewRooms()
        f.icons.append(PlacedIcon(symbol: "stairs", position: Point2(1, 2), width: 0.6, depth: 1.2))
        f.applyBenchmarkRules()
        XCTAssertEqual(f.icons.filter { $0.symbol.hasPrefix("stairs") }.count, 1)
    }

    // MARK: Names by shape and contents

    func testAWholeOfficeFloorIsNeverNamedForItsKitchen() {
        var c = RoomContents()
        c.tables = 7; c.chairs = 18; c.cooktops = 2; c.sinks = 1; c.largestTable = 1.8
        XCTAssertEqual(CommercialNaming.kind(area: 95, contents: c, shape: (length: 13, width: 7.3), floorShare: 0.95), .openPlan)
        XCTAssertEqual(CommercialKind.openPlan.title, "Open Plan Office")
        // A kitchen corner in a small room is still a kitchenette.
        var tea = RoomContents()
        tea.cooktops = 1; tea.sinks = 1
        XCTAssertEqual(CommercialNaming.kind(area: 8, contents: tea, shape: (length: 3.2, width: 2.5), floorShare: 0.1), .kitchenette)
        // A glass meeting room: a 3 m table and two chairs.
        var meet = RoomContents()
        meet.tables = 1; meet.chairs = 2; meet.largestTable = 3.0
        XCTAssertEqual(CommercialNaming.kind(area: 11, contents: meet, shape: (length: 3.5, width: 3.1), floorShare: 0.1), .meetingRoom)
    }

    func testANarrowSpaceIsACorridorAndASmallWetRoomAPowderRoom() {
        var chair = RoomContents()
        chair.chairs = 1
        XCTAssertEqual(CommercialNaming.kind(area: 7, contents: chair, shape: (length: 6, width: 1.2), floorShare: 0.1), .corridor)
        var wc = RoomContents()
        wc.toilets = 1; wc.sinks = 1
        XCTAssertEqual(CommercialNaming.kind(area: 3, contents: wc, shape: (length: 2, width: 1.5), floorShare: 0.05), .powderRoom)
        XCTAssertEqual(CommercialKind.powderRoom.title, "Powder Room")
        XCTAssertEqual(CommercialKind.fireStairs.title, "Stairs")
        // An empty small room is never a powder room.
        XCTAssertNotEqual(CommercialNaming.kind(area: 3, contents: RoomContents(), shape: (length: 2, width: 1.5), floorShare: 0.05), .powderRoom)
    }

    func testTheKitchenCornerOfAnOpenPlanOfficeIsAZoneLabel() {
        var f = Floor(name: "First Floor", level: 1)
        walls(&f, rect(0, 0, 12, 8))
        f.adoptNewRooms()
        for k in 0..<6 { f.icons.append(PlacedIcon(symbol: "table.furniture.fill", position: Point2(2 + Double(k), 4), width: 1.2, depth: 0.8)) }
        for k in 0..<10 { f.icons.append(PlacedIcon(symbol: "chair.fill", position: Point2(1 + Double(k), 5), width: 0.5, depth: 0.5)) }
        f.icons.append(PlacedIcon(symbol: "stove.fill", position: Point2(11, 0.5), width: 0.6, depth: 0.6))
        f.icons.append(PlacedIcon(symbol: "refrigerator.fill", position: Point2(10, 0.5), width: 0.7, depth: 0.7))
        f.nameCommercialRooms()
        XCTAssertEqual(f.rooms.first?.commercial, .openPlan)
        XCTAssertEqual(f.rooms.first?.name, "Open Plan Office")
        XCTAssertEqual(f.labels.filter { $0.text == "Kitchenette" }.count, 1)
        f.nameCommercialRooms()
        XCTAssertEqual(f.labels.filter { $0.text == "Kitchenette" }.count, 1, "added once")
    }

    // MARK: Room by room, within Apple's limits

    func testACaptureWhoseWallsPassNineMetresIsCut() {
        var w = StretchWatch()
        let room = (min: Point2(0, 0), max: Point2(9.2, 4))
        XCTAssertEqual(w.check(camera: Point2(2, 2), doors: [], room: room, seconds: 40), .big)
        var v = StretchWatch()
        XCTAssertEqual(v.check(camera: Point2(2, 2), doors: [], room: (min: Point2(0, 0), max: Point2(6, 4)), seconds: 40), .keepGoing)
    }

    // MARK: The quality flag

    func testTheFlagNamesOneProblemAndFixesNothing() {
        var good = Floor(name: "Ground Floor")
        walls(&good, rect(0, 0, 4, 4))
        walls(&good, rect(4, 0, 8, 4))
        good.adoptNewRooms()
        for i in good.rooms.indices { good.rooms[i].kind = .bedroom }
        XCTAssertNil(PlanFlag.issue([good]))

        var crossed = good
        let a = Vertex(position: Point2(1, -1)), b = Vertex(position: Point2(3, 5))
        crossed.vertices += [a, b]
        crossed.walls.append(Wall(start: a.id, end: b.id))
        let before = crossed
        XCTAssertEqual(PlanFlag.issue([crossed])?.text, "Walls cross on the ground floor")
        XCTAssertEqual(crossed, before)

        var unnamed = Floor(name: "First Floor", level: 1)
        walls(&unnamed, rect(0, 0, 4, 4))
        walls(&unnamed, rect(4, 0, 8, 4))
        walls(&unnamed, rect(8, 0, 12, 4))
        unnamed.adoptNewRooms()
        for i in unnamed.rooms.indices { unnamed.rooms[i].kind = .other; unnamed.rooms[i].name = "" }
        XCTAssertEqual(PlanFlag.issue([unnamed])?.text, "3 rooms on the first floor have no name")
    }
}

