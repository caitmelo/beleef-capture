import XCTest
@testable import FloorPlanCore

/// Sizes are measured to the inside face of walls, and after any edit the size on a room, the
/// internal size and the walls drawn all describe the same shape.
final class AccuracyTests: XCTestCase {
    private func pair() -> Floor {
        var f = Floor(name: "Test")
        f.addWall(from: Point2(0, 0), to: Point2(4, 0))
        f.addWall(from: Point2(4, 0), to: Point2(4, 3))
        f.addWall(from: Point2(4, 3), to: Point2(0, 3))
        f.addWall(from: Point2(0, 3), to: Point2(0, 0))
        f.addWall(from: Point2(4, 0), to: Point2(7, 0))
        f.addWall(from: Point2(7, 0), to: Point2(7, 3))
        f.addWall(from: Point2(7, 3), to: Point2(4, 3))
        f.addRoom(at: Point2(2, 1.5), kind: .bedroom)
        f.addRoom(at: Point2(5.5, 1.5), kind: .living)
        return f
    }

    func testInsetMovesEachEdgeByItsOwnDistance() {
        let box = [Point2(0, 0), Point2(4, 0), Point2(4, 3), Point2(0, 3)]
        let all = InsideFace.inset(box, by: [0.05, 0.05, 0.05, 0.05])
        XCTAssertEqual(Geometry.area(all), 3.9 * 2.9, accuracy: 1e-9)
        // Clockwise corners give the same shape.
        XCTAssertEqual(Geometry.area(InsideFace.inset(Array(box.reversed()), by: [0.05, 0.05, 0.05, 0.05])), 3.9 * 2.9, accuracy: 1e-9)
        // Only the right-hand wall has a measured thickness.
        let one = InsideFace.inset(box, by: [0, 0.05, 0, 0])
        XCTAssertEqual(Geometry.area(one), 3.95 * 3, accuracy: 1e-9)
    }

    func testThicknessNeedsBothFaces() {
        let a = Point2(0, 0), b = Point2(4, 0)
        let both = [(a: Point2(0, 0.06), b: Point2(4, 0.06)), (a: Point2(0, -0.06), b: Point2(4, -0.06))]
        XCTAssertEqual(InsideFace.thickness(lineFrom: a, to: b, faces: both) ?? 0, 0.12, accuracy: 1e-9)
        // One face only: the line is that face, so nothing is taken off.
        XCTAssertNil(InsideFace.thickness(lineFrom: a, to: b, faces: [(a: Point2(0, 0), b: Point2(4, 0))]))
        // A wall half a metre away is another wall, not the far face of this one.
        let far = [(a: Point2(0, 0), b: Point2(4, 0)), (a: Point2(0, 0.5), b: Point2(4, 0.5))]
        XCTAssertNil(InsideFace.thickness(lineFrom: a, to: b, faces: far))
    }

    func testRoomsEitherSideOfAMeasuredWallLoseHalfItsThicknessEach() {
        var f = pair()
        let shared = f.walls.first { w in
            guard case let (p, q)? = f.ends(of: w) else { return false }
            return abs(p.x - 4) < 1e-9 && abs(q.x - 4) < 1e-9
        }!
        let i = f.walls.firstIndex { $0.id == shared.id }!
        f.walls[i].scanThickness = 0.1
        let bed = f.rooms.first { $0.kind == .bedroom }!
        let living = f.rooms.first { $0.kind == .living }!
        XCTAssertEqual(f.area(of: bed), 3.95 * 3, accuracy: 1e-9)
        XCTAssertEqual(f.area(of: living), 2.95 * 3, accuracy: 1e-9)
        XCTAssertEqual(f.size(of: bed)!.length, 3.95, accuracy: 1e-9)
        XCTAssertEqual(f.internalArea, 3.95 * 3 + 2.95 * 3, accuracy: 1e-9)
        // Typing a size sets the inside size.
        XCTAssertTrue(f.setRoomSize(bed.id, length: 4.5, width: nil))
        XCTAssertEqual(f.size(of: f.rooms.first { $0.id == bed.id }!)!.length, 4.5, accuracy: 0.011)
    }

