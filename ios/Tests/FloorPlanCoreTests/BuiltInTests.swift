import XCTest
@testable import FloorPlanCore

/// Built-ins on evidence only (issue 9 and 10, tuned together on one set of bedrooms), nothing drawn
/// on top of anything else (issue 12), and the two switches doing only what they say (issue 13).
final class BuiltInTests: XCTestCase {
    // MARK: Fixtures

    private func wall(_ a: Point2, _ b: Point2) -> ScanSurface {
        var s = ScanSurface(kind: .wall, center: (a + b) / 2, axis: (b - a).normalized, width: a.distance(to: b),
                            height: 2.7, centerY: 1.35, story: 0)
        s.confidence = 2
        return s
    }

    private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> [ScanSurface] {
        let p = [Point2(x, y), Point2(x + w, y), Point2(x + w, y + h), Point2(x, y + h)]
        return (0..<4).map { wall(p[$0], p[($0 + 1) % 4]) }
    }

    private func storage(_ c: Point2, _ w: Double, _ d: Double, height: Double?, confidence: Int?) -> ScanObject {
        ScanObject(category: "storage", center: c, rotation: 0, width: w, depth: d, story: 0, confidence: confidence, height: height)
    }

    /// A 4 × 3.5 m bedroom with a bed, plus whatever storage the scanner reported.
    private func bedroom(_ extra: [ScanObject]) -> PlanBuilder.Result {
        var scan = ScanData()
        scan.surfaces = box(0, 0, 4, 3.5)
        scan.sections = [ScanSectionMark(label: "bedroom", center: Point2(2, 1.75), story: 0)]
        scan.objects = [ScanObject(category: "bed", center: Point2(2, 2.4), rotation: 0, width: 1.53, depth: 2.03,
                                   story: 0, confidence: 2, height: 0.6)] + extra
        var options = PlanBuilder.Options()
        options.squareToPage = false
        return PlanBuilder.build(scan, options: options)
    }

    private func builtIns(_ f: Floor?) -> [PlacedIcon] {
        (f?.icons ?? []).filter { FixtureSymbols.isBuiltIn($0.symbol) }
    }

    // MARK: Issue 9 and 10: false robes and missed built-ins, on the same bedrooms

    func testABedroomWithoutARobeScannedThreeWaysGetsNone() {
        let scans: [[ScanObject]] = [
            // A bedside table against the wall.
            [storage(Point2(0.9, 3.2), 0.5, 0.45, height: 0.6, confidence: 2)],
            // A chest of drawers against the wall: long enough, but waist high.
            [storage(Point2(3.0, 0.3), 1.2, 0.5, height: 1.0, confidence: 2)],
            // Something the scanner was unsure of, standing in the room.
            [storage(Point2(2.0, 0.9), 1.6, 0.6, height: nil, confidence: 0)],
        ]
        for (n, extra) in scans.enumerated() {
            let built = bedroom(extra)
            let f = built.floors.first
            XCTAssertEqual(f?.rooms.first?.kind, .bedroom, "scan \(n + 1)")
            XCTAssertTrue(builtIns(f).isEmpty, "scan \(n + 1): no robe in a bedroom without one")
            XCTAssertTrue((built.diagnostic.notes ?? []).contains { $0.hasPrefix("Built-in left off") },
                          "scan \(n + 1): why it was left off is in the scan's notes")
        }
    }

    func testABedroomWithARobeScannedThreeWaysGetsExactlyOne() {
        // 1. Seen once, clearly.
        let once = bedroom([storage(Point2(2, 0.3), 2.4, 0.6, height: 2.1, confidence: 2)])
        XCTAssertEqual(builtIns(once.floors.first).count, 1)
        XCTAssertEqual(builtIns(once.floors.first).first?.symbol, "robe.builtin")
        XCTAssertEqual(builtIns(once.floors.first).first?.source, "scan")
        XCTAssertTrue((once.diagnostic.notes ?? []).contains { $0.hasPrefix("Built-in drawn") && $0.contains("ROBE") })

        // 2. Walked twice: the whole robe, and again in two halves along the same wall.
        let twice = bedroom([
            storage(Point2(2, 0.3), 2.4, 0.6, height: 2.1, confidence: 2),
            storage(Point2(1.35, 0.3), 1.3, 0.6, height: 2.1, confidence: 1),
            storage(Point2(2.55, 0.32), 1.3, 0.6, height: 2.0, confidence: 2),
        ])
        XCTAssertEqual(builtIns(twice.floors.first).count, 1, "one robe, however often it was seen")

        // 3. Missed by the scanner (unsure of it), found in a still from the video.
        let missed = bedroom([storage(Point2(2.0, 0.9), 1.6, 0.6, height: nil, confidence: 0)])
        guard let floor = missed.floors.first, let room = floor.rooms.first(where: { $0.kind == .bedroom }) else { return XCTFail("no bedroom") }
        var project = Project(addressLine1: "1 Test St", floors: [floor])
        project.applyAIFixes([.addCupboard(room: room.id, side: .top, width: 2.4, symbol: "robe.builtin")])
        XCTAssertEqual(builtIns(project.floors.first).count, 1)
        XCTAssertEqual(builtIns(project.floors.first).first?.source, "video")
        // The video saying so again, or as a robe, adds nothing more.
        project.applyAIFixes([.addRobe(room: room.id, side: .top, width: 2.4)])
        XCTAssertEqual(builtIns(project.floors.first).count, 1)
    }

