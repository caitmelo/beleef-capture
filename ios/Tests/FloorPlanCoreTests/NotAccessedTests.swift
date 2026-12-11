import XCTest
@testable import FloorPlanCore

/// Rooms you can't get into: a hatched "Not accessed" outline behind the door, never a missing room.
final class NotAccessedTests: XCTestCase {
    /// A 4 × 3 m room with a door in its right wall (x = 4) and nothing scanned past it.
    private func floor() -> Floor {
        var f = Floor(name: "Ground Floor", level: 0)
        let pts = [Point2(0, 0), Point2(4, 0), Point2(4, 3), Point2(0, 3)]
        for i in 0..<4 { _ = f.addWall(from: pts[i], to: pts[(i + 1) % 4], snap: 0.05) }
        f.adoptNewRooms()
        if let w = f.walls.first(where: { w in
            guard case let (a, b)? = f.ends(of: w) else { return false }
            return abs(a.x - 4) < 0.01 && abs(b.x - 4) < 0.01
        }), case let (a, _)? = f.ends(of: w) {
            f.openings.append(Opening(wallID: w.id, kind: .door, offset: abs(1.5 - a.y), width: 0.82))
        }
        return f
    }

    func testTheWordsMeanIt() {
        XCTAssertTrue(NotAccessed.means("Not accessed"))
        XCTAssertTrue(NotAccessed.means("Room behind here not accessed"))
        XCTAssertTrue(NotAccessed.means("locked"))
        XCTAssertFalse(NotAccessed.means("Bedroom"))
        XCTAssertEqual(NotAccessed.reportLine("2026-12-11"), "Not accessed (11 Dec 2026)")
        XCTAssertEqual(TapName.stored(NotAccessed.doorChoice, for: .thing(LiveThing(id: UUID(), kind: .door, category: "door", x: 0, y: 1, z: 0,
                                                                                   width: 0.82, height: 2.04, depth: 0.05))), .label("Not accessed"))
        XCTAssertTrue(TapName.choices(for: .point(x: 0, y: 0, z: 0), room: nil).choices.contains(NotAccessed.label))
    }

    func testDrawnBehindTheDoorAndNeverCounted() {
        var f = floor()
        let before = f.internalArea
        guard let id = f.addNotAccessed(near: Point2(3.6, 1.5), stamp: "2026-12-11"), let room = f.rooms.first(where: { $0.id == id }) else {
            return XCTFail("outline drawn")
        }
        XCTAssertTrue(room.isNotAccessed)
        XCTAssertEqual(room.name, "Not accessed")
        XCTAssertFalse(room.isApproximate, "not an estimate")
        let poly = f.polygon(of: room)
        XCTAssertTrue(Geometry.contains(poly, Point2(5, 1.5)), "behind the door, outside the scanned room")
        XCTAssertFalse(Geometry.contains(poly, Point2(2, 1.5)))
        XCTAssertEqual(f.internalArea, before, accuracy: 0.01, "never added to the size")
        XCTAssertEqual(PlanQuality.check(f).filter(\.isBlocker).count, PlanQuality.check(floor()).filter(\.isBlocker).count,
                       "never stops the export")
        // Marked again from the + menu: still one.
        XCTAssertEqual(f.addNotAccessed(near: Point2(4.5, 1.6), stamp: "2026-12-11"), id)
        XCTAssertEqual(f.notAccessedRooms.count, 1)
        // Its open end is not asked about.
        XCTAssertEqual(f.flagUnscannedSpaces(), 0)
    }

    func testTheUsersRoomNameGoesTheSameWay() {
        var f = floor()
        XCTAssertTrue(f.applyUserRoom("Not accessed", at: Point2(3.5, 1.5)))
        XCTAssertEqual(f.notAccessedRooms.count, 1)
        XCTAssertFalse(f.rooms.contains { !$0.isSection && $0.name == "Not accessed" }, "the scanned room keeps its name")
        XCTAssertNil(f.addMark(label: "Not accessed", at: Point2(2, 2)), "never a labelled box")
    }

    func testTheReportSaysNotAccessedWithTheDate() {
        var report = ConditionReport(kind: .ingoing, address: "8 Short St")
        let count = report.rooms.count
        report.addNotAccessedArea(stamp: "2026-12-11", where: "First Floor")
        report.addNotAccessedArea(stamp: "2026-12-11", where: "First Floor")
        XCTAssertEqual(report.rooms.count, count + 1)
        XCTAssertTrue(report.rooms.contains { $0.name == "Not accessed (11 Dec 2026) — First Floor" && $0.items.isEmpty })
    }
}
