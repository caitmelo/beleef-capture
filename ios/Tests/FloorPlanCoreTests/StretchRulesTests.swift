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
}
