import XCTest
@testable import FloorPlanCore

/// One plan, made clean: a single-storey house (32 Mississippi Crescent) came out with a front yard
/// counted as floor area, open-plan rooms counted twice, an outside wall drawn twice, bedside tables
/// as robes, "CUPBOARDS" written all over the kitchen, a living area with no name, "Laundry 1" with
/// one laundry, a step at every door and no shower. Each defect, on a made-up floor that has it.
final class OnePlanCleanTests: XCTestCase {
    // MARK: Helpers

    /// A room drawn from its corners alone (no walls), as a scan's overlapping boxes come.
    @discardableResult
    private func drawn(_ f: inout Floor, _ name: String, _ kind: RoomKind, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double,
                       section: Bool = false) -> UUID {
        let corners = [Point2(x0, y0), Point2(x1, y0), Point2(x1, y1), Point2(x0, y1)].map { Vertex(position: $0) }
        f.vertices += corners
        var room = Room(name: name, kind: kind, vertexIDs: corners.map(\.id))
        room.isSection = section
        f.rooms.append(room)
        return room.id
    }

    private func box(_ f: inout Floor, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) {
        let p = [Point2(x0, y0), Point2(x1, y0), Point2(x1, y1), Point2(x0, y1)]
        for i in 0..<4 { _ = f.addWall(from: p[i], to: p[(i + 1) % 4], snap: 0.01) }
    }

    // MARK: 1. Internal size

    func testUnionAreaCountsOverlapsOnce() {
        let a = [Point2(0, 0), Point2(6, 0), Point2(6, 6), Point2(0, 6)]
        let b = [Point2(3, 0), Point2(9, 0), Point2(9, 6), Point2(3, 6)]
        XCTAssertEqual(Geometry.unionArea([a, b]), 54, accuracy: 1e-6)
        XCTAssertEqual(Geometry.unionArea([a, a]), 36, accuracy: 1e-6)
        XCTAssertEqual(Geometry.unionArea([a]), 36, accuracy: 1e-6)
        XCTAssertEqual(Geometry.unionArea([]), 0, accuracy: 1e-9)
        // Apart, they simply add up; an L shape and a triangle crossing it are exact too.
        let c = [Point2(20, 0), Point2(22, 0), Point2(22, 2), Point2(20, 2)]
        XCTAssertEqual(Geometry.unionArea([a, c]), 40, accuracy: 1e-6)
        let l = [Point2(0, 0), Point2(4, 0), Point2(4, 1), Point2(1, 1), Point2(1, 4), Point2(0, 4)]
        XCTAssertEqual(Geometry.unionArea([l]), 7, accuracy: 1e-6)
        let tri = [Point2(0, 0), Point2(4, 0), Point2(0, 4)]
        // The triangle covers the L's arms except their tips past the diagonal: union = L + triangle − overlap.
        let overlap = 7.0 - 0.5 - 0.5   // each 1 × 1 tip of the L beyond the line x + y = 4 is half outside
        XCTAssertEqual(Geometry.unionArea([l, tri]), 7 + 8 - overlap, accuracy: 1e-6)
    }

