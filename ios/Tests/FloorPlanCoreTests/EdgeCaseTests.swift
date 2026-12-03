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

    // MARK: Curved walls

    func testACurvedWallBecomesShortWallsThatStillMeetItsNeighbours() {
        let a = Point2(0, 0), b = Point2(4, 0)
        let pts = ScanCurve.points(from: a, to: b, radius: 2.5, side: 1)
        XCTAssertGreaterThanOrEqual(pts.count, 3)
        XCTAssertEqual(pts.first, a)
        XCTAssertEqual(pts.last, b)
        // Every point is on the circle, and the middle bulges to the chosen side by the sagitta.
        let sagitta = 2.5 - (2.5 * 2.5 - 2 * 2).squareRoot()
        let mid = pts[pts.count / 2]
        XCTAssertEqual(abs(mid.y), sagitta, accuracy: 0.02)
        let other = ScanCurve.points(from: a, to: b, radius: 2.5, side: -1)
        XCTAssertEqual(other[other.count / 2].y, -mid.y, accuracy: 1e-9)
        // No piece is longer than asked for.
        for k in 0..<(pts.count - 1) { XCTAssertLessThanOrEqual(pts[k].distance(to: pts[k + 1]), 0.36) }
        // A radius too small for the chord is a half circle, not a crash.
        XCTAssertGreaterThanOrEqual(ScanCurve.points(from: a, to: b, radius: 0.5, side: 1).count, 3)
        // Nonsense in, straight wall out.
        XCTAssertEqual(ScanCurve.points(from: a, to: b, radius: .nan, side: 1), [a, b])
    }

    // MARK: A room that may not be there

    /// Three rooms in a row. The left two have doors; the right one has none.
    private func threeRooms() -> Floor {
        var f = Floor(name: "Ground")
        let xs: [Double] = [0, 4, 8, 12]
        for x in xs { _ = f.addWall(from: Point2(x, 0), to: Point2(x, 3), snap: 0.01) }
        for k in 0..<3 {
            _ = f.addWall(from: Point2(xs[k], 0), to: Point2(xs[k + 1], 0), snap: 0.01)
            _ = f.addWall(from: Point2(xs[k], 3), to: Point2(xs[k + 1], 3), snap: 0.01)
            _ = f.addRoom(at: Point2(xs[k] + 2, 1.5), kind: k == 2 ? .bedroom : .living)
        }
        _ = f.addOpening(.door, near: Point2(2, 0))
        _ = f.addOpening(.door, near: Point2(4, 1.5))
        return f
    }

    func testARoomWithNoWayInIsOfferedForRemovalNotRemoved() {
        var f = threeRooms()
        XCTAssertEqual(f.rooms.count, 3)
        XCTAssertEqual(f.flagDoorlessRooms(), 1)
        XCTAssertEqual(f.rooms.count, 3)                       // nothing removed yet
        XCTAssertEqual(f.flagDoorlessRooms(), 0)               // not offered twice
        guard let check = f.checks?.first(where: { $0.kind == "phantom" }) else { return XCTFail("no row") }
        f.removeCheck(check.id)
        XCTAssertEqual(f.rooms.count, 2)
        XCTAssertTrue(f.integrityProblems().isEmpty)
        // The wall it shared with its neighbour is still there: the neighbour is still a closed room.
        XCTAssertTrue(f.rooms.allSatisfy { f.area(of: $0) > 11.9 })
    }

    func testAHomeWhereNoDoorsWereFoundFlagsNothing() {
        var f = threeRooms()
        f.openings.removeAll()
        XCTAssertEqual(f.flagDoorlessRooms(), 0)
    }

    // MARK: Garage doors

    func testAWideDoorOnAGarageIsAGarageDoor() {
        var f = Floor(name: "Ground")
        _ = box(&f, 6, 6, kind: .garage)
        guard let wide = f.addOpening(.slidingDoor, near: Point2(3, 0)), let i = f.openings.firstIndex(where: { $0.id == wide }) else { return XCTFail("no door") }
        f.openings[i].width = 4.8
        XCTAssertTrue(f.isGarageDoor(f.openings[i]))
        f.openings[i].width = 0.82
        XCTAssertFalse(f.isGarageDoor(f.openings[i]))
        f.openings[i].width = 4.8
        f.rooms[0].kind = .living
        XCTAssertFalse(f.isGarageDoor(f.openings[i]))
    }

    // MARK: Before and during a scan

    func testAScanIsNotStartedOnAFullPhone() {
        XCTAssertTrue(CaptureGuard.storage(freeBytes: 800_000_000).blocks)
        XCTAssertFalse(CaptureGuard.storage(freeBytes: 2_500_000_000).blocks)
        XCTAssertNotNil(CaptureGuard.storage(freeBytes: 2_500_000_000).message)      // told how long they have
        XCTAssertEqual(CaptureGuard.storage(freeBytes: 20_000_000_000), .ok)
        XCTAssertEqual(CaptureGuard.storage(freeBytes: nil), .ok)                     // unknown never blocks
        XCTAssertEqual(CaptureGuard.minutes(forFreeBytes: 2_550_000_000), 15)
    }

    func testStorageRunningOutMidScanWarnsThenStopsSafely() {
        XCTAssertEqual(CaptureGuard.storageWhileScanning(freeBytes: 3_000_000_000), .ok)
        XCTAssertFalse(CaptureGuard.storageWhileScanning(freeBytes: 400_000_000).blocks)
        XCTAssertNotNil(CaptureGuard.storageWhileScanning(freeBytes: 400_000_000).message)
        XCTAssertTrue(CaptureGuard.storageWhileScanning(freeBytes: 100_000_000).blocks)
    }

    func testBatteryWarningsNeverBlockAndStopWhenPluggedIn() {
        XCTAssertEqual(CaptureGuard.battery(level: 0.8, charging: false), .ok)
        XCTAssertNotNil(CaptureGuard.battery(level: 0.15, charging: false).message)
        XCTAssertFalse(CaptureGuard.battery(level: 0.05, charging: false).blocks)
        XCTAssertEqual(CaptureGuard.battery(level: 0.05, charging: true), .ok)
        XCTAssertEqual(CaptureGuard.battery(level: -1, charging: false), .ok)         // simulator: unknown
    }

    func testAScanWithHardlyAnyWallsIsNotMadeIntoAHome() {
        XCTAssertFalse(CaptureGuard.enoughToPlan(walls: 0))
        XCTAssertFalse(CaptureGuard.enoughToPlan(walls: 1))
        XCTAssertTrue(CaptureGuard.enoughToPlan(walls: 4))
    }

    // MARK: Many levels flow onto more pages

    func testASmallHomeStaysOnOnePage() {
        let sizes: [(w: Double, h: Double)] = [(12, 9), (12, 9)]
        XCTAssertEqual(SheetPaging.pages(sizes: sizes, buildings: [nil, nil], rectW: 1000, rectH: 500), [[0, 1]])
    }

    func testManyLargeLevelsGoOnMorePagesAndNoLevelIsLost() {
        let sizes: [(w: Double, h: Double)] = [(30, 22), (30, 22), (28, 20), (10, 8)]
        let pages = SheetPaging.pages(sizes: sizes, buildings: [nil, nil, nil, "Granny Flat"], rectW: 1000, rectH: 500)
        XCTAssertGreaterThan(pages.count, 1)
        XCTAssertEqual(pages.flatMap { $0 }, [0, 1, 2, 3])                 // every level, once, in order
        XCTAssertTrue(pages.allSatisfy { !$0.isEmpty })
        // The granny flat never shares a page with the main house once the home is split.
        XCTAssertEqual(pages.last, [3])
        // Each page is drawn larger than the whole home would have been on one.
        let whole = SheetPaging.scale(sizes: sizes, rectW: 1000, rectH: 500)
        for page in pages {
            XCTAssertGreaterThan(SheetPaging.scale(sizes: page.map { sizes[$0] }, rectW: 1000, rectH: 500), whole)
        }
    }

    func testAVeryLargeSingleLevelIsStillOnePage() {
        XCTAssertEqual(SheetPaging.pages(sizes: [(60, 40)], buildings: [nil], rectW: 1000, rectH: 500), [[0]])
    }
}

final class SheetColumnsTests: XCTestCase {
    /// Three levels of a narrow terrace: two short ones stack in one column beside the tall one.
    func testShortLevelsStackBesideATallOne() {
        let sizes = [SheetColumns.Size(w: 6, h: 9), SheetColumns.Size(w: 6, h: 8), SheetColumns.Size(w: 7, h: 22)]
        let fit = SheetColumns.fit(sizes: sizes, width: 700, height: 900, gap: 44, caption: 38)
        XCTAssertEqual(fit.columns, [[0, 1], [2]])
        // Nothing runs off the block.
        XCTAssertLessThanOrEqual(22 * fit.scale + 38, 900.001)
        XCTAssertLessThanOrEqual((6 + 7) * fit.scale + 44, 700.001)
    }

    func testOneLevelFillsTheBlock() {
        let fit = SheetColumns.fit(sizes: [SheetColumns.Size(w: 10, h: 5)], width: 500, height: 400, gap: 44, caption: 38)
        XCTAssertEqual(fit.columns, [[0]])
        XCTAssertEqual(fit.scale, 50, accuracy: 0.01)
    }
}
