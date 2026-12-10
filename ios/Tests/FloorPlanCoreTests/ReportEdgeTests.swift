import XCTest
@testable import FloorPlanCore

final class ReportEdgeTests: XCTestCase {
    private func report(_ kind: InspectionKind = .ingoing) -> ConditionReport {
        ConditionReport(kind: kind, address: "14 Short Street, Waterloo NSW 2017")
    }

    func testNotApplicableRoomLeavesTheCount() {
        var r = report()
        let room = r.rooms[2]
        r.setNotApplicable(true, room: room.id)
        XCTAssertTrue(r.isNotApplicable(room))
        XCTAssertEqual(r.applicableRooms.count, r.rooms.count - 1)
        r.setNotApplicable(false, room: room.id)
        XCTAssertNil(r.edge)
    }

    func testDuplicateRoomTakesTheNextFreeNumber() {
        var r = report()
        r.rooms[1].name = "Bedroom 2"
        r.rooms[2].name = "Bedroom 3"
        let id = r.duplicateRoom(r.rooms[1].id)
        XCTAssertEqual(r.rooms.first { $0.id == id }?.name, "Bedroom 4")
        XCTAssertEqual(r.rooms[2].id, id)
        XCTAssertTrue(r.rooms[2].items.allSatisfy { !$0.start.isChecked })
    }

    func testMoveRoomStopsAtTheEnds() {
        var r = report()
        let first = r.rooms[0].id
        XCTAssertFalse(r.moveRoom(first, by: -1))
        XCTAssertTrue(r.moveRoom(first, by: 1))
        XCTAssertEqual(r.rooms[1].id, first)
    }

    func testNoWithoutEvidenceIsListedUntilACommentIsAdded() {
        var r = report()
        r.rooms[0].items[0].start.undamaged = .no
        XCTAssertEqual(r.needsEvidence.count, 1)
        XCTAssertEqual(r.damagedWithoutPhoto.count, 1)
        r.rooms[0].items[0].start.comment = "Dent beside the handle"
        XCTAssertEqual(r.needsEvidence.count, 0)
        XCTAssertEqual(r.damagedWithoutPhoto.count, 1)
        r.rooms[0].items[0].photos.append(ReportPhoto(fileName: "a.jpg", phase: .start))
        XCTAssertEqual(r.damagedWithoutPhoto.count, 0)
    }

    func testVideoAnswersAreMarkedAndHandEditsClearTheMark() {
        let before = report()
        var filled = before
        filled.rooms[0].items[0].start.clean = .yes
        filled.rooms[0].items[1].start.undamaged = .no
        filled.markAIFilled(since: before)
        XCTAssertEqual(filled.unconfirmedAI.count, 2)
        var edited = filled
        edited.rooms[0].items[0].start.clean = .no
        edited.noteHandEdits(since: filled)
        XCTAssertEqual(edited.unconfirmedAI.count, 1)
    }

    func testVideoCannotSayWorkingWithoutSeeingIt() {
        let before = report()
        var filled = before
        filled.rooms[0].items[0].start.working = .yes
        filled.rooms[0].items[0].start.comment = "Light fitting present"
        filled.rooms[0].items[1].start.working = .yes
        filled.rooms[0].items[1].start.comment = "Light switched on and working"
        filled.markAIFilled(since: before)
        filled.temperAIWorking()
        XCTAssertEqual(filled.rooms[0].items[0].start.working, .unset)
        XCTAssertFalse(filled.isNotTested(filled.rooms[0].items[0]), "Not tested is never switched on by the app")
        XCTAssertEqual(filled.rooms[0].items[1].start.working, .yes)
    }

    func testUnbackedNoFromTheVideoBecomesAQuestion() {
        let before = report()
        var filled = before
        filled.rooms[0].items[0].start.undamaged = .no
        filled.markAIFilled(since: before)
        filled.dropUnbackedAINos()
        XCTAssertEqual(filled.rooms[0].items[0].start.undamaged, .unset)
        XCTAssertTrue(filled.isUncertain(filled.rooms[0].items[0]))
    }

