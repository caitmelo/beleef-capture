import XCTest
@testable import FloorPlanCore

final class StretchRulesTests: XCTestCase {
    private let room = (min: Point2(0, 0), max: Point2(4, 4))

    func testARoomIsNeverCutInItsFirstSeconds() {
        var w = StretchWatch()
        XCTAssertEqual(w.check(camera: Point2(9, 9), doors: [], room: room, seconds: 5), .keepGoing)
    }

    func testWalkingOutThroughADoorEndsTheRoom() {
        var w = StretchWatch()
        let door = Point2(4, 2)
        XCTAssertEqual(w.check(camera: Point2(2, 2), doors: [door], room: room, seconds: 30), .keepGoing)
        XCTAssertEqual(w.check(camera: Point2(3.9, 2), doors: [door], room: room, seconds: 31), .keepGoing)
        XCTAssertEqual(w.check(camera: Point2(5.5, 2), doors: [door], room: room, seconds: 33), .leftThroughDoor)
    }

    func testStandingByADoorInsideTheRoomDoesNotEndIt() {
        var w = StretchWatch()
        let door = Point2(4, 2)
        _ = w.check(camera: Point2(3.9, 2), doors: [door], room: room, seconds: 30)
        XCTAssertEqual(w.check(camera: Point2(2, 2), doors: [door], room: room, seconds: 32), .keepGoing)
    }

    func testLongAndBigCapturesEnd() {
        var w = StretchWatch()
        XCTAssertEqual(w.check(camera: Point2(1, 1), doors: [], room: nil, seconds: 181), .long)
        var v = StretchWatch()
        _ = v.check(camera: Point2(0, 0), doors: [], room: nil, seconds: 25)
        XCTAssertEqual(v.check(camera: Point2(8.5, 0), doors: [], room: nil, seconds: 60), .big)
    }

    func testEachCueShowsAtMostTwiceARoomAndOneAtATime() {
        var b = CueBudget()
        XCTAssertEqual(b.next(wanted: .dark, now: 0), .dark)
        // Held while it is up, even if another cue is wanted.
        XCTAssertEqual(b.next(wanted: .glass, now: 1), .dark)
        XCTAssertEqual(b.next(wanted: .dark, now: 5), .dark)
        XCTAssertNil(b.next(wanted: .dark, now: 10))
        XCTAssertEqual(b.next(wanted: .glass, now: 15), .glass)
        b.newRoom()
        XCTAssertEqual(b.next(wanted: .dark, now: 20), .dark)
    }

    func testOpenEndsArePairedIntoMissingWalls() {
        let lines = CoverageGaps.lines(loose: [Point2(0, 0), Point2(10, 10), Point2(0, 3)],
                                       walls: [(Point2(10, 7), Point2(10, 10))])
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines.contains(CoverageGaps.Line(a: Point2(0, 0), b: Point2(0, 3))))
        // The end with no partner carries its wall on by 80 cm.
        XCTAssertTrue(lines.contains { $0.a == Point2(10, 10) && abs($0.b.y - 10.8) < 1e-9 })
    }

    func testFinishLine() {
        XCTAssertNil(CoverageGaps.finishLine(count: 0, near: nil))
        XCTAssertEqual(CoverageGaps.finishLine(count: 2, near: "the kitchen"), "2 walls not scanned near the kitchen — scan them or finish anyway")
        XCTAssertEqual(CoverageGaps.finishLine(count: 1, near: nil), "1 wall not scanned — scan them or finish anyway")
    }

    // MARK: Windows and repeated cuts

    func testAWindowIsNeverADoorway() {
        let door = DoorwayCandidate(centre: Point2(4, 2), bottom: 0.0, height: 2.04)
        // An opening that starts at sill height: a window the scanner called an opening.
        let sill = DoorwayCandidate(centre: Point2(0, 2), bottom: 0.9, height: 1.2)
        // Tall but right where a window was found: a glass door or big window, not a way out.
        let byGlass = DoorwayCandidate(centre: Point2(2, 4), bottom: 0.05, height: 2.1)
        let ways = StretchWatch.doorways([door, sill, byGlass], windows: [Point2(2.2, 4)], floor: 0)
        XCTAssertEqual(ways, [Point2(4, 2)])
    }

    func testStandingByAWindowDoesNotEndTheRoom() {
        var w = StretchWatch()
        let ways = StretchWatch.doorways([DoorwayCandidate(centre: Point2(4, 2), bottom: 1.0, height: 1.2)], windows: [], floor: 0)
        _ = w.check(camera: Point2(3.9, 2), doors: ways, room: room, seconds: 30)
        XCTAssertEqual(w.check(camera: Point2(5.5, 2), doors: ways, room: room, seconds: 33), .keepGoing)
    }

    func testCutsAreAMinuteApartAndNeverTwiceInOneRoom() {
        var gate = CutGate()
        let kitchen = (min: Point2(0, 0), max: Point2(4, 4))
        XCTAssertTrue(gate.allows(now: 100, room: kitchen, camera: Point2(5, 2)))
        gate.record(now: 100, room: kitchen)
        // Too soon after the last cut, wherever the phone is.
        XCTAssertFalse(gate.allows(now: 130, room: (min: Point2(5, 0), max: Point2(9, 4)), camera: Point2(10, 2)))
        // Back in the kitchen: never cut there twice.
        XCTAssertFalse(gate.allows(now: 200, room: (min: Point2(5, 0), max: Point2(9, 4)), camera: Point2(2, 2)))
        // The new capture is the kitchen again (the same box): not a new room.
        XCTAssertFalse(gate.allows(now: 200, room: (min: Point2(0.2, 0.1), max: Point2(3.9, 4)), camera: Point2(6, 2)))
        // A different room, a minute on: fine.
        XCTAssertTrue(gate.allows(now: 200, room: (min: Point2(5, 0), max: Point2(9, 4)), camera: Point2(10, 2)))
    }

    func testAScrapOfWallIsNotARoomToLeave() {
        var w = StretchWatch()
        let door = Point2(1, 0.5)
        let scrap = (min: Point2(0, 0), max: Point2(1, 1))
        _ = w.check(camera: Point2(1, 0.6), doors: [door], room: scrap, seconds: 30)
        XCTAssertEqual(w.check(camera: Point2(3, 3), doors: [door], room: scrap, seconds: 33), .keepGoing)
    }
}
