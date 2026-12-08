import XCTest
@testable import FloorPlanCore

/// The periodic (routine) report: rooms grouped into areas, one note and three answers per area.
final class RoutineReportTests: XCTestCase {
    private func area(_ r: ConditionReport, _ kind: RoutineAreaKind, previous: ConditionReport? = nil) -> RoutineAreaView {
        r.routineAreas(previous: previous).first { $0.kind == kind }!
    }

    private func row(_ r: inout ConditionReport, _ room: String, _ state: ItemState, item: Int = 0) {
        let i = r.rooms.firstIndex { $0.name == room }!
        r.rooms[i].items[item].start = state
    }

    func testRoomNamesGoToTheirArea() {
        let cases: [(String, RoutineAreaKind?)] = [
            ("Lounge room", .living), ("Entrance / hall", .living), ("Study nook", .living), ("Family room", .living),
            ("Hallway", .living), ("Office", .living),
            ("Kitchen", .kitchen), ("Dining room", .kitchen), ("Pantry", .kitchen),
            ("Bathroom", .bathroom), ("Ensuite", .bathroom), ("Toilet", .bathroom), ("WC", .bathroom), ("Laundry", .bathroom),
            ("Bedroom 3", .bedrooms), ("Main bed", .bedrooms),
            ("Garage", .exterior), ("Outside", .exterior), ("Back yard", .exterior), ("Balcony", .exterior),
            ("Deck", .exterior), ("Garden", .exterior), ("Exterior", .exterior),
            ("Swimming pool", .pool), ("General", nil), ("Security / safety", nil),
        ]
        for (name, kind) in cases {
            XCTAssertEqual(RoutineAreaKind.kind(forName: name), kind, name)
        }
    }

    func testANewPeriodicReportHasTheSixAreasAndNoPool() {
        let r = ConditionReport(kind: .periodic, address: "1 Test St")
        XCTAssertTrue(r.usesRoutineFormat)
        let areas = r.routineAreas()
        XCTAssertEqual(areas.map(\.name), RoutineAreaKind.allCases.map(\.title))
        XCTAssertTrue(area(r, .pool).notApplicable, "no pool recorded, so the pool is N/A")
        XCTAssertFalse(area(r, .kitchen).notApplicable)
        XCTAssertEqual(Set(area(r, .bathroom).rooms), ["Ensuite", "Bathroom", "Laundry"])
        XCTAssertEqual(Set(area(r, .living).rooms), ["Entrance / hall", "Lounge room"])
        XCTAssertEqual(Set(area(r, .kitchen).rooms), ["Kitchen", "Dining room"])
        // Every area but the pool still needs a note; answers default to No.
        XCTAssertEqual(r.routineMissing.count, 5)
        XCTAssertFalse(r.routineMissing.contains("Pool"))
        XCTAssertEqual(area(r, .kitchen).needsWork, .no)
        XCTAssertEqual(area(r, .kitchen).bondClaim, .no)
        XCTAssertEqual(area(r, .kitchen).changed, .no)
    }

    func testNotesComeFromTheVideoFindings() {
        var r = ConditionReport(kind: .periodic, address: "1 Test St")
        _ = r.apply([
            InspectionFinding(room: "Kitchen", item: "oven/griller", clean: false, comment: "Oven dirty"),
            InspectionFinding(room: "Bedroom 1", item: "walls", clean: true, undamaged: true, comment: "Walls clean, no marks"),
        ])
        let kitchen = area(r, .kitchen)
        XCTAssertTrue(kitchen.note.contains("Oven dirty"))
        XCTAssertTrue(kitchen.noteIsAutomatic)
        XCTAssertEqual(kitchen.needsWork, .yes)
        XCTAssertTrue(area(r, .bedrooms).note.contains("Walls clean"))
        XCTAssertEqual(area(r, .bedrooms).needsWork, .no)
        XCTAssertFalse(r.routineMissing.contains("Kitchen and dining"))
        // What the inspector types wins, and the answers they pick stay.
        r.editRoutineArea(RoutineAreaKind.kitchen.rawValue) {
            $0.note = "Oven needs a clean."
            $0.bondClaim = .yes
        }
        XCTAssertEqual(area(r, .kitchen).note, "Oven needs a clean.")
        XCTAssertEqual(area(r, .kitchen).bondClaim, .yes)
        XCTAssertTrue(r.routineRecommendations(r.routineAreas()).contains("Kitchen and dining"))
    }

    func testAnOlderPeriodicReportWithFullRowsIsGrouped() {
        // Saved before the short form: every Schedule 2 room and row.
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        r.kind = .periodic
        XCTAssertFalse(r.isShortPeriodic)
        XCTAssertTrue(r.usesRoutineFormat)
        let lounge = r.rooms.firstIndex { $0.name == "Lounge room" }!
        r.rooms[lounge].items[0].start = ItemState(clean: .yes, undamaged: .no, comment: "Hole in the wall")
        let general = r.rooms.firstIndex { $0.name == "General" }!
        let pool = r.rooms[general].items.firstIndex { $0.name == "swimming pool" }!
        r.rooms[general].items[pool].start = ItemState(clean: .yes, undamaged: .yes, comment: "Pool clean")
        let garden = r.rooms[general].items.firstIndex { $0.name == "grounds/garden" }!
        r.rooms[general].items[garden].start = ItemState(clean: .yes, undamaged: .yes)

        let living = area(r, .living)
        XCTAssertTrue(living.note.contains("Hole in the wall"))
        XCTAssertEqual(living.needsWork, .yes)
        XCTAssertFalse(area(r, .pool).notApplicable)
        XCTAssertTrue(area(r, .pool).note.contains("Pool clean"))
        XCTAssertTrue(area(r, .exterior).rooms.contains("General"))
        XCTAssertEqual(Set(area(r, .bedrooms).rooms), ["Bedroom 1", "Bedroom 2", "Bedroom 3"])
        // No meters or smoke alarms are asked for on any periodic report.
        XCTAssertTrue(r.missingChecks.isEmpty)
    }