    func testTheVideoNeverAddsARobeOverTheScannersOwn() {
        let built = bedroom([storage(Point2(2, 0.3), 2.4, 0.6, height: 2.1, confidence: 2)])
        guard let floor = built.floors.first, let room = floor.rooms.first else { return XCTFail("no room") }
        var project = Project(addressLine1: "1 Test St", floors: [floor])
        project.applyAIFixes([.addRobe(room: room.id, side: .top, width: 2.4),
                              .addCupboard(room: room.id, side: .top, width: 2.4, symbol: "robe.builtin")])
        XCTAssertEqual(builtIns(project.floors.first).count, 1)
    }

    func testWithoutStillsTheAICannotAddARobe() {
        let built = bedroom([])
        guard let floor = built.floors.first else { return XCTFail("no floor") }
        let project = Project(addressLine1: "1 Test St", floors: [floor])
        let plan = AIPlanDescription.make(project)
        guard let short = plan.rooms.keys.first else { return XCTFail("no room id") }
        let text = """
        {"fixes": [{"type": "addRobe", "room": "\(short)", "side": "top", "width": 2.4, "confidence": "high", "why": "bedrooms have robes"},
                   {"type": "addCupboard", "room": "\(short)", "name": "robe", "side": "top", "confidence": "high", "why": "likely"}]}
        """
        let blind = AIPlanParser.parse(text, plan: plan, hasStills: false)
        XCTAssertTrue(blind.fixes.isEmpty, "a robe is only added from what a still shows")
        XCTAssertFalse(blind.doubts.isEmpty, "it is offered as something to look at instead")
        XCTAssertEqual(AIPlanParser.parse(text, plan: plan, hasStills: true).fixes.count, 2)
    }

    func testStorageOutsideBedroomsIsStillDrawn() {
        // Kitchen joinery is waist high and stands where the kitchen is: it is never held to a robe's height.
        var scan = ScanData()
        scan.surfaces = box(0, 0, 4, 3)
        scan.sections = [ScanSectionMark(label: "kitchen", center: Point2(2, 1.5), story: 0)]
        scan.objects = [ScanObject(category: "stove", center: Point2(2, 0.3), rotation: 0, width: 0.6, depth: 0.6, story: 0),
                        storage(Point2(3.2, 0.3), 1.2, 0.6, height: 0.9, confidence: 1)]
        var options = PlanBuilder.Options()
        options.squareToPage = false
        let f = PlanBuilder.build(scan, options: options).floors.first
        XCTAssertEqual(builtIns(f).count, 1)
    }

    func testATooSmallStairInABedroomIsNotMadeARobe() {
        var f = room(4, 3.5, kind: .bedroom)
        f.icons.append(PlacedIcon(symbol: "stairs", position: Point2(2, 1.8), width: 0.6, depth: 0.6))
        f.applyBenchmarkRules()
        XCTAssertTrue(builtIns(f).isEmpty, "a bedroom is never given a robe just for being a bedroom")
    }

    func testARobeAddedByHandGoesAlongAFreeWall() {
        var f = room(4, 3.5, kind: .bedroom)
        guard let id = f.rooms.first?.id else { return XCTFail("no room") }
        f.icons.append(PlacedIcon(symbol: "bed.double.fill", position: Point2(2, 1.1), width: 1.53, depth: 2.03))
        guard let robe = f.addBuiltIn("robe.builtin", inRoom: id), let icon = f.icons.first(where: { $0.id == robe }) else {
            return XCTFail("no robe added")
        }
        XCTAssertEqual(icon.source, "user")
        XCTAssertEqual(FixtureSymbols.quickBuiltIn(for: .bedroom).symbol, "robe.builtin")
        let bed = f.icons.first { $0.symbol == "bed.double.fill" }!
        XCTAssertFalse(ItemOverlap.clash(icon, bed), "clear of the bed")
    }

