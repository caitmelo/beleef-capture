import XCTest
@testable import FloorPlanCore

/// The 9 Dec tester report, inspection issues I2 to I16: smoke alarms and meters from the video, the
/// best still for every row, rooms split from what is in them, names while filming, labels checked
/// against the picture, and how few rows are left on a normal home.
final class InspectionAutoTests: XCTestCase {
    // MARK: I2 Smoke alarms and meters

    private func layoutReport(_ counts: [AreaType: Int]) -> ConditionReport {
        var r = ConditionReport(kind: .ingoing, address: "8 Short St")
        r.applyLayout(PropertyLayout(counts: counts))
        return r
    }

    func testSmokeAlarmsAndMetersFillTheChecksCard() {
        let reply = """
        {"findings": [], "safety": {"smokeAlarms": [{"photo": 2, "location": "hallway ceiling", "box": [0.4, 0.05, 0.1, 0.06], "sure": true, "lightOn": true},
                                                   {"photo": 3, "location": "hallway ceiling", "sure": true},
                                                   {"photo": 1, "location": "near the light", "sure": false}],
                                    "meters": [{"type": "water", "photo": 1, "reading": "01234.5", "sure": true},
                                               {"type": "Electricity meter", "photo": 3, "reading": null, "sure": true}]}}
        """
        let found = FindingParser.safety(from: reply, room: "Entrance Hall", photoIndexes: [10, 11, 12])
        XCTAssertEqual(found.count, 5)
        XCTAssertEqual(found[0].frameIndex, 11)
        XCTAssertEqual(found[0].lightOn, true)
        XCTAssertFalse(found[2].sure)
        XCTAssertEqual(found[3].kind, .waterMeter)
        XCTAssertEqual(found[3].reading, "01234.5")
        XCTAssertEqual(found[4].kind, .electricityMeter)
        XCTAssertNil(found[4].reading, "a reading that can't be read isn't guessed")

        var r = layoutReport([.entranceHall: 1, .bedroom: 1])
        XCTAssertTrue(r.missingChecks.contains("Smoke alarms"))
        var saved: [Int] = []
        r.applySafety(found + [SafetySighting(kind: .smokeAlarm, room: "Bedroom", frameIndex: 30, location: "ceiling")]) { index in
            saved.append(index)
            return "still-\(index).jpg"
        }
        let c = r.checkList
        XCTAssertEqual(c.alarms.count, 2, "the same alarm in two stills is one; an unsure one is left out")
        XCTAssertEqual(c.alarms[0].location, "Entrance Hall, hallway ceiling")
        XCTAssertEqual(c.alarms[0].present, .yes)
        XCTAssertEqual(c.alarms[0].working, .yes, "its light was seen on")
        XCTAssertEqual(c.alarms[0].photo, "still-11.jpg")
        XCTAssertEqual(c.alarms[1].working, .unset, "working is for the inspector to test")
        XCTAssertFalse(c.alarmsNotApplicable, "Not applicable is never set by the video")
        XCTAssertEqual(r.waterReading, "01234.5")
        XCTAssertEqual(c.water.photo, "still-10.jpg")
        XCTAssertEqual(c.electricity.photo, "still-12.jpg")
        XCTAssertEqual(c.electricity.reading, "")
        XCTAssertFalse(c.gas.notApplicable)

        // What the inspector typed is never replaced; "Not applicable" by hand stands.
        var typed = layoutReport([.entranceHall: 1])
        typed.checks = ReportChecks(alarms: [SmokeAlarmCheck(location: "Kitchen", present: .yes, working: .yes)])
        typed.applySafety(found) { _ in "x.jpg" }
        XCTAssertEqual(typed.checkList.alarms.map(\.location), ["Kitchen"])
        var none = layoutReport([.entranceHall: 1])
        none.checks = ReportChecks(alarmsNotApplicable: true)
        none.applySafety(found) { _ in "x.jpg" }
        XCTAssertTrue(none.checkList.alarmsNotApplicable)
        XCTAssertEqual(none.checkList.alarms.count, 1)
    }

