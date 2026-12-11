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

    // MARK: Several videos for one inspection (item 14)

    func testClipTimelineOffsetsAndClocks() {
        let nine = Date(timeIntervalSince1970: 1_800_000_000)
        var r = report()
        r.hasVideo = true
        r.videoSeconds = 300
        // A first video filmed at nine, then one from the library filmed at 9:20 for two minutes.
        r.editEdge { $0.clips = [ReportClip(start: 0, seconds: 300, filmedAt: nine.addingTimeInterval(300), startedAt: nil)] }
        let at = ClipTimeline.offsets(videoSeconds: r.videoSeconds, stillCount: 120)
        XCTAssertEqual(at.time, 300, accuracy: 0.001)
        XCTAssertEqual(at.index, 120)
        r.addClip(endingAt: 420, now: nine.addingTimeInterval(1320), startedAt: nine.addingTimeInterval(1200))
        let clips = r.clips
        XCTAssertEqual(clips.count, 2)
        XCTAssertEqual(clips[1].start, 300, accuracy: 0.001)
        XCTAssertEqual(clips[1].seconds, 120, accuracy: 0.001)
        // A still 30 s into the second clip was filmed at 9:20:30, not 9:05:30.
        XCTAssertEqual(ClipTimeline.clip(at: 330, in: clips)?.index, 1)
        XCTAssertEqual(ClipTimeline.clip(at: 330, in: clips)?.local ?? 0, 30, accuracy: 0.001)
        XCTAssertEqual(ClipTimeline.date(at: 330, in: clips), nine.addingTimeInterval(1230))
        XCTAssertEqual(ClipTimeline.date(at: 10, in: clips), nine.addingTimeInterval(10))
        let source = VideoSource(uploaded: false, filmedAt: nine, clips: clips)
        XCTAssertEqual(source.date(at: 330), nine.addingTimeInterval(1230))
        // Clock time back to the video: inside a clip, between clips (the end of the one before), before any.
        XCTAssertEqual(ClipTimeline.videoTime(at: nine.addingTimeInterval(60), in: clips) ?? -1, 60, accuracy: 0.001)
        XCTAssertEqual(ClipTimeline.videoTime(at: nine.addingTimeInterval(600), in: clips) ?? -1, 300, accuracy: 0.001)
        XCTAssertEqual(ClipTimeline.videoTime(at: nine.addingTimeInterval(1260), in: clips) ?? -1, 360, accuracy: 0.001)
        XCTAssertNil(ClipTimeline.videoTime(at: nine.addingTimeInterval(-5), in: clips))
        let window = ClipTimeline.window(clips)
        XCTAssertEqual(window?.start, nine)
        XCTAssertEqual(window?.end, nine.addingTimeInterval(1320 + 1800))
    }

    func testReadingTheNewClipKeepsTheRoomsBeforeIt() {
        let old = [RoomSpan(room: "Kitchen", start: 0), RoomSpan(room: "Bedroom 1", start: 120)]
        let fresh = [RoomSpan(room: "Bedroom 1", start: 300), RoomSpan(room: "Bathroom", start: 340)]
        let spans = ClipTimeline.spans(keeping: old, fresh: fresh)
        XCTAssertEqual(spans.map(\.room), ["Kitchen", "Bedroom 1", "Bathroom"])
        XCTAssertEqual(spans.last?.start ?? 0, 340, accuracy: 0.001)
        XCTAssertEqual(ClipTimeline.spans(keeping: nil, fresh: fresh), fresh)
    }

    func testANewClipFillsBlanksAndAddsProblems() {
        var r = report()
        let room = r.rooms[1]
        r.rooms[1].items[0].start = ItemState(clean: .yes, undamaged: .yes, working: .unset, comment: "Walls clean and intact.")
        let filledName = room.items[0].name, blankName = room.items[1].name
        let findings = [
            InspectionFinding(room: room.name, item: filledName, clean: true, undamaged: false, comment: "Hole near the light switch."),
            InspectionFinding(room: room.name, item: blankName, clean: true, undamaged: true, comment: nil),
        ]
        var plain = r
        plain.apply(findings, keepFilled: true)
        XCTAssertEqual(plain.rooms[1].items[0].start.undamaged, .yes)
        let before = r
        r.apply(findings, keepFilled: true, addFindings: true)
        XCTAssertEqual(r.rooms[1].items[0].start.undamaged, .no)
        XCTAssertEqual(r.rooms[1].items[0].start.comment, "Walls clean and intact. Hole near the light switch.")
        XCTAssertEqual(r.rooms[1].items[1].start.clean, .yes)
        XCTAssertTrue(r.isUncertain(r.rooms[1].items[0]))
        // Taken into the open report when nobody changed the row meanwhile; never over a change by hand.
        let merged = ConditionReport.merging(r, onto: before, since: before)
        XCTAssertEqual(merged.rooms[1].items[0].start.undamaged, .no)
        var typed = before
        typed.rooms[1].items[0].start.comment = "Freshly painted."
        let kept = ConditionReport.merging(r, onto: typed, since: before)
        XCTAssertEqual(kept.rooms[1].items[0].start.comment, "Freshly painted.")
    }

    // MARK: The inspector's own photos (item 15)

    func testPhotoTimeGivesTheRoomTheVideoWasIn() {
        let nine = Date(timeIntervalSince1970: 1_800_000_000)
        let clips = [ReportClip(start: 0, seconds: 600, filmedAt: nine.addingTimeInterval(600), startedAt: nine)]
        let spans = [RoomSpan(room: "Kitchen", start: 0), RoomSpan(room: "Bedroom 2", start: 200), RoomSpan(room: "Bedroom 3", start: 400)]
        XCTAssertEqual(OwnPhotoSorter.timeRoom(takenAt: nine.addingTimeInterval(250), clips: clips, spans: spans), "Bedroom 2")
        XCTAssertEqual(OwnPhotoSorter.timeRoom(takenAt: nine.addingTimeInterval(450), clips: clips, spans: spans), "Bedroom 3")
        // Ten minutes after filming stopped: the last room filmed.
        XCTAssertEqual(OwnPhotoSorter.timeRoom(takenAt: nine.addingTimeInterval(1200), clips: clips, spans: spans), "Bedroom 3")
        // An hour later, or the day before: not taken during the inspection.
        XCTAssertNil(OwnPhotoSorter.timeRoom(takenAt: nine.addingTimeInterval(4000), clips: clips, spans: spans))
        XCTAssertNil(OwnPhotoSorter.timeRoom(takenAt: nine.addingTimeInterval(-86400), clips: clips, spans: spans))
        XCTAssertTrue(OwnPhotoSorter.duringInspection(nine.addingTimeInterval(2300), clips: clips))
        XCTAssertFalse(OwnPhotoSorter.duringInspection(nine.addingTimeInterval(2500), clips: clips))
    }

    func testOwnPhotosGoToTheRightRoomAndRow() {
        let rows = ["walls/picture hooks", "built-in wardrobe/shelves", "floor coverings"]
        let rooms: [(name: String, rows: [String])] = [("Kitchen", ["bench tops/tiling", "sink/taps/disposal unit"]),
                                                      ("Bedroom 2", rows), ("Bedroom 3", rows)]
        // The AI says "a bedroom wardrobe"; the time says which bedroom.
        let robe = OwnPhotoGuess(room: "Bedroom 2", row: "wardrobe", sure: false)
        let spot = OwnPhotoSorter.place(robe, timeRoom: "Bedroom 3", rooms: rooms)
        XCTAssertEqual(spot?.room, 2)
        XCTAssertEqual(spot?.row, 1)
        // Sure it is the kitchen sink, though taken while the video was in a bedroom.
        let sink = OwnPhotoGuess(room: "Kitchen", row: "sink/taps/disposal unit", sure: true)
        XCTAssertEqual(OwnPhotoSorter.place(sink, timeRoom: "Bedroom 2", rooms: rooms)?.room, 0)
        // Not sure: the time wins.
        let wall = OwnPhotoGuess(room: "Kitchen", row: "walls", sure: false)
        XCTAssertEqual(OwnPhotoSorter.place(wall, timeRoom: "Bedroom 2", rooms: rooms)?.room, 1)
        XCTAssertEqual(OwnPhotoSorter.place(wall, timeRoom: "Bedroom 2", rooms: rooms)?.row, 0)
        // No AI: the time alone, with the room's photos.
        let alone = OwnPhotoSorter.place(nil, timeRoom: "Bedroom 3", rooms: rooms)
        XCTAssertEqual(alone?.room, 2)
        XCTAssertNil(alone?.row)
        XCTAssertNil(OwnPhotoSorter.place(nil, timeRoom: nil, rooms: rooms))
        let parsed = OwnPhotoSorter.parse(#"Here: {"photos": [{"n": 1, "room": "Bedroom 3", "row": "floor coverings", "sure": true}, {"n": 2, "room": "Unknown"}]}"#)
        XCTAssertEqual(parsed[1], OwnPhotoGuess(room: "Bedroom 3", row: "floor coverings", sure: true))
        XCTAssertEqual(parsed[2], OwnPhotoGuess(room: nil, row: nil, sure: false))
    }

    func testMoveToPutsAPhotoOnAnotherRow() {
        var r = report()
        let photo = ReportPhoto(fileName: "a.jpg", phase: .start, caption: "Close-up")
        r.addOwnPhoto(photo, room: 1, row: 0)
        XCTAssertEqual(r.rooms[1].items[0].photos.count, 1)
        let target = r.rooms[2]
        XCTAssertTrue(r.movePhoto(photo.id, toRoom: target.id, item: target.items[1].id))
        XCTAssertTrue(r.rooms[1].items[0].photos.isEmpty)
        XCTAssertEqual(r.rooms[2].items[1].photos.first?.id, photo.id)
        XCTAssertEqual(r.rooms[2].items[1].photos.first?.labelShown, true)
        XCTAssertTrue(r.movePhoto(photo.id, toRoom: target.id, item: nil))
        XCTAssertEqual(r.rooms[2].loosePhotos.map(\.id), [photo.id])
        XCTAssertFalse(r.movePhoto(UUID(), toRoom: target.id, item: nil))
    }
}
