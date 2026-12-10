import XCTest
@testable import FloorPlanCore

/// Live labels while scanning: the walk-in robe rule, the questions asked when the scanner can't tell,
/// and the user's corrections being applied when the plan is built, rebuilt and merged.
final class LiveLabelsTests: XCTestCase {
    // MARK: Fixtures

    private let a = Point2(0, 0), b = Point2(4, 0), c = Point2(6, 0), d = Point2(6, 2)
    private let e = Point2(4, 2), f = Point2(4, 3.5), g = Point2(0, 3.5)

    private func wall(_ p: Point2, _ q: Point2, height: Double = 2.6) -> ScanSurface {
        var s = ScanSurface(kind: .wall, center: (p + q) / 2, axis: (q - p).normalized, width: p.distance(to: q),
                            height: height, centerY: height / 2, story: 0)
        s.confidence = 2
        return s
    }

    /// A 4 × 3.5 m bedroom (with a bed) and a 2 × 2 m room off it, sharing the wall from (4, 0) to (4, 2).
    private func bedroomAndSmallRoom(smallRoomWalls height: Double = 2.6, objects extra: [ScanObject] = [],
                                     windows: [ScanSurface] = []) -> ScanData {
        var scan = ScanData()
        scan.surfaces = [wall(a, b), wall(b, c, height: height), wall(c, d, height: height), wall(d, e, height: height),
                         wall(b, e), wall(e, f), wall(f, g), wall(g, a)] + windows
        scan.objects = [ScanObject(category: "bed", center: Point2(2, 2.2), rotation: 0, width: 1.53, depth: 2.03,
                                   story: 0, confidence: 2, height: 0.6)] + extra
        return scan
    }

    private func robe(_ at: Point2, width: Double = 1.8, id: UUID? = nil) -> ScanObject {
        ScanObject(category: "storage", center: at, rotation: 0, width: width, depth: 0.6, story: 0, centerY: 1.1,
                   confidence: 2, height: 2.2, identifier: id)
    }

    private func options() -> PlanBuilder.Options {
        var o = PlanBuilder.Options()
        o.squareToPage = false
        return o
    }

    private func kind(at p: Point2, in floor: Floor?) -> RoomKind? {
        floor?.rooms.first { Geometry.contains(floor!.polygon(of: $0), p) }?.kind
    }

    // MARK: JSON scan files, as RoomPlan writes them

    private func surfaceJSON(_ p: Point2, _ q: Point2, height: Double = 2.6, bottom: Double = 0, id: UUID = UUID()) -> [String: Any] {
        let m = (p + q) / 2, u = (q - p).normalized
        return ["identifier": id.uuidString,
                "transform": [u.x, 0, u.y, 0, 0, 1, 0, 0, -u.y, 0, u.x, 0, m.x, bottom + height / 2, m.y, 1],
                "dimensions": [p.distance(to: q), height, 0]]
    }

    private func objectJSON(_ category: String, _ at: Point2, w: Double, h: Double, d: Double, id: UUID) -> [String: Any] {
        ["identifier": id.uuidString, "category": [category: [String: Any]()],
         "transform": [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, at.x, h / 2, at.y, 1], "dimensions": [w, h, d]]
    }

    private func scanFile(objects: [[String: Any]], windows: [[String: Any]] = [], corrections: [ScanCorrection],
                          pieces: [[String: Any]] = []) -> Data {
        let walls = [(a, b), (b, c), (c, d), (d, e), (b, e), (e, f), (f, g), (g, a)].map { surfaceJSON($0.0, $0.1) }
        var root: [String: Any] = [
            "structure": ["walls": walls, "doors": [], "windows": windows, "openings": [], "objects": objects],
            "beleef": ["axes": 0, "corrections": corrections.map(\.json)],
        ]
        if !pieces.isEmpty { root["pieces"] = pieces }
        return try! JSONSerialization.data(withJSONObject: root)
    }

    private func build(_ data: Data) -> Floor? {
        guard let scan = ScanParser.parse(data) else { return nil }
        return PlanBuilder.build(scan, options: options()).floors.first
    }

    // MARK: The walk-in robe rule