    func testTheSafetyRowIsAnsweredOnTheOldForm() {
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        r.rooms = [ReportRoom(name: "Entrance / hall", items: [ReportItem(name: "walls")]),
                   ReportRoom(name: "Security / safety", items: ["smoke alarms", "other"].map { ReportItem(name: $0) })]
        r.applySafety([SafetySighting(kind: .smokeAlarm, room: "Entrance / hall", frameIndex: 1, location: "ceiling")]) { _ in "a.jpg" }
        let row = r.rooms[1].items[0]
        XCTAssertEqual(row.start.clean, .yes)
        XCTAssertEqual(row.start.undamaged, .yes)
        XCTAssertTrue(row.start.comment.contains("1 smoke alarm seen"))
        XCTAssertTrue(r.isComplete(row), "a blank Working doesn't hold the row up")
        XCTAssertFalse(r.isNotTested(row), "Not tested is never switched on by the app")
    }

    // MARK: I9 to I16 Labels checked against the picture

    func testLabelSanityRules() {
        // I10: "Lights" on the floor beside a suitcase.
        XCTAssertEqual(LabelSanity.verdict(item: "Light Fittings", box: FrameBox(frame: 1, box: [0.3, 0.7, 0.3, 0.2]), aim: "walls", view: "wide"), .rejected)
        XCTAssertEqual(LabelSanity.verdict(item: "Light Fittings", box: FrameBox(frame: 1, box: [0.4, 0.05, 0.2, 0.1]), aim: "walls", view: "wide"), .verified)
        XCTAssertEqual(LabelSanity.verdict(item: "Light Fittings", box: FrameBox(frame: 1, box: [0.4, 0.05, 0.2, 0.1]), aim: "floor", view: nil), .rejected)
        // I15: "Lights" on a mirror over the vanity, in the middle of the picture.
        XCTAssertEqual(LabelSanity.verdict(item: "Light Fittings", box: FrameBox(frame: 1, box: [0.25, 0.4, 0.5, 0.35]), aim: "walls", view: "wide"), .rejected)
        // I16: "Floor coverings" on a toaster on the bench.
        XCTAssertEqual(LabelSanity.verdict(item: "Floor Coverings", box: FrameBox(frame: 1, box: [0.55, 0.45, 0.15, 0.12]), aim: "walls", view: "wide"), .rejected)
        XCTAssertEqual(LabelSanity.verdict(item: "Floor Coverings", box: FrameBox(frame: 1, box: [0, 0.6, 1, 0.4]), aim: "walls", view: "wide"), .verified)
        XCTAssertEqual(LabelSanity.verdict(item: "Floor Coverings", box: FrameBox(frame: 1, box: [0, 0.6, 1, 0.4]), aim: "ceiling", view: nil), .rejected)
        // I9: "Blinds" on a plain wall.
        XCTAssertEqual(LabelSanity.verdict(item: "Blinds/Curtains", box: FrameBox(frame: 1, box: [0.2, 0.2, 0.5, 0.5]), aim: "walls", view: "wall"), .rejected)
        XCTAssertEqual(LabelSanity.verdict(item: "Blinds/Curtains", box: FrameBox(frame: 1, box: [0.2, 0.15, 0.5, 0.45]), aim: "walls", view: "wide"), .verified)
        // I11: "Doors" on plush toys (small, low), and a real door (tall).
        XCTAssertEqual(LabelSanity.verdict(item: "Door/Doorframe", box: FrameBox(frame: 1, box: [0.3, 0.65, 0.3, 0.2]), aim: "walls", view: "wide"), .rejected)
        XCTAssertEqual(LabelSanity.verdict(item: "Door/Doorframe", box: FrameBox(frame: 1, box: [0.3, 0.15, 0.3, 0.8]), aim: "walls", view: "wide"), .verified)
        // No box, or a box the AI wasn't sure of: not shown until someone keeps it.
        XCTAssertEqual(LabelSanity.verdict(item: "Oven", box: nil, aim: nil, view: nil), .unsure)
        XCTAssertEqual(LabelSanity.verdict(item: "Oven", box: FrameBox(frame: 1, box: [0.2, 0.4, 0.4, 0.4], sure: false), aim: nil, view: nil), .unsure)
        // "lights/power points": a power point low on a wall is right for the row, but not for a bubble saying "Lights".
        let socket = [0.45, 0.8, 0.08, 0.06]
        XCTAssertTrue(LabelSanity.fits(item: "lights/power points", box: socket, aim: "walls", view: nil))
        XCTAssertFalse(LabelSanity.fits(item: "lights/power points", box: socket, aim: "walls", view: nil, firstPartOnly: true))
        // A speck is never "clearly seen".
        XCTAssertFalse(LabelSanity.fits(item: "Oven", box: [0.5, 0.5, 0.02, 0.02], aim: nil, view: nil))
    }

