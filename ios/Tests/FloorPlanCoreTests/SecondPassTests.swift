import XCTest
@testable import FloorPlanCore

final class SecondPassTests: XCTestCase {
    func testGarageSizesAndCarCounts() {
        XCTAssertNil(Floor.garageParking(width: 2.0, height: 4.0))
        XCTAssertEqual(Floor.garageParking(width: 3.2, height: 5.8)?.count, 1)
        XCTAssertEqual(Floor.garageParking(width: 3.2, height: 5.8)?.alongX, false)
        XCTAssertEqual(Floor.garageParking(width: 6.2, height: 5.6)?.count, 2)
        XCTAssertEqual(Floor.garageParking(width: 6.2, height: 5.6)?.alongX, true)
    }

    func testNewKitchenAndBathSymbolsAreFixtures() {
        for symbol in ["bench.island", "sink.kitchen", "vanity.double"] {
            XCTAssertFalse(FixtureSymbols.isFurniture(symbol))
            XCTAssertNotNil(FixtureSymbols.item(symbol))
        }
    }
}

final class LabelTurnTests: XCTestCase {
    func testOnlyALongNarrowRoomTurnsItsName() {
        // A galley 60 wide and 200 tall on the page, text 80 x 20: turned.
        XCTAssertTrue(LabelTurn.turnsOnItsSide(roomWidth: 60, roomHeight: 200, textWidth: 80, textHeight: 20, margin: 4))
        // The same text fits across a wider room: left level.
        XCTAssertFalse(LabelTurn.turnsOnItsSide(roomWidth: 120, roomHeight: 300, textWidth: 80, textHeight: 20, margin: 4))
        // A squarish small room is never turned; the text shrinks instead.
        XCTAssertFalse(LabelTurn.turnsOnItsSide(roomWidth: 60, roomHeight: 70, textWidth: 80, textHeight: 20, margin: 4))
    }
}

final class BuildingTotalsTests: XCTestCase {
    private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, name: String, building: String?) -> Floor {
        var f = Floor(name: name)
        let pts = [Point2(x, y), Point2(x + w, y), Point2(x + w, y + h), Point2(x, y + h)]
        for i in pts.indices { _ = f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.01) }
        _ = f.addRoom(at: Point2(x + w / 2, y + h / 2), kind: .living)
        f.building = building
        return f
    }

    func testEachBuildingHasItsOwnInternalSize() {
        var p = Project(addressLine1: "1 Test St")
        p.floors = [box(0, 0, 10, 8, name: "Ground Floor", building: nil),
                    box(20, 0, 5, 4, name: "Granny Flat", building: "Granny Flat")]
        XCTAssertEqual(p.internalArea(ofBuilding: nil), 80, accuracy: 0.5)
        XCTAssertEqual(p.internalArea(ofBuilding: "Granny Flat"), 20, accuracy: 0.5)
        XCTAssertTrue(p.sheetCaption(for: p.floors[0]).hasPrefix("Main House · Ground Floor"))
        XCTAssertTrue(p.sheetCaption(for: p.floors[1]).hasPrefix("Granny Flat ·"))
        // One building: plain level names.
        p.floors = [p.floors[0]]
        XCTAssertEqual(p.sheetCaption(for: p.floors[0]), "Ground Floor")
    }
}