    func testASmallRoomLinedWithRobeOffABedroomIsAWalkInRobe() {
        let scan = bedroomAndSmallRoom(objects: [robe(Point2(5, 0.35))])
        let floor = PlanBuilder.build(scan, options: options()).floors.first
        XCTAssertEqual(kind(at: Point2(5, 1), in: floor), .wir)
        XCTAssertEqual(kind(at: Point2(2, 2), in: floor), .bedroom)
    }

    func testAWalkInRobeEdgedByLowWallsIsStillNeverABalcony() {
        let scan = bedroomAndSmallRoom(smallRoomWalls: 1.0, objects: [robe(Point2(5, 0.35))])
        let floor = PlanBuilder.build(scan, options: options()).floors.first
        XCTAssertEqual(kind(at: Point2(5, 1), in: floor), .wir)
    }

    func testAnEmptySmallRoomIsNotGuessedARobe() {
        let floor = PlanBuilder.build(bedroomAndSmallRoom(), options: options()).floors.first
        XCTAssertNotEqual(kind(at: Point2(5, 1), in: floor), .wir)
    }

    func testRobeRuleFacts() {
        // Off a bedroom, a metre of robe is enough.
        XCTAssertTrue(RobeRules.isWalkInRobe(LiveRoomFacts(area: 4, perimeter: 8, categories: ["storage"], storageRun: 1.2, offBedroom: true, shortSide: 2)))
        // Too narrow to walk into: a built-in robe, not a walk-in one.
        XCTAssertFalse(RobeRules.isWalkInRobe(LiveRoomFacts(area: 1.5, perimeter: 5.5, categories: ["storage"], storageRun: 2.4, offBedroom: true, shortSide: 0.6)))
        // A toilet makes it an ensuite, never a robe.
        XCTAssertFalse(RobeRules.isWalkInRobe(LiveRoomFacts(area: 4, perimeter: 8, categories: ["storage", "toilet"], storageRun: 2, offBedroom: true, shortSide: 2)))
        // Too big.
        XCTAssertFalse(RobeRules.isWalkInRobe(LiveRoomFacts(area: 9, perimeter: 12, categories: ["storage"], storageRun: 3, offBedroom: true, shortSide: 3)))
        // Glass alone behind a balustrade is a balcony door, not robe doors.
        let balcony = LiveRoomFacts(area: 4, perimeter: 8, mirrorRun: 3.6, offBedroom: true, lowWalls: true, shortSide: 2)
        XCTAssertFalse(RobeRules.isWalkInRobe(balcony))
        XCTAssertEqual(RobeRules.kind(for: balcony, proposed: .balcony), .balcony)
        // A "balcony" off a bedroom with a robe in it is the walk-in robe.
        let robeNotBalcony = LiveRoomFacts(area: 4, perimeter: 8, categories: ["storage"], storageRun: 1.5, offBedroom: true, lowWalls: true, shortSide: 2)
        XCTAssertEqual(RobeRules.kind(for: robeNotBalcony, proposed: .balcony), .wir)
        // Rooms that are plainly something else keep their kind.
        XCTAssertEqual(RobeRules.kind(for: robeNotBalcony, proposed: .bedroom), .bedroom)
    }

    func testMirroredSlidingDoorsAreARobeNotAWindow() {
        XCTAssertTrue(RobeRules.isMirroredRobeDoor(sill: 0, height: 2.1, width: 1.8, sides: [.bedroom, .wir], sideAreas: [14, 4]))
        XCTAssertTrue(RobeRules.isMirroredRobeDoor(sill: 0.05, height: 2.2, width: 2.4, sides: [.bedroom, .storage], sideAreas: [14, 1.4]))
        // Out to a balcony: a real glass door.
        XCTAssertFalse(RobeRules.isMirroredRobeDoor(sill: 0, height: 2.1, width: 2.4, sides: [.bedroom, .balcony], sideAreas: [14, 4]))
        // On an outside wall: a window.
        XCTAssertFalse(RobeRules.isMirroredRobeDoor(sill: 0, height: 2.1, width: 1.8, sides: [.bedroom], sideAreas: [14]))
        // A window with a sill is a window.
        XCTAssertFalse(RobeRules.isMirroredRobeDoor(sill: 0.9, height: 1.2, width: 1.8, sides: [.bedroom, .wir], sideAreas: [14, 4]))
    }

