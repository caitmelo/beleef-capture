import XCTest
@testable import FloorPlanCore

/// Real home scans run through the whole pipeline (see FaithfulPlanTests for the helpers).
final class RealScanHomeTests: XCTestCase {
    /// Everything the CI log needs to read the plan: rooms, walls, notes and the quality flag.
    static func report(_ name: String, _ run: (raw: [Floor], project: Project, notes: [String])) {
        var text = "== \(name)\n"
        for n in run.notes { text += "note \(n)\n" }
        for f in run.project.floors {
            text += FaithfulPlanTests.describe(f, walls: true)
            text += "  crossing walls: \(f.scanScore.crossingWalls)\n"
        }
        text += "flag: \(PlanFlag.issue(run.project.floors)?.text ?? "none")\n"
        FaithfulPlanTests.emit(text)
    }

    func testAsimusPipelineOutput() throws {
        let run = try FaithfulPlanTests.pipeline("Asimus", commercial: false)
        Self.report("8 Asimus Cct", run)
    }

    /// Single storey: the pantry's shelves are never stairs, and the pantry is named.
    func testAsimusHasNoStairsAndAPantry() throws {
        let run = try FaithfulPlanTests.pipeline("Asimus", commercial: false)
        for f in run.project.floors {
            XCTAssertFalse(f.icons.contains { $0.symbol.hasPrefix("stairs") }, "no stairs on \(f.name)")
        }
        XCTAssertTrue(run.project.floors.contains { f in f.rooms.contains { $0.name.contains("Pantry") } }, "a pantry")
    }

    static func unnamed(_ f: Floor) -> [Room] {
        f.rooms.filter { !$0.isSection && !$0.isVoid && $0.kind == .other && $0.commercial == nil }
    }

    /// 8 Asimus Cct, an empty single-storey house: the old plan had crossing walls, stretches 24° apart and nine
    /// rooms called ROOM.
    func testAsimusIsSquareAndNamed() throws {
        let run = try FaithfulPlanTests.pipeline("Asimus", commercial: false)
        guard let f = run.project.floors.first else { return XCTFail("a floor") }
        XCTAssertEqual(f.scanScore.crossingWalls, 0, "no crossing walls")
        // Every stretch on the same axes: 95% of the scanned wall (1 m or longer) within 5° of the main directions.
        guard let main = PlanQuality.mainDirection(f) else { return XCTFail("main direction") }
        var total = 0.0, square = 0.0
        for w in f.walls where !w.isDivider && (w.scanConfidence ?? 0) >= 1 {
            let l = f.length(of: w)
            guard l >= 1, let turn = f.repairTurn(w, main: main) else { continue }
            total += l
            if abs(turn) <= 5 { square += l }
        }
        XCTAssertGreaterThan(square / max(total, 1), 0.95, "stretches aligned")
        XCTAssertLessThanOrEqual(Self.unnamed(f).count, 1, Self.unnamed(f).map(\.name).joined(separator: ", "))
        // Walls that close no room are never inside the house.
        for w in f.walls where f.rooms(besideWall: w.id).isEmpty {
            guard case let (a, b)? = f.ends(of: w) else { continue }
            let mid = (a + b) / 2
            for r in f.rooms where !r.isSection && !r.isVoid && !r.kind.isExternal {
                let poly = f.polygon(of: r)
                XCTAssertFalse(Geometry.contains(poly, mid) && Geometry.distance(from: mid, toPolygon: poly) > 0.3,
                               "a loose wall inside \(r.name)")
            }
        }
        // Rooms with a toilet or bath are named wet rooms.
        let wet = f.icons.filter { $0.symbol == "toilet.fill" || $0.symbol == "bathtub.fill" }
        XCTAssertFalse(wet.isEmpty)
        for icon in wet {
            guard let r = FaithfulPlanTests.place(f, icon.position) else { continue }
            XCTAssertTrue([.bathroom, .ensuite, .wc].contains(r.kind), "\(r.name) holds a \(icon.symbol)")
        }
        XCTAssertTrue(f.rooms.contains { $0.kind == .bedroom }, "bedrooms named")
    }

