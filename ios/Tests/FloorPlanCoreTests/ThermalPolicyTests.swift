import XCTest
@testable import FloorPlanCore

/// Nominal and fair change nothing, serious quietly does less, and only critical pauses (and saves).
final class ThermalPolicyTests: XCTestCase {
    func testCoolPhoneStartsWithNoAdvice() {
        let b = ThermalPolicy.beforeScan(.nominal, charging: false, battery: 0.8)
        XCTAssertNil(b.advice)
        XCTAssertFalse(b.blocked)
    }

    func testFairPhoneStartsWithoutAWord() {
        let fair = ThermalPolicy.beforeScan(.fair, charging: false, battery: 0.8)
        XCTAssertFalse(fair.blocked)
        XCTAssertNil(fair.advice)
    }

    func testChargingOrLowBatteryAdvisesButStarts() {
        let charging = ThermalPolicy.beforeScan(.nominal, charging: true, battery: 0.8)
        XCTAssertFalse(charging.blocked)
        XCTAssertTrue(charging.advice?.contains("unplug the charger") == true)
        let low = ThermalPolicy.beforeScan(.nominal, charging: false, battery: 0.1)
        XCTAssertFalse(low.blocked)
        XCTAssertNotNil(low.advice)
        // Unknown battery (simulator) says nothing.
        XCTAssertNil(ThermalPolicy.beforeScan(.nominal, charging: false, battery: -1).advice)
    }

    func testOnlyCriticalBlocksStarting() {
        // Jeisson could not even start at serious: a serious phone now starts, with a tip.
        let serious = ThermalPolicy.beforeScan(.serious, charging: false, battery: 1)
        XCTAssertFalse(serious.blocked)
        XCTAssertTrue(serious.advice?.hasPrefix("Phone is warm") == true)
        XCTAssertTrue(ThermalPolicy.beforeScan(.critical, charging: false, battery: 1).blocked)
        XCTAssertTrue(ThermalPolicy.beforeScan(.critical, charging: true, battery: 0.05).blocked)
    }

    func testNominalAndFairAreTheSameAndSilent() {
        for inspection in [false, true] {
            let cool = ThermalPolicy.settings(.nominal, inspection: inspection)
            let fair = ThermalPolicy.settings(.fair, inspection: inspection)
            XCTAssertEqual(cool, fair)
            XCTAssertNil(fair.line)
            XCTAssertFalse(fair.dimScreen)
            XCTAssertFalse(fair.suggestPause)
            XCTAssertFalse(fair.autoPause)
            XCTAssertTrue(fair.wireframe)
        }
    }

    func testLightCaptureWhileCool() {
        let plan = ThermalPolicy.settings(.nominal, inspection: false)
        XCTAssertEqual(plan.videoFPS, 15)
        let inspection = ThermalPolicy.settings(.nominal, inspection: true)
        XCTAssertEqual(inspection.videoFPS, 24)
        // The wireframe at most once a second, and no live AI while scanning.
        for level in [HeatLevel.nominal, .fair, .serious, .critical] {
            for inspecting in [false, true] {
                let s = ThermalPolicy.settings(level, inspection: inspecting)
                XCTAssertGreaterThanOrEqual(s.wireEvery, 1.0)
                XCTAssertFalse(s.liveChecks)
                XCTAssertLessThanOrEqual(s.videoFPS, 24)
            }
        }
        XCTAssertEqual(ThermalPolicy.videoShortSide, 720)
    }

    func testSeriousQuietlyDoesLess() {
        let serious = ThermalPolicy.settings(.serious, inspection: false)
        XCTAssertEqual(serious.videoFPS, 1)
        XCTAssertEqual(serious.meshEvery, 3)
        XCTAssertEqual(serious.wireEvery, 3)
        XCTAssertTrue(serious.wireframe)
        XCTAssertTrue(serious.dimScreen)
        // Silent: no banner, no prompt, no pause.
        XCTAssertNil(serious.line)
        XCTAssertFalse(serious.suggestPause)
        XCTAssertFalse(serious.autoPause)
        XCTAssertEqual(ThermalPolicy.settings(.serious, inspection: true).videoFPS, ThermalPolicy.keyStillFPS)
    }