    func testFullHeightGlassIntoTheWalkInRobeBecomesSlidingDoors() {
        var window = ScanSurface(kind: .window, center: Point2(4, 1), axis: Point2(0, 1), width: 1.6, height: 2.1, centerY: 1.05, story: 0)
        window.confidence = 1
        let scan = bedroomAndSmallRoom(objects: [robe(Point2(5, 0.35))], windows: [window])
        let floor = PlanBuilder.build(scan, options: options()).floors.first
        XCTAssertEqual(kind(at: Point2(5, 1), in: floor), .wir)
        XCTAssertTrue(floor?.openings.contains { $0.kind == .slidingDoor } == true)
        XCTAssertFalse(floor?.openings.contains { $0.kind == .window } == true)
        XCTAssertFalse(floor?.walls.contains { $0.isGlass } == true)
    }

    // MARK: Corrections applied when the plan is built

    func testARoomNamedDuringTheScanKeepsThatName() {
        let ensuite = ScanCorrection(target: .room, id: UUID(), original: "unidentified", label: "Ensuite", x: 5, y: 0.3, z: 1)
        let floor = build(scanFile(objects: [], corrections: [ensuite]))
        XCTAssertEqual(kind(at: Point2(5, 1), in: floor), .ensuite)
        let sun = ScanCorrection(target: .room, id: UUID(), original: "unidentified", label: "Sunroom", x: 5, y: 0.3, z: 1)
        let named = build(scanFile(objects: [], corrections: [sun]))
        XCTAssertEqual(named?.rooms.first { Geometry.contains(named!.polygon(of: $0), Point2(5, 1)) }?.name, "Sunroom")
    }

    func testCorrectingACupboardOverridesWhatIsDrawn() {
        let id = UUID()
        let linen = ScanCorrection(target: .object, id: id, original: "storage", label: "Linen", x: 1.5, y: 1.1, z: 0.35)
        let floor = build(scanFile(objects: [objectJSON("storage", Point2(1.5, 0.35), w: 1.2, h: 2.2, d: 0.6, id: id)], corrections: [linen]))
        let icon = floor?.icons.first { $0.symbol == "linen.builtin" }
        XCTAssertNotNil(icon)
        XCTAssertEqual(icon?.source, "user")
        XCTAssertFalse(floor?.icons.contains { $0.symbol == "robe.builtin" || $0.symbol == "cabinet.fill" } == true)
    }

    func testNotThereRemovesIt() {
        let bed = UUID()
        let gone = ScanCorrection(target: .object, id: bed, original: "bed", label: LiveLabels.notThere, x: 2, y: 0.3, z: 2.2)
        var options = self.options()
        options.includeFurniture = true
        let data = scanFile(objects: [objectJSON("bed", Point2(2, 2.2), w: 1.53, h: 0.6, d: 2.03, id: bed)], corrections: [gone])
        let scan = ScanParser.parse(data)
        XCTAssertEqual(scan?.objects.count, 0)
        let floor = scan.map { PlanBuilder.build($0, options: options).floors.first } ?? nil
        XCTAssertFalse(floor?.icons.contains { $0.symbol.hasPrefix("bed") } == true)
    }

    func testACorrectionHoldsThroughARoomCutAndARebuild() {
        // The same robe seen twice (the room was cut and scanned again): a new identifier the second time.
        let first = UUID(), second = UUID()
        let wir = ScanCorrection(target: .object, id: first, original: "storage", label: "Walk-in robe", x: 5, y: 1.1, z: 0.35)
        let data = scanFile(objects: [objectJSON("storage", Point2(5, 0.35), w: 1.8, h: 2.2, d: 0.6, id: first),
                                      objectJSON("storage", Point2(5.05, 0.36), w: 1.8, h: 2.2, d: 0.6, id: second)],
                            corrections: [wir])
        for pass in 0..<2 {
            let floor = build(data)
            XCTAssertEqual(kind(at: Point2(5, 1), in: floor), .wir, "build \(pass + 1)")
            XCTAssertEqual(floor?.icons.filter { $0.symbol == "robe.builtin" }.count, 1, "build \(pass + 1): one robe, as the user said")
        }
    }

