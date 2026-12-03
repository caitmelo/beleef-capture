import XCTest
@testable import FloorPlanCore

final class FloorFusionTests: XCTestCase {
    /// Feeds a steady stretch at one height and returns the last time used.
    private func hold(_ fusion: inout HeightFusion, _ tracker: inout FloorTracker, ar: Double, baro: Double?, from: Double, seconds: Double) -> [FloorTracker.Event] {
        var events: [FloorTracker.Event] = []
        var t = from
        while t <= from + seconds {
            _ = fusion.feed(ar: ar, tracking: true, baro: baro, time: t)
            if let h = fusion.height { events += tracker.feed(floorHeight: h, time: t) }
            t += 0.5
        }
        return events
    }

    /// Up a storey with the camera losing its place on the stairs: the camera comes back thinking it
    /// never climbed, the barometer knows better, and the floor is the first floor.
    func testAClimbTheCameraMissedIsStillANewFloor() {
        var fusion = HeightFusion()
        var tracker = FloorTracker()
        _ = hold(&fusion, &tracker, ar: 0, baro: 0, from: 0, seconds: 3)
        // Lost for five seconds on the stairs while the barometer rises three metres.
        var t = 3.5
        while t < 8.5 {
            XCTAssertEqual(fusion.feed(ar: 0.2, tracking: false, baro: (t - 3.5) * 0.6, time: t), .steady)
            t += 0.5
        }
        let verdict = fusion.feed(ar: 0.1, tracking: true, baro: 3.0, time: 8.5)
        if case .disagree(let off) = verdict { XCTAssertGreaterThan(off, 2.5) } else { XCTFail("expected the heights to disagree") }
        XCTAssertEqual(fusion.height ?? 0, 3.0, accuracy: 0.01)
        let events = hold(&fusion, &tracker, ar: 0.1, baro: 3.0, from: 9, seconds: 7)
        XCTAssertTrue(events.contains(.newLevel(1)))
        XCTAssertEqual(tracker.current, 1)
    }

    /// The camera loses its place on one floor and starts fresh axes at a different height of its own:
    /// same floor.
    func testAResetOnTheSameFloorStaysOnThatFloor() {
        var fusion = HeightFusion()
        var tracker = FloorTracker()
        _ = hold(&fusion, &tracker, ar: 0, baro: 0, from: 0, seconds: 3)
        _ = fusion.feed(ar: 0, tracking: false, baro: 0.1, time: 3.5)
        _ = fusion.feed(ar: 0, tracking: false, baro: 0.1, time: 6.5)
        XCTAssertEqual(fusion.feed(ar: -1.6, tracking: true, baro: 0.1, time: 7, newAxes: true), .reanchored)
        XCTAssertEqual(fusion.height ?? 9, 0.1, accuracy: 0.01)
        let events = hold(&fusion, &tracker, ar: -1.6, baro: 0.1, from: 7.5, seconds: 3)
        XCTAssertFalse(events.contains { if case .newLevel = $0 { return true } else { return false } })
        XCTAssertEqual(tracker.current, 0)
    }

    func testJumpDecidesTheFloorAtOnce() {
        var tracker = FloorTracker()
        _ = tracker.feed(floorHeight: 0, time: 0)
        XCTAssertNil(tracker.jump(toHeight: 0.4))
        XCTAssertEqual(tracker.jump(toHeight: 3.1), .newLevel(1))
        XCTAssertEqual(tracker.jump(toHeight: 0.2), .backOn(0))
        XCTAssertEqual(tracker.jump(toHeight: -2.9), .newLevel(-1))
        XCTAssertEqual(tracker.levels, [-1, 0, 1])
    }

    func testAFloorTheUserWalkedToWithNothingToMeasureBy() {
        var tracker = FloorTracker()
        _ = tracker.feed(floorHeight: 0, time: 0)
        XCTAssertEqual(tracker.startFloor(), 1)
        XCTAssertEqual(tracker.startFloor(), 2)
        XCTAssertEqual(tracker.current, 2)
    }

    /// A black ceiling the laser can't see is not the sky.
    func testInsideIsTheDefault() {
        XCTAssertFalse(OutsideRule.isOutside(openSkySeconds: 20, quietSeconds: 20, brightness: 400, blocked: false, wasOutside: false))
        XCTAssertFalse(OutsideRule.isOutside(openSkySeconds: 20, quietSeconds: 20, brightness: nil, blocked: false, wasOutside: false))
        XCTAssertFalse(OutsideRule.isOutside(openSkySeconds: 20, quietSeconds: 20, brightness: 2500, blocked: true, wasOutside: true))
        XCTAssertFalse(OutsideRule.isOutside(openSkySeconds: 1, quietSeconds: 20, brightness: 2500, blocked: false, wasOutside: false))
        XCTAssertTrue(OutsideRule.isOutside(openSkySeconds: 4, quietSeconds: 4, brightness: 2500, blocked: false, wasOutside: false))
    }
}
