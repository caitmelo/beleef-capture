import XCTest
@testable import FloorPlanCore

/// Internal living, balcony / terrace, outdoor living, garage / carport and the total, each on its own line;
/// stairs counted once and voids never counted. Offices keep NLA / GLA.
final class AreaBreakdownTests: XCTestCase {
    /// A w × h room on its own, bottom-left at `at`.
    @discardableResult
    private func box(_ f: inout Floor, _ at: Point2, _ w: Double, _ h: Double, kind: RoomKind, name: String = "") -> UUID? {
        let p = [at, Point2(at.x + w, at.y), Point2(at.x + w, at.y + h), Point2(at.x, at.y + h)]
        for i in p.indices { _ = f.addWall(from: p[i], to: p[(i + 1) % 4], snap: 0.01) }
        guard let id = f.addRoom(at: Point2(at.x + w / 2, at.y + h / 2), kind: kind), let i = f.rooms.firstIndex(where: { $0.id == id }) else { return nil }
        f.rooms[i].kind = kind
        f.rooms[i].name = name
        return id
    }

    private func areaOf(_ f: Floor, _ id: UUID?) -> Double {
        guard let id = id, let r = f.rooms.first(where: { $0.id == id }) else { return 0 }
        return f.area(of: r)
    }

    /// A two-storey home with every kind of area.
    private func home() -> (Project, expected: (internalArea: Double, balcony: Double, outdoor: Double, garage: Double, stairsUp: Double, void: Double)) {
        var ground = Floor(name: "Ground Floor", level: 0)
        let living = box(&ground, Point2(0, 0), 6, 5, kind: .living, name: "Living")
        let stairs = box(&ground, Point2(10, 0), 2, 3, kind: .stairs, name: "Stairs")
        let garage = box(&ground, Point2(20, 0), 6, 3, kind: .garage, name: "Garage")
        let carport = box(&ground, Point2(30, 0), 3, 5, kind: .garage, name: "Carport")
        let alfresco = box(&ground, Point2(40, 0), 4, 3, kind: .alfresco, name: "Alfresco")
        let deck = box(&ground, Point2(50, 0), 2, 3, kind: .deck, name: "Deck")

        var first = Floor(name: "First Floor", level: 1)
        let bed = box(&first, Point2(0, 0), 5, 4, kind: .bedroom, name: "Bed 1")
        let upStairs = box(&first, Point2(10, 0), 2, 3, kind: .stairs, name: "Stairs")
        let balcony = box(&first, Point2(20, 0), 3, 1.5, kind: .balcony, name: "Balcony")
        let terrace = box(&first, Point2(30, 0), 4, 2, kind: .patio, name: "Terrace")
        let voidID = box(&first, Point2(40, 0), 3, 2, kind: .other, name: "Void")
        if let v = voidID { first.setVoid(v, true) }

        let internalArea = areaOf(ground, living) + areaOf(ground, stairs) + areaOf(first, bed)
        let expected = (internalArea: internalArea,
                        balcony: areaOf(first, balcony) + areaOf(first, terrace),
                        outdoor: areaOf(ground, alfresco) + areaOf(ground, deck),
                        garage: areaOf(ground, garage) + areaOf(ground, carport),
                        stairsUp: areaOf(first, upStairs),
                        void: areaOf(first, voidID))
        return (Project(floors: [ground, first]), expected)
    }

    func testEveryAreaHasItsOwnLine() {
        let (p, e) = home()
        let b = p.areaBreakdown
        XCTAssertEqual(b.internalArea, e.internalArea, accuracy: 0.01)
        XCTAssertEqual(b.balcony, e.balcony, accuracy: 0.01)
        XCTAssertEqual(b.outdoor, e.outdoor, accuracy: 0.01)
        XCTAssertEqual(b.garage, e.garage, accuracy: 0.01)
        XCTAssertEqual(b.total, e.internalArea + e.balcony + e.outdoor + e.garage, accuracy: 0.01)
        // The same figures the rest of the app quotes.
        XCTAssertEqual(b.internalArea, p.headlineArea.area, accuracy: 1e-9)
        XCTAssertEqual(b.balcony + b.outdoor, p.externalArea, accuracy: 1e-9)
        XCTAssertEqual(b.garage, p.garageArea, accuracy: 1e-9)
        XCTAssertEqual(b.total, p.totalArea, accuracy: 1e-9)

        let rows = p.areaRows
        XCTAssertEqual(rows.map(\.name), ["Internal Area", "Balcony / Terrace", "Outdoor (Alfresco / Deck)", "Garage / Carport", "Total Area"])
        XCTAssertEqual(rows.dropLast().reduce(0) { $0 + $1.area }, rows.last?.area ?? 0, accuracy: 1e-9)
        XCTAssertTrue(rows.last?.isTotal ?? false)
    }

