import XCTest
@testable import FloorPlanCore

/// The quality gate: no automatic step may leave a level worse than it found it, and a plan that is
/// next to nothing is never kept.
final class PlanGateTests: XCTestCase {
    /// Three rooms in a row, each 4 x 3 m.
    private func threeRooms() -> Floor {
        var f = Floor(name: "Ground Floor")
        for i in 0..<3 {
            let x = Double(i) * 4
            let p = [Point2(x, 0), Point2(x + 4, 0), Point2(x + 4, 3), Point2(x, 3)]
            for k in p.indices { _ = f.addWall(from: p[k], to: p[(k + 1) % 4], snap: 0.01) }
            _ = f.addRoom(at: Point2(x + 2, 1.5), kind: .other)
        }
        return f
    }

    /// What the Belmore Ground Floor became: one short line, no room.
    private func oneLine(_ f: Floor) -> Floor {
        var line = f
        line.walls = Array(f.walls.prefix(1))
        line.rooms = []
        line.openings = []
        return line
    }

    func testAFloorPassesAgainstItself() {
        let f = threeRooms()
        XCTAssertEqual(PlanGate.floorFailures(f, against: f), [])
        XCTAssertFalse(PlanGate.isWiped(f))
    }

    func testTheBelmoreOneLineResultFailsTheGate() {
        let raw = threeRooms()
        let line = oneLine(raw)
        XCTAssertTrue(PlanGate.isWiped(line))
        XCTAssertFalse(PlanGate.floorFailures(line, against: raw).isEmpty)
        XCTAssertEqual(PlanGate.review([line], against: [raw]).keys.sorted(), [0])
    }

    func testTheGateRollsAWipedLevelBackToTheLastGoodVersion() {
        var project = SampleHome.project()
        let raw = project.floors
        project.floors[0] = oneLine(raw[0])
        let notes = project.enforceGate(against: raw)
        XCTAssertEqual(notes.count, 1)
        XCTAssertFalse(PlanGate.isWiped(project.floors[0]))
        XCTAssertEqual(project.floors[0].drawnWallLength, raw[0].drawnWallLength, accuracy: 0.001)
        XCTAssertEqual(project.floors[0].rooms.count, raw[0].rooms.count)
    }

    func testALostLevelIsPutBack() {
        var project = SampleHome.project()
        let raw = project.floors
        project.floors.removeAll()
        project.enforceGate(against: raw)
        XCTAssertEqual(project.floors.count, raw.count)
    }

    func testLosingMostRoomsFails() {
        let raw = threeRooms()
        var less = raw
        // Two of the three rooms are gone.
        less.rooms = Array(raw.rooms.prefix(1))
        XCTAssertFalse(PlanGate.floorFailures(less, against: raw).isEmpty)
    }

    func testTheGentlePassNeverTakesAnythingAway() {
        let raw = threeRooms()
        var f = raw
        f.gentlePass()
        XCTAssertEqual(f.walls.count, raw.walls.count)
        XCTAssertEqual(f.rooms.count, raw.rooms.count)
    }

    func testCleanupOfALevelWithOneRoomChangesNothing() {
        var f = Floor(name: "Ground Floor")
        let p = [Point2(0, 0), Point2(5, 0), Point2(5, 4), Point2(0, 4)]
        for k in p.indices { _ = f.addWall(from: p[k], to: p[(k + 1) % 4], snap: 0.01) }
        _ = f.addRoom(at: Point2(2.5, 2), kind: .living)
        let before = f
        _ = f.cleanLeftovers()
        XCTAssertEqual(f.walls.count, before.walls.count)
        XCTAssertEqual(f.rooms.count, before.rooms.count)
    }

    func testTidyOnAGoodPlanKeepsItWhole() {
        var f = threeRooms()
        let before = f
        _ = f.tidyForQuality(atBuild: true)
        XCTAssertTrue(PlanGate.floorFailures(f, against: before).isEmpty)
        XCTAssertFalse(PlanGate.isWiped(f))
    }
}
