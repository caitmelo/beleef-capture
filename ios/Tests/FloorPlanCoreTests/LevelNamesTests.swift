import XCTest
@testable import FloorPlanCore

/// Split levels stay one floor; a loft and a basement are floors of their own, named for what they are.
final class LevelNamesTests: XCTestCase {
    func testTheFloorQuestionAnswers() {
        XCTAssertEqual(FloorQuestion.choices(suggestedUp: true).map(\.rawValue), ["Upstairs", "Downstairs", "Same floor (a few steps)"])
        XCTAssertEqual(FloorQuestion.choices(suggestedUp: false).first, .downstairs)
        XCTAssertEqual(FloorQuestion.action(.sameFloor, suggestedUp: true), .stay)
        XCTAssertEqual(FloorQuestion.action(.upstairs, suggestedUp: true), .accept)
        XCTAssertEqual(FloorQuestion.action(.downstairs, suggestedUp: true), .step(up: false), "the tracker had the way wrong")
        XCTAssertEqual(FloorQuestion.action(.downstairs, suggestedUp: nil, backUp: false), .accept)
        XCTAssertEqual(FloorQuestion.action(.upstairs, suggestedUp: nil, backUp: false), .step(up: true))
    }

    /// A sunken lounge or a split level half a flight up is never suggested as a new floor.
    func testHalfALevelIsTheSameFloor() {
        var t = FloorTracker()
        t.askFirst = true
        var time = 0.0
        for _ in 0..<10 { _ = t.feed(floorHeight: 0, time: time); time += 0.5 }
        // Down 1.6 m over a few seconds, then walking around down there for a while.
        for k in 1...8 { _ = t.feed(floorHeight: -0.2 * Double(k), time: time); time += 0.5 }
        for _ in 0..<40 { _ = t.feed(floorHeight: -1.6, time: time); time += 0.5 }
        XCTAssertNil(t.pending)
        XCTAssertEqual(t.levels, [0])
    }

    func testALoftIsNamed() {
        XCTAssertEqual(LevelNames.name(level: 2, current: "Second Floor", area: 30, below: 90, isTop: true, raked: 0, garage: false, windows: true), "Loft")
        XCTAssertEqual(LevelNames.name(level: 1, current: "First Floor", area: 55, below: 90, isTop: true, raked: 0.8, garage: false, windows: true), "Loft")
        XCTAssertNil(LevelNames.name(level: 1, current: "First Floor", area: 80, below: 90, isTop: true, raked: 0, garage: false, windows: true), "a full storey")
        XCTAssertNil(LevelNames.name(level: 1, current: "Kids' retreat", area: 20, below: 90, isTop: true, raked: 0, garage: false, windows: true), "the user's name")
        XCTAssertNil(LevelNames.name(level: 1, current: "First Floor", area: 20, below: 90, isTop: false, raked: 0, garage: false, windows: true), "not the top")
    }

    func testABasementIsNamedAndAGarageBelowIsLowerGround() {
        XCTAssertEqual(LevelNames.name(level: -1, current: "Lower Ground Floor", area: 40, below: nil, isTop: false, raked: 0, garage: false, windows: false), "Basement")
        XCTAssertNil(LevelNames.name(level: -1, current: "Lower Ground Floor", area: 40, below: nil, isTop: false, raked: 0, garage: true, windows: false))
        XCTAssertNil(LevelNames.name(level: -1, current: "Lower Ground Floor", area: 40, below: nil, isTop: false, raked: 0, garage: false, windows: true))
    }

    /// The real homes keep their floor names.
    func testShortStKeepsItsFloorNames() throws {
        let run = try FaithfulPlanTests.pipeline("ShortSt", commercial: false)
        XCTAssertEqual(run.project.floors.map(\.name).sorted(), ["First Floor", "Ground Floor"])
    }
}