    func testRepliesGiveTheItemsBoxInEveryPhoto() {
        let text = """
        {"findings": [{"item": "Light Fittings", "seen": true, "clean": true, "undamaged": true, "comment": "Two ceiling lights, clean.",
                       "frameIndex": 2, "photos": [2, 3], "box": [0.4, 0.05, 0.2, 0.1], "boxes": {"3": [0.1, 0.0, 0.3, 0.15]}, "confidence": "high"},
                      {"item": "Floor Coverings", "seen": true, "clean": true, "undamaged": true, "frameIndex": 1,
                       "boxes": [{"photo": 1, "box": [0, 0.6, 1, 0.4], "sure": false}], "confidence": "high"}]}
        """
        let found = FindingParser.findings(from: text, room: "Lounge Room", items: ["Light Fittings", "Floor Coverings"], photoIndexes: [20, 21, 22])
        XCTAssertEqual(found[0].itemBoxes, [FrameBox(frame: 21, box: [0.4, 0.05, 0.2, 0.1]), FrameBox(frame: 22, box: [0.1, 0.0, 0.3, 0.15])])
        XCTAssertEqual(found[1].itemBoxes, [FrameBox(frame: 20, box: [0, 0.6, 1, 0.4], sure: false)])
    }

    func testBubblesAndPrintedNamesNeedACheckedBox() {
        var r = layoutReport([.lounge: 1])
        let lights = r.rooms[0].items.first { $0.name == "Lights/Fixtures" }!
        // I10 and I11: a bubble with no box, or an unsure one, is never put on the video.
        var f = InspectionFinding(room: "Lounge Room", item: "Lights/Fixtures", clean: true, undamaged: true, comment: "Clean", frameIndex: 4)
        XCTAssertEqual(r.addPins(for: [f], track: nil, time: { _ in 5 }), 0, "no centre-of-the-picture bubble")
        f.box = [0.4, 0.05, 0.2, 0.1]
        f.photoCheck = LabelVerdict.unsure.rawValue
        XCTAssertEqual(r.addPins(for: [f], track: nil, time: { _ in 5 }), 0)
        f.photoCheck = LabelVerdict.verified.rawValue
        f.box = [0.4, 0.75, 0.2, 0.1]
        XCTAssertEqual(r.addPins(for: [f], track: nil, time: { _ in 5 }), 0, "a light on the floor is never labelled")
        f.box = [0.4, 0.05, 0.2, 0.1]
        XCTAssertEqual(r.addPins(for: [f], track: nil, time: { _ in 5 }), 1)

        // I13: an unsure photo prints as "Image N" with no name, and is listed before sending.
        r.apply([f]) { _ in ReportPhoto(fileName: "a.jpg", phase: .start) }
        var unsure = f
        unsure.photoCheck = LabelVerdict.unsure.rawValue
        unsure.item = "Walls"
        unsure.frameIndex = 5
        r.apply([unsure]) { _ in ReportPhoto(fileName: "b.jpg", phase: .start) }
        let images = r.areaImages
        XCTAssertEqual(images.first { $0.photo.fileName == "a.jpg" }?.label.hasSuffix(": Lights/Fixtures"), true)
        let b = images.first { $0.photo.fileName == "b.jpg" }
        XCTAssertEqual(b?.verified, false)
        XCTAssertEqual(b?.label.contains("Walls"), false)
        XCTAssertEqual(r.labelsToCheck.map(\.item), ["Walls"])
        XCTAssertEqual(r.labelsToCheck.first?.itemID, r.rooms[0].items.first { $0.name == "Walls" }?.id)
        XCTAssertNotNil(lights)

        var kept = r
        kept.keepLabel(photo: r.labelsToCheck[0].photo.id)
        XCTAssertTrue(kept.labelsToCheck.isEmpty)
        XCTAssertEqual(kept.areaImages.first { $0.photo.fileName == "b.jpg" }?.verified, true)
        var removed = r
        removed.removeLabel(photo: r.labelsToCheck[0].photo.id)
        XCTAssertTrue(removed.labelsToCheck.isEmpty)
        XCTAssertNil(removed.areaImages.first { $0.photo.fileName == "b.jpg" })
    }

