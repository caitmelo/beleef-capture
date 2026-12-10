import XCTest
@testable import FloorPlanCore

/// The 11 Dec issue list (8 Short St): stairs that turn drawn as a box, tall kitchen cupboards drawn as a wall.
/// The general rules on made-up scans, then what they make of the real scan.
final class PlanIssuesTests: XCTestCase {
    private func wall(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, story: Int = 0, height: Double = 2.7) -> ScanSurface {
        let a = Point2(x0, y0), b = Point2(x1, y1)
        return ScanSurface(kind: .wall, center: (a + b) / 2, axis: (b - a).normalized, width: a.distance(to: b),
                           height: height, centerY: height / 2, story: story)
    }

    private func stairs(_ x: Double, _ y: Double, width: Double, depth: Double, rotation: Double = 0, centerY: Double? = nil) -> ScanObject {
        var o = ScanObject(category: "stairs", center: Point2(x, y), rotation: rotation, width: width, depth: depth, story: 0)
        o.centerY = centerY
        o.height = 1.2
        return o
    }

    private func up(_ o: ScanObject) -> Point2 { Point2(sin(o.rotation), -cos(o.rotation)) }

    // MARK: Stairs that turn

    func testAFlightWithTheWindersAtItsTopTurnsTowardsThem() {
        // A flight along y and, beyond its −y end and out to +x, the higher box of winders.
        var objects = [stairs(0, 0, width: 0.9, depth: 2.4, centerY: 0.6), stairs(0.6, -1.8, width: 1.0, depth: 1.0, centerY: 2.2)]
        XCTAssertEqual(StairPieces.turning(&objects, paths: []), 1)
        XCTAssertNil(objects[0].tag, "the flight stays a flight")
        XCTAssertGreaterThan(up(objects[0]).dot(Point2(0, -1)), 0.99, "it climbs towards the winders")
        XCTAssertEqual(objects[1].tag, StairPieces.turnTag)
        // Entered along the flight, left to +x: not mirrored.
        XCTAssertGreaterThan(up(objects[1]).dot(Point2(0, -1)), 0.99)
        XCTAssertNil(objects[1].subtype)

        // The same turning the other way (out to −x) is the mirror image; the flight scanned facing the other
        // way round is turned to climb towards its winders.
        var left = [stairs(0, 0, width: 0.9, depth: 2.4, rotation: .pi, centerY: 0.6), stairs(-0.6, -1.8, width: 1.0, depth: 1.0, centerY: 2.2)]
        XCTAssertEqual(StairPieces.turning(&left, paths: []), 1)
        XCTAssertGreaterThan(up(left[0]).dot(Point2(0, -1)), 0.99)
        XCTAssertEqual(left[1].subtype, StairPieces.mirrored)
    }

    func testWindersAtTheFootOfAFlightLeadIntoIt() {
        // The lower box at the +y end: the flight climbs away from it, towards −y.
        var objects = [stairs(0, 0, width: 0.9, depth: 2.4, rotation: .pi, centerY: 1.6), stairs(0.6, 1.8, width: 1.0, depth: 1.0, centerY: 0.3)]
        XCTAssertEqual(StairPieces.turning(&objects, paths: []), 1)
        XCTAssertGreaterThan(up(objects[0]).dot(Point2(0, -1)), 0.99)
        // The turn is walked out of along the flight.
        let t = objects[1]
        let ax = Point2(cos(t.rotation), sin(t.rotation))
        let out = t.subtype == StairPieces.mirrored ? -ax : ax
        XCTAssertGreaterThan(out.dot(Point2(0, -1)), 0.99)
    }

    func testTwoFlightsFarApartAreNotATurn() {
        var objects = [stairs(0, 0, width: 0.9, depth: 2.4, centerY: 0.6), stairs(4, -1.8, width: 1.0, depth: 1.0, centerY: 2.2)]
        XCTAssertEqual(StairPieces.turning(&objects, paths: []), 0)
        XCTAssertNil(objects[1].tag)
    }

    func testASingleFlightClimbsTheWayTheWalkWent() {
        var objects = [stairs(0, 0, width: 0.9, depth: 2.4)]
        let walk = (0...10).map { Point2(0, -1.2 + 2.4 * Double($0) / 10) }   // up towards +y
        StairPieces.turning(&objects, paths: [ScanStairPath(points: walk, lowerStory: 0)])
        XCTAssertGreaterThan(up(objects[0]).dot(Point2(0, 1)), 0.99)
    }

    func testATurningFlightIsDrawnWithItsTurnOnBothLevels() {
        var scan = ScanData()
        scan.surfaces = [wall(-2, -4, 3, -4), wall(3, -4, 3, 3), wall(3, 3, -2, 3), wall(-2, 3, -2, -4)]
        var upper = scan.surfaces
        for i in upper.indices { upper[i].story = 1; upper[i].centerY += 2.8 }
        scan.surfaces += upper
        scan.objects = [stairs(0, 0, width: 0.9, depth: 2.4, centerY: 0.6), stairs(0.6, -1.8, width: 1.0, depth: 1.0, centerY: 2.2)]
        let floors = PlanBuilder.build(scan).floors
        guard let ground = floors.first(where: { $0.level == 0 }), let first = floors.first(where: { $0.level == 1 }) else {
            return XCTFail("two levels")
        }
        XCTAssertEqual(ground.icons.filter { $0.symbol == "stairs" }.count, 1)
        XCTAssertEqual(ground.icons.filter { $0.symbol == "stairs.turn" }.count, 1)
        XCTAssertTrue(first.icons.contains { $0.symbol == "stairs.down" })
        XCTAssertTrue(first.icons.contains { $0.symbol == "stairs.turn" })
        // Part of the building: shown with fixed items off.
        XCTAssertTrue(PlacedIcon(symbol: "stairs.turn", position: .zero, width: 1, depth: 1).isShown(fixtures: false, furniture: false))
        XCTAssertFalse(FixtureSymbols.isFurniture("stairs.turn"))
    }

