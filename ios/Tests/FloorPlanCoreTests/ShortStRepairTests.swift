import XCTest
@testable import FloorPlanCore

/// The 9 Dec phone test, 8 Short St first floor after Rebuild: walls at odd angles after the camera lost its place
/// at the top of the stairs, a fake room of crossed walls, stairs floating below the plan, cupboards drawn as a
/// wall, no ensuite, and a plan at 69% handed over with Next. Each defect rebuilt here from made-up plans.
final class ShortStRepairTests: XCTestCase {
    // MARK: Helpers

    private func walls(_ f: inout Floor, _ pts: [Point2], closed: Bool = true) {
        let n = closed ? pts.count : pts.count - 1
        for i in 0..<n { _ = f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.05) }
    }

    private func rect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [Point2] {
        [Point2(x0, y0), Point2(x1, y0), Point2(x1, y1), Point2(x0, y1)]
    }

    /// Largest turn (degrees) of any wall at least 0.3 m long against the level's main direction.
    private func worstTurn(_ f: Floor) -> Double {
        guard let main = PlanQuality.mainDirection(f) else { return 0 }
        return f.walls.filter { !$0.isDivider }.compactMap { f.repairTurn($0, main: main) }.map(abs).max() ?? 0
    }

    private func turned(_ v: Point2, degrees: Double) -> Point2 {
        let a = degrees * Double.pi / 180
        return Point2(v.x * cos(a) - v.y * sin(a), v.x * sin(a) + v.y * cos(a))
    }

    private func wall(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, story: Int = 0, height: Double = 2.7) -> ScanSurface {
        let a = Point2(x0, y0), b = Point2(x1, y1)
        return ScanSurface(kind: .wall, center: (a + b) / 2, axis: (b - a).normalized, width: a.distance(to: b),
                           height: height, centerY: height / 2, story: story)
    }

    // MARK: 1. Square walls

    func testWallsALittleOffSquareAreSquaredAndStayJoined() {
        var f = Floor(name: "First Floor", level: 1)
        // A 6 x 4 room whose right wall leans 8°.
        walls(&f, [Point2(0, 0), Point2(6, 0), Point2(6 + 4 * tan(8 * Double.pi / 180), 4), Point2(0, 4)])
        f.adoptNewRooms()
        let count = f.walls.count
        f.repairScan()
        XCTAssertLessThan(worstTurn(f), 0.5)
        XCTAssertEqual(f.walls.count, count)
        XCTAssertTrue(f.looseEnds.isEmpty, "corners stay joined")
        XCTAssertEqual(f.rooms.count, 1)
    }

    func testAReal45DegreeBayStays() {
        var f = Floor(name: "Ground Floor")
        // A room with its corner cut off at 45°: a real angled wall, joined at both ends, crossing nothing.
        walls(&f, [Point2(0, 0), Point2(6, 0), Point2(6, 3), Point2(5, 4), Point2(0, 4)])
        f.adoptNewRooms()
        f.repairScan()
        XCTAssertGreaterThan(worstTurn(f), 40, "the bay is kept")
        XCTAssertEqual(f.rooms.count, 1)
        XCTAssertFalse(f.scanScore.fails)
    }

    func testBenchesAndCupboardsWithin15DegreesAreSquared() {
        var f = Floor(name: "Ground Floor")
        walls(&f, rect(0, 0, 6, 4))
        f.adoptNewRooms()
        f.icons = [PlacedIcon(symbol: "bench.island", position: Point2(3, 2), rotation: 10 * Double.pi / 180, width: 2, depth: 0.9),
                   PlacedIcon(symbol: "cabinet.fill", position: Point2(1, 0.4), rotation: -0.2, width: 1.2, depth: 0.6)]
        f.repairScan()
        for icon in f.icons {
            XCTAssertEqual(abs(icon.rotation.remainder(dividingBy: Double.pi / 2)), 0, accuracy: 1e-6, icon.symbol)
        }
    }

    // MARK: 2. A part that drifted

    func testAPartTurnedWhenTheCameraLostItsPlaceIsTurnedBack() {
        var f = Floor(name: "First Floor", level: 1)
        walls(&f, rect(0, 0, 4, 4))
        // The next room, turned 25° about the corner it shares: what the top of the stairs did.
        let c = Point2(4, 0)
        walls(&f, [c, c + turned(Point2(3, 0), degrees: -25), c + turned(Point2(3, 3), degrees: -25), c + turned(Point2(0, 3), degrees: -25)])
        f.adoptNewRooms()
        XCTAssertGreaterThan(worstTurn(f), 20)
        XCTAssertTrue(f.scanScore.fails, "a turned part fails the scan check")
        f.repairScan()
        XCTAssertLessThan(worstTurn(f), 1, "nothing is left turned")
        XCTAssertEqual(f.rooms.count, 2)
        XCTAssertEqual(f.scanScore.angledWalls, 0)
    }

    func testAPartThatSlidWhenTheCameraFoundItsPlaceIsFittedBack() {
        // An L-shaped room scanned twice in the same axes; the second time it slid 0.5 m after relocalising.
        let l = [Point2(0, 0), Point2(6, 0), Point2(6, 2), Point2(3, 2), Point2(3, 5), Point2(0, 5)]
        var scan = ScanData()
        scan.axes = 0
        for i in l.indices { scan.surfaces.append(wall(l[i].x, l[i].y, l[(i + 1) % l.count].x, l[(i + 1) % l.count].y)) }
        var piece = ScanData()
        piece.axes = 0
        let slide = Point2(0.7, 0.7)
        for i in l.indices {
            let a = l[i] + slide, b = l[(i + 1) % l.count] + slide
            piece.surfaces.append(wall(a.x, a.y, b.x, b.y))
        }
        XCTAssertGreaterThanOrEqual(PlanBuilder.crossings(piece.surfaces, scan.surfaces), 2)
        guard let refit = PlanBuilder.refitShifted(piece, onto: scan) else { return XCTFail("not fitted back") }
        XCTAssertLessThan(PlanBuilder.crossings(refit.piece.surfaces, scan.surfaces), 2)
        XCTAssertEqual(refit.piece.surfaces[0].center.distance(to: scan.surfaces[0].center), 0, accuracy: 0.15)
        // A part already in place is left alone.
        XCTAssertNil(PlanBuilder.refitShifted(scan, onto: scan))
    }

    // MARK: 3. No fake rooms

    func testCrossedDiagonalWallsNeverMakeARoom() {
        var f = Floor(name: "First Floor", level: 1)
        walls(&f, rect(0, 0, 6, 4))
        // Two walls the drift drew right across the room, crossing each other: "LIV 3".
        _ = f.addWall(from: Point2(1, 0), to: Point2(4, 4), snap: 0.05)
        _ = f.addWall(from: Point2(1, 4), to: Point2(4, 0), snap: 0.05)
        f.adoptNewRooms()
        XCTAssertTrue(f.scanScore.fails)
        f.repairScan()
        XCTAssertEqual(f.rooms.count, 1)
        XCTAssertEqual(f.rooms.first.map { f.area(of: $0) } ?? 0, 24, accuracy: 1.5)
        XCTAssertEqual(f.scanScore.crossingWalls, 0)
        XCTAssertLessThan(worstTurn(f), 0.5)
        XCTAssertFalse(f.scanScore.fails)
    }

    func testATriangleIsNeverARoom() {
        var f = Floor(name: "First Floor", level: 1)
        walls(&f, rect(0, 0, 5, 4))
        _ = f.addWall(from: Point2(3, 0), to: Point2(5, 2), snap: 0.05)
        f.adoptNewRooms()
        XCTAssertTrue(f.rooms.contains { f.isFakeShape($0) })
        f.repairScan()
        XCTAssertFalse(f.rooms.contains { f.isFakeShape($0) })
        XCTAssertEqual(f.rooms.count, 1)
    }

    func testASmallEmptyRoomWithNoDoorIsRemoved() {
        var f = Floor(name: "Ground Floor")
        walls(&f, rect(0, 0, 6, 4))
        // A 1.5 m box in the corner: no door, nothing in it (the "ROOM" in the ground floor model).
        _ = f.addWall(from: Point2(4.5, 0), to: Point2(4.5, 1.5), snap: 0.05)
        _ = f.addWall(from: Point2(4.5, 1.5), to: Point2(6, 1.5), snap: 0.05)
        f.adoptNewRooms()
        XCTAssertEqual(f.rooms.count, 2)
        f.repairScan()
        XCTAssertEqual(f.rooms.count, 1)
        XCTAssertEqual(f.rooms.first.map { f.area(of: $0) } ?? 0, 24, accuracy: 1.5)
        // The outside of the house is untouched.
        XCTAssertEqual(f.drawnWallLength, 20, accuracy: 0.2)
    }

    func testASmallRoomWithADoorOrSomethingInItStays() {
        var f = Floor(name: "Ground Floor")
        walls(&f, rect(0, 0, 6, 4))
        _ = f.addWall(from: Point2(4.5, 0), to: Point2(4.5, 1.5), snap: 0.05)
        _ = f.addWall(from: Point2(4.5, 1.5), to: Point2(6, 1.5), snap: 0.05)
        f.adoptNewRooms()
        f.icons.append(PlacedIcon(symbol: "toilet.fill", position: Point2(5.2, 0.5), width: 0.4, depth: 0.7))
        f.repairScan()
        XCTAssertEqual(f.rooms.count, 2)
    }

    // MARK: 4. Stairs joined to the plan

    func testStairsFloatingBelowThePlanAreJoinedToItSquare() {
        var f = Floor(name: "First Floor", level: 1)
        walls(&f, rect(0, 0, 6, 4))
        f.adoptNewRooms()
        f.icons.append(PlacedIcon(symbol: "stairs.down", position: Point2(3, 6.5), rotation: 0.2, width: 1, depth: 3))
        XCTAssertEqual(f.scanScore.looseStairs, 1)
        f.repairScan()
        let stairs = f.icons.first { $0.symbol == "stairs.down" }
        XCTAssertNotNil(stairs)
        if let stairs {
            XCTAssertTrue(Geometry.contains(f.polygon(of: f.rooms[0]), stairs.position))
            XCTAssertEqual(abs(stairs.rotation.remainder(dividingBy: Double.pi / 2)), 0, accuracy: 1e-6)
        }
        XCTAssertEqual(f.scanScore.looseStairs, 0)
    }

    func testTurningStairsGetALanding() {
        var scan = ScanData()
        for s in [wall(0, 0, 6, 0), wall(6, 0, 6, 5), wall(6, 5, 0, 5), wall(0, 5, 0, 0)] { scan.surfaces.append(s) }
        var up = [wall(0, 0, 6, 0), wall(6, 0, 6, 5), wall(6, 5, 0, 5), wall(0, 5, 0, 0)]
        for i in up.indices { up[i].story = 1; up[i].centerY += 2.8 }
        scan.surfaces += up
        // An L-shaped walk up the stairs.
        var path: [Point2] = []
        for k in 0...20 { path.append(Point2(1 + 2 * Double(k) / 20, 1)) }
        for k in 1...20 { path.append(Point2(3, 1 + 2 * Double(k) / 20)) }
        scan.stairPaths = [ScanStairPath(points: path, lowerStory: 0)]
        PlanBuilder.addStairs(to: &scan)
        XCTAssertTrue(scan.objects.contains { $0.category == "landing" })
        XCTAssertEqual(FixtureSymbols.symbol(forScanCategory: "landing"), "landing.stair")
        XCTAssertTrue(PlacedIcon(symbol: "landing.stair", position: .zero, width: 1, depth: 1).isShown(fixtures: false, furniture: false))
    }

    // MARK: 5. The scan-quality gate

    func testAGoodLevelPassesAndABadOneIsNeverReady() {
        var good = Floor(name: "Ground Floor")
        walls(&good, rect(0, 0, 4, 4))
        walls(&good, rect(4, 0, 8, 4))
        good.adoptNewRooms()
        XCTAssertFalse(good.scanScore.fails)
        XCTAssertGreaterThanOrEqual(good.scanScore.points, 90)

        var bad = Floor(name: "First Floor", level: 1)
        walls(&bad, rect(0, 0, 6, 4))
        _ = bad.addWall(from: Point2(1, 0), to: Point2(4, 4), snap: 0.05)
        _ = bad.addWall(from: Point2(1, 4), to: Point2(4, 0), snap: 0.05)
        bad.adoptNewRooms()
        XCTAssertTrue(bad.scanScore.fails)
        XCTAssertTrue(bad.scanScore.reasons.contains("walls cross each other"))
        XCTAssertLessThanOrEqual(bad.scanScore.points, 60)

        var project = Project(floors: [good, bad])
        // Only a plan made from a scan is held back.
        XCTAssertTrue(project.levelsToRescan.isEmpty)
        project.scanDiagnostic = ScanDiagnostic()
        XCTAssertEqual(project.levelsToRescan.map(\.id), [bad.id])
        XCTAssertTrue(project.exportBlockers.contains { $0.kind == .poorScan && $0.floorID == bad.id })
        XCTAssertLessThanOrEqual(project.planPercent, 40)
        // "Use it anyway".
        project.acceptScan(of: bad.id)
        XCTAssertTrue(project.levelsToRescan.isEmpty)
        XCTAssertFalse(project.exportBlockers.contains { $0.kind == .poorScan })
        XCTAssertEqual(RescanText.button(bad), "Rescan the first floor")
        XCTAssertEqual(RescanText.room("Bed 1"), "Rescan Bed 1 (30 s)")
    }

    func testALevelMostlyGuessedFails() {
        var f = Floor(name: "First Floor", level: 1)
        walls(&f, rect(0, 0, 9, 3.6))
        f.adoptNewRooms()
        // Bed 1: one wall filled in by the app.
        f.walls[0].isAssumed = true
        f.refreshApproximate()
        XCTAssertTrue(f.scanScore.fails)
        XCTAssertEqual(f.scanScore.approximateRooms.count, 1)
    }

    // MARK: 8. Tall cupboards are cupboards, never a wall

    func testTallCupboardsScannedAsAWallBecomeCupboards() {
        var cupboard = ScanObject(category: "storage", center: Point2(2, 0.35), rotation: 0, width: 2.4, depth: 0.6, story: 0)
        cupboard.height = 2.2
        let real = wall(0, 0, 5, 0)
        let front = wall(0.8, 0.65, 3.2, 0.65, height: 2.2)
        let found = StorageWalls.find(walls: [real, front], objects: [cupboard], usualHeight: 2.7)
        XCTAssertEqual(found.drop, [1])
        XCTAssertEqual(found.cupboards, [0])
        // The real wall alone (cupboards against it) is never touched.
        XCTAssertTrue(StorageWalls.find(walls: [real], objects: [cupboard], usualHeight: 2.7).isEmpty)

        // Through the whole build: one room, and the cupboards drawn as built-ins.
        var scan = ScanData()
        scan.surfaces = [real, wall(5, 0, 5, 4), wall(5, 4, 0, 4), wall(0, 4, 0, 0), front]
        scan.objects = [cupboard]
        let floor = PlanBuilder.build(scan).floors.first
        XCTAssertEqual(floor?.rooms.count, 1)
        XCTAssertTrue(floor?.icons.contains { FixtureSymbols.isBuiltIn($0.symbol) } == true)
        XCTAssertFalse(floor?.walls.contains { w in
            guard let f = floor else { return false }
            return abs(f.length(of: w) - 2.4) < 0.15
        } == true)
    }

    // MARK: 9. The missing ensuite

    /// A bedroom with a bathroom off it.
    private func bedAndBath() -> Floor {
        var f = Floor(name: "First Floor", level: 1)
        walls(&f, rect(0, 0, 4, 4))
        walls(&f, [Point2(4, 0), Point2(6.5, 0), Point2(6.5, 2), Point2(4, 2)], closed: false)
        _ = f.addRoom(at: Point2(2, 2), kind: .bedroom)
        _ = f.addRoom(at: Point2(5.25, 1), kind: .bathroom)
        return f
    }

    func testABathroomWithASecondDoorToNothingAsksAboutAnEnsuite() {
        var f = bedAndBath()
        _ = f.addOpening(.door, near: Point2(4, 1))
        _ = f.addOpening(.door, near: Point2(5.25, 2))
        f.findMissingEnsuite()
        guard let check = f.checks?.first(where: { $0.kind == PlanCheck.ensuite }) else { return XCTFail("not asked") }
        // Asked once, with Add it.
        f.findMissingEnsuite()
        XCTAssertEqual(f.checks?.filter { $0.kind == PlanCheck.ensuite }.count, 1)
        f.keepCheck(check.id)
        XCTAssertTrue(f.rooms.contains { $0.kind == .ensuite })
    }

    func testAToiletOutsideEveryRoomAsksAboutAnEnsuite() {
        var f = bedAndBath()
        f.icons.append(PlacedIcon(symbol: "toilet.fill", position: Point2(5.25, 3), width: 0.4, depth: 0.7))
        f.findMissingEnsuite()
        XCTAssertTrue(f.checks?.contains { $0.kind == PlanCheck.ensuite } == true)
    }

    func testAnEnclosedSpaceBesideTheBathroomBecomesTheEnsuite() {
        var f = bedAndBath()
        walls(&f, [Point2(6.5, 2), Point2(6.5, 4), Point2(4, 4)], closed: false)
        XCTAssertFalse(f.rooms.contains { $0.kind == .ensuite })
        f.findMissingEnsuite()
        XCTAssertTrue(f.rooms.contains { $0.kind == .ensuite })
    }

    // MARK: 7. Glass doors

    func testGlassDoorsAreDoors() {
        var scan = ScanData()
        scan.surfaces = [wall(0, 0, 6, 0), wall(6, 0, 6, 4), wall(6, 4, 0, 4), wall(0, 4, 0, 0)]
        // A door-sized pane of glass down to the floor: the glass front door.
        scan.surfaces.append(ScanSurface(kind: .window, center: Point2(2, 0), axis: Point2(1, 0), width: 0.9, height: 2.1, centerY: 1.05, story: 0))
        // A door the user called a sliding glass door.
        var slider = ScanSurface(kind: .door, center: Point2(6, 2), axis: Point2(0, 1), width: 2.2, height: 2.1, centerY: 1.05, story: 0)
        slider.userLabel = "Sliding glass door"
        scan.surfaces.append(slider)
        guard let floor = PlanBuilder.build(scan).floors.first else { return XCTFail("no floor") }
        XCTAssertTrue(floor.openings.contains { $0.isGlassDoor && $0.kind == .door })
        XCTAssertTrue(floor.openings.contains { $0.isGlassDoor && $0.kind == .slidingDoor })
        XCTAssertTrue(LiveLabels.openingChoices.contains("Glass door"))
        XCTAssertTrue(LiveLabels.openingChoices.contains("Sliding glass door"))
    }

    // MARK: 10. Fixed items off never hides stairs, benches or cupboards

    func testFixedItemsOffKeepsStairsBenchesAndCupboards() {
        for s in ["stairs", "stairs.down", "bench.builtin", "bench.island", "cabinet.fill", "joinery.builtin", "robe.builtin"] {
            XCTAssertTrue(PlacedIcon(symbol: s, position: .zero, width: 1, depth: 1).isShown(fixtures: false, furniture: false), s)
        }
        XCTAssertFalse(PlacedIcon(symbol: "toilet.fill", position: .zero, width: 1, depth: 1).isShown(fixtures: false, furniture: true))
    }
}