    func testInternalSizeIsTheUnionOfIndoorRoomsWithoutTheYard() {
        var f = Floor(name: "Ground")
        // Kitchen 6.5 × 6.4 and Dining 5.5 × 7.8 scanned as overlapping boxes (open plan).
        drawn(&f, "Kitchen", .kitchen, 0, 0, 6.5, 6.4)
        drawn(&f, "Dining", .dining, 0, 3, 5.5, 10.8)
        // The front yard, 19.4 × 11.9, kept as a room of kind "other"; a porch and a garage too.
        drawn(&f, "Front Yard", .other, -11.9, 0, 0, 19.4)
        drawn(&f, "Porch", .other, 6.5, 0, 8.5, 2)
        drawn(&f, "Garage", .garage, 10, 0, 16, 6)
        let expected = 6.5 * 6.4 + 5.5 * 7.8 - 5.5 * 3.4
        XCTAssertEqual(f.internalArea, expected, accuracy: 0.01)
        XCTAssertLessThan(f.internalArea, 70)
        // A pool house borrows an outdoor word but is a room.
        XCTAssertFalse(Floor.namedOutdoor("Pool House"))
        XCTAssertTrue(Floor.namedOutdoor("Front Yard"))
        XCTAssertTrue(Floor.namedOutdoor("Driveway"))
        // What the user switched on still counts.
        if let i = f.rooms.firstIndex(where: { $0.name == "Porch" }) { f.rooms[i].countInInternal = true }
        XCTAssertEqual(f.internalArea, expected + 4, accuracy: 0.01)
    }

    func testInternalSizeNeverExceedsTheOutlineWhenTheWallsCloseRoundTheRooms() {
        var f = Floor(name: "Ground")
        box(&f, 0, 0, 8, 10)
        // A room drawn far past the walls (its middle still inside them).
        drawn(&f, "Living", .living, -6, 1, 7, 9)
        guard let outline = f.outlineArea else { return XCTFail("no outline") }
        XCTAssertLessThan(outline, 90)
        XCTAssertLessThanOrEqual(f.internalArea, outline + 1e-6)
        // A room whose walls are left open is trusted as drawn (no outline to hold it to).
        var g = Floor(name: "Ground")
        _ = g.addWall(from: Point2(0, 0), to: Point2(8, 0), snap: 0.01)
        drawn(&g, "Living", .living, 0, 0, 8, 10)
        XCTAssertEqual(g.internalArea, 80, accuracy: 0.01)
    }

    // MARK: 2. Double outer wall

    private func twoRooms() -> Floor {
        var f = Floor(name: "Ground")
        box(&f, 0, 0, 10, 6)
        _ = f.addWall(from: Point2(5, 0), to: Point2(5, 6), snap: 0.01)
        _ = f.addRoom(at: Point2(2.5, 3), kind: .bedroom)
        _ = f.addRoom(at: Point2(7.5, 3), kind: .bedroom)
        return f
    }

    func testAnOutsideWallDrawnTwiceIsOne() {
        var f = twoRooms()
        // The same wall again, 30 cm out, running a little past the house, with a window on it.
        guard let extra = f.addWall(from: Point2(-0.1, 6.3), to: Point2(10.2, 6.3), snap: 0.01) else { return XCTFail("no wall") }
        f.openings.append(Opening(wallID: extra, kind: .window, offset: 7.6, width: 1.5))
        let windowsBefore = f.openings.filter { $0.kind == .window }.count
        XCTAssertEqual(f.mergeDoubleWalls(), 1)
        XCTAssertNil(f.wall(extra))
        XCTAssertFalse(f.walls.contains { w in
            guard case let (a, b)? = f.ends(of: w) else { return false }
            return abs(a.y - 6.3) < 0.01 && abs(b.y - 6.3) < 0.01
        }, "no wall left at 6.3")
        XCTAssertEqual(f.openings.filter { $0.kind == .window }.count, windowsBefore, "the window moved onto the real wall")
        XCTAssertTrue(f.openings.allSatisfy { f.wall($0.wallID) != nil })
        XCTAssertEqual(f.rooms.count, 2)
        // The review's own pass does it too.
        var g = twoRooms()
        _ = g.addWall(from: Point2(0, 6.25), to: Point2(10, 6.25), snap: 0.01)
        let done = g.settleForReview()
        XCTAssertTrue(done.contains { $0.contains("drawn twice") }, "\(done)")
    }

