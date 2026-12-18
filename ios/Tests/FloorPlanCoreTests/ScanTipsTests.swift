import XCTest
@testable import FloorPlanCore

/// The short tips on the coach pill: dark walls, a lost place, Low Power Mode (93 Clarke St).
final class ScanTipsTests: XCTestCase {
    /// Matte black walls in a lit room, few walls found, for four seconds: the tip shows once.
    func testDarkWallsInALitRoomShowTheTipOnce() {
        var watch = DarkWallWatch()
        var shown: [Double] = []
        for t in stride(from: 0.0, through: 20.0, by: 1.0) {
            if watch.note(luma: 0.12, ambient: 800, walls: 1, now: t) { shown.append(t) }
        }
        XCTAssertEqual(shown, [4])
        // A new stretch: it may show again.
        watch.newStretch()
        var again = false
        for t in stride(from: 30.0, through: 36.0, by: 1.0) where watch.note(luma: 0.12, ambient: 800, walls: 0, now: t) { again = true }
        XCTAssertTrue(again)
    }

    /// A dark room is the light, not the walls ("Turn the lights on" says that); bright walls never show it.
    func testADarkRoomOrBrightWallsDoNotShowIt() {
        var dim = DarkWallWatch(), bright = DarkWallWatch()
        for t in stride(from: 0.0, through: 20.0, by: 1.0) {
            XCTAssertFalse(dim.note(luma: 0.1, ambient: 80, walls: 0, now: t))
            XCTAssertFalse(bright.note(luma: 0.55, ambient: 800, walls: 0, now: t))
        }
    }

    /// Walls coming in steadily: the scanner is coping, so nothing is said. Stuck for a while: it is.
    func testWallsComingInKeepItQuietUntilTheyStop() {
        var watch = DarkWallWatch()
        var walls = 3
        for t in stride(from: 0.0, through: 14.0, by: 1.0) {
            if Int(t) % 3 == 0 { walls += 1 }
            XCTAssertFalse(watch.note(luma: 0.12, ambient: 800, walls: walls, now: t), "at \(t) s")
        }
        var shown = false
        for t in stride(from: 15.0, through: 30.0, by: 1.0) where watch.note(luma: 0.12, ambient: 800, walls: walls, now: t) { shown = true }
        XCTAssertTrue(shown)
    }

    /// A shadow for a second or two is never enough.
    func testAShortDarkMomentIsNotEnough() {
        var watch = DarkWallWatch()
        var shown = false
        for t in stride(from: 0.0, through: 20.0, by: 1.0) {
            let dark = Int(t) % 4 < 2
            if watch.note(luma: dark ? 0.1 : 0.5, ambient: 800, walls: 0, now: t) { shown = true }
        }
        XCTAssertFalse(shown)
    }

    func testLostPlaceAndLowPowerLines() {
        XCTAssertEqual(ScanTips.afterStop(kind: "worldTrackingFailure"), "Lost its place — walk back to a room already outlined")
        XCTAssertNil(ScanTips.afterStop(kind: "deviceTooHot"))
        // The camera still knows where it is: no walking back, and the restart is only "saved, carrying on".
        XCTAssertNil(ScanTips.afterStop(kind: "worldTrackingFailure", tracking: true))
        XCTAssertEqual(ScanTips.afterStop(kind: "worldTrackingFailure", tracking: false), ScanTips.lostPlace)
        XCTAssertEqual(ScanTips.stopLine(kind: "worldTrackingFailure", line: "x", tracking: true), ScanTips.restartedLine)
        XCTAssertEqual(ScanTips.stopLine(kind: "worldTrackingFailure", line: "x", tracking: false), "x")
        XCTAssertEqual(ScanTips.stopLine(kind: "deviceTooHot", line: "x", tracking: true), "x")
        XCTAssertEqual(ScanTips.atStart(lowPowerMode: true), "Low Power Mode slows scanning — turn it off")
        XCTAssertNil(ScanTips.atStart(lowPowerMode: false))
        XCTAssertEqual(DarkWallWatch.line, "Dark walls: go slower and stay 1–2 m away")
    }

    /// A tip stays a few seconds; a newer one replaces it.
    func testTheTipTimerShowsALineForAFewSeconds() {
        var timer = TipTimer()
        XCTAssertNil(timer.current(0))
        timer.show(ScanTips.lostPlace, now: 10)
        XCTAssertEqual(timer.current(12), ScanTips.lostPlace)
        XCTAssertNil(timer.current(10 + ScanTips.showSeconds + 0.1))
        timer.show(ScanTips.lostPlace, now: 20)
        timer.show(DarkWallWatch.line, now: 21)
        XCTAssertEqual(timer.current(22), DarkWallWatch.line)
    }
}