    /// Every room's outline is made of walls that are on the plan, its printed size is that outline's
    /// size, and the internal size is the sum of the indoor rooms.
    private func assertConsistent(_ f: Floor, _ note: String, file: StaticString = #filePath, line: UInt = #line) {
        var indoor = 0.0
        for room in f.rooms {
            let ids = room.vertexIDs
            XCTAssertGreaterThanOrEqual(ids.count, 3, note, file: file, line: line)
            if !room.isSection {
                for k in ids.indices {
                    let a = ids[k], b = ids[(k + 1) % ids.count]
                    let drawn = f.walls.contains { ($0.start == a && $0.end == b) || ($0.start == b && $0.end == a) }
                    XCTAssertTrue(drawn, "\(note): \(room.name) has an edge with no wall", file: file, line: line)
                }
            }
            let inside = f.insidePolygon(of: room)
            XCTAssertEqual(f.area(of: room), Geometry.area(inside), accuracy: 1e-9, note, file: file, line: line)
            if let s = f.size(of: room), let e = Geometry.orientedExtents(inside) {
                XCTAssertEqual(s.length, e.length, accuracy: 0.06, note, file: file, line: line)
                XCTAssertEqual(s.width, e.width, accuracy: 0.06, note, file: file, line: line)
            }
            if !room.kind.isExternal && !(room.isSection && room.kind == .other) && !room.isVoid && !room.isHiddenOnPlan {
                indoor += f.area(of: room)
            }
        }
        XCTAssertEqual(f.internalArea, indoor, accuracy: 1e-6, note, file: file, line: line)
        XCTAssertTrue(f.integrityProblems().isEmpty, note, file: file, line: line)
    }

    func testNumbersAgreeWithTheDrawingAfterEveryKindOfEdit() {
        var f = pair()
        assertConsistent(f, "start")

        // Resize by typing a size.
        let bed = f.rooms.first { $0.kind == .bedroom }!
        XCTAssertTrue(f.setRoomSize(bed.id, length: 4.4, width: 3.2))
        assertConsistent(f, "resize")

        // Move a wall by typing its length.
        if let top = f.walls.max(by: { f.length(of: $0) < f.length(of: $1) }) {
            _ = f.setLength(ofWall: top.id, to: f.length(of: top) + 0.5)
            assertConsistent(f, "wall length")
        }

        // Split, then merge back.
        let living = f.rooms.first { $0.kind == .living }!
        let totalBefore = f.internalArea
        if let made = f.splitRoomAcross(living.id) {
            assertConsistent(f, "split")
            XCTAssertEqual(f.internalArea, totalBefore, accuracy: 1e-6)
            XCTAssertTrue(f.removeDivider(made.divider))
            assertConsistent(f, "merge")
            XCTAssertEqual(f.internalArea, totalBefore, accuracy: 1e-6)
        }

        // Add a hand-drawn section beside the house: the internal size does not change.
        let before = f.internalArea
        _ = f.addSection(from: Point2(10, 0), to: Point2(13, 3), name: "Garage")
        assertConsistent(f, "section")
        XCTAssertEqual(f.internalArea, before, accuracy: 1e-6)

        // Delete the wall between the two rooms: one room, whose size is the whole outline.
        if let between = f.walls.first(where: { w in
            guard !w.isDivider, case let (p, q)? = f.ends(of: w) else { return false }
            let shared = f.rooms.filter { r in !r.isSection && r.vertexIDs.contains(w.start) && r.vertexIDs.contains(w.end) }
            return shared.count == 2 && abs(p.x - q.x) < 1e-6
        }) {
            let sum = f.rooms.filter { !$0.isSection }.reduce(0) { $0 + f.area(of: $1) }
            f.deleteWall(between.id)
            assertConsistent(f, "delete wall")
            XCTAssertEqual(f.rooms.filter { !$0.isSection }.count, 1)
            XCTAssertEqual(f.internalArea, sum, accuracy: 1e-6)
        }
    }

    func testWallLengthsAreWrittenInOnePlace() {
        XCTAssertEqual(PlanNumbers.wallLength(3.416, units: .metric), "3.42 m")
        XCTAssertEqual(PlanNumbers.wallLength(3.048, units: .imperial), "10'0\"")
    }

    // MARK: The sheet