    func testFinaliseNeedsANoteOrNAForEachArea() {
        var r = ConditionReport(kind: .periodic, address: "1 Test St")
        for kind in [RoutineAreaKind.exterior, .living, .kitchen, .bathroom] {
            r.editRoutineArea(kind.rawValue) { $0.note = "Satisfactory." }
        }
        XCTAssertEqual(r.routineMissing, ["Bedrooms"])
        r.editRoutineArea(RoutineAreaKind.bedrooms.rawValue) { $0.notApplicable = true }
        XCTAssertTrue(r.routineMissing.isEmpty)
        // An added area needs a note too.
        let id = r.addRoutineArea(named: "Granny flat")
        XCTAssertEqual(r.routineMissing, ["Granny flat"])
        r.editRoutineArea(id) { $0.note = "Tidy." }
        XCTAssertTrue(r.routineMissing.isEmpty)
        XCTAssertEqual(r.routineAreas().last?.kind, .pool, "the pool stays last")
    }

    func testNoMetersOnAPeriodicReport() {
        let r = ConditionReport(kind: .periodic, address: "1 Test St")
        XCTAssertTrue(r.missingChecks.isEmpty)
        XCTAssertFalse(ConditionReport(kind: .ingoing, address: "1 Test St").missingChecks.isEmpty)
    }

    func testChangedComesFromTheLastReport() {
        var before = ConditionReport(kind: .periodic, address: "1 Test St", now: Date(timeIntervalSinceNow: -90 * 86400))
        row(&before, "Kitchen", ItemState(clean: .no, undamaged: .yes))
        row(&before, "Lounge room", ItemState(clean: .yes, undamaged: .yes))
        var now = ConditionReport(kind: .periodic, address: "1 Test St")
        row(&now, "Kitchen", ItemState(clean: .yes, undamaged: .yes))
        row(&now, "Lounge room", ItemState(clean: .yes, undamaged: .yes))
        XCTAssertEqual(now.routinePrevious(among: [before, now])?.id, before.id)
        XCTAssertEqual(area(now, .kitchen, previous: before).changed, .yes)
        XCTAssertEqual(area(now, .living, previous: before).changed, .no)
        XCTAssertEqual(area(now, .kitchen).changed, .no, "no earlier report: No")
    }

    func testEachPhotoOnceAndAtMostSix() {
        var r = ConditionReport(kind: .periodic, address: "1 Test St")
        let k = r.rooms.firstIndex { $0.name == "Kitchen" }!
        let d = r.rooms.firstIndex { $0.name == "Dining room" }!
        let shared = ReportPhoto(fileName: "bench.jpg", time: 10, phase: .start)
        r.rooms[k].items[0].photos = [shared, ReportPhoto(fileName: "bench-again.jpg", time: 10.4, phase: .start)]
        r.rooms[d].items[0].photos = [ReportPhoto(fileName: "bench.jpg", time: 10, phase: .start)]
        r.rooms[d].loosePhotos = (0..<8).map { ReportPhoto(fileName: "d\($0).jpg", time: 30 + Double($0) * 5, phase: .start) }
        let photos = area(r, .kitchen).photos
        XCTAssertEqual(photos.count, ConditionReport.routinePhotoLimit)
        XCTAssertEqual(photos.filter { $0.fileName == "bench.jpg" }.count, 1)
        XCTAssertFalse(photos.contains { $0.fileName == "bench-again.jpg" }, "the same moment of the video is shown once")
        // A photo taken off the report stays off.
        var data = r.routineData
        data.hiddenPhotos = [shared.id]
        r.routine = data
        XCTAssertFalse(area(r, .kitchen).photos.contains { $0.id == shared.id })
    }

    func testTenancyDetailsAndEmailCarryOverForTheAddress() {
        var first = ConditionReport(kind: .periodic, address: "14 Short Street, Waterloo NSW 2017", now: Date(timeIntervalSinceNow: -100))
        var data = first.routineData
        data.tenantNames = "Sam Lee"
        data.rentAmount = "$650 per week"
        data.landlordEmail = "owner@example.com"
        first.routine = data
        var next = ConditionReport(kind: .periodic, address: "14 short st waterloo")
        next.prefillRoutine(from: [first])
        XCTAssertEqual(next.routineData.tenantNames, "Sam Lee")
        XCTAssertEqual(next.routineData.rentAmount, "$650 per week")
        XCTAssertEqual(next.routineData.landlordEmail, "owner@example.com")
        var elsewhere = ConditionReport(kind: .periodic, address: "2 Other Road")
        elsewhere.prefillRoutine(from: [first])
        XCTAssertEqual(elsewhere.routineData.landlordEmail, "")
    }

    func testTheSummaryNamesWhatNeedsAttention() {
        var r = ConditionReport(kind: .periodic, address: "1 Test St")
        row(&r, "Kitchen", ItemState(clean: .yes, undamaged: .no, comment: "Chipped benchtop"))
        XCTAssertTrue(r.routineHeadline().contains("Kitchen and dining"))
        XCTAssertEqual(r.routineAttentionLines().count, 1)
        XCTAssertTrue(r.routineAttentionLines()[0].contains("Chipped benchtop"))
        XCTAssertTrue(r.landlordHeadline(changes: [], hadPrevious: false).contains("Kitchen"))
    }
}
