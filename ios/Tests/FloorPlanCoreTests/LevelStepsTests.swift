import XCTest
@testable import FloorPlanCore

final class LevelStepsTests: XCTestCase {
    func testTreadCountFollowsTheDrop() {
        XCTAssertEqual(LevelSteps.treads(forDrop: 0.17), 1)
        XCTAssertEqual(LevelSteps.treads(forDrop: 0.5), 3)
        XCTAssertEqual(LevelSteps.treads(forDrop: -0.5), 3)
        XCTAssertEqual(LevelSteps.treads(forDrop: 0.05), 1)   // never none
        XCTAssertEqual(LevelSteps.treads(forDrop: 1.19), 6)   // never more than six
        XCTAssertEqual(LevelSteps.treads(forDepth: 0.84), 3)
    }

    func testOffsetIgnoresScanNoiseAndRoundsToTheCentimetre() {
        XCTAssertNil(LevelSteps.offset(bases: [0.02, -0.03, 0.05], main: 0))
        XCTAssertEqual(LevelSteps.offset(bases: [-0.52, -0.5, -0.497], main: 0) ?? 0, -0.5, accuracy: 1e-9)
        XCTAssertEqual(LevelSteps.offset(bases: [1.34, 1.36, 1.35], main: 1.0) ?? 0, 0.35, accuracy: 1e-9)
        XCTAssertNil(LevelSteps.offset(bases: [], main: 0))
    }

    func testTwoHeightsNeedsAClearGapAndWallsOnBothSides() {
        XCTAssertNil(LevelSteps.twoHeights([0, 0.02, 0.01, 0.03, -0.01]))
        XCTAssertNil(LevelSteps.twoHeights([0, 0, 0, 0, -0.5]))            // one stray wall is not a sunken floor
        let two = LevelSteps.twoHeights([0, 0.01, -0.5, -0.51, 0.02])
        XCTAssertEqual(two?.low ?? 0, -0.5, accuracy: 0.011)
        XCTAssertEqual(two?.high ?? 9, 0.01, accuracy: 0.011)
    }

    /// Two rooms side by side with a doorway between them; the right one is half a metre lower.
    func testStepsAreDrawnAtTheDoorIntoASunkenRoom() {
        var f = Floor(name: "Ground")
        let outline = [Point2(0, 0), Point2(4, 0), Point2(8, 0), Point2(8, 4), Point2(4, 4), Point2(0, 4)]
        for i in outline.indices { _ = f.addWall(from: outline[i], to: outline[(i + 1) % outline.count], snap: 0.01) }
        _ = f.addWall(from: Point2(4, 0), to: Point2(4, 4), snap: 0.01)
        let left = f.addRoom(at: Point2(2, 2), kind: .dining)
        let right = f.addRoom(at: Point2(6, 2), kind: .living)
        XCTAssertNotNil(left)
        XCTAssertNotNil(right)
        // Walls of the right-hand room stand half a metre lower; the shared wall stands on the higher floor.
        for i in f.walls.indices {
            guard case let (a, b)? = f.ends(of: f.walls[i]) else { continue }
            let onlyRight = min(a.x, b.x) >= 4 - 1e-6 && max(a.x, b.x) > 4 + 1e-6 || (a.x > 7.9 && b.x > 7.9)
            f.walls[i].baseHeight = onlyRight ? -0.5 : 0
        }
        _ = f.addOpening(.door, near: Point2(4, 2))
        XCTAssertEqual(f.applyFloorOffsets(), 1)
        XCTAssertEqual(f.rooms.first { $0.id == right }?.floorOffset ?? 0, -0.5, accuracy: 1e-9)
        XCTAssertNil(f.rooms.first { $0.id == left }?.floorOffset)
        XCTAssertEqual(f.addLevelSteps(), 1)
        let steps = f.icons.first { $0.symbol == LevelSteps.symbol }
        XCTAssertNotNil(steps)
        XCTAssertGreaterThan(steps?.position.x ?? 0, 4)                      // inside the lower room
        XCTAssertEqual(LevelSteps.treads(forDepth: steps?.depth ?? 0), 3)
        XCTAssertEqual(f.addLevelSteps(), 0)                                  // not drawn twice
    }

    func testLargerHomeRoomsKeepTheirNamesAndBorrowAKind() {
        XCTAssertEqual(HomeRooms.extra(forName: "sunroom")?.name, "Sun Room")
        XCTAssertEqual(HomeRooms.extra(forName: "Sauna 2")?.kind, .bathroom)
        XCTAssertEqual(PlanNames.kind(forName: "Theatre"), .family)
        XCTAssertFalse(PlanNames.isAutomatic("Sauna"))
        XCTAssertEqual(CommandParser.item("zen garden"), "zen garden")
        XCTAssertEqual(CommandParser.item("fireplace"), "fireplace")
    }
}
