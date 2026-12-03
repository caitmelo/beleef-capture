import XCTest
@testable import FloorPlanCore

/// The phone does less as it warms, and the scan never stops for heat until the phone is critical.
final class ThermalPolicyTests: XCTestCase {
    func testCoolPhoneStartsWithNoAdvice() {
        let b = ThermalPolicy.beforeScan(.nominal, charging: false, battery: 0.8)
        XCTAssertNil(b.advice)
        XCTAssertFalse(b.blocked)
    }

    func testWarmChargingOrLowBatteryAdvisesButStarts() {
        let warm = ThermalPolicy.beforeScan(.fair, charging: false, battery: 0.8)
        XCTAssertFalse(warm.blocked)
        XCTAssertTrue(warm.advice?.hasPrefix("Phone is warm") == true)
        let charging = ThermalPolicy.beforeScan(.nominal, charging: true, battery: 0.8)
        XCTAssertFalse(charging.blocked)
        XCTAssertTrue(charging.advice?.contains("unplug the charger") == true)
        let low = ThermalPolicy.beforeScan(.nominal, charging: false, battery: 0.1)
        XCTAssertFalse(low.blocked)
        XCTAssertNotNil(low.advice)
        // Unknown battery (simulator) says nothing.
        XCTAssertNil(ThermalPolicy.beforeScan(.nominal, charging: false, battery: -1).advice)
    }

    func testTooHotBlocksStarting() {
        XCTAssertTrue(ThermalPolicy.beforeScan(.serious, charging: false, battery: 1).blocked)
        XCTAssertTrue(ThermalPolicy.beforeScan(.critical, charging: true, battery: 0.05).blocked)
    }

    func testLadderDoesLessAsItWarms() {
        let cool = ThermalPolicy.settings(.nominal, inspection: false)
        XCTAssertEqual(cool.videoFPS, 24)
        XCTAssertEqual(cool.meshEvery, 2)
        XCTAssertFalse(cool.liveChecks)
        let fair = ThermalPolicy.settings(.fair, inspection: false)
        XCTAssertEqual(fair.videoFPS, 15)
        XCTAssertEqual(fair.meshEvery, 4)
        let serious = ThermalPolicy.settings(.serious, inspection: false)
        XCTAssertEqual(serious.videoFPS, 0)
        XCTAssertNil(serious.meshEvery)
        XCTAssertFalse(serious.wireframe)
        XCTAssertTrue(serious.suggestPause)
        XCTAssertFalse(serious.autoPause)
        XCTAssertEqual(serious.line, "Phone is warm — video paused so scanning can continue")
        let critical = ThermalPolicy.settings(.critical, inspection: true)
        XCTAssertTrue(critical.autoPause)
        XCTAssertEqual(critical.videoFPS, 0)
    }

    func testInspectionsKeepChecksOnlyWhileCool() {
        XCTAssertTrue(ThermalPolicy.settings(.nominal, inspection: true).liveChecks)
        XCTAssertFalse(ThermalPolicy.settings(.serious, inspection: true).liveChecks)
        XCTAssertGreaterThan(ThermalPolicy.settings(.serious, inspection: true).videoFPS, 0)
    }

    func testResumeFloorsAndBreaks() {
        XCTAssertTrue(ThermalPolicy.canResume(.fair))
        XCTAssertFalse(ThermalPolicy.canResume(.serious))
        XCTAssertFalse(ThermalPolicy.offerFloorCoolDown(.nominal))
        XCTAssertTrue(ThermalPolicy.offerFloorCoolDown(.fair))
        XCTAssertFalse(ThermalPolicy.suggestBreak(scanningSeconds: 19 * 60))
        XCTAssertTrue(ThermalPolicy.suggestBreak(scanningSeconds: 20 * 60))
        XCTAssertEqual(ThermalPolicy.clock(125), "2:05")
    }
}
