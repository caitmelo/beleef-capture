import Foundation
import XCTest
@testable import FloorPlanCore

/// A 4 × 3 m room with a 1 m deep room beside it, sharing the right-hand wall. Shared by the test classes in this file.
func twoRooms() -> Floor {
    var f = Floor(name: "Test")
    f.addWall(from: Point2(0, 0), to: Point2(4, 0))
    f.addWall(from: Point2(4, 0), to: Point2(4, 3))
    f.addWall(from: Point2(4, 3), to: Point2(0, 3))
    f.addWall(from: Point2(0, 3), to: Point2(0, 0))
    f.addWall(from: Point2(4, 0), to: Point2(5, 0))
    f.addWall(from: Point2(5, 0), to: Point2(5, 3))
    f.addWall(from: Point2(5, 3), to: Point2(4, 3))
    f.addRoom(at: Point2(2, 1.5), kind: RoomKind.bedroom)
    f.addRoom(at: Point2(4.5, 1.5), kind: RoomKind.wir)
    return f
}

final class FloorPlanCoreTests: XCTestCase {

    func testAreasAndSizes() {
        let f = twoRooms()
        XCTAssertEqual(f.rooms.count, 2)
        let bed = f.rooms.first { $0.kind == .bedroom }!
        XCTAssertEqual(f.area(of: bed), 12, accuracy: 1e-9)
        let size = f.size(of: bed)!
        XCTAssertEqual(size.length, 4, accuracy: 1e-9)
        XCTAssertEqual(size.width, 3, accuracy: 1e-9)
    }

