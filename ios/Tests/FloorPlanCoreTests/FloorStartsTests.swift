import XCTest
@testable import FloorPlanCore

final class FloorStartsTests: XCTestCase {
    func testEachFloorClosesOnItsOwnStart() {
        var s = FloorStarts()
        XCTAssertTrue(s.note(level: 0, here: Vec3(0, 0, 0)))
        s.note(level: 0, here: Vec3(8, 0, 0))
        XCTAssertTrue(s.isBack(level: 0, here: Vec3(0.5, 0, 0)))
        // Upstairs gets its own start, right where that floor was confirmed.
        XCTAssertTrue(s.note(level: 1, here: Vec3(3, 2.8, 4)))
        XCTAssertFalse(s.note(level: 1, here: Vec3(3, 2.8, 4)))
        s.note(level: 1, here: Vec3(3, 2.8, 12))
        // Standing above the ground floor's start is not "back" upstairs; the floor's own start is.
        XCTAssertFalse(s.isBack(level: 1, here: Vec3(0, 2.8, 0)))
        XCTAssertTrue(s.isAway(level: 1, here: Vec3(0, 2.8, 0)))
        XCTAssertTrue(s.isBack(level: 1, here: Vec3(3.4, 2.8, 4.3)))
        XCTAssertFalse(s.isAway(level: 1, here: Vec3(3.4, 2.8, 4.3)))
    }

    func testResetTakesTheStartAfresh() {
        var s = FloorStarts()
        s.note(level: 1, here: Vec3(0, 3, 0))
        s.reset(level: 1)
        XCTAssertTrue(s.note(level: 1, here: Vec3(5, 3, 5)))
        XCTAssertEqual(s.starts[1], Vec3(5, 3, 5))
    }
}
