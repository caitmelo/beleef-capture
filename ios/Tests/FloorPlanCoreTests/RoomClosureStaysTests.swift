import XCTest
@testable import FloorPlanCore

final class RoomClosureStaysTests: XCTestCase {
    private let square = [Point2(0, 0), Point2(4, 0), Point2(4, 3), Point2(0, 3)]

    func testWallOnAClosedRoomStaysDoneAfterWalkingOn() {
        let wall = RoomClosure.Segment(Point2(0.1, 0.05), Point2(3.9, -0.1))
        XCTAssertTrue(RoomClosure.lies(wall, on: square, within: 0.35))
    }

    func testWallElsewhereIsNotDone() {
        let wall = RoomClosure.Segment(Point2(6, 0), Point2(9, 0))
        XCTAssertFalse(RoomClosure.lies(wall, on: square, within: 0.35))
    }

    func testCentreIsInsideTheRoom() {
        let c = RoomClosure.centre(square)
        XCTAssertEqual(c.x, 2, accuracy: 1e-9)
        XCTAssertEqual(c.y, 1.5, accuracy: 1e-9)
        XCTAssertTrue(RoomClosure.contains(square, c))
        XCTAssertFalse(RoomClosure.contains(square, Point2(10, 10)))
    }
}