    // MARK: I3 and I14 The best still for every row

    func testTheBestStillIsLevelSharpAndFullOfTheItem() {
        XCTAssertEqual(FrameLevel.roll(gravityX: 0, gravityY: -1, gravityZ: 0) ?? 99, 0, accuracy: 0.001)
        XCTAssertEqual(FrameLevel.roll(gravityX: sin(10 * .pi / 180), gravityY: -cos(10 * .pi / 180), gravityZ: 0) ?? 0, 10, accuracy: 0.01)
        XCTAssertNil(FrameLevel.roll(gravityX: 0.05, gravityY: -0.1, gravityZ: -0.99), "pointing at the ceiling has no level")
        XCTAssertTrue(FrameLevel.isLevel(4))
        XCTAssertTrue(FrameLevel.isLevel(-7), "turned a little: levelled, not left out")
        XCTAssertFalse(FrameLevel.isLevel(-25))

        func still(_ i: Int, roll: Double?, sharp: Double = 0.01) -> PhotoCandidate {
            PhotoCandidate(index: i, time: Double(i) * 2, room: "Lounge Room",
                           quality: FrameQuality(mean: 0.5, spread: 0.2, sharpness: sharp, hash: UInt64(i) &* 0x9E3779B97F4A7C15), aim: "walls", roll: roll)
        }
        let frames = [still(1, roll: 12), still(2, roll: 1), still(3, roll: 0), still(4, roll: 2, sharp: 0.002), still(5, roll: 1)]
        var planner = PhotoPlanner(frames: frames)
        // I14: the heating unit, tilted 12 degrees and barely in frame, against level ones.
        var f = InspectionFinding(room: "Lounge Room", item: "Heating/Air Conditioner", clean: true, undamaged: true)
        f.itemBoxes = [FrameBox(frame: 1, box: [0.1, 0.1, 0.8, 0.5]),      // fills it, but tilted
                       FrameBox(frame: 2, box: [0.7, 0.1, 0.1, 0.05]),     // barely in it
                       FrameBox(frame: 3, box: [0.2, 0.1, 0.6, 0.35]),     // level, fills it
                       FrameBox(frame: 5, box: [0.2, 0.1, 0.6, 0.35], sure: false)]
        let picked = planner.assignRows([f])
        XCTAssertEqual(picked[0], 3)
        XCTAssertEqual(planner.labelVerdicts[3], .verified)
        XCTAssertTrue(planner.isGood(frames[0]), "a still turned 12 degrees can be levelled")
        XCTAssertFalse(planner.isGood(still(9, roll: 30)), "one turned 30 degrees is never a photo")

        // Rows get their photo from the AI's boxes; a box where the item can't be is skipped.
        var planner2 = PhotoPlanner(frames: frames)
        planner2.window = 0.5
        let id = UUID()
        let req = ItemPhotoRequest(id: id, key: "lights", asked: [2, 5, 3], name: "Light Fittings",
                                   boxes: [FrameBox(frame: 2, box: [0.4, 0.8, 0.2, 0.1]), FrameBox(frame: 3, box: [0.3, 0.05, 0.4, 0.2]),
                                           FrameBox(frame: 5, box: [0.4, 0.05, 0.1, 0.05])])
        let plan = planner2.planItemPhotos(room: "Lounge Room", items: [req], target: 0)
        XCTAssertEqual(plan[id]?.first, 3, "the best one first")
        XCTAssertFalse(plan[id]?.contains(2) ?? true, "a light on the floor is skipped")
        XCTAssertEqual(planner2.labelVerdicts[3], .verified)
    }

