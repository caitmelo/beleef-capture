import XCTest
@testable import FloorPlanCore

/// Skylights pointed at while scanning (1178 Forest Rd) go where the line of sight meets the ceiling.
final class CeilingPlacementTests: XCTestCase {
    /// The four walls of a box on the plan, standing between two heights.
    private func box(_ x0: Double, _ z0: Double, _ x1: Double, _ z1: Double, bottom: Double, top: Double) -> [TrackWall] {
        [TrackWall(ax: x0, az: z0, bx: x1, bz: z0, bottom: bottom, top: top),
         TrackWall(ax: x1, az: z0, bx: x1, bz: z1, bottom: bottom, top: top),
         TrackWall(ax: x1, az: z1, bx: x0, bz: z1, bottom: bottom, top: top),
         TrackWall(ax: x0, az: z1, bx: x0, bz: z0, bottom: bottom, top: top)]
    }

    func testUpwardLineOfSightMeetsTheCeiling() {
        let walls = box(0, 0, 6, 4, bottom: 0, top: 2.4)
        let origin = Vec3(2, 1.4, 2)
        let up = Vec3(1, 1, 0).normalized
        let p = CeilingPlacement.hit(origin: origin, direction: up, walls: walls, floors: [0])
        XCTAssertNotNil(p)
        XCTAssertEqual(p?.x ?? 0, 3, accuracy: 1e-9)
        XCTAssertEqual(p?.y ?? 0, 2.4, accuracy: 1e-9)
        XCTAssertEqual(p?.z ?? 0, 2, accuracy: 1e-9)
    }

    func testNoWallsOnRecordUsesTheUsualCeilingHeight() {
        let p = CeilingPlacement.hit(origin: Vec3(0, 1.4, 0), direction: Vec3(0, 1, 0), walls: [], floors: [0])
        XCTAssertEqual(p?.y ?? 0, 2.4, accuracy: 1e-9)
        XCTAssertEqual(p?.x ?? 1, 0, accuracy: 1e-9)
    }

    func testDownwardOrLevelLineOfSightIsLeftAsItWas() {
        let walls = box(0, 0, 6, 4, bottom: 0, top: 2.4)
        let origin = Vec3(2, 1.4, 2)
        let down = Vec3(1, -1, 0).normalized
        XCTAssertNil(CeilingPlacement.hit(origin: origin, direction: down, walls: walls, floors: [0]))
        XCTAssertNil(CeilingPlacement.hit(origin: origin, direction: Vec3(1, 0, 0), walls: walls, floors: [0]))
        // The usual placement still lands on the floor.
        let floorHit = PinGeometry.hit(origin: origin, direction: down, walls: walls, floors: [0])
        XCTAssertEqual(floorHit.x, 3.4, accuracy: 1e-9)
        XCTAssertEqual(floorHit.y, 0, accuracy: 1e-9)
    }

    func testAWallInTheWayLeavesItToTheUsualPlacement() {
        // Looking up only a little towards a wall 1 m away: the wall comes before the ceiling.
        let walls = box(0, 0, 3, 4, bottom: 0, top: 2.4)
        XCTAssertNil(CeilingPlacement.hit(origin: Vec3(2, 1.4, 2), direction: Vec3(1, 0.3, 0).normalized, walls: walls, floors: [0]))
    }

    func testDoubleHeightRoomUsesTheHigherCeiling() {
        // A 2.4 m room (x 0 to 4) open to a 5 m high living room (x 4 to 10).
        var walls = [TrackWall(ax: 0, az: 0, bx: 4, bz: 0, bottom: 0, top: 2.4),
                     TrackWall(ax: 4, az: 4, bx: 0, bz: 4, bottom: 0, top: 2.4),
                     TrackWall(ax: 0, az: 4, bx: 0, bz: 0, bottom: 0, top: 2.4)]
        walls += [TrackWall(ax: 4, az: 0, bx: 10, bz: 0, bottom: 0, top: 5),
                  TrackWall(ax: 10, az: 0, bx: 10, bz: 4, bottom: 0, top: 5),
                  TrackWall(ax: 10, az: 4, bx: 4, bz: 4, bottom: 0, top: 5)]
        let origin = Vec3(2, 1.4, 2)
        XCTAssertEqual(CeilingPlacement.ceilings(over: origin, walls: walls, floors: [0]), [2.4, 5])

        // Looking across and up into the tall room: its 5 m ceiling.
        let across = CeilingPlacement.hit(origin: origin, direction: Vec3(1, 0.6, 0).normalized, walls: walls, floors: [0])
        XCTAssertEqual(across?.y ?? 0, 5, accuracy: 1e-9)
        XCTAssertEqual(across?.x ?? 0, 8, accuracy: 1e-9)

        // Looking nearly straight up in the low room: its own 2.4 m ceiling.
        let overhead = CeilingPlacement.hit(origin: origin, direction: Vec3(0.2, 1, 0).normalized, walls: walls, floors: [0])
        XCTAssertEqual(overhead?.y ?? 0, 2.4, accuracy: 1e-9)
        XCTAssertEqual(overhead?.x ?? 0, 2.2, accuracy: 1e-9)
    }

