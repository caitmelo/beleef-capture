import XCTest
@testable import FloorPlanCore

/// The plan must match what the scanner saw. 166 Belmore Rd (a two-storey office, 10 Dec phone test): the raw
/// RoomPlan scan showed a meeting room and a powder room with a wall between them, a corridor and stairs on both
/// levels; the clean-up passes merged the two rooms, dropped the corridor, turned the stairs into cupboards and
/// named the whole first floor KITCHENETTE. These tests run the real scan through the app's pipeline.
final class FaithfulPlanTests: XCTestCase {
    static func fixture(_ name: String) throws -> Data {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name).json")
        return try Data(contentsOf: url)
    }

    static func describe(_ f: Floor, walls: Bool = false) -> String {
        var out = "\(f.name) (level \(f.level)): \(f.rooms.count) rooms, real \(PlanGate.realRoomCount(f)), \(f.walls.count) walls, \(f.openings.count) openings\n"
        for r in f.rooms {
            let poly = f.polygon(of: r)
            let p = poly.isEmpty ? Point2(0, 0) : (Floor.insidePoint(poly) ?? Geometry.centroid(poly))
            let size = f.size(of: r).map { String(format: "%.1fx%.1f", $0.length, $0.width) } ?? "?"
            out += String(format: "  room %@ [%@/%@%@] %.1f m² %@ at (%.1f, %.1f)%@%@\n", r.name.isEmpty ? "-" : r.name, r.kind.rawValue,
                          r.commercial?.rawValue ?? "", r.isSection ? " section" : "", f.area(of: r), size, p.x, p.y,
                          r.isApproximate ? " approx" : "", r.isVoid ? " void" : "")
        }
        if walls {
            for w in f.walls {
                guard case let (a, b)? = f.ends(of: w) else { continue }
                out += String(format: "  wall (%.2f, %.2f)-(%.2f, %.2f) c%d%@%@%@\n", a.x, a.y, b.x, b.y, w.scanConfidence ?? -1,
                              w.isAssumed ? " assumed" : "", w.isDivider ? " divider" : "", w.isGlass ? " glass" : "")
            }
            for o in f.openings {
                guard let at = FaithfulGuard.position(of: o, in: f) else { continue }
                out += String(format: "  opening %@ %.2f at (%.2f, %.2f)\n", o.kind.rawValue, o.width, at.x, at.y)
            }
        }
        out += "  icons: " + f.icons.map { String(format: "%@(%.1f,%.1f %.1fx%.1f)", $0.symbol, $0.position.x, $0.position.y, $0.width, $0.depth) }
            .joined(separator: " ") + "\n"
        for l in f.labels { out += "  label \(l.text)\n" }
        return out
    }

    /// The whole automatic pipeline, as a new office scan gets it.
    static func pipeline(_ name: String, commercial: Bool) throws -> (raw: [Floor], project: Project, notes: [String]) {
        guard let scan = ScanParser.parse(try fixture(name)) else { throw NSError(domain: "fixture", code: 1) }
        let built = PlanBuilder.build(scan)
        let raw = PlanPipeline.closed(built)
        let out = PlanPipeline.finish(built, commercial: commercial)
        var project = Project(floors: out.floors)
        if commercial { project.setProperty(.commercial) }
        var notes = (built.diagnostic.notes ?? []) + out.notes
        PlanPipeline.finishProject(&project, anchors: out.anchors, log: &notes)
        return (raw, project, notes)
    }

    func testPrintBelmore() throws {
        let run = try Self.pipeline("Belmore", commercial: true)
        print("BELMORE RAW\n" + run.raw.map { Self.describe($0, walls: true) }.joined())
        print("BELMORE FINAL\n" + run.project.floors.map { Self.describe($0, walls: true) }.joined())
        print("BELMORE NOTES\n" + run.notes.joined(separator: "\n"))
    }

    func testPrintShortSt() throws {
        let run = try Self.pipeline("ShortStFirstFloor", commercial: false)
        print("SHORTST RAW\n" + run.raw.map { Self.describe($0, walls: true) }.joined())
        print("SHORTST FINAL\n" + run.project.floors.map { Self.describe($0) }.joined())
        print("SHORTST NOTES\n" + run.notes.joined(separator: "\n"))
    }

    // MARK: The guard on made-up plans

    private func walls(_ f: inout Floor, _ pts: [Point2], closed: Bool = true) {
        let n = closed ? pts.count : pts.count - 1
        for i in 0..<n { _ = f.addWall(from: pts[i], to: pts[(i + 1) % pts.count], snap: 0.05) }
    }

    private func rect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [Point2] {
        [Point2(x0, y0), Point2(x1, y0), Point2(x1, y1), Point2(x0, y1)]
    }

    func testAStepThatTakesAwayAScannedWallIsPutBack() {
        var f = Floor(name: "Ground Floor")
        walls(&f, rect(0, 0, 8, 4))
        _ = f.addWall(from: Point2(5, 0), to: Point2(5, 4), snap: 0.05)
        f.adoptNewRooms()
        XCTAssertEqual(f.rooms.count, 2)
        let anchor = FaithfulAnchor(f)
        var log: [String] = []
        let before = f
        f.faithfulStep("a merge", anchor: anchor, log: &log) { g in
            if let w = g.walls.first(where: { w in
                guard case let (a, b)? = g.ends(of: w) else { return false }
                return abs(a.x - 5) < 0.01 && abs(b.x - 5) < 0.01
            }) { g.deleteWall(w.id) }
            g.adoptNewRooms()
            return ["Merged"]
        }
        XCTAssertEqual(f, before, "the step is put back")
        XCTAssertEqual(log.count, 1)
        XCTAssertTrue(log[0].contains("Kept as scanned"), log[0])
    }

    func testSquaringANearlySquareWallIsKept() {
        var f = Floor(name: "Ground Floor")
        walls(&f, [Point2(0, 0), Point2(6, 0), Point2(6 + 4 * tan(6 * Double.pi / 180), 4), Point2(0, 4)])
        f.adoptNewRooms()
        let anchor = FaithfulAnchor(f)
        var log: [String] = []
        let lines = f.faithfulStep("squaring", anchor: anchor, log: &log) { g in
            let n = g.squareToMainDirections(within: 15)
            return n > 0 ? ["Squared"] : []
        }
        XCTAssertEqual(lines, ["Squared"])
        XCTAssertTrue(log.isEmpty)
    }

    func testStairsAndDoorsCannotBeTakenAway() {
        var f = Floor(name: "Ground Floor")
        walls(&f, rect(0, 0, 6, 4))
        f.adoptNewRooms()
        _ = f.addOpening(.door, near: Point2(3, 0))
        f.icons.append(PlacedIcon(symbol: "stairs", position: Point2(1, 2), width: 0.6, depth: 1.2))
        let anchor = FaithfulAnchor(f)
        var log: [String] = []
        f.faithfulStep("cupboards", anchor: anchor, log: &log) { g in
            g.icons[0].symbol = "cabinet.fill"
            g.openings.removeAll()
            return ["Changed"]
        }
        XCTAssertEqual(f.icons.first?.symbol, "stairs")
        XCTAssertEqual(f.openings.count, 1)
        XCTAssertTrue(log.first?.contains("stairs") == true)
    }

    func testACorridorBetweenTwoWallsIsNotADoubledWall() {
        var f = Floor(name: "Ground Floor")
        // Two offices with a 1.2 m corridor between them.
        walls(&f, rect(0, 0, 10, 4))
        walls(&f, rect(0, 5.2, 10, 9.2))
        f.adoptNewRooms()
        let count = f.walls.count
        XCTAssertEqual(f.mergeDoubleWalls(), 0)
        XCTAssertEqual(f.walls.count, count)
        XCTAssertTrue(PlanQuality.duplicateWalls(f).isEmpty)
    }

    func testTheStairRuleKeepsSmallStairs() {
        var f = Floor(name: "Ground Floor")
        walls(&f, rect(0, 0, 6, 4))
        f.adoptNewRooms()
        f.icons.append(PlacedIcon(symbol: "stairs", position: Point2(1, 2), width: 0.6, depth: 1.2))
        f.applyBenchmarkRules()
        XCTAssertEqual(f.icons.filter { $0.symbol.hasPrefix("stairs") }.count, 1)
    }
}
