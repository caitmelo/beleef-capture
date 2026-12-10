import XCTest
@testable import FloorPlanCore

/// 166 Belmore Rd, a fresh scan on 10 Dec (build 202612101651): the first floor came out one 18 × 5 m
/// "KITCHENETTE" (later "Kitchen", 82 m², which blocked export), grey cupboard bars ran along both long walls,
/// a grey "Rectangle" with a WINDOW label sat on a wall, a narrow "ROOM" strip stayed at one end, and the
/// meeting room's glass front was a dotted opening. Each rule below is checked on a made-up plan.
final class OfficeFieldTestTests: XCTestCase {
    private func walls(_ f: inout Floor, _ pts: [Point2]) {
        for i in pts.indices { _ = f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.05) }
    }

    private func rect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [Point2] {
        [Point2(x0, y0), Point2(x1, y0), Point2(x1, y1), Point2(x0, y1)]
    }

    private func wallID(_ f: Floor, from p: Point2, to q: Point2) -> UUID? {
        f.walls.first { w in
            guard case let (a, b)? = f.ends(of: w) else { return false }
            return (a.distance(to: p) < 0.05 && b.distance(to: q) < 0.05) || (a.distance(to: q) < 0.05 && b.distance(to: p) < 0.05)
        }?.id
    }

    // MARK: Names (items 10 and 14)

    /// The first floor as scanned: 18 × 5 m, RoomPlan called it a kitchen (so the residential steps named it
    /// "Kitchen"), a sink and cupboards along the walls, no desks seen.
    private func officeFloorNamedKitchen() -> Floor {
        var f = Floor(name: "First Floor", level: 1)
        walls(&f, rect(0, 0, 18, 5))
        f.adoptNewRooms()
        f.rooms[0].kind = .kitchen
        f.rooms[0].name = "Kitchen"
        f.icons.append(PlacedIcon(symbol: "sink.fill", position: Point2(9, 0.4), width: 0.6, depth: 0.45))
        f.icons.append(PlacedIcon(symbol: "cabinet.fill", position: Point2(7.5, 0.4), width: 2.0, depth: 0.6))
        f.icons.append(PlacedIcon(symbol: "cabinet.fill", position: Point2(12, 4.6), width: 3.0, depth: 0.6))
        return f
    }

    func testABigOfficeFloorThatRoomPlanCalledAKitchenIsAnOpenPlanOffice() {
        var f = officeFloorNamedKitchen()
        f.nameCommercialRooms()
        XCTAssertEqual(f.rooms[0].commercial, .openPlan)
        XCTAssertEqual(f.rooms[0].name, "Open Plan Office")
        // A sink and cupboards are no kitchenette: no zone label either.
        XCTAssertFalse(f.labels.contains { $0.text == "Kitchenette" })
    }

    func testTheKitchenetteZoneNeedsASinkAndACookingOrFridgeAppliance() {
        var f = officeFloorNamedKitchen()
        f.icons.append(PlacedIcon(symbol: "refrigerator.fill", position: Point2(10, 0.4), width: 0.8, depth: 0.7))
        f.nameCommercialRooms()
        XCTAssertEqual(f.rooms[0].commercial, .openPlan, "the room is never named for its kitchen")
        XCTAssertEqual(f.labels.filter { $0.text == "Kitchenette" }.count, 1)

        // A fridge on its own is not a kitchen corner.
        var g = Floor(name: "First Floor", level: 1)
        walls(&g, rect(0, 0, 18, 5))
        g.adoptNewRooms()
        g.icons.append(PlacedIcon(symbol: "refrigerator.fill", position: Point2(10, 0.4), width: 0.8, depth: 0.7))
        g.nameCommercialRooms()
        XCTAssertFalse(g.labels.contains { $0.text == "Kitchenette" })
    }

    func testASmallKitchenNeedsKitchenFittingsToBeAKitchenette() {
        // RoomPlan's "kitchen" over a small room with only cupboards: not a kitchenette.
        var f = Floor(name: "First Floor", level: 1)
        walls(&f, rect(0, 0, 3, 3))
        f.adoptNewRooms()
        f.rooms[0].kind = .kitchen
        f.rooms[0].name = "Kitchen"
        f.icons.append(PlacedIcon(symbol: "cabinet.fill", position: Point2(1.5, 0.4), width: 2.0, depth: 0.6))
        f.nameCommercialRooms()
        XCTAssertNotEqual(f.rooms[0].commercial, .kitchenette)

        // With a sink and a dishwasher it is one.
        var g = Floor(name: "First Floor", level: 1)
        walls(&g, rect(0, 0, 3, 3))
        g.adoptNewRooms()
        g.rooms[0].kind = .kitchen
        g.rooms[0].name = "Kitchen"
        g.icons.append(PlacedIcon(symbol: "sink.fill", position: Point2(1, 0.4), width: 0.6, depth: 0.45))
        g.icons.append(PlacedIcon(symbol: "dishwasher.fill", position: Point2(2, 0.4), width: 0.6, depth: 0.6))
        g.nameCommercialRooms()
        XCTAssertEqual(g.rooms[0].commercial, .kitchenette)
    }

    func testANameTheUserTypedStillWins() {
        var f = officeFloorNamedKitchen()
        f.rooms[0].name = "Tea Room"
        f.nameCommercialRooms()
        XCTAssertEqual(f.rooms[0].commercial, .kitchenette, "the user's own word is kept")
    }

    func testAHomesBigKitchenLivingDiningKeepsItsName() {
        XCTAssertEqual(ScanRoomNames.openPlanName(objects: ["stove", "sink", "refrigerator", "sofa", "table", "chair", "chair"], area: 40),
                       "Kitchen / Living / Dining")
    }

    // MARK: The narrow strip (item 16)

    func testANarrowClosedStripInAnOfficeIsAStoreAndARoomAddedLaterIsNamed() {
        var f = Floor(name: "First Floor", level: 1)
        walls(&f, rect(0, 0, 18, 5))
        _ = f.addWall(from: Point2(0.8, 0), to: Point2(0.8, 5), snap: 0.05)
        f.adoptNewRooms()
        for k in 0..<6 { f.icons.append(PlacedIcon(symbol: "table.furniture.fill", position: Point2(3 + 2 * Double(k), 2.5), width: 1.4, depth: 0.8)) }
        f.nameCommercialRooms()
        guard let strip = f.rooms.min(by: { f.area(of: $0) < f.area(of: $1) }) else { return XCTFail("a strip") }
        XCTAssertEqual(strip.commercial, .store, strip.name)

        // A room closed off after the names were given is named too, never left "ROOM".
        var g = Floor(name: "First Floor", level: 1)
        walls(&g, rect(0, 0, 18, 5))
        g.adoptNewRooms()
        g.nameCommercialRooms()
        _ = g.addWall(from: Point2(15, 0), to: Point2(15, 5), snap: 0.05)
        g.adoptNewRooms()
        g.renumberRooms()
        XCTAssertFalse(g.rooms.contains { !$0.isSection && $0.commercial == nil }, g.rooms.map(\.name).joined(separator: ", "))
        XCTAssertFalse(g.rooms.contains { PlanQuality.isPlaceholderName($0.name, section: false) })
    }

    // MARK: Cupboards (item 9)

    private func object(_ category: String, _ x: Double, _ y: Double, w: Double = 0.6, d: Double = 0.6,
                        subtype: String? = nil, confidence: Int = 2) -> ScanObject {
        ScanObject(category: category, center: Point2(x, y), rotation: 0, width: w, depth: d, story: 0,
                   confidence: confidence, height: 1.0, subtype: subtype)
    }

    func testCupboardBarsAlongAnOfficeAreLeftOff() {
        let room = rect(0, 0, 18, 5)
        let walls = [(Point2(0, 0), Point2(18, 0)), (Point2(18, 0), Point2(18, 5)), (Point2(18, 5), Point2(0, 5)), (Point2(0, 5), Point2(0, 0))]
        let chairs = (0..<4).map { object("chair", 3 + 3 * Double($0), 2.5, subtype: "swivel") }
        let bar = object("storage", 9, 0.35, w: 14, d: 0.6)
        XCTAssertNotNil(BuiltInEvidence.notOfficeJoinery(bar, home: room, objects: chairs + [bar], walls: walls))
        // Most of the room's length, even under 4 m, in a 4.5 m room.
        let small = rect(0, 0, 4.5, 4)
        let run = object("storage", 2.2, 0.35, w: 3.5, d: 0.6)
        let seated = (0..<3).map { object("chair", 1 + Double($0), 2, subtype: "swivel") }
        XCTAssertNotNil(BuiltInEvidence.notOfficeJoinery(run, home: small, objects: seated + [run], walls: walls))
        // An unsure cupboard under a desk.
        let desk = object("table", 5, 1, w: 1.6, d: 0.8)
        let pedestal = object("storage", 5.3, 1, w: 0.5, d: 0.6, confidence: 0)
        XCTAssertNotNil(BuiltInEvidence.notOfficeJoinery(pedestal, home: room, objects: chairs + [desk, pedestal], walls: walls))
    }

    func testRealCupboardsStay() {
        let room = rect(0, 0, 18, 5)
        let walls = [(Point2(0, 0), Point2(18, 0))]
        let chairs = (0..<4).map { object("chair", 3 + 3 * Double($0), 2.5, subtype: "swivel") }
        // A kitchen run beside the sink, however long.
        let kitchen = object("storage", 9, 0.35, w: 5, d: 0.6)
        let sink = object("sink", 9, 0.35)
        XCTAssertNil(BuiltInEvidence.notOfficeJoinery(kitchen, home: room, objects: chairs + [kitchen, sink], walls: walls))
        // A 1.8 m cupboard the scanner was sure of.
        let cupboard = object("storage", 15, 4.6, w: 1.8, d: 0.6)
        XCTAssertNil(BuiltInEvidence.notOfficeJoinery(cupboard, home: room, objects: chairs + [cupboard], walls: walls))
        // A home (dining chairs, one swivel chair at a desk): never touched.
        let home = [object("chair", 3, 2.5, subtype: "dining"), object("chair", 4, 2.5, subtype: "dining"),
                    object("chair", 5, 2.5, subtype: "swivel")]
        let robeWall = object("storage", 9, 0.35, w: 6, d: 0.6, confidence: 0)
        XCTAssertNil(BuiltInEvidence.notOfficeJoinery(robeWall, home: room, objects: home + [robeWall], walls: walls))
    }

    // MARK: Marks on walls (item 12)

    func testAWindowNamedAsAThingIsNoBoxOnTheWall() {
        var f = Floor(name: "First Floor", level: 1)
        walls(&f, rect(0, 0, 6, 4))
        f.adoptNewRooms()
        XCTAssertNil(f.addMark(label: "Window", at: Point2(3, 0.1)))
        XCTAssertNil(f.addMark(label: "glass wall", at: Point2(3, 0.1)))
        XCTAssertTrue(f.icons.isEmpty)
        XCTAssertTrue(f.labels.isEmpty)
        XCTAssertNotNil(f.addMark(label: "Fireplace", at: Point2(3, 0.1)))
        XCTAssertNotNil(f.addMark(label: "Blackboard", at: Point2(1, 0.1)))
        XCTAssertTrue(MarkCatalog.namesBuildingShell("Sliding glass door"))
        XCTAssertFalse(MarkCatalog.namesBuildingShell("Wine wall"))
    }

    // MARK: The meeting room's glass front (item 7)

    /// An office (6 × 5) and a meeting room (3 × 5) with the wall between them in two pieces: 3.9 m the
    /// scanner saw through, and the door's 1.1 m.
    private func officeAndMeetingRoom(_ glassKind: OpeningKind) -> (Floor, UUID, UUID, UUID) {
        var f = Floor(name: "Ground Floor")
        walls(&f, rect(0, 0, 9, 5))
        _ = f.addWall(from: Point2(6, 0), to: Point2(6, 3.9), snap: 0.05)
        _ = f.addWall(from: Point2(6, 3.9), to: Point2(6, 5), snap: 0.05)
        f.adoptNewRooms()
        let glassWall = wallID(f, from: Point2(6, 0), to: Point2(6, 3.9))!
        let doorWall = wallID(f, from: Point2(6, 3.9), to: Point2(6, 5))!
        let pane = Opening(wallID: glassWall, kind: glassKind, offset: 1.95, width: 3.7, height: 2.4, sill: 0)
        let door = Opening(wallID: doorWall, kind: .door, offset: 0.55, width: 0.9)
        f.openings = [pane, door]
        return (f, glassWall, pane.id, door.id)
    }

    func testAnOpeningBesideADoorBetweenTwoRoomsIsAGlassWall() {
        var (f, glassWall, pane, door) = officeAndMeetingRoom(.opening)
        XCTAssertEqual(f.glassPartitions(floorToCeiling: []), 1)
        XCTAssertTrue(f.wall(glassWall)?.isGlass == true)
        XCTAssertFalse(f.openings.contains { $0.id == pane })
        let kept = f.openings.first { $0.id == door }
        XCTAssertEqual(kept?.kind, .door, "the door stays a swing door")
        XCTAssertEqual(kept?.drawnKind, .door)
    }

    func testAFloorToCeilingWindowBetweenTwoRoomsIsAGlassWall() {
        var (f, glassWall, pane, _) = officeAndMeetingRoom(.window)
        XCTAssertEqual(f.glassPartitions(floorToCeiling: [pane]), 1)
        XCTAssertTrue(f.wall(glassWall)?.isGlass == true)
        // A window that is not floor to ceiling stays a window.
        var (g, other, window, _) = officeAndMeetingRoom(.window)
        XCTAssertEqual(g.glassPartitions(floorToCeiling: []), 0)
        XCTAssertFalse(g.wall(other)?.isGlass == true)
        XCTAssertTrue(g.openings.contains { $0.id == window })
    }

    func testAnArchwayWithNoDoorAndABedroomAreLeftAlone() {
        var (f, _, pane, door) = officeAndMeetingRoom(.opening)
        f.openings.removeAll { $0.id == door }
        XCTAssertEqual(f.glassPartitions(floorToCeiling: []), 0, "an opening with no door beside it is an open way through")
        XCTAssertTrue(f.openings.contains { $0.id == pane })

        var (g, _, _, _) = officeAndMeetingRoom(.opening)
        if let i = g.rooms.firstIndex(where: { g.area(of: $0) < 20 }) { g.rooms[i].kind = .bedroom }
        XCTAssertEqual(g.glassPartitions(floorToCeiling: []), 0, "never into a bedroom")

        // An archway in a wall the scanner saw, beside a door (8 Asimus Cct's hall): stays an opening.
        var (h, seen, arch, _) = officeAndMeetingRoom(.opening)
        if let i = h.walls.firstIndex(where: { $0.id == seen }) { h.walls[i].scanConfidence = 2 }
        XCTAssertEqual(h.glassPartitions(floorToCeiling: []), 0)
        XCTAssertTrue(h.openings.contains { $0.id == arch })
    }

    // MARK: Export (item 15) and the area figure (item 4)

    func testAGuessedWallNeverBlocksExport() {
        var f = Floor(name: "First Floor", level: 1)
        walls(&f, rect(0, 0, 18, 5))
        if let i = f.walls.firstIndex(where: { w in f.ends(of: w).map { abs($0.0.y - 5) < 0.01 && abs($0.1.y - 5) < 0.01 } ?? false }) {
            f.walls[i].isAssumed = true
        }
        f.adoptNewRooms()
        f.nameCommercialRooms()
        var p = Project(addressLine1: "166 Belmore Rd", floors: [f])
        p.property = .commercial
        p.planUpBearing = 0
        XCTAssertTrue(p.qualityIssues.contains { $0.kind == .oversizedRoom })
        XCTAssertTrue(p.exportBlockers.isEmpty, p.exportBlockers.map(\.text).joined(separator: "; "))
    }

    func testTheCheckScreenAndTheEditorQuoteTheSameArea() {
        var f = Floor(name: "Ground Floor")
        walls(&f, rect(0, 0, 10, 5))
        _ = f.addWall(from: Point2(8.5, 0), to: Point2(8.5, 5), snap: 0.05)
        f.adoptNewRooms()
        var home = Project(floors: [f])
        XCTAssertEqual(home.headlineArea.label, "Internal")
        XCTAssertEqual(home.headlineArea.area, home.internalArea, accuracy: 0.01)
        XCTAssertEqual(Project.headlineArea([f], commercial: false).area, home.internalArea, accuracy: 0.01)

        f.nameCommercialRooms()
        home = Project(floors: [f])
        home.property = .commercial
        XCTAssertEqual(home.headlineArea.label, "NLA")
        XCTAssertEqual(home.headlineArea.area, home.netLettableArea, accuracy: 0.01)
        XCTAssertEqual(Project.headlineArea([f], commercial: true).area, home.netLettableArea, accuracy: 0.01)
    }
}
