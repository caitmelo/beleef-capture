import XCTest
@testable import FloorPlanCore

/// Josiah's ingoing report, issues 1, 3 and 7: the layout set before filming, stable keys, and
/// what is kept about how each area was filmed.
final class IngoingLayoutTests: XCTestCase {
    func testFiveBedTwoBathOneEnsuiteTwoToiletsGivesExactlyThoseAreas() {
        var layout = PropertyLayout()
        layout.set(.bedroom, 5)
        layout.set(.bathroom, 2)
        layout.set(.ensuite, 1)
        layout.set(.toilet, 2)
        layout.set(.kitchen, 1)
        XCTAssertEqual(layout.areaNames, ["Kitchen", "Bedroom", "Bedroom 2", "Bedroom 3", "Bedroom 4", "Bedroom 5",
                                          "Ensuite", "Bathroom", "Bathroom 2", "Toilet", "Toilet 2"])
        XCTAssertEqual(layout.areas.map(\.key), ["kitchen-1", "bedroom-1", "bedroom-2", "bedroom-3", "bedroom-4", "bedroom-5",
                                                 "ensuite-1", "bathroom-1", "bathroom-2", "toilet-1", "toilet-2"])
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        r.applyLayout(layout)
        XCTAssertEqual(r.rooms.map(\.name), layout.areaNames)
        XCTAssertEqual(r.rooms.filter { $0.name.hasPrefix("Bedroom") }.count, 5, "no limit of 4")
        XCTAssertEqual(r.rooms.first { $0.name == "Toilet 2" }?.items.map(\.name),
                       ["Ceiling", "Floor/Tiles", "Walls/Tiles", "Door/Doorframe", "Powerpoints/Fixtures", "Toilet/Cistern/Seat", "Toilet Roll Holder"])
    }

    func testCountsAreClampedFromZeroToTen() {
        var layout = PropertyLayout()
        layout.set(.bedroom, 14)
        XCTAssertEqual(layout.count(.bedroom), 10)
        layout.set(.bedroom, -1)
        XCTAssertEqual(layout.count(.bedroom), 0)
    }

    func testZeroRemovesTheArea() {
        var layout = PropertyLayout.typical
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        r.applyLayout(layout)
        XCTAssertTrue(r.rooms.contains { $0.name == "Laundry" })
        layout.set(.laundry, 0)
        layout.set(.bedroom, 2)
        r.applyLayout(layout)
        XCTAssertFalse(r.rooms.contains { $0.name == "Laundry" })
        XCTAssertFalse(r.rooms.contains { $0.name == "Bedroom 3" })
        XCTAssertFalse(r.rooms.contains { $0.name == "Security / safety" || $0.name == "General" }, "the old template's areas go")
    }

    func testClarendonLayoutGivesTheTwelveReferenceAreas() {
        let layout = PropertyLayout(counts: [.dining: 1, .bedroom: 3, .bathroom: 1, .toilet: 1, .kitchen: 1, .lounge: 1,
                                             .laundry: 1, .entranceHall: 1, .garage: 1, .exterior: 1])
        let reference: Set<String> = ["Dining Room", "Bedroom", "Bedroom 2", "Bedroom 3", "Bathroom", "Toilet", "Kitchen",
                                      "Lounge Room", "Laundry", "Entrance Hall", "Garage", "Exterior"]
        XCTAssertEqual(layout.areas.count, 12)
        XCTAssertEqual(Set(layout.areaNames), reference)
        let items = Dictionary(uniqueKeysWithValues: layout.areas.map { ($0.name, $0.items.map(\.name)) })
        XCTAssertEqual(items["Dining Room"], ["Floor", "Walls", "Powerpoints/Fixtures", "Windows/Screens/Window Safety Devices",
                                              "Blinds/Curtains", "Lights/Fixtures", "Ceiling"])
        XCTAssertEqual(items["Kitchen"], ["Ceiling", "Lights/Fixtures", "Windows", "Exhaust Fan/Rangehood", "Oven", "Stovetop/Griller",
                                          "Dishwasher", "Sink/Taps", "Benchtops/Tiling", "Cupboards", "Powerpoints/Fixtures",
                                          "Walls/Tiles", "Floor/Tiles"])
        XCTAssertEqual(items["Exterior"], ["Shed", "Letterbox", "Gate/Fence", "Driveway", "Front Lawn", "Back Lawn",
                                           "Front Porch/Verandah", "Clothes Line"])
        XCTAssertEqual(items["Bathroom"]?.count, 16)
        XCTAssertEqual(items["Bedroom 2"]?.first, "Built-in Robes")
    }

