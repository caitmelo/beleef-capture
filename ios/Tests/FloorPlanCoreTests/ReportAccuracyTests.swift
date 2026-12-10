import XCTest
@testable import FloorPlanCore

/// 166 Belmore Rd ingoing (10 Dec): the meeting room's rows described the kitchenette upstairs, an
/// "Undamaged N" was given to a floor for the cables lying on it, Fire and services was left blank,
/// and photos of a sofa and of people were used for walls. Each rule is checked on made-up data.
final class ReportAccuracyTests: XCTestCase {
    private func floor(_ name: String, level: Int, _ rects: [[Point2]]) -> Floor {
        var f = Floor(name: name, level: level)
        for pts in rects {
            for i in pts.indices { _ = f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.05) }
        }
        f.adoptNewRooms()
        return f
    }

    private func rect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [Point2] {
        [Point2(x0, y0), Point2(x1, y0), Point2(x1, y1), Point2(x0, y1)]
    }

    // MARK: Stills belong to the room the camera stood in, on its own level

    func testFloorHeightsComeFromWhereThePhoneWasHeld() {
        // Ground floor at about 1.4 m for most of the video, the stairs for a few seconds, the first floor at 4.6 m.
        var heights: [Double] = []
        for k in 0..<300 { heights.append(1.3 + Double(k % 5) * 0.05) }
        for k in 0..<12 { heights.append(1.6 + Double(k) * 0.25) }
        for k in 0..<200 { heights.append(4.5 + Double(k % 5) * 0.05) }
        let found = RoomLocator.levelHeights(fromPoseHeights: heights, levels: 2)
        XCTAssertEqual(found?.count, 2)
        XCTAssertEqual(RoomLocator.level(ofHeight: 1.4, floorHeights: found ?? []), 0)
        XCTAssertEqual(RoomLocator.level(ofHeight: 4.6, floorHeights: found ?? []), 1)
        // Saved heights that match the levels are used as they are; one level needs none.
        XCTAssertEqual(RoomLocator.usableFloorHeights(saved: [0, 3.2], levels: 2, poseHeights: heights), [0, 3.2])
        XCTAssertEqual(RoomLocator.usableFloorHeights(saved: [0], levels: 2, poseHeights: heights).count, 2)
        XCTAssertNil(RoomLocator.levelHeights(fromPoseHeights: heights, levels: 3))
    }

    func testAStillUpstairsIsNeverInTheRoomBelowIt() {
        // The meeting room downstairs is right under the first floor's long office.
        let ground = floor("Ground Floor", level: 0, [rect(0, 0, 4, 5)])
        let first = floor("First Floor", level: 1, [rect(0, 0, 18, 5)])
        let floors = [ground, first]
        let heights = [0.0, 3.2]
        let up = RoomLocator.stillRoom(at: Point2(2, 2), height: 4.6, floors: floors, floorHeights: heights)
        XCTAssertEqual(up?.level, 1)
        XCTAssertEqual(up?.floor.id, first.id)
        XCTAssertEqual(up?.inside, true)
        let down = RoomLocator.stillRoom(at: Point2(2, 2), height: 1.4, floors: floors, floorHeights: heights)
        XCTAssertEqual(down?.floor.id, ground.id)
        // Upstairs, just outside the office's outline: the nearest room on that level, not one below.
        let edge = RoomLocator.stillRoom(at: Point2(9, 5.6), height: 4.6, floors: floors, floorHeights: heights)
        XCTAssertEqual(edge?.floor.id, first.id)
        XCTAssertEqual(edge?.inside, false)
    }

    func testTheAISortingNeverMovesAStillToAnotherLevel() {
        let original = ["Meeting room", "Meeting room", "Open plan office – First floor", "Open plan office – First floor", "Open plan office – First floor"]
        let placed = [true, true, true, false, true]
        let levels: [Int?] = [0, 0, 1, 1, 1]
        // The AI called the kitchenette run upstairs the meeting room's credenza.
        let assigned = ["Meeting room", "Kitchenette", "Meeting room", "Meeting room", "Open plan office – First floor"]
        let locked = FrameRoomLock.apply(assigned: assigned, original: original, placed: placed, levels: levels)
        XCTAssertEqual(locked, ["Meeting room", "Meeting room", "Open plan office – First floor",
                                "Open plan office – First floor", "Open plan office – First floor"])
        // A still that wasn't placed may still move within its own level.
        let same = FrameRoomLock.apply(assigned: ["A", "B", "B"], original: ["A", "B", "A"], placed: [true, true, false], levels: [0, 0, 0])
        XCTAssertEqual(same, ["A", "B", "B"])
    }

    func testRoomsOfTheSameNameOnTwoFloorsAreTwoAreas() {
        var taken = Set<String>()
        let a = ConditionReport.distinctAreaName("Open plan office", levelName: "Ground Floor", taken: taken)
        taken.insert(ConditionReport.normalise(a))
        let b = ConditionReport.distinctAreaName("Open plan office", levelName: "FIRST FLOOR", taken: taken)
        taken.insert(ConditionReport.normalise(b))
        let c = ConditionReport.distinctAreaName("Open plan office", levelName: "First floor", taken: taken)
        XCTAssertEqual(a, "Open plan office")
        XCTAssertEqual(b, "Open plan office \u{2013} First floor")
        XCTAssertEqual(c, "Open plan office 2")

        var r = ConditionReport.commercialReport(kind: .ingoing, address: "166 Belmore Rd")
        r.ensureCommercialRoom(named: a, kind: .openPlan)
        r.ensureCommercialRoom(named: b, kind: .openPlan)
        r.ensureCommercialRoom(named: "Kitchenette", kind: .kitchenette)
        r.dropUnusedCommercialSections(keeping: [a, b, "Kitchenette"])
        let names = r.rooms.map(\.name)
        XCTAssertTrue(names.contains(a))
        XCTAssertTrue(names.contains(b))
        XCTAssertTrue(names.contains("Kitchenette"), "a plan room named like a template keeps its section")
        XCTAssertFalse(names.contains("Reception"))
        XCTAssertTrue(names.contains("Fire and services"))
    }

    // MARK: Damage ticks are about the item itself

    func testCablesLyingOnAFloorAreNotDamageToIt() {
        let comment = "Large stone-look floor tiles with tight grout lines. Loose cables lie across the floor near the desk and screen. The tiles appear clean and in good condition."
        XCTAssertFalse(DefectReader.defects(in: comment).contains(.broken))
        XCTAssertEqual(DefectReader.defects(in: "The door handle is loose."), [.broken])
        let reply = """
        {"findings": [{"item": "floor coverings/carpet tiles", "seen": true, "present": true, "defects": ["none visible"], "clean": true, "undamaged": false, "comment": "\(comment)", "photos": [1]}]}
        """
        let found = FindingParser.findings(from: reply, room: "Meeting room", items: ["floor coverings/carpet tiles"], photoIndexes: [7])
        XCTAssertEqual(found.first?.undamaged, true)
        // Real damage stays N.
        let cracked = InspectionFinding(room: "Office", item: "floor", clean: true, undamaged: false,
                                        comment: "A cracked tile near the door. Cables lie across the floor.")
        XCTAssertEqual(TickConsistency.clutterIsNotDamage(TickConsistency.apply(cracked)).undamaged, false)
        // An N with nothing on the floor to explain it is left for the inspector.
        let plain = InspectionFinding(room: "Office", item: "floor", clean: true, undamaged: false, comment: "The floor appears in good condition.")
        XCTAssertEqual(TickConsistency.clutterIsNotDamage(plain).undamaged, false)
    }

    // MARK: Fire and services reads the whole building

    func testFireAndServicesIsBuildingWide() {
        XCTAssertTrue(FrameSampling.isBuildingWide("Fire and services"))
        XCTAssertTrue(FrameSampling.isBuildingWide("FIRE & SERVICES"))
        XCTAssertFalse(FrameSampling.isBuildingWide("Open plan office"))
        XCTAssertFalse(FrameSampling.isBuildingWide("Fireplace room"))
        let frames = (0..<200).map { (index: $0, time: Double($0) * 1.25, marked: $0 % 50 == 0) }
        let picked = FrameSampling.buildingWideSample(frames, cap: 40)
        XCTAssertEqual(picked.count, 40)
        XCTAssertTrue(picked.first! < 10 && picked.last! > 190, "spread through the whole video")

        // Its rows take a still from any room.
        let q = FrameQuality(mean: 0.5, spread: 0.2, sharpness: 0.01, hash: 0x1234)
        var planner = PhotoPlanner(frames: [PhotoCandidate(index: 3, time: 4, room: "Open plan office", quality: q, aim: "walls")])
        planner.buildingWide = ["Fire and services"]
        var f = InspectionFinding(room: "Fire and services", item: "exit signs/emergency lighting", clean: true, undamaged: true)
        f.itemBoxes = [FrameBox(frame: 3, box: [0.4, 0.05, 0.2, 0.1])]
        XCTAssertEqual(planner.assignRows([f])[0], 3)
    }

    // MARK: Photos that show the item

    private func still(_ i: Int, faces: Int = 0, room: String = "Open plan office", aim: String = "walls") -> PhotoCandidate {
        var q = FrameQuality(mean: 0.5, spread: 0.2, sharpness: 0.01, hash: UInt64(i + 1) &* 0x9E3779B97F4A7C15)
        q.faces = faces
        return PhotoCandidate(index: i, time: Double(i) * 2, room: room, quality: q, aim: aim)
    }

    func testAStillWithPeopleIsUsedOnlyWhenNothingElseShowsTheItem() {
        var planner = PhotoPlanner(frames: [still(1, faces: 2), still(2), still(3)])
        var f = InspectionFinding(room: "Open plan office", item: "walls/partitions", clean: true, undamaged: true)
        f.itemBoxes = [FrameBox(frame: 1, box: [0.1, 0.1, 0.8, 0.6]), FrameBox(frame: 2, box: [0.2, 0.2, 0.5, 0.5])]
        XCTAssertEqual(planner.assignRows([f])[0], 2)
        var only = PhotoPlanner(frames: [still(1, faces: 1)])
        var g = f
        g.itemBoxes = [FrameBox(frame: 1, box: [0.1, 0.1, 0.8, 0.6])]
        XCTAssertEqual(only.assignRows([g])[0], 1, "better a photo with people than none")
        // Without a box, the nearest still without people.
        var near = PhotoPlanner(frames: [still(1, faces: 1), still(2)])
        var h = InspectionFinding(room: "Open plan office", item: "other", clean: true, undamaged: true)
        h.frameIndex = 1
        XCTAssertEqual(near.assignRows([h])[0], 2)
    }

    func testEveryRowThatWasSeenGetsAPhotoAndAGeneralViewIsNotNamedWalls() {
        var planner = PhotoPlanner(frames: (0..<6).map { still($0) })
        planner.window = 0.5
        let ceiling = UUID(), lights = UUID()
        // Both rows were seen in still 2 only: the second shares it rather than going without.
        let items = [ItemPhotoRequest(id: ceiling, key: "ceiling", asked: [2], name: "ceiling tiles/grid",
                                      boxes: [FrameBox(frame: 2, box: [0, 0, 1, 0.3])]),
                     ItemPhotoRequest(id: lights, key: "lights", asked: [2], name: "lighting",
                                      boxes: [FrameBox(frame: 2, box: [0.4, 0.05, 0.1, 0.1])])]
        let plan = planner.planItemPhotos(room: "Open plan office", items: items, target: 0)
        XCTAssertEqual(plan[ceiling], [2])
        XCTAssertEqual(plan[lights], [2])

        // A still with no view or aim that only fills up the walls row is not named "Walls".
        let walls = UUID()
        var p2 = PhotoPlanner(frames: [PhotoCandidate(index: 9, time: 30, room: "Lounge",
                                                      quality: FrameQuality(mean: 0.5, spread: 0.2, sharpness: 0.01, hash: 77))])
        let plan2 = p2.planItemPhotos(room: "Lounge", items: [ItemPhotoRequest(id: walls, key: "walls", name: "walls")], target: 5)
        XCTAssertEqual(plan2[walls], [9])
        XCTAssertEqual(p2.labelVerdicts[9], .unsure)
    }
}