    // MARK: I4, I6, I12 Rooms from what is in them

    private func names(_ r: inout ConditionReport, _ seq: [(String, [String], Int)], chosen: Bool = false, filmed: String? = nil) -> [String] {
        var labels: [String?] = [], things: [[String]] = []
        for (label, seen, n) in seq {
            for _ in 0..<n {
                labels.append(label)
                things.append(seen)
            }
        }
        let start = filmed ?? r.rooms[0].name
        return r.frameRooms(filmed: Array(repeating: start, count: labels.count), chosen: Array(repeating: chosen, count: labels.count),
                            labels: labels, things: things)
    }

    private func runs(_ list: [String]) -> [String] {
        var out: [String] = []
        for n in list where out.last != n { out.append(n) }
        return out
    }

    func testAWholeHouseFilmedWithoutPickingIsSplitIntoItsRooms() {
        var r = layoutReport([.entranceHall: 1, .lounge: 1, .kitchen: 1, .bedroom: 2, .ensuite: 1, .bathroom: 1])
        let seq: [(String, [String], Int)] = [
            ("Living room", ["sofa"], 4), ("Hallway", [], 3), ("Bedroom 1", ["bed"], 4), ("Bathroom", ["bath", "toilet"], 3),
            ("Hallway", [], 2), ("Bedroom 1", ["bed"], 4), ("Bathroom", ["shower"], 3), ("Kitchen", ["stove"], 3),
        ]
        let got = names(&r, seq)
        XCTAssertEqual(runs(got), ["Lounge Room", "Entrance Hall", "Bedroom", "Bathroom", "Entrance Hall", "Bedroom 2", "Ensuite", "Kitchen"])
        XCTAssertEqual(r.rooms.count, 7, "matched to the layout: no rooms added")
        r.roomSpans = ConditionReport.spans(from: got.enumerated().map { (time: Double($0.offset) * 1.25, room: $0.element) })
        let notFilmed = r.rooms.filter { r.roomStatus($0) == "Not filmed" }.map(\.name)
        r.hasVideo = true
        XCTAssertEqual(r.rooms.filter { r.roomStatus($0) == "Not filmed" }.map(\.name), [], "every room filmed is filmed \(notFilmed)")
    }

    func testABathIsABathroomWhateverItWasCalled() {
        var r = layoutReport([.lounge: 1, .bathroom: 1, .bedroom: 1])
        let got = names(&r, [("Lounge room", ["sofa"], 3), ("Lounge room", ["bath", "vanity"], 3), ("Lounge room", ["bed"], 3)])
        XCTAssertEqual(runs(got), ["Lounge Room", "Bathroom", "Bedroom"])
    }

    func testAPickThatIsClearlyWrongIsOverruledByWhatTheStillsShow() {
        var r = layoutReport([.lounge: 1, .bathroom: 1])
        // "Lounge Room" was tapped once and never changed; four stills in a row show a bath.
        let got = names(&r, [("Lounge room", [], 3), ("Bathroom", ["bath"], 4), ("Lounge room", [], 3), ("Lounge room", ["bath"], 1)],
                        chosen: true, filmed: "Lounge Room")
        XCTAssertEqual(got, Array(repeating: "Lounge Room", count: 3) + Array(repeating: "Bathroom", count: 4) + Array(repeating: "Lounge Room", count: 4),
                       "one odd still doesn't overrule a pick")
    }

