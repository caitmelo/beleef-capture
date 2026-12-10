import XCTest
@testable import FloorPlanCore

/// Dylan's two-storey townhouse, lower level (10 Dec phone test, made before the faithful guard): the open
/// kitchen, living and dining space came out "BED 1", the bathroom was cut in two by its shower glass (the
/// shower half became "HALL 2"), the butler's pantry was an unnamed ROOM, and one flight of stairs was drawn
/// as two. There is no scan file for this house, so these fixtures are built to mirror it.
final class TownhouseLowerLevelTests: XCTestCase {
    // MARK: Fixtures

    private func wall(_ a: Point2, _ b: Point2, confidence: Int = 2, glass: Bool = false, height: Double = 2.7) -> ScanSurface {
        var s = ScanSurface(kind: .wall, center: (a + b) / 2, axis: (b - a).normalized, width: a.distance(to: b),
                            height: height, centerY: height / 2, story: 0)
        s.confidence = confidence
        s.glass = glass
        return s
    }

    private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> [ScanSurface] {
        let p = [Point2(x, y), Point2(x + w, y), Point2(x + w, y + h), Point2(x, y + h)]
        return (0..<4).map { wall(p[$0], p[($0 + 1) % 4]) }
    }

    private func thing(_ category: String, _ x: Double, _ y: Double, _ w: Double = 0.6, _ d: Double = 0.6,
                       height: Double? = nil, centerY: Double? = nil, rotation: Double = 0) -> ScanObject {
        ScanObject(category: category, center: Point2(x, y), rotation: rotation, width: w, depth: d, story: 0,
                   centerY: centerY, confidence: 2, height: height)
    }

    private func build(_ scan: ScanData) -> PlanBuilder.Result {
        var options = PlanBuilder.Options()
        options.squareToPage = false
        return PlanBuilder.build(scan, options: options)
    }

    /// The whole automatic pipeline, as a new home scan gets it.
    private func pipeline(_ scan: ScanData) -> Floor? {
        let built = build(scan)
        let out = PlanPipeline.finish(built, commercial: false)
        var project = Project(floors: out.floors)
        var notes: [String] = []
        PlanPipeline.finishProject(&project, anchors: out.anchors, log: &notes)
        return project.floors.first
    }

    // MARK: Issue 3: the open kitchen, living and dining space is never a bedroom