    // MARK: Tall kitchen cupboards scanned as a wall

    private func fridge(_ x: Double, _ y: Double) -> ScanObject {
        var o = ScanObject(category: "refrigerator", center: Point2(x, y), rotation: 0, width: 0.8, depth: 0.6, story: 0)
        o.height = 1.7
        return o
    }

    func testACupboardFaceInFrontOfAKitchenWallIsCupboards() {
        let real = wall(0, 0, 6, 0)
        let face = wall(1, 0.45, 3.4, 0.45, height: 2.4)
        let found = TallCupboardWalls.find(walls: [real, face], openings: [], objects: [fridge(4.5, 0.3)], sections: [])
        XCTAssertEqual(found.drop, [1])
        XCTAssertEqual(found.cupboards.count, 1)
        XCTAssertEqual(found.cupboards.first?.depth ?? 0, 0.45, accuracy: 0.01)
        // Not in a kitchen: a wall stays a wall.
        XCTAssertTrue(TallCupboardWalls.find(walls: [real, face], openings: [], objects: [], sections: []).isEmpty)
        // Joined to another wall: a real wall.
        let joined = TallCupboardWalls.find(walls: [real, face, wall(3.4, 0.45, 3.4, 3)], openings: [], objects: [fridge(4.5, 0.3)], sections: [])
        XCTAssertTrue(joined.drop.isEmpty)
    }

    func testAStepInTheKitchenWallBesideTheFridgeIsTallCupboards() {
        // 8 Short St: the cupboards from the corner to the fridge, 0.42 m in front of the wall the kitchen runs along.
        let side = wall(0, 0.42, 0, 6)
        let face = wall(0, 0.42, 2.5, 0.42)
        let step = wall(2.5, 0.42, 2.5, 0, height: 1.8)
        let run = wall(2.5, 0, 6, 0)
        let walls = [side, face, step, run, wall(6, 0, 6, 6), wall(6, 6, 0, 6)]
        let found = TallCupboardWalls.find(walls: walls, openings: [], objects: [fridge(2.95, 0.3)], sections: [])
        XCTAssertEqual(found.cupboards.count, 1)
        XCTAssertEqual(found.drop, [2], "the step goes")
        XCTAssertEqual(found.move[1]?.center.y ?? 9, 0, accuracy: 0.01, "the face goes back onto the kitchen wall's line")
        XCTAssertEqual(found.move[0]?.width ?? 0, 6, accuracy: 0.01, "the corner wall reaches it")
        // No fridge or cupboard beside the step: a real step in the wall.
        XCTAssertTrue(TallCupboardWalls.find(walls: walls, openings: [], objects: [], sections: []).isEmpty)
        // A door in the face: a wall.
        let door = ScanSurface(kind: .door, center: Point2(1.2, 0.42), axis: Point2(1, 0), width: 0.8, height: 2.0, centerY: 1.0, story: 0)
        XCTAssertTrue(TallCupboardWalls.find(walls: walls, openings: [door], objects: [fridge(2.95, 0.3)], sections: []).isEmpty)

        // Through the whole build: one room, the cupboards drawn, no wall where their fronts were.
        var scan = ScanData()
        scan.surfaces = walls
        scan.objects = [fridge(2.95, 0.3)]
        guard let floor = PlanBuilder.build(scan).floors.first else { return XCTFail("a floor") }
        XCTAssertEqual(floor.rooms.count, 1)
        XCTAssertTrue(floor.icons.contains { FixtureSymbols.isBuiltIn($0.symbol) && max($0.width, $0.depth) > 2.3 })
    }

    // MARK: The real scan

    func testShortStStairsTurnAndTheKitchenCupboardsAreCupboards() throws {
        let run = try FaithfulPlanTests.pipeline("ShortSt", commercial: false)
        let floors = run.project.floors
        guard let ground = floors.first(where: { $0.level == 0 }), let first = floors.first(where: { $0.level == 1 }) else {
            return XCTFail("both levels")
        }
        // The stairs: a flight and the winders it turns at, never only a box.
        guard let flight = ground.icons.first(where: { $0.symbol == "stairs" }),
              let turn = ground.icons.first(where: { $0.symbol == "stairs.turn" }) else {
            return XCTFail("a flight and its turn: \(ground.icons.map(\.symbol))")
        }
        let climb = Point2(sin(flight.rotation), -cos(flight.rotation))
        XCTAssertGreaterThan((turn.position - flight.position).dot(climb), 0, "the arrow climbs towards the turn")
        // The tall cupboards beside the fridge are cupboards, not the room's wall.
        XCTAssertTrue(run.notes.contains { $0.contains("tall cupboards") }, "tall cupboards found")
        // No room left called ROOM.
        for f in floors {
            XCTAssertTrue(RealScanHomeTests.unnamed(f).isEmpty, "\(f.name): \(f.rooms.map(\.name))")
        }
        // The first floor missed the hall and the ensuite (RoomPlan saw no toilet, basin or shower in it):
        // it is never handed over as it is.
        XCTAssertTrue(first.scanScore.fails, "the first floor is flagged")
    }
}
