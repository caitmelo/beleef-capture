import XCTest
@testable import FloorPlanCore

/// Inspections that don't go to plan: rooms renamed between reports, tenants' belongings, more than one
/// video, and the inspector's own photos.
final class InspectionEdgeTests: XCTestCase {
    private func report(_ kind: InspectionKind = .ingoing, now: Date = Date()) -> ConditionReport {
        ConditionReport(kind: kind, address: "14 Short Street, Waterloo NSW 2017", now: now)
    }

    private func bedroomsReport(_ kind: InspectionKind, names: [String]) -> ConditionReport {
        var r = report(kind)
        let rows = ConditionReport.templateRooms.first { $0.0 == "Bedroom 1" }?.1 ?? ["walls", "floor coverings", "wardrobe"]
        r.rooms = names.map { ReportRoom(name: $0, items: rows.map { ReportItem(name: $0) }) }
        return r
    }

    // MARK: Rooms renamed between inspections (item 11)

    func testSamePlanRoomIsMatchedWhateverItIsCalled() {
        let home = UUID(), bed3Plan = UUID(), bed2Plan = UUID()
        var ingoing = bedroomsReport(.ingoing, names: ["Bedroom 2", "Bedroom 3"])
        ingoing.setPlanRoom(ingoing.rooms[0].id, plan: bed2Plan, home: home, size: 11)
        ingoing.setPlanRoom(ingoing.rooms[1].id, plan: bed3Plan, home: home, size: 9)
        var outgoing = bedroomsReport(.outgoing, names: ["Study", "Bedroom 2"])
        // The plan's Bed 3 is now the Study; Bedroom 2 is still Bedroom 2.
        outgoing.setPlanRoom(outgoing.rooms[0].id, plan: bed3Plan, home: home, size: 9)
        outgoing.setPlanRoom(outgoing.rooms[1].id, plan: bed2Plan, home: home, size: 11)
        let pairing = outgoing.pairing(with: ingoing)
        XCTAssertEqual(pairing.pairs[outgoing.rooms[0].id], ingoing.rooms[1].id)
        XCTAssertEqual(pairing.basis[outgoing.rooms[0].id], .planRoom)
        XCTAssertEqual(pairing.pairs[outgoing.rooms[1].id], ingoing.rooms[0].id)
        XCTAssertTrue(pairing.unsure.isEmpty)
    }

    func testAnotherScanIsMatchedByPositionSizeAndFixtures() {
        // Two different scans: the plan ids mean nothing, the rooms' place on the plan and size do.
        var ingoing = bedroomsReport(.ingoing, names: ["Bedroom 1", "Bedroom 3"])
        ingoing.setPlanRoom(ingoing.rooms[1].id, plan: UUID(), home: UUID(), size: 9.2)
        ingoing.setRoomCentre(ingoing.rooms[1].id, x: 6, y: 3)
        ingoing.rooms[1].items[0].start.comment = "Built-in desk alcove beside the window."
        var outgoing = bedroomsReport(.outgoing, names: ["Bedroom 1", "Study"])
        outgoing.setPlanRoom(outgoing.rooms[1].id, plan: UUID(), home: UUID(), size: 9.0)
        outgoing.setRoomCentre(outgoing.rooms[1].id, x: 6.4, y: 3.1)
        outgoing.rooms[1].items[0].end.comment = "Desk alcove with built-in shelf."
        let pairing = outgoing.pairing(with: ingoing)
        XCTAssertEqual(pairing.pairs[outgoing.rooms[0].id], ingoing.rooms[0].id)
        XCTAssertEqual(pairing.pairs[outgoing.rooms[1].id], ingoing.rooms[1].id)
        XCTAssertEqual(pairing.basis[outgoing.rooms[1].id], .likeness)
        XCTAssertNil(pairing.unsure[outgoing.rooms[1].id])
    }

    func testAGuessIsAskedAndThePickWins() {
        // Nothing but the room's place in the order: a guess, so the report asks.
        let ingoing = bedroomsReport(.ingoing, names: ["Bedroom 1", "Bedroom 2", "Bedroom 3"])
        var outgoing = bedroomsReport(.outgoing, names: ["Bedroom 1", "Bedroom 2", "Study"])
        outgoing.rooms[2].items = [ReportItem(name: "walls/picture hooks"), ReportItem(name: "floor coverings")]
        var pairing = outgoing.pairing(with: ingoing)
        let study = outgoing.rooms[2].id
        XCTAssertEqual(pairing.unsure[study]?.first, ingoing.rooms[2].id)
        // One tap: "Compare with: Bedroom 3".
        outgoing.setComparePick(study, with: ingoing.rooms[2].id)
        pairing = outgoing.pairing(with: ingoing)
        XCTAssertEqual(pairing.pairs[study], ingoing.rooms[2].id)
        XCTAssertEqual(pairing.basis[study], .picked)
        // "New room": nothing to compare with, and not asked again.
        outgoing.setComparePick(study, with: nil)
        pairing = outgoing.pairing(with: ingoing)
        XCTAssertNil(pairing.pairs[study])
        XCTAssertNil(pairing.unsure[study])
        XCTAssertEqual(outgoing.comparePick(for: study).picked, true)
        outgoing.setComparePick(study, with: nil, clear: true)
        XCTAssertEqual(outgoing.comparePick(for: study).picked, false)
    }

