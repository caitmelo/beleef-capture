import XCTest
@testable import FloorPlanCore

/// "What's this?" shows a picture of the thing asked about, cut from the camera frame with its outline on.
final class QuestionShotTests: XCTestCase {
    /// A camera at the origin, 1.5 m up, looking along −z (ARKit's way), with a 1000 × 750 picture.
    private func camera() -> GroundCamera {
        GroundCamera(position: Vec3(0, 1.5, 0), right: Vec3(1, 0, 0), up: Vec3(0, 1, 0), back: Vec3(0, 0, 1),
                     fx: 800, fy: 800, cx: 500, cy: 375, width: 1000, height: 750)
    }

    private func cupboard(x: Double = 0, z: Double = -5) -> LiveThing {
        LiveThing(id: UUID(), kind: .object, category: "storage", x: x, y: 1.0, z: z, width: 0.8, height: 2.0, depth: 0.6)
    }

    func testTheCutHoldsTheThingWithRoomAroundIt() throws {
        let thing = cupboard()
        let cut = try XCTUnwrap(QuestionShot.cut(thing, camera: camera()))
        // Inside the picture.
        XCTAssertGreaterThanOrEqual(cut.x, 0)
        XCTAssertGreaterThanOrEqual(cut.y, 0)
        XCTAssertLessThanOrEqual(cut.x + cut.width, 1000 + 1e-9)
        XCTAssertLessThanOrEqual(cut.y + cut.height, 750 + 1e-9)
        // Every corner of the box lands inside the cut, with a margin; twelve edges are drawn.
        XCTAssertEqual(cut.edges.count, 12)
        for edge in cut.edges {
            for p in edge {
                XCTAssertGreaterThan(p.x, 0)
                XCTAssertGreaterThan(p.y, 0)
                XCTAssertLessThan(p.x, cut.width)
                XCTAssertLessThan(p.y, cut.height)
            }
        }
        // Much smaller than the whole picture: it is about this thing.
        XCTAssertLessThan(cut.width * cut.height, 1000 * 750 * 0.6)
    }

    /// The middle of the box projects to the middle of the picture when it is straight ahead.
    func testAPointStraightAheadIsInTheMiddle() throws {
        let p = try XCTUnwrap(QuestionShot.project(Vec3(0, 1.5, -2), camera: camera()))
        XCTAssertEqual(p.x, 500, accuracy: 1e-9)
        XCTAssertEqual(p.y, 375, accuracy: 1e-9)
        // Higher up is higher in the picture (smaller y).
        let up = try XCTUnwrap(QuestionShot.project(Vec3(0, 2.5, -2), camera: camera()))
        XCTAssertLessThan(up.y, 375)
    }

    /// Behind the camera or out of the picture: no cut, so the card shows the whole frame with no outline.
    func testBehindTheCameraOrOutOfViewGivesNoCut() {
        XCTAssertNil(QuestionShot.cut(cupboard(z: 3), camera: camera()))
        XCTAssertNil(QuestionShot.cut(cupboard(x: 40, z: -3), camera: camera()))
        XCTAssertNil(QuestionShot.project(Vec3(0, 1.5, 1), camera: camera()))
    }

    /// The box's corners: eight, the thing's size, turned with its heading.
    func testTheBoxCorners() {
        var thing = cupboard()
        thing.heading = Double.pi / 2
        let c = QuestionShot.corners(of: thing)
        XCTAssertEqual(c.count, 8)
        let xs = c.map(\.x), zs = c.map(\.z), ys = c.map(\.y)
        // Turned a quarter: its width runs along z, its depth along x.
        XCTAssertEqual((zs.max() ?? 0) - (zs.min() ?? 0), 0.8, accuracy: 1e-9)
        XCTAssertEqual((xs.max() ?? 0) - (xs.min() ?? 0), 0.6, accuracy: 1e-9)
        XCTAssertEqual((ys.max() ?? 0) - (ys.min() ?? 0), 2.0, accuracy: 1e-9)
    }
}
