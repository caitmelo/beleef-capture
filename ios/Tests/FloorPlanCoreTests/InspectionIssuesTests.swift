import XCTest
@testable import FloorPlanCore

/// The 11 Dec issue list, items 37 to 51 (8 Short St, filmed on 9 Dec): smoke alarms seen are on
/// the Checks card, a later reading keeps them and the rooms it found, a pick gives way to the AI's
/// sorting, rows the video didn't show are one tap, bubbles only on what the AI boxed, crooked stills
/// levelled, and "From the video" opens at the best moment.
final class InspectionIssuesTests: XCTestCase {
    private func layoutReport(_ counts: [AreaType: Int]) -> ConditionReport {
        var r = ConditionReport(kind: .ingoing, address: "8 Short St")
        r.applyLayout(PropertyLayout(counts: counts))
        return r
    }

    // MARK: 37 A smoke alarm that was filmed

    func testASmokeAlarmTheAIWasUnsureOfIsStillPresent() {
        var r = layoutReport([.entranceHall: 1, .bedroom: 1])
        let seen = [SafetySighting(kind: .smokeAlarm, room: "Entrance Hall", frameIndex: 7, location: "ceiling", sure: false)]
        r.applySafety(seen, time: { $0 == 7 ? 42 : nil }) { "still-\($0).jpg" }
        let alarms = r.checkList.alarms
        XCTAssertEqual(alarms.count, 1)
        XCTAssertEqual(alarms[0].present, .yes, "an alarm the video showed is Present, never left blank")
        XCTAssertTrue(alarms[0].location.hasSuffix("(check)"))
        XCTAssertEqual(alarms[0].photo, "still-7.jpg")
        XCTAssertEqual(alarms[0].videoTime, 42)
        XCTAssertFalse(r.checkList.alarmsNotApplicable)
        XCTAssertEqual(r.moments(alarm: alarms[0].id).first, 42, "From the video opens where it was seen")
    }

    func testALaterReadingBringsTheAlarmsMetersAndRoomsItFound() {
        var before = layoutReport([.entranceHall: 1, .lounge: 1, .bathroom: 1])
        before.analysisPending = "Waiting for internet"
        before.roomSpans = [RoomSpan(room: "Lounge Room", start: 0)]
        var filled = before
        filled.applySafety([SafetySighting(kind: .smokeAlarm, room: "Entrance Hall", frameIndex: 1, location: "ceiling"),
                            SafetySighting(kind: .waterMeter, room: "Outside", frameIndex: 2, reading: "01234.5")]) { "s\($0).jpg" }
        filled.rooms.append(ReportRoom(name: "Bathroom 2", items: [ReportItem(name: "walls")]))
        filled.roomSpans = [RoomSpan(room: "Lounge Room", start: 0), RoomSpan(room: "Entrance Hall", start: 12),
                            RoomSpan(room: "Bathroom 2", start: 30)]
        filled.analysisPending = nil
        // Meanwhile the electricity meter was typed in by hand.
        var current = before
        current.checks = ReportChecks(electricity: MeterCheck(reading: "777"))
        let merged = ConditionReport.merging(filled, onto: current, since: before)
        XCTAssertEqual(merged.checkList.alarms.first?.present, .yes, "the alarm the reading found is on the card")
        XCTAssertEqual(merged.checkList.alarms.first?.photo, "s1.jpg")
        XCTAssertEqual(merged.waterReading, "01234.5")
        XCTAssertEqual(merged.checkList.water.photo, "s2.jpg")
        XCTAssertEqual(merged.checkList.electricity.reading, "777", "what was typed meanwhile stays")
        XCTAssertTrue(merged.rooms.contains { $0.name == "Bathroom 2" }, "a room the reading found is on the report")
        XCTAssertEqual(merged.roomSpans?.map(\.room), ["Lounge Room", "Entrance Hall", "Bathroom 2"])
        var m = merged
        m.hasVideo = true
        XCTAssertNotEqual(m.roomStatus(m.rooms.first { $0.name == "Entrance Hall" }!), "Not filmed")
    }

    // MARK: 38 to 40, 51 Rooms filmed, read and named

    func testAPickGivesWayWhenTheAISeesAnotherRoomForAWhile() {
        var r = layoutReport([.entranceHall: 1, .lounge: 1, .dining: 1, .kitchen: 1])
        // "Lounge Room" tapped once; then the hall and the dining room were filmed without tapping.
        let labels: [String?] = ["Living room", "Living room", "Living room", "Hallway", "Hallway", "Hallway", "Hallway", "Hallway",
                                 "Living room", "Hallway", "Living room"]
        let got = r.frameRooms(filmed: Array(repeating: "Lounge Room", count: labels.count),
                               chosen: Array(repeating: true, count: labels.count), labels: labels)
        XCTAssertEqual(Array(got[3...7]), Array(repeating: "Entrance Hall", count: 5), "five stills of the hall are the hall")
        XCTAssertEqual(got[9], "Lounge Room", "one still of the hall doesn't overrule a pick")
        XCTAssertEqual(got[0], "Lounge Room")
    }

