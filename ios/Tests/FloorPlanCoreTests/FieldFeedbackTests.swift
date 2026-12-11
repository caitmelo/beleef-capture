import XCTest
@testable import FloorPlanCore

/// A professional inspector's test of a filmed report (1/258A Belmore Rd, Riverwood): conditions not
/// too harsh, one coherent comment a row, photos in the right area and sharp, more of them, the
/// phone's own area guess, appliances once, honest photo stamps and coaching while filming.
final class FieldFeedbackTests: XCTestCase {
    // MARK: A few marks are not dirt

    func testAFewMarksLeaveTheRowCleanAndNamed() {
        let walls = InspectionFinding(room: "Entrance Hall", item: "Walls", clean: false, undamaged: true,
                                      comment: "Cream painted walls with timber handrail. Small dark marks on stairwell walls.")
        let out = TickConsistency.settle(walls)
        XCTAssertEqual(out.clean, true, "one or two dark marks are not dirt")
        XCTAssertEqual(out.comment, walls.comment, "the marks stay named: the comment is the record")
        XCTAssertTrue(TickConsistency.agrees(out))

        let reply = #"""
        [{"item": "Door/Doorframe", "clean": false, "undamaged": true,
          "comment": "White doors and frames with deadbolt and knob. Small marks on face of upper door."}]
        """#
        let door = FindingParser.findings(from: reply, room: "Entrance Hall", items: ["Door/Doorframe"], photoIndexes: [1])
        XCTAssertEqual(door.first?.clean, true)
        XCTAssertEqual(door.first?.undamaged, true)

        // Real dirt stays N: dirt named, heavy marks, marks on a cooking fitting, a stain.
        func clean(_ item: String, _ comment: String) -> Bool? {
            TickConsistency.settle(InspectionFinding(room: "Kitchen", item: item, clean: false, undamaged: true, comment: comment)).clean
        }
        XCTAssertEqual(clean("Built-in Robes", "Dirt on the floor and marks on the shelves."), false)
        XCTAssertEqual(clean("Walls", "Many marks all over the lower walls."), false)
        XCTAssertEqual(clean("Stovetop/Griller", "Light marks on enamel around the plates."), false)
        XCTAssertEqual(clean("Walls", "A stain and a few marks near the door."), false)
        // Real damage is still damage: a chip keeps Undamaged N while the marks don't make it dirty.
        let cupboards = TickConsistency.settle(InspectionFinding(room: "Kitchen", item: "Cupboards", clean: false, undamaged: true,
                                                                 comment: "Chipped laminate and marks on lower drawer fronts."))
        XCTAssertEqual(cupboards.undamaged, false)
        XCTAssertEqual(cupboards.clean, true)
    }

    // MARK: One coherent comment a row

    func testTwoReadingsOfARowGiveOneCommentNotAJoin() {
        let a = InspectionFinding(room: "Bathroom", item: "Mirror/Cabinet", clean: false, undamaged: false,
                                  comment: "Frameless wall mirror with dark marks along the bottom edge.")
        let b = InspectionFinding(room: "Bathroom", item: "Mirror/Cabinet", clean: true, undamaged: true,
                                  comment: "Frameless wall mirror above basin, clean with no cracks")
        let mirror = RowAnswers.merge([b, a])[0]
        XCTAssertEqual(mirror.comment, a.comment, "the reading naming the defect wins")
        XCTAssertFalse(mirror.comment?.contains("no cracks") ?? true)

        let p1 = InspectionFinding(room: "Kitchen", item: "Powerpoints/Fixtures", clean: true, undamaged: true,
                                   comment: "White power point on wall beside bench, clean and intact")
        let p2 = InspectionFinding(room: "Kitchen", item: "Powerpoints/Fixtures", clean: true, undamaged: true,
                                   comment: "2 white power points and 1 white switch, clean and intact")
        let power = RowAnswers.merge([p1, p2])[0]
        XCTAssertFalse(power.comment?.contains("; ") ?? true)
        XCTAssertTrue([p1.comment, p2.comment].contains(power.comment))

        // Two different problems are both kept, as sentences.
        let chip = InspectionFinding(room: "Kitchen", item: "Benchtops/Tiling", clean: true, undamaged: false, comment: "Chip on the benchtop edge")
        let crack = InspectionFinding(room: "Kitchen", item: "Benchtops/Tiling", clean: true, undamaged: false, comment: "Crack across the benchtop near the sink")
        let bench = RowAnswers.merge([chip, crack])[0].comment ?? ""
        XCTAssertTrue(bench.contains("Chip") && bench.contains("Crack"))
        XCTAssertFalse(bench.contains("; "))
    }

    // MARK: Photos in the right area

    func testAGlanceBetweenTwoStretchesOfOneAreaIsThatArea() {
        // Hall stills either side of one the tiles made look like the laundry (Video 0:43).
        let names = ["Entrance Hall", "Entrance Hall", "Laundry", "Entrance Hall", "Entrance Hall"]
        let times = [38.0, 40.5, 43.0, 45.5, 48.0]
        XCTAssertEqual(RoomSegments.joinSandwiched(names, times: times, evidence: [nil, nil, nil, nil, nil]),
                       Array(repeating: "Entrance Hall", count: 5))
        // Two stills, or three within four seconds: still a glance.
        let two = ["Hall", "Hall", "Laundry", "Laundry", "Hall"]
        XCTAssertEqual(Set(RoomSegments.joinSandwiched(two, times: [0, 1.25, 2.5, 3.75, 5], evidence: Array(repeating: nil, count: 5))), ["Hall"])
        // A toilet in the still settles it: a quick look into the WC stays the WC.
        XCTAssertEqual(RoomSegments.joinSandwiched(names, times: times, evidence: [nil, nil, "toilet", nil, nil])[2], "Laundry")
        // A real visit (four stills over five seconds) stays.
        let visit = ["Hall", "Laundry", "Laundry", "Laundry", "Laundry", "Hall"]
        XCTAssertEqual(RoomSegments.joinSandwiched(visit, times: [0, 1.25, 2.5, 3.75, 6.25, 7.5], evidence: Array(repeating: nil, count: 6)), visit)
        // A still placed by where the phone stood is kept.
        XCTAssertEqual(RoomSegments.joinSandwiched(names, times: times, evidence: Array(repeating: nil, count: 5),
                                                   keep: [false, false, true, false, false])[2], "Laundry")
        // The first and last stretches are never "between".
        XCTAssertEqual(RoomSegments.joinSandwiched(["Laundry", "Hall", "Hall"], times: [0, 1, 2], evidence: [nil, nil, nil]), ["Laundry", "Hall", "Hall"])
    }

    func testARowPhotoComesOnlyFromItsOwnArea() {
        func q(_ k: Int) -> FrameQuality { FrameQuality(mean: 0.5, spread: 0.2, sharpness: 0.01, hash: UInt64(k + 1) &* 0x9E3779B97F4A7C15) }
        let frames = [PhotoCandidate(index: 1, time: 38, room: "Entrance Hall", quality: q(1), aim: "walls"),
                      PhotoCandidate(index: 2, time: 60, room: "Laundry", quality: q(2), aim: "walls"),
                      PhotoCandidate(index: 3, time: 63, room: "Laundry", quality: q(3), aim: "walls")]
        var planner = PhotoPlanner(frames: frames)
        planner.window = 1.0
        let walls = UUID()
        // The AI said still 1 shows the laundry's walls (the same tiles): it is the hall's, never printed here.
        let plan = planner.planItemPhotos(room: "Laundry", items: [ItemPhotoRequest(id: walls, key: "walls", asked: [1, 2], name: "Walls/Tiles")],
                                          aims: [1: "walls", 2: "walls", 3: "walls"])
        XCTAssertFalse((plan[walls] ?? []).contains(1))
        XCTAssertTrue((plan[walls] ?? []).contains(2))
    }

    func testTheAreaGuessLineNamesItsCommonestMiss() {
        let log = AreaSelectionLog.from([(chosen: "Bedroom", guess: "Entrance Hall"), (chosen: "Bedroom", guess: "Entrance Hall"),
                                         (chosen: "Kitchen", guess: "Kitchen"), (chosen: "Laundry", guess: "Bathroom 2")])
        XCTAssertTrue(log.line.hasPrefix("Areas picked by hand on 4 stills. The automatic guess matched on "), log.line)
        XCTAssertTrue(log.line.hasSuffix("Most often wrong: Bedroom guessed as Entrance Hall (2)."), log.line)
    }

    func testTheGuessIsNotThrownByADoor() {
        XCTAssertNil(RoomGuessWords.kind(forIdentifier: "door"), "a door is in every room")
        XCTAssertEqual(RoomGuessWords.kind(forIdentifier: "outdoor"), "general", "outdoor is not a door")
        XCTAssertNil(RoomGuessWords.kind(forIdentifier: "television"), "TVs are in bedrooms too")
        XCTAssertEqual(RoomGuessWords.kind(forIdentifier: "bedroom"), "bed")
        XCTAssertEqual(RoomGuessWords.kind(forIdentifier: "bed"), "bed")
        XCTAssertNil(RoomGuessWords.kind(forIdentifier: "flowerbed"))
        XCTAssertEqual(RoomGuessWords.kind(forIdentifier: "washing_machine"), "laundry")
        XCTAssertEqual(RoomGuessWords.kind(forIdentifier: "living_room"), "lounge")
        XCTAssertEqual(RoomGuessWords.kind(forIdentifier: "hallway"), "entrance")
        XCTAssertEqual(RoomGuessWords.kind(forIdentifier: "Kitchen"), "kitchen")
    }

    // MARK: Appliances once

    func testAStoveSeenFromTheDiningRoomIsTheKitchens() {
        let seen = [ApplianceSighting(kind: .cooktop, room: "Dining Room"), ApplianceSighting(kind: .oven, room: "Dining Room"),
                    ApplianceSighting(kind: .oven, room: "Kitchen"), ApplianceSighting(kind: .cooktop, room: "Kitchen"),
                    ApplianceSighting(kind: .ductedAirCon, room: "Dining Room"), ApplianceSighting(kind: .ductedAirCon, room: "Bedroom"),
                    ApplianceSighting(kind: .washingMachine, room: "Laundry")]
        let areas = ["Entrance Hall", "Lounge Room", "Dining Room", "Kitchen", "Laundry", "Bedroom"]
        let one = ApplianceSighting.merge(ApplianceSighting.rehome(seen, areas: areas))
        XCTAssertEqual(one.filter { $0.kind == .oven }.map(\.room), ["Kitchen"])
        XCTAssertEqual(one.filter { $0.kind == .cooktop }.map(\.room), ["Kitchen"])
        XCTAssertEqual(one.filter { $0.kind == .ductedAirCon }.count, 1, "one ducted system")
        XCTAssertEqual(one.filter { $0.kind == .washingMachine }.map(\.room), ["Laundry"])
        // Without a kitchen on the report, nothing moves.
        XCTAssertEqual(ApplianceSighting.rehome([ApplianceSighting(kind: .oven, room: "Dining Room")], areas: ["Dining Room"]).first?.room, "Dining Room")
    }

    // MARK: Sharp stills

    func testTheSharpestStillOfAMomentIsRead() {
        let frames: [(index: Int, time: Double, marked: Bool)] = [(0, 0, false), (1, 1.25, false), (2, 2.5, false), (3, 3.75, true)]
        XCTAssertEqual(FrameSampling.sharper([1], frames: frames, sharpness: [0: 0.001, 1: 0.002, 2: 0.02]), [2])
        XCTAssertEqual(FrameSampling.sharper([1], frames: frames, sharpness: [0: 0.001, 1: 0.015, 2: 0.02]), [1], "close enough: kept")
        XCTAssertEqual(FrameSampling.sharper([3], frames: frames, sharpness: [2: 0.05, 3: 0.001]), [3], "a marked still is never swapped")
        XCTAssertEqual(FrameSampling.sharper([0, 2], frames: frames, sharpness: [0: 0.001, 1: 0.02, 2: 0.03]), [1, 2], "one still once")
        XCTAssertEqual(FrameSampling.sharper([1], frames: frames, sharpness: [:]), [1])
        XCTAssertGreaterThan(FrameSampling.side(forArea: "Kitchen"), FrameSampling.side(forArea: "Bedroom"))
    }

    func testABlurredStillIsNotPrintedWhenASharperOneShowsTheItem() {
        func still(_ i: Int, _ t: Double, sharp: Double) -> PhotoCandidate {
            PhotoCandidate(index: i, time: t, room: "Kitchen",
                           quality: FrameQuality(mean: 0.5, spread: 0.2, sharpness: sharp, hash: UInt64(i + 1) &* 0x9E3779B97F4A7C15), aim: "walls")
        }
        let frames = [still(1, 0, sharp: 0.01), still(2, 10, sharp: 0.001), still(3, 11.25, sharp: 0.012),
                      still(4, 30, sharp: 0.011), still(5, 50, sharp: 0.004), still(6, 70, sharp: 0.01)]
        var planner = PhotoPlanner(frames: frames)
        planner.window = 1.0
        let bench = UUID(), sink = UUID()
        let plan = planner.planItemPhotos(room: "Kitchen", items: [
            ItemPhotoRequest(id: bench, key: "benchtops", asked: [2, 4], name: "Benchtops/Tiling"),
            ItemPhotoRequest(id: sink, key: "sink", asked: [5], name: "Sink/Taps"),
        ], target: 0)
        let benchShots = plan[bench] ?? []
        XCTAssertFalse(benchShots.contains(2), "the smeared still is not printed")
        XCTAssertTrue(benchShots.contains(3), "the sharp one a moment later takes its place")
        XCTAssertTrue(benchShots.contains(4))
        XCTAssertEqual(plan[sink], [5], "a row with nothing sharper still gets its photo")
    }

    // MARK: More photos

    func testEachWallIsShownWhenTheAIsPicksAreBunched() {
        var frames: [PhotoCandidate] = []
        var aims: [Int: String] = [:]
        for k in 0..<60 {
            frames.append(PhotoCandidate(index: k, time: Double(k) * 1.25, room: "Lounge Room",
                                         quality: FrameQuality(mean: 0.5, spread: 0.2, sharpness: 0.01, hash: UInt64(k + 1) &* 0x9E3779B97F4A7C15),
                                         aim: "walls"))
            aims[k] = "walls"
        }
        var planner = PhotoPlanner(frames: frames)
        planner.window = 1.0
        let walls = UUID()
        let plan = planner.planItemPhotos(room: "Lounge Room", items: [ItemPhotoRequest(id: walls, key: "walls", asked: Array(0..<10), name: "Walls")],
                                          aims: aims)
        let shots = plan[walls] ?? []
        XCTAssertGreaterThan(shots.count, ItemPhotoQuota.most(forKey: "walls"), "overviews of the rest of the room")
        XCTAssertLessThanOrEqual(shots.count, ItemPhotoQuota.overviewMost(forKey: "walls"))
        XCTAssertTrue(shots.contains { frames[$0].time > 40 }, "the far walls too")
        XCTAssertEqual(Set(shots).count, shots.count)
        XCTAssertGreaterThan(ItemPhotoQuota.target, 36)
        XCTAssertLessThan(PhotoCompression.estimatedBytes(photoCount: 8 * ItemPhotoQuota.target, pages: 120), 25_000_000)
    }

    // MARK: Coaching while filming

    func testCoachSaysSlowDownForBlurOnAndOffAndGetCloseInAKitchen() {
        var coach = CaptureCoach()
        let smeared = CaptureSample(rotation: 1.2, change: 0.3, sharpness: 0.0002, lensPosition: 0.9)
        let clear = CaptureSample(rotation: 0.4, change: 0.1, sharpness: 0.01, lensPosition: 0.9)
        XCTAssertEqual(coach.update(smeared, time: 0), .none)
        XCTAssertEqual(coach.update(clear, time: 0.5), .none)
        XCTAssertEqual(coach.update(smeared, time: 1), .none)
        XCTAssertEqual(coach.update(clear, time: 1.5), .none)
        XCTAssertEqual(coach.update(smeared, time: 2), .holdStill, "blur on and off adds up")
        XCTAssertEqual(CoachPrompt.holdStill.text, "Slow down")

        var kitchen = AreaCaptureStats(area: "Kitchen")
        kitchen.seconds = 20
        kitchen.focusSum = 16
        kitchen.focusCount = 20
        XCTAssertTrue(CaptureCoach.wantsCloseUp(area: "Kitchen", stats: kitchen))
        var bedroom = kitchen
        bedroom.area = "Bedroom"
        XCTAssertFalse(CaptureCoach.wantsCloseUp(area: "Bedroom", stats: bedroom))
        kitchen.closeSeconds = 3
        XCTAssertFalse(CaptureCoach.wantsCloseUp(area: "Kitchen", stats: kitchen), "already filmed close")
        var calm = CaptureCoach()
        XCTAssertEqual(calm.update(clear, time: 0, askClose: true), .getClose)
        XCTAssertEqual(CoachPrompt.getClose.text, "Get close to benchtops and marks")
    }

    // MARK: Photo stamps

    func testAVideoWithNoDateOfItsOwnGetsNoMadeUpTime() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(VideoUpload.knownFilmedAt(metadata: nil, file: now.addingTimeInterval(-60), now: now), "the copy made as it was picked")
        XCTAssertEqual(VideoUpload.knownFilmedAt(metadata: nil, file: now.addingTimeInterval(-7200), now: now), now.addingTimeInterval(-7200))
        let filmed = now.addingTimeInterval(-86_400)
        XCTAssertEqual(VideoUpload.knownFilmedAt(metadata: filmed, file: now, now: now), filmed)
        XCTAssertTrue(VideoUpload.dayOnly(VideoSource(uploaded: true, filmedAt: nil)))
        XCTAssertFalse(VideoUpload.dayOnly(VideoSource(uploaded: true, filmedAt: filmed)))
        XCTAssertFalse(VideoUpload.dayOnly(VideoSource(uploaded: false, filmedAt: nil)))
        XCTAssertFalse(VideoUpload.dayOnly(nil))
        // Stamped from the video's own start plus the moment.
        XCTAssertEqual(VideoSource(uploaded: true, filmedAt: filmed).date(at: 43), filmed.addingTimeInterval(43))
    }
}
