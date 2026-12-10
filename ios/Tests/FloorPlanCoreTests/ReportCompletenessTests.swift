import XCTest
@testable import FloorPlanCore

/// Finalise waits until no row is blank. N/A, Not inspected and Not tested all count as answers.
final class ReportCompletenessTests: XCTestCase {
    private func tiny(_ kind: InspectionKind = .ingoing) -> ConditionReport {
        var r = ConditionReport(kind: kind, address: "1 Test St")
        r.rooms = [
            ReportRoom(name: "Kitchen", items: [ReportItem(name: "walls"), ReportItem(name: "light fittings")]),
            ReportRoom(name: "Garage", items: [ReportItem(name: "floor")]),
        ]
        return r
    }

    func testBlankRowsAreCounted() {
        let r = tiny()
        XCTAssertEqual(r.leftCount, 3)
        XCTAssertEqual(r.firstIncomplete?.item, r.rooms[0].items[0].id)
    }

    func testWorkingOnlyCountsWhereAsked() {
        var r = tiny()
        var s = ItemState(clean: .yes, undamaged: .yes)
        r.rooms[0].items[0].setState(s, .start)          // walls: no working column
        r.rooms[0].items[1].setState(s, .start)          // lights: working still blank
        XCTAssertTrue(r.isComplete(r.rooms[0].items[0]))
        // A blank Working never holds the report up, so Not tested is never switched on for it.
        XCTAssertTrue(r.isComplete(r.rooms[0].items[1]))
        XCTAssertFalse(r.isNotTested(r.rooms[0].items[1]))
        r.setNotTested(true, item: r.rooms[0].items[1].id)
        XCTAssertTrue(r.isComplete(r.rooms[0].items[1]))
        s.working = .no
        r.rooms[0].items[1].setState(s, .start)
        XCTAssertTrue(r.isComplete(r.rooms[0].items[1]), "a No is an answer")
    }

    func testNotInspectedAndRowNA() {
        var r = tiny()
        r.setNotInspected(true, item: r.rooms[0].items[0].id)
        r.setRowNotApplicable(true, item: r.rooms[0].items[1].id)
        XCTAssertEqual(r.leftCount(in: r.rooms[0]), 0)
        XCTAssertTrue(r.isRowNotApplicable(r.rooms[0].items[1]))
        r.setRowNotApplicable(false, item: r.rooms[0].items[1].id)
        XCTAssertEqual(r.leftCount(in: r.rooms[0]), 1)
    }

    func testRoomNotApplicableOrNotVisibleIsComplete() {
        var r = tiny()
        r.setNotApplicable(true, room: r.rooms[1].id)
        XCTAssertEqual(r.leftCount, 2)
        r.setNotVisible(true, room: r.rooms[0].id)
        XCTAssertEqual(r.leftCount, 0)
        XCTAssertNil(r.firstIncomplete)
    }

    func testFillBlanksNeverChangesAnAnswer() {
        var r = tiny()
        r.rooms[0].items[0].setState(ItemState(clean: .no), .start)
        r.setNotTested(true, item: r.rooms[0].items[1].id)
        let changed = r.fillBlanksAsGood(room: r.rooms[0].id)
        XCTAssertEqual(changed, 2)
        XCTAssertEqual(r.rooms[0].items[0].start.clean, .no)
        XCTAssertEqual(r.rooms[0].items[0].start.undamaged, .yes)
        XCTAssertEqual(r.rooms[0].items[1].start.working, .unset, "not tested stays not tested")
        XCTAssertEqual(r.leftCount(in: r.rooms[0]), 0)
        XCTAssertEqual(r.leftCount, 1, "the other room is untouched")
    }

    func testOutgoingAndCommercialUseTheEndColumns() {
        var r = tiny(.outgoing)
        r.rooms[0].items[0].setState(ItemState(clean: .yes, undamaged: .yes), .start)
        XCTAssertEqual(r.leftCount, 3, "start answers don't complete an outgoing row")
        r.commercial = true
        r.fillBlanksAsGood(room: r.rooms[0].id)
        XCTAssertEqual(r.leftCount, 1)
    }
}