    func testTwoWallsWithARoomBetweenStay() {
        var f = twoRooms()
        _ = f.addWall(from: Point2(0, 6.4), to: Point2(10, 6.4), snap: 0.01)
        // A narrow store runs between them.
        drawn(&f, "Store", .storage, 0, 6, 10, 6.4)
        XCTAssertEqual(f.mergeDoubleWalls(), 0)
        // Further apart than 45 cm: two walls.
        var g = twoRooms()
        _ = g.addWall(from: Point2(0, 6.6), to: Point2(10, 6.6), snap: 0.01)
        XCTAssertEqual(g.mergeDoubleWalls(), 0)
    }

    // MARK: 3. Bedside tables are not robes

    func testFourBedsideUnitsBesideABedAreNoRobe() {
        func wall(_ a: Point2, _ b: Point2) -> ScanSurface {
            var s = ScanSurface(kind: .wall, center: (a + b) / 2, axis: (b - a).normalized, width: a.distance(to: b),
                                height: 2.7, centerY: 1.35, story: 0)
            s.confidence = 2
            return s
        }
        let p = [Point2(0, 0), Point2(3.5, 0), Point2(3.5, 3.4), Point2(0, 3.4)]
        var scan = ScanData()
        scan.surfaces = (0..<4).map { wall(p[$0], p[($0 + 1) % 4]) }
        scan.sections = [ScanSectionMark(label: "bedroom", center: Point2(1.75, 1.7), story: 0)]
        scan.objects = [ScanObject(category: "bed", center: Point2(1.75, 2.35), rotation: 0, width: 1.53, depth: 2.03,
                                   story: 0, confidence: 2, height: 0.6)]
        // Two small units each side of the bed head, against the wall the bed stands on.
        for x in [0.25, 0.65, 2.85, 3.25] {
            scan.objects.append(ScanObject(category: "storage", center: Point2(x, 3.15), rotation: 0, width: 0.4, depth: 0.4,
                                           story: 0, confidence: 2))
        }
        var options = PlanBuilder.Options()
        options.squareToPage = false
        let f = PlanBuilder.build(scan, options: options).floors.first
        XCTAssertEqual(f?.rooms.first?.kind, .bedroom)
        XCTAssertFalse((f?.icons ?? []).contains { $0.symbol == "robe.builtin" }, "no ROBE for bedside tables")
        XCTAssertFalse((f?.icons ?? []).contains { FixtureSymbols.isBuiltIn($0.symbol) })
    }

    // MARK: 4. Words on kitchen joinery

    func testKitchenCupboardsCarryNoWordButARobeDoes() {
        var f = Floor(name: "Ground")
        box(&f, 0, 0, 6, 6)
        _ = f.addRoom(at: Point2(3, 3), kind: .kitchen)
        let cupboard = PlacedIcon(symbol: "cabinet.fill", position: Point2(2, 0.3), width: 2.4, depth: 0.6)
        f.icons.append(cupboard)
        XCTAssertNil(BuiltInLabels.word(for: cupboard, in: f))
        // A cupboard by the fridge in a room called something else is still kitchen joinery.
        var g = Floor(name: "Ground")
        box(&g, 0, 0, 6, 6)
        _ = g.addRoom(at: Point2(3, 3), kind: .living)
        g.icons = [cupboard, PlacedIcon(symbol: "refrigerator.fill", position: Point2(3.8, 0.4), width: 0.9, depth: 0.7)]
        XCTAssertNil(BuiltInLabels.word(for: cupboard, in: g))
        // In a laundry, far from a kitchen, a cupboard is named; a robe always is.
        var h = Floor(name: "Ground")
        box(&h, 0, 0, 3, 3)
        _ = h.addRoom(at: Point2(1.5, 1.5), kind: .laundry)
        h.icons = [cupboard]
        XCTAssertEqual(BuiltInLabels.word(for: cupboard, in: h), "CUPBOARDS")
        XCTAssertEqual(BuiltInLabels.word(for: PlacedIcon(symbol: "robe.builtin", position: Point2(1, 1), width: 1.8, depth: 0.6), in: h), "ROBE")
    }