    func testARobeAndACupboardInOneSpotAreOneBuiltIn() {
        var f = room(4, 3.5, kind: .bedroom)
        f.icons.append(PlacedIcon(symbol: "robe.builtin", position: Point2(2, 0.3), width: 2.4, depth: 0.6))
        f.icons.append(PlacedIcon(symbol: "cabinet.fill", position: Point2(2.1, 0.32), width: 2.2, depth: 0.6))
        XCTAssertEqual(f.removeDoubleItems(), 1)
        XCTAssertEqual(builtIns(f).count, 1)
    }

    // MARK: Issue 12: nothing drawn on top of anything else

    private func room(_ w: Double, _ h: Double, kind: RoomKind) -> Floor {
        var f = Floor(name: "Ground")
        _ = f.addWall(from: Point2(0, 0), to: Point2(w, 0), snap: 0.01)
        _ = f.addWall(from: Point2(w, 0), to: Point2(w, h), snap: 0.01)
        _ = f.addWall(from: Point2(w, h), to: Point2(0, h), snap: 0.01)
        _ = f.addWall(from: Point2(0, h), to: Point2(0, 0), snap: 0.01)
        _ = f.addRoom(at: Point2(w / 2, h / 2), kind: kind)
        return f
    }

    private func item(_ symbol: String, _ x: Double, _ y: Double, _ w: Double, _ d: Double, confidence: Int? = 2) -> PlacedIcon {
        var i = PlacedIcon(symbol: symbol, position: Point2(x, y), width: w, depth: d)
        i.source = "scan"
        i.confidence = confidence
        return i
    }

    private func clashes(_ f: Floor) -> Int {
        let items = f.icons.filter { !$0.isShape }
        var n = 0
        for i in items.indices { for j in items.indices where j > i && ItemOverlap.clash(items[i], items[j]) { n += 1 } }
        return n
    }

    func testACupboardOverTheBedMovesAlongItsWall() {
        var f = room(5, 3.5, kind: .bedroom)
        let bed = item("bed.double.fill", 1.5, 1.1, 1.53, 2.03)
        let robe = item("robe.builtin", 2.0, 0.3, 1.8, 0.6)
        f.icons = [bed, robe]
        XCTAssertTrue(ItemOverlap.clash(bed, robe))
        let done = f.resolveItemOverlaps()
        XCTAssertEqual(done.count, 1)
        XCTAssertEqual(f.icons.count, 2, "both are real: neither goes")
        XCTAssertEqual(f.icons.first { $0.id == bed.id }?.position, bed.position, "the bed stays")
        guard let moved = f.icons.first(where: { $0.id == robe.id }) else { return XCTFail("robe gone") }
        XCTAssertEqual(moved.position.y, 0.3, accuracy: 1e-9, "still against its wall")
        XCTAssertGreaterThan(moved.position.x, 3.1)
        XCTAssertEqual(clashes(f), 0)
    }

    func testABedsideTableNextToTheBedIsNeverMoved() {
        var f = room(5, 3.5, kind: .bedroom)
        let bed = item("bed.double.fill", 1.5, 1.1, 1.53, 2.03)
        let side = item("cabinet.fill", 2.5, 0.3, 0.5, 0.45)
        f.icons = [bed, side]
        XCTAssertTrue(f.resolveItemOverlaps().isEmpty)
        XCTAssertEqual(f.icons.first { $0.id == side.id }?.position, side.position)
    }

    func testACupboardMisreadOverTheBedGoes() {
        var f = room(5, 3.5, kind: .bedroom)
        let bed = item("bed.double.fill", 1.5, 1.1, 1.53, 2.03)
        let misread = item("robe.builtin", 1.55, 1.12, 1.5, 2.0, confidence: 1)
        f.icons = [bed, misread]
        f.resolveItemOverlaps()
        XCTAssertEqual(f.icons.map(\.id), [bed.id], "the same thing read as two kinds: the surer one stays")
    }

