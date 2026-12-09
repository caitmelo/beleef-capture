import XCTest
@testable import FloorPlanCore

/// A room walked twice gives everything once; walls and doors the scanner was unsure of that make
/// no sense are left out; a bathroom gets the shower RoomPlan can't see; a yard over the house is
/// settled without a question.
final class ScanDoublesTests: XCTestCase {
    private func wall(_ a: Point2, _ b: Point2, confidence: Int? = 2) -> ScanSurface {
        var s = ScanSurface(kind: .wall, center: (a + b) / 2, axis: (b - a).normalized, width: a.distance(to: b),
                            height: 2.7, centerY: 1.35, story: 0)
        s.confidence = confidence
        return s
    }

    private func door(_ c: Point2, axis: Point2, width: Double = 0.82, confidence: Int? = 2, kind: ScanSurface.Kind = .door) -> ScanSurface {
        var s = ScanSurface(kind: kind, center: c, axis: axis, width: width, height: 2.04, centerY: 1.02, story: 0)
        s.confidence = confidence
        return s
    }

    private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> [ScanSurface] {
        let p = [Point2(x, y), Point2(x + w, y), Point2(x + w, y + h), Point2(x, y + h)]
        return (0..<4).map { wall(p[$0], p[($0 + 1) % 4]) }
    }

    private func object(_ category: String, _ c: Point2, _ w: Double, _ d: Double, confidence: Int? = nil, story: Int = 0) -> ScanObject {
        ScanObject(category: category, center: c, rotation: 0, width: w, depth: d, story: story, confidence: confidence)
    }

    private func floorOf(_ scan: ScanData) -> Floor? {
        var options = PlanBuilder.Options()
        options.squareToPage = false
        return PlanBuilder.build(scan, options: options).floors.first
    }

    // MARK: Confidence

    func testConfidenceIsReadInBothForms() {
        XCTAssertEqual(ScanDoubles.confidence("high"), 2)
        XCTAssertEqual(ScanDoubles.confidence(["low": [String: Any]()]), 0)
        XCTAssertEqual(ScanDoubles.confidence(["medium": [String: Any]()]), 1)
        XCTAssertNil(ScanDoubles.confidence(nil))
    }

    // MARK: Objects

    func testATableScannedTwiceIsKeptOnceTheSurerOne() {
        let first = object("table", Point2(2, 2), 1.6, 0.9, confidence: 1)
        let again = object("table", Point2(2.2, 2.05), 1.5, 0.9, confidence: 2)
        let kept = ScanDoubles.objects([first, again])
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(kept.first?.confidence, 2)
    }

    func testOverlappingSofasAreOneButDifferentThingsAndLevelsStay() {
        let a = object("sofa", Point2(1, 1), 2.2, 0.9)
        let b = object("sofa", Point2(1.5, 1.1), 2.2, 0.9)
        XCTAssertEqual(ScanDoubles.objects([a, b]).count, 1, "most of one sofa lies on the other")
        let table = object("table", Point2(1, 1), 1.0, 1.0)
        XCTAssertEqual(ScanDoubles.objects([a, table]).count, 2, "a table under a sofa is not the sofa")
        let upstairs = object("sofa", Point2(1, 1), 2.2, 0.9, story: 1)
        XCTAssertEqual(ScanDoubles.objects([a, upstairs]).count, 2)
    }

    func testChairsSideBySideAreNotDoubles() {
        let chairs = (0..<4).map { object("chair", Point2(1 + Double($0) * 0.5, 1), 0.45, 0.45) }
        XCTAssertEqual(ScanDoubles.objects(chairs).count, 4)
    }

