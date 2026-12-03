import XCTest
@testable import FloorPlanCore

final class LevelSeparationTests: XCTestCase {
    private func wall(_ a: Point2, _ b: Point2, story: Int = 0, base: Double = 0) -> ScanSurface {
        ScanSurface(kind: .wall, center: (a + b) / 2, axis: (b - a).normalized, width: a.distance(to: b),
                    height: 2.7, centerY: base + 1.35, story: story)
    }

    /// The four walls of a box, turned by `degrees` about its own middle.
    private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, turned degrees: Double = 0, story: Int = 0, base: Double = 0) -> [ScanSurface] {
        let mid = Point2(x + w / 2, y + h / 2)
        let a = degrees * Double.pi / 180
        func t(_ p: Point2) -> Point2 {
            let d = p - mid
            return Point2(d.x * cos(a) - d.y * sin(a), d.x * sin(a) + d.y * cos(a)) + mid
        }
        let c = [Point2(x, y), Point2(x + w, y), Point2(x + w, y + h), Point2(x, y + h)].map(t)
        return (0..<4).map { wall(c[$0], c[($0 + 1) % 4], story: story, base: base) }
    }

    /// A floor with a room inside it: outer box plus one dividing wall.
    private func floorOfWalls(turned degrees: Double, story: Int = 0) -> [ScanSurface] {
        var walls = box(0, 0, 14, 7, turned: degrees, story: story)
        let mid = Point2(7, 3.5)
        let a = degrees * Double.pi / 180
        func t(_ p: Point2) -> Point2 {
            let d = p - mid
            return Point2(d.x * cos(a) - d.y * sin(a), d.x * sin(a) + d.y * cos(a)) + mid
        }
        walls.append(wall(t(Point2(5, 0)), t(Point2(5, 7)), story: story))
        walls.append(wall(t(Point2(9, 0)), t(Point2(9, 7)), story: story))
        return walls
    }

    func testOverlapShareOfTwoBoxes() {
        let a = LevelSeparation.footprint(box(0, 0, 10, 10))
        let b = LevelSeparation.footprint(box(5, 0, 10, 10))
        XCTAssertEqual(LevelSeparation.overlapShare(a, b), 0.5, accuracy: 0.05)
        let far = LevelSeparation.footprint(box(30, 0, 10, 10))
        XCTAssertEqual(LevelSeparation.overlapShare(a, far), 0, accuracy: 0.001)
    }

    /// The scan that went wrong: the upper floor came back at the ground floor's height, turned 28°
    /// and lying over it. It has to become two levels, each square.
    func testTwoFloorsTurnedOverEachOtherBecomeTwoLevels() {
        var scan = ScanData()
        scan.surfaces = floorOfWalls(turned: -14) + floorOfWalls(turned: 14)
        XCTAssertEqual(scan.stories.count, 1)
        let made = LevelSeparation.splitTurnedLevels(&scan)
        XCTAssertEqual(made, 1)
        XCTAssertEqual(scan.stories.count, 2)
        // Each level's walls now run along the same two directions.
        let all = scan.surfaces.filter { $0.kind == .wall }
        let main = LevelSeparation.mainDirection(all.filter { $0.story == scan.stories[0] }) ?? 0
        for w in all {
            XCTAssertLessThan(LevelSeparation.apart(LevelSeparation.folded(w.axis), main), 1.0)
        }
        // Six walls each: nothing was lost or doubled.
        XCTAssertEqual(all.filter { $0.story == scan.stories[0] }.count, 6)
        XCTAssertEqual(all.filter { $0.story == scan.stories[1] }.count, 6)
    }

    func testTheWholeBuildKeepsThemApart() {
        var scan = ScanData()
        scan.surfaces = floorOfWalls(turned: -14) + floorOfWalls(turned: 14)
        let result = PlanBuilder.build(scan)
        XCTAssertEqual(result.floors.count, 2)
        XCTAssertEqual(result.diagnostic.levelsSplit, 1)
    }

    /// One floor with a wing at an angle beside it is one floor: the two parts don't lie over each other.
    func testAnAngledWingIsNotAnotherLevel() {
        var scan = ScanData()
        scan.surfaces = floorOfWalls(turned: 0) + box(20, 0, 14, 7, turned: 28)
        XCTAssertEqual(LevelSeparation.splitTurnedLevels(&scan), 0)
        XCTAssertEqual(scan.stories.count, 1)
    }

    /// A sunken lounge half a metre down, which the scanner called another level, is the same level.
    func testASunkenRoomStaysOnItsLevel() {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 12, 8) + [wall(Point2(6, 0), Point2(6, 8))]
        scan.surfaces += box(12, 0, 4, 4, story: 1, base: -0.5)
        PlanBuilder.regroupStories(&scan)
        XCTAssertEqual(scan.stories.count, 1)
    }

    /// The scanner's own two levels lying over each other stay two, even when their heights agree.
    func testStackedLevelsAtOneHeightStayApart() {
        var scan = ScanData()
        scan.surfaces = floorOfWalls(turned: 0, story: 0) + floorOfWalls(turned: 0, story: 1)
        XCTAssertTrue(LevelSeparation.storiesAreStacked(scan))
        PlanBuilder.regroupStories(&scan)
        XCTAssertEqual(scan.stories.count, 2)
    }

    /// The scanner's two levels, one turned 20° against the other, both come out square.
    func testEachLevelIsSquaredToTheSameDirections() {
        var scan = ScanData()
        scan.surfaces = floorOfWalls(turned: 0, story: 0) + floorOfWalls(turned: 20, story: 1)
        XCTAssertEqual(LevelSeparation.squareLevelsTogether(&scan), 1)
        for w in scan.surfaces {
            XCTAssertLessThan(LevelSeparation.apart(LevelSeparation.folded(w.axis), 0), 0.5)
        }
    }

    /// Two parts scanned on different tracked floors, in one set of axes, are different levels.
    /// (In one set of axes heights can be trusted, so the upper part stands a storey higher.)
    func testTrackedFloorsAreNeverMerged() {
        var ground = ScanData()
        ground.surfaces = floorOfWalls(turned: 0)
        ground.trackedLevel = 0
        ground.axes = 0
        var upper = ScanData()
        upper.surfaces = floorOfWalls(turned: 0).map { s in
            var s = s
            s.centerY += 2.9
            return s
        }
        upper.trackedLevel = 1
        upper.axes = 0
        ground.pieces = [upper]
        let result = PlanBuilder.build(ground)
        XCTAssertEqual(result.floors.count, 2)
        XCTAssertEqual(Set(result.floors.map(\.level)), [0, 1])
    }

    /// An upper floor scanned after the camera lost its place has axes of its own. It is squared to
    /// the home and set over the ground floor as its own level, not left out and not laid on top.
    func testAFloorInItsOwnAxesIsPlacedAsItsOwnLevel() {
        var ground = ScanData()
        ground.surfaces = floorOfWalls(turned: 0)
        ground.trackedLevel = 0
        ground.axes = 0
        var upper = ScanData()
        upper.surfaces = floorOfWalls(turned: 28).map { s in
            var s = s
            s.center = s.center + Point2(40, -15)
            return s
        }
        upper.trackedLevel = 1
        upper.axes = 1
        ground.pieces = [upper]
        let result = PlanBuilder.build(ground)
        XCTAssertEqual(result.floors.count, 2)
        XCTAssertTrue(result.loosePieces.isEmpty)
        // The two floors sit over each other (their bounds overlap), each on its own level.
        let boxes = result.floors.compactMap(\.bounds)
        XCTAssertEqual(boxes.count, 2)
        if boxes.count == 2 {
            XCTAssertLessThan(abs(boxes[0].min.x - boxes[1].min.x), 1.0)
            XCTAssertLessThan(abs(boxes[0].min.y - boxes[1].min.y), 1.0)
        }
    }
}
