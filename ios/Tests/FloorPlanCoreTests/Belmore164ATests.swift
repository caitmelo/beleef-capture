import XCTest
@testable import FloorPlanCore

/// 164A Belmore Rd (`Belmore164A.json`, 17 Dec, build 202612171700, iPhone 17 Pro): a two-storey house, kitchen,
/// living and stairs on the ground floor, bedrooms and bathrooms upstairs. Three raw stretches: the ground floor in two
/// (6 and 9 walls), the first floor in one (30 walls). The fixture keeps the scan as the phone saved it, without the
/// video, RoomPlan's per-room copies and core models.
final class Belmore164ATests: XCTestCase {
    func testBelmore164APipelineOutput() throws {
        let run = try FaithfulPlanTests.pipeline("Belmore164A", commercial: false)
        RealScanHomeTests.report("164A Belmore Rd", run)
        for f in run.project.floors {
            FaithfulPlanTests.emit((f.checks ?? []).map { "  check \($0.kind): \($0.text)" }.joined(separator: "\n"))
            FaithfulPlanTests.emit(PlanQuality.check(f).map { "  issue \($0.kind): \($0.text)" }.joined(separator: "\n"))
            for r in f.rooms {
                let pts = f.polygon(of: r).map { String(format: "(%.2f, %.2f)", $0.x, $0.y) }.joined(separator: " ")
                FaithfulPlanTests.emit("  outline \(r.name.isEmpty ? r.kind.rawValue : r.name): \(pts)")
            }
        }
        // The stages, for the ground floor: as built, then closed into rooms.
        guard let scan = ScanParser.parse(try FaithfulPlanTests.fixture("Belmore164A")) else { return XCTFail("scan") }
        let built = PlanBuilder.build(scan)
        var text = "== 164A stages\n"
        for f in built.floors where f.level == 0 { text += "built " + FaithfulPlanTests.describe(f, walls: true) }
        for f in PlanPipeline.closed(built) where f.level == 0 { text += "closed " + FaithfulPlanTests.describe(f, walls: true) }
        for u in built.unsureWalls { text += String(format: "unsure L%d (%.2f, %.2f)-(%.2f, %.2f)\n", u.level, u.a.x, u.a.y, u.b.x, u.b.y) }
        FaithfulPlanTests.emit(text)
    }
}
