import XCTest
@testable import FloorPlanCore

final class CommercialTests: XCTestCase {
    /// A 10 x 6 m floor split into a 6 x 6 room and a 4 x 6 room.
    private func twoRooms() -> Floor {
        var f = Floor(name: "Ground")
        let outer = [Point2(0, 0), Point2(10, 0), Point2(10, 6), Point2(0, 6)]
        for i in outer.indices { _ = f.addWall(from: outer[i], to: outer[(i + 1) % outer.count], snap: 0.01) }
        _ = f.addWall(from: Point2(6, 0), to: Point2(6, 6), snap: 0.01)
        _ = f.addRoom(at: Point2(3, 3))
        _ = f.addRoom(at: Point2(8, 3))
        return f
    }

    func testNamingFromWhatIsInTheRoom() {
        var c = RoomContents()
        c.tables = 1; c.chairs = 10; c.largestTable = 3.2
        XCTAssertEqual(CommercialNaming.kind(area: 28, contents: c), .boardroom)
        XCTAssertEqual(CommercialNaming.kind(area: 14, contents: c), .meetingRoom)

        var open = RoomContents()
        open.tables = 8; open.chairs = 8; open.largestTable = 1.4
        XCTAssertEqual(CommercialNaming.kind(area: 120, contents: open), .openPlan)

        var office = RoomContents()
        office.tables = 1; office.chairs = 1; office.largestTable = 1.4
        XCTAssertEqual(CommercialNaming.kind(area: 11, contents: office), .office)

        var tea = RoomContents()
        tea.sinks = 1; tea.fridges = 1
        XCTAssertEqual(CommercialNaming.kind(area: 9, contents: tea), .kitchenette)

        var wc = RoomContents()
        wc.toilets = 3; wc.sinks = 2
        XCTAssertEqual(CommercialNaming.kind(area: 16, contents: wc), .amenities)

        var stairs = RoomContents()
        stairs.stairs = 1
        XCTAssertEqual(CommercialNaming.kind(area: 12, contents: stairs), .fireStairs)
    }

    func testCommercialRoomsAreNamedAndNumbered() {
        var f = twoRooms()
        f.nameCommercialRooms()
        // Two empty rooms: the 36 m² one and the 24 m² one both read as offices, biggest first.
        XCTAssertEqual(Set(f.rooms.map(\.name)), ["Office 1", "Office 2"])
        let big = f.rooms.max { f.area(of: $0) < f.area(of: $1) }!
        XCTAssertEqual(big.name, "Office 1")
        // Never a bedroom, bathroom or living room.
        XCTAssertFalse(f.rooms.contains { room in ["Bed", "Bath", "Living"].contains { room.name.hasPrefix($0) } })

        let i = f.rooms.firstIndex { $0.id == big.id }!
        f.setCommercial(.boardroom, at: i)
        f.renumberRooms()
        XCTAssertEqual(f.rooms[i].name, "Boardroom")
        XCTAssertEqual(f.rooms.first { $0.id != big.id }?.name, "Office")
    }

    func testNetAndGrossLettableArea() {
        var f = twoRooms()
        f.nameCommercialRooms()
        XCTAssertEqual(f.grossLettableArea, 60, accuracy: 1e-6)
        XCTAssertEqual(f.netLettableArea, 60, accuracy: 1e-6)

        // The smaller room becomes a lift lobby: common area, out of the NLA by default.
        let small = f.rooms.indices.min { f.area(of: f.rooms[$0]) < f.area(of: f.rooms[$1]) }!
        f.setCommercial(.lobby, at: small)
        XCTAssertEqual(f.netLettableArea, 36, accuracy: 1e-6)
        XCTAssertEqual(f.grossLettableArea, 60, accuracy: 1e-6)

        // The user can put it back in.
        f.rooms[small].nlaExcluded = false
        XCTAssertEqual(f.netLettableArea, 60, accuracy: 1e-6)

        var p = Project(floors: [f])
        p.setProperty(.commercial)
        XCTAssertEqual(p.internalSizeText, "NLA : 60 m² (approx.)")
        p.basis = .gla
        XCTAssertEqual(p.internalSizeText, "GLA : 60 m² (approx.)")
        XCTAssertEqual(p.areaRows.last?.name, "GLA")
        XCTAssertTrue(p.disclaimer.contains("surveyor"))
        p.setProperty(.residential)
        XCTAssertTrue(p.internalSizeText.hasPrefix("Internal Size"))
        XCTAssertEqual(p.disclaimer, Project.defaultDisclaimer)
    }

    func testCommercialReportTemplate() {
        var r = ConditionReport.commercialReport(kind: .outgoing, address: "Level 3, 1 Example St")
        XCTAssertEqual(r.displayTitle, "Make-good report")
        XCTAssertTrue(r.questions.isEmpty)
        XCTAssertTrue(r.rooms.contains { $0.name == "Meeting rooms" })
        r.ensureCommercialRoom(named: "Boardroom", kind: .boardroom)
        XCTAssertFalse(r.rooms.contains { $0.name == "Meeting rooms" })
        r.ensureCommercialRoom(named: "Meeting Room 2", kind: .meetingRoom)
        XCTAssertTrue(r.rooms.contains { $0.name == "Meeting Room 2" })
        XCTAssertEqual(ConditionReport(kind: .ingoing, address: "").displayTitle, "Ingoing condition report")
    }
}
