import XCTest
@testable import FloorPlanCore

/// Two stretches that both saw the same door (one from each room) are joined on it: the door walls' directions give
/// the turn, the door centres the move, and the two faces of the wall stay a wall's thickness apart.
final class DoorAnchorTests: XCTestCase {
    private func surface(_ kind: ScanSurface.Kind, _ a: Point2, _ b: Point2) -> ScanSurface {
        var s = ScanSurface(kind: kind, center: (a + b) / 2, axis: (b - a).normalized, width: a.distance(to: b),
                            height: kind == .wall ? 2.7 : 2.04, centerY: kind == .wall ? 1.35 : 1.02, story: 0)
        s.confidence = 2
        s.identifier = UUID()
        return s
    }

    private func room(x0: Double, x1: Double, doorsAt ys: [Double], doorX: Double, width: Double = 0.82) -> ScanData {
        var d = ScanData()
        let p = [Point2(x0, 0), Point2(x1, 0), Point2(x1, 3), Point2(x0, 3)]
        d.surfaces = (0..<4).map { surface(.wall, p[$0], p[($0 + 1) % 4]) }
        for y in ys { d.surfaces.append(surface(.door, Point2(doorX, y - width / 2), Point2(doorX, y + width / 2))) }
        return d
    }

    private func stretch(_ d: ScanData) -> RawStretches.Stretch {
        let walls = d.surfaces.filter { $0.kind == .wall }
        return RawStretches.Stretch(data: d, level: 0, part: 0, ids: Set(walls.compactMap(\.identifier)),
                                    wallLength: walls.reduce(0) { $0 + $1.width })
    }

    /// Room A (x 0–4, placed) and room B (x 4.12–8) through a door in the wall between them, B as the scan gave it.
    private func pair(turn degrees: Double, shift: Point2, doorsA: [Double] = [1.5], doorsB: [Double] = [1.5]) -> [RawStretches.Stretch] {
        let a = room(x0: 0, x1: 4, doorsAt: doorsA, doorX: 4)
        let b = room(x0: 4.12, x1: 8, doorsAt: doorsB, doorX: 4.12)
        let off = RawStretches.moved(b, angle: degrees * Double.pi / 180, pivot: Point2(6, 1.5), to: Point2(6, 1.5) + shift)
        return [stretch(a), stretch(off)]
    }

    private func door(_ s: RawStretches.Stretch) -> ScanSurface? { s.data.surfaces.first { $0.kind == .door } }

    func testATurnedAndMovedStretchIsJoinedOnTheDoorTheUserWalkedThrough() {
        var list = pair(turn: 25, shift: Point2(0.5, 0))
        let walk = [Point2(3, 1.5), Point2(4, 1.5), Point2(5, 1.5)]
        let notes = RawStretches.anchorOnDoors(&list, walks: [1: walk])
        XCTAssertEqual(notes.count, 1, "\(notes)")
        guard let d = door(list[1]) else { return XCTFail("door") }
        XCTAssertEqual(d.center.x, 4.12, accuracy: 0.02, "a wall's thickness from the other side")
        XCTAssertEqual(d.center.y, 1.5, accuracy: 0.02)
        XCTAssertLessThan(abs(d.axis.x), 0.01, "square to the first room again")
        // Its far wall is back at x = 8.
        let far = list[1].data.surfaces.filter { $0.kind == .wall }.map { max($0.a.x, $0.b.x) }.max() ?? 0
        XCTAssertEqual(far, 8, accuracy: 0.03)
        XCTAssertEqual(list[1].doorAnchor?.degrees ?? 0, 25, accuracy: 0.5)
        // Without the walk, a door 25° off is not taken for the same door.
        var alone = pair(turn: 25, shift: Point2(0.5, 0))
        XCTAssertTrue(RawStretches.anchorOnDoors(&alone).isEmpty)
    }

    func testASlightlyOffStretchIsJoinedOnItsDoor() {
        var list = pair(turn: 8, shift: Point2(0.3, 0))
        XCTAssertEqual(RawStretches.anchorOnDoors(&list).count, 1)
        guard let d = door(list[1]) else { return XCTFail("door") }
        XCTAssertEqual(d.center.x, 4.12, accuracy: 0.02)
        XCTAssertEqual(d.center.y, 1.5, accuracy: 0.02)
    }

    func testDoorsThatDisagreeAreNotUsed() {
        // Two doors in the wall, and the second stretch's second door 25 cm further along: they disagree.
        var list = pair(turn: 6, shift: Point2(0.2, 0), doorsA: [0.8, 2.2], doorsB: [0.8, 2.45])
        let before = list[1].data.surfaces.map(\.center)
        XCTAssertTrue(RawStretches.anchorOnDoors(&list).isEmpty)
        XCTAssertEqual(list[1].data.surfaces.map(\.center), before, "left as it came")
    }

    func testAStretchTheMeshPlacedIsNeverMoved() {
        var list = pair(turn: 8, shift: Point2(0.3, 0))
        list[1].meshFit = 0.8
        list[0].meshFit = 0.8
        XCTAssertTrue(RawStretches.anchorOnDoors(&list).isEmpty)
    }
}
