import XCTest
@testable import FloorPlanCore

/// The testers' fix list: rooms filmed but left blank, grey and repeated photos, photos and comments
/// in the wrong room, and a stray wall and a thin strip on a floor plan.
final class InspectionFixesTests: XCTestCase {
    // MARK: Rooms by any name

    func testRoomNamesMatchTheReportsRooms() {
        let r = ConditionReport(kind: .ingoing, address: "1 Test St")
        func name(_ s: String) -> String? { r.matchRoom(named: s).map { r.rooms[$0].name } }
        XCTAssertEqual(name("Living room"), "Lounge room")
        XCTAssertEqual(name("Lounge room"), "Lounge room")
        XCTAssertEqual(name("Formal living"), "Lounge room")
        XCTAssertEqual(name("Family room"), "Lounge room")
        XCTAssertEqual(name("Entrance hall"), "Entrance / hall")
        XCTAssertEqual(name("Hallway"), "Entrance / hall")
        XCTAssertEqual(name("Dining"), "Dining room")
        XCTAssertEqual(name("Kitchen/dining"), "Kitchen")
        XCTAssertEqual(name("Bed 2"), "Bedroom 2")
        XCTAssertEqual(name("bedroom3"), "Bedroom 3")
        XCTAssertEqual(name("Master bedroom"), "Bedroom 1")
        XCTAssertEqual(name("Main bathroom"), "Bathroom")
        XCTAssertEqual(name("Master ensuite"), "Ensuite")
        XCTAssertEqual(name("Backyard"), "General")
        // Rooms this report doesn't have.
        XCTAssertNil(name("Study nook"))
        XCTAssertNil(name("Toilet"))
        XCTAssertNil(name("Garage"))
        XCTAssertNil(name("Bedroom 4"))
        // The old way still works, and the form's own lookup knows the other names too.
        XCTAssertEqual(r.roomIndex(named: "entrance/hall"), 0)
        XCTAssertEqual(r.roomIndex(named: "Living room").map { r.rooms[$0].name }, "Lounge room")
        XCTAssertNil(r.roomIndex(named: "Cellar"))
    }

    func testRoomsTheReportLacksAreAddedNotDropped() {
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        let filmed = ["Entrance hall", "Formal living", "Dining", "Kitchen", "Study nook", "Laundry", "Toilet", "Garage", "unknown"]
        let resolved = r.resolveFrameRooms(filmed)
        XCTAssertEqual(resolved, ["Entrance / hall", "Lounge room", "Dining room", "Kitchen", "Study nook", "Laundry", "Toilet", "Garage", "Garage"])
        let names = r.rooms.map(\.name)
        for added in ["Study nook", "Toilet", "Garage"] { XCTAssertTrue(names.contains(added), added) }
        // Added ahead of Security and General.
        XCTAssertLessThan(names.firstIndex(of: "Garage")!, names.firstIndex(of: "Security / safety")!)
        let toilet = r.rooms.first { $0.name == "Toilet" }!
        XCTAssertTrue(toilet.items.contains { $0.name == "toilet/cistern/seat" })
        let garage = r.rooms.first { $0.name == "Garage" }!
        XCTAssertTrue(garage.items.contains { $0.name.contains("garage door") })
        // A second time adds nothing.
        let count = r.rooms.count
        _ = r.resolveFrameRooms(["Study", "WC", "Carport"])
        XCTAssertEqual(r.rooms.count, count)

        // Findings for those rooms now land.
        let matched = r.apply([InspectionFinding(room: "Study nook", item: "walls/picture hooks", clean: true, undamaged: true),
                               InspectionFinding(room: "Living room", item: "floor coverings", clean: true)])
        XCTAssertEqual(matched, 2)
        XCTAssertEqual(r.rooms.first { $0.name == "Lounge room" }!.items.first { $0.name == "floor coverings" }!.start.clean, .yes)
    }

    func testAShortPeriodicGetsOneRowForANewRoom() {
        var r = ConditionReport(kind: .periodic, address: "1 Test St")
        let i = r.resolveRoom(named: "Garage")!
        XCTAssertEqual(r.rooms[i].items.map(\.name), [ConditionReport.periodicRow])
        XCTAssertLessThan(i, r.rooms.firstIndex { $0.name == "Outside" }!)
        XCTAssertNil(r.resolveRoom(named: "Unknown"))
    }