/// The real 8 Short St scan (trimmed: walls, doors, objects and the raw stretches; no video or mesh). Apple's
/// StructureBuilder turned one first-floor stretch 35° and moved it metres while the walk never drifted: the
/// first floor is made again from the raw stretches, and comes out square.
final class ShortStScanTests: XCTestCase {
    private func fixture() throws -> Data {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/ShortStFirstFloor.json")
        return try Data(contentsOf: url)
    }

    func testTheJoinedFirstFloorWasTurnedAgainstItsOwnRawStretches() throws {
        let root = try JSONSerialization.jsonObject(with: fixture()) as? [String: Any] ?? [:]
        let meta = root["beleef"] as? [String: Any] ?? [:]
        let stretches = RawStretches.read(meta["rawStretches"] as? [[String: Any]] ?? [])
        XCTAssertEqual(stretches.count, 4)
        // Stretch 2 is two walls (1.3 m) at the top of the stairs: a scrap, never joined.
        XCTAssertTrue(RawStretches.isScrap(stretches[1]))
        XCTAssertFalse(RawStretches.isScrap(stretches[2]))
        var joined = ScanData()
        let piece = (root["pieces"] as? [[String: Any]])?.first?["structure"] as? [String: Any] ?? [:]
        ScanParser.read(piece, into: &joined)
        let off = RawStretches.disagreement(joined.surfaces, stretches[2].data.surfaces)
        XCTAssertGreaterThan(off?.degrees ?? 0, 30, "the joined structure turned stretch 3")
        XCTAssertLessThan(RawStretches.disagreement(joined.surfaces, stretches[3].data.surfaces)?.degrees ?? 99, 1)
    }