    func testDoubleTableNeverReachesThePlan() {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 6, 5)
        scan.objects = [object("table", Point2(3, 2.5), 1.8, 1.0), object("table", Point2(3.15, 2.45), 1.8, 1.0)]
        let f = floorOf(scan)
        XCTAssertEqual(f?.icons.filter { $0.symbol == "table.furniture.fill" }.count, 1)
    }

    // MARK: Doors and windows

    func testADoorScannedTwiceIsOneDoor() {
        let a = door(Point2(2, 0), axis: Point2(1, 0), confidence: 1)
        let b = door(Point2(2.2, 0.05), axis: Point2(-1, 0), confidence: 2)
        let kept = ScanDoubles.openings([a, b])
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(kept.first?.confidence, 2)
        // A window beside the door, and a door in the wall opposite, are other things.
        let window = door(Point2(2, 0), axis: Point2(1, 0), width: 1.2, kind: .window)
        let opposite = door(Point2(2, 4), axis: Point2(1, 0))
        XCTAssertEqual(ScanDoubles.openings([a, window, opposite]).count, 3)
    }

    func testTwoDoorsHalfAMetreApartOnOneWallAreOne() {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 6, 4)
        scan.surfaces.append(door(Point2(1.5, 0), axis: Point2(1, 0), confidence: 1))
        scan.surfaces.append(door(Point2(2.6, 0), axis: Point2(1, 0), confidence: 2))
        let f = floorOf(scan)
        XCTAssertEqual(f?.openings.filter { $0.kind == .door }.count, 1)
    }

    func testDoorsInDifferentRoomsStay() {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 4, 4) + box(4, 0, 4, 4)
        scan.surfaces.append(door(Point2(2, 0), axis: Point2(1, 0)))
        scan.surfaces.append(door(Point2(6, 0), axis: Point2(1, 0)))
        scan.surfaces.append(door(Point2(4, 2), axis: Point2(0, 1)))
        let f = floorOf(scan)
        XCTAssertEqual(f?.openings.filter { $0.kind == .door }.count, 3)
    }

    // MARK: Walls

    func testAWallScannedTwiceIsMergedIntoOneCoveringBoth() {
        let a = wall(Point2(0, 0), Point2(4, 0))
        let b = wall(Point2(1, 0.08), Point2(5, 0.08))
        let merged = ScanDoubles.mergeWalls([a, b])
        XCTAssertEqual(merged.count, 1)
        guard let m = merged.first else { return }
        XCTAssertEqual(m.width, 5, accuracy: 0.02)
        XCTAssertEqual(m.center.y, 0.04, accuracy: 0.02, "down the middle of the two")
    }

    func testWallsFurtherApartOrCrossingAreNotMerged() {
        let a = wall(Point2(0, 0), Point2(4, 0))
        XCTAssertEqual(ScanDoubles.mergeWalls([a, wall(Point2(0, 0.3), Point2(4, 0.3))]).count, 2, "a corridor's two sides")
        XCTAssertEqual(ScanDoubles.mergeWalls([a, wall(Point2(2, -1), Point2(2, 1))]).count, 2)
        XCTAssertEqual(ScanDoubles.mergeWalls([a, wall(Point2(4.1, 0.05), Point2(6, 0.05))]).count, 2, "end to end is not over each other")
    }

    func testARoomScannedTwiceGivesOneRoom() {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 5, 4)
        // The second walk through, a few centimetres off.
        scan.surfaces += box(0.06, -0.05, 5.02, 4.03)
        let f = floorOf(scan)
        XCTAssertEqual(f?.rooms.filter { !$0.isSection }.count, 1)
        XCTAssertLessThanOrEqual(f?.walls.count ?? 99, 4)
    }

    // MARK: Phantoms

    func testALoneUnsureWallIsLeftOutASureOneIsKept() {
        let walls = box(0, 0, 5, 4) + [wall(Point2(8, 0), Point2(10, 0), confidence: 0), wall(Point2(2, 1.5), Point2(2.6, 1.5), confidence: 0)]
        XCTAssertEqual(ScanDoubles.phantomWalls(walls), [4, 5])
        let sure = box(0, 0, 5, 4) + [wall(Point2(8, 0), Point2(10, 0), confidence: 2)]
        XCTAssertTrue(ScanDoubles.phantomWalls(sure).isEmpty)
    }

    func testAnUnsureWallCuttingASliverOffARoomGoes() {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 5, 4)
        scan.surfaces.append(wall(Point2(0, 0.4), Point2(5, 0.4), confidence: 0))
        let f = floorOf(scan)
        XCTAssertEqual(f?.rooms.filter { !$0.isSection }.count, 1)
    }

    func testAnUnsureDoorBetweenNothingGoesASureOneStays() {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 5, 4)
        // A wall out in the yard with a door on it.
        scan.surfaces.append(wall(Point2(0, -3), Point2(4, -3)))
        scan.surfaces.append(door(Point2(2, -3), axis: Point2(1, 0), confidence: 0))
        XCTAssertEqual(floorOf(scan)?.openings.filter { $0.kind == .door }.count, 0)
        scan.surfaces[scan.surfaces.count - 1].confidence = 2
        XCTAssertEqual(floorOf(scan)?.openings.filter { $0.kind == .door }.count, 1)
    }

    func testDoubleItemsOnAFinishedPlanGoButPinnedOnesStay() {
        var f = Floor(name: "Ground")
        f.icons = [PlacedIcon(symbol: "table.furniture.fill", position: Point2(2, 2), width: 1.6, depth: 0.9),
                   PlacedIcon(symbol: "table.furniture.fill", position: Point2(2.2, 2.1), width: 1.6, depth: 0.9)]
        XCTAssertEqual(f.removeDoubleItems(), 1)
        XCTAssertEqual(f.icons.count, 1)
        var pinned = PlacedIcon(symbol: "table.furniture.fill", position: Point2(2.1, 2), width: 1.6, depth: 0.9)
        pinned.pinned = true
        f.icons.append(pinned)
        f.removeDoubleItems()
        XCTAssertTrue(f.icons.contains { $0.id == pinned.id }, "what the user placed is never taken out")
    }

    // MARK: Showers

    private func bathroom() -> (Floor, UUID?) {
        var f = Floor(name: "Ground")
        let p = [Point2(0, 0), Point2(2.6, 0), Point2(2.6, 1.7), Point2(0, 1.7)]
        for i in 0..<4 { _ = f.addWall(from: p[i], to: p[(i + 1) % 4], snap: 0.01) }
        let id = f.addRoom(at: Point2(1.3, 0.85), kind: .bathroom)
        _ = f.addOpening(.door, near: Point2(2.0, 0))
        f.icons.append(PlacedIcon(symbol: "toilet.fill", position: Point2(0.4, 1.35), width: 0.4, depth: 0.7))
        f.icons.append(PlacedIcon(symbol: "sink.fill", position: Point2(1.2, 1.45), width: 0.6, depth: 0.45))
        return (f, id)
    }

    func testABathroomWithoutABathOrShowerGetsOneClearOfDoorAndFittings() {
        var (f, _) = bathroom()
        XCTAssertEqual(f.addMissingShowers(), 1)
        guard let shower = f.icons.first(where: { $0.symbol == "shower.fill" }) else { return XCTFail("no shower") }
        XCTAssertEqual(shower.guessed, true)
        XCTAssertEqual(shower.width, 0.9, accuracy: 1e-9)
        let half = shower.width / 2
        let square = [Point2(shower.position.x - half, shower.position.y - half), Point2(shower.position.x + half, shower.position.y - half),
                      Point2(shower.position.x + half, shower.position.y + half), Point2(shower.position.x - half, shower.position.y + half)]
        // Inside the room.
        for c in square { XCTAssertTrue(c.x > -0.01 && c.x < 2.61 && c.y > -0.01 && c.y < 1.71, "outside the room at \(c)") }
        // Not on the door's swing.
        guard let door = f.openings.first, let dc = f.center(of: door) else { return XCTFail("no door") }
        XCTAssertGreaterThanOrEqual(Geometry.distance(from: dc, toPolygon: square), door.width)
        // Not over the toilet or the basin.
        for icon in f.icons where icon.symbol != "shower.fill" {
            XCTAssertFalse(Geometry.contains(square, icon.position), "over the \(icon.symbol)")
        }
    }

    func testABathroomWithABathOrAShowerGetsNone() {
        var (f, _) = bathroom()
        f.icons.append(PlacedIcon(symbol: "bathtub.fill", position: Point2(2.0, 1.3), width: 1.5, depth: 0.7))
        XCTAssertEqual(f.addMissingShowers(), 0)
        var (g, _) = bathroom()
        g.icons.append(PlacedIcon(symbol: "shower.fill", position: Point2(2.1, 1.2), width: 0.9, depth: 0.9))
        XCTAssertEqual(g.addMissingShowers(), 0)
    }

    func testABedroomAndAWCGetNoShower() {
        var (f, id) = bathroom()
        if let i = f.rooms.firstIndex(where: { $0.id == id }) { f.rooms[i].kind = .bedroom; f.rooms[i].name = "Bed 1" }
        XCTAssertEqual(f.addMissingShowers(), 0)
        if let i = f.rooms.firstIndex(where: { $0.id == id }) { f.rooms[i].kind = .wc; f.rooms[i].name = "WC" }
        XCTAssertEqual(f.addMissingShowers(), 0)
    }

    // MARK: Yard

    private func house() -> Floor {
        var f = Floor(name: "Ground")
        let p = [Point2(0, 0), Point2(7, 0), Point2(7, 12), Point2(0, 12)]
        for i in 0..<4 { _ = f.addWall(from: p[i], to: p[(i + 1) % 4], snap: 0.01) }
        _ = f.addWall(from: Point2(0, 6), to: Point2(7, 6), snap: 0.01)
        _ = f.addRoom(at: Point2(3, 3), kind: .living)
        _ = f.addRoom(at: Point2(3, 9), kind: .bedroom)
        return f
    }

    func testAFrontYardOverTheHouseBecomesAnOutdoorAreaBesideItWithoutAQuestion() {
        var f = house()
        // The yard as it came: a box round the house and the lawn to its left.
        let yard = [Point2(-5, -1), Point2(7, -1), Point2(7, 13), Point2(-5, 13)].map { Vertex(position: $0) }
        f.vertices += yard
        var room = Room(name: "Front Yard", kind: .other, vertexIDs: yard.map(\.id))
        room.isSection = true
        f.rooms.append(room)
        XCTAssertFalse(PlanQuality.areaIssues(f).contains { $0.text.contains("outside the walls") }, "never asked")
        let done = f.settleForReview()
        XCTAssertFalse(done.isEmpty)
        guard let settled = f.rooms.first(where: { $0.name == "Front Yard" }) else { return XCTFail("the yard went") }
        XCTAssertTrue(settled.isOutdoorArea)
        XCTAssertTrue(settled.kind.isExternal)
        let poly = f.polygon(of: settled)
        for p in poly {
            XCTAssertLessThanOrEqual(p.x, 0.01, "the yard stays beside the house")
            XCTAssertGreaterThanOrEqual(p.x, -5.01)
        }
        XCTAssertEqual(Geometry.area(poly), 5 * 12, accuracy: 1)
        XCTAssertEqual(f.rooms.filter { !$0.isSection }.count, 2, "the rooms of the house stay")
        XCTAssertFalse(f.qualityIssuesText.contains { $0.contains("outside the walls") })
    }

    func testALineRunningOffIntoTheYardIsRemoved() {
        var f = house()
        // Off the house's top-left corner into the yard: a diagonal and a long run.
        _ = f.addWall(from: Point2(0, 0), to: Point2(-0.8, -1), snap: 0.01)
        _ = f.addWall(from: Point2(-0.8, -1), to: Point2(-5, -1), snap: 0.01)
        let before = f.walls.count
        XCTAssertEqual(f.removeOutsideSpurs(), 2)
        XCTAssertEqual(f.walls.count, before - 2)
        XCTAssertEqual(f.rooms.filter { !$0.isSection }.count, 2)
    }

    func testARoomReachingOutsideTheWallsIsRedrawnNotAsked() {
        var f = Floor(name: "Ground Floor")
        let p = [Point2(0, 0), Point2(4, 0), Point2(4, 4), Point2(0, 4)]
        for i in 0..<4 { _ = f.addWall(from: p[i], to: p[(i + 1) % 4], snap: 0.01) }
        _ = f.addRoom(at: Point2(2, 2), kind: .living)
        let pts = [Point2(0, 0), Point2(7, 0), Point2(7, 4), Point2(0, 4)].map { Vertex(position: $0) }
        f.vertices += pts
        f.rooms = [Room(name: "Living", kind: .living, vertexIDs: pts.map(\.id))]
        XCTAssertFalse(PlanQuality.areaIssues(f).contains { $0.text.contains("outside the walls") })
        XCTAssertFalse(PlanQuality.roomsReachingOutside(f).isEmpty)
        XCTAssertTrue(f.fitRoomsReachingOutside())
        XCTAssertTrue(PlanQuality.roomsReachingOutside(f).isEmpty)
        XCTAssertEqual(f.rooms.count, 1)
    }
}

private extension Floor {
    var qualityIssuesText: [String] { PlanQuality.check(self).map(\.text) }
}