    func testNoTwoWordsOverlap() {
        let robe = UUID(), cupboard = UUID(), other = UUID(), fridge = UUID()
        let words = [
            BuiltInLabels.Box(id: cupboard, minX: 10, minY: 10, maxX: 60, maxY: 20, priority: 1),
            BuiltInLabels.Box(id: robe, minX: 40, minY: 12, maxX: 90, maxY: 22, priority: 101),
            BuiltInLabels.Box(id: other, minX: 200, minY: 10, maxX: 250, maxY: 20, priority: 1),
        ]
        // The fridge sits over the third word; each word's own box is not in its way.
        let obstacles = [
            BuiltInLabels.Box(id: fridge, minX: 230, minY: 0, maxX: 280, maxY: 40),
            BuiltInLabels.Box(id: robe, minX: 30, minY: 0, maxX: 100, maxY: 30),
            BuiltInLabels.Box(id: cupboard, minX: 0, minY: 0, maxX: 70, maxY: 30),
        ]
        let kept = BuiltInLabels.clear(words, of: [obstacles[0]])
        XCTAssertEqual(kept, [robe], "the robe wins over the cupboard it overlaps; the word on the fridge goes")
        // Words never overlap, whatever the order they come in.
        let keptAll = BuiltInLabels.clear(words.reversed(), of: [])
        let boxes = words.filter { keptAll.contains($0.id) }
        for i in boxes.indices {
            for j in boxes.indices where j > i {
                let a = boxes[i], b = boxes[j]
                XCTAssertFalse(a.minX < b.maxX && b.minX < a.maxX && a.minY < b.maxY && b.minY < a.maxY)
            }
        }
        XCTAssertEqual(BuiltInLabels.clear([words[1]], of: [obstacles[1]]), [robe], "its own box is not in its way")
        XCTAssertGreaterThan(BuiltInLabels.priority(PlacedIcon(symbol: "robe.builtin", position: .zero, width: 1, depth: 0.6)),
                             BuiltInLabels.priority(PlacedIcon(symbol: "cabinet.fill", position: .zero, width: 3, depth: 0.6)))
    }

    // MARK: 5. Names

    func testOpenPlanWithASofaAndCoffeeTableGetsALivingArea() {
        var f = Floor(name: "Ground")
        box(&f, 0, 0, 10, 6)
        guard let id = f.addRoom(at: Point2(5, 3), kind: .kitchen) else { return XCTFail("no room") }
        f.icons = [
            PlacedIcon(symbol: "refrigerator.fill", position: Point2(0.5, 1), width: 0.9, depth: 0.7),
            PlacedIcon(symbol: "stove.fill", position: Point2(0.5, 3), width: 0.6, depth: 0.6),
            PlacedIcon(symbol: "sofa.fill", position: Point2(8.8, 3), rotation: .pi / 2, width: 2.2, depth: 0.9),
            // The coffee table in front of the sofa, no chairs round it.
            PlacedIcon(symbol: "table.furniture.fill", position: Point2(7.6, 3), width: 1.0, depth: 0.6),
        ]
        XCTAssertEqual(f.openPlanUse(of: f.icons[3]), .living)
        let made = f.splitOpenPlan()
        XCTAssertFalse(made.isEmpty, "split into kitchen and living")
        XCTAssertTrue(f.rooms.contains { $0.kind == .living && !$0.isSection })
        XCTAssertTrue(f.rooms.contains { $0.kind == .kitchen })
        XCTAssertTrue(f.rooms.contains { $0.id == id })
        // A table with chairs round it stays the dining table.
        var g = Floor(name: "Ground")
        g.icons = [PlacedIcon(symbol: "sofa.fill", position: Point2(3, 3), width: 2.2, depth: 0.9),
                   PlacedIcon(symbol: "table.furniture.fill", position: Point2(3, 4.5), width: 1.6, depth: 0.9),
                   PlacedIcon(symbol: "chair.fill", position: Point2(2.5, 5.2), width: 0.5, depth: 0.5)]
        XCTAssertEqual(g.openPlanUse(of: g.icons[1]), .dining)
    }