    func testWetRoomsAreNeverAGuessForADryRoom() {
        let a = RoomTraits(id: UUID(), name: "Bathroom", order: 2, count: 4, areaKey: "bathroom-1")
        let b = RoomTraits(id: UUID(), name: "Study", order: 2, count: 4, areaKey: "study-1")
        XCTAssertNil(RoomPairer.likeness(a, b))
        var far = RoomTraits(id: UUID(), name: "Bedroom 3", order: 2, count: 4, areaKey: "bedroom-3", centre: [0, 0])
        var near = far
        near.id = UUID()
        far.centre = [9, 9]
        XCTAssertNil(RoomPairer.likeness(far, near))
    }

    func testOutgoingComparisonUsesTheRenamedRoom() {
        let home = UUID(), plan = UUID()
        var ingoing = bedroomsReport(.ingoing, names: ["Bedroom 3"])
        ingoing.setPlanRoom(ingoing.rooms[0].id, plan: plan, home: home, size: 9)
        ingoing.rooms[0].items[0].start.undamaged = .yes
        var outgoing = bedroomsReport(.outgoing, names: ["Study"])
        outgoing.setPlanRoom(outgoing.rooms[0].id, plan: plan, home: home, size: 9)
        outgoing.rooms[0].items[0].end.undamaged = .no
        outgoing.rooms[0].items[0].end.comment = "Hole in the wall behind the door."
        let changes = Comparison.compare(ingoing, outgoing)
        let wall = changes.first { $0.item == outgoing.rooms[0].items[0].name }
        XCTAssertEqual(wall?.kind, .newDamage)
        XCTAssertEqual(wall?.before?.area, "Bedroom 3")
        // Bedroom 3 is not reported as missing from the outgoing report.
        XCTAssertFalse(changes.contains { $0.item == nil && $0.area == "Bedroom 3" })
    }

    // MARK: Tenant belongings are not the property's condition (item 12)

    func testBelongingsNeverMakeAnUndamagedOrCleanN() {
        // Boxes and toys over a floor that is otherwise fine: Y, not N.
        let boxes = InspectionFinding(room: "Bedroom 2", item: "floor coverings", clean: false, undamaged: false,
                                      comment: "Carpet appears clean and in good condition. Boxes and toys are stacked along the wall.")
        let a = TickConsistency.clutterIsNotDamage(TickConsistency.apply(boxes))
        XCTAssertEqual(a.undamaged, true)
        XCTAssertEqual(a.clean, true)
        // Nothing said either way about the floor itself: left for the inspector, never N.
        var clothes = InspectionFinding(room: "Bedroom 2", item: "floor coverings", clean: false, undamaged: false,
                                        comment: "Dirty clothes and shoes lie across the floor.")
        clothes.defects = ["dirt"]
        let b = TickConsistency.clutterIsNotDamage(TickConsistency.apply(clothes))
        XCTAssertNil(b.undamaged)
        XCTAssertNil(b.clean)
        XCTAssertFalse(DefectReader.defects(in: "Dirty clothes and shoes lie across the floor.").contains(.dirt))
        // The property's own surface dirty, or damaged, stays N whatever lies about.
        let stained = InspectionFinding(room: "Lounge", item: "floor coverings", clean: false, undamaged: true,
                                        comment: "Large stain on the carpet beside the tenant's sofa.")
        XCTAssertEqual(TickConsistency.clutterIsNotDamage(TickConsistency.apply(stained)).clean, false)
        let hole = InspectionFinding(room: "Lounge", item: "walls", clean: true, undamaged: false,
                                     comment: "Hole in the plaster behind the bookshelf.")
        XCTAssertEqual(TickConsistency.clutterIsNotDamage(TickConsistency.apply(hole)).undamaged, false)
        // Rubbish left behind is still a cleaning matter.
        let rubbish = InspectionFinding(room: "Garage", item: "floor", clean: false, undamaged: true,
                                        comment: "Boxes and rubbish left on the floor.")
        XCTAssertEqual(TickConsistency.clutterIsNotDamage(rubbish).clean, false)
        // "Washing machine" and "clothes line" are the property's, not belongings.
        XCTAssertFalse(TenantBelongings.mentions("Washing machine taps and clothes line in good order."))
    }

    func testPeriodicNotesMentionClutterOnlyWhenItHidSomething() {
        XCTAssertEqual(TenantBelongings.neutralNote("Clean and well kept. Toys and clothes on the floor."), "Clean and well kept.")
        XCTAssertEqual(TenantBelongings.neutralNote("Walls clean, no damage seen. Wardrobe obscured by stacked boxes."),
                       "Walls clean, no damage seen. " + TenantBelongings.obscuredNote)
        XCTAssertEqual(TenantBelongings.neutralNote("Bench clean and undamaged, with a few dishes beside the sink."), "Bench clean and undamaged.")
        // The note made from the rows says the same.
        var floor = ReportItem(name: ConditionReport.periodicRow)
        floor.start.clean = .yes
        floor.start.undamaged = .yes
        floor.start.comment = "Clean, no damage; boxes stacked against the far wall hid part of the carpet"
        let note = ConditionReport.routineNote(items: [floor], phase: .start)
        XCTAssertFalse(note.lowercased().contains("boxes"))
        XCTAssertTrue(note.hasSuffix(TenantBelongings.obscuredNote))
    }
}
