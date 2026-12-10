import XCTest
@testable import FloorPlanCore

/// 8 Asimus Cct (single storey): RoomPlan read the pantry's shelves as STAIRS. Shelves are drawn as shelves only
/// when the walk never changed floor, the box has a shelf's footprint and it stands in or across the doorway of a
/// small room. Real stairs (Belmore, 8 Short St, the townhouse) are never touched.
final class StairShelvesTests: XCTestCase {
    private func wall(_ a: Point2, _ b: Point2) -> ScanSurface {
        var s = ScanSurface(kind: .wall, center: (a + b) / 2, axis: (b - a).normalized, width: a.distance(to: b),
                            height: 2.7, centerY: 1.35, story: 0)
        s.confidence = 2
        return s
    }

    private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> [ScanSurface] {
        let p = [Point2(x, y), Point2(x + w, y), Point2(x + w, y + h), Point2(x, y + h)]
        return (0..<4).map { wall(p[$0], p[($0 + 1) % 4]) }
    }

    private func stairs(_ x: Double, _ y: Double, _ w: Double, _ d: Double) -> ScanObject {
        ScanObject(category: "stairs", center: Point2(x, y), rotation: 0, width: w, depth: d, story: 0,
                   centerY: 1.0, confidence: 1, height: 2.0)
    }