    func testMoveFindingKeepsTheTargetsOwnAnswers() {
        var r = report()
        r.rooms[0].items[0].start = ItemState(clean: .yes, undamaged: .no, comment: "Scratch")
        r.rooms[0].items[0].photos = [ReportPhoto(fileName: "a.jpg", phase: .start)]
        r.rooms[1].items[0].start.clean = .no
        XCTAssertTrue(r.moveFinding(from: r.rooms[0].items[0].id, toRoom: r.rooms[1].id, item: r.rooms[1].items[0].id))
        XCTAssertEqual(r.rooms[1].items[0].start.clean, .no)
        XCTAssertEqual(r.rooms[1].items[0].start.undamaged, .no)
        XCTAssertEqual(r.rooms[1].items[0].start.comment, "Scratch")
        XCTAssertEqual(r.rooms[1].items[0].photos.count, 1)
        XCTAssertFalse(r.rooms[0].items[0].start.isChecked)
        XCTAssertTrue(r.rooms[0].items[0].photos.isEmpty)
    }

    func testDamageMarkCarriesItsPhotoOntoTheRow() {
        var r = report()
        let room = r.rooms[0].name
        let item = r.rooms[0].items[1].name
        r.rooms[0].loosePhotos = [ReportPhoto(fileName: "mark.jpg", time: 12.2, phase: .start)]
        XCTAssertTrue(r.applyDamage(DamageNote(time: 12.0, item: item, note: "Hole"), room: room, photo: nil))
        XCTAssertTrue(r.rooms[0].loosePhotos.isEmpty)
        XCTAssertEqual(r.rooms[0].items[1].photos.first?.fileName, "mark.jpg")
        XCTAssertEqual(r.rooms[0].items[1].start.undamaged, .no)
        // With no waiting still, the fresh one is used.
        var s = report()
        XCTAssertTrue(s.applyDamage(DamageNote(time: 5, item: item), room: room, photo: ReportPhoto(fileName: "fresh.jpg", time: 5, phase: .start)))
        XCTAssertEqual(s.rooms[0].items[1].photos.first?.fileName, "fresh.jpg")
    }

    func testReturnByIsSevenDaysOn() {
        XCTAssertEqual(ConditionReport.returnBy(given: "28/11/2026"), "05/12/2026")
        XCTAssertNil(ConditionReport.returnBy(given: "soon"))
    }

    func testAddressesTypedDifferentlyStillMatchButNotAnotherUnit() {
        XCTAssertEqual(ConditionReport.addressLikeness("Unit 3/14 Short Street, Waterloo NSW 2017", "3/14 short st waterloo"), 1)
        XCTAssertEqual(ConditionReport.addressLikeness("3/14 Short St Waterloo", "4/14 Short St Waterloo"), 0)
        XCTAssertGreaterThan(ConditionReport.addressLikeness("14 Short St Waterloo", "14 Short St"), 0.6)
    }

    func testRoomsAddedOrDroppedBetweenReportsAreNamed() {
        let ingoing = report()
        var outgoing = ConditionReport.outgoing(from: ingoing)
        outgoing.rooms.removeLast()
        outgoing.rooms.append(ReportRoom(name: "Study", items: []))
        let m = outgoing.roomMatches(against: ingoing)
        XCTAssertEqual(m.new, ["Study"])
        XCTAssertEqual(m.gone, [ingoing.rooms.last!.name])
    }

    func testFileNameAndDamagesText() {
        var r = report(.outgoing)
        r.address = "3/14 Short St: Waterloo"
        XCTAssertFalse(r.fileName().contains("/"))
        XCTAssertFalse(r.fileName().contains(":"))
        XCTAssertTrue(r.fileName().hasSuffix(".pdf"))
        XCTAssertTrue(r.damagesText().contains("Nothing was marked"))
        r.rooms[0].items[0].end = ItemState(undamaged: .no, comment: "Cracked")
        XCTAssertTrue(r.damagesText().contains("damaged. Cracked"))
    }

    func testTenantsMustSignOrHaveAReason() {
        var r = report()
        r.setTenants([TenantParty(name: "A"), TenantParty(name: "B", notSigned: "Not present", notSignedOn: "03/12/2026")])
        XCTAssertTrue(r.finaliseReminders.contains { $0.contains("1 tenant") })
    }

    func testOlderReportsStillLoad() throws {
        let data = try JSONEncoder().encode(report())
        var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        object["edge"] = nil
        let back = try JSONDecoder().decode(ConditionReport.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(back.edge)
    }
}
