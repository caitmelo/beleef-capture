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

    // MARK: Long and big captures are cut at a good moment, never partway along a wall

    private let still = CutMoment(turned: 0, atCorner: false)

    func testABigCaptureIsNotCutWhileThePhoneWalksAlongAWall() {
        var w = StretchWatch()
        _ = w.check(camera: Point2(0.5, 1), doors: [], room: (min: Point2(0, 0), max: Point2(3, 6)), seconds: 25, moment: still)
        // Walked 8.5 m along the wall, facing it: due, but not cut there.
        XCTAssertEqual(w.check(camera: Point2(9, 1), doors: [], room: (min: Point2(0, 0), max: Point2(12, 6)), seconds: 60, moment: still), .keepGoing)
        XCTAssertEqual(w.dueSince, 60)
        // Walls past 9 m: still not cut partway along.
        XCTAssertEqual(w.check(camera: Point2(12, 1), doors: [], room: (min: Point2(0, 0), max: Point2(15, 6)), seconds: 70, moment: still), .keepGoing)
        // At the corner: cut.
        XCTAssertEqual(w.check(camera: Point2(17.5, 1), doors: [], room: (min: Point2(0, 0), max: Point2(18.5, 6)), seconds: 80,
                               moment: CutMoment(turned: 0, atCorner: true)), .big)
    }

    func testADueCaptureIsCutWhenThePhoneTurnsOrByADoor() {
        var w = StretchWatch()
        _ = w.check(camera: Point2(0, 1), doors: [], room: nil, seconds: 25, moment: still)
        XCTAssertEqual(w.check(camera: Point2(9, 1), doors: [], room: nil, seconds: 40, moment: CutMoment(turned: 40, atCorner: false)), .keepGoing)
        XCTAssertEqual(w.check(camera: Point2(9, 1), doors: [], room: nil, seconds: 41, moment: CutMoment(turned: 90, atCorner: false)), .big)
        var v = StretchWatch()
        XCTAssertEqual(v.check(camera: Point2(1, 1), doors: [Point2(5, 5)], room: room, seconds: 181, moment: still), .keepGoing)
        XCTAssertEqual(v.check(camera: Point2(4.5, 4.5), doors: [Point2(5, 5)], room: room, seconds: 185, moment: still), .long)
    }

    func testPastTheHardLimitsACaptureIsCutWhereverThePhoneIs() {
        var w = StretchWatch()
        XCTAssertEqual(w.check(camera: Point2(1, 1), doors: [], room: room, seconds: StretchWatch.hardSeconds + 1, moment: still), .long)
        var v = StretchWatch()
        _ = v.check(camera: Point2(0, 1), doors: [], room: nil, seconds: 25, moment: still)
        XCTAssertEqual(v.check(camera: Point2(20.5, 1), doors: [], room: nil, seconds: 120, moment: still), .big)
        var u = StretchWatch()
        XCTAssertEqual(u.check(camera: Point2(1, 1), doors: [], room: (min: Point2(0, 0), max: Point2(21, 6)), seconds: 40, moment: still), .big)
    }

    /// An 18.5 m open office walked along its long wall from one end: the capture is not cut until the far corner.
    func testAnOfficeWalkIsCutOnlyAtTheFarCorner() {
        var watch = StretchWatch(), gate = CutGate(), turn = TurnWatch()
        var cutAt: (x: Double, cut: StretchWatch.Cut)?
        var t = 0.0, x = 0.5
        while x <= 18, cutAt == nil {
            // The scanner has seen the wall about 3 m ahead of the phone; the far end wall once it is in view.
            let reach = min(x + 3, 18.5)
            var walls = [(a: Point2(0, 0), b: Point2(reach, 0)), (a: Point2(0, 0), b: Point2(0, 6)), (a: Point2(0, 6), b: Point2(reach, 6))]
            if reach >= 18.5 { walls.append((a: Point2(18.5, 0), b: Point2(18.5, 6))) }
            let corners = CutMoment.corners(of: walls)
            let camera = Point2(x, 1)
            let box = (min: Point2(0, 0), max: Point2(reach, 6))
            let moment = CutMoment(turned: turn.note(heading: -90 + sin(t) * 10, now: t), atCorner: CutMoment.atCorner(camera, corners: corners))
            let cut = watch.check(camera: camera, doors: [], room: box, seconds: 20 + t, moment: moment)
            if cut != .keepGoing, gate.allows(now: 20 + t, room: box, camera: camera) { cutAt = (x, cut) }
            t += 0.1
            x += 0.05
        }
        guard let cutAt = cutAt else { return XCTFail("cut at the far end") }
        XCTAssertEqual(cutAt.cut, .big)
        XCTAssertGreaterThan(cutAt.x, 16.5, "never partway along the wall")
    }

    func testTurnWatchMeasuresANetTurn() {
        var w = TurnWatch()
        XCTAssertEqual(w.note(heading: 0, now: 0), 0)
        _ = w.note(heading: 45, now: 1)
        XCTAssertEqual(w.note(heading: 90, now: 2), 90, accuracy: 1e-9)
        // Older than the window: forgotten.
        XCTAssertEqual(w.note(heading: 90, now: 6), 0, accuracy: 1e-9)
        // Across ±180°: 20°, not 340°.
        var v = TurnWatch()
        _ = v.note(heading: 170, now: 0)
        XCTAssertEqual(v.note(heading: -170, now: 0.5), 20, accuracy: 1e-9)
        // A sweep across a wall and back is no turn; a phone pointed at the floor gives no heading.
        var u = TurnWatch()
        _ = u.note(heading: 0, now: 0)
        _ = u.note(heading: 40, now: 1)
        _ = u.note(heading: nil, now: 1.5)
        XCTAssertEqual(u.note(heading: 0, now: 2), 0, accuracy: 1e-9)
    }

    func testCornersAreWhereWallsMeetNotWhereOneCarriesOn() {
        let l = CutMoment.corners(of: [(a: Point2(0, 0), b: Point2(5, 0)), (a: Point2(5.2, 0.1), b: Point2(5.2, 4))])
        XCTAssertEqual(l.count, 1)
        XCTAssertTrue(CutMoment.atCorner(Point2(4, 1), corners: l))
        XCTAssertFalse(CutMoment.atCorner(Point2(2, 1), corners: l))
        XCTAssertTrue(CutMoment.corners(of: [(a: Point2(0, 0), b: Point2(5, 0)), (a: Point2(5.1, 0), b: Point2(9, 0.1))]).isEmpty)
    }

    func testABlipOfWeakTrackingIsNotARest() {
        XCTAssertEqual(TrackingRest.seconds(.motionOrPlainWall, fragile: false), 2.5)
        XCTAssertEqual(TrackingRest.seconds(.other, fragile: false), 1.5)
        XCTAssertEqual(TrackingRest.seconds(.relocalizing, fragile: false), 0.4)
        XCTAssertEqual(TrackingRest.seconds(.motionOrPlainWall, fragile: true), 0.4, "on the stairs, as before")
    }
}