    func testOnlyRoomsAreOfferedWhenSortingTheStills() {
        let names = ConditionReport(kind: .ingoing, address: "8 Short St").rooms.map(\.name)
        let offered = RoomMatcher.sortingNames(names)
        XCTAssertFalse(offered.contains("General"), "a section of the form, not a room to stand in")
        XCTAssertFalse(offered.contains("Security / safety"))
        XCTAssertTrue(offered.contains("Entrance / hall"))
        XCTAssertTrue(offered.contains("Bedroom 1"))
        // Footage outside still lands on General.
        var r = ConditionReport(kind: .ingoing, address: "8 Short St")
        XCTAssertEqual(r.matchRoom(named: "Outside").map { r.rooms[$0].name }, "General")
        XCTAssertEqual(r.frameRooms(filmed: ["Lounge room", "Lounge room"], chosen: [false, false], labels: ["Front exterior", "Front exterior"]),
                       ["General", "General"])
    }

    func testRowsTheVideoDidNotShowAreOneTap() {
        var r = layoutReport([.entranceHall: 1, .lounge: 1])
        r.hasVideo = true
        r.roomSpans = [RoomSpan(room: "Entrance Hall", start: 0), RoomSpan(room: "Lounge Room", start: 10)]
        let hall = r.rooms.first { $0.name == "Entrance Hall" }!
        let first = hall.items[0]
        r.apply([InspectionFinding(room: "Entrance Hall", item: first.name, clean: true, undamaged: true)])
        let blank = r.blankRows(in: r.rooms.first { $0.id == hall.id }!).count
        XCTAssertEqual(blank, hall.items.count - 1)
        XCTAssertEqual(r.markRestNotSeen(room: hall.id), blank)
        let after = r.rooms.first { $0.id == hall.id }!
        XCTAssertEqual(r.leftCount(in: after), 0, "every row has an answer")
        XCTAssertEqual(after.items[0].start.clean, .yes, "an answer given is kept")
        XCTAssertTrue(r.isNotSeenPlaceholder(after.items[1]))
        let lounge = r.rooms.first { $0.name == "Lounge Room" }!
        r.markRestNotSeen(room: lounge.id)
        let others = r.rooms.filter { $0.id != hall.id && $0.id != lounge.id }.reduce(0) { $0 + r.leftCount(in: $1) }
        XCTAssertEqual(r.rowsToFinish, r.missingChecks.count + 2 + others, "rows not seen are one thing a room, not one a row")
    }

    // MARK: 41, 42, 45, 46, 50 Bubbles only on what the AI boxed

    func testSurfacesArePinnedOnlyOnAStillAimedAtThem() {
        let verified = LabelVerdict.verified.rawValue
        let wide: [Double] = [0.1, 0.55, 0.8, 0.4]
        XCTAssertFalse(ConditionReport.canPin(item: "floor coverings", verdict: verified, box: wide, aim: "walls", view: nil),
                       "no Floor coverings on a toaster on the bench")
        XCTAssertTrue(ConditionReport.canPin(item: "floor coverings", verdict: verified, box: wide, aim: "floor", view: nil))
        XCTAssertFalse(ConditionReport.canPin(item: "walls/picture hooks", verdict: verified, box: [0.2, 0.2, 0.5, 0.5], aim: nil, view: nil))
        XCTAssertTrue(ConditionReport.canPin(item: "walls/picture hooks", verdict: verified, box: [0.2, 0.2, 0.5, 0.5], aim: "walls", view: nil))
        XCTAssertFalse(ConditionReport.canPin(item: "lights/power points", verdict: verified, box: [0.4, 0.05, 0.2, 0.1], aim: "floor", view: nil),
                       "no Lights on the floor by a suitcase")
        XCTAssertFalse(ConditionReport.canPin(item: "blinds/curtains", verdict: verified, box: [0.3, 0.2, 0.3, 0.4], aim: "walls", view: "wall"),
                       "no Blinds on a blank wall")
        XCTAssertFalse(ConditionReport.canPin(item: "doors/doorway frames", verdict: nil, box: [0.3, 0.1, 0.3, 0.8], aim: "walls", view: nil),
                       "no box checked, no bubble")

        var r = ConditionReport(kind: .ingoing, address: "8 Short St")
        r.rooms = [ReportRoom(name: "Lounge Room", items: [ReportItem(name: "Walls"), ReportItem(name: "Floor Coverings")])]
        var f = InspectionFinding(room: "Lounge Room", item: "Floor Coverings", clean: false, comment: "Stain near the sofa",
                                  frameIndex: 3, box: [0.1, 0.55, 0.8, 0.4])
        f.photoCheck = verified
        r.apply([f])
        XCTAssertEqual(r.addPins(for: [f], track: nil, time: { _ in 9 }, aim: { _ in "walls" }), 0)
        let notes = r.unpinnedNotes(room: "Lounge Room")
        XCTAssertEqual(notes.map(\.item.name), ["Floor Coverings"], "listed under the video instead")
        XCTAssertEqual(r.addPins(for: [f], track: nil, time: { _ in 9 }, aim: { _ in "floor" }), 1)
        XCTAssertTrue(r.unpinnedNotes(room: "Lounge Room").isEmpty)
    }

