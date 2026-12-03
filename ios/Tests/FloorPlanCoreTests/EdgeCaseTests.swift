import XCTest
@testable import FloorPlanCore

final class EdgeCaseTests: XCTestCase {
    /// A w × h room with its bottom-left corner at `origin`.
    private func box(_ f: inout Floor, origin: Point2 = .zero, _ w: Double, _ h: Double, kind: RoomKind) -> UUID? {
        let p = [origin, Point2(origin.x + w, origin.y), Point2(origin.x + w, origin.y + h), Point2(origin.x, origin.y + h)]
        for i in p.indices { _ = f.addWall(from: p[i], to: p[(i + 1) % 4], snap: 0.01) }
        return f.addRoom(at: Point2(origin.x + w / 2, origin.y + h / 2), kind: kind)
    }

    // MARK: A plan that is never left broken

    func testASoundFloorHasNothingToRepair() {
        var f = Floor(name: "Ground")
        _ = box(&f, 4, 3, kind: .living)
        XCTAssertTrue(f.integrityProblems().isEmpty)
        let before = f
        XCTAssertEqual(f.repairIntegrity(), 0)
        XCTAssertEqual(f, before)
    }

    func testRepairDropsWallsAndRoomsThatLostTheirCorners() {
        var f = Floor(name: "Ground")
        _ = box(&f, 4, 3, kind: .living)
        // A wall pointing at a corner that isn't there, a wall with no length, and a corner with no position.
        f.walls.append(Wall(start: UUID(), end: f.vertices[0].id))
        f.walls.append(Wall(start: f.vertices[0].id, end: f.vertices[0].id))
        f.vertices[1].position = Point2(.nan, 0)
        XCTAssertFalse(f.integrityProblems().isEmpty)
        XCTAssertGreaterThan(f.repairIntegrity(), 0)
        XCTAssertTrue(f.integrityProblems().isEmpty)
        // The room keeps its three sound corners: still a shape, never a crash.
        XCTAssertTrue(f.rooms.allSatisfy { $0.vertexIDs.count >= 3 })
        XCTAssertTrue(f.vertices.allSatisfy { $0.position.x.isFinite && $0.position.y.isFinite })
    }

    func testADoorWiderThanItsWallIsFittedToIt() {
        let fitted = Floor.fitOpening(offset: 0.2, width: 3.0, wallLength: 1.0)
        XCTAssertLessThan(fitted.width, 1.0)
        XCTAssertEqual(fitted.offset, 0.5, accuracy: 0.02)
        // An ordinary door half off the end of its wall slides back on.
        let slid = Floor.fitOpening(offset: 3.9, width: 0.82, wallLength: 4.0)
        XCTAssertLessThanOrEqual(slid.offset + slid.width / 2, 4.0)
        // A door that already fits is left exactly where it is.
        let same = Floor.fitOpening(offset: 2.0, width: 0.82, wallLength: 4.0)
        XCTAssertEqual(same.offset, 2.0)
        XCTAssertEqual(same.width, 0.82)
    }

    // MARK: Areas, the way listings count them

    func testGarageBalconyAndVoidStayOutOfTheInternalSize() {
        var f = Floor(name: "Ground")
        _ = box(&f, 5, 4, kind: .living)                                    // 20
        _ = box(&f, origin: Point2(10, 0), 6, 6, kind: .garage)             // 36, not internal
        _ = box(&f, origin: Point2(20, 0), 3, 2, kind: .balcony)            // 6, not internal
        if let v = box(&f, origin: Point2(30, 0), 2, 2, kind: .other), let i = f.rooms.firstIndex(where: { $0.id == v }) {
            f.rooms[i].voidSpace = true                                     // 4, a void
        }
        let p = Project(floors: [f])
        XCTAssertEqual(p.internalArea, 20, accuracy: 1e-6)
        XCTAssertEqual(p.garageArea, 36, accuracy: 1e-6)
        XCTAssertEqual(p.externalArea, 6, accuracy: 1e-6)
        XCTAssertEqual(p.totalArea, 62, accuracy: 1e-6)
    }

    func testStairsAreCountedOnceOnTheLowerLevel() {
        var ground = Floor(name: "Ground", level: 0)
        _ = box(&ground, 5, 4, kind: .living)                               // 20
        _ = box(&ground, origin: Point2(10, 0), 1, 3, kind: .stairs)        // 3
        var first = Floor(name: "First", level: 1)
        _ = box(&first, 4, 4, kind: .bedroom)                               // 16
        _ = box(&first, origin: Point2(10, 0), 1, 3, kind: .stairs)         // 3, the same stairwell
        let p = Project(floors: [ground, first])
        XCTAssertEqual(p.summedInternalArea, 42, accuracy: 1e-6)
        XCTAssertEqual(p.repeatedStairArea, 3, accuracy: 1e-6)
        XCTAssertEqual(p.internalArea, 39, accuracy: 1e-6)
    }

    // MARK: Room numbers across the whole home