    func testStableKeysLineUpAcrossInspections() {
        var ingoing = ConditionReport(kind: .ingoing, address: "1 Test St")
        ingoing.applyLayout(.typical)
        let out = ConditionReport.outgoing(from: ingoing)
        XCTAssertEqual(out.rooms.map(\.stableKey), ingoing.rooms.map(\.stableKey))
        XCTAssertEqual(out.capture?.layout, ingoing.capture?.layout)
        // Older reports get keys from their names.
        XCTAssertEqual(ReportRoom(name: "Bedroom 1", items: []).stableKey, "bedroom-1")
        XCTAssertEqual(ReportRoom(name: "Bedroom", items: []).stableKey, "bedroom-1")
        XCTAssertEqual(ReportRoom(name: "Entrance / hall", items: []).stableKey, "entranceHall-1")
        XCTAssertEqual(ReportItem(name: "walls/picture hooks").stableKey, "walls")
        XCTAssertEqual(ReportItem(name: "Walls/Tiles").stableKey, "walls")
        XCTAssertEqual(ReportItem(name: "floor coverings").stableKey, "floor")
    }

    func testAddAndRemoveAreasWhileFilming() {
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        r.applyLayout(.typical)
        let name = r.addArea(.bedroom)
        XCTAssertEqual(name, "Bedroom 4")
        XCTAssertEqual(r.capture?.layout?.count(.bedroom), 4)
        let i = r.rooms.firstIndex { $0.name == "Bedroom 4" } ?? -1
        XCTAssertEqual(r.rooms[i - 1].name, "Bedroom 3", "after the last bedroom")
        XCTAssertEqual(r.addArea(.toilet), "Toilet")
        XCTAssertTrue(r.removeArea(named: "Bedroom 4"))
        XCTAssertEqual(r.capture?.layout?.count(.bedroom), 3)
        // An area with something recorded on it stays.
        r.rooms[0].items[0].start.comment = "Marked"
        XCTAssertFalse(r.removeArea(named: r.rooms[0].name))
    }

    func testMatchingKeepsNumberedAreasApart() {
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        r.applyLayout(PropertyLayout(counts: [.bedroom: 2, .bathroom: 2]))
        XCTAssertEqual(r.roomIndex(named: "Bedroom 1").map { r.rooms[$0].name }, "Bedroom")
        XCTAssertEqual(r.roomIndex(named: "Bedroom 2").map { r.rooms[$0].name }, "Bedroom 2")
        XCTAssertNil(r.matchRoom(named: "Bedroom 3"), "a third bedroom is a room of its own")
        XCTAssertEqual(r.roomIndex(named: "Bathroom 2").map { r.rooms[$0].name }, "Bathroom 2")
        let added = r.resolveRoom(named: "Bedroom 3").map { r.rooms[$0] }
        XCTAssertEqual(added?.name, "Bedroom 3")
        XCTAssertEqual(added?.items.first?.name, "Built-in Robes", "new areas get the reference rows")
        XCTAssertTrue(ConditionReport.prefixMatch("entrance", "entrancehall"))
        XCTAssertFalse(ConditionReport.prefixMatch("bedroom", "bedroom4"))
    }

    func testLayoutFromAFloorPlanScan() {
        let layout = PropertyLayout.from(roomKinds: [.bedroom, .bedroom, .bedroom, .bedroom, .ensuite, .bathroom, .bathroom, .wc,
                                                     .living, .kitchen, .dining, .laundry, .hallway, .entry, .garage, .wir])
        XCTAssertEqual(layout.count(.bedroom), 4)
        XCTAssertEqual(layout.count(.bathroom), 2)
        XCTAssertEqual(layout.count(.ensuite), 1)
        XCTAssertEqual(layout.count(.toilet), 1)
        XCTAssertEqual(layout.count(.entranceHall), 1)
        XCTAssertEqual(layout.count(.exterior), 1)
    }