    func testTheLongOpenLivingKitchenDiningIsNotABedroom() {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 6, 22)
        // RoomPlan called it a bedroom; there is no bed in it.
        scan.sections = [ScanSectionMark(label: "bedroom", center: Point2(3, 11), story: 0)]
        scan.objects = [
            thing("sofa", 2, 18, 2.2, 0.9), thing("chair", 4.5, 19), thing("chair", 4.5, 17),
            thing("table", 3, 10, 2.2, 1.0),
            thing("chair", 2.2, 9.2), thing("chair", 3.8, 9.2), thing("chair", 2.2, 10.8), thing("chair", 3.8, 10.8),
            thing("stove", 5.6, 3, 0.6, 0.6), thing("sink", 3.0, 3.5, 0.8, 0.5), thing("storage", 3.0, 3.5, 2.8, 1.0, height: 0.9),
            thing("refrigerator", 5.6, 1.0, 0.9, 0.7),
        ]
        let built = build(scan)
        guard let f = built.floors.first, let room = f.rooms.first else { return XCTFail("a room") }
        XCTAssertEqual(f.rooms.count, 1)
        XCTAssertNotEqual(room.kind, .bedroom)
        XCTAssertEqual(room.kind, .living)
        XCTAssertEqual(room.name, "Kitchen / Living / Dining")
        // Through the whole pipeline: still no bedroom anywhere in it.
        guard let done = pipeline(scan) else { return XCTFail("pipeline") }
        XCTAssertFalse(done.rooms.contains { $0.kind == .bedroom }, done.rooms.map(\.name).joined(separator: ", "))
        XCTAssertFalse(done.rooms.contains { $0.name.hasPrefix("Bed") })
    }

    func testObjectsBeatTheScannersRoomWord() {
        // A "bed" in a space with a kitchen or a dining setting is a misread sofa: not a bedroom.
        XCTAssertNotEqual(PlanBuilder.roomKind(section: nil, objects: ["bed", "stove", "sink"], area: 30), .bedroom)
        XCTAssertNotEqual(PlanBuilder.roomKind(section: "bedroom", objects: ["table", "chair", "chair", "sofa"], area: 40), .bedroom)
        // A bed on its own, or RoomPlan's bedroom with nothing against it: a bedroom.
        XCTAssertEqual(PlanBuilder.roomKind(section: nil, objects: ["bed", "storage"], area: 12), .bedroom)
        XCTAssertEqual(PlanBuilder.roomKind(section: "bedroom", objects: [], area: 11), .bedroom)
        // A toilet or bath always makes a wet room, whatever RoomPlan called the space.
        XCTAssertEqual(PlanBuilder.roomKind(section: "bedroom", objects: ["toilet", "sink"], area: 5), .bathroom)
        XCTAssertEqual(PlanBuilder.roomKind(section: "livingRoom", objects: ["bathtub"], area: 6), .bathroom)
        XCTAssertEqual(ScanRoomNames.openPlanName(objects: ["sofa", "table", "chair", "chair"], area: 40), "Living / Dining")
        XCTAssertNil(ScanRoomNames.openPlanName(objects: ["sofa", "table", "chair", "chair"], area: 14), "a small room is not open plan")
    }

    func testANarrowWetRoomIsNeverAHall() {
        // 1.3 × 3.6 m with a basin: the narrow-space rule never makes it a hall.
        var scan = ScanData()
        scan.surfaces = box(0, 0, 1.3, 3.6)
        scan.objects = [thing("sink", 0.9, 0.4, 0.6, 0.45)]
        XCTAssertNotEqual(build(scan).floors.first?.rooms.first?.kind, .hallway)
        // With a toilet: a bathroom.
        scan.objects.append(thing("toilet", 0.65, 3.2, 0.4, 0.7))
        XCTAssertEqual(build(scan).floors.first?.rooms.first?.kind, .bathroom)
    }

    // MARK: Issue 5: the shower glass does not cut the bathroom in two

    private func bathroom(screen: ScanSurface) -> ScanData {
        var scan = ScanData()
        // 1.5 × 3.5 m: toilet and vanity at one end, the walk-in shower behind glass at the other.
        scan.surfaces = box(0, 0, 1.5, 3.5) + [screen]
        scan.objects = [thing("toilet", 0.75, 0.35, 0.4, 0.7), thing("sink", 1.2, 1.4, 0.5, 0.45)]
        return scan
    }

    func testAGlassShowerScreenKeepsTheBathroomOneRoom() {
        for (n, screen) in [wall(Point2(0, 2.3), Point2(1.5, 2.3), glass: true),
                            wall(Point2(0, 2.3), Point2(1.5, 2.3), confidence: 0),
                            wall(Point2(0, 2.3), Point2(1.0, 2.3), height: 2.0)].enumerated() {
            let built = build(bathroom(screen: screen))
            guard let f = built.floors.first else { return XCTFail("a floor") }
            XCTAssertEqual(f.rooms.count, 1, "screen \(n): one bathroom, not two spaces")
            XCTAssertEqual(f.rooms.first?.kind, .bathroom, "screen \(n)")
            XCTAssertTrue(f.icons.contains { $0.symbol == ShowerScreens.symbol }, "screen \(n): drawn as a thin line")
            XCTAssertTrue((built.diagnostic.notes ?? []).contains { $0.hasPrefix("Shower screen, not a wall") }, "screen \(n)")
        }
        // Through the whole pipeline: the toilet and the shower are in the same room, a bathroom.
        guard let done = pipeline(bathroom(screen: wall(Point2(0, 2.3), Point2(1.5, 2.3), glass: true))) else { return XCTFail("pipeline") }
        let toiletSide = done.room(containing: Point2(0.75, 1.0)), showerSide = done.room(containing: Point2(0.75, 2.9))
        XCTAssertNotNil(toiletSide)
        XCTAssertEqual(toiletSide?.id, showerSide?.id)
        XCTAssertEqual(toiletSide?.kind, .bathroom)
    }

    func testAConfidentWallBesideABathroomStaysAWall() {
        // A solid wall the scanner was sure of, full height and full width: two spaces, as scanned.
        let built = build(bathroom(screen: wall(Point2(0, 2.3), Point2(1.5, 2.3))))
        XCTAssertEqual(built.floors.first?.rooms.count, 2)
        XCTAssertFalse(built.floors.first?.icons.contains { $0.symbol == ShowerScreens.symbol } ?? true)
        // Glass beside a bedroom is not a shower screen either.
        var scan = ScanData()
        scan.surfaces = box(0, 0, 4, 4) + [wall(Point2(0, 2.5), Point2(1.8, 2.5), glass: true)]
        scan.objects = [thing("toilet", 0.5, 3.5, 0.4, 0.7), thing("bed", 2.5, 1.2, 1.5, 2.0)]
        XCTAssertTrue(ShowerScreens.find(walls: scan.surfaces, objects: scan.objects, openings: [], usualHeight: 2.7).isEmpty)
    }

    // MARK: Issue 6: the butler's pantry

    private func kitchenAndPantry(_ pantry: [ScanObject], width: Double = 2.4, depth: Double = 2.2) -> ScanData {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 5, 4) + [
            wall(Point2(5, 0), Point2(5 + width, 0)), wall(Point2(5 + width, 0), Point2(5 + width, depth)),
            wall(Point2(5 + width, depth), Point2(5, depth)),
        ]
        scan.surfaces.append(ScanSurface(kind: .door, center: Point2(5, depth / 2), axis: Point2(0, 1), width: 0.82,
                                         height: 2.04, centerY: 1.02, story: 0))
        scan.sections = [ScanSectionMark(label: "kitchen", center: Point2(2.5, 2), story: 0)]
        scan.objects = [thing("stove", 2.5, 0.35), thing("sink", 1.0, 0.35, 0.8, 0.5), thing("refrigerator", 4.5, 3.5, 0.9, 0.7)] + pantry
        return scan
    }

    func testTheSmallRoomOffTheKitchenIsTheButlersPantry() {
        let scan = kitchenAndPantry([thing("storage", 6.2, 0.3, 2.0, 0.6, height: 0.9), thing("sink", 7.1, 1.1, 0.5, 0.45)])
        guard let f = build(scan).floors.first else { return XCTFail("a floor") }
        let pantry = f.room(containing: Point2(6.2, 1.1)), kitchen = f.room(containing: Point2(2.5, 2))
        XCTAssertEqual(pantry?.name, "Butler's Pantry")
        XCTAssertEqual(kitchen?.kind, .kitchen)
        XCTAssertEqual(kitchen?.name, "Kitchen", "the pantry does not make the kitchen \"Kitchen 1\"")
        guard let done = pipeline(scan) else { return XCTFail("pipeline") }
        XCTAssertEqual(done.room(containing: Point2(6.2, 1.1))?.name, "Butler's Pantry")
    }

    func testATinyPantryWithoutASinkIsAPantry() {
        let scan = kitchenAndPantry([thing("storage", 5.6, 0.7, 1.0, 0.5, height: 2.1)], width: 1.2, depth: 1.4)
        XCTAssertEqual(build(scan).floors.first?.room(containing: Point2(5.6, 0.9))?.name, "Pantry")
        XCTAssertNil(ScanRoomNames.pantry(objects: ["storage"], area: 5, opensIntoKitchen: false), "only off a kitchen")
        XCTAssertNil(ScanRoomNames.pantry(objects: ["washerDryer", "sink"], area: 5, opensIntoKitchen: true), "a laundry is a laundry")
    }

    // MARK: Issue 4: one flight, one STAIRS, one arrow

    func testTwoTouchingStairPiecesAreOneFlight() {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 6, 6)
        scan.sections = [ScanSectionMark(label: "livingRoom", center: Point2(3, 3), story: 0)]
        scan.objects = [thing("stairs", 0.6, 1.5, 1.0, 1.6, height: 1.4, centerY: 0.7),
                        thing("stairs", 0.6, 3.2, 1.0, 1.6, height: 1.4, centerY: 2.1, rotation: 0.05)]
        guard let f = build(scan).floors.first else { return XCTFail("a floor") }
        let flights = f.icons.filter { $0.symbol.hasPrefix("stairs") }
        XCTAssertEqual(flights.count, 1, "one STAIRS block, one arrow")
        XCTAssertEqual(flights.first?.depth ?? 0, 3.3, accuracy: 0.1)
        XCTAssertEqual(flights.first?.symbol, "stairs")
        // Side by side, two flights apart, or turned across each other: not joined.
        XCTAssertNil(StairPieces.merge(thing("stairs", 0, 0, 1, 2), thing("stairs", 3, 0, 1, 2)))
        XCTAssertNil(StairPieces.merge(thing("stairs", 0, 0, 1, 2), thing("stairs", 0, 1.6, 1, 2, rotation: .pi / 2)))
    }

    func testAFlightGoingDownFromThisLevelIsDrawnDown() {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 6, 6)
        // Its top at this floor, its foot 2.7 m below.
        scan.objects = [thing("stairs", 0.6, 2, 1.0, 3.0, height: 2.7, centerY: -1.35)]
        guard let f = build(scan).floors.first else { return XCTFail("a floor") }
        XCTAssertEqual(f.icons.filter { $0.symbol.hasPrefix("stairs") }.map(\.symbol), ["stairs.down"])
        // Going up from the floor: drawn up.
        XCTAssertFalse(StairPieces.goesDown(thing("stairs", 0, 0, 1, 3, height: 2.7, centerY: 1.35), floorY: 0))
    }

    // MARK: Issue 1: room done

    func testRoomDoneWhenTheWallsCloseRoundTheUser() {
        let p = [Point2(0, 0), Point2(4, 0), Point2(4, 3), Point2(0, 3)]
        let walls = (0..<4).map { RoomClosure.Segment(p[$0], p[($0 + 1) % 4]) }
        XCTAssertTrue(RoomClosure.isClosed(walls, around: Point2(2, 1.5)))
        XCTAssertEqual(RoomClosure.outline(walls, around: Point2(2, 1.5))?.count, 4)
        XCTAssertEqual(RoomClosure.triangles(p).count, 2)
        // A wall not scanned yet: still open.
        XCTAssertFalse(RoomClosure.isClosed(Array(walls.prefix(3)), around: Point2(2, 1.5)))
        // A gap of a metre in one wall: still open.
        let gappy = [walls[0], walls[1], RoomClosure.Segment(Point2(4, 3), Point2(2.5, 3)), RoomClosure.Segment(Point2(1.5, 3), Point2(0, 3)), walls[3]]
        XCTAssertFalse(RoomClosure.isClosed(gappy, around: Point2(2, 1.5)))
        // Closed, but the user is in the next room: not this room.
        XCTAssertFalse(RoomClosure.isClosed(walls, around: Point2(8, 1.5)))
        // An L-shaped room: closed, and its floor fills without spilling.
        let l = [Point2(0, 0), Point2(5, 0), Point2(5, 2), Point2(2, 2), Point2(2, 4), Point2(0, 4)]
        let lWalls = (0..<6).map { RoomClosure.Segment(l[$0], l[($0 + 1) % 6]) }
        XCTAssertTrue(RoomClosure.isClosed(lWalls, around: Point2(1, 3)))
        let tris = RoomClosure.triangles(l)
        XCTAssertEqual(tris.count, 4)
        let filled = tris.reduce(0.0) { $0 + Geometry.area([l[$1.0], l[$1.1], l[$1.2]]) }
        XCTAssertEqual(filled, Geometry.area(l), accuracy: 1e-6)
    }

    func testRoomDoneIsSaidOnceARoomAfterTheWallsSettle() {
        var watch = RoomDoneWatch()
        XCTAssertFalse(watch.feed(closed: true, room: 1, now: 0), "not the moment they first close")
        XCTAssertFalse(watch.feed(closed: false, room: 1, now: 0.5), "a closing that flickers open is not said")
        XCTAssertFalse(watch.feed(closed: true, room: 1, now: 1))
        XCTAssertTrue(watch.feed(closed: true, room: 1, now: 2.1))
        XCTAssertFalse(watch.feed(closed: true, room: 1, now: 5), "once a room")
        XCTAssertFalse(watch.feed(closed: false, room: 1, now: 6))
        XCTAssertFalse(watch.feed(closed: true, room: 1, now: 9), "not again when it closes again")
        XCTAssertFalse(watch.feed(closed: true, room: 2, now: 10))
        XCTAssertTrue(watch.feed(closed: true, room: 2, now: 11.5), "the next room has its own")
    }
}