    // MARK: 43 Labels in every PDF

    func testUncheckedPhotosAreNotShownAsTheRowsInChanges() {
        var before = layoutReport([.lounge: 1])
        before.rooms[0].items[0].start = ItemState(clean: .yes, undamaged: .yes, comment: "Fine")
        var now = ConditionReport(kind: .ingoing, address: "8 Short St")
        now.rooms = before.rooms
        now.rooms[0].items[0].start = ItemState(clean: .yes, undamaged: .no, comment: "Hole")
        var unsure = ReportPhoto(fileName: "u.jpg", phase: .start)
        unsure.labelCheck = LabelVerdict.unsure.rawValue
        now.rooms[0].items[0].photos = [unsure]
        let changes = now.changes(since: before)
        XCTAssertFalse(changes.isEmpty)
        XCTAssertNil(changes[0].photo, "a photo the AI wasn't sure shows the row isn't printed beside its name")
    }

    // MARK: 44 Crooked photos

    func testATurnedStillIsLevelledAndCroppedClean() {
        XCTAssertNil(FrameLevel.straighten(1), "near enough level is left alone")
        XCTAssertEqual(FrameLevel.straighten(-12), -12)
        XCTAssertNil(FrameLevel.straighten(35), "too far to level")
        XCTAssertNil(FrameLevel.straighten(nil))
        XCTAssertEqual(FrameLevel.keptScale(width: 3, height: 4, degrees: 0), 1, accuracy: 1e-9)
        let k = FrameLevel.keptScale(width: 3, height: 4, degrees: 12)
        XCTAssertEqual(k, 3 / (3 * cos(12 * .pi / 180) + 4 * sin(12 * .pi / 180)), accuracy: 1e-9)
        // The kept rectangle, turned back, fits inside the picture at every corner.
        let a = 12 * Double.pi / 180, w = 3 * k, h = 4 * k
        for (x, y) in [(w / 2, h / 2), (-w / 2, h / 2)] {
            let rx = abs(x * cos(a) - y * sin(a)), ry = abs(x * sin(a) + y * cos(a))
            XCTAssertLessThanOrEqual(rx, 1.5 + 1e-9)
            XCTAssertLessThanOrEqual(ry, 2 + 1e-9)
        }
        let grown = FrameLevel.grownCrop([0.4, 0.4, 0.2, 0.2], degrees: 10, aspect: 0.75)
        XCTAssertLessThan(grown[0], 0.4)
        XCTAssertGreaterThan(grown[2], 0.2)
        XCTAssertEqual(grown[0] + grown[2] / 2, 0.5, accuracy: 1e-9, "grown about its middle")
        XCTAssertEqual(FrameLevel.grownCrop([0, 0, 1, 1], degrees: 10, aspect: 0.75), [0, 0, 1, 1], "never past the picture")
    }

    // MARK: 47 The right moment of the video

    func testFromTheVideoOpensAtTheRowsBestMoment() {
        var r = layoutReport([.kitchen: 1, .lounge: 1])
        r.videoSeconds = 120
        r.roomSpans = [RoomSpan(room: "Lounge Room", start: 0), RoomSpan(room: "Kitchen", start: 40)]
        let k = r.rooms.firstIndex { $0.name == "Kitchen" }!
        let item = r.rooms[k].items[0]
        var checked = ReportPhoto(fileName: "a.jpg", time: 55, phase: .start)
        checked.labelCheck = LabelVerdict.verified.rawValue
        r.rooms[k].items[0].photos = [ReportPhoto(fileName: "b.jpg", time: 48, phase: .start), checked,
                                      ReportPhoto(fileName: "c.jpg", time: 55.5, phase: .start)]
        let moments = r.moments(item: item.id)
        XCTAssertEqual(moments.first, 55, "the photo whose name was checked first")
        XCTAssertEqual(moments.count, 3)
        XCTAssertTrue(moments.contains(48))
        XCTAssertTrue(moments.contains(80), "then the middle of the time in the room")
        XCTAssertFalse(moments.contains(55.5), "moments a second apart are one")
    }
}
