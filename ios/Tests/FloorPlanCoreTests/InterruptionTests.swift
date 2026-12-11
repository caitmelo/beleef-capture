import XCTest
@testable import FloorPlanCore

/// A call, the app in the background, a flat battery, a full phone: the scan so far is always kept.
final class InterruptionTests: XCTestCase {
    func testBatteryWhileScanning() {
        XCTAssertEqual(CaptureGuard.batteryWhileScanning(level: 0.5, charging: false), .fine)
        XCTAssertEqual(CaptureGuard.batteryWhileScanning(level: 0.14, charging: false), .save)
        XCTAssertEqual(CaptureGuard.batteryWhileScanning(level: 0.09, charging: false), .stop)
        XCTAssertEqual(CaptureGuard.batteryWhileScanning(level: 0.05, charging: true), .fine, "plugged in")
        XCTAssertEqual(CaptureGuard.batteryWhileScanning(level: -1, charging: false), .fine, "unknown")
        XCTAssertTrue(CaptureGuard.batteryStopLine.contains("saved"))
    }

    func testWarnedBeforeStarting() {
        XCTAssertNotNil(CaptureGuard.battery(level: 0.19, charging: false).message)
        XCTAssertNil(CaptureGuard.battery(level: 0.5, charging: false).message)
        // Under 2 GB free: warned (and under 1.5 GB not started at all).
        XCTAssertNotNil(CaptureGuard.storage(freeBytes: 1_900_000_000).message)
        XCTAssertTrue(CaptureGuard.storage(freeBytes: 1_000_000_000).blocks)
        XCTAssertEqual(CaptureGuard.storage(freeBytes: 20_000_000_000), .ok)
    }

    func testStorageFullMidScanSaves() {
        XCTAssertTrue(CaptureGuard.storageWhileScanning(freeBytes: 100_000_000).blocks)
        XCTAssertFalse(CaptureGuard.storageWhileScanning(freeBytes: 400_000_000).blocks)
        XCTAssertNotNil(CaptureGuard.storageWhileScanning(freeBytes: 400_000_000).message)
    }

    func testBackFromTheBackground() {
        XCTAssertFalse(CaptureGuard.asksAfterBackground(seconds: 4), "a glance away carries on")
        XCTAssertTrue(CaptureGuard.asksAfterBackground(seconds: 60), "a call: carry on, or finish")
        XCTAssertEqual(CaptureGuard.carryOn, "Carry on scanning")
        XCTAssertEqual(CaptureGuard.finishWithWhatsThere, "Finish with what's there")
    }
}
