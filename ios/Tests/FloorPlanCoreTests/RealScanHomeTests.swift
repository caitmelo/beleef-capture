import XCTest
@testable import FloorPlanCore

/// Real home scans run through the whole pipeline (see FaithfulPlanTests for the helpers).
final class RealScanHomeTests: XCTestCase {
    /// Everything the CI log needs to read the plan: rooms, walls, notes and the quality flag.
    static func report(_ name: String, _ run: (raw: [Floor], project: Project, notes: [String])) {
        var text = "== \(name)\n"
        for n in run.notes { text += "note \(n)\n" }
        for f in run.project.floors {
            text += FaithfulPlanTests.describe(f, walls: true)
            text += "  crossing walls: \(f.scanScore.crossingWalls)\n"
        }
        text += "flag: \(PlanFlag.issue(run.project.floors)?.text ?? "none")\n"
        FaithfulPlanTests.emit(text)
    }

    func testAsimusPipelineOutput() throws {
        let run = try FaithfulPlanTests.pipeline("Asimus", commercial: false)
        Self.report("8 Asimus Cct", run)
    }

    /// Single storey: the pantry's shelves are never stairs, and the pantry is named.
    func testAsimusHasNoStairsAndAPantry() throws {
        let run = try FaithfulPlanTests.pipeline("Asimus", commercial: false)
        for f in run.project.floors {
            XCTAssertFalse(f.icons.contains { $0.symbol.hasPrefix("stairs") }, "no stairs on \(f.name)")
        }
        XCTAssertTrue(run.project.floors.contains { f in f.rooms.contains { $0.name.contains("Pantry") } }, "a pantry")
    }

    func testUhrigPipelineOutput() throws {
        let run = try FaithfulPlanTests.pipeline("UhrigRd", commercial: false)
        Self.report("5 Uhrig Rd", run)
    }
}
