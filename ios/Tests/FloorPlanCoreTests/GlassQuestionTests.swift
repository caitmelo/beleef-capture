import XCTest
@testable import FloorPlanCore

/// "When reading areas, especially glass … put a pop up where they have to choose what the element is":
/// glass the scanner sees is asked about once, apart from the ten other questions, at most one every 10 s,
/// and the answer goes on the plan as the user's own label.
final class GlassQuestionTests: XCTestCase {
    private func thing(_ kind: LiveThing.Kind, width: Double, height: Double, sill: Double, x: Double = 0) -> LiveThing {
        LiveThing(id: UUID(), kind: kind, category: kind.rawValue, x: x, y: sill + height / 2, z: -2,
                  width: width, height: height, depth: 0.05, sill: sill)
    }

    func testWhichGlassIsAskedAbout() {
        XCTAssertTrue(LiveGlass.isGlass(thing(.window, width: 1.2, height: 2.3, sill: 0.05)), "full height")
        XCTAssertTrue(LiveGlass.isGlass(thing(.window, width: 2.6, height: 1.2, sill: 0.9)), "very wide")
        XCTAssertTrue(LiveGlass.isGlass(thing(.door, width: 2.4, height: 2.1, sill: 0)), "a wide door")
        XCTAssertFalse(LiveGlass.isGlass(thing(.window, width: 1.2, height: 1.2, sill: 0.9)), "an ordinary window")
        XCTAssertFalse(LiveGlass.isGlass(thing(.door, width: 0.82, height: 2.04, sill: 0)), "an ordinary door")
        XCTAssertFalse(LiveGlass.isGlass(thing(.opening, width: 3, height: 2.4, sill: 0)), "an opening is no glass")

        let q = LiveGlass.question(for: thing(.window, width: 1.2, height: 2.3, sill: 0.05), eye: Point2(0, 0))
        XCTAssertEqual(q?.isGlass, true)
        XCTAssertEqual(q?.choices, ["Glass wall", "Sliding door", "Swing door", "Bi-fold door", "Window", "Balustrade"])
        XCTAssertNotNil(q?.beyond, "the spot past the glass, for a balcony or the room beyond")
        XCTAssertNil(LiveGlass.question(for: thing(.window, width: 1.2, height: 1.2, sill: 0.9), eye: nil))
    }

    func testAnswersBecomeThePlansLabels() {
        XCTAssertEqual(LiveGlass.label(forAnswer: "Glass wall"), "Glass wall")
        XCTAssertEqual(LiveGlass.label(forAnswer: "Sliding door"), "Sliding glass door")
        XCTAssertEqual(LiveGlass.label(forAnswer: "Swing door"), "Glass swing door")
        XCTAssertEqual(LiveGlass.label(forAnswer: "Window"), "Window")
        XCTAssertEqual(LiveGlass.label(forAnswer: "Balustrade"), "Balustrade")
        XCTAssertNil(LiveGlass.label(forAnswer: LiveGlass.notSure))
    }

    func testGlassQuestionsOnceEachOneEveryTenSecondsAndApartFromTheOthers() {
        var planner = LiveQuestionPlanner()
        let panes = (0..<10).map { thing(.window, width: 1.5, height: 2.4, sill: 0, x: Double($0)) }
        let asks = panes.compactMap { LiveGlass.question(for: $0, eye: Point2(0, 0)) }
        XCTAssertEqual(planner.nextGlass(asks, now: 0)?.thing.id, panes[0].id)
        XCTAssertNil(planner.nextGlass(asks, now: 5), "at most one every 10 s")
        XCTAssertEqual(planner.nextGlass(asks, now: 10)?.thing.id, panes[1].id, "never the same glass twice")
        // Answered or corrected glass is never asked about.
        planner.settled.insert(panes[2].id)
        XCTAssertEqual(planner.nextGlass(asks, now: 20)?.thing.id, panes[3].id)
        // Any number in a scan, and the other questions still have all ten of theirs.
        var t = 30.0
        for _ in 0..<6 {
            XCTAssertNotNil(planner.nextGlass(asks, now: t))
            t += 10
        }
        XCTAssertEqual(planner.glassAsked.count, 9)
        XCTAssertTrue(planner.asked.isEmpty)
        let other = LiveQuestion(id: "live-x", thing: thing(.object, width: 1, height: 1, sill: 0), text: "What's this?", choices: ["Bed", "Lounge"])
        XCTAssertNotNil(planner.next([other], now: t))
        // An ordinary question is never taken as glass.
        XCTAssertNil(planner.nextGlass([other], now: t + 100))
        // Glass never answered comes back on the review.
        XCTAssertTrue(planner.unanswered.contains { $0.isGlass })
    }

    func testABalustradeAnswerIsALowGlassWall() {
        var scan = ScanData()
        let id = UUID()
        var pane = ScanSurface(kind: .window, center: Point2(0, -2), axis: Point2(1, 0), width: 3, height: 2.2, centerY: 1.15, story: 0)
        pane.identifier = id
        scan.surfaces = [pane]
        let glass = LiveThing(id: id, kind: .window, category: "window", x: 0, y: 1.15, z: -2, width: 3, height: 2.2, depth: 0.05, sill: 0.05)
        let c = ScanCorrection.of(glass, label: LiveGlass.label(forAnswer: "Balustrade")!, axes: 0, level: 0, source: "glass")
        ScanCorrections.applySurface(c, to: &scan, axes: 0)
        XCTAssertEqual(scan.surfaces[0].kind, .wall)
        XCTAssertTrue(scan.surfaces[0].glass)
        XCTAssertLessThan(scan.surfaces[0].height, 1.4, "low enough to be a balustrade")
        XCTAssertEqual(scan.surfaces[0].centerY - scan.surfaces[0].height / 2, 0.05, accuracy: 0.001, "standing on the floor")

        var scan2 = ScanData()
        scan2.surfaces = [pane]
        let wall = ScanCorrection.of(glass, label: LiveGlass.label(forAnswer: "Glass wall")!, axes: 0, level: 0, source: "glass")
        ScanCorrections.applySurface(wall, to: &scan2, axes: 0)
        XCTAssertEqual(scan2.surfaces[0].kind, .wall)
        XCTAssertTrue(scan2.surfaces[0].glass)
        XCTAssertEqual(scan2.surfaces[0].userLabel, "Glass wall")
    }
}
