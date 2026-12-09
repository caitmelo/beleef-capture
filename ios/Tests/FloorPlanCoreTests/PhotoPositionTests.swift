import XCTest
@testable import FloorPlanCore

/// Stills from a scan's video go under the room the phone was standing in, found from where the
/// camera was on the plan; the AI's label only cross-checks it.
final class PhotoPositionTests: XCTestCase {
    private func floor(_ name: String, level: Int, rooms: [(String, RoomKind, Double, Double, Double, Double)]) -> Floor {
        var f = Floor(name: name, level: level)
        for r in rooms {
            let c = [Point2(r.2, r.3), Point2(r.2 + r.4, r.3), Point2(r.2 + r.4, r.3 + r.5), Point2(r.2, r.3 + r.5)]
            for i in 0..<4 { f.addWall(from: c[i], to: c[(i + 1) % 4], snap: 0.02) }
        }
        var named: [(UUID, String)] = []
        for r in rooms {
            if let id = f.addRoom(at: Point2(r.2 + r.4 / 2, r.3 + r.5 / 2), kind: r.1) { named.append((id, r.0)) }
        }
        for (id, text) in named {
            if let i = f.rooms.firstIndex(where: { $0.id == id }) { f.rooms[i].name = text }
        }
        return f
    }

    /// Kitchen and laundry downstairs; a bedroom upstairs right over the kitchen.
    private var home: [Floor] {
        [floor("Ground", level: 0, rooms: [("Kitchen", .kitchen, 0, 0, 5, 4), ("Laundry", .laundry, 5, 0, 2, 4)]),
         floor("First", level: 1, rooms: [("Bedroom 1", .bedroom, 0, 0, 5, 4)])]
    }

    private func name(_ hit: (floor: Floor, room: Room)?) -> String? { hit?.room.name }

    func testThePhonesHeightPicksTheLevel() {
        let floors = home
        let heights = [0.0, 2.9]
        // Standing in the kitchen, phone at 1.4 m.
        XCTAssertEqual(name(RoomLocator.roomStoodIn(at: Point2(2, 2), height: 1.4, floors: floors, floorHeights: heights)), "Kitchen")
        // Same spot on the plan, one floor up: the bedroom, never the kitchen under it.
        XCTAssertEqual(name(RoomLocator.roomStoodIn(at: Point2(2, 2), height: 4.3, floors: floors, floorHeights: heights)), "Bedroom 1")
        XCTAssertEqual(name(RoomLocator.roomStoodIn(at: Point2(6, 2), height: 1.3, floors: floors, floorHeights: heights)), "Laundry")
    }

    func testOutsideEveryRoomIsNoRoom() {
        let floors = home
        // In the yard, or in the gap of a doorway: nothing, so the room before carries on.
        XCTAssertNil(RoomLocator.roomStoodIn(at: Point2(12, 12), height: 1.4, floors: floors, floorHeights: [0, 2.9]))
    }

    func testWithoutHeightsTheOutlineStillDecides() {
        let floors = [home[0]]
        XCTAssertEqual(name(RoomLocator.roomStoodIn(at: Point2(6, 1), height: nil, floors: floors, floorHeights: [])), "Laundry")
    }

    private func photo(_ file: String, placed: String?, seen: String?) -> ReportPhoto {
        var p = ReportPhoto(fileName: file, time: 1, phase: .start)
        p.placedRoom = placed
        p.seenRoom = seen
        p.seenView = seen == nil ? nil : "wide"
        return p
    }

    func testWhereThePhoneStoodGoesFirstAndTheLabelOnlyCrossChecks() {
        let slots = RoutineAreaKind.allCases.map { PhotoPlacement.Slot(id: $0.rawValue, kind: $0) }
        let candidates = [
            // Taken standing in the kitchen; the AI wasn't sure: stays in the kitchen.
            PhotoPlacement.Candidate(area: "kitchen", photo: photo("k1.jpg", placed: "Kitchen", seen: "Unknown")),
            // Taken in the kitchen, the AI agrees.
            PhotoPlacement.Candidate(area: "kitchen", photo: photo("k2.jpg", placed: "Kitchen", seen: "Kitchen")),
            // Taken in the kitchen but the AI sees a bedroom: left out, never moved upstairs.
            PhotoPlacement.Candidate(area: "kitchen", photo: photo("k3.jpg", placed: "Kitchen", seen: "Bedroom")),
            // Camera-only filming (no position): the AI's label still places it.
            PhotoPlacement.Candidate(area: "kitchen", photo: photo("b1.jpg", placed: nil, seen: "Bedroom 2")),
        ]
        let out = PhotoPlacement.assign(candidates, slots: slots)
        XCTAssertEqual(out["kitchen"]?.map(\.fileName), ["k1.jpg", "k2.jpg"])
        XCTAssertEqual(out["bedrooms"]?.map(\.fileName), ["b1.jpg"])
    }

    func testPlannerTrustsAPlacedStillTheAIWasUnsureOf() {
        let frames = [
            PhotoCandidate(index: 0, time: 0, room: "Kitchen", label: "Unknown", view: "wide", placed: true),
            PhotoCandidate(index: 1, time: 4, room: "Kitchen", label: "Unknown", view: "wide"),
            PhotoCandidate(index: 2, time: 8, room: "Kitchen", label: "Laundry", view: "wide", placed: true),
        ]
        var planner = PhotoPlanner(frames: frames)
        XCTAssertEqual(planner.gallery(room: "Kitchen", want: 3), [0])
    }
}
