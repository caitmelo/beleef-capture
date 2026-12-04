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

    // MARK: Stairs, powder rooms, video levels

    func testCrookedStairsTurnSquareToTheWall() {
        var f = Floor(name: "Ground")
        _ = box(&f, 6, 4)
        var stairs = PlacedIcon(symbol: "stairs", position: Point2(3, 2), width: 1, depth: 3)
        stairs.rotation = 0.08
        f.icons.append(stairs)
        XCTAssertEqual(f.straightenFixtures(), 1)
        XCTAssertEqual(f.icons[0].rotation, 0, accuracy: 1e-6)
    }

    func testAToiletAndBasinAtOneEndOfABigRoomBecomeAPowderRoom() {
        var f = Floor(name: "Ground")
        let id = box(&f, 8, 5, kind: .other)
        XCTAssertNotNil(id)
        f.icons.append(PlacedIcon(symbol: "toilet.fill", position: Point2(0.5, 1), width: 0.4, depth: 0.7))
        f.icons.append(PlacedIcon(symbol: "sink.fill", position: Point2(0.5, 2), width: 0.5, depth: 0.4))
        XCTAssertEqual(f.separatePowderRooms(), 1)
        XCTAssertEqual(f.rooms.count, 2)
        XCTAssertTrue(f.rooms.contains { $0.name == "Powder Room" })
    }

    func testATinyLoungeStripIsRemoved() {
        var f = Floor(name: "Ground")
        _ = box(&f, 6, 5, kind: .living)
        let p = [Point2(10, 0), Point2(12.3, 0), Point2(12.3, 0.7), Point2(10, 0.7)]
        for i in p.indices { _ = f.addWall(from: p[i], to: p[(i + 1) % 4], snap: 0.01) }
        _ = f.addRoom(at: Point2(11, 0.35), kind: .living)
        XCTAssertEqual(f.rooms.count, 2)
        XCTAssertGreaterThan(f.cleanLeftovers(), 0)
        XCTAssertEqual(f.rooms.count, 1)
    }

    func testLevelFromPhoneHeight() {
        let floors = [0.0, 3.2]
        XCTAssertEqual(RoomLocator.level(ofHeight: 1.4, floorHeights: floors), 0)
        XCTAssertEqual(RoomLocator.level(ofHeight: 4.6, floorHeights: floors), 1)
    }

    func testFirstFloorFootageNeverStartsOnTheGroundFloor() {
        let poses = (0..<20).map { i in
            RoomLocator.Pose(time: Double(i), x: 0, y: 0, height: i < 10 ? 1.4 : 4.6)
        }
        XCTAssertEqual(RoomLocator.firstTime(onLevel: 1, poses: poses, floorHeights: [0, 3.2]), 10)
    }

    func testAClimbInTheVideoIsFound() {
        var poses: [RoomLocator.Pose] = []
        for i in 0..<60 {
            let t = Double(i) * 0.5
            let climb = min(max((t - 10) / 8, 0), 1)
            poses.append(RoomLocator.Pose(time: t, x: 1 + climb * 3, y: 2, height: 1.4 + climb * 3.2))
        }
        let climbs = RoomLocator.climbs(poses: poses, floorHeights: [0, 3.2])
        XCTAssertEqual(climbs.count, 1)
        XCTAssertEqual(climbs.first?.lower, 0)
        XCTAssertEqual(climbs.first?.upper, 1)
    }
}