    func testABlockIsShrunkClearOfWhatIsInItsWay() {
        let page = SheetFit.Box(x: 0, y: 0, w: 1000, h: 700)
        let plan = SheetFit.Box(x: 100, y: 100, w: 800, h: 500)
        // A logo in the top right corner of the plan's block.
        let logo = SheetFit.Box(x: 780, y: 90, w: 150, h: 80)
        let cleared = SheetFit.keepClear(plan, of: [logo], inside: page)
        XCTAssertFalse(SheetFit.overlap(cleared, logo))
        XCTAssertTrue(SheetFit.contains(page, cleared))
        XCTAssertGreaterThan(cleared.w * cleared.h, 800 * 500 * 0.7)
        // A block hanging off the page is brought inside it.
        let off = SheetFit.keepClear(SheetFit.Box(x: -50, y: 600, w: 300, h: 300), of: [], inside: page)
        XCTAssertTrue(SheetFit.contains(page, off))
        // Nothing in the way: unchanged.
        XCTAssertEqual(SheetFit.keepClear(plan, of: [], inside: page), plan)
    }

    func testSmallRoomsGetTheShortNamesPlansUse() {
        XCTAssertEqual(RoomAbbreviations.short(for: "Linen"), "LIN")
        XCTAssertEqual(RoomAbbreviations.short(for: "Walk-in robe"), "WIR")
        XCTAssertEqual(RoomAbbreviations.short(for: "Butler's Pantry"), "BP")
        XCTAssertEqual(RoomAbbreviations.short(for: "Pantry"), "PTY")
        XCTAssertEqual(RoomAbbreviations.short(for: "Laundry"), "L'DRY")
        XCTAssertEqual(RoomAbbreviations.short(for: "Bedroom 2"), "BED 2")
        XCTAssertEqual(RoomAbbreviations.short(for: "Ensuite 2"), "ENS 2")
        XCTAssertNil(RoomAbbreviations.short(for: "WC"))
        XCTAssertNil(RoomAbbreviations.short(for: "Sauna"))
    }

    // MARK: Shapes from the scan

    private func walk(_ corners: [Point2], steps: Int = 20) -> [Point2] {
        var out: [Point2] = []
        for i in 1..<corners.count {
            for k in 0...steps where !(i > 1 && k == 0) {
                let t = Double(k) / Double(steps)
                out.append(corners[i - 1] + (corners[i] - corners[i - 1]) * t)
            }
        }
        return out
    }

    func testStairsAreReadFromTheWalkUpThem() {
        XCTAssertEqual(StairShape.classify(walk([Point2(0, 0), Point2(3, 0.2)])).kind, .straight)
        let l = StairShape.classify(walk([Point2(0, 0), Point2(2, 0), Point2(2, 2)]))
        XCTAssertEqual(l.kind, .lShape)
        XCTAssertEqual(l.legs.count, 2)
        XCTAssertEqual(l.legs[0].direction.x, 1, accuracy: 0.05)
        XCTAssertEqual(l.legs[1].direction.y, 1, accuracy: 0.05)
        let u = StairShape.classify(walk([Point2(0, 0), Point2(2, 0), Point2(2, 1), Point2(0, 1)]))
        XCTAssertEqual(u.kind, .uShape)
        XCTAssertEqual(u.legs.count, 3)
        var circle: [Point2] = []
        for t in 0..<80 { circle.append(Point2(cos(Double(t) / 10), sin(Double(t) / 10))) }
        XCTAssertEqual(StairShape.classify(circle).kind, .spiral)
    }

    func testAFreeStandingPostIsAColumnNotARoom() {
        var f = Floor(name: "Ground")
        let room = [Point2(0, 0), Point2(5, 0), Point2(5, 4), Point2(0, 4)]
        for i in room.indices { _ = f.addWall(from: room[i], to: room[(i + 1) % 4], snap: 0.01) }
        let post = [Point2(2, 2), Point2(2.4, 2), Point2(2.4, 2.4), Point2(2, 2.4)]
        for i in post.indices { _ = f.addWall(from: post[i], to: post[(i + 1) % 4], snap: 0.01) }
        XCTAssertEqual(f.replaceTinyLoopsWithColumns(), 1)
        XCTAssertEqual(f.walls.count, 4)
        XCTAssertEqual(f.icons.filter { $0.symbol == "column.square" }.count, 1)
        // A small room joined to the house (a WC) is left alone.
        var g = Floor(name: "Ground")
        for i in room.indices { _ = g.addWall(from: room[i], to: room[(i + 1) % 4], snap: 0.01) }
        _ = g.addWall(from: Point2(0.5, 0), to: Point2(0.5, 0.5), snap: 0.01)
        _ = g.addWall(from: Point2(0.5, 0.5), to: Point2(0, 0.5), snap: 0.01)
        XCTAssertEqual(g.replaceTinyLoopsWithColumns(), 0)
    }