    func testABedroomAndItsEnsuiteAndTheNextBedroom() {
        var r = layoutReport([.entranceHall: 1, .bedroom: 2, .ensuite: 1, .bathroom: 1])
        let got = names(&r, [("Bedroom 1", ["bed"], 3), ("Ensuite", ["shower"], 2), ("Bedroom 1", ["bed"], 3), ("Hallway", [], 2), ("Bedroom 1", ["bed"], 3)])
        XCTAssertEqual(runs(got), ["Bedroom", "Ensuite", "Bedroom", "Entrance Hall", "Bedroom 2"])
    }

    func testASecondBathroomOnAnOldFormIsARoomOfItsOwn() {
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        r.rooms = [ReportRoom(name: "Lounge room", items: [ReportItem(name: "walls")]), ReportRoom(name: "Bathroom", items: [ReportItem(name: "walls")])]
        let got = names(&r, [("Bathroom", ["bath"], 3), ("Lounge room", [], 3), ("Bathroom", ["shower"], 3)])
        XCTAssertEqual(runs(got), ["Bathroom", "Lounge room", "Bathroom 2"])
        XCTAssertTrue(r.rooms.contains { $0.name == "Bathroom 2" })
        // The kitchen, the lounge and the kitchen again are still one kitchen.
        var k = ConditionReport(kind: .ingoing, address: "1 Test St")
        k.rooms = [ReportRoom(name: "Kitchen", items: [ReportItem(name: "walls")]), ReportRoom(name: "Lounge room", items: [ReportItem(name: "walls")])]
        XCTAssertEqual(runs(names(&k, [("Kitchen", ["stove"], 3), ("Lounge room", [], 3), ("Kitchen", [], 3)])), ["Kitchen", "Lounge room", "Kitchen"])
        XCTAssertEqual(k.rooms.count, 2)
    }

    func testRoomContents() {
        XCTAssertEqual(RoomEvidence.family(of: ["bath", "toilet"]), "bathroom")
        XCTAssertEqual(RoomEvidence.family(of: ["toilet"]), "toilet")
        XCTAssertEqual(RoomEvidence.family(of: ["stove"]), "kitchen")
        XCTAssertNil(RoomEvidence.family(of: ["bed", "bath"]), "two rooms at once settles nothing")
        XCTAssertNil(RoomEvidence.family(of: ["sofa"]), "a sofa alone doesn't move a room")
        XCTAssertEqual(RoomEvidence.family(of: ["sofa"], label: "Living room"), "lounge")
        XCTAssertTrue(RoomEvidence.compatible("bathroom", "ensuite"))
        XCTAssertFalse(RoomEvidence.compatible("bathroom", "lounge"))
    }

    // MARK: I5 Naming things while filming