    /// Two storeys, 8 by 4 m. Upstairs a bedroom (x 0 to 4) beside a void (x 4 to 8) open to the ground floor.
    private func twoStoreys() -> (walls: [TrackWall], floors: [Floor]) {
        var walls = box(0, 0, 8, 4, bottom: 0, top: 2.4) + box(0, 0, 8, 4, bottom: 2.8, top: 5.2)
        walls.append(TrackWall(ax: 4, az: 0, bx: 4, bz: 4, bottom: 2.8, top: 5.2))
        var ground = Floor(name: "Ground", level: 0)
        ground.addWall(from: Point2(0, 0), to: Point2(8, 0))
        ground.addWall(from: Point2(8, 0), to: Point2(8, 4))
        ground.addWall(from: Point2(8, 4), to: Point2(0, 4))
        ground.addWall(from: Point2(0, 4), to: Point2(0, 0))
        ground.addRoom(at: Point2(4, 2), kind: .living)
        var upper = Floor(name: "First", level: 1)
        upper.addWall(from: Point2(0, 0), to: Point2(4, 0))
        upper.addWall(from: Point2(4, 0), to: Point2(8, 0))
        upper.addWall(from: Point2(8, 0), to: Point2(8, 4))
        upper.addWall(from: Point2(8, 4), to: Point2(4, 4))
        upper.addWall(from: Point2(4, 4), to: Point2(0, 4))
        upper.addWall(from: Point2(0, 4), to: Point2(0, 0))
        upper.addWall(from: Point2(4, 0), to: Point2(4, 4))
        upper.addRoom(at: Point2(2, 2), kind: .bedroom)
        upper.addRoom(at: Point2(6, 2), kind: .other)
        if let i = upper.rooms.firstIndex(where: { $0.kind == .other }) { upper.rooms[i].voidSpace = true }
        return (walls, [upper, ground])
    }

    func testSkylightOverAVoidGoesOnTheRoofAndTheGroundFloorRoom() {
        let home = twoStoreys()
        XCTAssertEqual(home.floors[0].rooms.count, 2)
        XCTAssertEqual(home.floors[1].rooms.count, 1)
        let heights = [0.0, 2.8]
        let between: (Point2, Double, Double) -> Bool = { q, low, high in
            CeilingPlacement.hasFloor(at: q, from: low, to: high, floors: home.floors, heights: heights)
        }
        // Standing under the void, looking up at the roof.
        let origin = Vec3(5, 1.4, 2)
        let target = Vec3(6.5, 5.2, 2)
        let p = CeilingPlacement.hit(origin: origin, direction: target - origin, walls: home.walls, floors: heights, floorBetween: between)
        XCTAssertEqual(p?.y ?? 0, 5.2, accuracy: 1e-9)
        XCTAssertEqual(p?.x ?? 0, 6.5, accuracy: 1e-9)
        // Drawn on the ground floor's room under the void, not on the void upstairs.
        let room = CeilingPlacement.planRoom(at: Point2(6.5, 2), height: p?.y, floors: home.floors, heights: heights)
        XCTAssertEqual(room?.floor.level, 0)
        XCTAssertEqual(room?.room.kind, .living)

        // Under the bedroom the ceiling is the ground floor's own: the bedroom floor is in the way.
        let low = CeilingPlacement.hit(origin: Vec3(2, 1.4, 2), direction: Vec3(0.3, 1, 0).normalized,
                                       walls: home.walls, floors: heights, floorBetween: between)
        XCTAssertEqual(low?.y ?? 0, 2.4, accuracy: 1e-9)
        XCTAssertEqual(low?.x ?? 0, 2.3, accuracy: 1e-9)
        XCTAssertEqual(CeilingPlacement.planRoom(at: Point2(2.3, 2), height: low?.y, floors: home.floors, heights: heights)?.floor.level, 0)

        // A skylight in the bedroom's own ceiling, seen from upstairs, goes on the bedroom.
        let up = CeilingPlacement.planRoom(at: Point2(2, 2), height: 5.2, floors: home.floors, heights: heights)
        XCTAssertEqual(up?.room.kind, .bedroom)
    }

    func testSkylightsAreCeilingThingsDrawnWithTheSkylightSymbol() {
        XCTAssertTrue(CeilingPlacement.isOverhead("Skylight"))
        XCTAssertTrue(CeilingPlacement.isOverhead("Sky light"))
        XCTAssertTrue(CeilingPlacement.isOverhead("Ceiling fan"))
        XCTAssertFalse(CeilingPlacement.isOverhead("Fireplace"))
        XCTAssertEqual(MarkCatalog.item(for: "Skylight"), .fixture(symbol: "skylight", width: 0.8, depth: 1.2))
        var floor = Floor(name: "Ground")
        let id = floor.addMark(label: "Skylight", at: Point2(3, 3))
        XCTAssertNotNil(id)
        XCTAssertEqual(floor.icons.first?.symbol, "skylight")
    }

    func testMomentsLookingUpAreSent() {
        let level = Vec3(-1, 0, 0), upward = Vec3(-0.5, -0.87, 0)
        let cams = [0.0, 0.5, 1.0, 1.5, 4.0, 4.5, 9.0].enumerated().map { n, t in
            CameraSample(time: t, position: Vec3(0, 1.4, 0), right: Vec3(0, 0, 1), up: Vec3(0, 1, 0),
                         back: [1, 2, 4, 5].contains(n) ? upward : level)
        }
        XCTAssertEqual(CeilingPlacement.lookingUpTimes(cams), [0.5, 4.0])
    }
}