    func testAPlainRoomWithASofaIsTheLivingRoomAndAnEmptyOneStaysRoom() {
        var f = Floor(name: "Ground")
        box(&f, 0, 0, 5, 4)
        box(&f, 6, 0, 11.7, 3)
        guard let lounge = f.addRoom(at: Point2(2.5, 2), kind: .other),
              let empty = f.addRoom(at: Point2(8.5, 1.5), kind: .other) else { return XCTFail("no rooms") }
        f.icons = [PlacedIcon(symbol: "sofa.fill", position: Point2(2.5, 3.3), width: 2.2, depth: 0.9),
                   PlacedIcon(symbol: "tv.fill", position: Point2(2.5, 0.3), width: 1.4, depth: 0.3)]
        f.nameRoomsFromContents()
        f.renumberRooms()
        XCTAssertEqual(f.rooms.first { $0.id == lounge }?.kind, .living)
        XCTAssertEqual(f.rooms.first { $0.id == empty }?.kind, .other)
        // Kept as "Room": the sheet checks ask for a name, quietly (a warning, never a blocker).
        XCTAssertTrue(PlanQuality.isPlaceholderName(f.rooms.first { $0.id == empty }?.name ?? "", section: false)
                      || (f.rooms.first { $0.id == empty }?.name ?? "").isEmpty)
    }

    func testOneLaundryIsLaundryAndBedroomsFollowOneScheme() {
        var f = Floor(name: "Ground")
        drawn(&f, "Laundry 1", .laundry, 0, 0, 2.5, 1.7)
        // A laundry section switched off is not a second laundry.
        let hidden = drawn(&f, "Laundry", .laundry, 10, 10, 11, 11, section: true)
        if let i = f.rooms.firstIndex(where: { $0.id == hidden }) { f.rooms[i].hidden = true }
        drawn(&f, "Bed 1", .bedroom, 20, 0, 23.5, 3.4)
        drawn(&f, "Bed 2", .bedroom, 30, 0, 33.7, 2.5)
        drawn(&f, "Bed 3", .bedroom, 40, 0, 42.8, 2.7)
        drawn(&f, "Bedroom", .bedroom, 50, 0, 53.4, 2.7)
        f.renumberRooms()
        XCTAssertEqual(f.rooms.first { $0.kind == .laundry && !$0.isSection }?.name, "Laundry")
        let beds = f.rooms.filter { $0.kind == .bedroom }.map(\.name).sorted()
        XCTAssertEqual(beds, ["Bed 1", "Bed 2", "Bed 3", "Bed 4"])
        XCTAssertTrue(PlanNames.isAutomatic("BEDROOM 3"))
        XCTAssertFalse(PlanNames.isAutomatic("Sun Room"))
    }

    // MARK: 6. Steps only for a real level change

