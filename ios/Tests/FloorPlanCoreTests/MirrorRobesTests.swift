import XCTest
@testable import FloorPlanCore

/// Mirrored robe doors read as a door to nowhere (8 Short St's second bedroom).
final class MirrorRobesTests: XCTestCase {
    /// A 3 × 4 m room with a 1.8 m door in its bottom wall (y = 4), and a 2 × 4 m room beside it on the left.
    private func room(kind: RoomKind = .other) -> Floor {
        var f = Floor(name: "First Floor", level: 1)
        let pts = [Point2(0, 0), Point2(3, 0), Point2(3, 4), Point2(0, 4)]
        for i in 0..<4 { _ = f.addWall(from: pts[i], to: pts[(i + 1) % 4], snap: 0.05) }
        f.adoptNewRooms()
        if let k = f.rooms.indices.first { f.rooms[k].kind = kind; f.rooms[k].name = "" }
        if let w = f.walls.first(where: { w in
            guard case let (a, b)? = f.ends(of: w) else { return false }
            return abs(a.y - 4) < 0.01 && abs(b.y - 4) < 0.01
        }), case let (a, _)? = f.ends(of: w) {
            f.openings.append(Opening(wallID: w.id, kind: .door, offset: abs(1.5 - a.x), width: 1.8))
        }
        return f
    }

    /// Glass just past the bottom wall, and no floor: what the LiDAR sees of a mirror.
    private let mirror: (Point2) -> UInt8 = { p in p.y > 4 && p.y < 4.7 ? MeshGrid.glass : 0 }
    /// A balcony past the bottom wall: floor seen through the glass door.
    private let balcony: (Point2) -> UInt8 = { p in p.y > 4 && p.y < 6 ? MeshGrid.floor | (p.y < 4.2 ? MeshGrid.glass : 0) : 0 }

    func testTheRuleNeedsAWideDoorAndNoWayOut() {
        let glass = MirrorRobes.Beyond(glass: 0.8, floor: 0)
        XCTAssertTrue(MirrorRobes.isMirror(width: 1.8, roomKind: .living, beyond: glass))
        XCTAssertFalse(MirrorRobes.isMirror(width: 0.82, roomKind: .living, beyond: glass), "a plain door")
        XCTAssertFalse(MirrorRobes.isMirror(width: 1.8, roomKind: .bathroom, beyond: glass), "a shower screen")
        XCTAssertFalse(MirrorRobes.isMirror(width: 1.8, roomKind: .living, beyond: MirrorRobes.Beyond(glass: 0.8, floor: 0.6)), "a balcony")
        XCTAssertFalse(MirrorRobes.isMirror(width: 1.8, roomKind: .living, beyond: MirrorRobes.Beyond(glass: 0, floor: 0)), "nothing past it")
        XCTAssertFalse(MirrorRobes.isMirror(width: 1.8, roomKind: .living, beyond: nil), "no mesh, nothing mirrored")
        XCTAssertTrue(MirrorRobes.isMirror(width: 1.8, roomKind: .bedroom, beyond: nil, reflected: 2), "the room seen again past it")
    }

    func testMirroredDoorsBecomeRobeDoorsWithTheRobeBehind() {
        var f = room(kind: .living)
        let notes = f.mirrorRobes(flags: mirror)
        XCTAssertEqual(notes.count, 1)
        guard let bir = f.rooms.first(where: { $0.name == "BIR" }) else { return XCTFail("robe drawn: \(f.rooms.map(\.name))") }
        XCTAssertEqual(bir.kind, .storage)
        XCTAssertEqual(f.area(of: bir), 1.8 * 0.6, accuracy: 0.15)
        XCTAssertTrue(Geometry.contains(f.polygon(of: bir), Point2(1.5, 4.3)), "behind the doors")
        guard let bed = f.rooms.first(where: { Geometry.contains(f.polygon(of: $0), Point2(1.5, 2)) }) else { return XCTFail("room") }
        XCTAssertEqual(bed.kind, .bedroom)
        XCTAssertTrue(bed.name.hasPrefix("Bed"), bed.name)
        let doors = f.openings.filter { $0.width > 1.5 }
        XCTAssertEqual(doors.count, 1)
        XCTAssertEqual(doors.first?.kind, .slidingDoor)
        if let d = doors.first { XCTAssertEqual(f.rooms(besideWall: d.wallID).count, 2, "robe doors between the room and its robe") }
    }

