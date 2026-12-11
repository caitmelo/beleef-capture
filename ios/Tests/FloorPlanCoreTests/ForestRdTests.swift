import XCTest
@testable import FloorPlanCore

/// 1178 Forest Rd, Lugarno (`ForestRd.json`, 11 Dec): the owner scanned the ground floor only. The app went to the
/// background 38 s in and carried on; from about 500 s in (the kitchen and the family room) the phone's own idea of
/// where it was had turned about 84° and slid several metres, so RoomPlan drew the kitchen beyond the glass doors,
/// where the alfresco is, and the kitchen corner of the open plan came out as "Living". The fixture keeps the scan as
/// the phone saved it, without the video, RoomPlan's per-room copies and core models.
final class ForestRdTests: XCTestCase {
    func testForestRdPipelineOutput() throws {
        let run = try FaithfulPlanTests.pipeline("ForestRd", commercial: false)
        RealScanHomeTests.report("1178 Forest Rd", run)
    }
}
