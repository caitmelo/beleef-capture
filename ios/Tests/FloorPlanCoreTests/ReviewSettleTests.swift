import XCTest
@testable import FloorPlanCore

/// What the scan review settles by itself instead of asking: short gaps, items outside the rooms,
/// a room seen twice through glass, lines out past the plan.
final class ReviewSettleTests: XCTestCase {
    private func wall(_ f: inout Floor, _ a: Point2, _ b: Point2) {
        f.addWall(from: a, to: b, snap: 0.02)
    }

    private func box(_ f: inout Floor, _ w: Double, _ h: Double) {
        let c = [Point2(0, 0), Point2(w, 0), Point2(w, h), Point2(0, h)]
        for i in 0..<4 { wall(&f, c[i], c[(i + 1) % 4]) }
    }

    /// A lounge with a big window and a glass door the scanner lost: the glass door leaves a 0.9 m gap,
    /// and what the laser saw through the window is a line 2.5 m outside.
    func testBigWindowAndGlassDoorGiveOneRoomAndNoLinesOutside() {
        var f = Floor(name: "Ground Floor")
        wall(&f, Point2(0, 0), Point2(6, 0))
        wall(&f, Point2(6, 0), Point2(6, 5))
        wall(&f, Point2(6, 5), Point2(0, 5))
        wall(&f, Point2(0, 5), Point2(0, 3.0))
        wall(&f, Point2(0, 2.1), Point2(0, 0))
        wall(&f, Point2(1, -2.5), Point2(5, -2.5))
        wall(&f, Point2(5, -2.5), Point2(5, -1.8))
        f.adoptNewRooms()
        XCTAssertEqual(f.rooms.count, 0, "the gap leaves the lounge open before the review")

        let done = f.settleForReview()
        XCTAssertFalse(done.isEmpty)
        XCTAssertEqual(f.rooms.filter { !$0.isSection }.count, 1, "\(done)")
        XCTAssertTrue(f.openEnds.isEmpty)
        for w in f.walls {
            guard case let (a, b)? = f.ends(of: w) else { continue }
            for p in [a, b] {
                XCTAssertTrue(p.x > -0.05 && p.x < 6.05 && p.y > -0.05 && p.y < 5.05, "a line outside the room at \(p)")
            }
        }
    }

    func testARoomSeenTwiceBecomesOne() {
        var f = Floor(name: "Ground Floor")
        box(&f, 6, 4)
        _ = f.addRoom(at: Point2(3, 2), kind: .living)
        let lounge = f.rooms.first?.id
        // The same room again, seen through the glass a little off.
        let ghost = [Point2(0.3, 0.3), Point2(5.7, 0.3), Point2(5.7, 3.7), Point2(0.3, 3.7)].map { Vertex(position: $0) }
        f.vertices += ghost
        f.rooms.append(Room(name: "Room", kind: .other, vertexIDs: ghost.map(\.id)))
        XCTAssertTrue(PlanQuality.check(f).contains { $0.kind == .overlappingRooms })
        f.settleForReview()
        XCTAssertEqual(f.rooms.map(\.id), [lounge].compactMap { $0 })
        XCTAssertFalse(PlanQuality.check(f).contains { $0.kind == .overlappingRooms })
    }

    func testAnItemOutsideEveryRoomIsDropped() {
        var f = Floor(name: "Ground Floor")
        box(&f, 4, 4)
        _ = f.addRoom(at: Point2(2, 2), kind: .bedroom)
        f.icons = [PlacedIcon(symbol: "cabinet", position: Point2(9, 9), width: 0.6, depth: 0.6)]
        f.settleForReview()
        XCTAssertTrue(f.icons.isEmpty)
        XCTAssertEqual(f.rooms.count, 1)
    }

    func testAWideGapIsLeftForTheUser() {
        var f = Floor(name: "Ground Floor")
        wall(&f, Point2(0, 0), Point2(6, 0))
        wall(&f, Point2(6, 0), Point2(6, 5))
        wall(&f, Point2(6, 5), Point2(0, 5))
        wall(&f, Point2(0, 5), Point2(0, 4.0))
        wall(&f, Point2(0, 1.5), Point2(0, 0))
        f.settleForReview()
        // 2.5 m is more than a missed bit of wall: nothing is drawn across it here.
        XCTAssertEqual(f.openEnds.count, 2)
    }
}
