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

    // MARK: Shallow, tall shelves in any room (1178 Forest Rd: six "stairs" on the ground floor)

    private func tall(_ x: Double, _ y: Double, _ w: Double, _ d: Double, height: Double) -> ScanObject {
        ScanObject(category: "stairs", center: Point2(x, y), rotation: 0, width: w, depth: d, story: 0,
                   centerY: height / 2, confidence: 1, height: height)
    }

    /// A 5 × 4 m kitchen with a 2.8 × 2.5 m (7 m²) butler's pantry off it, through a door.
    private func butlersPantry(_ objects: [ScanObject], events: [String]?) -> ScanData {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 5, 4) + [wall(Point2(5, 0), Point2(7.8, 0)), wall(Point2(7.8, 0), Point2(7.8, 2.5)),
                                           wall(Point2(7.8, 2.5), Point2(5, 2.5))]
        scan.surfaces.append(ScanSurface(kind: .door, center: Point2(5, 1.25), axis: Point2(0, 1), width: 0.8,
                                         height: 2.04, centerY: 1.02, story: 0))
        scan.objects = objects
        scan.capture.levelEvents = events
        return scan
    }

    private func anyStairs(_ f: Floor) -> Bool { f.icons.contains { $0.symbol.hasPrefix("stairs") } }

    func testTallShallowShelvesInAButlersPantryAreShelves() {
        guard let f = pipeline(butlersPantry([tall(6.4, 0.3, 2.0, 0.45, height: 2.1)], events: oneFloor)) else { return XCTFail("a floor") }
        XCTAssertFalse(anyStairs(f), "no stairs in a 7 m² butler's pantry")
        XCTAssertTrue(f.icons.contains { $0.symbol == "pantry.builtin" }, f.icons.map(\.symbol).joined(separator: " "))
    }

    func testTallShallowShelvesInABigGarageAreShelves() {
        var scan = house([tall(2.5, 0.3, 2.4, 0.5, height: 1.8)], events: oneFloor)
        scan.sections.append(ScanSectionMark(label: "unidentified", center: Point2(2.5, 2), story: 0, userName: "Garage"))
        guard let f = pipeline(scan) else { return XCTFail("a floor") }
        XCTAssertFalse(anyStairs(f), "no stairs along a 20 m² garage's wall")
        XCTAssertTrue(f.icons.contains { FixtureSymbols.builtIns.contains($0.symbol) }, f.icons.map(\.symbol).joined(separator: " "))
    }

    func testLowShallowStepsStayStairs() {
        // Two steps between split levels: 0.5 m deep but only 0.4 m high.
        guard let f = pipeline(house([tall(2.0, 2.0, 1.2, 0.5, height: 0.4)], events: oneFloor)) else { return XCTFail("a floor") }
        XCTAssertTrue(f.icons.contains { $0.symbol.hasPrefix("stairs") || $0.symbol == "steps.level" })
        XCTAssertFalse(f.icons.contains { FixtureSymbols.builtIns.contains($0.symbol) })
    }

    func testARealFlightStaysStairs() {
        guard let f = pipeline(house([tall(1.0, 2.0, 0.9, 3.0, height: 2.7)], events: oneFloor)) else { return XCTFail("a floor") }
        XCTAssertTrue(anyStairs(f))
    }

    func testTallShallowWhereThePhoneClimbedStaysStairs() {
        let climbed = ["100s stairs from Ground floor", "112s new level First floor at 2.8 m"]
        guard let f = pipeline(butlersPantry([tall(6.4, 0.3, 2.0, 0.45, height: 2.1)], events: climbed)) else { return XCTFail("a floor") }
        XCTAssertTrue(anyStairs(f))
        // No floor-tracker record: never shelves.
        guard let g = pipeline(butlersPantry([tall(6.4, 0.3, 2.0, 0.45, height: 2.1)], events: nil)) else { return XCTFail("a floor") }
        XCTAssertTrue(anyStairs(g))
        // Height not known: today's rule (a 7 m² room is not small), so stairs.
        var unknown = tall(6.4, 0.3, 2.0, 0.45, height: 2.1)
        unknown.height = nil
        guard let h = pipeline(butlersPantry([unknown], events: oneFloor)) else { return XCTFail("a floor") }
        XCTAssertTrue(anyStairs(h))
    }

    func testTwoLevelsOnlyWhereTheWalkWentUpCounts() {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 8, 6)
        var upper = box(0, 0, 8, 6)
        for i in upper.indices { upper[i].story = 1 }
        scan.surfaces += upper
        scan.capture.levelEvents = ["100s stairs from Ground floor", "112s new level First floor at 2.8 m"]
        let shelves = tall(1.0, 0.3, 2.0, 0.4, height: 2.0)
        let flight = tall(6.0, 3.0, 1.0, 3.0, height: 2.7)
        // The walk went up the flight, far from the shelves: shelves.
        scan.objects = [shelves, flight]
        scan.stairPaths = [ScanStairPath(points: [Point2(6, 4.5), Point2(6, 1.5)], lowerStory: 0)]
        var a = scan
        XCTAssertEqual(PlanBuilder.markTallShelves(&a), 1)
        XCTAssertEqual(a.objects[0].category, StairShelves.shelvesCategory)
        XCTAssertEqual(a.objects[1].category, "stairs")
        // The walk went up right beside the box: stairs.
        var b = scan
        b.stairPaths = [ScanStairPath(points: [Point2(1.5, 1.5), Point2(1.5, 4.5)], lowerStory: 0)]
        XCTAssertEqual(PlanBuilder.markTallShelves(&b), 0)
        // No walk traced and no other flight in a two-level home: the box is kept as the stairs.
        var c = scan
        c.objects = [shelves]
        c.stairPaths = []
        XCTAssertEqual(PlanBuilder.markTallShelves(&c), 0)
    }

    // MARK: Live labels

    private func thing(_ w: Double, _ d: Double, height: Double = 2) -> LiveThing {
        LiveThing(id: UUID(), kind: .object, category: "stairs", x: 0, y: 1, z: 0, width: w, height: height, depth: d, confidence: 1)
    }

    func testTheLiveChipSaysShelvesForTallShallowBoxesAnywhere() {
        let butlers = LiveRoomFacts(area: 7, perimeter: 10.6, categories: ["stairs"])
        let garage = LiveRoomFacts(area: 20, perimeter: 18, categories: ["stairs"])
        XCTAssertEqual(LiveLabels.chipText(thing(2.0, 0.45), room: butlers, corrected: nil, climbed: false), "Shelves")
        XCTAssertEqual(LiveLabels.chipText(thing(2.4, 0.5, height: 1.8), room: garage, corrected: nil, climbed: false), "Shelves")
        XCTAssertNotEqual(LiveLabels.chipText(thing(2.0, 0.45), room: butlers, corrected: nil, climbed: true), "Shelves")
        XCTAssertNotEqual(LiveLabels.chipText(thing(1.2, 0.5, height: 0.4), room: garage, corrected: nil, climbed: false), "Shelves")
        XCTAssertNotEqual(LiveLabels.chipText(thing(0.9, 3.0, height: 2.7), room: garage, corrected: nil, climbed: false), "Shelves")
    }

    func testTheLiveChipSaysShelvesInAPantry() {
        let pantry = LiveRoomFacts(area: 2.2, perimeter: 6, categories: ["stairs"])
        XCTAssertEqual(LiveLabels.chipText(thing(1.2, 0.45), room: pantry, corrected: nil, climbed: false), "Shelves")
        XCTAssertNotEqual(LiveLabels.chipText(thing(1.2, 0.45), room: pantry, corrected: nil, climbed: true), "Shelves")
        XCTAssertNotEqual(LiveLabels.chipText(thing(1.0, 3.0), room: pantry, corrected: nil, climbed: false), "Shelves")
        let hall = LiveRoomFacts(area: 14, perimeter: 16, categories: ["stairs"])
        // In a big room only a shallow box that is also tall is shelves; a low one is steps.
        XCTAssertNotEqual(LiveLabels.chipText(thing(1.2, 0.45, height: 0.5), room: hall, corrected: nil, climbed: false), "Shelves")
    }

    func testStairsRoomPlanIsUnsureOfAreAskedWithShelvesOffered() {
        let pantry = LiveRoomFacts(area: 2.2, perimeter: 6, categories: ["stairs"])
        // RoomPlan only medium sure: asked once, with the chip's guess (Shelves, in a pantry) first.
        guard let q = LiveAutoAsk.question(for: thing(1.2, 0.45), room: pantry, eye: nil,
                                           guess: LiveLabels.chipText(thing(1.2, 0.45), room: pantry, corrected: nil, climbed: false))
        else { return XCTFail("asked") }
        XCTAssertEqual(q.choices.first, "Shelves")
        XCTAssertTrue(q.choices.contains("Stairs"))
        XCTAssertEqual(LiveLabels.symbol(forLabel: "Shelves"), "pantry.builtin")
        // RoomPlan sure of them: never asked.
        var sure = thing(1.2, 0.45)
        sure.confidence = 2
        XCTAssertNil(LiveAutoAsk.question(for: sure, room: pantry, eye: nil))
        // It counts against the usual limits: 15 s apart.
        var planner = LiveQuestionPlanner()
        XCTAssertNotNil(planner.next([q], now: 0))
        let other = LiveAutoAsk.question(for: thing(1.1, 0.5), room: pantry, eye: nil)
        XCTAssertNil(planner.next([other].compactMap { $0 }, now: 10), "15 s apart")
        XCTAssertNotNil(planner.next([other].compactMap { $0 }, now: 15))
    }
}