    func testOnlyCriticalPausesAndSaysSo() {
        for inspection in [false, true] {
            let critical = ThermalPolicy.settings(.critical, inspection: inspection)
            XCTAssertTrue(critical.autoPause)
            XCTAssertEqual(critical.videoFPS, 0)
            XCTAssertEqual(critical.line, "Phone is very hot — paused and saved. Resume when it cools")
        }
        for level in [HeatLevel.nominal, .fair, .serious] {
            XCTAssertFalse(ThermalPolicy.settings(level, inspection: false).autoPause)
        }
    }

    func testResumeIsOfferedOnceBelowCriticalAndNothingElseNags() {
        XCTAssertTrue(ThermalPolicy.canResume(.fair))
        XCTAssertTrue(ThermalPolicy.canResume(.serious))
        XCTAssertFalse(ThermalPolicy.canResume(.critical))
        for level in [HeatLevel.nominal, .fair, .serious, .critical] {
            XCTAssertFalse(ThermalPolicy.offerFloorCoolDown(level))
        }
        XCTAssertFalse(ThermalPolicy.suggestBreak(scanningSeconds: 45 * 60))
        XCTAssertEqual(ThermalPolicy.clock(125), "2:05")
    }

    func testCoolingTipsNameTheCaseAndTheCarAndWarnAboutTheFridge() {
        let tips = ThermalPolicy.coolingTips.joined(separator: " ").lowercased()
        XCTAssertTrue(tips.contains("case"))
        XCTAssertTrue(tips.contains("air conditioning"))
        XCTAssertTrue(tips.contains("never") && tips.contains("fridge") && tips.contains("freezer"))
        XCTAssertTrue(ThermalPolicy.savedAndResumeLine.contains("saved"))
    }

    func testWorkloadLineSaysWhatIsRunning() {
        let cool = ThermalPolicy.workload(ThermalPolicy.settings(.nominal, inspection: false), cameraFormat: "1920x1440@30")
        XCTAssertTrue(cool.contains("video 720p 15 fps"))
        XCTAssertTrue(cool.contains("wireframe every 1 s"))
        XCTAssertTrue(cool.contains("camera 1920x1440@30"))
        let hot = ThermalPolicy.workload(ThermalPolicy.settings(.serious, inspection: false), cameraFormat: "x")
        XCTAssertTrue(hot.contains("stills 1/s"))
        XCTAssertTrue(hot.contains("wireframe every 3 s"))
        XCTAssertTrue(hot.contains("screen dimmed"))
    }

    // MARK: Camera format

    func testPicksTheSmallestThirtyFpsFormatOfTheSameShape() {
        let formats = [
            CameraFormat(width: 1920, height: 1440, fps: 60),
            CameraFormat(width: 1920, height: 1080, fps: 60),
            CameraFormat(width: 3840, height: 2880, fps: 30),
            CameraFormat(width: 1920, height: 1440, fps: 30),
            CameraFormat(width: 1280, height: 720, fps: 30),
            CameraFormat(width: 640, height: 480, fps: 30),
        ]
        // 4:3 like the default; 640×480 is too small for 720p video.
        XCTAssertEqual(CameraFormat.scanPick(formats, defaultFormat: formats[0]), 3)
    }

    func testFallsBackToASmallerPictureWhenThereIsNoThirtyFps() {
        let formats = [
            CameraFormat(width: 1920, height: 1440, fps: 60),
            CameraFormat(width: 1440, height: 1080, fps: 60),
            CameraFormat(width: 1920, height: 1080, fps: 60),
        ]
        XCTAssertEqual(CameraFormat.scanPick(formats, defaultFormat: formats[0]), 1)
        // Nothing smaller of the same shape: the default stays.
        XCTAssertEqual(CameraFormat.scanPick([formats[0], formats[2]], defaultFormat: formats[0]), 0)
        XCTAssertNil(CameraFormat.scanPick([], defaultFormat: nil))
    }