    func testLayoutIsRememberedPerProperty() {
        let defaults = UserDefaults(suiteName: "layout-test-\(UUID().uuidString)")!
        var layout = PropertyLayout.typical
        layout.set(.bedroom, 5)
        LayoutMemory.remember(layout, for: "14 Short Street, Waterloo NSW 2017", defaults: defaults)
        XCTAssertEqual(LayoutMemory.remembered(for: "14 short street waterloo nsw 2017", defaults: defaults)?.count(.bedroom), 5)
        XCTAssertNil(LayoutMemory.remembered(for: "2 Other Road", defaults: defaults))
    }

    // MARK: Filming guidance

    func testCoachSaysHoldStillThenMoveCloserAndKeepsQuiet() {
        var coach = CaptureCoach()
        let shaky = CaptureSample(rotation: 1.2, change: 0.3, sharpness: 0.0002, lensPosition: 0.5)
        XCTAssertEqual(coach.update(shaky, time: 0), .none)
        XCTAssertEqual(coach.update(shaky, time: 1), .holdStill)
        XCTAssertEqual(coach.update(shaky, time: 2), .holdStill, "held for a few seconds")
        XCTAssertEqual(coach.update(shaky, time: 4), .none, "then quiet")
        XCTAssertEqual(coach.update(shaky, time: 6), .none, "and stays quiet for a while")
        var far = CaptureCoach()
        let across = CaptureSample(rotation: 0.1, change: 0.02, sharpness: 0.01, lensPosition: 0.95)
        XCTAssertEqual(far.update(across, time: 0), .none)
        XCTAssertEqual(far.update(across, time: 4.5), .moveCloser)
    }

    func testAreaStatsAndCoverage() {
        var tracker = AreaStatsTracker()
        tracker.add(CaptureSample(rotation: 0.1, change: 0.02, sharpness: 0.01, lensPosition: 0.4, aim: .floor), area: "Kitchen", seconds: 0.5)
        tracker.add(CaptureSample(rotation: 0.1, change: 0.02, sharpness: 0.01, lensPosition: 0.9, aim: .walls, labels: [.windows]), area: "Kitchen", seconds: 0.5)
        tracker.add(CaptureSample(rotation: 2, change: 0.4, sharpness: 0.0001, lensPosition: 0.9, aim: .ceiling), area: "Kitchen", seconds: 0.5)
        let k = tracker.stats(for: "Kitchen")
        XCTAssertEqual(k?.seconds, 1.5)
        XCTAssertEqual(k?.steadySeconds, 1.0)
        XCTAssertEqual(k?.closeSeconds, 0.5)
        XCTAssertEqual(k?.seenParts, [.floor, .walls, .windows], "a smeared look at the ceiling doesn't count")
        XCTAssertEqual(AreaCoverage.leavingText(k), "Kitchen: floor, walls and windows seen. Not seen yet: ceiling, doors.")
        XCTAssertEqual(CoveragePart.aim(gravityZ: -0.9), .floor)
        XCTAssertEqual(CoveragePart.aim(gravityZ: 0.9), .ceiling)
        XCTAssertEqual(CoveragePart.aim(gravityZ: 0), .walls)
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        r.recordCapture(areas: tracker.stats, picks: [(chosen: "Kitchen", guess: "Kitchen"), (chosen: "Kitchen", guess: "Laundry"), (chosen: "Kitchen", guess: nil)])
        XCTAssertEqual(r.capture?.selection?.chosen, 3)
        XCTAssertEqual(r.capture?.selection?.guessed, 2)
        XCTAssertEqual(r.capture?.selection?.agreed, 1)
        XCTAssertTrue(r.captureNoteLines.first?.hasPrefix("Kitchen: filmed 0:02") == true)
    }
}