    func testACorrectionMadeInALaterPartFollowsThatPart() {
        // A piece in axes 1 carries the same small room; the correction was made in axes 1 by position only.
        let piece: [String: Any] = [
            "structure": ["walls": [(a, b), (b, c), (c, d), (d, e), (b, e), (e, f), (f, g), (g, a)].map { surfaceJSON($0.0, $0.1) },
                          "objects": [objectJSON("storage", Point2(1.5, 0.35), w: 1.2, h: 2.2, d: 0.6, id: UUID())]],
            "axes": 1, "level": 0,
        ]
        let pantry = ScanCorrection(target: .object, id: nil, original: "storage", label: "Pantry", x: 1.5, y: 1.1, z: 0.35, axes: 1)
        let scan = ScanParser.parse(scanFile(objects: [objectJSON("storage", Point2(1.5, 0.35), w: 1.2, h: 2.2, d: 0.6, id: UUID())],
                                             corrections: [pantry], pieces: [piece]))
        XCTAssertNil(scan?.objects.first?.userLabel, "the main part, in other axes, is left alone")
        XCTAssertEqual(scan?.pieces.first?.objects.first?.userLabel, "Pantry")
    }

    func testMirrorWardrobeAnswerOnAWindow() {
        let id = UUID()
        let mirror = ScanCorrection(target: .surface, id: id, original: "window", label: "Mirror wardrobe", x: 4, y: 1.05, z: 1,
                                    beyond: Point2(5, 1))
        let window = surfaceJSON(Point2(4, 0.2), Point2(4, 1.8), height: 2.1, id: id)
        let scan = ScanParser.parse(scanFile(objects: [], windows: [window], corrections: [mirror]))
        XCTAssertTrue(scan?.surfaces.contains { $0.kind == .door && $0.userLabel == "Sliding door" } == true)
        XCTAssertTrue(scan?.objects.contains { $0.userLabel == "Robe" && $0.center.x > 4 } == true)
        let floor = scan.map { PlanBuilder.build($0, options: options()).floors.first } ?? nil
        XCTAssertTrue(floor?.openings.contains { $0.kind == .slidingDoor } == true)
        XCTAssertTrue(floor?.icons.contains { $0.symbol == "robe.builtin" } == true)
    }

    func testCorrectionsRoundTripThroughTheScanFile() {
        let one = ScanCorrection(target: .room, id: UUID(), original: "unidentified", label: "Walk-in robe", x: 5, y: 0.3, z: 1,
                                 axes: 0, level: 1, source: "question", beyond: Point2(1, 2))
        let data = scanFile(objects: [], corrections: [])
        let added = ScanCorrections.adding(one, toScanJSON: data)
        let back = added.map { ScanCorrections.list(fromScanJSON: $0) } ?? []
        XCTAssertEqual(back, [one])
        // A second answer about the same thing replaces the first.
        var again = one
        again.label = "Ensuite"
        let twice = ScanCorrections.adding(again, toScanJSON: added!).map { ScanCorrections.list(fromScanJSON: $0) } ?? []
        XCTAssertEqual(twice.map(\.label), ["Ensuite"])
    }

    func testUserRoomsComeBackAfterTheAutomaticPasses() {
        let robe = ScanCorrection(target: .room, id: UUID(), original: "unidentified", label: "Walk-in robe", x: 5, y: 0.3, z: 1)
        let data = scanFile(objects: [], corrections: [robe])
        guard let scan = ScanParser.parse(data) else { return XCTFail("no scan") }
        let built = PlanBuilder.build(scan, options: options())
        var floor = built.floors[0]
        // Something later renames it a balcony.
        let spot = built.transform.apply(Point2(5, 1))
        if let room = floor.room(containing: spot), let i = floor.rooms.firstIndex(where: { $0.id == room.id }) {
            floor.rooms[i].kind = .balcony
        }
        built.applyUserRooms(to: &floor)
        XCTAssertEqual(floor.room(containing: spot)?.kind, .wir)
    }

    // MARK: Live labels, questions and marks

    private func thing(_ kind: LiveThing.Kind, _ category: String, at p: Point2, w: Double = 1, h: Double = 1,
                       confidence: Int? = 2, sill: Double? = nil) -> LiveThing {
        LiveThing(id: UUID(), kind: kind, category: category, x: p.x, y: 1, z: p.y, width: w, height: h, depth: 0.6,
                  confidence: confidence, sill: sill)
    }

