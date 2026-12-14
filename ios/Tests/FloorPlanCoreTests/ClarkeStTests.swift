import XCTest
@testable import FloorPlanCore

/// 93 Clarke St, Peakhurst (`ClarkeSt.json`, 14 Dec): an office on one floor with matte black walls and black
/// joinery, glass partitions and floor-to-ceiling windows in strong sun. The fixture keeps the scan as the phone
/// saved it, without the video, RoomPlan's per-room copies and core models.
final class ClarkeStTests: XCTestCase {
    func testClarkeStPipelineOutput() throws {
        let run = try FaithfulPlanTests.pipeline("ClarkeSt", commercial: true)
        RealScanHomeTests.report("93 Clarke St", run)
        FaithfulPlanTests.emit("93 Clarke St as built:\n" + run.raw.map { FaithfulPlanTests.describe($0, walls: true) }.joined())
        for f in run.project.floors {
            FaithfulPlanTests.emit((f.checks ?? []).map { "  check \($0.kind): \($0.text)" }.joined(separator: "\n"))
        }
    }
}
