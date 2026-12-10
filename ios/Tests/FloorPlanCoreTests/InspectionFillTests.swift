import XCTest
@testable import FloorPlanCore

/// Pausing while filming, rooms filmed more than once, and filling every row of every filmed room.
final class InspectionFillTests: XCTestCase {
    // MARK: Pauses and rooms filmed twice

    func testTheClockCarriesOnAcrossPauses() {
        var clock = FilmingClock()
        var times: [Double] = []
        for k in 0...20 { times.append(clock.time(forStamp: 1000 + Double(k) * 0.5)) }
        XCTAssertEqual(times.first ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(times.last ?? -1, 10, accuracy: 0.001)
        clock.endStretch()
        // Two minutes paused: none of it is in the video's time.
        let after = clock.time(forStamp: 1130)
        XCTAssertEqual(after, 10 + FilmingClock.frameGap, accuracy: 0.001)
        XCTAssertEqual(clock.time(forStamp: 1135), 15 + FilmingClock.frameGap, accuracy: 0.001)
        clock.endStretch()
        clock.endStretch()   // twice in a row (paused, then a call) moves nothing
        XCTAssertEqual(clock.time(forStamp: 5000), 15 + 2 * FilmingClock.frameGap, accuracy: 0.001)
    }

    func testASecondGoStartsWhereTheVideoEnded() {
        var clock = FilmingClock(offset: 42)
        XCTAssertEqual(clock.time(forStamp: 7), 42, accuracy: 0.001)
        XCTAssertEqual(clock.time(forStamp: 8), 43, accuracy: 0.001)
    }

    private func twoRooms(_ kind: InspectionKind = .ingoing) -> ConditionReport {
        var r = ConditionReport(kind: kind, address: "1 Test St")
        r.rooms = [
            ReportRoom(name: "Kitchen", items: ["walls/picture hooks", "dishwasher", "oven/griller", "lights/power points", "other"].map { ReportItem(name: $0) }),
            ReportRoom(name: "Lounge room", items: ["walls/picture hooks", "floor coverings"].map { ReportItem(name: $0) }),
        ]
        return r
    }

    func testKitchenLoungeKitchenOnAutoIsOneKitchenWithTwoVisits() {
        var r = twoRooms()
        let labels: [String?] = Array(repeating: "Kitchen", count: 5) + Array(repeating: "Living room", count: 5)
            + ["Kitchen 2", "kitchen", "Kitchen", "Kitchen", "Kitchen"]
        let filmed = Array(repeating: "Kitchen", count: labels.count)
        let names = r.frameRooms(filmed: filmed, chosen: Array(repeating: false, count: labels.count), labels: labels)
        XCTAssertEqual(names, Array(repeating: "Kitchen", count: 5) + Array(repeating: "Lounge room", count: 5) + Array(repeating: "Kitchen", count: 5))
        XCTAssertEqual(r.rooms.map(\.name), ["Kitchen", "Lounge room"], "no Kitchen 2, no Living room")

        r.roomSpans = ConditionReport.spans(from: names.enumerated().map { (time: Double($0.offset) * 1.25, room: $0.element) })
        r.videoSeconds = 18.75
        XCTAssertEqual(r.roomSpans?.map(\.room), ["Kitchen", "Lounge room", "Kitchen"])
        let visits = r.visits(of: "Kitchen")
        XCTAssertEqual(visits.count, 2)
        XCTAssertEqual(visits[0].start, 0, accuracy: 0.001)
        XCTAssertEqual(visits[0].end, 6.25, accuracy: 0.001)
        XCTAssertEqual(visits[1].start, 12.5, accuracy: 0.001)
        XCTAssertEqual(visits[1].end, 18.75, accuracy: 0.001)
        XCTAssertEqual(r.filmedRooms, ["Kitchen", "Lounge room"])
    }

    func testRoomsPickedOnTheChipsStandAndAGlanceIsSmoothedAway() {
        var r = twoRooms()
        // Picked by hand: kitchen, lounge while paused, kitchen again. The AI's odd guess is ignored.
        let filmed = ["Kitchen", "Kitchen", "Lounge room", "Lounge room", "Kitchen", "Kitchen"]
        let picked = r.frameRooms(filmed: filmed, chosen: Array(repeating: true, count: 6), labels: Array(repeating: nil, count: 6))
        XCTAssertEqual(picked, filmed)
        // On Auto, one still of the lounge seen through the kitchen door is the kitchen.
        let labels: [String?] = ["Kitchen", "Kitchen", "Kitchen", "Lounge room", "Kitchen", "Kitchen", "Lounge room", "Lounge room", "Lounge room"]
        let auto = r.frameRooms(filmed: Array(repeating: "Kitchen", count: 9), chosen: Array(repeating: false, count: 9), labels: labels)
        XCTAssertEqual(auto, Array(repeating: "Kitchen", count: 6) + Array(repeating: "Lounge room", count: 3))
        XCTAssertEqual(r.rooms.count, 2)
    }

    // MARK: Reading the whole video

    func testEveryVisitToARoomIsReadDensely() {
        // A still every 1.25 s: the kitchen from 0 to 30 s, and again from 60 to 90 s.
        var frames: [(index: Int, time: Double, marked: Bool)] = []
        var i = 0
        for start in [0.0, 60.0] {
            var t = start
            while t < start + 30 { frames.append((i, t, false)); i += 1; t += FrameSampling.keyFrameEvery }
        }
        frames.append((999, 70.1, true))
        let all = FrameSampling.sample(frames, cap: 200)
        let times = all.compactMap { k in frames.first { $0.index == k }?.time }
        XCTAssertTrue(all.contains(999), "marked stills are always read")
        // No gap of more than 1.5 s within a visit.
        for (a, b) in zip(times, times.dropFirst()) where b - a < 20 { XCTAssertLessThanOrEqual(b - a, 1.5) }
        XCTAssertEqual(times.first ?? -1, 0, accuracy: 0.01)
        XCTAssertGreaterThan(times.last ?? 0, 88)

        let capped = FrameSampling.sample(frames, cap: 12)
        XCTAssertEqual(capped.count, 12)
        XCTAssertTrue(capped.contains(999))
        let cappedTimes = capped.compactMap { k in frames.first { $0.index == k }?.time }
        XCTAssertTrue(cappedTimes.contains { $0 < 30 } && cappedTimes.contains { $0 >= 60 }, "both visits are read")
    }

    func testBatchesAreEvenAndUnderTheImageLimit() {
        // At most 20 stills a request (the image limit); split evenly.
        XCTAssertEqual(FrameSampling.perCall, 20)
        XCTAssertEqual(FrameSampling.batches(Array(0..<50)).map(\.count), [17, 17, 16])
        XCTAssertEqual(FrameSampling.batches(Array(0..<20)).map(\.count), [20])
        XCTAssertEqual(FrameSampling.batches([Int]()).count, 0)
        XCTAssertEqual(FrameSampling.batches(Array(0..<50)).flatMap { $0 }, Array(0..<50))
        // An area is read in two requests at most.
        XCTAssertEqual(FrameSampling.maxPerRoom, 2 * FrameSampling.perCall)
        XCTAssertLessThanOrEqual(FrameSampling.perRoom(filmedRooms: 30), FrameSampling.maxPerRoom)
        XCTAssertGreaterThanOrEqual(FrameSampling.perRoom(filmedRooms: 30), FrameSampling.minPerRoom)
        XCTAssertEqual(FrameSampling.perRoom(filmedRooms: 1), FrameSampling.maxPerRoom)
    }

    func testBatchAnswersMergeIntoOneRowEach() {
        let a = InspectionFinding(room: "Kitchen", item: "walls/picture hooks", clean: true, undamaged: true, comment: "Walls clean", frameIndex: 3)
        let b = InspectionFinding(room: "Kitchen", item: "walls/picture hooks", clean: true, undamaged: false, comment: "Crack above window", frameIndex: 9, box: [0.1, 0.1, 0.2, 0.2])
        let c = InspectionFinding(room: "Kitchen", item: "other", clean: true, undamaged: true)
        let merged = RowAnswers.merge([a, c, b])
        XCTAssertEqual(merged.count, 2)
        let walls = merged[0]
        XCTAssertEqual(walls.undamaged, false)
        XCTAssertEqual(walls.clean, true)
        XCTAssertEqual(walls.frameIndex, 9, "the photo is the one that shows the problem")
        XCTAssertEqual(walls.box, [0.1, 0.1, 0.2, 0.2])
        XCTAssertTrue(walls.comment?.hasPrefix("Crack above window") == true)
    }

    // MARK: Every row answered

    func testEveryRowOfAFilmedRoomGetsAnAnswerOrNA() {
        var r = twoRooms()
        r.apply([InspectionFinding(room: "Kitchen", item: "walls/picture hooks", clean: true, undamaged: false, comment: "Scuff by door")])
        let filled = r.completeRows(room: "Kitchen", impression: RoomImpression(clean: true, undamaged: true, absent: ["dishwasher"]))
        XCTAssertEqual(filled, 4)
        let kitchen = r.rooms[0]
        XCTAssertEqual(r.leftCount(in: kitchen), 0, "no blank rows in a filmed room")
        XCTAssertTrue(r.isRowNotApplicable(kitchen.items[1]), "no dishwasher: N/A")
        XCTAssertEqual(kitchen.items[0].start.undamaged, .no, "what the video showed stands")
        XCTAssertEqual(kitchen.items[0].start.comment, "Scuff by door")
        XCTAssertEqual(kitchen.items[2].start.clean, .yes, "unseen oven takes the clean room's impression")
        XCTAssertFalse(r.isNotTested(kitchen.items[2]), "Not tested is never switched on by the app")
        XCTAssertEqual(kitchen.items[2].start.working, .unset, "its working wasn't seen: left for the inspector")
        XCTAssertEqual(r.leftCount(in: r.rooms[1]), 2, "the lounge wasn't read: left alone")
    }

    func testNothingToGoOnIsSaidPlainly() {
        var r = twoRooms()
        var hand = r.rooms[0].items[3]
        hand.start = ItemState(clean: .yes, undamaged: .yes, working: .no, comment: "Switch broken")
        r.rooms[0].items[3] = hand
        r.completeRows(room: "Kitchen", impression: RoomImpression(clean: false, undamaged: true))
        let kitchen = r.rooms[0]
        XCTAssertEqual(r.leftCount(in: kitchen), 0)
        XCTAssertEqual(kitchen.items[0].start.comment, ConditionReport.notSeenNote)
        XCTAssertTrue(r.isNotInspected(kitchen.items[0]), "a dirty room's look isn't copied onto unseen rows")
        XCTAssertEqual(kitchen.items[3].start, hand.start, "a row answered by hand is never changed")
        XCTAssertEqual(r.completeRows(room: "Kitchen", impression: nil), 0, "nothing left to fill")
    }

    func testASecondGoAnswersRowsTheFirstDidntSee() {
        var r = twoRooms()
        r.completeRows(room: "Kitchen", impression: nil)
        let oven = r.rooms[0].items[2]
        XCTAssertTrue(r.isNotSeenPlaceholder(oven))
        XCTAssertEqual(r.leftCount(in: r.rooms[0]), 0)
        XCTAssertEqual(r.roomStatus(r.rooms[0]), "All good", "not seen is an answer, not a row left")
        // Back in the kitchen later: the oven was filmed this time.
        r.apply([InspectionFinding(room: "Kitchen", item: "oven/griller", clean: false, undamaged: true, comment: "Grease on oven door")],
                keepFilled: true)
        let now = r.rooms[0].items[2]
        XCTAssertEqual(now.start.clean, .no)
        XCTAssertEqual(now.start.comment, "Grease on oven door")
        XCTAssertFalse(r.isNotInspected(now))
        // A row answered by hand is still never overwritten.
        r.rooms[0].items[3].start = ItemState(clean: .yes, undamaged: .yes, working: .yes)
        r.apply([InspectionFinding(room: "Kitchen", item: "lights/power points", clean: false)], keepFilled: true)
        XCTAssertEqual(r.rooms[0].items[3].start.clean, .yes)
    }

    func testTheReplyNamesWhatTheHomeDoesntHave() {
        let items = ["walls/picture hooks", "dishwasher", "oven/griller", "other"]
        let text = """
        ```json
        {"findings": [{"item": "walls/picture hooks", "seen": true, "present": true, "clean": true, "undamaged": true, "comment": "Clean walls", "frameIndex": 1},
                      {"item": "oven/griller", "seen": false, "present": true},
                      {"item": "Dishwasher", "seen": false, "present": false}],
         "overall": {"clean": true, "undamaged": true, "comment": "Tidy kitchen"},
         "absent": ["bath"]}
        ```
        """
        let found = FindingParser.findings(from: text, room: "Kitchen", items: items, photoIndexes: [40, 41])
        XCTAssertEqual(found.map(\.item), ["walls/picture hooks"], "unseen and absent rows aren't answered from empty boxes")
        XCTAssertEqual(found.first?.frameIndex, 40)
        let seen = FindingParser.impression(from: text, items: items)
        XCTAssertEqual(seen?.clean, true)
        XCTAssertEqual(seen?.undamaged, true)
        XCTAssertEqual(seen?.comment, "Tidy kitchen")
        XCTAssertEqual(seen?.absent, ["dishwasher"], "only rows on the form")
        // A later batch saw the dishwasher after all: it is not absent.
        let merged = RoomImpression.merge([seen ?? RoomImpression(), RoomImpression(clean: false)], seen: ["dishwasher"])
        XCTAssertEqual(merged.absent, [])
        XCTAssertEqual(merged.clean, false)
    }

    // MARK: Photos

    func testEveryRowThatWasSeenGetsItsOwnPhoto() {
        var frames: [PhotoCandidate] = []
        for k in 0..<16 { frames.append(PhotoCandidate(index: k, time: Double(k) * 1.25, room: "Kitchen")) }
        for k in 16..<24 { frames.append(PhotoCandidate(index: k, time: Double(k) * 1.25, room: "Lounge room")) }
        var planner = PhotoPlanner(frames: frames)
        let findings = [
            InspectionFinding(room: "Kitchen", item: "walls", clean: true, undamaged: true, frameIndex: 4),
            InspectionFinding(room: "Kitchen", item: "oven", clean: true, undamaged: true, comment: "Oven clean", frameIndex: 4),
            InspectionFinding(room: "Kitchen", item: "bench", clean: false, undamaged: true, comment: "Crumbs", frameIndex: 4),
            InspectionFinding(room: "Kitchen", item: "sink", clean: true, undamaged: true, frameIndex: 18),
            InspectionFinding(room: "Kitchen", item: "tiles", uncertain: true),
        ]
        let chosen = planner.assignRows(findings)
        XCTAssertEqual(chosen[2], 4, "the problem gets the still the model pointed at")
        XCTAssertEqual(Set(chosen.values).count, chosen.count, "no still twice")
        XCTAssertEqual(chosen.count, 4)
        XCTAssertNil(chosen[4])
        for (k, index) in chosen {
            XCTAssertEqual(frames.first { $0.index == index }?.room, findings[k].room, "each in its own room")
        }
        // Overviews come from what is left, never repeating a row's photo.
        let views = planner.gallery(room: "Kitchen", want: PhotoQuota.galleryWant(periodic: false, rowPhotos: 4, loosePhotos: 0))
        XCTAssertEqual(views.count, PhotoQuota.overviewPerRoom)
        XCTAssertTrue(Set(views).isDisjoint(with: Set(chosen.values)))
    }

    func testPhotoQuotas() {
        XCTAssertEqual(PhotoQuota.galleryWant(periodic: true, rowPhotos: 1, loosePhotos: 1), 4)
        XCTAssertEqual(PhotoQuota.galleryWant(periodic: true, rowPhotos: 7, loosePhotos: 0), 0)
        XCTAssertEqual(PhotoQuota.galleryWant(periodic: false, rowPhotos: 12, loosePhotos: 1), 2)
    }

    // MARK: How full

    func testFillLineAndNextBlankOneAtATime() {
        var r = twoRooms()
        XCTAssertEqual(r.fillPercent, 0)
        r.completeRows(room: "Kitchen", impression: RoomImpression(clean: true, undamaged: true))
        XCTAssertEqual(r.leftCount, 2)
        XCTAssertEqual(r.fillPercent, 71)
        XCTAssertEqual(r.fillLine, "Filled 71% · 2 rows to check")
        let lounge = r.rooms[1]
        let first = r.nextIncomplete(after: nil)
        XCTAssertEqual(first?.item, lounge.items[0].id)
        XCTAssertEqual(r.nextIncomplete(after: first?.item)?.item, lounge.items[1].id)
        XCTAssertEqual(r.nextIncomplete(after: lounge.items[1].id)?.item, lounge.items[0].id, "goes round")
        r.completeRows(room: "Lounge room", impression: nil)
        XCTAssertEqual(r.fillLine, "Filled 100%")
        XCTAssertNil(r.nextIncomplete(after: nil))
    }
}
