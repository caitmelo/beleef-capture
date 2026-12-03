import XCTest
@testable import FloorPlanCore

/// The floor tracker only starts a floor after a real climb, and near-empty floors fold away.
final class FloorRulesTests: XCTestCase {
    private func run(_ readings: [(Double, Double)]) -> (events: [FloorTracker.Event], tracker: FloorTracker) {
        var tracker = FloorTracker()
        var events: [FloorTracker.Event] = []
        for (t, h) in readings { events += tracker.feed(floorHeight: h, time: t) }
        return (events, tracker)
    }

    private func isNew(_ e: FloorTracker.Event) -> Bool { if case .newLevel = e { return true } else { return false } }

    private func climb(from start: Double, to end: Double, at t0: Double, seconds: Double) -> [(Double, Double)] {
        let steps = Int(seconds * 2)
        var out: [(Double, Double)] = []
        for i in 1...steps {
            let k = Double(i)
            let time: Double = t0 + k * 0.5
            let height: Double = start + (end - start) * k / Double(steps)
            out.append((time, height))
        }
        return out
    }

    private func stand(at h: Double, from t0: Double, seconds: Double) -> [(Double, Double)] {
        var out: [(Double, Double)] = []
        for i in 1...Int(seconds * 2) {
            let time: Double = t0 + Double(i) * 0.5
            out.append((time, h))
        }
        return out
    }

    func testSlowDriftOnOneFloorNeverMakesAFloor() {
        var readings: [(Double, Double)] = []
        for i in 0...360 {
            let time: Double = Double(i) * 0.5
            let height: Double = 1.5 * time / 180
            readings.append((time, height))
        }
        let result = run(readings)
        XCTAssertFalse(result.events.contains(where: isNew))
        XCTAssertEqual(result.tracker.current, 0)
    }

    func testACameraRestartMidFloorStaysOnThatFloor() {
        let result = run(stand(at: 0, from: 0, seconds: 5) + stand(at: -1.6, from: 5, seconds: 8))
        XCTAssertFalse(result.events.contains(where: isNew))
        XCTAssertEqual(result.tracker.current, 0)
    }

    func testAClimbOfAStoreyIsTheFirstFloor() {
        let result = run(stand(at: 0, from: 0, seconds: 3) + climb(from: 0, to: 3, at: 3, seconds: 10) + stand(at: 3, from: 13, seconds: 7))
        XCTAssertEqual(result.events.filter(isNew), [.newLevel(1)])
        XCTAssertEqual(result.tracker.current, 1)
    }

    func testMovingThePhoneAboutUpstairsStaysOnTheFirstFloor() {
        var readings = stand(at: 0, from: 0, seconds: 3) + climb(from: 0, to: 3, at: 3, seconds: 10) + stand(at: 3, from: 13, seconds: 7)
        for i in 1...120 { readings.append((20 + Double(i) * 0.5, 3 + 0.8 * sin(Double(i) * 0.3))) }
        readings += stand(at: 3, from: 80, seconds: 10)
        let result = run(readings)
        XCTAssertEqual(result.events.filter(isNew), [.newLevel(1)])
        XCTAssertEqual(result.tracker.current, 1)
    }

    func testAPauseOnALandingIsNotAFloor() {
        let readings = stand(at: 0, from: 0, seconds: 3) + climb(from: 0, to: 1.5, at: 3, seconds: 5)
            + stand(at: 1.5, from: 8, seconds: 8) + climb(from: 1.5, to: 3, at: 16, seconds: 5) + stand(at: 3, from: 21, seconds: 8)
        let result = run(readings)
        XCTAssertEqual(result.events.filter(isNew), [.newLevel(1)])
        XCTAssertEqual(result.tracker.name(result.tracker.current), "First floor")
    }

    func testWalkingBackDownIsTheGroundFloor() {
        let readings = stand(at: 0, from: 0, seconds: 3) + climb(from: 0, to: 3, at: 3, seconds: 10) + stand(at: 3, from: 13, seconds: 7)
            + climb(from: 3, to: 0, at: 20, seconds: 10) + stand(at: 0, from: 30, seconds: 7)
        let result = run(readings)
        XCTAssertEqual(result.tracker.current, 0)
        XCTAssertEqual(result.tracker.levels, [0, 1])
    }

    func testANearlyEmptyLevelJoinsItsNeighbour() {
        func wall(_ a: Point2, _ b: Point2, _ story: Int) -> ScanSurface {
            ScanSurface(kind: .wall, center: (a + b) / 2, axis: (b - a).normalized, width: a.distance(to: b),
                        height: 2.4, centerY: 1.2, story: story)
        }
        var scan = ScanData()
        scan.surfaces = [wall(Point2(0, 0), Point2(8, 0), 0), wall(Point2(8, 0), Point2(8, 5), 0),
                         wall(Point2(0, 0), Point2(1.5, 0), 1),
                         wall(Point2(0, 0), Point2(9, 0), 2), wall(Point2(9, 0), Point2(9, 5), 2)]
        XCTAssertEqual(ThinLevels.absorb(&scan), 1)
        XCTAssertEqual(Set(scan.surfaces.map(\.story)), [0, 2])
    }
}