    func testBedroomsAreNumberedAcrossLevelsBiggestFirst() {
        var ground = Floor(name: "Ground", level: 0)
        _ = box(&ground, 3, 3, kind: .bedroom)                              // 9
        ground.renumberRooms()
        var first = Floor(name: "First", level: 1)
        _ = box(&first, 5, 4, kind: .bedroom)                               // 20
        _ = box(&first, origin: Point2(10, 0), 3, 4, kind: .bedroom)        // 12
        first.renumberRooms()
        var p = Project(floors: [ground, first])
        p.renumberRoomsAcrossLevels()
        let names = p.floors.flatMap { f in f.rooms.map { ($0.name, f.area(of: $0)) } }.sorted { $0.1 > $1.1 }.map(\.0)
        XCTAssertEqual(names, ["Bed 1", "Bed 2", "Bed 3"])
    }

    func testANameTheUserTypedIsNeverRenumbered() {
        var ground = Floor(name: "Ground", level: 0)
        if let id = box(&ground, 3, 3, kind: .bedroom), let i = ground.rooms.firstIndex(where: { $0.id == id }) {
            ground.rooms[i].name = "Guest Suite"
        }
        var first = Floor(name: "First", level: 1)
        _ = box(&first, 5, 4, kind: .bedroom)
        first.renumberRooms()
        var p = Project(floors: [ground, first])
        p.renumberRoomsAcrossLevels()
        XCTAssertEqual(p.floors[0].rooms[0].name, "Guest Suite")
    }

    // MARK: A label always matches the drawn room

    func testSizeAndAreaFollowTheRoomThroughEdits() {
        var f = Floor(name: "Ground")
        guard let id = box(&f, 5, 4, kind: .living) else { return XCTFail("no room") }
        func check(_ f: Floor, _ note: String) {
            guard let room = f.rooms.first(where: { $0.id == id }) else { return XCTFail("room lost: \(note)") }
            let poly = f.polygon(of: room)
            let xs = poly.map(\.x), ys = poly.map(\.y)
            let w = (xs.max() ?? 0) - (xs.min() ?? 0), h = (ys.max() ?? 0) - (ys.min() ?? 0)
            guard let s = f.size(of: room) else { return XCTFail("no size: \(note)") }
            XCTAssertEqual(s.length, max(w, h), accuracy: 0.051, note)
            XCTAssertEqual(s.width, min(w, h), accuracy: 0.051, note)
            XCTAssertEqual(f.internalArea, w * h, accuracy: 0.01, note)
            XCTAssertTrue(f.integrityProblems().isEmpty, note)
        }
        check(f, "as drawn")
        XCTAssertTrue(f.setRoomExtent(id, horizontal: true, to: 6.2))
        check(f, "made wider")
        XCTAssertTrue(f.setRoomExtent(id, horizontal: false, to: 3.1))
        check(f, "made shallower")
        XCTAssertTrue(f.setRoomSize(id, length: 7, width: 3.5))
        check(f, "typed size")
    }

    // MARK: One place for rounding and units

    func testNumbersAreRoundedTheSameWayEverywhere() {
        XCTAssertEqual(PlanNumbers.metres(3.449), "3.4")
        XCTAssertEqual(PlanNumbers.metres(3.95), "4")          // never "4.0"
        XCTAssertEqual(PlanNumbers.metres(4.04), "4")
        XCTAssertEqual(PlanNumbers.area(111.5, units: .metric), "112 m²")
        XCTAssertEqual(PlanNumbers.area(112, units: .imperial), "1,206 ft²")
        XCTAssertEqual(PlanNumbers.feetInches(3.048), "10'0\"")
        XCTAssertEqual(PlanNumbers.feetInches(3.81), "12'6\"")
        XCTAssertEqual(PlanNumbers.imperialSize(3.81, 3.048), "12'6\" x 10'0\"")
    }

    func testFileNamesAreSafeAndNeverEmpty() {
        XCTAssertEqual(PlanNumbers.fileName(from: "12/14 Smith St: Unit #3 - Floor plan"), "12 14 Smith St Unit 3 - Floor plan")
        XCTAssertEqual(PlanNumbers.fileName(from: "  ../..  "), "Floor plan")
        XCTAssertEqual(PlanNumbers.fileName(from: ""), "Floor plan")
        XCTAssertLessThanOrEqual(PlanNumbers.fileName(from: String(repeating: "Long Street Name ", count: 20)).count, 80)
        XCTAssertFalse(PlanNumbers.fileName(from: "a\nb\tc").contains("\n"))
    }

    func testTheScaleBarPicksASensibleLength() {
        XCTAssertEqual(PlanNumbers.scaleBarMetres(pointsPerMetre: 50), 2)     // 100 pt
        XCTAssertEqual(PlanNumbers.scaleBarMetres(pointsPerMetre: 20), 5)     // 100 pt
        XCTAssertEqual(PlanNumbers.scaleBarMetres(pointsPerMetre: 6), 20)     // a very large home
        XCTAssertEqual(PlanNumbers.scaleBarMetres(pointsPerMetre: 150), 1)    // a studio
        XCTAssertEqual(PlanNumbers.scaleBarMetres(pointsPerMetre: 250), 0.5)  // a single tiny room
    }
}