    func testStepsNeedARealChangeInFloorHeight() {
        // Noise: walls a little low or high, or one wall alone, is never a step.
        XCTAssertNil(LevelSteps.offset(bases: [0.1, 0.1, 0.11], main: 0))
        XCTAssertNil(LevelSteps.offset(bases: [0.2], main: 0))
        XCTAssertNil(LevelSteps.offset(bases: [-0.02, 0, 0.13, 0.14], main: 0))
        XCTAssertEqual(LevelSteps.offset(bases: [-0.17, -0.18, -0.17], main: 0) ?? 0, -0.17, accuracy: 1e-9)

        func pair(right: Double) -> Floor {
            var f = Floor(name: "Ground")
            let outline = [Point2(0, 0), Point2(4, 0), Point2(8, 0), Point2(8, 4), Point2(4, 4), Point2(0, 4)]
            for i in outline.indices { _ = f.addWall(from: outline[i], to: outline[(i + 1) % outline.count], snap: 0.01) }
            _ = f.addWall(from: Point2(4, 0), to: Point2(4, 4), snap: 0.01)
            _ = f.addRoom(at: Point2(2, 2), kind: .dining)
            _ = f.addRoom(at: Point2(6, 2), kind: .living)
            for i in f.walls.indices {
                guard case let (a, b)? = f.ends(of: f.walls[i]) else { continue }
                let onlyRight = min(a.x, b.x) >= 4 - 1e-6 && max(a.x, b.x) > 4 + 1e-6 || (a.x > 7.9 && b.x > 7.9)
                f.walls[i].baseHeight = onlyRight ? right : 0
            }
            _ = f.addOpening(.door, near: Point2(4, 2))
            f.applyFloorOffsets()
            return f
        }
        var noisy = pair(right: 0.09)
        XCTAssertEqual(noisy.addLevelSteps(), 0, "9 cm is the scanner, not a step")
        var real = pair(right: -0.18)
        XCTAssertEqual(real.addLevelSteps(), 1)
    }

    // MARK: 7. Shower

    func testTheBathroomWithToiletAndVanityGetsItsShower() {
        // 2.6 × 1.7 m, door near the top of the short left wall, toilet and vanity along the bottom.
        var f = Floor(name: "Ground")
        box(&f, 0, 0, 2.6, 1.7)
        _ = f.addRoom(at: Point2(1.3, 0.85), kind: .bathroom)
        _ = f.addOpening(.door, near: Point2(0, 0.45))
        f.icons.append(PlacedIcon(symbol: "toilet.fill", position: Point2(1.5, 1.35), width: 0.4, depth: 0.7))
        f.icons.append(PlacedIcon(symbol: "sink.fill", position: Point2(2.2, 1.45), width: 0.6, depth: 0.45))
        XCTAssertEqual(f.addMissingShowers(), 1)
        XCTAssertTrue(f.icons.contains { $0.symbol == "shower.fill" && $0.guessed == true })
    }

    // MARK: 8. The yard

    func testYardFurnitureFollowsTheSwitchAndTheYardIsNeverInside() {
        var f = Floor(name: "Ground")
        box(&f, 0, 0, 7, 12)
        _ = f.addWall(from: Point2(0, 6), to: Point2(7, 6), snap: 0.01)
        _ = f.addRoom(at: Point2(3, 3), kind: .living)
        _ = f.addRoom(at: Point2(3, 9), kind: .bedroom)
        let house = f.internalArea
        // The yard as it came: a box round the house and the lawn to its left, a fence along its top
        // and an angled line from the fence to the house corner.
        drawn(&f, "Front Yard", .other, -5, -1, 7, 13, section: true)
        _ = f.addWall(from: Point2(-5, -1.5), to: Point2(-1.2, -1.5), snap: 0.01)
        _ = f.addWall(from: Point2(-1.2, -1.5), to: Point2(0, 0), snap: 0.01)
        let chair = PlacedIcon(symbol: "chair.fill", position: Point2(-3, 5), width: 0.6, depth: 0.6)
        f.icons.append(chair)
        XCTAssertEqual(f.internalArea, house, accuracy: 0.01, "the yard is never inside")
        f.settleForReview()
        XCTAssertTrue(f.rooms.first { $0.name == "Front Yard" }?.isOutdoorArea ?? false)
        XCTAssertFalse(f.walls.contains { w in
            guard case let (a, b)? = f.ends(of: w) else { return false }
            return min(a.x, b.x) < -0.5
        }, "no line left running into the yard")
        XCTAssertEqual(f.internalArea, house, accuracy: 0.01)
        XCTAssertFalse(chair.isShown(fixtures: true, furniture: false))
        XCTAssertTrue(chair.isShown(fixtures: true, furniture: true))
    }
}
