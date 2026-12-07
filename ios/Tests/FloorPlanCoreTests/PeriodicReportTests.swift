import XCTest
@testable import FloorPlanCore

final class PeriodicReportTests: XCTestCase {
    func testPeriodicIsTheShortForm() {
        let r = ConditionReport(kind: .periodic, address: "1 Test St")
        XCTAssertTrue(r.isShortPeriodic)
        XCTAssertTrue(r.questions.allSatisfy { $0.id.hasPrefix("pr-") })
        XCTAssertLessThanOrEqual(r.questions.count, 10)
        for room in r.rooms where room.name != "Outside" {
            XCTAssertEqual(room.items.map(\.name), [ConditionReport.periodicRow])
        }
        XCTAssertFalse(r.missingChecks.contains("Water meter"))
        XCTAssertFalse(r.missingChecks.contains("Electricity meter"))
    }

    func testIngoingKeepsTheFullForm() {
        let r = ConditionReport(kind: .ingoing, address: "1 Test St")
        XCTAssertFalse(r.isShortPeriodic)
        XCTAssertEqual(r.questions.count, ConditionReport.templateQuestions.count)
        XCTAssertGreaterThan(r.rooms.first { $0.name == "Kitchen" }?.items.count ?? 0, 5)
    }

    func testFindingsLandOnTheRoomRowAndNoIsKept() {
        var r = ConditionReport(kind: .periodic, address: "1 Test St")
        _ = r.apply([
            InspectionFinding(room: "Kitchen", item: "oven/griller", clean: false, comment: "Oven dirty"),
            InspectionFinding(room: "Kitchen", item: "bench tops/tiling", clean: true, undamaged: true, comment: "Chip in benchtop"),
        ])
        let row = r.rooms.first { $0.name == "Kitchen" }!.items[0]
        XCTAssertEqual(row.start.clean, .no)
        XCTAssertEqual(row.start.undamaged, .yes)
        XCTAssertTrue(row.start.comment.contains("Oven dirty"))
        XCTAssertTrue(row.start.comment.contains("Chip in benchtop"))
    }
}
