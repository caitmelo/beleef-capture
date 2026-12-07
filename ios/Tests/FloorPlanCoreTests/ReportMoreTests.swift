import XCTest
@testable import FloorPlanCore

final class ReportMoreTests: XCTestCase {
    private func report(_ kind: InspectionKind = .ingoing, now: Date = Date()) -> ConditionReport {
        ConditionReport(kind: kind, address: "14 Short Street, Waterloo NSW 2017", now: now)
    }

    func testDarkRoomsNeedFourSecondsAndMostOfThemDark() {
        let filmed = ["Kitchen": 10.0, "Bathroom": 3.0, "Bedroom 1": 8.0]
        let dark = ["Kitchen": 7.0, "Bathroom": 3.0, "Bedroom 1": 2.0]
        XCTAssertEqual(ReportDarkness.darkRooms(filmed: filmed, dark: dark), ["Kitchen"])
    }

    func testMoveRowStopsAtTheEnds() {
        var r = report()
        let first = r.rooms[0].items[0].id
        XCTAssertFalse(r.moveItem(first, by: -1))
        XCTAssertTrue(r.moveItem(first, by: 1))
        XCTAssertEqual(r.rooms[0].items[1].id, first)
    }

    func testNoWithoutEvidenceGivesAReasonUntilACommentIsAdded() {
        var r = report()
        r.rooms[0].items[0].start.undamaged = .no
        XCTAssertTrue(r.lacksEvidence(r.rooms[0].items[0]))
        XCTAssertEqual(r.attentionReason(r.rooms[0].items[0]), "Marked No: add a comment or a photo")
        r.rooms[0].items[0].start.comment = "Dent beside the handle"
        XCTAssertFalse(r.lacksEvidence(r.rooms[0].items[0]))
    }

    func testRoomsThatDoNotFitTheStillBudgetAreLeftWhole() {
        let counts = [(room: "A", stills: 10), (room: "B", stills: 10), (room: "C", stills: 0), (room: "D", stills: 3)]
        let plan = ConditionReport.roomsWithinBudget(counts, perRoom: 6, budget: 10)
        XCTAssertEqual(plan.read, ["A", "D"])
        XCTAssertEqual(plan.unread, ["B"])
    }

    func testAnalysedLineCountsASecondPass() {
        var r = report()
        r.noteAnalysed(read: ["A", "B"], unread: ["C", "D"])
        XCTAssertEqual(r.analysedLine, "Analysed 2 of 4 rooms. Not read yet: C, D.")
        r.noteAnalysed(read: ["C"], unread: ["D"])
        XCTAssertEqual(r.analysedLine, "Analysed 3 of 4 rooms. Not read yet: D.")
        r.noteAnalysed(read: ["D"], unread: [])
        XCTAssertNil(r.analysedLine)
        XCTAssertTrue(r.unreadRooms.isEmpty)
    }

    func testMeterNoAccessKeepsItsReason() {
        var r = report()
        r.setMeterNoAccess(true, meter: "gas", reason: "Locked")
        XCTAssertTrue(r.meterNoAccess("gas"))
        XCTAssertEqual(r.meterNoAccessLines, ["Gas meter: no access (Locked)"])
        r.setMeterNoAccess(false, meter: "gas")
        XCTAssertFalse(r.meterNoAccess("gas"))
        XCTAssertEqual(r.meterNoAccessReason("gas"), "")
    }

    func testRenamedRoomIsPairedByWhereItSits() {
        var old = report()
        var new = report(.outgoing)
        new.rooms = old.rooms
        // The same room, renamed, in the same place; and one that has moved too far to be the same.
        new.rooms[1].name = "Study"
        old.setRoomCentre(old.rooms[1].id, x: 4, y: 2)
        new.setRoomCentre(new.rooms[1].id, x: 4.3, y: 2.2)
        let pairs = new.roomPairs(with: old)
        XCTAssertEqual(pairs[new.rooms[1].id], old.rooms[1].id)
        let diff = new.roomDifferences(against: old)
        XCTAssertTrue(diff.new.isEmpty)
        XCTAssertTrue(diff.gone.isEmpty)
        XCTAssertEqual(diff.renamed.count, 1)

        new.setRoomCentre(new.rooms[1].id, x: 9, y: 9)
        let far = new.roomDifferences(against: old)
        XCTAssertEqual(far.new, ["Study"])
        XCTAssertEqual(far.gone, [old.rooms[1].name])
    }

    func testAdoptingAnIngoingReportNeverTouchesEndAnswers() {
        var ingoing = report()
        ingoing.rooms[0].items[0].start.clean = .yes
        ingoing.rooms[0].items[0].start.comment = "As new"
        var out = report(.outgoing)
        out.rooms = ingoing.rooms.map { room in
            var copy = room
            copy.items = room.items.map { ReportItem(name: $0.name) }
            return copy
        }
        out.rooms[0].items[0].end.clean = .no
        let taken = out.adoptStart(from: ingoing)
        XCTAssertEqual(taken, 1)
        XCTAssertEqual(out.rooms[0].items[0].start.comment, "As new")
        XCTAssertEqual(out.rooms[0].items[0].end.clean, .no)
        XCTAssertEqual(out.comparedWith, ingoing.id)
    }

    func testPhotoRangeText() {
        XCTAssertEqual(ConditionReport.photoRangeText([]), "")
        XCTAssertEqual(ConditionReport.photoRangeText([4]), "Photo 4")
        XCTAssertEqual(ConditionReport.photoRangeText([14, 12, 13]), "Photos 12\u{2013}14")
        XCTAssertEqual(ConditionReport.photoRangeText([3, 7]), "Photos 3, 7")
    }

    func testLocationText() {
        XCTAssertEqual(ConditionReport.locationText(latitude: -33.899, longitude: 151.207), "33.8990\u{00B0} S, 151.2070\u{00B0} E")
    }

    func testASecondStretchOfFilmingIsAddedAfterTheFirst() {
        var r = report()
        r.videoSeconds = 370
        r.addClip(endingAt: 495)
        XCTAssertEqual(r.clips.count, 2)
        XCTAssertEqual(r.clips[1].start, 370, accuracy: 0.001)
        XCTAssertEqual(r.clipsLine, "Filmed in 2 parts: 6:10 and 2:05")
    }

    func testReferenceFileTurnsComparisonOffAndBackOn() {
        var r = report(.outgoing)
        r.addReferenceFile("ingoing.pdf")
        XCTAssertEqual(r.edgeData.comparisonOff, ConditionReport.referenceOffLine)
        r.removeReferenceFile("ingoing.pdf")
        XCTAssertNil(r.edgeData.comparisonOff)
        XCTAssertTrue(r.referenceFiles.isEmpty)
    }

    func testPeriodicReportShowsLastVisitAndWhatChanged() {
        let then = Date(timeIntervalSinceNow: -90 * 86400)
        var last = report(.periodic, now: then)
        last.rooms[0].items[0].start.clean = .yes
        var now = report(.periodic)
        now.rooms = last.rooms
        now.rooms[0].items[0].start.clean = .no
        XCTAssertEqual(now.lastVisit(among: [last, now])?.id, last.id)
        let pairs = now.roomPairs(with: last)
        let value = now.lastValue(for: now.rooms[0].items[0], in: now.rooms[0], from: last, pairs: pairs)
        XCTAssertEqual(value?.changed, true)
        // A periodic room has one row, so "unchanged" is checked on the next room.
        let same = now.lastValue(for: now.rooms[1].items[0], in: now.rooms[1], from: last, pairs: pairs)
        XCTAssertNil(same)
    }
}
