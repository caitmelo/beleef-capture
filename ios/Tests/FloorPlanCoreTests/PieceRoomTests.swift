import XCTest
@testable import FloorPlanCore

/// Two parts of a scan laid over each other must never become one huge room, and a part that is
/// turned against the plan is fitted, not merged at an angle.
final class PieceRoomTests: XCTestCase {
    private func wall(_ a: Point2, _ b: Point2, piece: Int = 0) -> ScanSurface {
        var s = ScanSurface(kind: .wall, center: (a + b) / 2, axis: (b - a).normalized, width: a.distance(to: b),
                            height: 2.7, centerY: 1.35, story: 0)
        s.piece = piece
        return s
    }

    /// A 12 × 8 m box (96 m²), its four sides given by `pieces`.
    private func box(pieces: [Int]) -> ScanData {
        var scan = ScanData()
        let c = [Point2(0, 0), Point2(12, 0), Point2(12, 8), Point2(0, 8)]
        for i in 0..<4 { scan.surfaces.append(wall(c[i], c[(i + 1) % 4], piece: pieces[i])) }
        return scan
    }

    func testABigRoomFromOnePartIsARoom() {
        let result = PlanBuilder.build(box(pieces: [0, 0, 0, 0]))
        XCTAssertEqual(result.floors.first?.rooms.count, 1)
    }

    func testABigRoomFromTwoPartsIsNotMade() {
        let result = PlanBuilder.build(box(pieces: [0, 0, 1, 1]))
        let floor = result.floors.first
        XCTAssertEqual(floor?.rooms.count ?? 0, 0)
        XCTAssertTrue(floor?.checks?.contains { $0.kind == "room" } == true)
    }

    func testTurnedAgainstMeasuresTheTurn() {
        let main = box(pieces: [0, 0, 0, 0])
        var piece = ScanData()
        let t = 20 * Double.pi / 180
        func r(_ p: Point2) -> Point2 { Point2(p.x * cos(t) - p.y * sin(t), p.x * sin(t) + p.y * cos(t)) }
        let c = [Point2(0, 0), Point2(5, 0), Point2(5, 4), Point2(0, 4)]
        for i in 0..<4 { piece.surfaces.append(wall(r(c[i]), r(c[(i + 1) % 4]))) }
        XCTAssertEqual(PlanBuilder.turnedAgainst(piece, main), 20, accuracy: 0.5)
        XCTAssertEqual(PlanBuilder.turnedAgainst(main, main), 0, accuracy: 0.01)
    }
}