    func testStairsCountOnceAndVoidsNotAtAll() {
        let (p, e) = home()
        let b = p.areaBreakdown
        XCTAssertEqual(b.stairsLeftOut, e.stairsUp, accuracy: 0.01)
        XCTAssertEqual(b.voids, e.void, accuracy: 0.01)
        XCTAssertGreaterThan(e.void, 4)
        // Summed level by level the stairs are in twice; the internal size has them once.
        XCTAssertEqual(p.summedInternalArea - p.internalArea, e.stairsUp, accuracy: 0.01)
        XCTAssertEqual(p.areaNotes, ["Stairs counted once", "Void \(PlanNumbers.area(e.void, units: .metric)) not counted"])
    }

    func testAVoidDrawnOverPartOfARoomIsNotFloor() {
        var f = Floor(name: "First Floor", level: 1)
        let landing = box(&f, Point2(0, 0), 6, 5, kind: .living, name: "Landing")
        let full = areaOf(f, landing)
        XCTAssertEqual(f.internalArea, full, accuracy: 0.01)
        // Open to the living room below: a 2 × 2 m void inside the landing's walls.
        let corners = [Point2(1, 1), Point2(3, 1), Point2(3, 3), Point2(1, 3)].map { Vertex(position: $0) }
        f.vertices.append(contentsOf: corners)
        var hole = Room(name: "Void", kind: .other, vertexIDs: corners.map(\.id))
        hole.voidSpace = true
        f.rooms.append(hole)
        XCTAssertEqual(f.internalArea, full - 4, accuracy: 0.01)
        XCTAssertEqual(f.voidArea, 4, accuracy: 0.01)
        XCTAssertEqual(Project(floors: [f]).areaNotes, ["Void 4 m² not counted"])
    }

    func testOneKindOfEachIsNamedForIt() {
        var f = Floor(name: "Ground Floor")
        box(&f, Point2(0, 0), 6, 5, kind: .living, name: "Living")
        box(&f, Point2(10, 0), 6, 3, kind: .garage, name: "Carport")
        box(&f, Point2(20, 0), 4, 3, kind: .alfresco, name: "Alfresco")
        box(&f, Point2(30, 0), 3, 1.5, kind: .balcony, name: "Balcony")
        let p = Project(floors: [f])
        XCTAssertEqual(p.areaRows.map(\.name), ["Internal Area", "Balcony", "Alfresco", "Carport", "Total Area"])
        XCTAssertTrue(p.areaNotes.isEmpty)
        // The check screen: the headline figure, then the rest.
        let extras = Project.areaExtras([f], commercial: false)
        XCTAssertEqual(extras, "plus \(PlanNumbers.area(p.areaBreakdown.balcony)) balcony, \(PlanNumbers.area(p.areaBreakdown.outdoor)) alfresco and \(PlanNumbers.area(p.areaBreakdown.garage)) carport")
        // A home with nothing but indoor rooms: the internal size and the total.
        var plain = Floor(name: "Ground Floor")
        box(&plain, Point2(0, 0), 6, 5, kind: .living, name: "Living")
        XCTAssertEqual(Project(floors: [plain]).areaRows.map(\.name), ["Internal Area", "Total Area"])
        XCTAssertNil(Project.areaExtras([plain], commercial: false))
    }

    func testAnOfficeKeepsNLAAndGLA() {
        var (p, _) = home()
        p.setProperty(.commercial)
        XCTAssertTrue(p.areaNotes.isEmpty)
        XCTAssertEqual(p.areaRows, p.commercialAreaRows)
        XCTAssertEqual(p.headlineArea.label, "NLA")
        XCTAssertNil(Project.areaExtras(p.floors, commercial: true))
    }
}
