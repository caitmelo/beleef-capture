import XCTest
@testable import FloorPlanCore

/// Finishing another day: the new part lands where it belongs, by the first scan's map or by a shared door.
final class AddToScanTests: XCTestCase {
    private func box(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, name: String = "Ground Floor") -> Floor {
        var f = Floor(name: name, level: 0)
        let pts = [Point2(x0, y0), Point2(x1, y0), Point2(x1, y1), Point2(x0, y1)]
        for i in 0..<4 { _ = f.addWall(from: pts[i], to: pts[(i + 1) % 4], snap: 0.05) }
        f.adoptNewRooms()
        return f
    }

    private func door(_ f: inout Floor, on test: (Point2, Point2) -> Bool, at p: Point2, width: Double = 0.82) {
        guard let w = f.walls.first(where: { w in
            guard case let (a, b)? = f.ends(of: w) else { return false }
            return test(a, b)
        }), case let (a, _)? = f.ends(of: w) else { return XCTFail("wall") }
        f.openings.append(Opening(wallID: w.id, kind: .door, offset: a.distance(to: p), width: width))
    }

    /// Found its place on the first scan: a point of the new part lands where the first scan put that spot.
    func testFoundOnTheMapGoesExactlyWhereItWas() {
        let piece = box(2, 3, 5, 6)
        let scanned = PlanTransform(angle: 0.4, pivot: Point2(1, 2), shift: Point2(-3, 0.5))
        let home = PlanTransform(angle: -0.25, pivot: Point2(0, 0), shift: Point2(2, -1))
        let p = AddToScan.placement(of: piece, scanned: scanned, home: home)
        for world in [Point2(0, 0), Point2(3.5, -2), Point2(-4, 7)] {
            let onPiece = scanned.apply(world)
            let placed = piece.placed(onPiece, angle: p.angle, offset: p.offset)
            XCTAssertEqual(placed.distance(to: home.apply(world)), 0, accuracy: 1e-6)
        }
    }

    /// Not found: the room behind the door is placed on that door, on the far side of the wall, turned to fit.
    func testPlacedByASharedDoor() {
        var plan = box(0, 0, 4, 3)
        door(&plan, on: { a, b in abs(a.x - 4) < 0.01 && abs(b.x - 4) < 0.01 }, at: Point2(4, 1.5))
        // The new room was scanned in axes of its own: its door is on its top wall.
        var piece = box(10, 20, 13, 23, name: "New")
        door(&piece, on: { a, b in abs(a.y - 20) < 0.01 && abs(b.y - 20) < 0.01 }, at: Point2(11.5, 20))
        guard let p = AddToScan.doorPlacement(of: piece, onto: plan) else { return XCTFail("placed by its door") }
        guard let d = piece.openings.first, let dc = piece.center(of: d) else { return XCTFail("door") }
        XCTAssertEqual(piece.placed(dc, angle: p.angle, offset: p.offset).distance(to: Point2(4, 1.5)), 0, accuracy: 0.01)
        guard let room = piece.rooms.first else { return XCTFail("room") }
        let middle = piece.placed(Geometry.centroid(piece.polygon(of: room)), angle: p.angle, offset: p.offset)
        XCTAssertGreaterThan(middle.x, 4.5, "beyond the plan's wall, not over its room")
        XCTAssertEqual(middle.y, 1.5, accuracy: 0.6)
    }

    func testNoMatchingDoorLeavesItToTheUser() {
        var plan = box(0, 0, 4, 3)
        door(&plan, on: { a, b in abs(a.x - 4) < 0.01 && abs(b.x - 4) < 0.01 }, at: Point2(4, 1.5))
        var piece = box(10, 20, 13, 23, name: "New")
        door(&piece, on: { a, b in abs(a.y - 20) < 0.01 && abs(b.y - 20) < 0.01 }, at: Point2(11.5, 20), width: 1.6)
        XCTAssertNil(AddToScan.doorPlacement(of: piece, onto: plan), "a 1.6 m door is not the 0.82 m one")
    }
}