    func testTheFirstFloorIsMadeFromTheRawStretchesAndComesOutSquare() throws {
        guard let scan = ScanParser.parse(try fixture()) else { return XCTFail("no scan") }
        XCTAssertNotNil(scan.capture.rejoined)
        XCTAssertEqual(scan.pieces.count, 1)
        // Every wall of the first floor runs square with the ground floor's.
        let main = PlanBuilder.dominantAngle(scan.surfaces.filter { $0.kind == .wall })
        for w in scan.pieces[0].surfaces where w.kind == .wall && w.width >= 0.5 {
            var d = (atan2(w.axis.y, w.axis.x) - main).remainder(dividingBy: Double.pi / 2)
            d = abs(d) * 180 / Double.pi
            XCTAssertLessThan(d, 8, "wall \(w.width) m turned \(d)°")
        }
        let built = PlanBuilder.build(scan)
        guard var first = built.floors.first(where: { $0.level == 1 }) else { return XCTFail("no first floor") }
        first.completePlan()
        first.repairScan()
        let score = first.scanScore
        print("8 Short St first floor after rebuild: " + first.rooms.map { r -> String in
            let size = first.size(of: r).map { String(format: "%.1f x %.1f", $0.length, $0.width) } ?? "?"
            return "\(r.name.isEmpty ? r.kind.planLabel : r.name) \(size)\(r.isApproximate ? " approx" : "")"
        }.joined(separator: "; ") + " | score \(score.points) \(score.reasons) | checks \((first.checks ?? []).map(\.text))"
            + " | icons \(first.icons.map(\.symbol))")
        XCTAssertEqual(score.angledWalls, 0)
        XCTAssertFalse(first.rooms.contains { first.isFakeShape($0) })
        // Bed 1 was 9.1 x 3.6 m: no room on this floor is anywhere near that.
        XCTAssertFalse(first.rooms.contains { first.area(of: $0) > 25 })
        XCTAssertTrue(first.rooms.contains { $0.kind == .bedroom })
        XCTAssertTrue(first.rooms.contains { $0.kind == .bathroom || $0.kind == .ensuite })
        if let ground = built.floors.first(where: { $0.level == 0 }) {
            print("8 Short St ground floor: " + ground.rooms.map { r -> String in
                let size = ground.size(of: r).map { String(format: "%.1f x %.1f", $0.length, $0.width) } ?? "?"
                return "\(r.name.isEmpty ? r.kind.planLabel : r.name) \(size)"
            }.joined(separator: "; ") + " | icons \(ground.icons.map(\.symbol))")
        }
    }
}
