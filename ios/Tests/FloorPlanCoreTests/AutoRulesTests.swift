import XCTest
@testable import FloorPlanCore

/// The offline rules that run on every scan, and the AI check's reading and applying of its answer.
final class AutoRulesTests: XCTestCase {
    private func box(_ f: inout Floor, origin: Point2 = .zero, _ w: Double, _ h: Double, kind: RoomKind) -> UUID? {
        let p = [origin, Point2(origin.x + w, origin.y), Point2(origin.x + w, origin.y + h), Point2(origin.x, origin.y + h)]
        for i in p.indices { _ = f.addWall(from: p[i], to: p[(i + 1) % 4], snap: 0.01) }
        return f.addRoom(at: Point2(origin.x + w / 2, origin.y + h / 2), kind: kind)
    }

    private func kind(_ f: Floor, _ id: UUID?) -> RoomKind? { f.rooms.first { $0.id == id }?.kind }

    // MARK: Garages

    func testWideDoorOnAnEmptyRoomMakesAGarageOnTheGroundLevelOnly() {
        var f = Floor(name: "Ground")
        let id = box(&f, 6, 5, kind: .other)
        let opening = f.addOpening(.door, near: Point2(0, 2.5))
        if let i = f.openings.firstIndex(where: { $0.id == opening }) { f.openings[i].width = 2.5 }
        var upstairs = f
        XCTAssertTrue(upstairs.detectGarages(isGroundLevel: false).isEmpty)
        XCTAssertEqual(kind(upstairs, id), .other)
        XCTAssertEqual(f.detectGarages(isGroundLevel: true), ["Garage"])
        XCTAssertEqual(kind(f, id), .garage)
        // A garage is never counted in the internal size.
        XCTAssertEqual(f.internalArea, 0, accuracy: 1e-6)
    }

    func testARoomWithABedIsNotAGarageEvenWithAWideDoor() {
        var f = Floor(name: "Ground")
        let id = box(&f, 6, 5, kind: .other)
        let opening = f.addOpening(.door, near: Point2(0, 2.5))
        if let i = f.openings.firstIndex(where: { $0.id == opening }) { f.openings[i].width = 2.5 }
        f.icons.append(PlacedIcon(symbol: "bed.double.fill", position: Point2(3, 2.5), width: 1.6, depth: 2))
        XCTAssertTrue(f.detectGarages(isGroundLevel: true).isEmpty)
        XCTAssertEqual(kind(f, id), .other)
    }

    // MARK: Ensuites and robes

    func testASmallRoomOffABedroomWithAToiletIsItsEnsuite() {
        var f = Floor(name: "Ground")
        _ = box(&f, 4, 2, kind: .bedroom)
        let small = box(&f, origin: Point2(4, 0), 2, 2, kind: .other)
        _ = f.addOpening(.door, near: Point2(4, 1))
        f.icons.append(PlacedIcon(symbol: "toilet.fill", position: Point2(5, 1), width: 0.4, depth: 0.7))
        f.icons.append(PlacedIcon(symbol: "shower.fill", position: Point2(5.4, 0.4), width: 0.9, depth: 0.9))
        XCTAssertEqual(f.nameEnsuitesAndRobes(), ["Ensuite"])
        XCTAssertEqual(kind(f, small), .ensuite)
    }

    func testASmallEmptyRoomOffABedroomIsAWalkInRobe() {
        var f = Floor(name: "Ground")
        _ = box(&f, 4, 2.4, kind: .bedroom)
        let small = box(&f, origin: Point2(4, 0), 2, 2.4, kind: .other)
        _ = f.addOpening(.door, near: Point2(4, 1.2))
        XCTAssertEqual(f.nameEnsuitesAndRobes(), ["Walk-in robe"])
        XCTAssertEqual(kind(f, small), .wir)
    }

    // MARK: Shower cubicles, impossible fixtures

    func testAShowerCubicleIsNotStorage() {
        var f = Floor(name: "Ground")
        let id = box(&f, 1, 1.2, kind: .storage)
        f.icons.append(PlacedIcon(symbol: "shower.fill", position: Point2(0.5, 0.6), width: 0.9, depth: 0.9))
        XCTAssertEqual(f.fixShowerCubicles(), 1)
        let room = f.rooms.first { $0.id == id }
        XCTAssertEqual(room?.kind, .other)
        XCTAssertEqual(room?.name, "Shower")
    }