    // MARK: Heat log

    func testHeatLogKeepsItsLastLines() {
        var log: [HeatLogEntry] = []
        for t in 0..<12 {
            HeatLogEntry.append(HeatLogEntry(t: t * 10, state: "fair", running: "video 720p 15 fps"), to: &log, limit: 10)
        }
        XCTAssertEqual(log.count, 10)
        XCTAssertEqual(log.first?.t, 20)
        let entry = HeatLogEntry(t: 5, state: "critical", running: "x", action: "paused and saved")
        XCTAssertEqual(entry.json["action"] as? String, "paused and saved")
        let data = try? JSONEncoder().encode(log)
        XCTAssertEqual(data.flatMap { try? JSONDecoder().decode([HeatLogEntry].self, from: $0) }, log)
    }

    // MARK: Resume

    func testCarriedWallsLandWhereThePhoneNowStands() {
        // Stopped at (2, 3) facing +x; the new axes start at the origin facing −z (−π/2 on the map).
        let old = ScanPose(x: 2, z: 3, y: 1.4, facing: 0)
        let new = ScanPose(x: 0, z: 0, y: 0.1, facing: -Double.pi / 2)
        // The phone's own spot maps onto the new spot.
        let here = ResumeCarry.carry((2, 3), height: 1.4, from: old, to: new)
        XCTAssertEqual(here.x, 0, accuracy: 1e-9)
        XCTAssertEqual(here.z, 0, accuracy: 1e-9)
        XCTAssertEqual(here.height, 0.1, accuracy: 1e-9)
        // A wall a metre in front of the phone is a metre in front of it in the new axes too.
        let ahead = ResumeCarry.carry((3, 3), height: 0, from: old, to: new)
        XCTAssertEqual(ahead.x, 0, accuracy: 1e-9)
        XCTAssertEqual(ahead.z, -1, accuracy: 1e-9)
        XCTAssertEqual(ahead.height, -1.3, accuracy: 1e-9)
    }

    func testRestoreKeepsEveryRoomAndCarriesOnInTheLastAxes() {
        // Three rooms in part 0, one in part 1 (a new floor, same axes), two in part 2 (lost place: new axes).
        let state = ScanResume.restore(rooms: 6, parts: [0, 0, 0, 1, 2, 2], levels: [0, 1, 1], axes: [0, 0, 1])
        XCTAssertEqual(state.roomParts.count, 6)
        XCTAssertEqual(state.part, 2)
        XCTAssertEqual(state.axes, 1)
        XCTAssertEqual(state.onMap, [4, 5])
        // Same axes all along: every room is on the map.
        let one = ScanResume.restore(rooms: 4, parts: [0, 0, 1, 1], levels: [0, 1], axes: [0, 0])
        XCTAssertEqual(one.onMap, [0, 1, 2, 3])
        XCTAssertEqual(one.part, 1)
        XCTAssertEqual(one.partLevels, [0, 1])
    }

    func testRestoreFillsInAnOlderCheckpoint() {
        // No sidecar at all: every room is part 0 and all of them are kept and shown.
        let bare = ScanResume.restore(rooms: 3, parts: [], levels: [], axes: nil)
        XCTAssertEqual(bare.roomParts, [0, 0, 0])
        XCTAssertEqual(bare.partLevels, [0])
        XCTAssertEqual(bare.partAxes, [0])
        XCTAssertEqual(bare.onMap, [0, 1, 2])
        // Parts but no axes: each part is taken to have its own.
        let old = ScanResume.restore(rooms: 3, parts: [0, 1, 1], levels: [0, 0], axes: nil)
        XCTAssertEqual(old.partAxes, [0, 1])
        XCTAssertEqual(old.onMap, [1, 2])
    }
}