    /// The room from a real scan: an L with a slightly tilted top wall. Resizing must not skew it.
    private func tiltedL() -> Floor {
        var f = Floor(name: "Ground")
        let pts = [Point2(0, 0.1), Point2(3.48, 0), Point2(3.48, 4.44), Point2(1.1, 4.44), Point2(1.1, 1.0), Point2(0, 1.0)]
        for i in pts.indices { _ = f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.01) }
        _ = f.addRoom(at: Point2(2, 2), kind: .living)
        return f
    }

    func testRoomWidthOnAnLShapeKeepsItsShape() {
        var f = tiltedL()
        let room = f.rooms[0]
        XCTAssertTrue(f.setRoomExtent(room.id, horizontal: true, to: 2.4))
        let xs = f.polygon(of: f.rooms[0]).map(\.x)
        XCTAssertEqual(xs.max()! - xs.min()!, 2.4, accuracy: 1e-6)
        // The right-hand wall is still upright: both its corners moved together.
        XCTAssertEqual(xs.filter { abs($0 - 2.4) < 1e-6 }.count, 2)
    }

    func testWallLengthOnATiltedWallKeepsTheFarWallUpright() {
        var f = tiltedL()
        let top = f.walls.max { f.length(of: $0) < f.length(of: $1) && f.ends(of: $1)!.0.y < 0.2 && f.ends(of: $1)!.1.y < 0.2 }!
        let wasUpright = f.walls.filter { w in abs(f.ends(of: w)!.0.x - f.ends(of: w)!.1.x) < 1e-6 }.count
        XCTAssertTrue(f.setLength(ofWall: top.id, to: 2.4, keep: .keepStart))
        let stillUpright = f.walls.filter { w in abs(f.ends(of: w)!.0.x - f.ends(of: w)!.1.x) < 1e-6 }.count
        XCTAssertEqual(stillUpright, wasUpright)
    }

    func testStubOutsideTheHouseIsRemovedButANibInsideIsKept() {
        var f = Floor(name: "Ground")
        let pts = [Point2(0, 0), Point2(5, 0), Point2(5, 4), Point2(0, 4)]
        for i in pts.indices { _ = f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.01) }
        _ = f.addWall(from: Point2(0, 0), to: Point2(0, -1.6), snap: 0.01)    // sticks out past the house
        _ = f.addWall(from: Point2(5, 4), to: Point2(4, 3), snap: 0.01)       // a nib inside the room
        _ = f.addRoom(at: Point2(2, 2), kind: .living)
        XCTAssertEqual(f.walls.count, 6)
        XCTAssertEqual(f.removeStubs(), 1)
        XCTAssertEqual(f.walls.count, 5)
        XCTAssertNil(f.vertices.first { abs($0.position.y + 1.6) < 1e-6 })
        // A long wall outside is a real wall, not a stub.
        _ = f.addWall(from: Point2(0, 0), to: Point2(0, -3), snap: 0.01)
        XCTAssertEqual(f.removeStubs(), 0)
    }

    func testSheetFitDrawsThePlanLarge() {
        // Free areas of an A3 page, about as the sheet leaves them.
        let landscape = SheetFit.Box(x: 48, y: 160, w: 1094, h: 500)
        let portrait = SheetFit.Box(x: 48, y: 160, w: 746, h: 850)
        // A tall, narrow plan (the real scan: 5.4 x 15.7 m).
        for site in [false, true] {
            let bestL = SheetFit.scale(planW: 6.4, planH: 16.3, boxW: landscape.w, boxH: landscape.h, fixedH: 34)
            let bestP = SheetFit.scale(planW: 6.4, planH: 16.3, boxW: portrait.w, boxH: portrait.h, fixedH: 34)
            XCTAssertTrue(SheetFit.prefersPortrait(landscape: landscape, portrait: portrait, planW: 6.4, planH: 16.3, fixedH: 34, site: site))
            let fit = SheetFit.blocks(area: portrait, planW: 6.4, planH: 16.3, fixedH: 34, site: site)
            XCTAssertGreaterThanOrEqual(fit.scale, 0.8 * max(bestL, bestP))
            if site {
                XCTAssertTrue(fit.siteBeside)
                XCTAssertLessThanOrEqual(fit.site!.w * fit.site!.h, portrait.w * portrait.h / 3)
            }
        }
        // A wide plan stays landscape, with the site plan under it.
        for site in [false, true] {
            let best = SheetFit.scale(planW: 16.7, planH: 6.0, boxW: landscape.w, boxH: landscape.h, fixedH: 34)
            XCTAssertFalse(SheetFit.prefersPortrait(landscape: landscape, portrait: portrait, planW: 16.7, planH: 6.0, fixedH: 34, site: site))
            let fit = SheetFit.blocks(area: landscape, planW: 16.7, planH: 6.0, fixedH: 34, site: site)
            XCTAssertGreaterThanOrEqual(fit.scale, 0.8 * best)
            if site { XCTAssertFalse(fit.siteBeside) }
        }
        // A dragged block never leaves its region.
        let region = SheetFit.Box(x: 24, y: 110, w: 1142, h: 550)
        let shift = SheetFit.clampShift(block: SheetFit.Box(x: 100, y: 200, w: 300, h: 300), wanted: Point2(5000, -5000), region: region)
        XCTAssertEqual(shift.x, 24 + 1142 - 400, accuracy: 1e-9)
        XCTAssertEqual(shift.y, 110 - 200, accuracy: 1e-9)
    }

    /// One 10 x 5 m open-plan room with a cooktop at one end, a table in the middle and a sofa at the other.
    private func openPlan() -> Floor {
        var f = Floor(name: "Ground")
        let pts = [Point2(0, 0), Point2(10, 0), Point2(10, 5), Point2(0, 5)]
        for i in pts.indices { _ = f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.01) }
        _ = f.addRoom(at: Point2(5, 2.5), kind: .living)
        f.icons.append(PlacedIcon(symbol: "stove.fill", position: Point2(1, 1), width: 0.6, depth: 0.6))
        f.icons.append(PlacedIcon(symbol: "table.furniture.fill", position: Point2(5, 2.5), width: 1.8, depth: 0.9))
        f.icons.append(PlacedIcon(symbol: "sofa.fill", position: Point2(9, 2.5), width: 2.1, depth: 0.9))
        return f
    }

    func testDividerSplitsARoomWithoutChangingTheArea() {
        var f = openPlan()
        let before = f.internalArea
        let room = f.rooms[0]
        let made = f.splitRoom(room.id, from: Point2(3, 0.1), to: Point2(3, 4.9))
        XCTAssertNotNil(made)
        XCTAssertEqual(f.rooms.count, 2)
        XCTAssertEqual(f.dividers.count, 1)
        XCTAssertEqual(f.internalArea, before, accuracy: 1e-6)
        let areas = f.rooms.map { f.area(of: $0) }.sorted()
        XCTAssertEqual(areas[0], 15, accuracy: 1e-6)
        XCTAssertEqual(areas[1], 35, accuracy: 1e-6)
        // A divider is never a gap, never a guess and never a stub.
        XCTAssertTrue(f.openEnds.isEmpty)
        XCTAssertTrue(f.approximateRooms.isEmpty)
        XCTAssertEqual(f.removeStubs(), 0)
        XCTAssertEqual(f.dividers.count, 1)
        // The part with the cooktop is the kitchen.
        let kitchen = f.rooms.first { Geometry.contains(f.polygon(of: $0), Point2(1, 1)) }
        XCTAssertEqual(kitchen?.kind, .kitchen)
    }

    func testRemovingADividerJoinsTheRoomsAndKeepsTheBiggerName() {
        var f = openPlan()
        let room = f.rooms[0]
        let made = f.splitRoom(room.id, from: Point2(3, 0), to: Point2(3, 5))!
        let bigName = f.rooms.max { f.area(of: $0) < f.area(of: $1) }!.name
        XCTAssertTrue(f.removeDivider(made.divider))
        XCTAssertEqual(f.rooms.count, 1)
        XCTAssertTrue(f.dividers.isEmpty)
        XCTAssertEqual(f.area(of: f.rooms[0]), 50, accuracy: 1e-6)
        XCTAssertEqual(f.rooms[0].name, bigName)
    }

    func testOpenPlanIsSplitByItsFixtures() {
        var f = openPlan()
        let names = f.splitOpenPlan()
        XCTAssertEqual(names, ["Kitchen", "Dining", "Living"])
        XCTAssertEqual(f.rooms.count, 3)
        XCTAssertEqual(f.dividers.count, 2)
        XCTAssertEqual(f.internalArea, 50, accuracy: 1e-6)
        XCTAssertEqual(Set(f.rooms.map(\.kind)), [.kitchen, .dining, .living])
        // A small room is left alone.
        var small = twoRooms()
        XCTAssertTrue(small.splitOpenPlan().isEmpty)
    }

    func testSplitCommandIsRead() {
        XCTAssertEqual(CommandParser.parse("split living into kitchen and dining"),
                       .split(room: "living", parts: 2, names: ["Kitchen", "Dining"]))
        XCTAssertEqual(CommandParser.parse("divide the living room in two"), .split(room: "living", parts: 2, names: []))
    }

    func testWideDoorsAreNotHinged() {
        XCTAssertEqual(Opening.sensibleKind(.door, width: 0.82), .door)
        XCTAssertEqual(Opening.sensibleKind(.door, width: 1.5), .doubleDoor)
        XCTAssertEqual(Opening.sensibleKind(.door, width: 2.8), .slidingDoor)
        XCTAssertEqual(Opening.sensibleKind(.window, width: 2.8), .window)
    }

    func testSectionIsNamedUnsizedAndOutOfTheInternalSize() {
        var f = openPlan()
        let before = f.internalArea
        let id = f.addSection(from: Point2(12, 0), to: Point2(15, 5), name: "Garage")!
        let section = f.rooms.first { $0.id == id }!
        XCTAssertTrue(section.isSection)
        XCTAssertFalse(section.showSize)
        XCTAssertEqual(section.kind, .garage)
        XCTAssertEqual(f.internalArea, before, accuracy: 1e-6)
        XCTAssertEqual(f.garageArea, 15, accuracy: 1e-6)
        // A void adds to nothing.
        _ = f.addSection(from: Point2(12, 6), to: Point2(14, 8), name: "Void")
        XCTAssertEqual(f.internalArea, before, accuracy: 1e-6)
        f.refreshApproximate()
        XCTAssertTrue(f.approximateRooms.isEmpty)
        XCTAssertEqual(CommandParser.parse("add a garage section under the stairs"), .section(name: "Garage"))
    }

    func testSmallRoomWithKitchenFittingsIsTheKitchen() {
        var f = Floor(name: "Ground")
        let pts = [Point2(0, 0), Point2(3, 0), Point2(3, 3), Point2(0, 3)]
        for i in pts.indices { _ = f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.01) }
        _ = f.addRoom(at: Point2(1.5, 1.5), kind: .living)
        f.icons.append(PlacedIcon(symbol: "refrigerator.fill", position: Point2(0.5, 0.5), width: 0.9, depth: 0.7))
        XCTAssertTrue(f.nameKitchens().isEmpty)
        XCTAssertEqual(f.rooms[0].kind, .kitchen)
        XCTAssertEqual(f.rooms[0].name, "Kitchen")
    }

    func testKitchenAtOneEndOfALivingRoomIsDividedOff() {
        var f = Floor(name: "Ground")
        let pts = [Point2(0, 0), Point2(7, 0), Point2(7, 3.4), Point2(0, 3.4)]
        for i in pts.indices { _ = f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.01) }
        _ = f.addRoom(at: Point2(3.5, 1.7), kind: .living)
        f.icons.append(PlacedIcon(symbol: "stove.fill", position: Point2(0.6, 0.5), width: 0.6, depth: 0.6))
        f.icons.append(PlacedIcon(symbol: "refrigerator.fill", position: Point2(1.4, 0.5), width: 0.9, depth: 0.7))
        XCTAssertEqual(f.tidyOpenPlan(), ["Kitchen", "Living"])
        XCTAssertEqual(f.rooms.count, 2)
        XCTAssertEqual(f.dividers.count, 1)
        let kitchen = f.rooms.first { Geometry.contains(f.polygon(of: $0), Point2(0.6, 0.5)) }
        XCTAssertEqual(kitchen?.kind, .kitchen)
        XCTAssertEqual(f.internalArea, 7 * 3.4, accuracy: 1e-6)
    }

    func testTypedNoteGoesToTheOpenRow() {
        let r = ConditionReport(kind: .ingoing, address: "1 Test St")
        let room = r.rooms.firstIndex { $0.name == "Lounge room" }!
        let row = r.rooms[room].items.firstIndex { $0.name.lowercased().contains("blind") }!
        // Nothing open: the words alone can't place it.
        if case .edit = ReportCommandParser.parse("Need to be replaced", in: r) { XCTFail("should not be placed") }
        // The blinds' bubble is open: the note and the answer go on that row.
        guard case .edit(let edit) = ReportCommandParser.parse("Need to be replaced", in: r, focusRoom: room, focusItem: row) else {
            return XCTFail("not placed")
        }
        XCTAssertEqual(edit.room, room)
        XCTAssertEqual(edit.item, row)
        XCTAssertEqual(edit.undamaged, .no)
        XCTAssertEqual(edit.comment, "Need to be replaced")
        // A row named in the words still wins over the open one.
        guard case .edit(let other) = ReportCommandParser.parse("kitchen oven dirty", in: r, focusRoom: room, focusItem: row) else {
            return XCTFail("not placed")
        }
        XCTAssertEqual(r.rooms[other.room ?? -1].name, "Kitchen")
    }

    func testAnswersAreReadFromTheComment() {
        let intact = FindingParser.infer(from: "Framed pictures hung on wall; wall surface appears intact")
        XCTAssertEqual(intact.undamaged, true)
        XCTAssertNil(intact.clean)
        XCTAssertEqual(FindingParser.infer(from: "No visible damage, clean").undamaged, true)
        XCTAssertEqual(FindingParser.infer(from: "No visible damage, clean").clean, true)
        XCTAssertEqual(FindingParser.infer(from: "Carpet stain near window").clean, false)
        XCTAssertEqual(FindingParser.infer(from: "Crack above the door frame").undamaged, false)
        XCTAssertEqual(FindingParser.infer(from: "Light not working").working, false)

        let text = #"[{"item": "walls/picture hooks", "clean": null, "undamaged": null, "working": true, "comment": "Wall surface appears intact", "uncertain": true}]"#
        let found = FindingParser.findings(from: text, room: "Lounge room", items: ["walls/picture hooks"], photoIndexes: [])
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].undamaged, true)
        XCTAssertNil(found[0].working)          // a wall is never "working"
        XCTAssertEqual(found[0].uncertain, false) // answered, so not unclear
        XCTAssertFalse(ConditionReport.asksWorking("walls/picture hooks"))
        XCTAssertFalse(ConditionReport.asksWorking("floor coverings"))
        XCTAssertTrue(ConditionReport.asksWorking("ceiling/light fittings"))
        XCTAssertTrue(ConditionReport.asksWorking("blinds/curtains"))
    }

    func testDeletingAWallBetweenRoomsMakesOneRoomThatMatchesTheWalls() {
        var f = twoRooms()
        let between = f.walls.first { w in
            let (a, b) = f.ends(of: w)!
            return a.x == 4 && b.x == 4
        }!
        f.deleteWall(between.id)
        // One room, and it is the bedroom (the bigger of the two).
        XCTAssertEqual(f.rooms.count, 1)
        XCTAssertEqual(f.rooms[0].kind, .bedroom)
        // Its outline is the enclosed area the walls now make.
        let faces = PlanTopology.faces(vertices: f.vertices, walls: f.walls)
        XCTAssertEqual(faces.count, 1)
        XCTAssertEqual(Set(f.rooms[0].vertexIDs), Set(faces[0]))
        let face = faces[0].compactMap { f.point($0) }
        // The size printed in the room, the room's area and the internal size all come from that outline.
        let size = f.size(of: f.rooms[0])!
        let extents = Geometry.orientedExtents(face)!
        XCTAssertEqual(size.length, extents.length, accuracy: 1e-9)
        XCTAssertEqual(size.width, extents.width, accuracy: 1e-9)
        XCTAssertEqual(size.length, 5, accuracy: 1e-9)
        XCTAssertEqual(size.width, 3, accuracy: 1e-9)
        XCTAssertEqual(f.area(of: f.rooms[0]), Geometry.area(face), accuracy: 1e-9)
        XCTAssertEqual(f.internalArea, 15, accuracy: 1e-9)
        // A typed size from before the change is not carried on to the new outline.
        XCTAssertNil(f.rooms[0].typedSize)
    }

    func testSetLengthStretchesAndStaysSquare() {
        var f = twoRooms()
        let top = f.walls.first { w in
            let (a, b) = f.ends(of: w)!
            return a.y == 0 && b.y == 0 && min(a.x, b.x) == 0
        }!
        XCTAssertTrue(f.setLength(ofWall: top.id, to: 4.5, keep: .keepStart))
        XCTAssertEqual(f.length(of: f.wall(top.id)!), 4.5, accuracy: 1e-9)
        // The bedroom grew by 0.5 m and is still a rectangle.
        let bed = f.rooms.first { $0.kind == .bedroom }!
        XCTAssertEqual(f.area(of: bed), 13.5, accuracy: 1e-9)
        // The room beyond moved along with it, unchanged in size.
        let wir = f.rooms.first { $0.kind == .wir }!
        XCTAssertEqual(f.area(of: wir), 3, accuracy: 1e-9)
        // Every wall is still horizontal or vertical.
        for w in f.walls {
            let (a, b) = f.ends(of: w)!
            XCTAssertTrue(abs(a.x - b.x) < 1e-9 || abs(a.y - b.y) < 1e-9)
        }
    }

    func testDoorStaysOnItsSideWhenWallStretches() {
        var f = twoRooms()
        let top = f.walls.first { w in
            let (a, b) = f.ends(of: w)!
            return a.y == 0 && b.y == 0 && min(a.x, b.x) == 0
        }!
        let doorID = f.addOpening(.door, near: Point2(1, 0))!
        let before = f.center(of: f.openings.first { $0.id == doorID }!)!
        f.setLength(ofWall: top.id, to: 5, keep: .keepStart)
        let after = f.center(of: f.openings.first { $0.id == doorID }!)!
        XCTAssertEqual(before.x, after.x, accuracy: 1e-9)
    }

    func testCalibrationScalesEverything() {
        var p = Project(floors: [twoRooms()])
        let floor = p.floors[0]
        let top = floor.walls.first { w in
            let (a, b) = floor.ends(of: w)!
            return a.y == 0 && b.y == 0 && min(a.x, b.x) == 0
        }!
        let s = p.calibrate(wall: top.id, on: floor.id, trueLength: 4.08)
        XCTAssertNotNil(s)
        XCTAssertEqual(p.floors[0].length(of: p.floors[0].wall(top.id)!), 4.08, accuracy: 1e-9)
        XCTAssertEqual(p.internalArea, 15 * 1.02 * 1.02, accuracy: 1e-9)
        // A typo is refused.
        XCTAssertNil(p.calibrate(wall: top.id, on: floor.id, trueLength: 40.8))
    }

    func testSplitAndDeleteWall() {
        var f = twoRooms()
        let w = f.walls[0]
        let (a, b) = f.ends(of: w)!
        let mid = f.splitWall(w.id, at: (a + b) / 2)
        XCTAssertNotNil(mid)
        XCTAssertEqual(f.walls.count, 8)
        // The room passing along the split wall now includes the new corner.
        XCTAssertTrue(f.rooms.contains { $0.vertexIDs.contains(mid!) })
        let countBefore = f.walls.count
        f.deleteWall(f.walls.last!.id)
        XCTAssertEqual(f.walls.count, countBefore - 1)
    }

    func testMillimetreParsing() {
        // Mirrors MetresField.parse in the app.
        func parse(_ s: String) -> Double? {
            let c = s.replacingOccurrences(of: ",", with: ".")
            guard let v = Double(c), v > 0 else { return nil }
            if !c.contains("."), v >= 100 { return v / 1000 }
            return v
        }
        XCTAssertEqual(parse("3420"), 3.42)
        XCTAssertEqual(parse("3,42"), 3.42)
        XCTAssertEqual(parse("3.42"), 3.42)
    }

    /// The Cremorne sample scan in samples/: every room within 2% of the measured truth.
    func testSampleScanRoomsWithinTwoPercent() throws {
        let here = URL(fileURLWithPath: #filePath)
        let samples = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("samples")
        let scanData = try Data(contentsOf: samples.appendingPathComponent("cremorne-roomplan.json"))
        let truthData = try Data(contentsOf: samples.appendingPathComponent("cremorne-truth.json"))
        let scan = try XCTUnwrap(ScanParser.parse(scanData))
        let floors = PlanBuilder.build(scan).floors
        XCTAssertEqual(floors.count, 1)
        let floor = floors[0]

        struct Truth: Decodable {
            struct R: Decodable { var id: String; var width: Double; var depth: Double; var area: Double }
            var rooms: [R]
            var totalArea: Double
        }
        let truth = try JSONDecoder().decode(Truth.self, from: truthData)
        XCTAssertEqual(floor.rooms.count, truth.rooms.count)

        var total = 0.0
        var unmatched = truth.rooms
        for room in floor.rooms {
            let size = try XCTUnwrap(floor.size(of: room))
            let area = floor.area(of: room)
            total += area
            // Match by area, the most distinctive single number here.
            let i = try XCTUnwrap(unmatched.indices.min { abs(unmatched[$0].area - area) < abs(unmatched[$1].area - area) })
            let t = unmatched.remove(at: i)
            let tl = max(t.width, t.depth), tw = min(t.width, t.depth)
            XCTAssertLessThan(abs(size.length - tl) / tl, 0.02, "\(t.id) length")
            XCTAssertLessThan(abs(size.width - tw) / tw, 0.02, "\(t.id) width")
        }
        XCTAssertEqual(total, truth.totalArea, accuracy: truth.totalArea * 0.01)
        // Rooms are named from the scan.
        XCTAssertEqual(floor.rooms.filter { $0.kind == .bedroom }.count, 3)
        XCTAssertTrue(floor.rooms.contains { $0.name == "Bed 1" })
    }

    /// Every wall in the sample pulled back 30 cm at both ends, so no corner meets.
    /// The gap closing must still find all ten rooms (check/mirror.py gives 142.2 m²).
    func testSampleScanWithGapsStillFindsRooms() throws {
        let here = URL(fileURLWithPath: #filePath)
        let samples = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("samples")
        var scan = try XCTUnwrap(ScanParser.parse(try Data(contentsOf: samples.appendingPathComponent("cremorne-roomplan.json"))))
        scan.surfaces = scan.surfaces.compactMap { s in
            guard s.kind == .wall else { return s }
            guard s.width > 0.9 else { return nil }
            var t = s
            t.width -= 0.6
            return t
        }
        let floor = try XCTUnwrap(PlanBuilder.build(scan).floors.first)
        XCTAssertEqual(floor.rooms.count, 10)
        XCTAssertEqual(floor.internalArea + floor.externalArea, 144.9, accuracy: 144.9 * 0.04)
    }
}

final class CommandParserTests: XCTestCase {
    func testParsesTheSuggestions() {
        XCTAssertEqual(CommandParser.parse("rename Bed 3 to Study"), .rename(room: "Bed 3", to: "Study"))
        XCTAssertEqual(CommandParser.parse("make Living 5.2 m wide"), .setWidth(room: "living", metres: 5.2))
        XCTAssertEqual(CommandParser.parse("set kitchen 3400mm deep"), .setDepth(room: "kitchen", metres: 3.4))
        XCTAssertEqual(CommandParser.parse("make kitchen 4 x 5"), .setSize(room: "kitchen", width: 4, depth: 5))
        XCTAssertEqual(CommandParser.parse("hide furniture"), .toggle(.furniture, on: false))
        XCTAssertEqual(CommandParser.parse("show internal size"), .toggle(.internalSize, on: true))
        XCTAssertEqual(CommandParser.parse("black and white"), .template(.mono))
        XCTAssertEqual(CommandParser.parse("3D"), .template(.iso3D))
        XCTAssertEqual(CommandParser.parse("delete the bed 2 door"), .deleteDoor(room: "bed 2"))
        XCTAssertEqual(CommandParser.parse("export"), .export)
        XCTAssertEqual(CommandParser.parse("walk through"), .walkthrough)
        XCTAssertEqual(CommandParser.parse("blah"), .unknown)
    }

    func testParsesAddingAndRemovingThings() {
        XCTAssertEqual(CommandParser.parse("add two cars in the garage"), .addItems(count: 2, item: "car", room: "garage"))
        XCTAssertEqual(CommandParser.parse("put a couch into living"), .addItems(count: 1, item: "sofa", room: "living"))
        XCTAssertEqual(CommandParser.parse("add 3 chairs to the kitchen"), .addItems(count: 3, item: "chair", room: "kitchen"))
        XCTAssertEqual(CommandParser.parse("add bed in bed 3"), .addItems(count: 1, item: "bed", room: "bed 3"))
        XCTAssertEqual(CommandParser.parse("remove the cars"), .removeItems(item: "car", room: nil))
        XCTAssertEqual(CommandParser.parse("take out all the beds from bed 2"), .removeItems(item: "bed", room: "bed 2"))
        XCTAssertEqual(CommandParser.parse("add site plan"), .siteOn)
        XCTAssertEqual(CommandParser.parse("hide the site plan"), .siteOff)
        // These still mean what they did.
        XCTAssertEqual(CommandParser.parse("remove furniture"), .toggle(.furniture, on: false))
        XCTAssertEqual(CommandParser.parse("delete the bed 2 door"), .deleteDoor(room: "bed 2"))
        XCTAssertEqual(CommandParser.parse("add two elephants in the garage"), .unknownItem(count: 2, word: "elephants", room: "garage"))
        XCTAssertEqual(CommandParser.suggestions.first, "add two cars in the garage")
    }

    func testAddingCarsPutsThemInsideTheGarage() {
        var f = Floor(name: "Test")
        f.addWall(from: Point2(0, 0), to: Point2(5.4, 0))
        f.addWall(from: Point2(5.4, 0), to: Point2(5.4, 6))
        f.addWall(from: Point2(5.4, 6), to: Point2(0, 6))
        f.addWall(from: Point2(0, 6), to: Point2(0, 0))
        let id = try! XCTUnwrap(f.addRoom(at: Point2(2, 3), kind: .garage))
        XCTAssertEqual(f.addItems("car", count: 2, in: id), 2)
        let poly = f.polygon(of: f.rooms[0])
        let cars = f.icons.filter { $0.symbol == "car.fill" }
        XCTAssertEqual(cars.count, 2)
        for car in cars {
            XCTAssertTrue(Geometry.contains(poly, car.position))
            XCTAssertLessThanOrEqual(car.position.x + car.width / 2, 5.4)
        }
        // Side by side, not on top of each other.
        XCTAssertGreaterThan(abs(cars[0].position.x - cars[1].position.x), 1.9)
        XCTAssertEqual(f.removeItems("car", in: id), 2)
        XCTAssertTrue(f.icons.isEmpty)
    }

    func testResizingARoomMovesWhatIsBeyondIt() {
        var f = Floor(name: "Test")
        f.addWall(from: Point2(0, 0), to: Point2(4, 0))
        f.addWall(from: Point2(4, 0), to: Point2(4, 3))
        f.addWall(from: Point2(4, 3), to: Point2(0, 3))
        f.addWall(from: Point2(0, 3), to: Point2(0, 0))
        f.addWall(from: Point2(4, 0), to: Point2(5, 0))
        f.addWall(from: Point2(5, 0), to: Point2(5, 3))
        f.addWall(from: Point2(5, 3), to: Point2(4, 3))
        f.addRoom(at: Point2(2, 1.5), kind: .living)
        f.addRoom(at: Point2(4.5, 1.5), kind: .wir)
        f.renumberRooms()
        let living = try! XCTUnwrap(CommandParser.findRoom("the living room", in: f))
        XCTAssertTrue(f.setRoomExtent(living.id, horizontal: true, to: 5.2))
        let size = f.size(of: f.rooms.first { $0.id == living.id }!)!
        XCTAssertEqual(size.length, 5.2, accuracy: 1e-9)
        XCTAssertEqual(f.area(of: f.rooms.first { $0.kind == .wir }!), 3, accuracy: 1e-9)
        XCTAssertTrue(f.setRoomExtent(living.id, horizontal: false, to: 3.5))
        XCTAssertEqual(f.area(of: f.rooms.first { $0.id == living.id }!), 5.2 * 3.5, accuracy: 1e-9)
    }

    func testForgivesEverydayWordsAndTypos() {
        XCTAssertEqual(CommandParser.normalise("add a couple of vehicles in the lounge room"), "add two cars in the living")
        XCTAssertEqual(CommandParser.parse("add a couple of vehicles in the garge"), .addItems(count: 2, item: "car", room: "garge"))
        XCTAssertEqual(CommandParser.parse("add 2 chiars in kitchen"), .addItems(count: 2, item: "chair", room: "kitchen"))
        XCTAssertEqual(CommandParser.parse("put a jacuzzi in the bathroom"), .unknownItem(count: 1, word: "jacuzzi", room: "bath"))
        XCTAssertEqual(CommandParser.parse("hide furniture"), .toggle(.furniture, on: false))
        XCTAssertEqual(CommandParser.parse("remove room sizes"), .toggle(.roomSizes, on: false))
        XCTAssertEqual(CommandParser.parse("remove site plan"), .siteOff)
        XCTAssertEqual(CommandParser.parse("delete bed 2 door"), .deleteDoor(room: "bed 2"))
        XCTAssertEqual(CommandParser.distance("chiars", "chairs"), 1)
        XCTAssertEqual(CommandParser.nearestItems("jacuzzi").count, 3)
    }

    func testFindsRoomsDespiteTypos() {
        var f = Floor(name: "Test")
        f.addWall(from: Point2(0, 0), to: Point2(6, 0))
        f.addWall(from: Point2(6, 0), to: Point2(6, 6))
        f.addWall(from: Point2(6, 6), to: Point2(0, 6))
        f.addWall(from: Point2(0, 6), to: Point2(0, 0))
        f.addRoom(at: Point2(3, 3), kind: .garage)
        f.rooms[0].name = "Garage"
        XCTAssertEqual(CommandParser.findRoom("garge", in: f)?.name, "Garage")
        XCTAssertEqual(CommandParser.findRoom("the garage", in: f)?.name, "Garage")
        XCTAssertNil(CommandParser.findRoom("games room", in: f))
    }

    func testOlderHomesGetSheetDefaults() throws {
        let data = try JSONEncoder().encode(Project(addressLine1: "1 Test St"))
        var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["orientation", "northStyle", "showDisclaimer"] { json.removeValue(forKey: key) }
        let old = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.orientation, .landscape)
        XCTAssertEqual(old.northStyle, .arrow)
        XCTAssertTrue(old.showDisclaimer)
    }

    // MARK: Gaps

    func testJoiningEndsOfAUShapeMakesAMeasuredRoom() {
        var f = Floor(name: "Test")
        f.addWall(from: Point2(0, 0), to: Point2(4, 0))
        f.addWall(from: Point2(4, 0), to: Point2(4, 3))
        f.addWall(from: Point2(0, 0), to: Point2(0, 3))
        XCTAssertEqual(f.looseEnds.count, 2)
        XCTAssertEqual(f.openEnds.count, 2)
        XCTAssertFalse(f.isMeasured)
        XCTAssertNotNil(f.measureProblem)
        let ends = f.looseEnds
        XCTAssertTrue(f.joinEnds(ends[0].vertexID, ends[1].vertexID))
        XCTAssertEqual(f.rooms.count, 1)
        XCTAssertEqual(f.area(of: f.rooms[0]), 12, accuracy: 1e-9)
        let size = f.size(of: f.rooms[0])!
        XCTAssertEqual(size.length, 4, accuracy: 1e-9)
        XCTAssertEqual(size.width, 3, accuracy: 1e-9)
        XCTAssertTrue(f.isMeasured)
        XCTAssertEqual(f.assumedWallCount, 1)
        // Typing its length confirms the filled-in wall.
        let assumed = f.walls.first { $0.isAssumed }!
        f.setLength(ofWall: assumed.id, to: 4)
        XCTAssertEqual(f.assumedWallCount, 0)
    }

    func testJoiningEndsThatMeetAtACornerRunsBothWallsOn() {
        var f = Floor(name: "Test")
        f.addWall(from: Point2(0, 0), to: Point2(4, 0))
        f.addWall(from: Point2(4, 0), to: Point2(4, 2))
        f.addWall(from: Point2(0, 0), to: Point2(0, 3))
        f.addWall(from: Point2(0, 3), to: Point2(3, 3))
        let ends = f.looseEnds
        XCTAssertEqual(ends.count, 2)
        XCTAssertTrue(f.joinEnds(ends[0].vertexID, ends[1].vertexID))
        XCTAssertEqual(f.walls.count, 4)
        XCTAssertEqual(f.rooms.count, 1)
        XCTAssertEqual(f.area(of: f.rooms[0]), 12, accuracy: 1e-9)
        XCTAssertTrue(f.isMeasured)
    }

    func testAutoCloseRunsAWallOnToTheWallAhead() {
        var f = Floor(name: "Test")
        f.addWall(from: Point2(0, 0), to: Point2(6, 0))
        f.addWall(from: Point2(6, 0), to: Point2(6, 3))
        f.addWall(from: Point2(6, 3), to: Point2(0, 3))
        f.addWall(from: Point2(0, 3), to: Point2(0, 0))
        // A dividing wall that stops 1.5 m short of the far side.
        f.addWall(from: Point2(3, 0), to: Point2(3, 1.5))
        f.adoptNewRooms()
        XCTAssertEqual(f.rooms.count, 1)
        // The stub ends inside the room, so it is not a gap.
        XCTAssertTrue(f.isMeasured)
        XCTAssertTrue(f.extendEnd(f.looseEnds[0].vertexID, maxGap: 6))
        f.adoptNewRooms()
        XCTAssertTrue(f.looseEnds.isEmpty)
    }

    func testAutoCloseClosesAnOpenBox() {
        var f = Floor(name: "Test")
        f.addWall(from: Point2(0, 0), to: Point2(5, 0))
        f.addWall(from: Point2(5, 0), to: Point2(5, 4))
        f.addWall(from: Point2(0, 0), to: Point2(0, 4))
        f.addWall(from: Point2(0, 4), to: Point2(2, 4))
        XCTAssertGreaterThan(f.autoClose(maxGap: 6), 0)
        XCTAssertTrue(f.isMeasured)
        XCTAssertEqual(f.rooms.count, 1)
        XCTAssertEqual(f.area(of: f.rooms[0]), 20, accuracy: 1e-6)
    }

    /// Two rooms side by side, with the far wall of the second never scanned: the app finishes the
    /// plan itself, every room has a size, and only the room it guessed a wall for is approximate.
    func testPlanCompletesItselfAndFlagsApproximateRooms() {
        var f = Floor(name: "Test")
        // Room A, fully scanned: 4 x 3.
        f.addWall(from: Point2(0, 0), to: Point2(4, 0))
        f.addWall(from: Point2(4, 0), to: Point2(4, 3))
        f.addWall(from: Point2(4, 3), to: Point2(0, 3))
        f.addWall(from: Point2(0, 3), to: Point2(0, 0))
        // Room B: top and bottom walls only, its right-hand wall is missing.
        f.addWall(from: Point2(4, 0), to: Point2(7, 0))
        f.addWall(from: Point2(4, 3), to: Point2(7, 3))
        XCTAssertFalse(f.isMeasured)

        XCTAssertTrue(f.completePlan())
        XCTAssertTrue(f.isMeasured)
        XCTAssertEqual(f.rooms.count, 2)
        for room in f.rooms { XCTAssertNotNil(f.size(of: room)) }
        let approx = f.approximateRooms
        XCTAssertEqual(approx.count, 1)
        let b = approx[0]
        XCTAssertEqual(f.area(of: b), 9, accuracy: 0.01)
        let a = f.rooms.first { $0.id != b.id }!
        XCTAssertFalse(a.isApproximate)
        XCTAssertEqual(f.area(of: a), 12, accuracy: 0.01)

        // Typing the room's size makes it a measurement, not a guess.
        XCTAssertTrue(f.setRoomExtent(b.id, horizontal: true, to: 3.5))
        f.confirmRoom(b.id)
        XCTAssertTrue(f.approximateRooms.isEmpty)
        XCTAssertEqual(f.area(of: f.rooms.first { $0.id == b.id }!), 10.5, accuracy: 0.01)
        // Running it again changes nothing.
        XCTAssertFalse(f.completePlan())
    }

    func testApproximateSurvivesSavingAndOldHomesLoad() throws {
        var room = Room(name: "Deck", kind: .deck, vertexIDs: [])
        room.isApproximate = true
        let data = try JSONEncoder().encode(room)
        XCTAssertTrue(try JSONDecoder().decode(Room.self, from: data).isApproximate)
        // A room saved before the flag existed.
        let old = #"{"id":"\#(UUID().uuidString)","name":"Bed","kind":"bedroom","vertexIDs":[],"showSize":true,"labelOffset":{"x":0,"y":0}}"#
        XCTAssertFalse(try JSONDecoder().decode(Room.self, from: Data(old.utf8)).isApproximate)
    }

    // MARK: Site plan drawing

    func testSiteImageMappingRoundTrips() {
        // A 1000 × 800 px photo at 5 cm a pixel, centred at (10, 20), turned a quarter turn clockwise.
        let m = SiteImageMapping(width: 1000, height: 800, metresPerPixel: 0.05, center: Point2(10, 20), rotation: .pi / 2)
        let middle = m.plan(px: 500, py: 400)
        XCTAssertEqual(middle.x, 10, accuracy: 1e-9)
        XCTAssertEqual(middle.y, 20, accuracy: 1e-9)
        // 100 px to the right of centre is 5 m; a quarter turn clockwise on the page points it down.
        let right = m.plan(px: 600, py: 400)
        XCTAssertEqual(right.x, 10, accuracy: 1e-9)
        XCTAssertEqual(right.y, 25, accuracy: 1e-9)
        let back = m.pixel(of: right)
        XCTAssertEqual(back.x, 600, accuracy: 1e-6)
        XCTAssertEqual(back.y, 400, accuracy: 1e-6)
    }

    func testSimplifyKeepsCornersAndDropsStairSteps() {
        // A 10 × 6 rectangle with extra points along each side.
        var ring: [Point2] = []
        for x in 0..<10 { ring.append(Point2(Double(x), 0)) }
        for y in 0..<6 { ring.append(Point2(10, Double(y))) }
        for x in 0..<10 { ring.append(Point2(10 - Double(x), 6)) }
        for y in 0..<6 { ring.append(Point2(0, 6 - Double(y))) }
        let simple = SiteGeometry.simplify(ring, tolerance: 0.1)
        XCTAssertEqual(simple.count, 4)
        XCTAssertEqual(Geometry.area(simple), 60, accuracy: 1e-9)
    }

    func testGridRegionOutline() {
        // An L-shaped block of class 5 in an 8 × 8 grid: 4 × 2 on top of 2 × 3.
        var grid = ClassGrid(width: 8, height: 8, fill: 1)
        for y in 1..<3 { for x in 1..<5 { grid[x, y] = 5 } }
        for y in 3..<6 { for x in 1..<3 { grid[x, y] = 5 } }
        let regions = grid.regions(of: [5])
        XCTAssertEqual(regions.count, 1)
        XCTAssertEqual(regions[0].cells.count, 14)
        let ring = grid.outline(of: regions[0])
        XCTAssertEqual(ring.count, 6)
        XCTAssertEqual(Geometry.area(ring), 14, accuracy: 1e-9)
        // A lone speck is smoothed away.
        var speck = ClassGrid(width: 5, height: 5, fill: 1)
        speck[2, 2] = 5
        XCTAssertEqual(speck.smoothed()[2, 2], 1)
    }

    func testDefaultLotAndFeatureDecoding() throws {
        let site = SitePlan(source: .satellite)
        let lot = try XCTUnwrap(site.lot(houseBounds: (min: Point2(0, 0), max: Point2(10, 20))))
        // Padded by 60% of the house on every side.
        XCTAssertEqual(Geometry.area(lot), 22 * 44, accuracy: 1e-9)
        // A site saved before features existed still loads.
        let old = #"{"source":"photo","metresPerPixel":0.1,"center":{"x":1,"y":2},"rotation":0,"boundary":[],"showOnPlan":true}"#
        let decoded = try JSONDecoder().decode(SitePlan.self, from: Data(old.utf8))
        XCTAssertTrue(decoded.features.isEmpty)
        XCTAssertEqual(decoded.source, .photo)
    }

    // MARK: Condition report

    func testConditionReportTemplateMatchesSchedule2() {
        let r = ConditionReport(kind: .ingoing, address: "1 Test St")
        XCTAssertEqual(r.rooms.map(\.name), ["Entrance / hall", "Lounge room", "Dining room", "Kitchen", "Bedroom 1", "Ensuite",
                                             "Bedroom 2", "Bedroom 3", "Bathroom", "Laundry", "Security / safety", "General"])
        XCTAssertEqual(r.rooms[3].items.count, 16)
        XCTAssertTrue(r.rooms[11].items.contains { $0.name == "swimming pool fence/gate" })
        XCTAssertEqual(ConditionReport.questionSections.count, 6)
        XCTAssertEqual(r.questions.filter { $0.section == "Smoke alarms" }.count, 4)
        // Nothing is answered for the agent.
        XCTAssertEqual(r.checkedCount, 0)
        XCTAssertTrue(r.questions.allSatisfy { $0.answer == .unset })
        XCTAssertEqual(r.summary, "Nothing marked")
    }

    func testConditionReportRoundTripAndFindings() throws {
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        let findings = [
            InspectionFinding(room: "Kitchen", item: "oven/griller", clean: false, undamaged: true, working: true,
                              comment: "Grease on oven door glass", frameIndex: 7, box: [0.2, 0.3, 0.4, 0.2]),
            InspectionFinding(room: "entrance/hall", item: "Floor coverings", undamaged: false, comment: "Carpet stain near window"),
            InspectionFinding(room: "Cellar", item: "walls", clean: true),
        ]
        let matched = r.apply(findings) { index in ReportPhoto(fileName: "frame-\(index).jpg", time: 14, phase: .start) }
        XCTAssertEqual(matched, 2)
        let oven = try XCTUnwrap(r.rooms[3].items.first { $0.name == "oven/griller" })
        XCTAssertEqual(oven.start.clean, .no)
        XCTAssertEqual(oven.start.working, .yes)
        XCTAssertEqual(oven.photos.first?.timeLabel, "0:14")
        XCTAssertEqual(oven.end, ItemState())
        XCTAssertEqual(r.attentionCount, 2)
        XCTAssertEqual(r.summary, "2 items to check")

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try encoder.encode(r)
        var back = try decoder.decode(ConditionReport.self, from: data)
        back.createdAt = r.createdAt
        back.updatedAt = r.updatedAt
        XCTAssertEqual(back, r)

        // The server's reply decodes with fields left out.
        let json = #"{"room":"Bathroom","item":"shower/screen/taps","clean":false,"comment":"Mould on silicone"}"#
        let f = try JSONDecoder().decode(InspectionFinding.self, from: Data(json.utf8))
        XCTAssertNil(f.undamaged)
        XCTAssertNil(f.box)
    }

    func testReadingTheVideoLaterKeepsHandFilledRows() {
        var report = ConditionReport(kind: .ingoing, address: "1 Test St")
        let room = report.rooms[0].name
        let first = report.rooms[0].items[0], second = report.rooms[0].items[1]
        // The agent answered the first row by hand while offline.
        report.rooms[0].items[0].start = ItemState(clean: .no, undamaged: .yes, working: .unset, comment: "Scuffed")
        let findings = [
            InspectionFinding(room: room, item: first.name, clean: true, undamaged: true),
            InspectionFinding(room: room, item: second.name, clean: true, undamaged: false, comment: "Chip in the paint"),
        ]
        let matched = report.apply(findings, keepFilled: true)
        XCTAssertEqual(matched, 1)
        XCTAssertEqual(report.rooms[0].items[0].start.clean, .no)
        XCTAssertEqual(report.rooms[0].items[0].start.comment, "Scuffed")
        XCTAssertEqual(report.rooms[0].items[1].start.undamaged, .no)
        XCTAssertEqual(report.rooms[0].items[1].start.comment, "Chip in the paint")
    }

    func testMergingALaterReadingKeepsWhatWasTypedMeanwhile() {
        var before = ConditionReport(kind: .ingoing, address: "1 Test St")
        before.analysisPending = "Waiting for internet"
        let room = before.rooms[0].name
        let a = before.rooms[0].items[0], b = before.rooms[0].items[1]
        // The video is read: both rows get answers.
        var filled = before
        filled.apply([
            InspectionFinding(room: room, item: a.name, clean: true),
            InspectionFinding(room: room, item: b.name, clean: false, comment: "Mark on wall"),
        ], keepFilled: true)
        filled.analysis = "claude"
        filled.analysisPending = nil
        // Meanwhile the agent answered the first row and wrote a general comment.
        var current = before
        current.rooms[0].items[0].start = ItemState(clean: .no, undamaged: .unset, working: .unset, comment: "Dusty")
        current.additionalComments = "Keys with the neighbour"
        let merged = ConditionReport.merging(filled, onto: current, since: before)
        XCTAssertEqual(merged.rooms[0].items[0].start.clean, .no)
        XCTAssertEqual(merged.rooms[0].items[0].start.comment, "Dusty")
        XCTAssertEqual(merged.rooms[0].items[1].start.clean, .no)
        XCTAssertEqual(merged.rooms[0].items[1].start.comment, "Mark on wall")
        XCTAssertEqual(merged.additionalComments, "Keys with the neighbour")
        XCTAssertEqual(merged.analysis, "claude")
        XCTAssertNil(merged.analysisPending)
    }

    func testOutgoingKeepsStartAndFillsEnd() {
        var ingoing = ConditionReport(kind: .ingoing, address: "1 Test St")
        ingoing.rooms[0].items[1].start = ItemState(clean: .yes, undamaged: .yes, working: .yes, comment: "3 picture hooks")
        ingoing.rooms[0].items[1].photos = [ReportPhoto(fileName: "a.jpg", phase: .start)]
        var out = ConditionReport.outgoing(from: ingoing)
        XCTAssertEqual(out.kind, .outgoing)
        XCTAssertEqual(out.comparedWith, ingoing.id)
        XCTAssertEqual(out.rooms[0].items[1].start.comment, "3 picture hooks")
        XCTAssertEqual(out.rooms[0].items[1].photos.count, 1)
        out.apply([InspectionFinding(room: "Entrance / hall", item: "walls/picture hooks", undamaged: false, comment: "Hole in wall")])
        XCTAssertEqual(out.rooms[0].items[1].end.undamaged, .no)
        XCTAssertEqual(out.rooms[0].items[1].start.undamaged, .yes)
        XCTAssertEqual(out.attentionCount, 1)
    }

    func testCuesOneAtATimeWithHold() {
        var picker = CuePicker()
        let fine = FrameReading(brightness: 0.5, sharpness: 0.01, contrast: 0.3, rotation: 0.2, change: 0.02, room: "Kitchen", secondsInRoom: 1)
        XCTAssertEqual(picker.update(fine, time: 0), .none)
        var dark = fine
        dark.brightness = 0.05
        XCTAssertEqual(picker.update(dark, time: 1), .lights)
        // Still held a second later even though the room is bright again.
        XCTAssertEqual(picker.update(fine, time: 2), .lights)
        XCTAssertEqual(picker.update(fine, time: 4.5), .none)
        // Damage interrupts at once.
        var fast = fine
        fast.rotation = 2
        XCTAssertEqual(picker.update(fast, time: 5), .slow)
        var damage = fine
        damage.possibleDamage = true
        XCTAssertEqual(picker.update(damage, time: 5.5), .damage)
        // A hazy, flat, steady picture asks for a lens wipe.
        let hazy = FrameReading(brightness: 0.5, sharpness: 0.0001, contrast: 0.05, rotation: 0.1, change: 0.01)
        XCTAssertEqual(CuePicker.wanted(hazy, alreadyPrompted: []), .lens)
        // The kitchen prompt comes once.
        var kitchen = fine
        kitchen.secondsInRoom = 6
        XCTAssertEqual(CuePicker.wanted(kitchen, alreadyPrompted: []), .cupboards)
        XCTAssertEqual(CuePicker.wanted(kitchen, alreadyPrompted: ["Kitchen"]), .none)
    }

    func testModelReplyParsing() {
        let items = ["walls/picture hooks", "floor coverings", "lights/power points"]
        let reply = """
        Here is what I can see:
        ```json
        [
          {"item": "Walls/picture hooks", "clean": true, "undamaged": false, "working": null, "comment": "Scuff mark near door", "frameIndex": 2, "box": [0.1, 0.2, 0.3, 0.4]},
          {"item": "floor coverings", "clean": null, "undamaged": null, "working": null, "comment": null},
          {"item": "swimming pool", "clean": true},
          {"item": "walls/picture hooks", "clean": false},
          {"item": "lights/power points", "working": "yes", "frameIndex": 9, "box": [0.1, 0.2, 0.3, 0.4]}
        ]
        ```
        """
        let found = FindingParser.findings(from: reply, room: "Kitchen", items: items, photoIndexes: [14, 17, 21])
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found[0].item, "walls/picture hooks")
        XCTAssertEqual(found[0].clean, true)
        XCTAssertEqual(found[0].undamaged, false)
        XCTAssertNil(found[0].working)
        XCTAssertEqual(found[0].comment, "Scuff mark near door")
        // "Photo 2" is the second photo sent, which is key frame 17.
        XCTAssertEqual(found[0].frameIndex, 17)
        XCTAssertEqual(found[0].box ?? [], [0.1, 0.2, 0.3, 0.4])
        XCTAssertEqual(found[1].working, true)
        // A photo number that was never sent is ignored, and so is its box.
        XCTAssertNil(found[1].frameIndex)
        XCTAssertNil(found[1].box)
        XCTAssertTrue(FindingParser.findings(from: "Sorry, I can't tell.", room: "Kitchen", items: items, photoIndexes: []).isEmpty)
        XCTAssertTrue(FindingParser.findings(from: "[{\"item\": 3}, 7", room: "Kitchen", items: items, photoIndexes: []).isEmpty)

        let live = FindingParser.live(from: "{\"damage\": true, \"what\": \"crack in tile\", \"box\": [0.4, 0.4, 0.2, 0.2]}")
        XCTAssertEqual(live?.damage, true)
        XCTAssertEqual(live?.what, "crack in tile")
        XCTAssertEqual(live?.box ?? [], [0.4, 0.4, 0.2, 0.2])
        // A box that runs off the picture is dropped rather than drawn.
        XCTAssertNil(FindingParser.live(from: "{\"damage\": false, \"what\": \"\", \"box\": [2, 0, 1, 1]}")?.box)
        XCTAssertNil(FindingParser.live(from: "no"))
    }

    func testFramesLandInTheRoomTheCameraStoodIn() {
        var f = twoRooms()
        if let i = f.rooms.firstIndex(where: { $0.kind == .bedroom }) { f.rooms[i].name = "Bedroom 3" }
        let poses = [RoomLocator.Pose(time: 0, x: 2, y: 1.5), RoomLocator.Pose(time: 10, x: 4.5, y: 1.5)]
        XCTAssertEqual(RoomLocator.pose(at: 1, in: poses)?.x, 2)
        XCTAssertEqual(RoomLocator.pose(at: 9, in: poses)?.x, 4.5)
        XCTAssertNil(RoomLocator.pose(at: 5, in: poses))

        XCTAssertEqual(RoomLocator.planRoom(at: Point2(2, 1.5), floors: [f])?.room.kind, .bedroom)
        XCTAssertEqual(RoomLocator.planRoom(at: Point2(4.5, 1.5), floors: [f])?.room.kind, .wir)
        // Just outside the wall still counts as the nearest room; far away counts as none.
        XCTAssertEqual(RoomLocator.planRoom(at: Point2(-0.5, 1.5), floors: [f])?.room.kind, .bedroom)
        XCTAssertNil(RoomLocator.planRoom(at: Point2(-5, 1.5), floors: [f]))

        let bed = f.rooms.first { $0.kind == .bedroom }!
        XCTAssertEqual(RoomLocator.reportRoom(for: bed).name, "Bedroom 3")
        XCTAssertEqual(RoomLocator.reportRoom(for: f.rooms.first { $0.kind == .wir }!).name, "Bedroom 1")

        // A quarter turn about the origin, then a shift.
        let t = PlanTransform(angle: .pi / 2, pivot: .zero, shift: Point2(-1, 0))
        let p = t.apply(Point2(1, 0))
        XCTAssertEqual(p.x, 1, accuracy: 1e-9)
        XCTAssertEqual(p.y, 1, accuracy: 1e-9)
    }

    func testReportGainsRoomsFromThePlan() {
        var report = ConditionReport(kind: .ingoing, address: "1 Test St")
        let before = report.rooms.count
        report.ensureRoom(named: "Study", like: "Lounge room")
        report.ensureRoom(named: "Study", like: "Lounge room")
        XCTAssertEqual(report.rooms.count, before + 1)
        let study = report.rooms.first { $0.name == "Study" }!
        let lounge = report.rooms.first { $0.name == "Lounge room" }!
        XCTAssertEqual(study.items.map(\.name), lounge.items.map(\.name))
        // A room the form already has is left alone.
        report.ensureRoom(named: "Kitchen", like: "Kitchen")
        XCTAssertEqual(report.rooms.count, before + 1)
    }

    // MARK: Walk-through pins

    /// A phone held upright at chest height, looking along +x. The sensor's right points at the floor
    /// and its up points to the viewer's right (+z).
    private func uprightCamera(time: Double = 0, at p: Vec3 = Vec3(2, 1.5, 1.5)) -> CameraSample {
        CameraSample(time: time, position: p, right: Vec3(0, -1, 0), up: Vec3(0, 0, 1), back: Vec3(-1, 0, 0))
    }

    private let lens = CameraIntrinsics(fx: 1500, fy: 1500, cx: 960, cy: 720, width: 1920, height: 1440)

    func testTapLandsOnTheWallAndComesBackToTheSameSpot() {
        let cam = uprightCamera()
        let wall = TrackWall(ax: 4, az: 0, bx: 4, bz: 3, bottom: 0, top: 2.7)
        let centre = PinGeometry.ray(through: Point2(0.5, 0.5), camera: cam, intrinsics: lens)
        XCTAssertEqual(centre.direction.x, 1, accuracy: 1e-9)
        let hit = PinGeometry.hit(origin: centre.origin, direction: centre.direction, walls: [wall], floors: [0])
        XCTAssertEqual(hit.x, 4, accuracy: 1e-9)
        XCTAssertEqual(hit.y, 1.5, accuracy: 1e-9)
        XCTAssertEqual(hit.z, 1.5, accuracy: 1e-9)

        // A tap towards the right of the screen lands further along +z, and projects back where it was tapped.
        let tap = Point2(0.9, 0.3)
        let r = PinGeometry.ray(through: tap, camera: cam, intrinsics: lens)
        let spot = PinGeometry.hit(origin: r.origin, direction: r.direction, walls: [wall], floors: [0])
        XCTAssertEqual(spot.x, 4, accuracy: 1e-9)
        XCTAssertGreaterThan(spot.z, 1.5)
        XCTAssertGreaterThan(spot.y, 1.5)
        let back = PinGeometry.project(spot, camera: cam, intrinsics: lens)!
        XCTAssertEqual(back.x, tap.x, accuracy: 1e-9)
        XCTAssertEqual(back.y, tap.y, accuracy: 1e-9)

        // From a step to the side the same spot shows somewhere else, and not at all from behind.
        let moved = PinGeometry.project(spot, camera: uprightCamera(at: Vec3(2, 1.5, 2.2)), intrinsics: lens)!
        XCTAssertLessThan(moved.x, tap.x)
        XCTAssertNil(PinGeometry.project(spot, camera: uprightCamera(at: Vec3(5, 1.5, 1.5)), intrinsics: lens))
    }

    func testTapOnTheFloorAndIntoTheOpen() {
        let cam = uprightCamera()
        // Low on the screen with no wall in the way: the floor.
        let down = PinGeometry.ray(through: Point2(0.5, 0.9), camera: cam, intrinsics: lens)
        let floor = PinGeometry.hit(origin: down.origin, direction: down.direction, walls: [], floors: [0])
        XCTAssertEqual(floor.y, 0, accuracy: 1e-9)
        XCTAssertEqual(floor.x, 2 + 1.5 / 0.512, accuracy: 1e-6)
        // Straight ahead with nothing there: two metres out.
        let ahead = PinGeometry.ray(through: Point2(0.5, 0.5), camera: cam, intrinsics: lens)
        let open = PinGeometry.hit(origin: ahead.origin, direction: ahead.direction, walls: [], floors: [0])
        XCTAssertEqual(open.x, 4, accuracy: 1e-9)
        // A wall further than eight metres away counts as nothing there.
        let far = TrackWall(ax: 20, az: 0, bx: 20, bz: 3, bottom: 0, top: 2.7)
        XCTAssertEqual(PinGeometry.hit(origin: ahead.origin, direction: ahead.direction, walls: [far], floors: [0]).x, 4, accuracy: 1e-9)
        // The floor under the camera is the highest one below it.
        XCTAssertEqual(PinGeometry.floor(below: 4.4, floors: [0, 2.9]), 2.9)
        XCTAssertEqual(PinGeometry.floor(below: 1.4, floors: [0, 2.9]), 0)
    }

    func testCameraIsBlendedBetweenRecordedMoments() {
        let a = uprightCamera(time: 0, at: Vec3(0, 1.5, 0))
        // A quarter turn to the right by one second later.
        let b = CameraSample(time: 1, position: Vec3(2, 1.5, 0), right: Vec3(0, -1, 0), up: Vec3(-1, 0, 0), back: Vec3(0, 0, -1))
        let mid = PinGeometry.camera(at: 0.5, in: [a, b])!
        XCTAssertEqual(mid.position.x, 1, accuracy: 1e-9)
        XCTAssertEqual(mid.back.length, 1, accuracy: 1e-9)
        XCTAssertEqual(mid.back.dot(mid.right), 0, accuracy: 1e-9)
        XCTAssertEqual(mid.back.dot(mid.up), 0, accuracy: 1e-9)
        XCTAssertEqual(mid.right.cross(mid.up).dot(mid.back), 1, accuracy: 1e-9)
        XCTAssertNotNil(PinGeometry.camera(at: 1.5, in: [a, b]))
        XCTAssertNil(PinGeometry.camera(at: 3, in: [a, b]))
        XCTAssertNil(PinGeometry.camera(at: 0, in: []))
    }

    func testRoomVisitsMergeShortGapsAndPutTheLongestFirst() {
        let times = stride(from: 0.0, to: 10.0, by: 0.5).map { $0 }
        // In the room 0–1 s, out for one sample, in again 2–3 s, then a long absence, then 6–9.5 s.
        let inside = times.map { ($0 < 1.5 && $0 != 1.0) || ($0 >= 2 && $0 < 3) || $0 >= 6 }
        let visits = RoomLocator.visits(times: times, inRoom: inside)
        XCTAssertEqual(visits.count, 2)
        XCTAssertEqual(visits[0].start, 6, accuracy: 1e-9)
        XCTAssertEqual(visits[1].start, 0, accuracy: 1e-9)
        XCTAssertEqual(visits[1].end, 3, accuracy: 1e-9)

        let f = twoRooms()
        let bed = f.rooms.first { $0.kind == .bedroom }!
        let poses = [0.0, 0.5, 1.0, 1.5].map { RoomLocator.Pose(time: $0, x: $0 < 1 ? 2 : 4.5, y: 1.5, heading: 0) }
        let seen = RoomLocator.visits(to: bed.id, poses: poses, floors: [f])
        XCTAssertEqual(seen.count, 1)
        XCTAssertEqual(seen[0].start, 0, accuracy: 1e-9)
        XCTAssertEqual(seen[0].end, 1, accuracy: 1e-9)
    }

    func testPinsBelongToTheFormAndFollowTheCamera() throws {
        var report = ConditionReport(kind: .ingoing, address: "1 Test St")
        // A report saved before pins existed still loads.
        let old = try JSONDecoder().decode(ConditionReport.self, from: JSONEncoder().encode(report))
        XCTAssertTrue(old.pinList.isEmpty)

        report.roomSpans = ConditionReport.spans(from: [(time: 12, room: "Kitchen"), (time: 0, room: "Lounge room"), (time: 2, room: "Lounge room")])
        XCTAssertEqual(report.roomSpans?.count, 2)
        XCTAssertEqual(report.room(at: 5), "Lounge room")
        XCTAssertEqual(report.firstTime(in: "Kitchen"), 12)
        XCTAssertEqual(report.filmedRooms, ["Lounge room", "Kitchen"])

        let lounge = report.roomIndex(named: "Lounge room")!
        let walls = report.rooms[lounge].items[0]
        // Without a camera record the pin keeps its place on the screen for three seconds either side.
        let plain = report.addPin(room: "Lounge room", itemKey: walls.id.uuidString, time: 4, screen: Point2(0.3, 0.6), track: nil)
        XCTAssertNil(plain.world)
        XCTAssertEqual(report.label(of: plain), "Walls")
        XCTAssertEqual(report.visiblePins(at: 6, track: nil).count, 1)
        XCTAssertEqual(report.visiblePins(at: 8, track: nil).count, 0)
        XCTAssertFalse(report.needsAttention(plain))
        report.rooms[lounge].items[0].start.undamaged = .no
        XCTAssertTrue(report.needsAttention(plain))

        // With one, it sits in the home and moves across the picture as the camera does.
        let track = WalkTrack(cameras: [uprightCamera(time: 0), uprightCamera(time: 10, at: Vec3(2, 1.5, 2.2)), uprightCamera(time: 12.5)], intrinsics: lens,
                              walls: [TrackWall(ax: 4, az: 0, bx: 4, bz: 3, bottom: 0, top: 2.7)], floors: [0])
        let held = report.addPin(room: "Lounge room", itemKey: nil, time: 0, screen: Point2(0.5, 0.5), track: track)
        XCTAssertEqual(held.world?.x ?? 0, 4, accuracy: 1e-9)
        XCTAssertEqual(report.label(of: held), "Marked")
        let later = report.visiblePins(at: 10, track: track).first(where: { $0.pin.id == held.id })
        XCTAssertNotNil(later)
        XCTAssertLessThan(later?.at.x ?? 1, 0.5)
        // Not while the camera is in another room.
        let elsewhere = report.visiblePins(at: 12.5, track: track).contains { $0.pin.id == held.id }
        XCTAssertFalse(elsewhere)

        // What the analysis flags gets a bubble in the middle of its box; what it passes doesn't.
        // Only a verified box of the item itself gets a bubble.
        var greasy = InspectionFinding(room: "Kitchen", item: "oven/griller", clean: false, comment: "Grease", frameIndex: 3, box: [0.2, 0.4, 0.2, 0.2])
        XCTAssertEqual(report.addPins(for: [greasy], track: nil, time: { _ in 14 }), 0, "not checked against the picture: no bubble")
        greasy.photoCheck = LabelVerdict.verified.rawValue
        let found = [greasy, InspectionFinding(room: "Kitchen", item: "dishwasher", clean: true, frameIndex: 3)]
        let added = report.addPins(for: found, track: nil, time: { $0 == 3 ? 14 : nil })
        XCTAssertEqual(added, 1)
        let oven = report.pinList.last!
        XCTAssertEqual(oven.time, 14)
        XCTAssertEqual(oven.screenX, 0.3, accuracy: 1e-9)
        XCTAssertEqual(oven.screenY, 0.5, accuracy: 1e-9)
        let addedAgain = report.addPins(for: found, track: nil, time: { _ in 14 })
        XCTAssertEqual(addedAgain, 0)

        var flagged = report.pinList
        flagged[flagged.count - 1].isMaintenance = true
        report.pins = flagged
        XCTAssertEqual(report.maintenancePins.count, 1)
        XCTAssertEqual(report.label(of: report.maintenancePins[0]), "Maintenance: Oven")

        let again = try JSONDecoder().decode(ConditionReport.self, from: JSONEncoder().encode(report))
        XCTAssertEqual(again.pinList, report.pinList)
        report.renamePins(from: "Kitchen", to: "Galley")
        XCTAssertEqual(report.pinList.last?.room, "Galley")
        report.removePin(oven.id)
        XCTAssertEqual(report.pinList.count, 2)
        XCTAssertTrue(ConditionReport.outgoing(from: report).pinList.isEmpty)
    }

    func testSampleHomeIsClosedAndMeasured() {
        let p = SampleHome.project()
        XCTAssertTrue(p.isSample)
        let f = p.floors[0]
        XCTAssertEqual(f.rooms.count, 8)
        XCTAssertTrue(f.looseEnds.isEmpty)
        XCTAssertEqual(p.accuracy, .scanned)
        // 12 m by 9 m, measured to wall centre lines.
        XCTAssertEqual(f.internalArea, 108, accuracy: 1e-6)
    }

    func testAccuracyWords() {
        var p = SampleHome.project()
        p.calibrationScale = 1.01
        XCTAssertEqual(p.accuracy, .calibrated)
        p.floors[0].rooms[0].isApproximate = true
        XCTAssertEqual(p.accuracy, .partlyEstimated)
    }

    // MARK: Report type bar, attention, comparison, finalising

    func testReportTypeBarRules() {
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        let kitchen = r.roomIndex(named: "Kitchen")!
        let walls = r.itemIndex(named: "walls/picture hooks", inRoom: kitchen)!

        guard case .edit(let a) = ReportCommandParser.parse("mark kitchen walls damaged", in: r) else { return XCTFail("not placed") }
        XCTAssertEqual(a.room, kitchen)
        XCTAssertEqual(a.item, walls)
        XCTAssertEqual(a.undamaged, .no)
        XCTAssertNil(a.comment)
        XCTAssertNotNil(r.apply(a))
        XCTAssertEqual(r.rooms[kitchen].items[walls].start.undamaged, .no)

        let bath = r.roomIndex(named: "Bathroom")!
        guard case .edit(let b) = ReportCommandParser.parse("bathroom clean", in: r) else { return XCTFail("not placed") }
        XCTAssertEqual(b.room, bath)
        XCTAssertNil(b.item)
        XCTAssertEqual(b.clean, .yes)
        r.apply(b)
        XCTAssertTrue(r.rooms[bath].items.allSatisfy { $0.start.clean == .yes })

        let bed2 = r.roomIndex(named: "Bedroom 2")!
        guard case .edit(let c) = ReportCommandParser.parse("add note to bedroom 2 carpet: stain near door", in: r) else { return XCTFail("not placed") }
        XCTAssertEqual(c.room, bed2)
        XCTAssertEqual(r.rooms[bed2].items[c.item ?? 0].name, "floor coverings")
        XCTAssertEqual(c.comment, "Stain near door")
        XCTAssertEqual(c.clean, .no)

        guard case .edit(let d) = ReportCommandParser.parse("note damage will be repaired before new tenant moves in on 12th december", in: r) else { return XCTFail("not placed") }
        XCTAssertNil(d.room)
        XCTAssertEqual(d.general, "Damage will be repaired before new tenant moves in on 12th december")
        r.apply(d)
        XCTAssertTrue(r.additionalComments.contains("12th december"))

        // A slip in the room name, and a row only one room has.
        guard case .edit(let e) = ReportCommandParser.parse("kitchn oven is broken", in: r) else { return XCTFail("not placed") }
        XCTAssertEqual(e.room, kitchen)
        XCTAssertEqual(r.rooms[kitchen].items[e.item ?? 0].name, "oven/griller")
        guard case .edit(let f) = ReportCommandParser.parse("dishwasher not working", in: r) else { return XCTFail("not placed") }
        XCTAssertEqual(f.room, kitchen)
        XCTAssertEqual(f.working, .no)

        // Walls are in every room, so it asks which.
        guard case .unclear(let rooms) = ReportCommandParser.parse("walls are scuffed", in: r) else { return XCTFail("should ask") }
        XCTAssertFalse(rooms.isEmpty)
        guard case .unclear = ReportCommandParser.parse("the tenant has two dogs", in: r) else { return XCTFail("should ask") }
    }

    func testReportTypeBarReadsAIReply() {
        let r = ConditionReport(kind: .ingoing, address: "1 Test St")
        let reply = "```json\n{\"room\": \"Laundry\", \"item\": \"dryer\", \"clean\": null, \"undamaged\": false, \"working\": null, \"comment\": \"door hinge loose\"}\n```"
        let edit = ReportCommandParser.edit(fromAI: reply, original: "the dryer door is hanging off", in: r)
        XCTAssertEqual(edit?.room, r.roomIndex(named: "Laundry"))
        XCTAssertEqual(edit?.undamaged, .no)
        XCTAssertEqual(edit?.comment, "Door hinge loose")
        let general = ReportCommandParser.edit(fromAI: "{\"room\": null, \"comment\": null}", original: "keys with the neighbour", in: r)
        XCTAssertEqual(general?.general, "Keys with the neighbour")
        XCTAssertNil(ReportCommandParser.edit(fromAI: "no idea", original: "x", in: r))
    }

    func testAttentionConfirmAndUncertain() {
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        let k = r.roomIndex(named: "Kitchen")!
        r.apply([InspectionFinding(room: "Kitchen", item: "oven/griller", clean: false),
                 InspectionFinding(room: "Kitchen", item: "dishwasher", clean: true, undamaged: true, uncertain: true)])
        let oven = r.rooms[k].items[r.itemIndex(named: "oven/griller", inRoom: k)!]
        let washer = r.rooms[k].items[r.itemIndex(named: "dishwasher", inRoom: k)!]
        XCTAssertTrue(r.wantsAttention(oven))
        XCTAssertTrue(r.isUncertain(washer))
        XCTAssertTrue(r.wantsAttention(washer))
        let changed = r.confirmRoom(k)
        XCTAssertEqual(changed, r.rooms[k].items.count - 2)
        XCTAssertEqual(r.rooms[k].items[0].start.clean, .yes)
        XCTAssertFalse(r.wantsAttention(r.rooms[k].items[0]))
        // Flagged rows are left for the agent.
        XCTAssertEqual(r.rooms[k].items[r.itemIndex(named: "oven/griller", inRoom: k)!].start.undamaged, .unset)
        XCTAssertTrue(r.isUncertain(washer))
        r.setUncertain(false, item: washer.id)
        XCTAssertNil(r.uncertainItems)
    }

    func testStartAgainstEndAndSeal() throws {
        var ingoing = ConditionReport(kind: .ingoing, address: "1 Test St")
        ingoing.apply([InspectionFinding(room: "Kitchen", item: "oven/griller", clean: true, undamaged: true)])
        var out = ConditionReport.outgoing(from: ingoing)
        XCTAssertTrue(out.hasComparison)
        XCTAssertTrue(out.worseRows.isEmpty)
        out.apply([InspectionFinding(room: "Kitchen", item: "oven/griller", clean: false, undamaged: true)])
        XCTAssertEqual(out.worseRows.map(\.item.name), ["oven/griller"])
        XCTAssertFalse(ItemState(clean: .no).isWorse(than: ItemState(clean: .no)))

        // The stamp ignores when it was saved, and changes with the contents.
        var later = out
        later.updatedAt = Date(timeIntervalSince1970: 99)
        later.finalisedAt = Date()
        later.finalHash = "abc"
        XCTAssertEqual(out.sealData(), later.sealData())
        later.additionalComments = "changed"
        XCTAssertNotEqual(out.sealData(), later.sealData())
        XCTAssertTrue(later.isLocked)
        let copy = later.editableCopy()
        XCTAssertFalse(copy.isLocked)
        XCTAssertNotEqual(copy.id, later.id)
    }

    func testAreaNotes() {
        XCTAssertNil(AreaNote.box(from: Point2(0.5, 0.5), to: Point2(0.51, 0.9)))
        let b = AreaNote.box(from: Point2(0.8, 0.9), to: Point2(0.2, -0.3))!
        XCTAssertEqual(b.x, 0.2, accuracy: 1e-9)
        XCTAssertEqual(b.y, 0, accuracy: 1e-9)
        XCTAssertEqual(b.width, 0.6, accuracy: 1e-9)
        XCTAssertEqual(b.height, 0.9, accuracy: 1e-9)
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        let note = AreaNote(room: "Kitchen", time: 12, x: b.x, y: b.y, width: b.width, height: b.height)
        r.areaNotes = [note]
        XCTAssertEqual(note.label, "Damaged")
        XCTAssertEqual(r.visibleAreas(at: 14).count, 1)
        XCTAssertTrue(r.visibleAreas(at: 20).isEmpty)
        XCTAssertEqual(r.areas(in: "kitchen").count, 1)
        r.removeArea(note.id)
        XCTAssertTrue(r.areaList.isEmpty)
    }

    func testLotBoundaryToMetres() {
        // A 20 m by 40 m block in Sydney, with the home at its south-west corner plus a little.
        let origin = LonLat(longitude: 151.2, latitude: -33.87)
        let perLat = 111_320.0, perLon = 111_320.0 * cos(origin.latitude * Double.pi / 180)
        func corner(_ east: Double, _ north: Double) -> LonLat {
            LonLat(longitude: origin.longitude + east / perLon, latitude: origin.latitude + north / perLat)
        }
        let ring = [corner(-5, -5), corner(15, -5), corner(15, 35), corner(-5, 35)]
        let local = LotGeometry.metres(ring: ring, around: origin)
        XCTAssertEqual(local[0].x, -5, accuracy: 1e-6)
        // North is up the page, so it is negative y.
        XCTAssertEqual(local[2].y, -35, accuracy: 1e-6)
        XCTAssertEqual(Geometry.area(local), 800, accuracy: 1e-6)

        // Turning and moving it keeps the area and puts the origin at the centre given.
        let placed = LotGeometry.plan(local: local, center: Point2(10, 20), rotation: Double.pi / 2)
        XCTAssertEqual(Geometry.area(placed), 800, accuracy: 1e-6)
        // (-5, 5) turned a quarter turn is (-5, -5).
        XCTAssertEqual(placed[0].x, 10 - 5, accuracy: 1e-6)
        XCTAssertEqual(placed[0].y, 20 - 5, accuracy: 1e-6)

        var site = SitePlan(source: .lot, center: Point2(1, 2))
        site.lotLocal = local
        site.placeLot()
        XCTAssertTrue(site.hasTracedBoundary)
        XCTAssertEqual(site.boundary[0].x, -4, accuracy: 1e-6)
        var project = Project(site: site)
        XCTAssertEqual(project.landSizeText, "Land Size : 800 m² (approx.)")
        project.landSize = 812.4
        XCTAssertEqual(project.landSizeText, "Land Size : 812 m² (approx.)")
        XCTAssertFalse(project.showLandSize)
    }

    func testLotRecordsAnswer() {
        let geojson = """
        {"type":"FeatureCollection","features":[
          {"type":"Feature","geometry":{"type":"Polygon","coordinates":[[[151.0,-33.0],[151.001,-33.0],[151.001,-33.001],[151.0,-33.001],[151.0,-33.0]]]}},
          {"type":"Feature","geometry":{"type":"MultiPolygon","coordinates":[[[[150.0,-34.0],[150.001,-34.0],[150.001,-34.001]]]]}},
          {"type":"Feature","geometry":null}
        ]}
        """
        let rings = LotGeometry.rings(fromJSON: Data(geojson.utf8))
        XCTAssertEqual(rings.count, 2)
        // The repeated closing corner is dropped.
        XCTAssertEqual(rings[0].count, 4)
        let esri = "{\"features\":[{\"geometry\":{\"rings\":[[[151.0,-33.0],[151.001,-33.0],[151.001,-33.001]]]}}]}"
        XCTAssertEqual(LotGeometry.rings(fromJSON: Data(esri.utf8)).count, 1)
        XCTAssertTrue(LotGeometry.rings(fromJSON: Data("not json".utf8)).isEmpty)

        // The lot holding the home wins; with none, the nearest one does.
        let here = [Point2(-10, -10), Point2(10, -10), Point2(10, 10), Point2(-10, 10)]
        let next = [Point2(12, -10), Point2(40, -10), Point2(40, 10), Point2(12, 10)]
        let far = [Point2(100, 100), Point2(130, 100), Point2(130, 130), Point2(100, 130)]
        XCTAssertEqual(LotGeometry.best([far, here, next]), here)
        XCTAssertEqual(LotGeometry.best([far, next]), next)
        XCTAssertNil(LotGeometry.best([]))

        XCTAssertTrue(LotGeometry.isInNSW(latitude: -33.87, longitude: 151.2))
        XCTAssertFalse(LotGeometry.isInNSW(latitude: -27.47, longitude: 153.02))
        XCTAssertEqual(LotGeometry.addressIsNSW("Bondi NSW 2026"), true)
        XCTAssertEqual(LotGeometry.addressIsNSW("Fitzroy VIC 3065"), false)
        XCTAssertNil(LotGeometry.addressIsNSW("12 Smith St"))
    }

    func testBrands() {
        let first = BrandBook.migrated(agencyName: " Beleef ", disclaimer: "Guide only.", accentHex: "#000000",
                                       logoPlacement: .corner(.bottomLeft), hasLogo: true)
        XCTAssertEqual(first.name, "Beleef")
        XCTAssertEqual(first.agencyName, "Beleef")
        XCTAssertEqual(first.disclaimer, "Guide only.")
        XCTAssertTrue(first.hasLogo)
        let blank = BrandBook.migrated(agencyName: "", disclaimer: "  ", accentHex: "#14B3B8",
                                       logoPlacement: .corner(.topRight), hasLogo: false)
        XCTAssertEqual(blank.name, "My brand")
        XCTAssertEqual(blank.disclaimer, Project.defaultDisclaimer)

        // The last brand can't be removed; removing the default picks another.
        XCTAssertEqual(BrandBook.removing(first.id, from: [first], defaultID: first.id).brands.count, 1)
        let after = BrandBook.removing(first.id, from: [first, blank], defaultID: first.id)
        XCTAssertEqual(after.brands.map(\.id), [blank.id])
        XCTAssertEqual(after.defaultID, blank.id)
        XCTAssertEqual(Brand(name: " ", agencyName: "").title, "My brand")
    }

    func testAreaRows() {
        var project = SampleHome.project()
        let rows = project.areaRows
        XCTAssertEqual(rows.last?.name, "Total Area")
        XCTAssertEqual(rows.first?.name, "Internal Area")
        XCTAssertEqual(rows.last?.area ?? 0, project.totalArea, accuracy: 1e-9)
        XCTAssertEqual(rows.dropLast().reduce(0) { $0 + $1.area }, project.totalArea, accuracy: 1e-6)
        project.floors = []
        XCTAssertTrue(project.areaRows.isEmpty)
    }

    // MARK: Brand templates

    func testTemplateParserReadsAndClamps() {
        let reply = """
        Here you go:
        ```json
        {"wall": "#1a1a1a", "wallThickness": 9, "background": "fff", "roomFill": "not a colour",
         "fills": {"wet": "#CCE8EB", "attic": "#000000"}, "uppercase": true, "labelWeight": "Bold",
         "labelSize": 1, "sizeFormat": "eachUnit", "font": "Montserrat", "similarFonts": ["Poppins", "", "Inter", "Lato", "Roboto"],
         "orientation": "portrait", "northStyle": "circle", "northSide": "right", "logoCorner": "topLeft",
         "addressPlacement": "bottom", "addressAlign": "center", "internalSize": false,
         "disclaimer": "short",
         "layout": {"logo": [0.05, 0.04, 0.2, 0.08], "plan": [0.1, 0.2, 2, 0.5], "site": "right"},
         "wallHeight": 12, "cameraPitch": 10}
        ```
        """
        let t = TemplateParser.parse(reply)!
        XCTAssertEqual(t.wallHex, "#1A1A1A")
        XCTAssertEqual(t.wallScale, 2)                 // clamped
        XCTAssertEqual(t.paperHex, "#FFFFFF")          // short form widened
        XCTAssertNil(t.fillHex)                        // bad colour dropped
        XCTAssertEqual(t.fills, ["wet": "#CCE8EB"])    // unknown group dropped
        XCTAssertEqual(t.uppercase, true)
        XCTAssertEqual(t.labelWeight, "bold")
        XCTAssertEqual(t.labelScale, 1)                // a plain 1 is a number, not a yes
        XCTAssertEqual(t.sizeFormat, .eachUnit)
        XCTAssertEqual(t.fontFamily, "Montserrat")
        XCTAssertEqual(t.similarFonts, ["Poppins", "Inter", "Lato"])
        XCTAssertEqual(t.orientation, .portrait)
        XCTAssertEqual(t.northStyle, .circle)
        XCTAssertEqual(t.northSide, .right)
        XCTAssertEqual(t.logoCorner, .topLeft)
        XCTAssertEqual(t.addressPlacement, "bottom")
        XCTAssertEqual(t.addressAlign, "center")
        XCTAssertEqual(t.showInternalSize, false)
        XCTAssertNil(t.disclaimer)                     // too short to be a real disclaimer
        XCTAssertEqual(t.layout?.keys.sorted(), ["logo"]) // the plan box ran off the page
        XCTAssertEqual(t.logoX ?? 0, 0.15, accuracy: 1e-9)
        XCTAssertEqual(t.logoWidth ?? 0, 0.2, accuracy: 1e-9)
        XCTAssertEqual(t.wallHeight, 3)
        XCTAssertEqual(t.cameraPitch, 25)
        XCTAssertNil(TemplateParser.parse("I can't tell."))
        XCTAssertNil(TemplateParser.parse("{}"))
    }

    func testTemplateFillsAndSizeText() {
        var t = BrandTemplate()
        t.fillHex = "#FAFAFA"
        t.fills = ["wet": "#CCE8EB"]
        XCTAssertEqual(t.fill(for: .bathroom), "#CCE8EB")
        XCTAssertEqual(t.fill(for: .living), "#FAFAFA")
        XCTAssertNil(t.fill(for: .deck))               // outdoor areas keep their own tint unless given one
        XCTAssertEqual(TemplateText.size(4.4, 3.5, format: .plain), "4.4 x 3.5m")
        XCTAssertEqual(TemplateText.size(4.0, 3.5, format: .eachUnit), "4m x 3.5m")
        XCTAssertEqual(TemplateText.size(4.4, 3.5, format: .noUnit), "4.4 x 3.5")
    }

    func testGoogleFontsAddressAndStylesheet() {
        XCTAssertEqual(GoogleFonts.cssURL(family: " Open  Sans ")?.absoluteString,
                       "https://fonts.googleapis.com/css2?family=Open+Sans:wght@400;600;700&display=swap")
        XCTAssertNil(GoogleFonts.cssURL(family: "Bad&family=x"))
        XCTAssertNil(GoogleFonts.cssURL(family: "  "))
        let css = """
        @font-face {
          font-family: 'Open Sans';
          font-weight: 400;
          src: url(https://fonts.gstatic.com/s/opensans/v40/regular.ttf) format('truetype');
        }
        @font-face {
          font-family: 'Open Sans';
          font-weight: 700;
          src: url('https://fonts.gstatic.com/s/opensans/v40/bold.ttf') format('truetype');
        }
        @font-face { font-weight: 600; src: url(https://example.com/evil.ttf); }
        @font-face { font-weight: 600; src: url(https://fonts.gstatic.com/s/opensans/v40/semi.woff2); }
        """
        let files = GoogleFonts.fontFiles(inCSS: css)
        XCTAssertEqual(files.map(\.weight), [400, 700])
        XCTAssertEqual(files.last?.url.lastPathComponent, "bold.ttf")
        XCTAssertEqual(GoogleFonts.folderName("Open Sans!"), "open-sans")
    }

    func testProjectAdoptsBrandTemplates() {
        var t = BrandTemplate()
        t.orientation = .portrait
        t.northSide = .right
        t.showInternalSize = false
        t.logoCorner = .bottomLeft
        t.disclaimer = "Plans are a guide only and should not be relied on."
        var brand = Brand(name: "Sales")
        XCTAssertFalse(brand.hasTemplate)
        brand.setTemplate(t, for: .colour)
        XCTAssertTrue(brand.hasTemplate)

        var p = Project(addressLine1: "1 Test St")
        let standard = LogoPlacement.corner(.topRight)
        XCTAssertTrue(p.adopt(templates: brand.templates, currentLogo: standard))
        XCTAssertEqual(p.orientation, .portrait)
        XCTAssertEqual(p.northSide, .right)
        XCTAssertFalse(p.showInternalSize)
        XCTAssertEqual(p.logo, LogoPlacement.corner(.bottomLeft, width: standard.width))
        XCTAssertTrue(p.showDisclaimer)
        XCTAssertNotNil(p.brandTemplate(for: .colour))
        XCTAssertNil(p.brandTemplate(for: .mono))
        // The same templates again change nothing, so a home's own later choices are kept.
        p.orientation = .landscape
        XCTAssertFalse(p.adopt(templates: brand.templates, currentLogo: standard))
        XCTAssertEqual(p.orientation, .landscape)
        // Switched off for this home: drawn the standard way and left alone.
        p.templateOff = true
        XCTAssertNil(p.brandTemplate(for: .colour))
        XCTAssertFalse(p.adopt(templates: nil, currentLogo: standard))
        // Homes saved with a template load it back; removing the last template clears the brand.
        let data = try! JSONEncoder().encode(p)
        XCTAssertEqual(try! JSONDecoder().decode(Project.self, from: data).styleOverrides, p.styleOverrides)
        brand.setTemplate(nil, for: .colour)
        XCTAssertNil(brand.templates)
    }

    // MARK: Adding a scanned room, checks, tenant sign-off, changes, guided filming

    private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Floor {
        var f = Floor(name: "Ground")
        let pts = [Point2(x, y), Point2(x + w, y), Point2(x + w, y + h), Point2(x, y + h)]
        for i in pts.indices { _ = f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.01) }
        _ = f.addRoom(at: Point2(x + w / 2, y + h / 2), kind: .bedroom)
        return f
    }

    func testMergingAScannedRoomKeepsThePlanAndAddsARoom() {
        var plan = box(0, 0, 4, 3)
        plan.rooms[0].name = "Guest suite"
        // The new room was scanned somewhere else; it belongs against the plan's right-hand wall.
        var piece = box(10, 10, 3, 3)
        piece.rooms[0].kind = .study
        let rough = Point2(4.1 - 10, 0.1 - 10)
        let offset = plan.snap(for: piece, angle: 0, offset: rough)
        XCTAssertEqual(offset.x, -6, accuracy: 1e-6)
        XCTAssertEqual(offset.y, -10, accuracy: 1e-6)
        plan.merge(piece, angle: 0, offset: offset)
        XCTAssertEqual(plan.rooms.count, 2)
        XCTAssertTrue(plan.rooms.contains { $0.name == "Guest suite" })
        XCTAssertTrue(plan.rooms.contains { $0.kind == .study })
        // The shared wall is not drawn twice: 4 walls plus 3 new ones.
        XCTAssertEqual(plan.walls.count, 7)
    }

    func testChecksAreNeededBeforeFinalising() {
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        XCTAssertEqual(r.missingChecks.count, 4)
        r.checkList.alarms[0].present = .yes
        r.checkList.alarms[0].working = .yes
        r.waterReading = "123"
        XCTAssertEqual(r.meterStart, "123")
        r.checkList.electricity.reading = "456"
        r.checkList.gas.notApplicable = true
        XCTAssertTrue(r.missingChecks.isEmpty)
    }

    func testTenantSignOffNeedsEveryRoomAnswered() {
        var record = TenantSignOffRecord(name: "Sam")
        XCTAssertFalse(record.isComplete(for: ["Kitchen", "Bedroom 1"]))
        record.set(TenantRoomAnswer(room: "Kitchen", agrees: .yes))
        record.set(TenantRoomAnswer(room: "Bedroom 1", agrees: .no, comment: "Mark on the wall"))
        XCTAssertTrue(record.isComplete(for: ["Kitchen", "Bedroom 1"]))
        XCTAssertEqual(record.answer(for: "Bedroom 1")?.comment, "Mark on the wall")
    }

    func testChangesSinceTheLastReport() {
        var before = ConditionReport(kind: .periodic, address: "1 Test St")
        before.rooms[0].items[0].start = ItemState(clean: .yes, undamaged: .yes, working: .yes)
        before.rooms[1].items[0].start = ItemState(clean: .no, undamaged: .yes, working: .yes)
        var now = ConditionReport(kind: .periodic, address: "1 Test St")
        now.rooms[0].items[0].start = ItemState(clean: .yes, undamaged: .no, working: .yes)
        now.rooms[1].items[0].start = ItemState(clean: .yes, undamaged: .yes, working: .yes)
        let changes = now.changes(since: before)
        XCTAssertEqual(changes.filter { $0.kind == .worse }.count, 1)
        XCTAssertEqual(changes.filter { $0.kind == .better }.count, 1)
        XCTAssertTrue(now.changes(since: nil).isEmpty)
    }

    func testGuidedStepsFollowTheForm() {
        let r = ConditionReport(kind: .ingoing, address: "1 Test St")
        let steps = r.guidedSteps
        XCTAssertEqual(steps.count, r.rooms.count)
        XCTAssertTrue(steps[0].prompt.hasPrefix("Now film the \(r.rooms[0].name.lowercased()): "))
    }

    // MARK: Moving, lining up and straightening walls

    /// Two rooms side by side: 0…4 and 4…8 across, 3 deep, with the right room's top wall 0.5 lower.
    private func steppedPair() -> Floor {
        var f = Floor(name: "Ground")
        let ring: [Point2] = [Point2(0, 0), Point2(4, 0), Point2(4, 0.5), Point2(8, 0.5), Point2(8, 3), Point2(0, 3)]
        for i in ring.indices { _ = f.addWall(from: ring[i], to: ring[(i + 1) % ring.count], snap: 0.01) }
        _ = f.addWall(from: Point2(4, 0.5), to: Point2(4, 3), snap: 0.01)
        f.adoptNewRooms()
        return f
    }

    private func wallBetween(_ f: Floor, _ a: Point2, _ b: Point2) -> Wall? {
        f.walls.first { w in
            guard let e = f.ends(of: w) else { return false }
            return (e.0.distance(to: a) < 0.01 && e.1.distance(to: b) < 0.01) || (e.0.distance(to: b) < 0.01 && e.1.distance(to: a) < 0.01)
        }
    }

    func testMovingAWallKeepsItParallelAndSnapsLevelWithAnother() {
        var f = steppedPair()
        guard let low = wallBetween(f, Point2(4, 0.5), Point2(8, 0.5)), let e = f.ends(of: low) else { return XCTFail("no wall") }
        let n = (e.1 - e.0).normalized.perpendicular
        // The other top wall is 0.5 m away: a drag to within 5 cm of it snaps exactly onto its line.
        let wanted = n.y < 0 ? 0.47 : -0.47
        let lined = f.wallAlignment(for: low.id, offset: wanted, tolerance: 0.05)
        XCTAssertNotNil(lined)
        XCTAssertEqual(abs(lined?.offset ?? 0), 0.5, accuracy: 1e-9)
        XCTAssertTrue(f.moveWall(low.id, by: lined?.offset ?? 0))
        guard let moved = f.wall(low.id), let m = f.ends(of: moved) else { return XCTFail("wall lost") }
        // Still level, and now on the plan's top line.
        XCTAssertEqual(m.0.y, 0, accuracy: 1e-9)
        XCTAssertEqual(m.1.y, 0, accuracy: 1e-9)
        XCTAssertEqual(abs(m.1.x - m.0.x), 4, accuracy: 1e-9)
        // No wall was left crooked, and the step that is no longer there has gone.
        for w in f.walls {
            guard let q = f.ends(of: w) else { continue }
            XCTAssertTrue(abs(q.0.x - q.1.x) < 1e-9 || abs(q.0.y - q.1.y) < 1e-9)
            XCTAssertGreaterThan(q.0.distance(to: q.1), 0.01)
        }
        XCTAssertEqual(f.rooms.count, 2)
        XCTAssertEqual(f.internalArea, 24, accuracy: 1e-6)
    }

    func testMovingAWallPartWayStretchesItsNeighbours() {
        var f = steppedPair()
        guard let low = wallBetween(f, Point2(4, 0.5), Point2(8, 0.5)), let e = f.ends(of: low) else { return XCTFail("no wall") }
        let n = (e.1 - e.0).normalized.perpendicular
        XCTAssertTrue(f.moveWall(low.id, by: n.y < 0 ? 0.2 : -0.2))
        guard let moved = f.wall(low.id), let m = f.ends(of: moved) else { return XCTFail("wall lost") }
        XCTAssertEqual(m.0.y, 0.3, accuracy: 1e-9)
        XCTAssertEqual(m.1.y, 0.3, accuracy: 1e-9)
        XCTAssertEqual(f.openEnds.count, 0)
    }

    func testStraightenSquaresACrookedWallAndKeepsItsJoins() {
        var f = Floor(name: "Ground")
        // A 5 x 3 room whose top wall dips 12 cm at one end.
        let ring: [Point2] = [Point2(0, 0), Point2(5, 0.12), Point2(5, 3), Point2(0, 3)]
        for i in ring.indices { _ = f.addWall(from: ring[i], to: ring[(i + 1) % ring.count], snap: 0.01) }
        guard let top = wallBetween(f, ring[0], ring[1]) else { return XCTFail("no wall") }
        XCTAssertEqual(f.straighten(only: top.id), 1)
        guard let now = f.wall(top.id), let e = f.ends(of: now) else { return XCTFail("wall lost") }
        XCTAssertEqual(e.0.y, e.1.y, accuracy: 1e-9)
        // Its neighbours still meet it: four walls, no loose ends.
        XCTAssertEqual(f.walls.count, 4)
        XCTAssertEqual(f.openEnds.count, 0)
        // Straight walls are left alone.
        XCTAssertEqual(f.straighten(within: 5), 0)
    }

    func testAddingACupboardAddsOneThingAndItStretchesToTheWall() {
        var f = box(0, 0, 4, 3)
        let before = f.icons.count
        var cupboard = PlacedIcon(symbol: "cabinet.fill", position: Point2(1, 0.4), width: 1.2, depth: 0.6)
        // Fixtures are switched off: the new one is pinned so it shows, and nothing else comes back.
        if !cupboard.isShown(fixtures: false, furniture: true) { cupboard.pinned = true }
        f.icons.append(cupboard)
        XCTAssertEqual(f.icons.count, before + 1)
        XCTAssertTrue(cupboard.isShown(fixtures: false, furniture: true))
        XCTAssertFalse(PlacedIcon(symbol: "toilet.fill", position: .zero, width: 0.4, depth: 0.7).isShown(fixtures: false, furniture: true))
        // Drag its right side to within a few centimetres of the right wall: it snaps onto the wall's face.
        XCTAssertTrue(f.resizeIcon(cupboard.id, alongWidth: true, positive: true, to: Point2(3.9, 0.4), snap: 0.1))
        guard let wall = f.walls.first, let now = f.icons.first(where: { $0.id == cupboard.id }) else { return XCTFail("lost") }
        XCTAssertEqual(now.position.x + now.width / 2, 4 - wall.thickness / 2, accuracy: 1e-6)
        // Its left side has not moved, and neither has its depth.
        XCTAssertEqual(now.position.x - now.width / 2, 0.4, accuracy: 1e-6)
        XCTAssertEqual(now.depth, 0.6, accuracy: 1e-9)
        // Fill the gap takes the other side to the left wall too.
        XCTAssertTrue(f.fillGap(withIcon: cupboard.id))
        guard let filled = f.icons.first(where: { $0.id == cupboard.id }) else { return XCTFail("lost") }
        XCTAssertEqual(filled.width, 4 - wall.thickness, accuracy: 1e-6)
    }

    func testTheModelCannotBeTiltedUnderTheFloorOrOverTheTop() {
        XCTAssertEqual(OrbitMath.clampPitch(-40), 15)
        XCTAssertEqual(OrbitMath.clampPitch(200), 85)
        XCTAssertEqual(OrbitMath.clampPitch(55), 55)
        XCTAssertEqual(OrbitMath.wrapYaw(-90), 270)
        XCTAssertEqual(OrbitMath.wrapYaw(725), 5)
    }

    // MARK: Scan clean-up

    private func surface(_ a: Point2, _ b: Point2, story: Int = 0, height: Double = 2.7, base: Double = 0) -> ScanSurface {
        ScanSurface(kind: .wall, center: (a + b) / 2, axis: (b - a).normalized, width: a.distance(to: b),
                    height: height, centerY: base + height / 2, story: story)
    }

    func testLooseEndsEightMetresApartDiagonallyAreNotJoined() {
        var f = Floor(name: "Ground")
        // Two walls that face each other but sit 5.6 m apart sideways: their nearest ends are 7.9 m apart on a slant.
        _ = f.addWall(from: Point2(0, 0), to: Point2(3, 0), snap: 0.01)
        _ = f.addWall(from: Point2(8.6, 5.6), to: Point2(12, 5.6), snap: 0.01)
        let walls = f.walls.count
        f.completePlan()
        XCTAssertEqual(f.walls.count, walls, "no wall may be drawn across the gap")
        XCTAssertTrue(f.rooms.isEmpty)
        XCTAssertFalse(f.walls.contains { $0.isAssumed })
        // Asked for directly, with any reach, no pair of these ends can be joined squarely.
        let ends = f.looseEnds
        for a in ends {
            for b in ends where a.vertexID != b.vertexID {
                XCTAssertNil(Floor.squareJoinCost(a, b, corner: 40, straight: 40))
            }
        }
    }

    func testMissedStretchOfOneWallIsStillClosed() {
        var f = Floor(name: "Ground")
        _ = f.addWall(from: Point2(0, 0), to: Point2(5, 0), snap: 0.01)
        _ = f.addWall(from: Point2(5, 0), to: Point2(5, 4), snap: 0.01)
        _ = f.addWall(from: Point2(5, 4), to: Point2(3.5, 4), snap: 0.01)
        _ = f.addWall(from: Point2(1.2, 4), to: Point2(0, 4), snap: 0.01)
        _ = f.addWall(from: Point2(0, 4), to: Point2(0, 0), snap: 0.01)
        f.completePlan()
        XCTAssertEqual(f.rooms.count, 1)
        XCTAssertEqual(f.internalArea, 20, accuracy: 0.05)
    }

    func testSkewedRectangleIsSquared() {
        let tilt = 4 * Double.pi / 180
        let walls = [
            surface(Point2(0, 0), Point2(6, 0)), surface(Point2(6, 0), Point2(6, 4)), surface(Point2(6, 4), Point2(0, 4)),
            surface(Point2(0, 4), Point2(0, 4) + Point2(sin(tilt), -cos(tilt)) * 4),
        ]
        let dominant = PlanBuilder.dominantAngle(walls)
        let out = PlanBuilder.snapToAxes(walls, dominant: dominant)
        XCTAssertGreaterThanOrEqual(out.snapped, 1)
        for w in out.surfaces {
            let a = atan2(w.axis.y, w.axis.x) - dominant
            XCTAssertEqual(a - (a / (Double.pi / 2)).rounded() * (Double.pi / 2), 0, accuracy: 1e-9)
        }
        // A wall at a real angle (30°) is left alone.
        let angled = surface(Point2(0, 0), Point2(cos(Double.pi / 6), sin(Double.pi / 6)) * 3)
        let kept = PlanBuilder.snapToAxes([angled] + walls, dominant: dominant).surfaces[0]
        XCTAssertEqual(atan2(kept.axis.y, kept.axis.x), Double.pi / 6, accuracy: 1e-9)
    }

    func testSecondStretchIsFittedBackBySharedWalls() {
        let base = [
            surface(Point2(0, 0), Point2(8, 0)), surface(Point2(8, 0), Point2(8, 5)), surface(Point2(8, 5), Point2(3, 5)),
            surface(Point2(3, 5), Point2(3, 5.9)), surface(Point2(3, 5.9), Point2(0, 5.9)), surface(Point2(0, 5.9), Point2(0, 0)),
            surface(Point2(5, 0), Point2(5, 3.1)), surface(Point2(5, 3.1), Point2(6.2, 3.1)),
        ]
        let truth = [
            surface(Point2(5, 0), Point2(5, 3.1)), surface(Point2(5, 3.1), Point2(6.2, 3.1)), surface(Point2(5, 0), Point2(8, 0)),
            surface(Point2(8, 0), Point2(8, 5)), surface(Point2(8, 0), Point2(12, 0)), surface(Point2(12, 0), Point2(12, 5)),
            surface(Point2(12, 5), Point2(8, 5)),
        ]
        // The second stretch has its own axes: turned 37° and moved.
        let angle = 37 * Double.pi / 180, off = Point2(3.2, -1.7)
        let piece: [ScanSurface] = truth.map { w in
            var p = w
            p.center = StretchAligner.turn(w.center - off, -angle)
            p.axis = StretchAligner.turn(w.axis, -angle)
            return p
        }
        guard let fit = StretchAligner.fit(piece: piece, onto: base) else { return XCTFail("no fit") }
        for (p, t) in zip(piece, truth) {
            XCTAssertEqual(StretchAligner.place(p.center, fit).distance(to: t.center), 0, accuracy: 0.02)
        }
        // A stretch that shares nothing with the rest is not placed by guesswork.
        let lonely = [surface(Point2(40, 40), Point2(43, 40)), surface(Point2(43, 40), Point2(43, 42.2)), surface(Point2(43, 42.2), Point2(40, 42.2))]
        XCTAssertNil(StretchAligner.fit(piece: lonely, onto: [surface(Point2(0, 0), Point2(9, 0)), surface(Point2(9, 0), Point2(9, 7))]))
    }

    func testWallsGoOnTheLevelTheyStandOn() {
        var scan = ScanData()
        // RoomPlan put everything on level 0; half the walls stand 2.9 m up.
        for base in [0.0, 2.9] {
            scan.surfaces += [
                surface(Point2(0, 0), Point2(6, 0), base: base), surface(Point2(6, 0), Point2(6, 4), base: base),
                surface(Point2(6, 4), Point2(0, 4), base: base), surface(Point2(0, 4), Point2(0, 0), base: base),
            ]
        }
        // A tall wall beside the stairs stands on the ground floor and stays there.
        scan.surfaces.append(surface(Point2(2, 0), Point2(2, 4), height: 5.6, base: 0))
        XCTAssertEqual(PlanBuilder.regroupStories(&scan), 4)
        XCTAssertEqual(scan.stories, [0, 1])
        XCTAssertEqual(scan.surfaces.filter { $0.story == 1 }.count, 4)
        let built = PlanBuilder.build(scan)
        XCTAssertEqual(built.floors.count, 2)
    }

    func testStairsAreStairsNotACupboardAndShowOnBothLevels() {
        var scan = ScanData()
        for base in [0.0, 2.9] {
            scan.surfaces += [
                surface(Point2(0, 0), Point2(6, 0), base: base), surface(Point2(6, 0), Point2(6, 4), base: base),
                surface(Point2(6, 4), Point2(0, 4), base: base), surface(Point2(0, 4), Point2(0, 0), base: base),
            ]
        }
        // A 1 × 2.4 m pocket on the ground floor with the flight in it.
        scan.surfaces += [surface(Point2(1, 0), Point2(1, 2.4)), surface(Point2(1, 2.4), Point2(0, 2.4))]
        scan.objects.append(ScanObject(category: "stairs", center: Point2(0.5, 1.2), rotation: 0, width: 0.9, depth: 2.2, story: 0, centerY: 1.4))
        let built = PlanBuilder.build(scan)
        XCTAssertEqual(built.floors.count, 2)
        let pocket = built.floors[0].rooms.min { built.floors[0].area(of: $0) < built.floors[0].area(of: $1) }
        XCTAssertEqual(pocket?.kind, .stairs)
        XCTAssertTrue(built.floors[0].icons.contains { $0.symbol == "stairs" })
        XCTAssertTrue(built.floors[1].icons.contains { $0.symbol == "stairs.down" })
    }

    func testWalkedBalconyBecomesAnOutdoorArea() {
        var scan = ScanData()
        scan.surfaces = [
            surface(Point2(0, 0), Point2(6, 0)), surface(Point2(6, 0), Point2(6, 4)),
            surface(Point2(6, 4), Point2(0, 4)), surface(Point2(0, 4), Point2(0, 0)),
        ]
        // Walked a little unevenly round a 3 × 1.5 m balcony outside the right-hand wall.
        let walk = [Point2(6.05, 1.0), Point2(7.5, 0.95), Point2(9.0, 1.05), Point2(9.05, 1.8), Point2(8.95, 2.5),
                    Point2(7.4, 2.55), Point2(6.0, 2.45), Point2(6.02, 1.7)]
        scan.outdoor = [ScanOutdoor(points: walk, story: 0, kind: "balcony")]
        let floor = PlanBuilder.build(scan).floors[0]
        guard let balcony = floor.rooms.first(where: { $0.isOutdoorArea }) else { return XCTFail("no balcony") }
        XCTAssertEqual(balcony.kind, .balcony)
        XCTAssertEqual(floor.area(of: balcony), 4.5, accuracy: 0.4)
        XCTAssertEqual(floor.internalArea, 24, accuracy: 0.1)
        // Every edge runs square to the house.
        let poly = floor.polygon(of: balcony)
        for i in poly.indices {
            let d = poly[(i + 1) % poly.count] - poly[i]
            XCTAssertTrue(abs(d.x) < 0.02 || abs(d.y) < 0.02)
        }
    }

    func testClimbIsStairsWhateverRoomIsUnderIt() {
        var samples: [(time: Double, height: Double)] = []
        for i in 0..<20 { samples.append((Double(i) * 0.5, 1.4)) }                     // walking the ground floor
        for i in 0..<12 { samples.append((10 + Double(i) * 0.5, 1.4 + Double(i) * 0.25)) } // climbing 2.75 m in 6 s
        for i in 0..<20 { samples.append((16 + Double(i) * 0.5, 4.15)) }                 // walking upstairs
        XCTAssertFalse(StairsDetector.onStairs(samples, at: 4))
        XCTAssertTrue(StairsDetector.onStairs(samples, at: 13))
        XCTAssertFalse(StairsDetector.onStairs(samples, at: 23))
    }

    func testRoomStopsAtAGlassDoorAndTheBalconyIsOutside() {
        var scan = ScanData()
        // A 4 × 4 bedroom whose right-hand wall the scanner lost: only the 2.4 m glass slider on it came back.
        scan.surfaces = [
            surface(Point2(0, 0), Point2(4, 0)), surface(Point2(0, 4), Point2(4, 4)), surface(Point2(0, 4), Point2(0, 0)),
            // A balcony beyond, 1.5 m deep, edged by a 1.0 m balustrade.
            surface(Point2(4, 0), Point2(5.5, 0), height: 1.0), surface(Point2(5.5, 0), Point2(5.5, 4), height: 1.0),
            surface(Point2(5.5, 4), Point2(4, 4), height: 1.0),
        ]
        scan.surfaces.append(ScanSurface(kind: .door, center: Point2(4, 2), axis: Point2(0, 1), width: 2.4, height: 2.1, centerY: 1.05, story: 0))
        scan.objects = [ScanObject(category: "bed", center: Point2(1.5, 2), rotation: 0, width: 1.5, depth: 2, story: 0)]
        var floor = PlanBuilder.build(scan).floors[0]
        floor.completePlan()
        XCTAssertEqual(floor.rooms.count, 2)
        let bed = floor.rooms.first { $0.kind == .bedroom }
        let balcony = floor.rooms.first { $0.kind == .balcony }
        XCTAssertNotNil(bed)
        XCTAssertNotNil(balcony)
        if let bed { XCTAssertEqual(floor.area(of: bed), 16, accuracy: 0.3) }
        if let balcony { XCTAssertEqual(floor.area(of: balcony), 6, accuracy: 0.3) }
        XCTAssertEqual(floor.internalArea, 16, accuracy: 0.3)
        XCTAssertTrue(floor.walls.contains { $0.isLow })
    }

    func testOverlappingCupboardsAreOne() {
        var scan = ScanData()
        scan.surfaces = [
            surface(Point2(0, 0), Point2(4, 0)), surface(Point2(4, 0), Point2(4, 3)),
            surface(Point2(4, 3), Point2(0, 3)), surface(Point2(0, 3), Point2(0, 0)),
        ]
        scan.objects = [
            ScanObject(category: "storage", center: Point2(0.4, 0.5), rotation: 0, width: 0.6, depth: 0.9, story: 0),
            ScanObject(category: "storage", center: Point2(0.45, 0.55), rotation: 0, width: 0.5, depth: 0.8, story: 0),
            ScanObject(category: "storage", center: Point2(3.5, 2.5), rotation: 0, width: 0.6, depth: 0.6, story: 0),
        ]
        let floor = PlanBuilder.build(scan).floors[0]
        XCTAssertEqual(floor.icons.filter { FixtureSymbols.isBuiltIn($0.symbol) }.count, 2)
    }

    func testPartOfARoomCanBeMadeOutside() {
        var f = Floor(name: "First")
        _ = f.addWall(from: Point2(0, 0), to: Point2(6, 0), snap: 0.01)
        _ = f.addWall(from: Point2(6, 0), to: Point2(6, 4), snap: 0.01)
        _ = f.addWall(from: Point2(6, 4), to: Point2(0, 4), snap: 0.01)
        _ = f.addWall(from: Point2(0, 4), to: Point2(0, 0), snap: 0.01)
        guard let room = f.addRoom(at: Point2(2, 2), kind: .bedroom) else { return XCTFail("no room") }
        let outside = f.splitOffOutdoor(room, from: Point2(4.5, 0), to: Point2(4.5, 4))
        XCTAssertNotNil(outside)
        XCTAssertEqual(f.rooms.count, 2)
        XCTAssertEqual(f.rooms.first { $0.id == outside }?.kind, .balcony)
        XCTAssertEqual(f.internalArea, 18, accuracy: 0.05)
        XCTAssertFalse(f.walls.contains { $0.isDivider })
        // A void is left out of the internal size too.
        if let inner = f.rooms.first(where: { $0.id != outside }) {
            f.setVoid(inner.id, true)
            XCTAssertEqual(f.internalArea, 0, accuracy: 0.05)
        }
    }

    func testAWholeRunOfWallMovesTogetherAndRoomsStaySquare() {
        var f = Floor(name: "Ground")
        // Three rooms in a row along the top (each 3 wide, 3 deep) over one long room below (9 × 4).
        // The wall between them at y = 3 is three pieces, split where the two partitions meet it.
        _ = f.addWall(from: Point2(0, 0), to: Point2(9, 0), snap: 0.01)
        _ = f.addWall(from: Point2(9, 0), to: Point2(9, 7), snap: 0.01)
        _ = f.addWall(from: Point2(9, 7), to: Point2(0, 7), snap: 0.01)
        _ = f.addWall(from: Point2(0, 7), to: Point2(0, 0), snap: 0.01)
        _ = f.addWall(from: Point2(0, 3), to: Point2(9, 3), snap: 0.01)
        _ = f.addWall(from: Point2(3, 0), to: Point2(3, 3), snap: 0.01)
        _ = f.addWall(from: Point2(6, 0), to: Point2(6, 3), snap: 0.01)
        f.adoptNewRooms()
        XCTAssertEqual(f.rooms.count, 4)
        let pieces = f.walls.filter { w in
            guard let e = f.ends(of: w) else { return false }
            return abs(e.0.y - 3) < 1e-6 && abs(e.1.y - 3) < 1e-6
        }
        XCTAssertEqual(pieces.count, 3)
        XCTAssertEqual(Set(f.run(of: pieces[1].id)), Set(pieces.map(\.id)))

        // Slide the whole run half a metre down the page.
        guard let e = f.ends(of: pieces[1]) else { return XCTFail() }
        let n = (e.1 - e.0).normalized.perpendicular
        XCTAssertTrue(f.moveRun(pieces[1].id, by: n.y > 0 ? 0.5 : -0.5))
        // All three pieces are still on one line, at y = 3.5.
        for id in pieces.map(\.id) {
            guard let w = f.wall(id), let ends = f.ends(of: w) else { return XCTFail() }
            XCTAssertEqual(ends.0.y, 3.5, accuracy: 1e-6)
            XCTAssertEqual(ends.1.y, 3.5, accuracy: 1e-6)
        }
        // Every wall is still level or upright, so every room kept its right angles.
        for w in f.walls {
            guard let ends = f.ends(of: w) else { continue }
            XCTAssertTrue(abs(ends.0.x - ends.1.x) < 1e-6 || abs(ends.0.y - ends.1.y) < 1e-6)
        }
        XCTAssertEqual(f.rooms.count, 4)
        XCTAssertEqual(f.internalArea, 63, accuracy: 0.01)
        let top = f.rooms.map { f.area(of: $0) }.sorted()
        XCTAssertEqual(top[0], 10.5, accuracy: 0.01)
        XCTAssertEqual(top[3], 31.5, accuracy: 0.01)
    }

    func testGlassMarkedInTheScanIsARoomEdge() throws {
        // A 4 × 4 room open on its right side, which is all glass the scanner could not see.
        let json: [String: Any] = [
            "structure": ["walls": [], "doors": [], "windows": [], "openings": [], "objects": [], "sections": []],
            "beleef": ["glassWalls": [["points": [[4.0, 0.0], [4.0, 4.0]], "level": 0, "floorY": 0.0]]],
        ]
        _ = json
        var scan = ScanData()
        scan.surfaces = [surface(Point2(0, 0), Point2(4, 0)), surface(Point2(0, 4), Point2(4, 4)), surface(Point2(0, 4), Point2(0, 0))]
        var glass = surface(Point2(4, 0), Point2(4, 4), height: 2.4)
        glass.glass = true
        scan.surfaces.append(glass)
        let floor = PlanBuilder.build(scan).floors[0]
        XCTAssertEqual(floor.rooms.count, 1)
        XCTAssertEqual(floor.internalArea, 16, accuracy: 0.1)
        XCTAssertEqual(floor.walls.filter(\.isGlass).count, 1)
        // Saved and loaded, it is still glass; a wall saved before glass existed loads as solid.
        let data = try JSONEncoder().encode(floor.walls.first { $0.isGlass }!)
        XCTAssertTrue(try JSONDecoder().decode(Wall.self, from: data).isGlass)
    }

    func testCuesFitTheRoom() {
        // Oven and cupboards only in a kitchen.
        XCTAssertEqual(RoomCues.cues(for: .kitchen).first, .cupboards)
        XCTAssertFalse(RoomCues.cues(for: .bedroom).contains(.cupboards))
        XCTAssertFalse(RoomCues.cues(for: .bathroom).contains(.cupboards))
        XCTAssertEqual(RoomCues.cues(for: .bedroom).first, .wardrobe)
        XCTAssertEqual(RoomCues.cues(for: .bathroom).first, .wetArea)
        XCTAssertFalse(RoomCues.cues(for: .kitchen).contains(.wetArea))
        // No room known: nothing room-specific, unless what the scanner sees says what room it is.
        XCTAssertTrue(RoomCues.cues(for: nil, seen: []).isEmpty)
        XCTAssertTrue(RoomCues.cues(for: nil, seen: ["chair", "table"]).isEmpty)
        XCTAssertEqual(RoomCues.cues(for: nil, seen: ["bed"]).first, .wardrobe)
        XCTAssertEqual(RoomCues.cues(for: nil, seen: ["oven", "sink"]).first, .cupboards)
        XCTAssertEqual(RoomCues.cues(for: nil, seen: ["toilet", "sink"]).first, .wetArea)
        XCTAssertEqual(RoomCues.kind(forRoomNamed: "Bedroom 2"), .bedroom)
        XCTAssertNil(RoomCues.kind(forRoomNamed: ""))

        // While filming a bedroom the oven reminder never comes up, and no reminder outstays four seconds.
        var picker = CuePicker()
        var shown: [InspectionCue] = []
        var longest = 0.0, run = 0.0
        var last = InspectionCue.none
        for step in 0..<80 {
            let t = Double(step) * 0.5
            let reading = FrameReading(brightness: 0.5, sharpness: 0.01, contrast: 0.3, rotation: 0.1, change: 0.02,
                                       room: "Bedroom 1", secondsInRoom: t)
            let cue = picker.update(reading, time: t)
            if cue != .none { shown.append(cue) }
            run = cue != .none && cue == last ? run + 0.5 : 0
            longest = max(longest, run)
            last = cue
        }
        XCTAssertFalse(shown.contains(.cupboards))
        XCTAssertTrue(shown.contains(.wardrobe))
        XCTAssertLessThanOrEqual(longest, 4.5)
    }

    // MARK: Inside and outside from the mesh

    /// A 4 x 4.2 m space as the scanner saw it through a glass door: 4 x 3 m of bedroom under a
    /// ceiling and a 4 x 1.2 m strip beyond with floor but open sky.
    private func roomWithBalconyGrid(glassOnLine: Bool) -> (Floor, MeshGrid) {
        var f = Floor(name: "First Floor", level: 1)
        let pts = [Point2(0, 0), Point2(4, 0), Point2(4, 4.2), Point2(0, 4.2)]
        for i in pts.indices { _ = f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.01) }
        f.adoptNewRooms()
        f.renumberRooms()
        let cols = 40, rows = 42
        var flags = [UInt8](repeating: 0, count: cols * rows)
        for r in 0..<rows {
            for c in 0..<cols {
                var v = MeshGrid.floor
                if r < 30 { v |= MeshGrid.ceiling }
                if glassOnLine, r == 30 { v |= MeshGrid.glass }
                flags[r * cols + c] = v
            }
        }
        let level = MeshGrid.Level(floorY: 0, minX: 0, minZ: 0, cols: cols, rows: rows, flags: flags,
                                   tops: [UInt8](repeating: 0, count: cols * rows))
        return (f, MeshGrid(cell: 0.1, levels: [level]))
    }

    func testOpenSkyBeyondALineBecomesABalcony() {
        var (f, grid) = roomWithBalconyGrid(glassOnLine: true)
        XCTAssertEqual(f.rooms.count, 1)
        let out = MeshGridPass.apply(to: &f, grid: grid, level: grid.levels[0], transform: PlanTransform(), upper: false)
        XCTAssertEqual(out.balconies, 1)
        XCTAssertEqual(f.rooms.count, 2)
        let balcony = f.rooms.first { $0.kind == .balcony }
        XCTAssertNotNil(balcony)
        if let balcony {
            XCTAssertEqual(f.area(of: balcony), 4.8, accuracy: 0.7)
        }
        let inner = f.rooms.first { $0.kind != .balcony }
        if let inner { XCTAssertEqual(f.area(of: inner), 12.0, accuracy: 0.7) }
        // The line between them is glass, and it waits for a keep or remove.
        let check = f.checks?.first
        XCTAssertEqual(check?.kind, "balcony")
        XCTAssertEqual(check.flatMap { $0.wallID }.flatMap { f.wall($0) }?.isGlass, true)
        // Internal size no longer counts the balcony.
        XCTAssertEqual(f.internalArea, 12.0, accuracy: 0.7)
        // A second pass changes nothing.
        let again = MeshGridPass.apply(to: &f, grid: grid, level: grid.levels[0], transform: PlanTransform(), upper: false)
        XCTAssertEqual(again.balconies, 0)
        // "Remove" puts the one room back.
        if let id = check?.id { f.removeCheck(id) }
        XCTAssertEqual(f.rooms.filter { !$0.isSection }.count, 1)
        XCTAssertEqual(f.checks?.count, 0)
    }

    func testNoCeilingAnywhereIsNotTrusted() {
        // The user never pointed the phone up: nothing may be called outside.
        var (f, grid) = roomWithBalconyGrid(glassOnLine: false)
        for i in grid.levels[0].flags.indices { grid.levels[0].flags[i] = MeshGrid.floor }
        let out = MeshGridPass.apply(to: &f, grid: grid, level: grid.levels[0], transform: PlanTransform(), upper: false)
        XCTAssertEqual(out.balconies, 0)
        XCTAssertEqual(f.rooms.count, 1)
    }

    func testMeshColumnsMakeALevelAndSurviveTheScanFile() {
        var columns = MeshColumns()
        for ix in 0..<30 {
            for iz in 0..<30 {
                let x = Double(ix) * 0.1 + 0.05, z = Double(iz) * 0.1 + 0.05
                columns.add(x: x, y: 0.02, z: z, kind: .floor)
                if iz < 20 { columns.add(x: x, y: 2.6, z: z, kind: .down) }
            }
        }
        // A balustrade 1 m high along the far edge.
        for ix in 0..<30 {
            for h in stride(from: 0.1, through: 0.9, by: 0.2) {
                columns.add(x: Double(ix) * 0.1 + 0.05, y: h, z: 2.95, kind: .upright)
            }
        }
        let grid = columns.grid()
        XCTAssertEqual(grid?.levels.count, 1)
        guard let grid, let level = grid.levels.first else { return }
        XCTAssertEqual(level.floorY, 0, accuracy: 0.2)
        XCTAssertTrue(level.bits(5, 5, reach: 0) & MeshGrid.ceiling != 0)
        XCTAssertTrue(level.bits(5, 25, reach: 0) & MeshGrid.ceiling == 0)
        XCTAssertTrue(level.bits(5, 25, reach: 0) & MeshGrid.floor != 0)
        XCTAssertEqual(level.top(5, 29), 1.0, accuracy: 0.25)
        // Through the scan file and back.
        let back = MeshGrid(json: grid.json)
        XCTAssertEqual(back, grid)
        XCTAssertEqual(PlanTransform(angle: 0.3, pivot: Point2(2, 1), shift: Point2(-1, 4)).unapply(
            PlanTransform(angle: 0.3, pivot: Point2(2, 1), shift: Point2(-1, 4)).apply(Point2(3.5, -2))).x, 3.5, accuracy: 1e-9)
    }

    // MARK: Yard capture and select-and-type

    private func roughPath(_ corners: [Point2], steps: Int = 20) -> [Point2] {
        var out: [Point2] = []
        for i in corners.indices {
            let a = corners[i], b = corners[(i + 1) % corners.count]
            for k in 0..<steps {
                let t = Double(k) / Double(steps)
                // A small, repeatable wobble.
                let w = 0.03 * sin(Double(i * steps + k) * 1.7)
                out.append(Point2(a.x + (b.x - a.x) * t + w, a.y + (b.y - a.y) * t - w))
            }
        }
        return out
    }

    func testFingerDrawnShapesBecomeCleanOnes() {
        // A wobbly box becomes a level rectangle of about the right size.
        guard case .rect(let c, let w, let h, let turn)? = ShapeRecognizer.recognise(roughPath([Point2(0, 0), Point2(4, 0.2), Point2(4.1, 2), Point2(0.1, 2.1)])) else {
            return XCTFail("expected a rectangle")
        }
        XCTAssertEqual(turn, 0)
        XCTAssertEqual(w, 4, accuracy: 0.3)
        XCTAssertEqual(h, 2, accuracy: 0.3)
        XCTAssertEqual(c.x, 2.05, accuracy: 0.2)

        // A rough ring becomes a circle; a stretched one an oval.
        let ring = (0..<40).map { i -> Point2 in
            let t = Double(i) / 40 * 2 * .pi
            return Point2(3 * cos(t) + 0.05 * sin(7 * t), 3 * sin(t) + 0.05 * cos(5 * t))
        }
        guard case .circle(_, let r)? = ShapeRecognizer.recognise(ring) else { return XCTFail("expected a circle") }
        XCTAssertEqual(r, 3, accuracy: 0.2)
        let oval = (0..<40).map { i -> Point2 in
            let t = Double(i) / 40 * 2 * .pi
            return Point2(4 * cos(t), 2 * sin(t))
        }
        guard case .ellipse(_, let ow, let oh)? = ShapeRecognizer.recognise(oval) else { return XCTFail("expected an oval") }
        XCTAssertEqual(ow, 8, accuracy: 0.2)
        XCTAssertEqual(oh, 4, accuracy: 0.2)

        // An open stroke is a line; an L is a six-cornered outline; a scribble too short is nothing.
        let stroke = (0..<30).map { Point2(Double($0) * 0.2, Double($0) * 0.01) }
        guard case .line? = ShapeRecognizer.recognise(stroke) else { return XCTFail("expected a line") }
        guard case .polygon(let l)? = ShapeRecognizer.recognise(roughPath([Point2(0, 0), Point2(4, 0), Point2(4, 2), Point2(2, 2), Point2(2, 4), Point2(0, 4)])) else {
            return XCTFail("expected an outline")
        }
        XCTAssertEqual(l.count, 6)
        XCTAssertNil(ShapeRecognizer.recognise([Point2(0, 0), Point2(0, 0)]))
    }

    func testGroundProjectionRoundTrip() {
        // A camera 1.5 m up, looking along −z, tipped 40° down.
        let p = 40 * Double.pi / 180
        let cam = GroundCamera(position: Vec3(1, 1.5, 2), right: Vec3(1, 0, 0), up: Vec3(0, cos(p), -sin(p)), back: Vec3(0, sin(p), cos(p)),
                               fx: 500, fy: 500, cx: 320, cy: 240, width: 640, height: 480)
        guard let hit = cam.pixel(x: 1.3, z: 0.4, groundY: 0) else { return XCTFail("point should be in view") }
        XCTAssertEqual(hit.u, 388.5, accuracy: 1)
        XCTAssertEqual(hit.v, 267.5, accuracy: 1)
        guard let back = cam.ground(u: hit.u, v: hit.v, groundY: 0) else { return XCTFail("ray should meet the ground") }
        XCTAssertEqual(back.x, 1.3, accuracy: 1e-6)
        XCTAssertEqual(back.z, 0.4, accuracy: 1e-6)
        // Behind the camera, or beyond the reach, is not in the picture.
        XCTAssertNil(cam.pixel(x: 1, z: 4, groundY: 0))
        XCTAssertNil(cam.pixel(x: 1, z: -9, groundY: 0, maxRange: 4))
        // A ray at the horizon never lands.
        let level = GroundCamera(position: Vec3(0, 1.5, 0), right: Vec3(1, 0, 0), up: Vec3(0, 1, 0), back: Vec3(0, 0, 1),
                                 fx: 500, fy: 500, cx: 320, cy: 240, width: 640, height: 480)
        XCTAssertNil(level.ground(u: 320, v: 240, groundY: 0))
    }

    func testMosaicGridAndPlanTransform() {
        let grid = MosaicGrid.fit(path: [Point2(0, 0), Point2(10, 5)], reach: 4, scale: 0.025)!
        XCTAssertEqual(grid.origin.x, -4, accuracy: 1e-9)
        XCTAssertEqual(Double(grid.width), 720, accuracy: 1)
        XCTAssertEqual(Double(grid.height), 520, accuracy: 1)
        let cell = grid.cell(Point2(0, 0))!
        XCTAssertEqual(cell.col, 160)
        XCTAssertEqual(cell.row, 160)
        XCTAssertEqual(grid.point(col: 160, row: 160).x, 0.0125, accuracy: 1e-9)
        XCTAssertNil(grid.cell(Point2(-5, 0)))
        // A long walk is made coarser, never bigger than asked.
        let long = MosaicGrid.fit(path: [Point2(0, 0), Point2(200, 0)], reach: 4, scale: 0.025, maxSide: 2400)!
        XCTAssertLessThanOrEqual(long.width, 2400)
        XCTAssertGreaterThan(long.scale, 0.025)
        // Plan → scan undoes scan → plan.
        let t = PlanTransform(angle: 0.4, pivot: Point2(2, -1), shift: Point2(-3, 5))
        let q = t.unapply(t.apply(Point2(7.5, -2.25)))
        XCTAssertEqual(q.x, 7.5, accuracy: 1e-9)
        XCTAssertEqual(q.y, -2.25, accuracy: 1e-9)
    }

    func testOutdoorRules() {
        // A ceiling means inside, whatever else; open sky for a moment means outside.
        XCTAssertFalse(OutdoorRules.isOutside(ceiling: true, secondsWithoutWalls: 30, wasOutside: true))
        XCTAssertFalse(OutdoorRules.isOutside(ceiling: false, secondsWithoutWalls: 0.5, wasOutside: false))
        XCTAssertTrue(OutdoorRules.isOutside(ceiling: false, secondsWithoutWalls: 2, wasOutside: false))
        XCTAssertTrue(OutdoorRules.isOutside(ceiling: nil, secondsWithoutWalls: 7, wasOutside: false))
        XCTAssertFalse(OutdoorRules.isOutside(ceiling: nil, secondsWithoutWalls: 3, wasOutside: false))
        // Back at the front door only after having gone somewhere.
        XCTAssertFalse(OutdoorRules.backAtStart(start: Vec3(0, 1.4, 0), here: Vec3(0.5, 1.4, 0.2), farthest: 2))
        XCTAssertTrue(OutdoorRules.backAtStart(start: Vec3(0, 1.4, 0), here: Vec3(0.5, 1.4, 0.2), farthest: 9))
        XCTAssertFalse(OutdoorRules.backAtStart(start: Vec3(0, 1.4, 0), here: Vec3(0.5, 4.2, 0.2), farthest: 9))
        // The ground is where most of the low points are, not the odd one.
        var ys = [Double](repeating: 0.02, count: 40) + [-0.6, 0.9, 1.2]
        ys += (0..<10).map { 0.03 + Double($0) * 0.002 }
        XCTAssertEqual(OutdoorRules.groundHeight(samples: ys, cameraY: 1.5), 0.03, accuracy: 0.06)
        XCTAssertEqual(OutdoorRules.groundHeight(samples: [], cameraY: 1.5), 0.1, accuracy: 1e-9)
        // A fence with a corner is two straight runs.
        var cells: [Point2] = (0..<30).map { Point2(Double($0) * 0.2, 0) }
        cells += (1..<20).map { Point2(5.8, Double($0) * 0.2) }
        let runs = LineFit.segments(cells)
        XCTAssertEqual(runs.count, 2)
    }

    func testYardWordsAndShapeCommands() {
        XCTAssertEqual(YardWords.match("pool here")?.kind, .pool)
        XCTAssertEqual(YardWords.match("add a garden bed with a border")?.kind, .garden)
        XCTAssertEqual(YardWords.match("add a garden bed with a border")?.border, 0.3)
        XCTAssertEqual(YardWords.match("oval plunge pool")?.form, .ellipse)
        XCTAssertEqual(YardWords.match("oval plunge pool")?.label, "Plunge Pool")
        XCTAssertEqual(YardWords.match("pavers")?.kind, .pavers)
        XCTAssertEqual(YardWords.match("a pond")?.kind, .pond)
        XCTAssertNil(YardWords.match("something odd"))
        XCTAssertEqual(ShapeCommand.parse("make this oval"), .form(.ellipse))
        XCTAssertEqual(ShapeCommand.parse("add a 30 cm border"), .border(0.3))
        XCTAssertEqual(ShapeCommand.parse("make it 4 by 8"), .size(4, 8))
        XCTAssertEqual(ShapeCommand.parse("rename to plunge pool"), .rename("Plunge pool"))
        XCTAssertEqual(ShapeCommand.parse("remove"), .remove)

        // A rectangle can be resized, turned into an oval and given an edge, and keeps its place.
        var pool = SiteFeature.make(kind: .pool, form: .rect, center: Point2(10, 5), width: 6, height: 3)
        XCTAssertEqual(Geometry.area(pool.polygon), 18, accuracy: 1e-6)
        ShapeCommand.size(4, 8).apply(to: &pool)
        XCTAssertEqual(pool.width, 4, accuracy: 1e-9)
        XCTAssertEqual(Geometry.area(pool.polygon), 32, accuracy: 1e-6)
        ShapeCommand.form(.ellipse).apply(to: &pool)
        XCTAssertEqual(Geometry.area(pool.polygon), Double.pi * 2 * 4, accuracy: 0.3)
        XCTAssertEqual(pool.middle.x, 10, accuracy: 0.01)
        ShapeCommand.border(0.3).apply(to: &pool)
        XCTAssertLessThan(Geometry.area(pool.inset(by: 0.3)), Geometry.area(pool.polygon))
        pool.translate(by: Point2(1, 0))
        XCTAssertEqual(pool.frame?[0] ?? 0, 11, accuracy: 1e-9)
    }

    func testYardParserReadsTheAIsReply() {
        // The picture is 400 × 400 cells of 2.5 cm starting at (−2, −2); it was sent at half size.
        let grid = MosaicGrid(origin: Point2(-2, -2), scale: 0.025, width: 400, height: 400)
        let reply = """
        Here you go:
        {"features":[
          {"type":"pool","points":[[40,40],[120,41],[121,80],[40,80]],"confidence":0.9},
          {"type":"fence","shape":"line","points":[[0,10],[190,12]],"confidence":0.5},
          {"type":"tree","center":[150,150],"radius":20,"confidence":0.8},
          {"type":"unicorn","points":[[1,1],[2,2],[3,1]],"confidence":0.9},
          {"type":"lawn","points":[[1,1],[2,1],[2,2]],"confidence":0.9},
          {"type":"deck","points":[[10,100],[60,100],[60,160],[10,160]],"confidence":0.1}
        ]}
        """
        let upright = (a: Point2(-2, -1.3), b: Point2(8, -1.3))
        let found = YardParser.features(from: reply, grid: grid, sentScale: 2, uprights: [upright])
        XCTAssertEqual(found.map(\.kind), [.pool, .fence, .tree])
        // The pool is 80 × 40 sent pixels = 4 × 2 m, squared up into a true rectangle.
        XCTAssertEqual(found[0].form, .rect)
        XCTAssertEqual(found[0].width, 4, accuracy: 0.15)
        XCTAssertEqual(found[0].height, 2, accuracy: 0.15)
        XCTAssertNil(found[0].check)
        // The fence is pulled onto the upright the laser measured, and is marked to be checked.
        XCTAssertTrue(found[1].isLine)
        XCTAssertEqual(found[1].polygon[0].y, -1.3, accuracy: 1e-6)
        XCTAssertEqual(found[1].check, true)
        XCTAssertEqual(found[2].radius ?? 0, 1, accuracy: 1e-6)
        // What the user made is kept when the yard is read again.
        var mine = SiteFeature.make(kind: .pool, form: .rect, center: found[0].middle, width: 3, height: 2)
        mine.isManual = true
        let merged = YardParser.merge(found, into: [mine, found[2]])
        XCTAssertEqual(merged.filter { $0.kind == .pool }.count, 1)
        XCTAssertEqual(merged.first { $0.kind == .pool }?.id, mine.id)
        XCTAssertEqual(YardParser.features(from: "no json here", grid: grid).count, 0)
    }

    func testAGrannyFlatBecomesItsOwnBuilding() {
        var f = Floor(name: "Ground Floor")
        func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) {
            let pts = [Point2(x, y), Point2(x + w, y), Point2(x + w, y + h), Point2(x, y + h)]
            for i in pts.indices { _ = f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.01) }
        }
        box(0, 0, 10, 8)      // the house
        box(14, 10, 5, 4)     // a granny flat 4 m away
        box(10.5, 0, 1, 1)    // a tiny thing right beside the house stays with it
        _ = f.addRoom(at: Point2(5, 4), kind: .living)
        _ = f.addRoom(at: Point2(16, 12), kind: .bedroom)
        var project = Project(floors: [f])
        XCTAssertEqual(project.separateBuildings(), 1)
        XCTAssertEqual(project.floors.count, 2)
        XCTAssertEqual(project.floors[1].building, "Granny Flat")
        XCTAssertEqual(project.floors[1].walls.count, 4)
        XCTAssertEqual(project.floors[1].rooms.count, 1)
        XCTAssertEqual(project.floors[0].rooms.count, 1)
        XCTAssertEqual(project.floors[0].walls.count, 8)
        XCTAssertEqual(project.levelTitle(project.floors[0]), "Main House · Ground Floor")
        project.renameBuilding("Granny Flat", to: "Studio")
        XCTAssertEqual(project.floors[1].name, "Studio")
        // Running it again finds nothing new.
        XCTAssertEqual(project.separateBuildings(), 0)
    }
}