final class HandAddedRoomTests: XCTestCase {
    func testTypingASectionsSizeMovesNothingElse() {
        var f = Floor(name: "Ground")
        let pts = [Point2(0, 0), Point2(6, 0), Point2(6, 4), Point2(0, 4)]
        for i in pts.indices { _ = f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.01) }
        _ = f.addRoom(at: Point2(3, 2), kind: .living)
        let houseBefore = f.polygon(of: f.rooms[0])
        guard let sid = f.addSection(from: Point2(1, 6), to: Point2(4, 8), name: "Store") else { return XCTFail("no section") }
        XCTAssertTrue(f.setRoomSize(sid, length: 5, width: 2.5))
        let section = f.rooms.first { $0.id == sid }!
        let xs = f.polygon(of: section).map(\.x), ys = f.polygon(of: section).map(\.y)
        XCTAssertEqual(xs.max()! - xs.min()!, 5, accuracy: 1e-6)
        XCTAssertEqual(ys.max()! - ys.min()!, 2.5, accuracy: 1e-6)
        XCTAssertEqual(f.polygon(of: f.rooms[0]), houseBefore)
    }

    func testCountInInternalSizeIsTheUsersCall() {
        var f = Floor(name: "Ground")
        guard let sid = f.addSection(from: Point2(0, 0), to: Point2(4, 3), name: "Store") else { return XCTFail("no section") }
        let i = f.rooms.firstIndex { $0.id == sid }!
        let ruleSays = f.countsTowardInternal(f.rooms[i])
        f.rooms[i].countInInternal = !ruleSays
        XCTAssertEqual(f.countsTowardInternal(f.rooms[i]), !ruleSays)
        f.rooms[i].countInInternal = true
        XCTAssertEqual(f.internalArea, 12, accuracy: 0.01)
    }
}

final class SeparateAreaTests: XCTestCase {
    func testAStorageCageIsItsOwnBlockOutsideTheInternalSize() {
        var p = Project(addressLine1: "5/1 Test St")
        var unit = Floor(name: "Ground Floor")
        let pts = [Point2(0, 0), Point2(8, 0), Point2(8, 6), Point2(0, 6)]
        for i in pts.indices { _ = unit.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.01) }
        _ = unit.addRoom(at: Point2(4, 3), kind: .living)
        p.floors = [unit]
        let before = p.internalArea
        let first = p.addSeparateArea(named: "Storage", width: 2, depth: 1.5)
        let second = p.addSeparateArea(named: "Storage", width: 2, depth: 1.5)
        XCTAssertEqual(p.floors[first].building, "Storage")
        XCTAssertEqual(p.floors[second].building, "Storage 2")
        XCTAssertEqual(p.internalArea, before, accuracy: 1e-6)
        XCTAssertEqual(p.floors[first].rooms.first?.showSize, true)
    }
}

final class ScanBudgetTests: XCTestCase {
    func testALongScanKeepsFewerAndFewer() {
        XCTAssertEqual(ScanBudget.kept(offered: 500, budget: 900), 500)
        XCTAssertEqual(ScanBudget.kept(offered: 1800, budget: 900), 900 + 450)
        // Four times the budget offered: well under double the budget kept.
        XCTAssertLessThan(ScanBudget.kept(offered: 3600, budget: 900), 1900)
        XCTAssertTrue(ScanBudget.keeps(offered: 0, budget: 0))
    }
}

final class UnscannedRoomTests: XCTestCase {
    func testAnOpenWallEndOffersARoomByHand() {
        var f = Floor(name: "Ground")
        let pts = [Point2(0, 0), Point2(6, 0), Point2(6, 4), Point2(0, 4)]
        for i in pts.indices { _ = f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.01) }
        _ = f.addRoom(at: Point2(3, 2), kind: .living)
        // A wall that runs off towards a room nobody could get into.
        _ = f.addWall(from: Point2(6, 4), to: Point2(9, 4), snap: 0.01)
        let before = f.rooms.count
        XCTAssertEqual(f.flagUnscannedSpaces(), 1)
        XCTAssertEqual(f.flagUnscannedSpaces(), 0, "asked once only")
        guard let check = f.checks?.first(where: { $0.kind == "unscanned" }) else { return XCTFail("no question") }
        f.keepCheck(check.id)
        XCTAssertEqual(f.rooms.count, before + 1)
        XCTAssertTrue(f.rooms.last?.isSection == true)
        XCTAssertTrue(f.countsTowardInternal(f.rooms[f.rooms.count - 1]))
        XCTAssertNil(f.checks?.first(where: { $0.kind == "unscanned" }))
    }
}
