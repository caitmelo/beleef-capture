import XCTest
@testable import FloorPlanCore

/// A scan carried on after the app closed keeps its floors: which floor the phone is on, the names,
/// the heights, the pins and the floors that were undone.
final class FloorResumeTests: XCTestCase {
    private func twoStoreys(_ t: Double) -> Double {
        let wobble = 0.3 * sin(t * 1.3)
        if t < 60 { return wobble }
        if t < 68 { return (t - 60) / 8 * 2.9 + wobble * 0.2 }
        return 2.9 + wobble
    }

    private func walked(until end: Double) -> FloorTracker {
        var tracker = FloorTracker()
        var t = 0.0
        while t < end {
            _ = tracker.feed(floorHeight: twoStoreys(t), time: t)
            t += 0.5
        }
        return tracker
    }

    private func roundTrip(_ saved: ScanFloorsSaved) throws -> ScanFloorsSaved {
        try JSONDecoder().decode(ScanFloorsSaved.self, from: JSONEncoder().encode(saved))
    }

    func testFloorsComeBackAfterTheAppCloses() throws {
        var before = walked(until: 120)
        before.customNames[1] = "Upstairs"
        XCTAssertEqual(before.current, 1)
        let saved = try roundTrip(ScanFloorsSaved(tracker: before.saved, pins: [0: Vec3(1, 1.4, 2), 1: Vec3(4, 4.3, 1)],
                                                  floorYs: [0: 0, 1: 2.9], finished: [0]))
        var after = FloorTracker(restoring: saved.tracker)
        XCTAssertEqual(after.current, 1)
        XCTAssertEqual(after.levels, [0, 1])
        XCTAssertEqual(after.name(1), "Upstairs")
        // Carrying on upstairs in the same axes: still the first floor, no new floor.
        var t = 0.0
        while t < 60 {
            _ = after.feed(floorHeight: 2.9 + 0.3 * sin(t), time: t)
            t += 0.5
        }
        XCTAssertEqual(after.current, 1)
        XCTAssertEqual(after.levels, [0, 1])
        XCTAssertEqual(saved.pins[1], Vec3(4, 4.3, 1))
        XCTAssertEqual(saved.finished, [0])
    }

    func testAnUndoneFloorStaysUndoneAfterTheAppCloses() throws {
        var before = walked(until: 120)
        before.merge(1, into: 0)
        let saved = try roundTrip(ScanFloorsSaved(tracker: before.saved))
        var after = FloorTracker(restoring: saved.tracker)
        XCTAssertEqual(after.levels, [0])
        var t = 0.0
        while t < 60 {
            _ = after.feed(floorHeight: 2.9 + 0.3 * sin(t), time: t)
            t += 0.5
        }
        XCTAssertEqual(after.levels, [0], "the undone floor isn't started again")
    }

    func testNewAxesMoveEveryFloorTogether() {
        var tracker = FloorTracker(restoring: FloorTracker.Saved(current: 1, heights: [0: 0, 1: 2.9], names: [:]))
        // The camera started new axes: the phone now reads 0.2 on the first floor.
        tracker.rebase(currentFloorAt: 0.2)
        XCTAssertEqual(tracker.heights[1] ?? 0, 0.2, accuracy: 1e-9)
        XCTAssertEqual(tracker.heights[0] ?? 0, -2.7, accuracy: 1e-9)
        XCTAssertEqual(tracker.current, 1)
        // Walking back down then finds the ground floor, not a new one.
        var t = 0.0
        while t < 40 {
            let h: Double = t < 10 ? 0.2 : (t < 16 ? 0.2 - (t - 10) / 6 * 2.9 : -2.7)
            _ = tracker.feed(floorHeight: h, time: t)
            t += 0.5
        }
        XCTAssertEqual(tracker.levels, [0, 1])
        XCTAssertEqual(tracker.current, 0)
    }

    func testPinsAndFinishedFloorsComeBack() {
        var starts = FloorStarts()
        starts.restore([1: Vec3(2, 4, 2)])
        XCTAssertEqual(starts.distance(level: 1, here: Vec3(5, 4, 6)) ?? -1, 5, accuracy: 1e-9)
        // A restored pin doesn't get replaced by the first point after the restart.
        XCTAssertFalse(starts.note(level: 1, here: Vec3(9, 4, 9)))
        var loop = FloorLoop()
        loop.restore(closed: [0], at: 0)
        loop.roomSaved(level: 0)
        XCTAssertNil(loop.update(level: 0, time: 200, distance: 0.2, climbingUp: false), "Floor done isn't said twice")
    }
}