    func testChipWordsAndMenus() {
        let small = LiveRoomFacts(area: 4, perimeter: 8, categories: ["storage"], storageRun: 0.8, shortSide: 2)
        let cupboard = thing(.object, "storage", at: Point2(0, 0), h: 2.2)
        XCTAssertEqual(LiveLabels.chipText(cupboard, room: small, corrected: nil), "Walk-in robe?")
        XCTAssertEqual(LiveLabels.chipText(cupboard, room: small, corrected: "Linen"), "Linen")
        let bedroom = LiveRoomFacts(area: 14, perimeter: 15, categories: ["bed", "storage"], storageRun: 1.8, shortSide: 3.5)
        XCTAssertEqual(LiveLabels.chipText(cupboard, room: bedroom, corrected: nil), "Robe")
        XCTAssertEqual(LiveLabels.choices(for: cupboard), LiveLabels.storageChoices)
        XCTAssertTrue(LiveLabels.choices(for: thing(.window, "window", at: .zero)).contains("Glass wall"))
        XCTAssertTrue(LiveLabels.choices(for: thing(.room, "bedroom", at: .zero)).contains("Walk-in robe"))
        XCTAssertEqual(LiveLabels.choices(for: thing(.object, "bed", at: .zero)).last, LiveLabels.notThere)
        XCTAssertEqual(LiveLabels.chipText(thing(.object, "sofa", at: .zero, confidence: 0), room: nil, corrected: nil), "Sofa?")
    }

    func testAtMostEightLabelsWithinFourMetresInFront() {
        var list = (0..<12).map { i in thing(.object, "chair", at: Point2(Double(i) * 0.3, -1)) }
        list.append(thing(.object, "bed", at: Point2(0, 3)))     // behind
        list.append(thing(.object, "sofa", at: Point2(0, -6)))   // too far
        let asked = thing(.object, "storage", at: Point2(3.4, -1.5))
        list.append(asked)
        let picked = LiveLabels.pick(list, eye: .zero, forward: Point2(0, -1), asking: asked.id)
        XCTAssertEqual(picked.count, 8)
        XCTAssertEqual(picked.first?.id, asked.id)
        XCTAssertFalse(picked.contains { $0.category == "bed" || $0.category == "sofa" })
    }

    func testQuestionsOnlyWhenRoomPlanIsNotSureAndNeverAboutLooseFurniture() {
        let living = LiveRoomFacts(area: 20, perimeter: 18, categories: ["sofa", "bed"], shortSide: 4)
        // Never about the TV, fireplace, table, chairs, sofa, oven or cooktop, however unsure.
        for category in ["sofa", "chair", "table", "television", "fireplace", "oven", "stove"] {
            XCTAssertNil(LiveAutoAsk.question(for: thing(.object, category, at: .zero, confidence: 0), room: living, eye: nil, guess: "Bed"),
                         category)
        }
        // Rooms and walls are never asked about by themselves.
        XCTAssertNil(LiveAutoAsk.question(for: thing(.room, "bedroom", at: .zero, confidence: 0), room: living, eye: nil))
        XCTAssertNil(LiveAutoAsk.question(for: thing(.wall, "wall", at: .zero, confidence: 0), room: living, eye: nil))
        // RoomPlan sure of it (high): never asked, whatever the AI says.
        for category in ["bed", "storage", "toilet", "sink", "stairs"] {
            XCTAssertNil(LiveAutoAsk.question(for: thing(.object, category, at: .zero, confidence: 2), room: living, eye: nil, guess: "Lounge"))
        }
        XCTAssertNil(LiveAutoAsk.question(for: thing(.door, "door", at: .zero, w: 0.82, h: 2.04, confidence: 2, sill: 0), room: living, eye: .zero))
        // Low or medium: asked, whether or not anything disagrees.
        XCTAssertNotNil(LiveAutoAsk.question(for: thing(.object, "bed", at: .zero, confidence: 0), room: living, eye: nil))
        XCTAssertNotNil(LiveAutoAsk.question(for: thing(.object, "sink", at: .zero, confidence: 1), room: living, eye: nil))
        XCTAssertNotNil(LiveAutoAsk.question(for: thing(.door, "door", at: .zero, w: 0.82, h: 2.04, confidence: 1, sill: 0), room: living, eye: .zero))
        // Glass: always, even when RoomPlan is sure.
        let glass = LiveAutoAsk.question(for: thing(.window, "window", at: Point2(0, -2), w: 2.4, h: 2.1, confidence: 2, sill: 0),
                                         room: living, eye: .zero)
        XCTAssertEqual(glass?.isGlass, true)
        // The AI's name only decides which choice comes first.
        let q = LiveAutoAsk.question(for: thing(.object, "bed", at: .zero, confidence: 0), room: living, eye: nil, guess: "Lounge")
        XCTAssertEqual(q?.choices.first, "Sofa")
        XCTAssertTrue(q?.choices.contains("Bed") == true)
        XCTAssertEqual(LiveAutoAsk.question(for: thing(.object, "bed", at: .zero, confidence: 0), room: living, eye: nil)?.choices.first, "Bed")
    }

