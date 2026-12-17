import Foundation
import XCTest
@testable import FloorPlanCore

final class PlanQualityTests: XCTestCase {
    // MARK: Helpers

    /// A closed ring of walls through the points, corner to corner.
    private func ring(_ f: inout Floor, _ pts: [Point2]) {
        for i in pts.indices { f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.02) }
    }

    private func box(_ f: inout Floor, x: Double, y: Double, w: Double, h: Double) {
        ring(&f, [Point2(x, y), Point2(x + w, y), Point2(x + w, y + h), Point2(x, y + h)])
    }

    private func kinds(_ issues: [PlanIssue]) -> Set<PlanIssue.Kind> { Set(issues.map(\.kind)) }

    // MARK: Clean plans stay clean

    func testSampleHomePassesClean() {
        let p = SampleHome.project()
        XCTAssertEqual(p.exportBlockers.map(\.text), [])
        for floor in p.floors {
            XCTAssertEqual(PlanQuality.check(floor).map(\.text), [], "the sample's drawing should raise nothing")
        }
    }

    func testTidyLeavesTheSampleAlone() {
        var f = SampleHome.floor()
        let before = f
        XCTAssertEqual(f.tidyForQuality(), [])
        XCTAssertEqual(f.walls.count, before.walls.count)
        XCTAssertEqual(f.rooms.count, before.rooms.count)
        XCTAssertEqual(f.icons.count, before.icons.count)
        XCTAssertEqual(f.openings.count, before.openings.count)
    }

    func testSimpleBoxIsClean() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 5, h: 4)
        _ = f.addRoom(at: Point2(2, 2), kind: .kitchen)
        XCTAssertEqual(PlanQuality.check(f).map(\.text), [])
    }

    // MARK: Walls

    func testCrossingWallsAreABlockerAndAnOvershootIsTrimmed() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 4, h: 4)
        _ = f.addRoom(at: Point2(1, 2), kind: .bedroom)
        // A wall poking 30 cm out through the bottom wall.
        let a = Vertex(position: Point2(2, -0.3)), b = Vertex(position: Point2(2, 1))
        f.vertices += [a, b]
        f.walls.append(Wall(start: a.id, end: b.id))
        XCTAssertTrue(PlanQuality.check(f).contains { $0.kind == .crossingWalls && $0.isBlocker })

        let done = f.tidyForQuality()
        XCTAssertFalse(done.isEmpty)
        XCTAssertFalse(kinds(PlanQuality.check(f)).contains(.crossingWalls))
        XCTAssertFalse(f.vertices.contains { $0.position.y < -0.01 }, "the overshoot is gone")
    }

    func testTwoLongWallsCrossingAreJoined() {
        var f = Floor(name: "Ground Floor")
        f.addWall(from: Point2(0, 2), to: Point2(4, 2), snap: 0)
        let a = Vertex(position: Point2(2, 0)), b = Vertex(position: Point2(2, 4))
        f.vertices += [a, b]
        f.walls.append(Wall(start: a.id, end: b.id))
        XCTAssertTrue(kinds(PlanQuality.check(f)).contains(.crossingWalls))
        f.tidyForQuality()
        XCTAssertFalse(kinds(PlanQuality.check(f)).contains(.crossingWalls))
        XCTAssertEqual(f.walls.count, 4)
    }

    func testDoubledWallIsMerged() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 4, h: 4)
        _ = f.addRoom(at: Point2(2, 2), kind: .study)
        let a = Vertex(position: Point2(0.05, 0.1)), b = Vertex(position: Point2(3.9, 0.1))
        f.vertices += [a, b]
        f.walls.append(Wall(start: a.id, end: b.id, isAssumed: true))
        XCTAssertTrue(kinds(PlanQuality.check(f)).contains(.duplicateWall))
        f.tidyForQuality()
        XCTAssertFalse(kinds(PlanQuality.check(f)).contains(.duplicateWall))
        XCTAssertEqual(f.walls.count, 4)
    }

    func testTinyWallIsRemoved() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 4, h: 4)
        let a = Vertex(position: Point2(1, 1)), b = Vertex(position: Point2(1.08, 1))
        f.vertices += [a, b]
        f.walls.append(Wall(start: a.id, end: b.id))
        XCTAssertTrue(kinds(PlanQuality.check(f)).contains(.tinyWall))
        f.tidyForQuality()
        XCTAssertFalse(kinds(PlanQuality.check(f)).contains(.tinyWall))
    }

    // MARK: Turned parts

    func testPartTurnedAFewDegreesIsFoundAndLinedUp() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 10, h: 8)
        _ = f.addRoom(at: Point2(5, 4), kind: .living)
        // A 4 x 3 room beside it, turned 6°.
        let c = Point2(13, 1.5), t = 6.0 * .pi / 180
        let corners = [Point2(11, 0), Point2(15, 0), Point2(15, 3), Point2(11, 3)].map { p -> Point2 in
            let d = p - c
            return c + Point2(d.x * cos(t) - d.y * sin(t), d.x * sin(t) + d.y * cos(t))
        }
        ring(&f, corners)
        _ = f.addRoom(at: c, kind: .bedroom)

        let issues = PlanQuality.check(f)
        let turned = issues.filter { $0.kind == .turnedPart }
        XCTAssertEqual(turned.count, 1)
        XCTAssertTrue(turned[0].isBlocker)
        XCTAssertEqual(turned[0].wallIDs.count, 4)

        let done = f.tidyForQuality()
        XCTAssertTrue(done.contains { $0.hasPrefix("Lined up") })
        XCTAssertFalse(kinds(PlanQuality.check(f)).contains(.turnedPart))
        for w in f.walls {
            guard case let (a, b)? = f.ends(of: w) else { continue }
            let d = b - a
            XCTAssertLessThan(min(abs(d.x), abs(d.y)), 0.01, "every wall square after tidying")
        }
    }

    func testDeliberateAngleIsLeftAlone() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 10, h: 8)
        // A 45° bay is a design, not a mistake.
        f.addWall(from: Point2(10, 2), to: Point2(11, 3), snap: 0.02)
        f.addWall(from: Point2(11, 3), to: Point2(11, 5), snap: 0.02)
        f.addWall(from: Point2(11, 5), to: Point2(10, 6), snap: 0.02)
        XCTAssertFalse(kinds(PlanQuality.check(f)).contains(.turnedPart))
        XCTAssertFalse(kinds(PlanQuality.check(f)).contains(.crookedWall))
    }

    // MARK: Rooms

    func testTangledRoomIsABlocker() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 4, h: 4)
        let ids = f.vertices.map(\.id)
        // Corners in a bow-tie order.
        f.rooms.append(Room(name: "Kitchen", kind: .kitchen, vertexIDs: [ids[0], ids[2], ids[1], ids[3]]))
        XCTAssertTrue(PlanQuality.check(f).contains { $0.kind == .badRoomShape && $0.isBlocker })
        f.tidyForQuality()
        XCTAssertFalse(kinds(PlanQuality.check(f)).contains(.badRoomShape))
    }

    /// 164A Belmore Rd (15 Dec): "Remove this" on "Kitchen has a tangled outline" took the whole kitchen away. The
    /// card's main action untangles the room from its walls; no card offers to remove the room.
    func testATangledRoomIsUntangledNeverRemoved() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 4, h: 4)
        let ids = f.vertices.map(\.id)
        let kitchen = Room(name: "Kitchen", kind: .kitchen, vertexIDs: [ids[0], ids[2], ids[1], ids[3]])
        f.rooms.append(kitchen)
        guard let issue = PlanQuality.check(f).first(where: { $0.kind == .badRoomShape }) else { return XCTFail("tangled") }
        XCTAssertEqual(issue.fixes.first, .lineUp)
        XCTAssertFalse(issue.fixes.contains(.remove))
        let walls = f.walls
        XCTAssertTrue(f.lineUpForIssue(issue))
        XCTAssertEqual(f.rooms.count, 1)
        XCTAssertEqual(f.rooms.first?.id, kitchen.id)
        XCTAssertEqual(f.rooms.first?.name, "Kitchen")
        XCTAssertEqual(f.walls, walls, "only the room is redrawn")
        XCTAssertGreaterThan(Geometry.area(f.polygon(of: f.rooms[0])), 15.9)
        XCTAssertFalse(kinds(PlanQuality.check(f)).contains(.badRoomShape))

        // No walls round it: the outline is split where it meets a corner twice, and the biggest clean loop kept.
        var g = Floor(name: "Ground Floor")
        let pts = [Point2(0, 0), Point2(4, 0), Point2(4, 4), Point2(0, 4), Point2(5, 2), Point2(2, 5)].map { Vertex(position: $0) }
        g.vertices = pts
        let v = pts.map(\.id)
        g.rooms = [Room(name: "Living", kind: .living, vertexIDs: [v[0], v[1], v[2], v[3], v[0], v[4], v[5]])]
        XCTAssertTrue(PlanQuality.check(g).contains { $0.kind == .badRoomShape })
        XCTAssertTrue(g.untangleRoom(g.rooms[0].id))
        XCTAssertEqual(g.rooms.count, 1)
        XCTAssertEqual(Set(g.rooms[0].vertexIDs), Set(v.prefix(4)))
        XCTAssertFalse(kinds(PlanQuality.check(g)).contains(.badRoomShape))
    }

    func testOverlappingRoomsAreABlocker() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 6, h: 4)
        _ = f.addRoom(at: Point2(3, 2), kind: .living)
        let extra = [Point2(1, 1), Point2(5, 1), Point2(5, 3), Point2(1, 3)].map { Vertex(position: $0) }
        f.vertices += extra
        f.rooms.append(Room(name: "Dining", kind: .dining, vertexIDs: extra.map(\.id)))
        XCTAssertTrue(PlanQuality.check(f).contains { $0.kind == .overlappingRooms && $0.isBlocker })
        // No plain "Remove this" on the card: it took a whole room away.
        XCTAssertFalse(PlanQuality.check(f).contains { $0.kind == .overlappingRooms && $0.fixes.contains(.remove) })
    }

    func testBigRoomClosedByAGuessIsANoteNotABlockerAndIsLeftOpen() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 10, h: 8)
        if let i = f.walls.firstIndex(where: { w in f.ends(of: w).map { abs($0.0.y - 8) < 0.01 && abs($0.1.y - 8) < 0.01 } ?? false }) {
            f.walls[i].isAssumed = true
        }
        _ = f.addRoom(at: Point2(5, 4), kind: .living)
        // Never stops export (164A Belmore Rd: "Kitchen is 82 m² and closed by a guessed wall"), but the
        // gate still counts it, so the clean-up steps decide exactly as before.
        XCTAssertTrue(PlanQuality.check(f).contains { $0.kind == .oversizedRoom && !$0.isBlocker && $0.serious })
        XCTAssertEqual(PlanGate.blockerCount(f), 1)
        var p = Project(addressLine1: "12 Smith Street", floors: [f])
        p.planUpBearing = 0
        XCTAssertFalse(p.exportBlockers.contains { $0.kind == .oversizedRoom })
        f.tidyForQuality()
        XCTAssertFalse(PlanQuality.check(f).contains { $0.isBlocker })
    }

    // MARK: Furniture

    func testItemsOutsideTheWallsAreBroughtInOrRemoved() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 4, h: 4)
        _ = f.addRoom(at: Point2(2, 2), kind: .bedroom)
        let near = PlacedIcon(symbol: "chair.fill", position: Point2(4.3, 2), width: 0.6, depth: 0.6)
        let far = PlacedIcon(symbol: "chair.fill", position: Point2(9, 9), width: 0.6, depth: 0.6)
        f.icons = [near, far]
        let before = PlanQuality.check(f).filter { $0.kind == .strayItem }
        XCTAssertEqual(before.count, 2)
        XCTAssertEqual(before.filter(\.isBlocker).count, 0, "furniture never stops export")
        XCTAssertEqual(before.filter(\.serious).count, 1, "only the far one counts for the gate")
        f.tidyForQuality()
        XCTAssertEqual(f.icons.map(\.id), [near.id])
        XCTAssertLessThan(f.icons[0].position.x, 4)
        XCTAssertFalse(kinds(PlanQuality.check(f)).contains(.strayItem))
    }

    func testItemDrawnTwiceIsRemoved() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 4, h: 4)
        _ = f.addRoom(at: Point2(2, 2), kind: .bathroom)
        f.icons = [PlacedIcon(symbol: "toilet.fill", position: Point2(1, 1), width: 0.4, depth: 0.7),
                   PlacedIcon(symbol: "toilet.fill", position: Point2(1.03, 1), width: 0.4, depth: 0.7)]
        XCTAssertTrue(kinds(PlanQuality.check(f)).contains(.overlappingItems))
        f.tidyForQuality()
        XCTAssertEqual(f.icons.count, 1)
    }

    // MARK: Scale

    private func doors(_ widths: [Double], height: Double = 2.7) -> Project {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 12, h: 8)
        _ = f.addRoom(at: Point2(6, 4), kind: .living)
        for i in f.walls.indices { f.walls[i].height = height }
        for (k, w) in widths.enumerated() {
            f.openings.append(Opening(wallID: f.walls[k % f.walls.count].id, kind: .door, offset: 2 + Double(k / 4) * 2, width: w))
        }
        var p = Project(addressLine1: "12 Smith Street", floors: [f])
        p.planUpBearing = 0
        return p
    }

    func testScaleLooksRightWithUsualDoors() {
        XCTAssertNil(PlanQuality.scaleError(doors([0.80, 0.82, 0.84, 0.83])))
    }

    func testScaleFourPercentOffIsAWarning() {
        let p = doors([0.85, 0.86, 0.855, 0.86])
        let off = PlanQuality.scaleError(p)
        XCTAssertNotNil(off)
        XCTAssertEqual(off ?? 0, 0.046, accuracy: 0.01)
        let issue = p.qualityIssues.first { $0.kind == .scaleOff }
        XCTAssertEqual(issue?.severity, .warning)
        XCTAssertEqual(issue?.text, "Sizes may be off by about 5% — set one wall you've measured")
        XCTAssertEqual(issue?.fixes, [.setScale])
    }

    func testScaleOverSixPercentOffWithCeilingsAgreeingIsABlocker() {
        // Doors 7% narrow and ceilings at 2.2 m: both say the plan is drawn small.
        let p = doors([0.76, 0.76, 0.77, 0.76], height: 2.2)
        XCTAssertEqual(p.qualityIssues.first { $0.kind == .scaleOff }?.severity, .blocker)
    }

    func testScaleOffByDoorsAloneIsOnlyAWarning() {
        // Ceilings look normal, so narrow doors alone never stop export.
        let p = doors([0.76, 0.76, 0.77, 0.76], height: 2.7)
        XCTAssertEqual(p.qualityIssues.first { $0.kind == .scaleOff }?.severity, .warning)
    }

    func testScaleSetFromAMeasuredWallIsTrusted() {
        var p = doors([0.76, 0.76, 0.77, 0.76])
        p.calibrationScale = 1.02
        XCTAssertNil(PlanQuality.scaleError(p))
    }

    func testFewerThanThreeDoorsFallsBackToCeilings() {
        XCTAssertNil(PlanQuality.scaleError(doors([0.9])))
        let low = doors([], height: 2.0)
        XCTAssertEqual(PlanQuality.scaleError(low) ?? 0, 2.0 / 2.3 - 1, accuracy: 0.001)
        XCTAssertNil(PlanQuality.scaleError(doors([], height: 2.4)))
    }

    func testDoorsLeftAtTheDrawingDefaultAreNotEvidence() {
        XCTAssertNil(PlanQuality.scaleError(doors([0.82, 0.82, 0.82, 0.82], height: 2.7)))
    }

    // MARK: Areas

    func testSpaceInsideTheWallsWithNoRoomIsFlagged() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 8, h: 4)
        f.addWall(from: Point2(4, 0), to: Point2(4, 4), snap: 0.05)
        _ = f.addRoom(at: Point2(2, 2), kind: .living)
        let issues = PlanQuality.areaIssues(f)
        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues.first?.kind, .areaMismatch)
        XCTAssertEqual(issues.first?.severity, .warning)
        XCTAssertGreaterThan(issues.first?.location.x ?? 0, 4, "points at the empty half")

        _ = f.addRoom(at: Point2(6, 2), kind: .dining)
        XCTAssertEqual(PlanQuality.areaIssues(f).map(\.text), [])
    }

    func testRoomReachingOutsideTheWallsIsNotAskedButFound() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 4, h: 4)
        let pts = [Point2(0, 0), Point2(7, 0), Point2(7, 4), Point2(0, 4)].map { Vertex(position: $0) }
        f.vertices += pts
        f.rooms.append(Room(name: "Living", kind: .living, vertexIDs: pts.map(\.id)))
        // Never a question ("Line up this part"): the review redraws it from its walls.
        XCTAssertFalse(PlanQuality.areaIssues(f).contains { $0.text.contains("outside the walls") })
        XCTAssertEqual(PlanQuality.roomsReachingOutside(f).count, 1)
    }

    func testPrintedSizeThatDisagreesWithTheRoomsIsFlagged() {
        var p = SampleHome.project()
        p.sheetSizeText = "Internal Size : 140 m² (approx.)"
        XCTAssertTrue(p.qualityIssues.contains { $0.kind == .areaMismatch && $0.forSheet })
        p.sheetSizeText = "Internal Size : \(Int(p.listingInternalArea.rounded())) m² (approx.)"
        XCTAssertFalse(p.qualityIssues.contains { $0.kind == .areaMismatch })
    }

    // MARK: Sheet

    func testAddressBlocksExportButUnnamedRoomsDoNot() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 4, h: 4)
        _ = f.addRoom(at: Point2(2, 2), kind: .other)
        var p = Project(addressLine1: "", floors: [f])
        p.planUpBearing = 0
        let blockers = p.exportBlockers
        // An unnamed room is worth a look but never stops export.
        XCTAssertFalse(blockers.contains { $0.kind == .unnamedRoom })
        XCTAssertTrue(p.qualityIssues.contains { $0.kind == .unnamedRoom && $0.text == "Name 1 room" })
        XCTAssertTrue(blockers.contains { $0.kind == .noAddress && $0.text == "Add the address" })
        XCTAssertTrue(p.reviewBlockers.isEmpty)

        p.addressLine1 = "12 Smith Street"
        p.floors[0].rooms[0].name = "Studio"
        XCTAssertTrue(p.exportBlockers.isEmpty)
    }

    func testPlaceholderNames() {
        XCTAssertTrue(PlanQuality.isPlaceholderName("Room", section: false))
        XCTAssertTrue(PlanQuality.isPlaceholderName("Room 3", section: false))
        XCTAssertTrue(PlanQuality.isPlaceholderName("", section: false))
        XCTAssertFalse(PlanQuality.isPlaceholderName("", section: true))
        XCTAssertFalse(PlanQuality.isPlaceholderName("Bed 2", section: false))
        XCTAssertFalse(PlanQuality.isPlaceholderName("Rumpus Room", section: false))
    }

    func testEmptyLevelBlocksExport() {
        var p = SampleHome.project()
        p.floors.append(Floor(name: "First Floor", level: 1))
        XCTAssertTrue(p.exportBlockers.contains { $0.kind == .emptyLevel })
    }

    func testBedroomWithoutWindowIsAWarning() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 4, h: 4)
        _ = f.addRoom(at: Point2(2, 2), kind: .bedroom)
        var p = Project(addressLine1: "12 Smith Street", floors: [f])
        p.planUpBearing = 0
        let issue = p.qualityIssues.first { $0.kind == .noWindow }
        XCTAssertEqual(issue?.severity, .warning)
        p.floors[0].addOpening(.window, near: Point2(2, 0))
        XCTAssertFalse(p.qualityIssues.contains { $0.kind == .noWindow })
    }

    func testNorthNotSetIsAWarning() {
        var p = doors([0.82])
        p.planUpBearing = nil
        XCTAssertEqual(p.qualityIssues.first { $0.kind == .northNotSet }?.severity, .warning)
    }

    // MARK: Jumbled levels

    private func turned(_ pts: [Point2], about c: Point2, degrees: Double) -> [Point2] {
        let t = degrees * .pi / 180
        return pts.map { p in
            let d = p - c
            return c + Point2(d.x * cos(t) - d.y * sin(t), d.x * sin(t) + d.y * cos(t))
        }
    }

    func testPieceTurnedThirtyDegreesIsSquared() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 10, h: 8)
        _ = f.addRoom(at: Point2(5, 4), kind: .living)
        // A 4 x 3 room beside it, turned 30° as a whole: a piece the scan joined at an angle.
        let c = Point2(14.5, 2)
        ring(&f, turned([Point2(12.5, 0.5), Point2(16.5, 0.5), Point2(16.5, 3.5), Point2(12.5, 3.5)], about: c, degrees: 30))
        _ = f.addRoom(at: c, kind: .bedroom)

        XCTAssertEqual(PlanQuality.turnedPieces(f).count, 1)
        XCTAssertTrue(PlanQuality.check(f).contains { $0.kind == .turnedPart && $0.isBlocker })

        let done = f.tidyForQuality()
        XCTAssertTrue(done.contains { $0.hasPrefix("Squared a part") }, "\(done)")
        XCTAssertFalse(kinds(PlanQuality.check(f)).contains(.turnedPart))
        for w in f.walls {
            guard case let (a, b)? = f.ends(of: w) else { continue }
            let d = b - a
            XCTAssertLessThan(min(abs(d.x), abs(d.y)), 0.01, "every wall square after tidying")
        }
        XCTAssertEqual(f.rooms.count, 2, "both rooms kept")
    }

    func testSquareItSquaresATurnedPiece() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 10, h: 8)
        _ = f.addRoom(at: Point2(5, 4), kind: .living)
        let c = Point2(14.5, 2)
        ring(&f, turned([Point2(12.5, 0.5), Point2(16.5, 0.5), Point2(16.5, 3.5), Point2(12.5, 3.5)], about: c, degrees: -25))
        guard let issue = PlanQuality.check(f).first(where: { $0.kind == .turnedPart }) else { return XCTFail("turned piece not found") }
        XCTAssertTrue(f.lineUpForIssue(issue))
        XCTAssertTrue(PlanQuality.turnedPieces(f).isEmpty)
    }

    func testRealAngledWingIsLeftAlone() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 10, h: 8)
        // Turned 40°: past what a scanning mistake looks like.
        let c = Point2(14, 2)
        ring(&f, turned([Point2(12, 0.5), Point2(16, 0.5), Point2(16, 3.5), Point2(12, 3.5)], about: c, degrees: 40))
        XCTAssertTrue(PlanQuality.turnedPieces(f).isEmpty)
    }

    func testDividerRunningPastTheOutlineIsClipped() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 6, h: 4)
        _ = f.addRoom(at: Point2(2, 2), kind: .living)
        // A dashed line from inside the room running 3 m out past it.
        let a = Vertex(position: Point2(3, 1)), b = Vertex(position: Point2(3, 7))
        f.vertices += [a, b]
        var line = Wall(start: a.id, end: b.id)
        line.isDivider = true
        f.walls.append(line)

        XCTAssertTrue(PlanQuality.check(f).contains { $0.kind == .strayDivider })
        var g = f
        XCTAssertEqual(g.clipDashedLines(), 1)
        let kept = g.wall(line.id).flatMap { g.ends(of: $0) }
        XCTAssertNotNil(kept, "the part inside the room is kept")
        XCTAssertLessThan(max(kept?.0.y ?? 9, kept?.1.y ?? 9), 4.3)
        f.tidyForQuality()
        XCTAssertFalse(PlanQuality.check(f).contains { $0.kind == .strayDivider })
        XCTAssertFalse(f.vertices.contains { $0.position.y > 4.3 }, "nothing runs past the room")
    }

    func testAssumedWallAllOutsideIsRemoved() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 6, h: 4)
        _ = f.addRoom(at: Point2(2, 2), kind: .living)
        let a = Vertex(position: Point2(8, 0)), b = Vertex(position: Point2(8, 4))
        f.vertices += [a, b]
        f.walls.append(Wall(start: a.id, end: b.id, isAssumed: true))
        var g = f
        XCTAssertEqual(g.clipDashedLines(), 1)
        XCTAssertEqual(g.walls.count, 4)
    }

    func testSmallSquareAwayFromThePlanIsRemoved() {
        var f = Floor(name: "First Floor")
        box(&f, x: 0, y: 0, w: 6, h: 4)
        _ = f.addRoom(at: Point2(3, 2), kind: .living)
        // A 1.2 m square floating 2 m above the plan.
        box(&f, x: 2, y: -3.2, w: 1.2, h: 1.2)
        _ = f.addRoom(at: Point2(2.6, -2.6), kind: .other)

        XCTAssertEqual(f.tinyIsolatedPieces().count, 1)
        XCTAssertTrue(PlanQuality.check(f).contains { $0.kind == .isolatedPiece })
        f.tidyForQuality()
        XCTAssertFalse(f.vertices.contains { $0.position.y < -0.5 }, "the stray square is gone")
        XCTAssertEqual(f.walls.count, 4)
        XCTAssertEqual(f.rooms.count, 1)
    }

    func testSmallRoomJoinedToThePlanIsKept() {
        var f = Floor(name: "Ground Floor")
        box(&f, x: 0, y: 0, w: 6, h: 4)
        // A WC against the house shares its wall line: not loose.
        box(&f, x: 6, y: 0, w: 1.2, h: 1.2)
        XCTAssertTrue(f.tinyIsolatedPieces().isEmpty)
    }
}
