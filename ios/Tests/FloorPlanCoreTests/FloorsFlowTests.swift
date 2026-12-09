import XCTest
@testable import FloorPlanCore

/// One walk through a two-storey home: floors start by themselves from the phone's height, each
/// floor is finished at its own pin, and rooms lying over each other at different heights are split.
final class FloorsFlowTests: XCTestCase {
    // MARK: Height trace

    /// Feeds a height trace (two readings a second) and returns the floor the phone was on at each second.
    private func run(_ height: (Double) -> Double, for seconds: Double) -> (tracker: FloorTracker, at: [Int: Int]) {
        var tracker = FloorTracker()
        var at: [Int: Int] = [:]
        var t = 0.0
        while t < seconds {
            _ = tracker.feed(floorHeight: height(t), time: t)
            if t == t.rounded() { at[Int(t)] = tracker.current }
            t += 0.5
        }
        return (tracker, at)
    }

    /// Ground floor walked for two minutes, up a 2.9 m flight in 8 s, the first floor walked for two
    /// minutes, the phone moving about all the time.
    private func twoStoreys(_ t: Double) -> Double {
        let wobble = 0.3 * sin(t * 1.3) + 0.1 * sin(t * 4.1)
        if t < 120 { return wobble }
        if t < 128 { return (t - 120) / 8 * 2.9 + wobble * 0.2 }
        return 2.9 + wobble
    }

    func testTwoStoreyWalkStartsTheFirstFloorByItself() {
        let r = run(twoStoreys, for: 250)
        XCTAssertEqual(r.tracker.levels, [0, 1])
        XCTAssertEqual(r.tracker.name(1), "First floor")
        // Every moment on the ground floor is the ground floor; every moment well after the climb is upstairs.
        for second in stride(from: 0, to: 120, by: 5) { XCTAssertEqual(r.at[second], 0, "at \(second) s") }
        for second in stride(from: 150, to: 250, by: 5) { XCTAssertEqual(r.at[second], 1, "at \(second) s") }
    }

    func testFloorChangeNeedsNoAnswer() {
        var tracker = FloorTracker()
        XCTAssertFalse(tracker.askFirst)
        var t = 0.0
        while t < 250 {
            _ = tracker.feed(floorHeight: twoStoreys(t), time: t)
            t += 0.5
        }
        XCTAssertNil(tracker.pending)
        XCTAssertEqual(tracker.current, 1)
    }

    func testAMezzanineTwoMetresUpIsNotAFloor() {
        let r = run({ t in
            let wobble = 0.15 * sin(t * 1.1)
            if t < 40 { return wobble }
            if t < 46 { return (t - 40) / 6 * 2.0 + wobble * 0.2 }
            return 2.0 + wobble
        }, for: 140)
        XCTAssertEqual(r.tracker.levels, [0])
    }

    func testUndoFoldsTheNewFloorBackAndItIsNotStartedAgain() {
        var tracker = FloorTracker()
        var t = 0.0
        while t < 200 {
            _ = tracker.feed(floorHeight: twoStoreys(t), time: t)
            t += 0.5
            if tracker.current == 1, tracker.levels.count == 2 { tracker.merge(1, into: 0) }
        }
        XCTAssertEqual(tracker.levels, [0])
        XCTAssertEqual(tracker.current, 0)
    }

    // MARK: Where each floor ends

    func testFloorDoneOnlyAfterTheFloorIsWalked() {
        var loop = FloorLoop()
        loop.start(level: 0, at: 0)
        // Standing at the pin straight away is not "done".
        XCTAssertNil(loop.update(level: 0, time: 5, distance: 0.3, climbingUp: false))
        // A minute later but still in the first room: not done either.
        XCTAssertNil(loop.update(level: 0, time: 70, distance: 0.3, climbingUp: false))
        loop.roomSaved(level: 0)
        loop.roomSaved(level: 0)
        XCTAssertNil(loop.update(level: 0, time: 90, distance: 4, climbingUp: false))
        XCTAssertEqual(loop.update(level: 0, time: 95, distance: 0.8, climbingUp: false), .floorDone)
        // Said once.
        XCTAssertNil(loop.update(level: 0, time: 96, distance: 0.5, climbingUp: false))
    }