    /// 5 Uhrig Rd, an apartment: one open-plan kitchen, living and dining; one bedroom; a study with a desk; one
    /// bathroom; a laundry; and an enclosed balcony behind full-height glass doors off the living. The old plan had
    /// Living 1, Living 2, Dining 1, 2 and 3.
    func testUhrigIsOneOpenPlanWithItsRoomsNamed() throws {
        let run = try FaithfulPlanTests.pipeline("UhrigRd", commercial: false)
        guard let f = run.project.floors.first else { return XCTFail("a floor") }
        let shown = f.rooms.filter { !$0.isVoid }
        func count(_ k: RoomKind) -> Int { shown.filter { $0.kind == k }.count }
        let names = shown.map(\.name).joined(separator: ", ")
        XCTAssertLessThanOrEqual(count(.living), 1, names)
        XCTAssertLessThanOrEqual(count(.dining), 1, names)
        XCTAssertLessThanOrEqual(count(.kitchen), 1, names)
        XCTAssertGreaterThanOrEqual(count(.kitchen) + count(.living), 1, names)
        XCTAssertEqual(count(.bedroom), 1, names)
        XCTAssertEqual(count(.bathroom), 1, names)
        XCTAssertEqual(count(.study), 1, names)
        XCTAssertEqual(count(.laundry), 1, names)
        XCTAssertTrue(Self.unnamed(f).isEmpty, names)
        // The balcony is the glazed strip behind the glass doors: the living room's sofa and TV stay inside.
        guard let balcony = shown.first(where: { $0.kind == .balcony }) else { return XCTFail("a balcony: \(names)") }
        let poly = f.polygon(of: balcony)
        XCTAssertLessThan(f.area(of: balcony), 6, "the balcony stops at the glass")
        for icon in f.icons where icon.symbol == "tv.fill" {
            XCTAssertFalse(Geometry.contains(poly, icon.position), "the TV is not on the balcony")
        }
    }

    /// 166 Belmore Rd, a two-storey office (commercial): printed for the CI log like the homes.
    func testBelmorePipelineOutput() throws {
        let run = try FaithfulPlanTests.pipeline("Belmore", commercial: true)
        Self.report("166 Belmore Rd", run)
        for f in run.project.floors {
            let issues = PlanQuality.check(f).map { "\($0.isBlocker ? "BLOCKER" : "note") \($0.kind.rawValue): \($0.text)" }
            FaithfulPlanTests.emit(issues.map { "  issue \($0)" }.joined(separator: "\n"))
        }
    }

    /// 8 Short St, a two-storey house (`ShortSt.json`: the whole scan file as the phone saved it, with the LiDAR
    /// mesh grid and every raw stretch; only RoomPlan's per-room copies and core models left out): printed for the CI log with each level's scan score.
    func testShortStPipelineOutput() throws {
        let run = try FaithfulPlanTests.pipeline("ShortSt", commercial: false)
        Self.report("8 Short St", run)
        for f in run.project.floors {
            let s = f.scanScore
            FaithfulPlanTests.emit("  score \(f.name): \(s.points) angled \(s.angledWalls) crossing \(s.crossingWalls) fake \(s.fakeRooms) looseStairs \(s.looseStairs) guessed \(String(format: "%.2f", s.guessedShare)) openEnds \(s.openEnds) reasons \(s.reasons)")
            let issues = PlanQuality.check(f).map { "\($0.isBlocker ? "BLOCKER" : "note") \($0.kind.rawValue): \($0.text)" }
            FaithfulPlanTests.emit(issues.map { "  issue \($0)" }.joined(separator: "\n"))
        }
    }

    func testUhrigPipelineOutput() throws {
        let run = try FaithfulPlanTests.pipeline("UhrigRd", commercial: false)
        Self.report("5 Uhrig Rd", run)
    }
}
