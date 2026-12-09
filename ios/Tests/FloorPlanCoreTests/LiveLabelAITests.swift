import XCTest
@testable import FloorPlanCore

/// The AI naming layer over the live labels: its fixed list of names, the merge rules (sure enough, fits
/// the thing, never over the user's answer), the names drawn on the plan, and the rate limit.
final class LiveLabelAITests: XCTestCase {
    private func thing(_ kind: LiveThing.Kind, _ category: String, at p: Point2 = Point2(1, 1)) -> LiveThing {
        LiveThing(id: UUID(), kind: kind, category: category, x: p.x, y: 1, z: p.y, width: 1, height: 2, depth: 0.6, confidence: 2)
    }

    private func item(_ t: LiveThing, _ current: String, box: [Double] = [0.1, 0.1, 0.3, 0.4]) -> LiveLabelAIItem {
        LiveLabelAIItem(thing: t, current: current, box: box)
    }

    private func reply(_ names: [(Int, String, Double)], extras: [(String, [Double], Double)] = []) -> LiveLabelAIReply {
        LiveLabelAIReply(names: names.map { LiveLabelAIReply.Name(n: $0.0, name: $0.1, confidence: $0.2) },
                         extras: extras.map { LiveLabelAIReply.Extra(name: $0.0, box: $0.1, confidence: $0.2) })
    }

    // MARK: Names

    func testOnlyNamesOnTheListAreUsed() {
        XCTAssertEqual(LiveLabelAI.canonical("PANTRY"), "Pantry")
        XCTAssertEqual(LiveLabelAI.canonical("walk-in robe"), "Walk-in robe")
        XCTAssertEqual(LiveLabelAI.canonical("sofa"), "Lounge")
        XCTAssertEqual(LiveLabelAI.canonical("Range hood"), "Rangehood")
        XCTAssertEqual(LiveLabelAI.canonical("refrigerator"), "Fridge")
        XCTAssertEqual(LiveLabelAI.canonical("sliding door"), "Sliding glass door")
        XCTAssertNil(LiveLabelAI.canonical("Banana"))
        XCTAssertNil(LiveLabelAI.canonical(""))
        XCTAssertEqual(LiveLabelAI.vocabulary.count, 31)
    }

    func testNamesMapToPlanSymbols() {
        let expected: [String: String] = [
            "Pantry": "pantry.builtin", "Cupboards": "cabinet.fill", "Linen": "linen.builtin", "Robe": "robe.builtin",
            "Walk-in robe": "robe.builtin", "Mirror wardrobe": "robe.builtin", "Oven": "oven.fill", "Cooktop": "stove.fill",
            "Dishwasher": "dishwasher.fill", "Fridge": "refrigerator.fill", "Dining table": "table.furniture.fill",
            "Coffee table": "table.furniture.fill", "Desk": "table.furniture.fill", "Lounge": "sofa.fill", "Armchair": "chair.fill",
            "Bed": "bed.double.fill", "TV": "tv.fill", "Fireplace": "fireplace.fill", "Shower": "shower.fill", "Bath": "bathtub.fill",
            "Toilet": "toilet.fill", "Vanity": "sink.fill", "Washer": "washer.fill", "Dryer": "dryer.fill",
        ]
        for (name, symbol) in expected {
            XCTAssertEqual(LiveLabelAI.symbol(for: name), symbol, name)
        }
        XCTAssertNil(LiveLabelAI.symbol(for: "Rangehood"), "no symbol: drawn as a labelled mark")
        XCTAssertEqual(FixtureSymbols.builtInLabel("pantry.builtin"), "PANTRY")
        XCTAssertEqual(LiveLabels.category(forLabel: "Lounge"), "sofa")
        XCTAssertEqual(LiveLabels.category(forLabel: "Coffee table"), "table")
        XCTAssertEqual(LiveLabels.category(forLabel: "Cupboards"), "storage")
    }

    // MARK: Merge rules

    func testOnlyASureNameReplacesAChip() {
        let cupboard = thing(.object, "storage")
        let items = [item(cupboard, "Cupboard")]
        XCTAssertTrue(LiveLabelAI.merge(reply([(1, "Pantry", 0.69)]), items: items, corrections: [], axes: 0).renames.isEmpty)
        let sure = LiveLabelAI.merge(reply([(1, "Pantry", 0.7)]), items: items, corrections: [], axes: 0)
        XCTAssertEqual(sure.renames.map(\.name), ["Pantry"])
        XCTAssertEqual(sure.renames.first?.thing.id, cupboard.id)
    }