    func testHeadingUpstairsEarlyIsToldOnceAndNeverBlocked() {
        var loop = FloorLoop()
        loop.start(level: 0, at: 0)
        loop.roomSaved(level: 0)
        XCTAssertEqual(loop.update(level: 0, time: 80, distance: 6, climbingUp: true), .walkBackFirst)
        XCTAssertNil(loop.update(level: 0, time: 81, distance: 6, climbingUp: true))
        // Upstairs is its own floor with its own pin: nothing ever asks to go back down.
        loop.start(level: 1, at: 90)
        XCTAssertNil(loop.update(level: 1, time: 100, distance: 5, climbingUp: false))
    }

    func testClosingTheLoopFirstMeansNoWalkBack() {
        var loop = FloorLoop()
        loop.start(level: 0, at: 0)
        loop.roomSaved(level: 0)
        XCTAssertEqual(loop.update(level: 0, time: 100, distance: 0.5, climbingUp: false), .floorDone)
        XCTAssertNil(loop.update(level: 0, time: 110, distance: 3, climbingUp: true))
    }

    func testFloorStartsMeasuresAcrossTheFloor() {
        var starts = FloorStarts()
        starts.note(level: 0, here: Vec3(1, 1.4, 1))
        XCTAssertEqual(starts.distance(level: 0, here: Vec3(4, 0.2, 5)) ?? -1, 5, accuracy: 1e-9)
        XCTAssertNil(starts.distance(level: 1, here: Vec3(0, 0, 0)))
    }

    // MARK: Rooms over each other

    private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, story: Int = 0, base: Double) -> [ScanSurface] {
        let c = [Point2(x, y), Point2(x + w, y), Point2(x + w, y + h), Point2(x, y + h)]
        return (0..<4).map { i in
            let a = c[i], b = c[(i + 1) % 4]
            return ScanSurface(kind: .wall, center: (a + b) / 2, axis: (b - a).normalized, width: a.distance(to: b),
                               height: 2.7, centerY: base + 1.35, story: story)
        }
    }

    func testRoomsOverEachOtherAtDifferentHeightsAreSplit() {
        var scan = ScanData()
        // Lounge and kitchen downstairs; two bedrooms upstairs over them, all tagged with the ground floor.
        scan.surfaces = box(0, 0, 6, 5, base: 0) + box(6, 0, 4, 5, base: 0.05)
            + box(0, 0, 5, 5, base: 2.95) + box(5, 0, 5, 5, base: 3.0)
        XCTAssertEqual(LevelHeights.splitStacked(&scan), 1)
        XCTAssertEqual(scan.stories, [0, 1])
        for s in scan.surfaces { XCTAssertEqual(s.story, s.centerY > 2.5 ? 1 : 0) }
    }

    func testRoomsSideBySideAtDifferentHeightsStayTogether() {
        var scan = ScanData()
        // A garage 1.5 m down beside the house: not over anything, so not a floor.
        scan.surfaces = box(0, 0, 8, 6, base: 0) + box(8, 0, 6, 6, base: -1.5)
        XCTAssertEqual(LevelHeights.splitStacked(&scan), 0)
        XCTAssertEqual(scan.stories, [0])
    }

    func testSplittingMakesRoomForTheFloorsAbove() {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 6, 5, story: 0, base: 0) + box(0, 0, 6, 5, story: 0, base: 2.9)
            + box(0, 0, 6, 5, story: 1, base: 5.8)
        XCTAssertEqual(LevelHeights.splitStacked(&scan), 1)
        XCTAssertEqual(scan.stories, [0, 1, 2])
        XCTAssertTrue(scan.surfaces.filter { $0.centerY > 7 }.allSatisfy { $0.story == 2 })
    }

    func testPlanFromAScanWithTheClimbMissedHasTwoFloors() {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 8, 6, base: 0) + box(0, 0, 8, 6, base: 2.9)
        scan.trackedLevel = 0
        scan.levelsConfirmed = true
        let result = PlanBuilder.build(scan)
        XCTAssertEqual(result.floors.count, 2)
        XCTAssertTrue(result.floors.allSatisfy { $0.rooms.count == 1 })
    }
}