    func testARealDoorOutIsLeftAlone() {
        var f = room(kind: .living)
        let before = f
        XCTAssertTrue(f.mirrorRobes(flags: balcony).isEmpty)
        XCTAssertTrue(f.mirrorRobes(flags: { _ in 0 }).isEmpty)
        XCTAssertTrue(f.mirrorRobes(flags: nil).isEmpty)
        XCTAssertEqual(f, before)
    }

    func testAUserNameIsKept() {
        var f = room(kind: .study)
        if let k = f.rooms.indices.first { f.rooms[k].name = "Music room" }
        XCTAssertEqual(f.mirrorRobes(flags: mirror).count, 1)
        XCTAssertTrue(f.rooms.contains { $0.name == "Music room" && $0.kind == .study })
    }

    func testItemsSeenInTheMirrorGo() {
        var f = room(kind: .bedroom)
        f.icons.append(PlacedIcon(symbol: "bed.double.fill", position: Point2(1.5, 2.6), width: 1.6, depth: 2))
        f.icons.append(PlacedIcon(symbol: "table.furniture.fill", position: Point2(0.4, 3.5), width: 0.5, depth: 0.5))
        // The same two, mirrored across the bottom wall.
        f.icons.append(PlacedIcon(symbol: "bed.double.fill", position: Point2(1.5, 5.4), width: 1.6, depth: 2))
        f.icons.append(PlacedIcon(symbol: "table.furniture.fill", position: Point2(0.4, 4.5), width: 0.5, depth: 0.5))
        XCTAssertEqual(f.mirrorRobes(flags: nil).count, 1)
        XCTAssertEqual(f.icons.count, 2, "the reflections go")
        XCTAssertFalse(f.icons.contains { $0.position.y > 4 })
    }

    func testTheTapCardOffersAMirrorForAWideDoorUpstairs() {
        let door = LiveThing(id: UUID(), kind: .door, category: "door", x: 0, y: 1, z: 0, width: 1.8, height: 2.4, depth: 0.1)
        let up = TapName.choices(for: .thing(door), room: nil, noWayOut: true)
        XCTAssertEqual(Array(up.choices.prefix(2)), ["Mirrored robe doors", "Mirror"])
        let down = TapName.choices(for: .thing(door), room: nil, noWayOut: false)
        XCTAssertFalse(down.choices.contains("Mirror"))
        var narrow = door
        narrow.width = 0.82
        XCTAssertFalse(TapName.choices(for: .thing(narrow), room: nil, noWayOut: true).choices.contains("Mirror"))
        XCTAssertEqual(TapName.stored("Mirrored robe doors", for: .thing(door)), .label("Mirror wardrobe"))
        XCTAssertEqual(TapName.stored("Mirror", for: .thing(door)), .label("Mirror"))
    }

    /// 8 Short St: the second bedroom's mirrored robe doors came out as a 1.8 m door in the outside wall
    /// upstairs, and the room was called Living. It is a bedroom with its robe.
    func testShortStBed2IsABedroomWithItsRobe() throws {
        let run = try FaithfulPlanTests.pipeline("ShortSt", commercial: false)
        guard let first = run.project.floors.first(where: { $0.level == 1 }) else { return XCTFail("first floor") }
        let names = first.rooms.map { "\($0.name) [\($0.kind.rawValue)]" }.joined(separator: ", ")
        FaithfulPlanTests.emit("8 Short St first floor rooms: " + names)
        let beds = first.rooms.filter { $0.kind == .bedroom && !$0.isSection }
        XCTAssertEqual(beds.count, 2, names)
        XCTAssertTrue(beds.contains { $0.name == "Bed 2" }, names)
        XCTAssertFalse(first.rooms.contains { $0.kind == .living }, "no living room upstairs: \(names)")
        // The wide door is robe doors between Bed 2 and its robe, not a door out.
        let wide = first.openings.filter { $0.width > 1.7 && $0.width < 1.95 }
        let robeDoors = wide.filter { o in
            let sides = first.rooms(besideWall: o.wallID)
            return sides.contains { $0.kind == .bedroom } && sides.contains { $0.kind == .storage || $0.kind == .wir }
        }
        XCTAssertEqual(robeDoors.count, 1, "robe doors: \(wide.map { "\($0.kind) \($0.width)" })")
        XCTAssertTrue(robeDoors.allSatisfy { $0.kind == .slidingDoor })
    }
}