/// Cutting the logo out of a reference sheet, and placing things where the reference had them.
final class TemplateLayoutTests: XCTestCase {
    func testLogoBoxBecomesPixelsWithALittleRoom() {
        let r = LogoCut.pixelRect(box: [0.8, 0.05, 0.1, 0.05], width: 1000, height: 800, pad: 0.1)
        // 100 x 40 px at (800, 40), grown 10 px and 4 px a side.
        XCTAssertEqual(r, LogoCut.Pixels(x: 790, y: 36, w: 120, h: 48))
        // Kept on the image at the edge.
        let edge = LogoCut.pixelRect(box: [0.95, 0.0, 0.05, 0.05], width: 1000, height: 800, pad: 0.2)
        XCTAssertEqual(edge?.x, 940)
        XCTAssertEqual(edge?.y, 0)
        XCTAssertEqual((edge?.x ?? 0) + (edge?.w ?? 0), 1000)
        XCTAssertNil(LogoCut.pixelRect(box: [0.5, 0.5, 0.001, 0.001], width: 1000, height: 800))
        XCTAssertNil(LogoCut.pixelRect(box: [0.5, 0.5], width: 1000, height: 800))
    }

    /// White paper with a dark block from (x, y), w by h.
    private func sheet(width: Int, height: Int, block: (x: Int, y: Int, w: Int, h: Int)) -> [UInt8] {
        var px = [UInt8](repeating: 255, count: width * height * 4)
        for y in block.y..<(block.y + block.h) {
            for x in block.x..<(block.x + block.w) {
                let i = (y * width + x) * 4
                px[i] = 20; px[i + 1] = 40; px[i + 2] = 120
            }
        }
        return px
    }

