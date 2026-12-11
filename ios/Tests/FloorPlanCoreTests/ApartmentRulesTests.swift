import XCTest
@testable import FloorPlanCore

/// An apartment's plan is the unit: the building's corridor outside the front door is left off.
final class ApartmentRulesTests: XCTestCase {
    func testTheCorridorRule() {
        XCTAssertTrue(ApartmentRules.isCommonCorridor(length: 9, width: 1.8, doorsFromUnit: 1, otherDoors: 0), "a long corridor")
        XCTAssertTrue(ApartmentRules.isCommonCorridor(length: 6, width: 1.6, doorsFromUnit: 1, otherDoors: 2), "the neighbours' doors")
        XCTAssertFalse(ApartmentRules.isCommonCorridor(length: 6, width: 1.6, doorsFromUnit: 1, otherDoors: 0), "a hall in the unit")
        XCTAssertFalse(ApartmentRules.isCommonCorridor(length: 9, width: 1.2, doorsFromUnit: 3, otherDoors: 2), "the unit's own hall")
        XCTAssertFalse(ApartmentRules.isCommonCorridor(length: 4, width: 1.2, doorsFromUnit: 1, otherDoors: 2), "short")
        XCTAssertFalse(ApartmentRules.isCommonCorridor(length: 9, width: 3.5, doorsFromUnit: 1, otherDoors: 2), "wide")
    }

    /// A 6 × 5 m unit, its front door in the bottom wall, and a 10 × 1.8 m corridor along it with a neighbour's door.
    private func unit() -> Floor {
        var f = Floor(name: "Ground Floor", level: 0)
        func wall(_ a: Point2, _ b: Point2) { _ = f.addWall(from: a, to: b, snap: 0.05) }
        wall(Point2(0, 0), Point2(6, 0)); wall(Point2(6, 0), Point2(6, 5)); wall(Point2(0, 5), Point2(0, 0))
        wall(Point2(-2, 5), Point2(0, 5)); wall(Point2(0, 5), Point2(6, 5)); wall(Point2(6, 5), Point2(8, 5))
        wall(Point2(8, 5), Point2(8, 6.8)); wall(Point2(8, 6.8), Point2(-2, 6.8)); wall(Point2(-2, 6.8), Point2(-2, 5))
        f.adoptNewRooms()
        func door(on test: (Point2, Point2) -> Bool, at p: Point2) {
            guard let w = f.walls.first(where: { w in
                guard case let (a, b)? = f.ends(of: w) else { return false }
                return test(a, b)
            }), case let (a, _)? = f.ends(of: w) else { return }
            f.openings.append(Opening(wallID: w.id, kind: .door, offset: a.distance(to: p), width: 0.9))
        }
        door(on: { a, b in abs(a.y - 5) < 0.01 && abs(b.y - 5) < 0.01 && min(a.x, b.x) >= -0.01 && max(a.x, b.x) <= 6.01 }, at: Point2(3, 5))
        door(on: { a, b in abs(a.y - 6.8) < 0.01 && abs(b.y - 6.8) < 0.01 }, at: Point2(5, 6.8))
        if let k = f.rooms.firstIndex(where: { f.area(of: $0) < 20 }) { f.rooms[k].kind = .hallway; f.rooms[k].name = "" }
        return f
    }

    func testTheCorridorIsLeftOffAndTheFrontDoorStays() {
        var f = unit()
        XCTAssertEqual(f.rooms.count, 2)
        let notes = f.leaveOutCommonCorridor()
        XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(f.rooms.count, 1, "just the unit")
        XCTAssertFalse(f.walls.contains { w in
            guard case let (a, b)? = f.ends(of: w) else { return false }
            return a.y > 6 || b.y > 6
        }, "the corridor's far wall is gone")
        XCTAssertEqual(f.openings.count, 1, "the unit's front door stays, the neighbour's goes")
    }

    func testAHouseKeepsItsHall() {
        var f = unit()
        // Its own hall: an open way through from the unit, so it is part of the home.
        if let w = f.walls.first(where: { w in
            guard case let (a, b)? = f.ends(of: w) else { return false }
            return abs(a.y - 5) < 0.01 && abs(b.y - 5) < 0.01 && min(a.x, b.x) >= -0.01 && max(a.x, b.x) <= 6.01
        }) { f.openings.append(Opening(wallID: w.id, kind: .opening, offset: 1, width: 1)) }
        XCTAssertTrue(f.leaveOutCommonCorridor().isEmpty)
    }

    func testTheTypeIsOffered() {
        XCTAssertTrue(PropertyType.allCases.contains(.apartment))
        XCTAssertEqual(PropertyType.apartment.title, "Apartment/Unit")
        var p = Project(floors: [])
        p.setProperty(.apartment)
        XCTAssertEqual(p.property, .apartment)
        XCTAssertFalse(p.isCommercial)
    }
}