    func testFilmedRoomsAreNeverShownAsUntouched() {
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        r.hasVideo = true
        r.roomSpans = [RoomSpan(room: "Entrance / hall", start: 0), RoomSpan(room: "Lounge room", start: 20)]
        let lounge = r.rooms.first { $0.name == "Lounge room" }!
        let bed = r.rooms.first { $0.name == "Bedroom 3" }!
        XCTAssertTrue(r.wasFilmed(lounge))
        XCTAssertFalse(r.wasFilmed(bed))
        XCTAssertTrue(r.roomStatus(lounge).hasPrefix("Filmed"))
        XCTAssertEqual(r.roomStatus(bed), "Not filmed")
        // A room with a photo counts as filmed too.
        let b = r.rooms.firstIndex { $0.name == "Bedroom 3" }!
        r.rooms[b].loosePhotos.append(ReportPhoto(fileName: "p.jpg", time: 40, phase: .start))
        XCTAssertTrue(r.wasFilmed(r.rooms[b]))
        // Without a video nothing was filmed: "Not checked" as before.
        var plain = ConditionReport(kind: .ingoing, address: "1 Test St")
        plain.hasVideo = false
        XCTAssertEqual(plain.roomStatus(plain.rooms[1]), "Not checked")
    }

    func testRenamingARoomRenamesItEverywhere() {
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        let id = r.rooms[1].id
        r.roomSpans = [RoomSpan(room: "Lounge room", start: 3)]
        r.addPin(room: "Lounge room", itemKey: nil, time: 4, screen: Point2(0.5, 0.5), track: nil)
        r.areaNotes = [AreaNote(room: "Lounge room", time: 5, x: 0.1, y: 0.1, width: 0.2, height: 0.2)]
        r.spokenNotes = [SpokenNote(room: "Lounge room", time: 6, text: "Smells of smoke")]
        XCTAssertTrue(r.renameRoom(id, to: "  Formal living "))
        XCTAssertEqual(r.rooms[1].name, "Formal living")
        XCTAssertEqual(r.roomSpans?.first?.room, "Formal living")
        XCTAssertEqual(r.pinList.first?.room, "Formal living")
        XCTAssertEqual(r.areaNotes?.first?.room, "Formal living")
        XCTAssertEqual(r.spokenNotes?.first?.room, "Formal living")
        XCTAssertFalse(r.renameRoom(id, to: "   "))
    }

    // MARK: Comments about another room

    func testCommentsDontNameOtherRooms() {
        XCTAssertEqual(CommentScrub.scrub("Bedroom doorway frame clean, no damage", room: "Entrance / hall"), "Doorway frame clean, no damage")
        XCTAssertEqual(CommentScrub.scrub("Ceiling and light fittings in living area clean", room: "Kitchen"), "Ceiling and light fittings clean")
        XCTAssertEqual(CommentScrub.scrub("Blinds in the living area intact", room: "Kitchen"), "Blinds intact")
        // Its own room's name stays, and so does a word that is part of a row's name.
        XCTAssertEqual(CommentScrub.scrub("Kitchen bench clean", room: "Kitchen"), "Kitchen bench clean")
        XCTAssertEqual(CommentScrub.scrub("Bedroom carpet clean", room: "Bedroom 2"), "Bedroom carpet clean")
        XCTAssertEqual(CommentScrub.scrub("Garage door intact", room: "General", items: ["garage/carport/storeroom"]), "Garage door intact")
        XCTAssertEqual(CommentScrub.scrub("Carpet stain near window", room: "Lounge room"), "Carpet stain near window")
    }

    func testTheParserTakesOtherRoomsOutOfComments() {
        let text = #"[{"item": "doorway frames", "clean": true, "undamaged": true, "comment": "Bedroom doorway frame clean, no damage", "frameIndex": 1}]"#
        let found = FindingParser.findings(from: text, room: "Entrance / hall", items: ["doorway frames", "floor coverings"], photoIndexes: [4])
        XCTAssertEqual(found.first?.comment, "Doorway frame clean, no damage")
    }

    // MARK: Photos

