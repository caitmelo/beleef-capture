import XCTest
@testable import FloorPlanCore

/// What the app cleans up after every scan, and the typed commands that do the same by hand.
final class ScanTidyTests: XCTestCase {
    private func box(_ f: inout Floor, _ w: Double, _ h: Double, kind: RoomKind = .other) -> UUID? {
        let p = [Point2(0, 0), Point2(w, 0), Point2(w, h), Point2(0, h)]
        for i in p.indices { _ = f.addWall(from: p[i], to: p[(i + 1) % 4], snap: 0.01) }
        return f.addRoom(at: Point2(w / 2, h / 2), kind: kind)
    }

    // MARK: Commands

    func testStraightenCommandsParse() {
        XCTAssertEqual(CommandParser.parse("straighten all fixtures"), .straightenFixtures(room: ""))
        XCTAssertEqual(CommandParser.parse("straighten all amenities"), .straightenFixtures(room: ""))
        XCTAssertEqual(CommandParser.parse("straighten all the kitchenette amenities"), .straightenFixtures(room: "kitchenette"))
        XCTAssertEqual(CommandParser.parse("straighten all the kitchenette"), .straightenFixtures(room: "kitchenette"))
        XCTAssertEqual(CommandParser.parse("straighten walls"), .straightenWalls)
    }

    func testAddDoorCommandsParse() {
        XCTAssertEqual(CommandParser.parse("add front door"), .addOpening(kind: .door, front: true))
        XCTAssertEqual(CommandParser.parse("add door"), .addOpening(kind: .door, front: false))
        XCTAssertEqual(CommandParser.parse("add"), .addMenu)
    }

    // MARK: Fixtures

    func testACrookedToiletTurnsSquareAndSitsFlushToItsWall() {
        var f = Floor(name: "Ground")
        _ = box(&f, 4, 3)
        var icon = PlacedIcon(symbol: "toilet.fill", position: Point2(2, 0.5), width: 0.4, depth: 0.7)
        icon.rotation = 0.1
        f.icons.append(icon)
        XCTAssertEqual(f.straightenFixtures(), 1)
        XCTAssertEqual(f.icons[0].rotation, 0, accuracy: 1e-6)
        let thickness = f.walls.first?.thickness ?? 0
        XCTAssertEqual(f.icons[0].position.y, thickness / 2 + 0.35, accuracy: 1e-6)
        // A second run changes nothing.
        XCTAssertEqual(f.straightenFixtures(), 0)
    }

    func testAFixtureInTheMiddleOfARoomIsLeftAlone() {
        var f = Floor(name: "Ground")
        _ = box(&f, 8, 8)
        var icon = PlacedIcon(symbol: "toilet.fill", position: Point2(4, 4), width: 0.4, depth: 0.7)
        icon.rotation = 0.1
        f.icons.append(icon)
        XCTAssertEqual(f.straightenFixtures(), 0)
    }

    // MARK: Wet rooms and open plan

    func testAnAmenitiesRoomIsWetAndNeverSplit() {
        var f = Floor(name: "Ground")
        let id = box(&f, 6, 5, kind: .other)
        if let i = f.rooms.firstIndex(where: { $0.id == id }) { f.rooms[i].name = "Amenities" }
        guard let room = f.rooms.first(where: { $0.id == id }) else { return XCTFail("no room") }
        XCTAssertTrue(f.isWetOrAmenity(room))
        f.icons.append(PlacedIcon(symbol: "sofa.fill", position: Point2(1, 1), width: 2, depth: 1))
        f.icons.append(PlacedIcon(symbol: "table.furniture.fill", position: Point2(3, 1), width: 1.6, depth: 0.9))
        f.icons.append(PlacedIcon(symbol: "stove.fill", position: Point2(5, 1), width: 0.6, depth: 0.6))
        XCTAssertTrue(f.splitOpenPlan().isEmpty)
    }

    func testOpenPlanNoteDoesNotRepeatNames() {
        let note = OpenPlanText.note(["Living, Dining", "Living, Dining and Kitchen"])
        XCTAssertEqual(note?.components(separatedBy: "Living").count, 2)
    }

    // MARK: Leftovers

    func testAFloatingBitOfWallIsCleared() {
        var f = Floor(name: "Ground")
        _ = box(&f, 6, 5, kind: .living)
        _ = f.addWall(from: Point2(10, 10), to: Point2(10.8, 10), snap: 0.01)
        let before = f.walls.count
        XCTAssertGreaterThan(f.cleanLeftovers(), 0)
        XCTAssertEqual(f.walls.count, before - 1)
    }

    func testTwoEndsThatNearlyMeetAreJoined() {
        var f = Floor(name: "Ground")
        _ = f.addWall(from: Point2(0, 0), to: Point2(4, 0), snap: 0.01)
        _ = f.addWall(from: Point2(4.25, 0.1), to: Point2(4.25, 3), snap: 0.01)
        XCTAssertGreaterThan(f.autoJoinNearEnds(), 0)
    }

    func testRemovingALeftoverRoomTakesItsWallsToo() {
        var f = Floor(name: "Ground")
        let id = box(&f, 2, 1, kind: .hallway)
        XCTAssertNotNil(id)
        f.removeLeftoverRoom(id!)
        XCTAssertTrue(f.rooms.isEmpty)
        XCTAssertTrue(f.walls.isEmpty)
    }

    func testDoorsNeverStackOnOneWall() {
        var f = Floor(name: "Ground")
        _ = box(&f, 6, 5)
        XCTAssertNotNil(f.addOpening(.door, near: Point2(3, 0)))
        XCTAssertNil(f.addOpening(.door, near: Point2(3.1, 0)))
    }
}