    func testJoineryIsAskedWithTheJoineryChoices() {
        let kitchen = LiveRoomFacts(area: 12, perimeter: 14, categories: ["stove", "storage"], section: "kitchen")
        let q = LiveAutoAsk.question(for: thing(.object, "storage", at: .zero, confidence: 1), room: kitchen, eye: nil, guess: "Pantry")
        XCTAssertEqual(q?.isJoinery, true)
        XCTAssertEqual(q?.choices.first, "Pantry")
        for word in TapName.joineryChoices { XCTAssertTrue(q?.choices.contains(word) == true, word) }
    }

    func testTheSameThingsSeenInTheSameOrderGiveTheSameQuestions() {
        let room = LiveRoomFacts(area: 14, perimeter: 15, categories: ["bed", "storage"], section: "bedroom")
        let things = [
            thing(.object, "storage", at: Point2(1, 0), confidence: 1),
            thing(.object, "television", at: Point2(2, 0), confidence: 0),
            thing(.object, "bed", at: Point2(0, 1), confidence: 0),
            thing(.object, "toilet", at: Point2(3, 0), confidence: 2),
            thing(.door, "door", at: Point2(0, 3), w: 0.82, h: 2.04, confidence: 0, sill: 0),
            thing(.object, "sink", at: Point2(4, 0), confidence: 1),
        ]
        let seen: [UUID: Double] = [things[0].id: 3, things[1].id: 1, things[2].id: 2, things[3].id: 0, things[4].id: 5, things[5].id: 9.5]
        let first = LiveAutoAsk.candidates(things, firstSeen: seen, now: 10, room: room, eye: .zero)
        let again = LiveAutoAsk.candidates(things.reversed(), firstSeen: seen, now: 10, room: room, eye: .zero)
        XCTAssertEqual(first, again, "same input, same questions")
        // In the order first seen; the TV (excluded) and the toilet (RoomPlan sure) never; the basin not yet (seen 0.5 s ago).
        XCTAssertEqual(first.map(\.thing.id), [things[2].id, things[0].id, things[4].id])
        XCTAssertEqual(LiveAutoAsk.candidates(things, firstSeen: seen, now: 11, room: room, eye: .zero).last?.thing.id, things[5].id)
    }

    func testOneQuestionAtATimeFifteenSecondsApart() {
        var planner = LiveQuestionPlanner()
        let qs = (0..<3).map { i in
            LiveQuestion(id: "q\(i)", thing: thing(.object, "bed", at: Point2(Double(i), 0), confidence: 0), text: "What's this?", choices: ["A", "B"])
        }
        XCTAssertEqual(planner.next(qs, now: 0)?.id, "q0")
        XCTAssertNil(planner.next(qs, now: 14), "never within 15 s of the last")
        XCTAssertEqual(planner.next(qs, now: 15)?.id, "q1", "never the same thing twice")
    }

    func testQuestionsAreRateLimited() {
        var planner = LiveQuestionPlanner()
        let qs = (0..<14).map { i in
            LiveQuestion(id: "q\(i)", thing: thing(.object, "storage", at: Point2(Double(i), 0)), text: "What's this?", choices: ["A", "B"])
        }
        XCTAssertEqual(planner.next(qs, now: 0)?.id, "q0")
        XCTAssertNil(planner.next(qs, now: 10), "at least 15 s apart")
        planner.settled.insert(qs[1].thing.id)
        XCTAssertEqual(planner.next(qs, now: 21)?.id, "q2", "never about something already answered")
        var t = 21.0
        var count = 2
        while let _ = planner.next(qs, now: t + 21) {
            t += 21
            count += 1
        }
        XCTAssertEqual(count, LiveQuestionPlanner.most)
        XCTAssertEqual(LiveQuestionPlanner.most, 10)
        planner.settled.insert(qs[0].thing.id)
        XCTAssertEqual(planner.unanswered.count, LiveQuestionPlanner.most - 1)
        XCTAssertFalse(planner.unanswered.contains { $0.id == "q0" })
    }