    private func picture(_ f: (Int, Int) -> UInt8, w: Int = 64, h: Int = 48) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w { out[y * w + x] = f(x, y) } }
        return out
    }

    func testGreyDarkAndBusyFrames() {
        let grey = FrameQuality.measure(gray: picture { _, _ in 128 }, width: 64, height: 48)
        XCTAssertTrue(grey.isUniform)
        XCTAssertFalse(grey.isUsable)
        let dark = FrameQuality.measure(gray: picture { x, y in UInt8((x + y) % 2 == 0 ? 10 : 30) }, width: 64, height: 48)
        XCTAssertTrue(dark.isDark)
        let room = FrameQuality.measure(gray: picture { x, y in UInt8((x / 8 + y / 8) % 2 == 0 ? 40 : 220) }, width: 64, height: 48)
        XCTAssertTrue(room.isUsable)
        XCTAssertGreaterThan(room.sharpness, grey.sharpness)
        // The same picture hashes the same; a different one doesn't.
        let again = FrameQuality.measure(gray: picture { x, y in UInt8((x / 8 + y / 8) % 2 == 0 ? 42 : 218) }, width: 64, height: 48)
        XCTAssertLessThanOrEqual(FrameQuality.distance(room.hash, again.hash), 2)
        let other = FrameQuality.measure(gray: picture { x, _ in UInt8(255 - x * 4) }, width: 64, height: 48)
        XCTAssertGreaterThan(FrameQuality.distance(room.hash, other.hash), 10)
    }

    private func q(_ hash: UInt64, sharp: Double = 0.02, spread: Double = 0.2, mean: Double = 0.5) -> FrameQuality {
        FrameQuality(mean: mean, spread: spread, sharpness: sharp, hash: hash)
    }

    func testEachPhotoIsUsedOnceGoodAndInItsRoom() {
        // Hall 0–6 s (the first still grey as the camera starts), kitchen 8–20 s.
        let frames = [
            PhotoCandidate(index: 0, time: 0, room: "Entrance / hall", quality: q(0, spread: 0.01)),
            PhotoCandidate(index: 1, time: 2, room: "Entrance / hall", quality: q(0x00FF)),
            PhotoCandidate(index: 2, time: 4, room: "Entrance / hall", quality: q(0x00FF)),
            PhotoCandidate(index: 3, time: 6, room: "Entrance / hall", quality: q(0xFF0000)),
            PhotoCandidate(index: 4, time: 8, room: "Kitchen", quality: q(0xF0F0F0F0)),
            PhotoCandidate(index: 5, time: 10, room: "Kitchen", quality: q(0x0F0F0F0F, sharp: 0.0001)),
            PhotoCandidate(index: 6, time: 12, room: "Kitchen", quality: q(0xFFFF_0000_0000)),
            PhotoCandidate(index: 7, time: 14, room: "Kitchen", quality: q(0x0000_FFFF_0000_0000)),
            PhotoCandidate(index: 8, time: 16, room: "Kitchen", quality: q(0xAAAA_AAAA)),
            PhotoCandidate(index: 9, time: 18, room: "Kitchen", quality: q(0x5555_5555_0000_0000)),
        ]
        var plan = PhotoPlanner(frames: frames)
        // The grey still is never chosen: the nearest good one is.
        XCTAssertEqual(plan.pick(near: 0, room: "Entrance / hall"), 1)
        // Still 2 is the same view as still 1: the next different one comes instead.
        XCTAssertEqual(plan.pick(near: 2, room: "Entrance / hall"), 3)
        // Nothing different is left in the hall: no photo rather than a repeat.
        XCTAssertNil(plan.pick(near: 2, room: "Entrance / hall"))
        // Three kitchen rows pointing at one still get three different stills.
        let a = plan.pick(near: 6, room: "Kitchen"), b = plan.pick(near: 6, room: "Kitchen"), c = plan.pick(near: 6, room: "Kitchen")
        XCTAssertEqual(a, 6)
        XCTAssertNotNil(b)
        XCTAssertNotNil(c)
        XCTAssertEqual(Set([a, b, c].compactMap { $0 }).count, 3)
        // The smeared still is never one of them.
        XCTAssertFalse([a, b, c].contains(5))
        // A kitchen row pointing at a hall still gets a kitchen still.
        var fresh = PhotoPlanner(frames: frames)
        let k = fresh.pick(near: 3, room: "Kitchen")
        XCTAssertEqual(frames.first { $0.index == k }?.room, "Kitchen")
    }

    func testSeveralPhotosPerRoomSpreadThroughIt() {
        var frames: [PhotoCandidate] = []
        for i in 0..<30 {
            frames.append(PhotoCandidate(index: i, time: Double(i) * 2, room: "Lounge room", quality: q(UInt64(1) << UInt64(i % 64) | (UInt64(i) << 40))))
        }
        var plan = PhotoPlanner(frames: frames)
        plan.sameView = 0
        let picked = plan.gallery(room: "Lounge room", want: 5)
        XCTAssertEqual(picked.count, 5)
        let times = picked.map { Double($0) * 2 }
        XCTAssertLessThan(times.first!, 15)
        XCTAssertGreaterThan(times.last!, 45)
        XCTAssertEqual(Set(picked).count, 5)
        // Asking again gives only different stills.
        let more = plan.gallery(room: "Lounge room", want: 3)
        XCTAssertTrue(Set(more).isDisjoint(with: Set(picked)))
    }

    func testRoomReadingsAreSmoothed() {
        let raw = ["Hall", "Hall", "Kitchen", "Hall", "Hall", "Kitchen", "Kitchen", "Kitchen", "Lounge", "Kitchen", "Kitchen", "Toilet", "Garage", "Garage"]
        let out = RoomSegments.smooth(raw)
        XCTAssertEqual(Array(out[0..<5]), ["Hall", "Hall", "Hall", "Hall", "Hall"])
        XCTAssertEqual(out[8], "Kitchen")
        // A quick look into the only toilet is kept.
        XCTAssertEqual(out[11], "Toilet")
        XCTAssertEqual(Array(out[12...]), ["Garage", "Garage"])
    }

    func testRoomLabelsAreRead() {
        let a = FindingParser.roomLabels(from: "```json\n[{\"photo\": 1, \"room\": \"Kitchen\"}, {\"photo\": 2, \"room\": \"Study nook\"}]\n```")
        XCTAssertEqual(a[1], "Kitchen")
        XCTAssertEqual(a[2], "Study nook")
        let b = FindingParser.roomLabels(from: #"{"1": "Garage", "2": "Toilet"}"#)
        XCTAssertEqual(b[2], "Toilet")
    }

    // MARK: Floor plan

    private func ring(_ f: inout Floor, _ pts: [Point2]) {
        for i in pts.indices { f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.02) }
    }

    func testAStrayWallOutsideThePlanIsFlaggedAndTidiedAway() {
        var f = Floor(name: "Ground Floor")
        ring(&f, [Point2(0, 0), Point2(6, 0), Point2(6, 5), Point2(0, 5)])
        _ = f.addRoom(at: Point2(3, 2), kind: .living)
        // A three-part line off to the left, joined to nothing.
        f.addWall(from: Point2(-3, 0.5), to: Point2(-3, 4.5), snap: 0.02)
        f.addWall(from: Point2(-3, 4.5), to: Point2(-2, 4.5), snap: 0.02)
        f.addWall(from: Point2(-2, 4.5), to: Point2(-2, 6.5), snap: 0.02)
        XCTAssertEqual(f.strayWallGroups().count, 1)
        XCTAssertTrue(PlanQuality.check(f).contains { $0.kind == .strayWall })
        let before = f.walls.count
        let done = f.tidyForQuality()
        XCTAssertTrue(done.contains { $0.contains("stray") }, "\(done)")
        XCTAssertEqual(f.walls.count, before - 3)
        XCTAssertFalse(PlanQuality.check(f).contains { $0.kind == .strayWall })
        XCTAssertEqual(f.rooms.count, 1)
    }

    func testWallsOfRoomsAreNeverStray() {
        var f = Floor(name: "Ground Floor")
        ring(&f, [Point2(0, 0), Point2(6, 0), Point2(6, 5), Point2(0, 5)])
        _ = f.addRoom(at: Point2(3, 2), kind: .living)
        // A balcony beside it, its own room.
        ring(&f, [Point2(-3, 0), Point2(-1, 0), Point2(-1, 3), Point2(-3, 3)])
        _ = f.addRoom(at: Point2(-2, 1), kind: .balcony)
        XCTAssertTrue(f.strayWallGroups().isEmpty)
    }

    func testAThinStripOutOfAKitchenIsFlagged() {
        // A 4 × 4 m kitchen with a 0.5 m wide, 4 m long strip out of its top.
        let spike = [Point2(0, 0), Point2(4, 0), Point2(4, 4), Point2(2.5, 4), Point2(2.5, 8), Point2(2, 8), Point2(2, 4), Point2(0, 4)]
        let strips = PlanQuality.thinStrips(spike)
        XCTAssertEqual(strips.count, 1)
        XCTAssertEqual(strips[0].width, 0.5, accuracy: 0.2)
        XCTAssertGreaterThan(strips[0].length, 3)
        var f = Floor(name: "Ground Floor")
        ring(&f, spike)
        _ = f.addRoom(at: Point2(1, 1), kind: .kitchen)
        XCTAssertTrue(PlanQuality.check(f).contains { $0.kind == .thinStrip && !$0.isBlocker })
    }

    func testOrdinaryShapesHaveNoStrip() {
        XCTAssertTrue(PlanQuality.thinStrips([Point2(0, 0), Point2(5, 0), Point2(5, 4), Point2(0, 4)]).isEmpty)
        // A 0.9 m hall, 6 m long, is a room of its own, not a strip.
        XCTAssertTrue(PlanQuality.thinStrips([Point2(0, 0), Point2(0.9, 0), Point2(0.9, 6), Point2(0, 6)]).isEmpty)
        // An L-shaped room with a 1.2 m wide arm.
        let l = [Point2(0, 0), Point2(4, 0), Point2(4, 3), Point2(1.2, 3), Point2(1.2, 7), Point2(0, 7)]
        XCTAssertTrue(PlanQuality.thinStrips(l).isEmpty)
        // A linen cupboard: narrow all over.
        XCTAssertTrue(PlanQuality.thinStrips([Point2(0, 0), Point2(0.6, 0), Point2(0.6, 2.5), Point2(0, 2.5)]).isEmpty)
    }
}