    func testNearWhiteMarginIsTrimmed() {
        var px = sheet(width: 20, height: 10, block: (x: 4, y: 2, w: 9, h: 5))
        // A faint grey speck counts as paper.
        px[(8 * 20 + 18) * 4] = 240; px[(8 * 20 + 18) * 4 + 1] = 240; px[(8 * 20 + 18) * 4 + 2] = 240
        XCTAssertEqual(LogoCut.trimmed(rgba: px, width: 20, height: 10), LogoCut.Pixels(x: 4, y: 2, w: 9, h: 5))
        XCTAssertNil(LogoCut.trimmed(rgba: [UInt8](repeating: 255, count: 20 * 10 * 4), width: 20, height: 10))
    }

    func testPaperBecomesSeeThrough() {
        var px = sheet(width: 4, height: 1, block: (x: 1, y: 0, w: 2, h: 1))
        XCTAssertEqual(LogoCut.clearWhite(&px), 2)
        XCTAssertEqual(Array(px[0..<4]), [0, 0, 0, 0])
        XCTAssertEqual(Array(px[4..<8]), [20, 40, 120, 255], "the logo itself is untouched")
    }

    func testLayoutBoxesAreScaledToThePage() {
        let boxes = TemplateLayout.boxes(["plan": [0.1, 0.2, 0.6, 0.6], "logo": [0.8, 0.05, 0.15, 0.08]], pageWidth: 1000, pageHeight: 500)
        XCTAssertEqual(boxes["plan"], TemplateLayout.Rect(x: 100, y: 100, w: 600, h: 300))
        XCTAssertEqual(boxes["logo"]?.x ?? 0, 800, accuracy: 1e-9)
        XCTAssertNil(boxes["north"], "missing: the standard rule places it")
    }

