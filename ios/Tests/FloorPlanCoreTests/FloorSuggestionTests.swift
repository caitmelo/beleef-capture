import XCTest
@testable import FloorPlanCore

/// On the scan screen the tracker only suggests a floor change; nothing changes until the user says yes.
final class FloorSuggestionTests: XCTestCase {
    private func feed(_ tracker: inout FloorTracker, _ height: (Double) -> Double, from start: Double, to end: Double) -> [FloorTracker.Event] {
        var events: [FloorTracker.Event] = []
        var t = start
        while t < end {
            for e in tracker.feed(floorHeight: height(t), time: t) where e != .stairs { events.append(e) }
            t += 0.5
        }
        return events
    }

    private func upstairs(_ t: Double) -> Double {
        let wobble = 0.3 * sin(t * 1.5)
        if t < 20 { return wobble }
        if t < 26 { return (t - 20) / 6 * 3.0 + wobble * 0.2 }
        return 3.0 + wobble
    }

    func testClimbGivesOneSuggestionAndNoChange() {
        var tracker = FloorTracker()
        tracker.askFirst = true
        let events = feed(&tracker, upstairs, from: 0, to: 90)
        XCTAssertTrue(events.filter { if case .newLevel = $0 { return true }; return false }.isEmpty)
        XCTAssertEqual(tracker.current, 0)
        XCTAssertEqual(tracker.levels, [0])
        guard case .newLevel(let level, _)? = tracker.pending else { return XCTFail("no suggestion") }
        XCTAssertEqual(level, 1)
        XCTAssertEqual(tracker.accept(time: 90), .newLevel(1))
        XCTAssertEqual(tracker.current, 1)
        XCTAssertNil(tracker.pending)
    }

    func testNoIsNotAskedAgainOnTheSameFloor() {
        var tracker = FloorTracker()
        tracker.askFirst = true
        _ = feed(&tracker, upstairs, from: 0, to: 60)
        XCTAssertNotNil(tracker.pending)
        tracker.decline()
        _ = feed(&tracker, upstairs, from: 60, to: 200)
        XCTAssertNil(tracker.pending)
        XCTAssertEqual(tracker.levels, [0])
    }

    func testComingBackDownAsksAboutTheGroundFloor() {
        var tracker = FloorTracker()
        tracker.askFirst = true
        _ = feed(&tracker, upstairs, from: 0, to: 60)
        _ = tracker.accept(time: 60)
        XCTAssertEqual(tracker.current, 1)
        _ = feed(&tracker, { t in
            if t < 80 { return 3.0 + 0.3 * sin(t) }
            if t < 86 { return 3.0 - (t - 80) / 6 * 3.0 }
            return 0.3 * sin(t)
        }, from: 60, to: 130)
        XCTAssertEqual(tracker.pending, .backOn(0))
        XCTAssertEqual(tracker.current, 1)
        XCTAssertEqual(tracker.accept(time: 130), .backOn(0))
        XCTAssertEqual(tracker.current, 0)
    }

    func testNextAndPreviousFloorFromThePill() {
        var tracker = FloorTracker()
        tracker.askFirst = true
        _ = tracker.feed(floorHeight: 0, time: 0)
        XCTAssertEqual(tracker.step(up: true), .newLevel(1))
        XCTAssertEqual(tracker.step(up: false), .backOn(0))
        XCTAssertEqual(tracker.step(up: true), .backOn(1))
    }
}
