import XCTest
@testable import FloorPlanCore

/// "Turn the lights on": low light for over two seconds, said once a room.
final class DarkWatchTests: XCTestCase {
    func testDarkOnlyAfterTwoSeconds() {
        var w = DarkWatch()
        XCTAssertFalse(w.note(intensity: 60, now: 0))
        XCTAssertFalse(w.note(intensity: 60, now: 1.5))
        XCTAssertTrue(w.note(intensity: 60, now: 2.1))
    }

    func testAQuickShadowIsNotDark() {
        var w = DarkWatch()
        _ = w.note(intensity: 60, now: 0)
        _ = w.note(intensity: 600, now: 1)
        XCTAssertFalse(w.note(intensity: 60, now: 2.5))
        XCTAssertFalse(w.note(intensity: 60, now: 4))
        XCTAssertTrue(w.note(intensity: 60, now: 4.6))
    }

    func testStaysDarkUntilClearlyLit() {
        var w = DarkWatch()
        _ = w.note(intensity: 50, now: 0)
        XCTAssertTrue(w.note(intensity: 50, now: 3))
        XCTAssertTrue(w.note(intensity: 150, now: 4), "a little brighter is still dark")
        XCTAssertFalse(w.note(intensity: 400, now: 5))
    }

    func testSaidOnceARoom() {
        var w = DarkWatch()
        XCTAssertFalse(w.shouldSpeak(), "not while light")
        _ = w.note(intensity: 50, now: 0)
        _ = w.note(intensity: 50, now: 3)
        XCTAssertTrue(w.shouldSpeak())
        XCTAssertFalse(w.shouldSpeak())
        _ = w.note(intensity: 500, now: 4)
        _ = w.note(intensity: 50, now: 5)
        _ = w.note(intensity: 50, now: 8)
        XCTAssertFalse(w.shouldSpeak(), "same room: once")
        w.newRoom()
        XCTAssertTrue(w.shouldSpeak())
    }

    func testThePillSaysItAndTheVoiceLeavesItToTheScan() {
        XCTAssertEqual(ScanCue.dark.rawValue, DarkWatch.line)
        XCTAssertNil(CoachVoiceLines.spoken(for: ScanCue.dark.rawValue))
    }
}
