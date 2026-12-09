import XCTest
@testable import FloorPlanCore

/// Tapping a thing on the plan plays the moment of the scan video it was filmed: from the scan's
/// `seenAt` notes, or from the camera's recorded path for older scans.
final class ElementWatchTests: XCTestCase {
    private let wallID = UUID(), doorID = UUID(), bedID = UUID(), otherWallID = UUID()

    private var items: [ElementWatch.Item] {
        [ElementWatch.Item(id: wallID, kind: .wall, point: Point2(2, 0)),
         ElementWatch.Item(id: otherWallID, kind: .wall, point: Point2(4, 2)),
         ElementWatch.Item(id: doorID, kind: .door, point: Point2(4, 1)),
         ElementWatch.Item(id: bedID, kind: .object, point: Point2(2, 2))]
    }

    func testSeenAtIsReadFromTheScanNotes() {
        let json = """
        {"structure": {}, "beleef": {"seenAt": {"\(wallID.uuidString)": [12.5, 40], "\(doorID.uuidString)": [7], "nonsense": [1, 2]}}}
        """
        let seen = ElementWatch.seenAt(scanFile: Data(json.utf8))
        XCTAssertEqual(seen[wallID], [12.5, 40])
        XCTAssertEqual(seen[doorID], [7, 7])
        XCTAssertEqual(seen.count, 2)
        XCTAssertTrue(ElementWatch.seenAt(fromNotes: [:]).isEmpty)
    }

    func testSeenAtGivesTheFirstMomentOfTheMatchingThing() {
        let watch = ElementWatch(items: items, seenAt: [wallID: [12, 30], otherWallID: [50, 60], doorID: [20, 25], bedID: [33, 34]])
        XCTAssertEqual(watch.moment(for: .wall(Point2(0, 0.05), Point2(4, 0.05))), 12)
        XCTAssertEqual(watch.moment(for: .point(Point2(4.1, 1), .door)), 20)
        // A window on the plan where RoomPlan saw a door is still the same thing.
        XCTAssertEqual(watch.moment(for: .point(Point2(4, 1.1), .window)), 20)
        XCTAssertEqual(watch.moment(for: .point(Point2(2.3, 2), .object)), 33)
        // A room: the first thing seen inside it.
        let room = [Point2(0.5, 0.5), Point2(3.5, 0.5), Point2(3.5, 2.8), Point2(0.5, 2.8)]
        XCTAssertEqual(watch.moment(for: .room(UUID(), room)), 33)
        XCTAssertEqual(ElementWatch.start(at: 12), 10)
        XCTAssertEqual(ElementWatch.start(at: 1), 0)
    }

    func testCalibrationScaleIsApplied() {
        let watch = ElementWatch(items: items, seenAt: [bedID: [33, 34]])
        // The plan was stretched by 10 %: the bed is drawn at (2.2, 2.2).
        XCTAssertEqual(watch.moment(for: .point(Point2(2.2, 2.2), .object), scale: 1.1), 33)
    }

    func testNothingNearbyGivesNoMoment() {
        let watch = ElementWatch(items: items, seenAt: [bedID: [33, 34]])
        XCTAssertNil(watch.moment(for: .point(Point2(9, 9), .object)))
        XCTAssertNil(ElementWatch().moment(for: .point(Point2(2, 2), .object)))
    }

    func testOlderScansUseTheNearestCameraFacingIt() {
        // Heading 0 looks up the page (towards smaller y); π/2 looks right.
        let poses = [
            RoomLocator.Pose(time: 5, x: 2, y: 2.5, heading: .pi),      // right beside the bed, facing away (down the page)
            RoomLocator.Pose(time: 10, x: 2, y: 5, heading: 0),         // 3 m below it, looking at it
            RoomLocator.Pose(time: 15, x: 2, y: 3.5, heading: 0),       // 1.5 m below it, looking at it: best
            RoomLocator.Pose(time: 20, x: 0.5, y: 2, heading: -.pi / 2) // 1.5 m left of it, looking away
        ]
        let watch = ElementWatch(items: items, poses: poses)
        XCTAssertEqual(watch.moment(for: .point(Point2(2, 2), .object)), 15)
        // No pose faces it: no moment.
        let away = ElementWatch(poses: [RoomLocator.Pose(time: 3, x: 2, y: 5, heading: .pi)])
        XCTAssertNil(away.moment(for: .point(Point2(2, 2), .object)))
        // Notes win over the camera path when the thing is in them.
        let both = ElementWatch(items: items, seenAt: [bedID: [40, 41]], poses: poses)
        XCTAssertEqual(both.moment(for: .point(Point2(2, 2), .object)), 40)
        // A wall is looked for at its middle.
        XCTAssertEqual(watch.moment(for: .wall(Point2(1, 2), Point2(3, 2))), 15)
    }

    func testCameraOnAnotherLevelIsSkipped() {
        let poses = [
            RoomLocator.Pose(time: 8, x: 2, y: 3, heading: 0, height: 4.2),  // upstairs, right over it
            RoomLocator.Pose(time: 30, x: 2, y: 5, heading: 0, height: 1.4)
        ]
        let watch = ElementWatch(poses: poses, floorHeights: [0, 2.8])
        XCTAssertEqual(watch.moment(for: .point(Point2(2, 2), .object), level: 0), 30)
        XCTAssertEqual(watch.moment(for: .point(Point2(2, 2), .object)), 8)
    }

    func testForwardFollowsTheHeading() {
        let up = ElementWatch.forward(0), right = ElementWatch.forward(.pi / 2)
        XCTAssertEqual(up.x, 0, accuracy: 1e-9)
        XCTAssertEqual(up.y, -1, accuracy: 1e-9)
        XCTAssertEqual(right.x, 1, accuracy: 1e-9)
        XCTAssertEqual(right.y, 0, accuracy: 1e-9)
    }

    func testItemsArePlacedWithThePlanTransform() {
        var scan = ScanData()
        var wall = ScanSurface(kind: .wall, center: Point2(1, 0), axis: Point2(1, 0), width: 2, height: 2.6, centerY: 1.3, story: 0)
        wall.identifier = wallID
        let unnamed = ScanSurface(kind: .wall, center: Point2(0, 1), axis: Point2(0, 1), width: 2, height: 2.6, centerY: 1.3, story: 0)
        scan.surfaces = [wall, unnamed]
        scan.objects = [ScanObject(category: "bed", center: Point2(3, 3), rotation: 0, width: 1.5, depth: 2, story: 0, identifier: bedID)]
        let found = ElementWatch.items(in: scan, transform: PlanTransform(shift: Point2(1, 1)))
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found.first { $0.id == wallID }?.point, Point2(0, -1))
        XCTAssertEqual(found.first { $0.id == bedID }?.kind, .object)
        XCTAssertEqual(found.first { $0.id == bedID }?.point, Point2(2, 2))
    }
}
