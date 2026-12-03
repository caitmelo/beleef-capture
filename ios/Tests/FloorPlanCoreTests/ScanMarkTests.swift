import XCTest
@testable import FloorPlanCore

final class ScanMarkTests: XCTestCase {
    /// Walks the tracker through heights: each leg moves steadily to a height, then stands there.
    private func walk(_ legs: [(height: Double, seconds: Double)]) -> (events: [FloorTracker.Event], tracker: FloorTracker) {
        var tracker = FloorTracker()
        var events: [FloorTracker.Event] = []
        var time = 0.0
        var last: Double?
        for leg in legs {
            let start = last ?? leg.height
            let steps = max(1, Int(leg.seconds * 2))
            for k in 1...steps {
                time += 0.5
                events += tracker.feed(floorHeight: start + (leg.height - start) * Double(k) / Double(steps), time: time)
            }
            for _ in 0..<14 {
                time += 0.5
                events += tracker.feed(floorHeight: leg.height, time: time)
            }
            last = leg.height
        }
        return (events, tracker)
    }

    func testUpOneStoreyStartsANewFloor() {
        let result = walk([(0, 2), (2.8, 6)])
        XCTAssertEqual(result.events, [.stairs, .newLevel(1)])
        XCTAssertEqual(result.tracker.name(1), "First floor")
    }

    func testBackDownCarriesOnWithTheGroundFloor() {
        let result = walk([(0, 2), (2.8, 6), (0, 6)])
        XCTAssertEqual(result.events, [.stairs, .newLevel(1), .stairs, .backOn(0)])
        XCTAssertEqual(result.tracker.levels, [0, 1])
    }

    func testThreeLevels() {
        let result = walk([(0, 2), (2.8, 6), (5.6, 6), (0, 10)])
        XCTAssertEqual(result.events, [.stairs, .newLevel(1), .stairs, .newLevel(2), .stairs, .backOn(0)])
        XCTAssertEqual(result.tracker.name(2), "Second floor")
    }

    func testASunkenRoomStaysOnTheSameFloor() {
        let result = walk([(0, 2), (-0.5, 2), (0, 2)])
        XCTAssertEqual(result.events, [])
        XCTAssertEqual(result.tracker.levels, [0])
    }

    func testABasementIsLowerGround() {
        let result = walk([(0, 2), (-2.6, 6), (0, 6)])
        XCTAssertEqual(result.events, [.stairs, .newLevel(-1), .stairs, .backOn(0)])
        XCTAssertEqual(result.tracker.name(-1), "Lower ground")
    }

    func testAMergedFloorIsNotFoundAgain() {
        var tracker = walk([(0, 2), (2.8, 6)]).tracker
        tracker.merge(1, into: 0)
        XCTAssertEqual(tracker.levels, [0])
        var events: [FloorTracker.Event] = []
        for k in 0..<8 { events += tracker.feed(floorHeight: 2.8, time: 100 + Double(k) * 0.5) }
        XCTAssertFalse(events.contains(.newLevel(1)))
    }

    func testLabelsBecomeSymbolsOrShapes() {
        guard case .fixture(let symbol, _, _) = MarkCatalog.item(for: "Fireplace") else { return XCTFail("fireplace should be a symbol") }
        XCTAssertEqual(symbol, "fireplace.fill")
        guard case .fixture(let again, _, _) = MarkCatalog.item(for: "fire place") else { return XCTFail("fire place should be a symbol") }
        XCTAssertEqual(again, "fireplace.fill")
        guard case .fixture(let light, _, _) = MarkCatalog.item(for: "sky-light") else { return XCTFail("skylight should be a symbol") }
        XCTAssertEqual(light, "skylight")
        XCTAssertEqual(MarkCatalog.item(for: "koi viewing platform"), .shape)
        XCTAssertEqual(MarkCatalog.item(for: "   "), .shape)
        XCTAssertTrue(MarkCatalog.same("Fire place", "fireplace"))
    }

    func testSuggestionsPutTheMostUsedFirst() {
        XCTAssertEqual(MarkCatalog.suggestions(counts: [:]), ["Fireplace", "Zen garden", "Wine wall"])
        XCTAssertEqual(MarkCatalog.suggestions(counts: ["Sauna": 3, "fireplace": 1]), ["Sauna", "fireplace", "Zen garden"])
    }

    func testMarkLevelFromHeight() {
        let floors = [0: 0.0, 1: 2.8]
        XCTAssertEqual(MarkCatalog.level(forHeight: 1.2, floorYs: floors, fallback: 0), 0)
        XCTAssertEqual(MarkCatalog.level(forHeight: 3.5, floorYs: floors, fallback: 0), 1)
        XCTAssertEqual(MarkCatalog.level(forHeight: -1, floorYs: floors, fallback: 0), 0)
    }

    func testAMarkRoundTripsThroughTheScanFile() throws {
        let mark = ScanMark(x: 1, y: 0.4, z: -2, level: 0, label: "Fireplace", photo: "a.jpg", time: 12)
        let file: [String: Any] = ["beleef": ["marks": [mark.json]]]
        let data = try JSONSerialization.data(withJSONObject: file)
        XCTAssertEqual(ScanMark.list(fromScanJSON: data), [mark])
    }

    func testSpottedFeaturesAreReadDefensively() {
        let reply = """
        Here you go: [{"frame": 1, "what": "fireplace", "x": 0.4, "y": 1.7}, {"frame": 9, "what": "bar", "x": 0.5, "y": 0.5},
        {"frame": 0, "what": "sofa", "x": 0.5, "y": 0.5}, {"frame": 2, "what": "", "x": 0.5, "y": 0.5}]
        """
        let spots = FeatureSpotParser.spots(from: reply, frames: 4)
        XCTAssertEqual(spots.count, 1)
        XCTAssertEqual(spots.first?.what, "Fireplace")
        XCTAssertEqual(spots.first?.y, 1)
        XCTAssertTrue(FeatureSpotParser.spots(from: "nothing to report", frames: 4).isEmpty)
    }

    func testStillsAreSpreadAlongTheWalk() {
        let poses = (0..<200).map { RoomLocator.Pose(time: Double($0), x: Double($0) * 0.5, y: 0, heading: 0, height: nil) }
        let times = FeatureSpotParser.sampleTimes(poses, limit: 24)
        XCTAssertEqual(times.count, 24)
        XCTAssertEqual(times, times.sorted())
    }
}