    func testThingsNamedWhileFilmingFillBlankRows() {
        XCTAssertEqual(LiveNaming.item(forClassifierLabels: ["structure", "stove", "kitchen"]), "Oven")
        XCTAssertEqual(LiveNaming.item(forClassifierLabels: ["window_shade"]), "Blinds")
        XCTAssertNil(LiveNaming.item(forClassifierLabels: ["structure", "wood_processed"]))
        XCTAssertEqual(LiveNaming.row(for: "oven", in: ["Ceiling", "Oven", "Stovetop/Griller"]), "Oven")
        XCTAssertEqual(LiveNaming.row(for: "blinds", in: ["Walls", "Blinds/Curtains"]), "Blinds/Curtains")
        XCTAssertNil(LiveNaming.row(for: "piano", in: ["Walls", "Blinds/Curtains"]))

        let said = #"{"damage": false, "item": "oven", "itemBox": [0.2, 0.4, 0.5, 0.4], "clean": true, "undamaged": true, "sure": true, "reading": null}"#
        let seen = FindingParser.liveItem(from: said, time: 12)
        XCTAssertEqual(seen?.item, "oven")
        XCTAssertEqual(seen?.sure, true)
        XCTAssertNil(FindingParser.liveReading(from: said))
        XCTAssertEqual(FindingParser.liveReading(from: #"{"reading": "0 4 5 2 1.3"}"#), "04521.3")

        var r = layoutReport([.kitchen: 1, .lounge: 1])
        r.roomSpans = [RoomSpan(room: "Lounge Room", start: 0), RoomSpan(room: "Kitchen", start: 10)]
        var oven = seen!
        oven.frameIndex = 9
        let unsure = LiveSighting(time: 14, item: "dishwasher", clean: true, undamaged: true, sure: false)
        let found = r.liveFindings([oven, oven, unsure])
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].room, "Kitchen", "the room the video was in at that moment")
        XCTAssertEqual(found[0].item, "Oven")
        XCTAssertEqual(found[0].photoCheck, LabelVerdict.unsure.rawValue, "the still is a moment off: its name waits for Keep")
        r.apply(found, keepFilled: true)
        XCTAssertEqual(r.rooms.first { $0.name == "Kitchen" }?.items.first { $0.name == "Oven" }?.start.clean, .yes)
    }

    func testLiveCuesAreOnUnlessThePhoneIsHot() {
        XCTAssertTrue(LiveCuePolicy.allowed(.nominal))
        XCTAssertTrue(LiveCuePolicy.allowed(.fair))
        XCTAssertFalse(LiveCuePolicy.allowed(.serious))
        XCTAssertFalse(LiveCuePolicy.allowed(.critical))
    }

    // MARK: I7 How much is left

    func testANormalHomeLeavesFewerThanTenRows() {
        var r = layoutReport([.entranceHall: 1, .lounge: 1, .dining: 1, .kitchen: 1, .bedroom: 3, .ensuite: 1, .bathroom: 1, .laundry: 1, .exterior: 1])
        r.hasVideo = true
        let before = r.rowsToFinish
        XCTAssertGreaterThan(before, 50, "a blank report is all to do")
        for (k, room) in r.rooms.enumerated() {
            var findings: [InspectionFinding] = []
            for (j, item) in room.items.enumerated() {
                // About one row in seven isn't in the footage; one row in every fourth room is too dark to judge.
                if j % 7 == 6 { continue }
                if k % 4 == 0 && j == 0 {
                    findings.append(InspectionFinding(room: room.name, item: item.name, comment: "Too dark to judge", uncertain: true))
                    continue
                }
                var f = InspectionFinding(room: room.name, item: item.name, clean: true, undamaged: true,
                                          comment: "Appears clean and in good condition.", frameIndex: k * 100 + j)
                if ConditionReport.asksWorking(item.name), j % 2 == 0 { f.working = true }
                findings.append(f)
            }
            r.apply(RowAnswers.merge(findings))
            let absent = room.name == "Exterior" ? ["Shed"] : []
            r.completeRows(room: room.name, impression: RoomImpression(clean: true, undamaged: true, absent: absent))
        }
        r.applySafety([SafetySighting(kind: .smokeAlarm, room: "Entrance Hall", frameIndex: 1, location: "ceiling"),
                       SafetySighting(kind: .smokeAlarm, room: "Bedroom 2", frameIndex: 2, location: "ceiling outside the door"),
                       SafetySighting(kind: .waterMeter, room: "Exterior", frameIndex: 3, reading: "01234.5"),
                       SafetySighting(kind: .electricityMeter, room: "Exterior", frameIndex: 4, reading: "45678.9")]) { "s\($0).jpg" }
        let left = r.rowsToFinish
        XCTAssertLessThan(left, 10, "rows left on a normal home: \(left) of \(before)")
        XCTAssertEqual(r.leftCount, 0)
        XCTAssertEqual(r.missingChecks, ["Smoke alarms", "Gas meter"], "testing the alarms and saying there is no gas are the inspector's")
    }
}