    /// A 5 × 4 m kitchen-living room with a 1.5 × 1.5 m pantry off it, through a door.
    private func house(_ objects: [ScanObject], events: [String]?) -> ScanData {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 5, 4) + [wall(Point2(5, 0), Point2(6.5, 0)), wall(Point2(6.5, 0), Point2(6.5, 1.5)),
                                           wall(Point2(6.5, 1.5), Point2(5, 1.5))]
        scan.surfaces.append(ScanSurface(kind: .door, center: Point2(5, 0.75), axis: Point2(0, 1), width: 0.75,
                                         height: 2.04, centerY: 1.02, story: 0))
        scan.objects = objects
        scan.capture.levelEvents = events
        return scan
    }

    private func pipeline(_ scan: ScanData) -> Floor? {
        var options = PlanBuilder.Options()
        options.squareToPage = false
        let built = PlanBuilder.build(scan, options: options)
        let out = PlanPipeline.finish(built, commercial: false)
        var project = Project(floors: out.floors)
        var notes: [String] = []
        PlanPipeline.finishProject(&project, anchors: out.anchors, log: &notes)
        return project.floors.first
    }

    private let oneFloor = ["202s stairs from Ground floor", "206s on Ground floor"]

    func testPantryShelvesReadAsStairsAreShelves() {
        guard let f = pipeline(house([stairs(5.75, 0.3, 1.2, 0.45)], events: oneFloor)) else { return XCTFail("a floor") }
        XCTAssertFalse(f.icons.contains { $0.symbol.hasPrefix("stairs") }, "no stairs in a single-storey walk's pantry")
        XCTAssertTrue(f.icons.contains { $0.symbol == "pantry.builtin" })
        XCTAssertEqual(f.room(containing: Point2(5.75, 1.0))?.name, "Pantry")
    }

    func testShelvesAcrossThePantryDoorway() {
        // The box stands just outside the pantry, across its door.
        guard let f = pipeline(house([stairs(4.7, 0.75, 0.4, 1.2)], events: oneFloor)) else { return XCTFail("a floor") }
        XCTAssertFalse(f.icons.contains { $0.symbol.hasPrefix("stairs") })
        XCTAssertEqual(f.room(containing: Point2(5.75, 0.75))?.name, "Pantry")
    }

    func testRealStairsStayStairs() {
        // The walk went upstairs: stairs, whatever their size.
        let climbed = ["100s stairs from Ground floor", "112s new level First floor at 2.8 m"]
        guard let a = pipeline(house([stairs(5.75, 0.3, 1.2, 0.45)], events: climbed)) else { return XCTFail("a floor") }
        XCTAssertTrue(a.icons.contains { $0.symbol.hasPrefix("stairs") })
        // No floor-tracker record (a scan made before it): never shelves.
        guard let b = pipeline(house([stairs(5.75, 0.3, 1.2, 0.45)], events: nil)) else { return XCTFail("a floor") }
        XCTAssertTrue(b.icons.contains { $0.symbol.hasPrefix("stairs") })
        // A whole flight's footprint in the big room: stairs.
        guard let c = pipeline(house([stairs(1.0, 2.0, 1.0, 3.0)], events: oneFloor)) else { return XCTFail("a floor") }
        XCTAssertTrue(c.icons.contains { $0.symbol.hasPrefix("stairs") })
        // A short box in the middle of the big room, nowhere near the pantry: stairs.
        guard let d = pipeline(house([stairs(2.0, 2.0, 1.0, 1.2)], events: oneFloor)) else { return XCTFail("a floor") }
        XCTAssertTrue(d.icons.contains { $0.symbol.hasPrefix("stairs") })
    }

    func testOnlyAGenuineChangeOfFloorCounts() {
        XCTAssertFalse(StairShelves.changedLevel([]))
        XCTAssertFalse(StairShelves.changedLevel(oneFloor), "back on the same floor in 4 s")
        XCTAssertTrue(StairShelves.changedLevel(["10s stairs from Ground floor"]), "never came back")
        XCTAssertTrue(StairShelves.changedLevel(["10s stairs from Ground floor", "40s on Ground floor"]), "away 30 s")
        XCTAssertTrue(StairShelves.changedLevel(["10s stairs from Ground floor", "20s new level First floor at 2.9 m"]))
        XCTAssertTrue(StairShelves.changedLevel(["10s stairs from Ground floor", "18s on First floor"]))
    }

    // MARK: Live labels

    private func thing(_ w: Double, _ d: Double) -> LiveThing {
        LiveThing(id: UUID(), kind: .object, category: "stairs", x: 0, y: 1, z: 0, width: w, height: 2, depth: d, confidence: 1)
    }

    func testTheLiveChipSaysShelvesInAPantry() {
        let pantry = LiveRoomFacts(area: 2.2, perimeter: 6, categories: ["stairs"])
        XCTAssertEqual(LiveLabels.chipText(thing(1.2, 0.45), room: pantry, corrected: nil, climbed: false), "Shelves")
        XCTAssertNotEqual(LiveLabels.chipText(thing(1.2, 0.45), room: pantry, corrected: nil, climbed: true), "Shelves")
        XCTAssertNotEqual(LiveLabels.chipText(thing(1.0, 3.0), room: pantry, corrected: nil, climbed: false), "Shelves")
        let hall = LiveRoomFacts(area: 14, perimeter: 16, categories: ["stairs"])
        XCTAssertNotEqual(LiveLabels.chipText(thing(1.2, 0.45), room: hall, corrected: nil, climbed: false), "Shelves")
    }

    func testOneStairsOrShelvesQuestionOnlyWhenUnsure() {
        let pantry = LiveRoomFacts(area: 2.2, perimeter: 6, categories: ["stairs"])
        let between = LiveRoomFacts(area: 5.5, perimeter: 9.5, categories: ["stairs"])
        let hall = LiveRoomFacts(area: 14, perimeter: 16, categories: ["stairs"])
        XCTAssertNil(LiveAmbiguity.question(for: thing(1.2, 0.45), room: pantry, eye: nil, climbed: false), "plainly shelves")
        XCTAssertNil(LiveAmbiguity.question(for: thing(1.2, 0.45), room: hall, eye: nil, climbed: false), "plainly stairs")
        XCTAssertNil(LiveAmbiguity.question(for: thing(1.0, 3.0), room: between, eye: nil, climbed: false), "a whole flight")
        XCTAssertNil(LiveAmbiguity.question(for: thing(1.2, 0.45), room: between, eye: nil, climbed: true), "the phone went up")
        guard let q = LiveAmbiguity.question(for: thing(1.2, 0.45), room: between, eye: nil, climbed: false) else { return XCTFail("asked") }
        XCTAssertEqual(q.text, "Stairs or shelves?")
        XCTAssertEqual(q.choices, ["Stairs", "Shelves"])
        XCTAssertEqual(LiveLabels.symbol(forLabel: "Shelves"), "pantry.builtin")
        // It counts against the usual limits: one a room, 20 s apart.
        var planner = LiveQuestionPlanner()
        let room = UUID()
        XCTAssertNotNil(planner.next([q], now: 0, room: room))
        let other = LiveAmbiguity.question(for: thing(1.1, 0.5), room: between, eye: nil, climbed: false)
        XCTAssertNil(planner.next([other].compactMap { $0 }, now: 30, room: room), "one question a room")
        XCTAssertNil(planner.next([other].compactMap { $0 }, now: 10, room: UUID()), "20 s apart")
    }
}
