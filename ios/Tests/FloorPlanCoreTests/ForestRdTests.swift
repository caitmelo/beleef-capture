import XCTest
@testable import FloorPlanCore

/// 1178 Forest Rd, Lugarno (`ForestRd.json`, 11 Dec): the owner scanned the ground floor only (not the butler's
/// pantry). The app went to the background 38 s in and carried on; from about 500 s in (the kitchen and the family
/// room) the phone's own idea of where it was had turned about 84° and slid several metres, so RoomPlan drew the
/// kitchen beyond the glass doors, where the alfresco is, and the kitchen corner of the open plan came out "Living".
/// The fixture keeps the scan as the phone saved it, without the video, RoomPlan's per-room copies and core models.
///
/// The professional plan: about 10.4 m wide and 20.3 m from the front wall to the back; garage 5.5 × 5.5; lounge
/// 5.5 × 4.7 at the front, the entry hall with the stair behind it; the kitchen in the back corner of the open plan
/// beside the dining and family room; a WC (toilet and basin) by the steps.
final class ForestRdTests: XCTestCase {
    func testForestRdPipelineOutput() throws {
        let run = try FaithfulPlanTests.pipeline("ForestRd", commercial: false)
        RealScanHomeTests.report("1178 Forest Rd", run)
    }

    static func floor() throws -> Floor {
        let run = try FaithfulPlanTests.pipeline("ForestRd", commercial: false)
        XCTAssertTrue(run.notes.contains { $0.contains("lost its heading") }, "the stretches after the turn are moved back")
        guard let f = run.project.floors.first else { throw NSError(domain: "floor", code: 1) }
        return f
    }

    /// The rooms drawn inside the house, the garage included.
    static func shown(_ f: Floor) -> [Room] { f.rooms.filter { !$0.isSection && !$0.isVoid && (!$0.kind.isExternal || $0.kind == .garage) } }

    static func box(_ polys: [[Point2]]) -> (lo: Point2, hi: Point2)? {
        let pts = polys.flatMap { $0 }
        guard let first = pts.first else { return nil }
        var lo = first, hi = first
        for p in pts {
            lo = Point2(min(lo.x, p.x), min(lo.y, p.y))
            hi = Point2(max(hi.x, p.x), max(hi.y, p.y))
        }
        return (lo, hi)
    }

    /// Nothing outside the outer walls: no kitchen beyond the glass doors, no room bulging out of the side.
    func testTheHouseIsItsOwnSize() throws {
        let f = try Self.floor()
        let rooms = Self.shown(f)
        guard let b = Self.box(rooms.map { f.polygon(of: $0) }) else { return XCTFail("rooms") }
        let names = rooms.map(\.name).joined(separator: ", ")
        XCTAssertEqual(b.hi.x - b.lo.x, 10.4, accuracy: 0.3, "width: \(names)")
        XCTAssertEqual(b.hi.y - b.lo.y, 20.3, accuracy: 0.3, "front to back: \(names)")
        guard let garage = f.rooms.first(where: { $0.kind == .garage }), let g = f.size(of: garage) else { return XCTFail("a garage: \(names)") }
        XCTAssertEqual(g.length, 5.5, accuracy: 0.3)
        XCTAssertEqual(g.width, 5.5, accuracy: 0.3)
    }

    /// The kitchen is the back corner of the open plan, beside the dining, and holds the cooktop and ovens the owner
    /// named; no room called Living holds kitchen fittings.
    func testTheKitchenIsInTheOpenPlanBesideTheDining() throws {
        let f = try Self.floor()
        let rooms = Self.shown(f)
        let names = rooms.map { "\($0.name) [\($0.kind.rawValue)]" }.joined(separator: ", ")
        let kitchens = rooms.filter { $0.kind == .kitchen }
        XCTAssertEqual(kitchens.count, 1, names)
        guard let kitchen = kitchens.first else { return }
        let k = f.polygon(of: kitchen)
        let cooking = f.icons.filter { ["stove.fill", "oven.fill"].contains($0.symbol) }
        XCTAssertGreaterThanOrEqual(cooking.count, 2, "the cooktop and the oven")
        for icon in cooking { XCTAssertTrue(Geometry.contains(k, icon.position), "\(icon.symbol) in the kitchen: \(names)") }
        guard let all = Self.box(rooms.map { f.polygon(of: $0) }), let kb = Self.box([k]) else { return XCTFail("rooms") }
        // In the back half and on the left, inside the house.
        XCTAssertLessThan(Geometry.centroid(k).y, (all.lo.y + all.hi.y) / 2, "at the back")
        XCTAssertGreaterThan(kb.lo.x, all.lo.x + 0.5, "set in from the cinema's outside wall")
        let dining = rooms.filter { $0.kind == .dining }
        XCTAssertFalse(dining.isEmpty, names)
        for d in dining { XCTAssertLessThan(Geometry.centroid(k).x, Geometry.centroid(f.polygon(of: d)).x, "the kitchen is left of the dining") }
        XCTAssertTrue(dining.contains { d in
            f.polygon(of: d).contains { Geometry.distance(from: $0, toPolygon: k) < 0.3 }
        }, "the kitchen is beside the dining: \(names)")
        let fittings: Set<String> = ["stove.fill", "oven.fill", "refrigerator.fill", "dishwasher.fill", "sink.kitchen"]
        for r in rooms where r.kind == .living || r.kind == .family || r.name.hasPrefix("Living") {
            let p = f.polygon(of: r)
            XCTAssertFalse(f.icons.contains { fittings.contains($0.symbol) && Geometry.contains(p, $0.position) }, "\(r.name) holds kitchen fittings")
        }
    }