    func testTheUserAlwaysWins() {
        let cupboard = thing(.object, "storage")
        let user = ScanCorrection.of(cupboard, label: "Linen", axes: 0, level: 0, source: "tap")
        // The model is not even asked to change a thing the user named.
        let merged = LiveLabelAI.merge(reply([(1, "Pantry", 0.95)]), items: [item(cupboard, "Linen")], corrections: [user], axes: 0)
        XCTAssertTrue(merged.renames.isEmpty)
        // An AI name arriving after the user's answer is refused.
        var list = [user]
        let ai = ScanCorrection.of(cupboard, label: "Pantry", axes: 0, level: 0, source: LiveLabelAI.source)
        XCTAssertFalse(ScanCorrections.recordAI(ai, into: &list))
        XCTAssertEqual(ScanCorrections.label(for: cupboard, in: list, axes: 0), "Linen")
        // A user's answer after an AI name replaces it.
        var later: [ScanCorrection] = []
        XCTAssertTrue(ScanCorrections.recordAI(ai, into: &later))
        XCTAssertEqual(ScanCorrections.label(for: cupboard, in: later, axes: 0), "Pantry")
        ScanCorrections.record(user, into: &later)
        XCTAssertEqual(later.count, 1)
        XCTAssertEqual(ScanCorrections.label(for: cupboard, in: later, axes: 0), "Linen")
        // Even matched by place only (a new identifier after a room cut), the user's answer is the one shown.
        let moved = LiveThing(id: UUID(), kind: .object, category: "storage", x: 1.1, y: 1, z: 1, width: 1, height: 2, depth: 0.6)
        let byPlace = [user, ScanCorrection.of(moved, label: "Pantry", axes: 0, level: 0, source: LiveLabelAI.source)]
        XCTAssertEqual(ScanCorrections.label(for: moved, in: byPlace, axes: 0), "Linen")
    }

    func testANameMustFitTheThing() {
        let sofa = thing(.object, "sofa"), door = thing(.door, "door"), window = thing(.window, "window")
        let items = [item(sofa, "Sofa"), item(door, "Door"), item(window, "Window")]
        let merged = LiveLabelAI.merge(reply([(1, "Window", 0.9), (2, "Sliding glass door", 0.9), (3, "Oven", 0.9)]),
                                       items: items, corrections: [], axes: 0)
        XCTAssertEqual(merged.renames.map(\.name), ["Sliding glass door"])
        XCTAssertEqual(merged.dropped.count, 2)
        let lounge = LiveLabelAI.merge(reply([(1, "Lounge", 0.9)]), items: items, corrections: [], axes: 0)
        XCTAssertEqual(lounge.renames.map(\.name), ["Lounge"])
    }

    func testNothingNewIsNotRecorded() {
        let oven = thing(.object, "oven"), door = thing(.door, "door"), robe = thing(.object, "storage")
        let merged = LiveLabelAI.merge(reply([(1, "Oven", 0.9), (2, "Door", 0.9), (3, "Robe", 0.9), (7, "Pantry", 0.9)]),
                                       items: [item(oven, "Oven"), item(door, "Double door"), item(robe, "Robe")], corrections: [], axes: 0)
        XCTAssertTrue(merged.renames.isEmpty)
    }

    func testAtMostTwoThingsAreAddedAndNeverOnABoxedOne() {
        let cupboard = thing(.object, "storage")
        let r = reply([], extras: [("Rangehood", [0.5, 0.05, 0.2, 0.1], 0.9), ("TV", [0.15, 0.2, 0.1, 0.1], 0.9),
                                   ("Desk", [0.6, 0.6, 0.2, 0.2], 0.5), ("Door", [0.7, 0.3, 0.2, 0.6], 0.9),
                                   ("Oven", [0.0, 0.7, 0.2, 0.2], 0.8), ("Bed", [0.7, 0.7, 0.2, 0.2], 0.9)])
        let merged = LiveLabelAI.merge(r, items: [item(cupboard, "Cupboard")], corrections: [], axes: 0)
        XCTAssertEqual(merged.adds.map(\.name), ["Rangehood", "Oven"])
    }

    func testTheReplyIsReadFromTheModelsText() {
        let text = """
        Here you go:
        {"items":[{"n":1,"name":"Pantry","confidence":0.82},{"n":2,"name":"Coffee table","confidence":"0.9"}],
         "extra":[{"name":"Rangehood","box":[0.4,0.1,0.2,0.1],"confidence":0.75}]}
        """
        let r = LiveLabelAI.parse(text)
        XCTAssertEqual(r?.names.count, 2)
        XCTAssertEqual(r?.names.last?.confidence ?? 0, 0.9, accuracy: 1e-9)
        XCTAssertEqual(r?.extras.first?.box, [0.4, 0.1, 0.2, 0.1])
        XCTAssertNil(LiveLabelAI.parse("I can't see anything."))
        let prompt = LiveLabelAI.prompt([item(thing(.object, "storage"), "Cupboard")])
        XCTAssertTrue(prompt.contains("1. Cupboard [0.10, 0.10, 0.30, 0.40]"))
        XCTAssertTrue(prompt.contains("Sliding glass door"))
    }