    func testTheSameRoomScannedTwiceIsNotDrawnTwice() {
        XCTAssertEqual(PolygonOverlap.share([Point2(0, 0), Point2(4, 0), Point2(4, 3), Point2(0, 3)],
                                            [Point2(0.1, 0.1), Point2(4.1, 0.1), Point2(4.1, 3.1), Point2(0.1, 3.1)]), 1, accuracy: 0.1)
        XCTAssertEqual(PolygonOverlap.share([Point2(0, 0), Point2(4, 0), Point2(4, 3), Point2(0, 3)],
                                            [Point2(4, 0), Point2(8, 0), Point2(8, 3), Point2(4, 3)]), 0, accuracy: 0.05)
        var plan = Floor(name: "Ground")
        let a = [Point2(0, 0), Point2(4, 0), Point2(4, 3), Point2(0, 3)]
        for i in a.indices { _ = plan.addWall(from: a[i], to: a[(i + 1) % 4], snap: 0.01) }
        _ = plan.addRoom(at: Point2(2, 1.5), kind: .bedroom)
        var piece = Floor(name: "Piece")
        let b = [Point2(0.08, 0.06), Point2(4.08, 0.06), Point2(4.08, 3.06), Point2(0.08, 3.06)]
        for i in b.indices { _ = piece.addWall(from: b[i], to: b[(i + 1) % 4], snap: 0.01) }
        _ = piece.addRoom(at: Point2(2, 1.5), kind: .bedroom)
        XCTAssertEqual(plan.repeatedRooms(in: piece, angle: 0, offset: .zero).count, 1)
        let walls = plan.walls.count
        plan.merge(piece, angle: 0, offset: .zero)
        XCTAssertEqual(plan.walls.count, walls)
        XCTAssertEqual(plan.rooms.count, 1)
    }

    // MARK: Doors

    func testADoorOpensIntoTheRoomNotTheHall() {
        // A hall along the bottom (6 x 1.2) with a bedroom above it (6 x 3), a door in the shared wall near the left corner.
        var f = Floor(name: "Ground")
        let hall = [Point2(0, 0), Point2(6, 0), Point2(6, 1.2), Point2(0, 1.2)]
        for i in hall.indices { _ = f.addWall(from: hall[i], to: hall[(i + 1) % 4], snap: 0.01) }
        _ = f.addWall(from: Point2(6, 1.2), to: Point2(6, 4.2), snap: 0.01)
        _ = f.addWall(from: Point2(6, 4.2), to: Point2(0, 4.2), snap: 0.01)
        _ = f.addWall(from: Point2(0, 4.2), to: Point2(0, 1.2), snap: 0.01)
        let hallID = f.addRoom(at: Point2(3, 0.6), kind: .hallway)
        let bedID = f.addRoom(at: Point2(3, 2.7), kind: .bedroom)
        XCTAssertNotNil(hallID)
        XCTAssertNotNil(bedID)
        let shared = f.walls.first { w in
            guard case let (p, q)? = f.ends(of: w) else { return false }
            return abs(p.y - 1.2) < 1e-9 && abs(q.y - 1.2) < 1e-9
        }!
        let (a, b) = f.ends(of: shared)!
        // 0.6 m from whichever end is at x = 0.
        let offset = a.x < b.x ? 0.6 : 6 - 0.6
        let door = Opening(wallID: shared.id, kind: .door, offset: offset, width: 0.82)
        let guess = f.likelySwing(of: door)!
        // Whichever way the wall runs, the door must end up opening towards the bedroom (y > 1.2).
        let d = (b - a).normalized
        var n = d.perpendicular
        if guess.flipSide { n = -n }
        XCTAssertGreaterThan(n.y, 0.9)
        // Hinged at the end nearer the corner at x = 0.
        let hingeX = guess.hingeAtEnd ? (a + d * (offset + 0.41)).x : (a + d * (offset - 0.41)).x
        XCTAssertLessThan(hingeX, 0.6)
    }
}