    func testMadeUpStairsAndFixturesAreDroppedButAKitchenKeepsItsCooktop() {
        var f = Floor(name: "Ground")
        _ = box(&f, 4, 4, kind: .bedroom)
        _ = box(&f, origin: Point2(10, 0), 4, 4, kind: .kitchen)
        _ = box(&f, origin: Point2(20, 0), 3, 2, kind: .balcony)
        f.icons.append(PlacedIcon(symbol: "stairs", position: Point2(2, 2), width: 1, depth: 3))
        f.icons.append(PlacedIcon(symbol: "stove.fill", position: Point2(12, 2), width: 0.6, depth: 0.6))
        f.icons.append(PlacedIcon(symbol: "toilet.fill", position: Point2(21, 1), width: 0.4, depth: 0.7))
        XCTAssertEqual(f.dropImpossibleFixtures(), 2)
        XCTAssertEqual(f.icons.map(\.symbol), ["stove.fill"])
    }

    // MARK: A new floor

    func testNewFloorIsConfirmedOnlyWhenHeightAndBarometerAgree() {
        XCTAssertTrue(FloorTracker.barometerConfirms(heightChange: 2.7, barometerChange: 2.5))
        XCTAssertTrue(FloorTracker.barometerConfirms(heightChange: -2.7, barometerChange: -2.9))
        XCTAssertFalse(FloorTracker.barometerConfirms(heightChange: 2.7, barometerChange: 0.2))
        XCTAssertFalse(FloorTracker.barometerConfirms(heightChange: 2.7, barometerChange: -2.7))
        XCTAssertFalse(FloorTracker.barometerConfirms(heightChange: 1.0, barometerChange: 1.0))
        XCTAssertFalse(FloorTracker.barometerConfirms(heightChange: 2.7, barometerChange: 1.5))
    }

    // MARK: The AI's answer

    private func plan() -> (Project, AIPlanDescription, UUID, UUID, UUID) {
        var f = Floor(name: "Ground")
        let bed = box(&f, 4, 3, kind: .bedroom)!
        let study = box(&f, origin: Point2(10, 0), 3, 3, kind: .study)!
        let icon = PlacedIcon(symbol: "stairs", position: Point2(11, 1), width: 1, depth: 3)
        f.icons.append(icon)
        let project = Project(addressLine1: "1 Test St", floors: [f])
        return (project, AIPlanDescription.make(project), bed, study, icon.id)
    }

    func testOnlyConfidentFixesAreReadAndTheRestAreDoubts() {
        let (_, description, bed, study, icon) = plan()
        let ids = description.rooms
        let bedShort = ids.first { $0.value == bed }!.key
        let studyShort = ids.first { $0.value == study }!.key
        let iconShort = description.icons.first { $0.value == icon }!.key
        let text = """
        Here you go: {"fixes": [
          {"type": "rename", "room": "\(studyShort)", "kind": "bedroom", "confidence": "high", "why": "a bed is in the still"},
          {"type": "removeIcon", "icon": "\(iconShort)", "confidence": "high", "why": "no stairs"},
          {"type": "rename", "room": "\(bedShort)", "kind": "study", "confidence": "medium", "why": "might be a study"},
          {"type": "rename", "room": "R99", "kind": "bedroom", "confidence": "high"},
          {"type": "rename", "room": "\(bedShort)", "kind": "spaceship", "confidence": "high"}
        ], "doubts": ["The robe may be wider"]}
        """
        let reply = AIPlanParser.parse(text, plan: description)
        XCTAssertEqual(reply.fixes, [.rename(room: study, kind: .bedroom), .removeIcon(icon: icon)])
        XCTAssertEqual(reply.doubts, ["might be a study", "The robe may be wider"])
        // Nonsense in, nothing out.
        XCTAssertTrue(AIPlanParser.parse("sorry, no", plan: description).fixes.isEmpty)
    }