    func testOverlappingOrBadBoxesFallBack() {
        let boxes = TemplateLayout.boxes([
            "plan": [0.1, 0.1, 0.8, 0.7],
            // The north symbol drawn inside the plan's box: not believed.
            "north": [0.5, 0.5, 0.05, 0.05],
            // Too small to be anything.
            "size": [0.8, 0.9, 0.001, 0.02],
            // Off the page.
            "address": [0.9, 0.9, 0.3, 0.05],
            "disclaimer": [0.05, 0.92, 0.9, 0.05],
        ], pageWidth: 1190, pageHeight: 842)
        XCTAssertNotNil(boxes["plan"])
        XCTAssertNil(boxes["north"])
        XCTAssertNil(boxes["size"])
        XCTAssertNil(boxes["address"])
        XCTAssertNotNil(boxes["disclaimer"])
        XCTAssertTrue(TemplateLayout.boxes(nil, pageWidth: 100, pageHeight: 100).isEmpty)
    }

    func testLogoFitsInsideItsBox() {
        let wide = TemplateLayout.fit(aspect: 4, in: TemplateLayout.Rect(x: 0, y: 0, w: 100, h: 100))
        XCTAssertEqual(wide, TemplateLayout.Rect(x: 0, y: 37.5, w: 100, h: 25))
        let tall = TemplateLayout.fit(aspect: 0.5, in: TemplateLayout.Rect(x: 0, y: 0, w: 100, h: 100))
        XCTAssertEqual(tall, TemplateLayout.Rect(x: 25, y: 0, w: 50, h: 100))
    }

    func testPromptAsksForTightBoxes() {
        XCTAssertTrue(TemplateParser.prompt(style: "2D colour").contains("tight"))
    }
}