    // MARK: Into the plan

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

    /// A 4 × 3.5 m room.
    private func build(objects: [[String: Any]], doors: [[String: Any]] = [], windows: [[String: Any]] = [],
                       corrections: [ScanCorrection]) -> Floor? {
        let corners = [Point2(0, 0), Point2(4, 0), Point2(4, 3.5), Point2(0, 3.5)]
        let walls = corners.indices.map { surfaceJSON(corners[$0], corners[($0 + 1) % 4]) }
        let root: [String: Any] = [
            "structure": ["walls": walls, "doors": doors, "windows": windows, "openings": [], "objects": objects],
            "beleef": ["axes": 0, "corrections": corrections.map(\.json)],
        ]
        guard let scan = ScanParser.parse(try! JSONSerialization.data(withJSONObject: root)) else { return nil }
        var options = PlanBuilder.Options()
        options.squareToPage = false
        options.includeFurniture = true
        return PlanBuilder.build(scan, options: options).floors.first
    }

    func testAStorageObjectTheAINamedPantryIsDrawnAsAPantry() {
        let id = UUID()
        let pantry = ScanCorrection(target: .object, id: id, original: "storage", label: "Pantry", x: 1.5, y: 1.1, z: 0.35,
                                    source: LiveLabelAI.source)
        let floor = build(objects: [objectJSON("storage", Point2(1.5, 0.35), w: 0.9, h: 2.2, d: 0.6, id: id)], corrections: [pantry])
        XCTAssertTrue(floor?.icons.contains { $0.symbol == "pantry.builtin" } == true)
        // The user's answer about the same cupboard wins, whichever order they are in the file.
        let linen = ScanCorrection(target: .object, id: id, original: "storage", label: "Linen", x: 1.5, y: 1.1, z: 0.35)
        for list in [[pantry, linen], [linen, pantry]] {
            let f = build(objects: [objectJSON("storage", Point2(1.5, 0.35), w: 0.9, h: 2.2, d: 0.6, id: id)], corrections: list)
            XCTAssertTrue(f?.icons.contains { $0.symbol == "linen.builtin" } == true)
            XCTAssertFalse(f?.icons.contains { $0.symbol == "pantry.builtin" } == true)
        }
    }

    func testASofaTheAINamedLoungeAndATableNamedCoffeeTable() {
        let sofa = UUID(), table = UUID()
        let list = [ScanCorrection(target: .object, id: sofa, original: "sofa", label: "Lounge", x: 2, y: 0.4, z: 2.8, source: "ai"),
                    ScanCorrection(target: .object, id: table, original: "table", label: "Coffee table", x: 2, y: 0.2, z: 1.8, source: "ai")]
        var scan = ScanData()
        scan.objects = [ScanObject(category: "sofa", center: Point2(2, 2.8), rotation: 0, width: 2, depth: 0.9, story: 0, identifier: sofa),
                        ScanObject(category: "table", center: Point2(2, 1.8), rotation: 0, width: 1, depth: 0.6, story: 0, identifier: table)]
        ScanCorrections.apply(list, to: &scan, axes: 0)
        XCTAssertEqual(scan.objects.map { $0.userLabel ?? "" }, ["Lounge", "Coffee table"])
        XCTAssertEqual(scan.objects.map(\.category), ["sofa", "table"])
        let floor = build(objects: [objectJSON("table", Point2(2, 1.8), w: 1, h: 0.4, d: 0.6, id: table)], corrections: [list[1]])
        XCTAssertTrue(floor?.icons.contains { $0.symbol == "table.furniture.fill" } == true)
    }

    func testAThingTheAIAddedIsDrawnWhereItWasSeen() {
        let added = LiveLabelAI.correction(added: "Oven", id: UUID(), at: 3.5, y: 0.5, z: 0.4, axes: 0, level: 0)
        let floor = build(objects: [], corrections: [added])
        XCTAssertTrue(floor?.icons.contains { $0.symbol == "oven.fill" } == true)
        // Not in another part's axes.
        var other = added
        other.axes = 1
        XCTAssertFalse(build(objects: [], corrections: [other])?.icons.contains { $0.symbol == "oven.fill" } == true)
    }

    func testASlidingGlassDoorIsDrawnAsASlidingDoor() {
        let id = UUID()
        let window = surfaceJSON(Point2(1, 3.5), Point2(3, 3.5), height: 2.1, bottom: 0, id: id)
        let c = ScanCorrection(target: .surface, id: id, original: "window", label: "Sliding glass door", x: 2, y: 1.05, z: 3.5, source: "ai")
        let floor = build(objects: [], windows: [window], corrections: [c])
        XCTAssertTrue(floor?.openings.contains { $0.kind == .slidingDoor } == true)
        XCTAssertFalse(floor?.openings.contains { $0.kind == .window } == true)
    }