    /// The toilet and basin by the steps are a WC, not a bathroom.
    func testTheToiletRoomIsAWC() throws {
        let f = try Self.floor()
        let toilets = f.icons.filter { $0.symbol == "toilet.fill" }
        XCTAssertEqual(toilets.count, 1)
        for t in toilets {
            guard let r = FaithfulPlanTests.place(f, t.position) else { XCTFail("the toilet is in a room"); continue }
            XCTAssertEqual(r.kind, .wc, r.name)
            XCTAssertEqual(r.name, "WC")
        }
    }

    /// The lounge is measured from the front wall to where the entry hall with the stair begins: 5.5 × 4.7.
    func testTheLoungeIsSizedWithoutTheEntryHall() throws {
        let f = try Self.floor()
        let rooms = Self.shown(f)
        let names = rooms.map { "\($0.name) [\($0.kind.rawValue)] \(f.size(of: $0).map { String(format: "%.2fx%.2f", $0.length, $0.width) } ?? "")" }
            .joined(separator: ", ")
        // The front room: the living space reaching furthest to the front wall.
        guard let lounge = rooms.filter({ $0.kind == .living })
            .max(by: { (Self.box([f.polygon(of: $0)])?.hi.y ?? 0) < (Self.box([f.polygon(of: $1)])?.hi.y ?? 0) }),
            let size = f.size(of: lounge) else { return XCTFail("a lounge: \(names)") }
        // Cut where the walls on either side stop (level with the garage's back wall). The scan puts that line 5.8 m
        // behind the front wall and the foot of the stair 5.1 m; the professional's 5.5 m lies between the two.
        XCTAssertEqual(size.length, 5.5, accuracy: 0.35, names)
        XCTAssertEqual(size.width, 4.7, accuracy: 0.3, names)
        // The hall behind it holds the stair.
        let hall = rooms.filter { $0.kind == .hallway || $0.kind == .entry }
        XCTAssertTrue(hall.contains { h in
            f.icons.contains { $0.symbol.hasPrefix("stairs") && Geometry.contains(f.polygon(of: h), $0.position) }
        }, "a hall with the stair: \(names)")
    }

    // MARK: The rules on their own

    /// A stretch scanned after the phone turned its idea of north goes back onto the walls scanned before it, together
    /// with the stretches after it; one that sits where it was scanned is left alone.
    func testAStretchTurnedByTheTrackerIsPutBack() {
        func wall(_ a: Point2, _ b: Point2) -> ScanSurface {
            ScanSurface(kind: .wall, center: (a + b) / 2, axis: (b - a).normalized, width: a.distance(to: b), height: 2.6, centerY: 1.3, story: 0)
        }
        func stretch(_ walls: [ScanSurface]) -> RawStretches.Stretch {
            var d = ScanData()
            d.surfaces = walls
            return RawStretches.Stretch(data: d, level: 0, part: 0, ids: [], wallLength: walls.reduce(0) { $0 + $1.width })
        }
        // An L-shaped room, then a stretch that saw it again with a room beside it, as scanned and turned a quarter
        // and moved off so that it cuts through the first.
        let first = stretch([wall(Point2(0, 0), Point2(6, 0)), wall(Point2(6, 0), Point2(6, 4)), wall(Point2(6, 4), Point2(3, 4)),
                             wall(Point2(3, 4), Point2(3, 6)), wall(Point2(3, 6), Point2(0, 6)), wall(Point2(0, 6), Point2(0, 0))])
        let second = [wall(Point2(0, 0), Point2(10, 0)), wall(Point2(10, 0), Point2(10, 4)), wall(Point2(10, 4), Point2(3, 4)),
                      wall(Point2(3, 4), Point2(3, 6)), wall(Point2(3, 6), Point2(0, 6)), wall(Point2(0, 6), Point2(0, 0))]
        let turned = second.map { w -> ScanSurface in
            var t = w
            t.center = Point2(-w.center.y + 5, w.center.x + 1)
            t.axis = Point2(-w.axis.y, w.axis.x)
            return t
        }
        var list = [first, stretch(second)]
        XCTAssertTrue(RawStretches.refitDrifted(&list).isEmpty, "in place: left alone")
        list = [first, stretch(turned)]
        let notes = RawStretches.refitDrifted(&list)
        XCTAssertEqual(notes.count, 1, "\(notes)")
        XCTAssertNotNil(list[1].reframed)
        let back = list[1].data.surfaces
        for w in second {
            XCTAssertTrue(back.contains { $0.center.distance(to: w.center) < 0.2 && abs($0.axis.cross(w.axis)) < 0.05 }, "wall at \(w.center) put back")
        }
    }

    /// A small room with a toilet and a basin and no bath is a WC up to about 3 m²; a bigger one a bathroom.
    func testASmallToiletRoomIsAWC() {
        XCTAssertEqual(PlanBuilder.roomKind(section: "bathroom", objects: ["toilet", "sink"], area: 2.9), .wc)
        XCTAssertEqual(PlanBuilder.roomKind(section: "bathroom", objects: ["toilet", "sink"], area: 4.5), .bathroom)
        XCTAssertEqual(PlanBuilder.roomKind(section: "bathroom", objects: ["toilet", "bathtub"], area: 2.9), .bathroom)
    }
}