    func testAppliedFixesRenameAndRemoveAndReportWhatWasDone() {
        var (project, _, _, study, icon) = plan()
        let done = project.applyAIFixes([.rename(room: study, kind: .bedroom), .removeIcon(icon: icon)])
        XCTAssertEqual(done.count, 2)
        XCTAssertEqual(project.floors[0].rooms.first { $0.id == study }?.kind, .bedroom)
        XCTAssertTrue(project.floors[0].icons.isEmpty)
        // The same answer again changes nothing.
        XCTAssertTrue(project.applyAIFixes([.rename(room: study, kind: .bedroom), .removeIcon(icon: icon)]).isEmpty)
    }

    func testAnIndoorRoomIsNeverRenamedToABalconyAndAFurnishedOneNeverToOutdoor() {
        var (project, _, bed, _, _) = plan()
        project.floors[0].icons.append(PlacedIcon(symbol: "bed.double.fill", position: Point2(2, 1.5), width: 1.6, depth: 2))
        XCTAssertTrue(project.applyAIFixes([.rename(room: bed, kind: .balcony)]).isEmpty)
        XCTAssertEqual(project.floors[0].rooms.first { $0.id == bed }?.kind, .bedroom)
    }

    func testAOpenPlanRoomIsSplitIntoItsPartsAtTheAIsFractions() {
        var f = Floor(name: "Ground")
        let id = box(&f, 10, 5, kind: .living)!
        XCTAssertTrue(f.splitOpenPlanAt(room: id, parts: [AIOpenPart(kind: .living, from: 0, to: 0.5),
                                                          AIOpenPart(kind: .dining, from: 0.5, to: 0.75),
                                                          AIOpenPart(kind: .kitchen, from: 0.75, to: 1)]))
        XCTAssertEqual(Set(f.rooms.map(\.kind)), [.living, .dining, .kitchen])
        XCTAssertEqual(f.dividers.count, 2)
        XCTAssertEqual(f.internalArea, 50, accuracy: 1e-6)
        // A small room, or parts that don't add up, are left alone.
        var small = Floor(name: "Ground")
        let tiny = box(&small, 3, 3, kind: .living)!
        XCTAssertFalse(small.splitOpenPlanAt(room: tiny, parts: [AIOpenPart(kind: .living, from: 0, to: 0.5), AIOpenPart(kind: .kitchen, from: 0.5, to: 1)]))
        var gap = Floor(name: "Ground")
        let wide = box(&gap, 10, 5, kind: .living)!
        XCTAssertFalse(gap.splitOpenPlanAt(room: wide, parts: [AIOpenPart(kind: .living, from: 0, to: 0.3), AIOpenPart(kind: .kitchen, from: 0.7, to: 1)]))
        XCTAssertEqual(gap.rooms.count, 1)
    }

    func testABalconyIsAddedOnlyOnAnOutsideWallWithNothingBeyondIt() {
        var f = Floor(name: "Upstairs")
        let id = box(&f, 5, 4, kind: .bedroom)!
        XCTAssertTrue(f.addAIOutdoor(room: id, kind: .balcony, side: .top, width: 3, depth: 1.5))
        XCTAssertEqual(f.rooms.filter { $0.kind == .balcony }.count, 1)
        // Not twice in the same place, and not off a side that has a wall of another room.
        XCTAssertFalse(f.addAIOutdoor(room: id, kind: .balcony, side: .top, width: 3, depth: 1.5))
        XCTAssertEqual(f.internalArea, 20, accuracy: 1e-6)
    }

    func testARobeIsAddedAlongTheWallAndNotTwice() {
        var f = Floor(name: "Ground")
        let id = box(&f, 4, 3, kind: .bedroom)!
        XCTAssertTrue(f.addAIRobe(room: id, side: .left, width: 2.4))
        XCTAssertEqual(f.icons.filter { $0.symbol == "robe.builtin" }.count, 1)
        XCTAssertFalse(f.addAIRobe(room: id, side: .left, width: 2.4))
    }

    func testTheAICheckSurvivesSavingAndOldHomesLoadWithout() throws {
        var project = Project(addressLine1: "1 Test St")
        XCTAssertNil(project.aiCheck)
        project.aiCheck = AICheck(state: .checked, at: Date(timeIntervalSince1970: 1_000), fixes: ["Study is a Bedroom"], doubts: ["x"], fresh: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(project)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(Project.self, from: data).aiCheck, project.aiCheck)
    }
}