    func testHoldToLabelMeansTheSameAsATap() {
        let cupboard = thing(.object, "storage", at: Point2(1, 1), w: 1.8)
        XCTAssertEqual(LiveLabels.meaning(ofMark: "Linen", at: Point2(1.2, 1.1), things: [cupboard]), .thing(cupboard))
        XCTAssertEqual(LiveLabels.meaning(ofMark: "Ensuite", at: Point2(5, 5), things: [cupboard]), .room("Ensuite"))
        XCTAssertEqual(LiveLabels.meaning(ofMark: "Walk-in robe", at: Point2(5, 5), things: [cupboard]), .room("Walk-in robe"))
        XCTAssertEqual(LiveLabels.meaning(ofMark: "Fireplace", at: Point2(5, 5), things: [cupboard]), .mark)
        XCTAssertEqual(LiveLabels.roomPick("WIR").kind, .wir)
        XCTAssertEqual(LiveLabels.roomPick("Sunroom").name, "Sunroom")
        XCTAssertEqual(LiveLabels.symbol(forLabel: "Mirror wardrobe"), "robe.builtin")
    }

    func testLabelsAreThrottledByHeat() {
        XCTAssertEqual(ThermalPolicy.settings(.nominal, inspection: false).labelEvery, 0.5)
        XCTAssertEqual(ThermalPolicy.settings(.fair, inspection: true).labelEvery, 0.5)
        XCTAssertEqual(ThermalPolicy.settings(.serious, inspection: false).labelEvery, 3)
        XCTAssertNil(ThermalPolicy.settings(.critical, inspection: false).labelEvery)
        XCTAssertTrue(ThermalPolicy.workload(ThermalPolicy.settings(.serious, inspection: false), cameraFormat: "x").contains("labels every 3 s"))
    }

    func testAnAnswerGivenOnTheReviewChangesTheBuiltPlan() {
        let id = UUID()
        let window = surfaceJSON(Point2(1, 0), Point2(2.5, 0), height: 1.2, bottom: 0.9, id: id)
        guard let scan = ScanParser.parse(scanFile(objects: [], windows: [window], corrections: [])) else { return XCTFail("no scan") }
        let built = PlanBuilder.build(scan, options: options())
        var floor = built.floors[0]
        XCTAssertTrue(floor.openings.contains { $0.kind == .window })
        let gone = ScanCorrection(target: .surface, id: id, original: "window", label: LiveLabels.notThere, x: 1.75, y: 1.5, z: 0)
        XCTAssertTrue(floor.applyCorrection(gone, transform: built.transform))
        XCTAssertFalse(floor.openings.contains { $0.kind == .window })
        let ensuite = ScanCorrection(target: .room, id: nil, original: "room", label: "Ensuite", x: 5, y: 0.3, z: 1)
        XCTAssertTrue(floor.applyCorrection(ensuite, transform: built.transform))
        XCTAssertEqual(floor.room(containing: built.transform.apply(Point2(5, 1)))?.kind, .ensuite)
    }

    func testWhenEachThingWasSeenIsReadFromTheScanFile() throws {
        let id = UUID()
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: scanFile(objects: [objectJSON("storage", Point2(1.5, 0.35), w: 1.2, h: 2.2, d: 0.6, id: id)],
                                                                             corrections: [])) as? [String: Any])
        var meta = root["beleef"] as? [String: Any] ?? [:]
        meta["seenAt"] = [id.uuidString: [12.5, 40.0]]
        root["beleef"] = meta
        let scan = try XCTUnwrap(ScanParser.parse(JSONSerialization.data(withJSONObject: root)))
        let seen = scan.seen(scan.objects.first?.identifier)
        XCTAssertEqual(seen?.first, 12.5)
        XCTAssertEqual(seen?.last, 40.0)
    }
}