    // MARK: Rate limit and heat

    func testOneRequestEveryFourSecondsOnlyWhileCoolStillAndOnline() {
        var gate = LiveLabelAIGate()
        let a = UUID(), b = UUID()
        func wait(_ now: Double, heat: HeatLevel = .nominal, online: Bool = true, still: Double = 2, busy: Bool = false,
                  items: [UUID]? = nil) -> LiveLabelAIGate.Wait? {
            gate.wait(now: now, heat: heat, online: online, hasKey: true, stillFor: still, busy: busy, items: items ?? [a, b])
        }
        XCTAssertNil(wait(0))
        XCTAssertNil(wait(0, heat: .fair))
        XCTAssertEqual(wait(0, heat: .serious), .hot)
        XCTAssertEqual(wait(0, heat: .critical), .hot)
        XCTAssertEqual(wait(0, online: false), .offline)
        XCTAssertEqual(wait(0, still: 0.6), .moving)
        XCTAssertEqual(wait(0, busy: true), .busy)
        XCTAssertEqual(wait(0, items: []), .nothingNew)
        gate.sending(now: 10, items: [a, b])
        XCTAssertEqual(wait(13.9), .tooSoon)
        XCTAssertNil(wait(14))
        gate.sending(now: 14, items: [a])
        // Each thing is asked about twice at most.
        XCTAssertEqual(gate.fresh([a, b]), [b])
        gate.sending(now: 18, items: [b])
        XCTAssertEqual(wait(30), .nothingNew)
        XCTAssertNil(wait(30, items: [a, UUID()]))
        // A failure waits 20 s.
        gate.failed(now: 40)
        XCTAssertEqual(wait(50, items: [UUID()]), .failed)
        XCTAssertNil(wait(60, items: [UUID()]))
        XCTAssertEqual(gate.sent, 3)
    }

    func testAScanSendsAtMostItsShare() {
        var gate = LiveLabelAIGate()
        for i in 0..<LiveLabelAIGate.mostPerScan { gate.sending(now: Double(i) * 5, items: [UUID()]) }
        XCTAssertEqual(gate.wait(now: 1e6, heat: .nominal, online: true, hasKey: true, stillFor: 5, busy: false, items: [UUID()]), .used)
    }

    func testStillnessNeedsASecondOfHoldingFairlyStill() {
        var watch = StillnessWatch()
        watch.feed(time: 0, position: [0, 1.4, 0], forward: [0, 0, -1])
        watch.feed(time: 0.5, position: [0.03, 1.41, 0], forward: [0.05, 0, -1])
        XCTAssertEqual(watch.stillFor(1.0), 1.0, accuracy: 1e-9)
        // A step or a turn starts again.
        watch.feed(time: 1.2, position: [0.3, 1.4, 0], forward: [0, 0, -1])
        XCTAssertEqual(watch.stillFor(1.5), 0.3, accuracy: 1e-9)
        watch.feed(time: 1.6, position: [0.3, 1.4, 0], forward: [1, 0, -1])
        XCTAssertEqual(watch.stillFor(1.6), 0, accuracy: 1e-9)
    }

    func testTheHeatLogSaysWhenTheLabelAIRuns() {
        XCTAssertEqual(ThermalPolicy.settings(.nominal, inspection: false).labelAIEvery, 4)
        XCTAssertEqual(ThermalPolicy.settings(.fair, inspection: true).labelAIEvery, 4)
        XCTAssertNil(ThermalPolicy.settings(.serious, inspection: false).labelAIEvery)
        XCTAssertNil(ThermalPolicy.settings(.critical, inspection: false).labelAIEvery)
        XCTAssertTrue(ThermalPolicy.workload(ThermalPolicy.settings(.nominal, inspection: false), cameraFormat: "x").contains("label AI at most every 4 s"))
        XCTAssertTrue(ThermalPolicy.workload(ThermalPolicy.settings(.serious, inspection: false), cameraFormat: "x").contains("label AI off"))
    }

    func testTheLogLineKeepsWhatWasUsed() {
        let line = LiveLabelAILog(t: 42, heat: "fair", ms: 1300, items: 3, kb: 28, accepted: ["Cupboard as Pantry"])
        XCTAssertEqual(line.json["accepted"] as? [String], ["Cupboard as Pantry"])
        XCTAssertEqual(line.json["heat"] as? String, "fair")
        XCTAssertNil(line.json["note"])
    }

    func testLabelsReachFiveMetres() {
        let far = thing(.object, "television", at: Point2(0, -4.6))
        XCTAssertEqual(LiveLabels.pick([far], eye: .zero, forward: Point2(0, -1)).count, 1)
    }
}