    func testThingsMeantToOverlapAreLeftAndHandPlacedOnesStay() {
        var f = room(5, 4, kind: .kitchen)
        let bench = item("joinery.builtin", 2.5, 0.3, 3.0, 0.6)
        let sink = item("sink.kitchen", 2.5, 0.3, 0.9, 0.5)
        let table = item("table.furniture.fill", 2.5, 2.5, 1.8, 0.9)
        let chair = item("chair.fill", 2.5, 2.9, 0.5, 0.5)
        var mine = PlacedIcon(symbol: "sofa.fill", position: Point2(1.0, 2.5), width: 2.1, depth: 0.9)
        mine.source = "user"
        let overMine = item("tv.fill", 1.0, 2.5, 1.4, 0.3, confidence: 1)
        f.icons = [bench, sink, table, chair, mine, overMine]
        f.resolveItemOverlaps()
        for kept in [bench, sink, table, chair, mine] {
            XCTAssertEqual(f.icons.first { $0.id == kept.id }?.position, kept.position)
        }
        XCTAssertEqual(clashes(f), 0)
    }

    func testFivePlansComeOutWithNothingOnTopOfAnythingElse() {
        let plans: [[PlacedIcon]] = [
            [item("bed.double.fill", 1.5, 1.1, 1.53, 2.03), item("robe.builtin", 2.0, 0.3, 1.8, 0.6), item("cabinet.fill", 0.4, 2.6, 0.5, 0.45)],
            [item("sofa.fill", 2.0, 2.0, 2.1, 0.9), item("table.furniture.fill", 2.2, 2.1, 1.8, 0.9, confidence: 1)],
            [item("bed.double.fill", 2.0, 1.5, 1.53, 2.03), item("cabinet.fill", 2.0, 1.6, 1.2, 0.6, confidence: 1)],
            [item("toilet.fill", 0.3, 0.4, 0.4, 0.7), item("cabinet.fill", 0.35, 0.45, 0.6, 0.6, confidence: 0)],
            [item("robe.builtin", 2.5, 0.3, 2.4, 0.6), item("linen.builtin", 2.6, 0.3, 0.9, 0.5, confidence: 1),
             item("bed.double.fill", 2.5, 2.2, 1.53, 2.03)],
        ]
        for (n, icons) in plans.enumerated() {
            var f = room(5, 3.5, kind: .bedroom)
            f.icons = icons
            f.removeDoubleItems()
            f.resolveItemOverlaps()
            XCTAssertEqual(clashes(f), 0, "plan \(n + 1)")
        }
    }

    func testTheReviewPassSettlesOverlaps() {
        var f = room(5, 3.5, kind: .bedroom)
        f.icons = [item("bed.double.fill", 1.5, 1.1, 1.53, 2.03), item("robe.builtin", 2.0, 0.3, 1.8, 0.6)]
        f.settleForReview()
        XCTAssertEqual(clashes(f), 0)
        XCTAssertEqual(f.icons.count, 2)
    }

    // MARK: Issue 13: each switch does only what it says

    func testEachSwitchOnlyAffectsWhatItsSubtitleSays() {
        func shown(_ symbol: String, fixtures: Bool, furniture: Bool) -> Bool {
            PlacedIcon(symbol: symbol, position: .zero, width: 1, depth: 1).isShown(fixtures: fixtures, furniture: furniture)
        }
        let fixed = ["toilet.fill", "bathtub.fill", "sink.fill", "shower.fill", "stove.fill", "oven.fill", "refrigerator.fill",
                     "washer.fill", "dryer.fill"]
        let movable = ["bed.double.fill", "sofa.fill", "table.furniture.fill", "desk.office", "car.fill", "chair.fill"]
        for s in fixed {
            XCTAssertTrue(shown(s, fixtures: true, furniture: false), s)
            XCTAssertFalse(shown(s, fixtures: false, furniture: true), s)
        }
        for s in movable {
            XCTAssertTrue(shown(s, fixtures: false, furniture: true), s)
            XCTAssertFalse(shown(s, fixtures: true, furniture: false), s)
        }
        // Part of the building: neither switch hides it.
        // F13: stairs, kitchen benches and cupboards stay whatever the switches say.
        for s in ["stairs", "stairs.spiral", "lift", "location.north.fill", "bench.builtin", "bench.island", "sink.kitchen",
                  "cabinet.fill", "robe.builtin", "pantry.builtin", "linen.builtin", "joinery.builtin", "landing.stair"] {
            XCTAssertTrue(shown(s, fixtures: false, furniture: false), s)
        }
        // The words on the switches say where built-ins go.
        XCTAssertTrue(PlanItemGroups.fixedDetail.contains("built-in robes"))
        XCTAssertTrue(PlanItemGroups.fixedDetail.contains("pantry"))
        XCTAssertTrue(PlanItemGroups.movableDetail.contains("cars"))
    }
}
