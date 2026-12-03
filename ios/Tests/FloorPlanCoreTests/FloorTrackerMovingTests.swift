import XCTest
@testable import FloorPlanCore

/// People scanning keep moving the phone: a floor must still be found, and drift must never make one.
final class FloorTrackerMovingTests: XCTestCase {
    private func run(_ height: (Double) -> Double, for seconds: Double) -> (events: [FloorTracker.Event], tracker: FloorTracker) {
        var tracker = FloorTracker()
        var events: [FloorTracker.Event] = []
        var t = 0.0
        while t < seconds {
            for e in tracker.feed(floorHeight: height(t), time: t) where e != .stairs { events.append(e) }
            t += 0.5
        }
        return (events, tracker)
    }

    func testUpstairsWithThePhoneAlwaysMovingIsFirstFloor() {
        let r = run({ t in
            let wobble = 0.4 * sin(t * 1.7)
            if t < 30 { return wobble }
            if t < 36 { return (t - 30) / 6 * 3.0 + wobble * 0.3 }
            return 3.0 + wobble
        }, for: 160)
        XCTAssertEqual(r.tracker.current, 1)
        XCTAssertEqual(r.events.filter { if case .newLevel = $0 { return true }; return false }.count, 1)
    }

    func testSlowDriftNeverMakesAFloor() {
        let r = run({ t in 1.5 * t / 180 + 0.3 * sin(t) }, for: 180)
        XCTAssertEqual(r.tracker.current, 0)
        XCTAssertEqual(r.tracker.levels, [0])
    }

    func testUpAndBackDownWhileMoving() {
        let r = run({ t in
            let wobble = 0.35 * sin(t * 1.3)
            if t < 20 { return wobble }
            if t < 26 { return (t - 20) / 6 * 3 + wobble * 0.2 }
            if t < 80 { return 3 + wobble }
            if t < 86 { return 3 - (t - 80) / 6 * 3 }
            return wobble
        }, for: 120)
        XCTAssertEqual(r.tracker.levels, [0, 1])
        XCTAssertEqual(r.tracker.current, 0)
    }

    func testSunkenRoomStaysOnTheFloor() {
        let r = run({ t in (t > 30 && t < 70 ? 0.5 : 0) + 0.3 * sin(t * 1.5) }, for: 100)
        XCTAssertEqual(r.tracker.levels, [0])
    }

    func testThreeLevels() {
        let r = run({ t in
            let wobble = 0.35 * sin(t * 1.1)
            if t < 20 { return wobble }
            if t < 26 { return (t - 20) / 6 * 3 + wobble * 0.2 }
            if t < 60 { return 3 + wobble }
            if t < 66 { return 3 + (t - 60) / 6 * 3 + wobble * 0.2 }
            return 6 + wobble
        }, for: 100)
        XCTAssertEqual(r.tracker.levels, [0, 1, 2])
    }
}
