import XCTest
@testable import FloorPlanCore

/// A condition report made from a floor plan scan's video, sorted by what the footage shows (1178
/// Forest Rd, 11 Dec: the phone lost its place upstairs, the plan merged rooms and had no alfresco or
/// pool; the report left out the first floor, the laundry, the stairs and the pool, never used 6:50 to
/// 10:00 of the video, called the alfresco "Balcony" and printed Lounge Room 2 to 5 blank).
final class ScanSortingTests: XCTestCase {
    /// One stretch of the walk: how many stills, the plan room the camera was in, whether it stood
    /// inside that room's outline, the sorter's reading, its floor, and whether the phone jumped (lost
    /// its place) at the start of it.
    private struct Part {
        var n: Int
        var plan: String?
        var inside: Bool = true
        var label: String?
        var floor: Int?
        var things: [String] = []
        var jump: Bool = false
    }

    /// The stills, a still every 1.25 s, the camera walking half a metre between stills except where it jumps.
    private func walk(_ parts: [Part]) -> [ScanSorting.Still] {
        var out: [ScanSorting.Still] = []
        var x = 0.0
        var t = 0.5
        for part in parts {
            if part.jump { x += 12 }
            for _ in 0..<part.n {
                out.append(ScanSorting.Still(time: t, planRoom: part.plan, inside: part.inside, position: Point2(x, 0),
                                             label: part.label, floor: part.floor, things: part.things))
                x += 0.5
                t += FrameSampling.keyFrameEvery
            }
        }
        return out
    }

    private func layoutReport(_ counts: [AreaType: Int]) -> ConditionReport {
        var r = ConditionReport(kind: .ingoing, address: "1178 Forest Rd")
        r.applyLayout(PropertyLayout(counts: counts))
        return r
    }

    func testWhereThePlanAndThePictureDisagreeThePictureWins() {
        var r = layoutReport([.entranceHall: 1, .lounge: 1, .kitchen: 1, .bedroom: 1, .bathroom: 1, .exterior: 1])
        let stills = walk([
            Part(n: 6, plan: "Lounge Room", label: "Living room"),
            // The plan merged the laundry into the lounge: the camera stood "in the lounge" for 7 s of laundry.
            Part(n: 6, plan: "Lounge Room", label: "Laundry", things: ["washing machine"]),
            Part(n: 4, plan: "Lounge Room", label: "Lounge room"),
            // A glance through a doorway is not a new area.
            Part(n: 1, plan: "Lounge Room", label: "Bathroom"),
            Part(n: 4, plan: "Lounge Room", label: "Lounge room"),
        ])
        let got = r.sortScanStills(stills)
        XCTAssertEqual(got.areas.count, stills.count)
        XCTAssertEqual(Array(got.areas[0..<6]), Array(repeating: "Lounge Room", count: 6))
        XCTAssertEqual(Array(got.areas[6..<12]), Array(repeating: "Laundry", count: 6), "the picture wins over the plan room")
        XCTAssertEqual(Array(got.areas[12...]), Array(repeating: "Lounge Room", count: 9), "a one-still glance stays in the plan room")
        XCTAssertTrue(r.rooms.contains { $0.name == "Laundry" })
        XCTAssertEqual(Array(got.trusted[0..<6]), Array(repeating: true, count: 6), "where both agree the plan room is kept")
        XCTAssertEqual(Array(got.trusted[6..<12]), Array(repeating: false, count: 6))
        XCTAssertTrue(ScanSorting.agrees(plan: "Kitchen", label: "Dining room"))
        XCTAssertFalse(ScanSorting.agrees(plan: "Kitchen", label: "Butler's pantry"))
        XCTAssertFalse(ScanSorting.agrees(plan: "Lounge Room 3", label: "Cinema"))
        XCTAssertFalse(ScanSorting.agrees(plan: "Balcony", label: "Alfresco / Pool area"))
    }

    func testFootageOfAreasThePlanNeverHadGetsSectionsOfItsOwn() {
        var r = layoutReport([.entranceHall: 1, .lounge: 1, .kitchen: 1, .bedroom: 2, .bathroom: 1, .exterior: 1])
        let stills = walk([
            Part(n: 6, plan: "Kitchen", label: "Kitchen"),
            // Outside every room's outline on the plan.
            Part(n: 4, plan: "Kitchen", inside: false, label: "Butler's pantry"),
            Part(n: 4, plan: "Entrance Hall", label: "Stairs"),
            // Upstairs the phone lost its place: the plan still says the kitchen.
            Part(n: 8, plan: "Kitchen", label: "Bedroom", floor: 1, things: ["bed"], jump: true),
            Part(n: 5, plan: "Kitchen", label: "Ensuite", floor: 1, things: ["shower"]),
            Part(n: 6, plan: nil, inside: false, label: "Cinema", things: ["sofa", "television"]),
        ])
        XCTAssertEqual(ScanSorting.lostTracking(stills, labels: stills.map(\.label)).filter { $0 }.count, 19, "lost from the jump on")
        let got = r.sortScanStills(stills)
        let names = r.rooms.map(\.name)
        for area in ["Butler's Pantry", "Stairs", "Ensuite", ScanSorting.cinemaName] { XCTAssertTrue(names.contains(area), area) }
        XCTAssertEqual(Array(got.areas[6..<10]), Array(repeating: "Butler's Pantry", count: 4))
        XCTAssertEqual(Array(got.areas[10..<14]), Array(repeating: "Stairs", count: 4))
        XCTAssertFalse(got.areas[14...].contains("Kitchen"), "nothing filmed upstairs goes to the room the lost phone claimed")
        XCTAssertEqual(Set(got.areas[14..<22]).count, 1)
        XCTAssertEqual(RoomMatcher.family(of: got.areas[14]), "bedroom")
        XCTAssertEqual(Array(got.areas[22..<27]), Array(repeating: "Ensuite", count: 5))
        XCTAssertEqual(Array(got.areas[27...]), Array(repeating: ScanSorting.cinemaName, count: 6))
        // The stairs and the butler's pantry are not the entrance hall and the kitchen.
        XCTAssertNotEqual(r.rooms.first { $0.name == "Stairs" }?.stableKey, r.rooms.first { $0.name == "Entrance Hall" }?.stableKey)
        XCTAssertNotEqual(r.rooms.first { $0.name == "Butler's Pantry" }?.stableKey, r.rooms.first { $0.name == "Kitchen" }?.stableKey)
    }

    func testAStretchWithNoReadingIsSortedAgainAndNeverLeftOut() {
        var r = layoutReport([.lounge: 1, .kitchen: 1, .bedroom: 2, .bathroom: 1, .laundry: 1])
        let stills = walk([
            Part(n: 6, plan: "Kitchen", label: "Kitchen"),
            // The sorter gave nothing for 15 s, and the phone had lost its place: the plan says Bedroom.
            Part(n: 12, plan: "Bedroom", label: nil, jump: true),
            Part(n: 6, plan: "Bedroom", label: "Laundry", things: ["washing machine"]),
        ])
        // The stretch with no reading is asked of the sorter again.
        XCTAssertEqual(RoomGaps.unread(stills.map { $0.label != nil }), [6..<18])
        XCTAssertEqual(RoomGaps.unread([true, false, false, true, false]), [], "a doorway is no stretch")
        // Whatever is still unread is shared between the areas either side, never dropped or given to the lost plan room.
        let got = r.sortScanStills(stills)
        XCTAssertEqual(got.areas.count, stills.count)
        XCTAssertFalse(got.areas.contains("Bedroom"))
        XCTAssertEqual(Array(got.areas[6..<12]), Array(repeating: "Kitchen", count: 6))
        XCTAssertEqual(Array(got.areas[12..<24]), Array(repeating: "Laundry", count: 12))
    }

    func testEmptyTemplateSectionsAreDroppedAndUnfilmedAreasAreOneLine() {
        // A plan that cut one living area into five and counted three bathrooms.
        var r = layoutReport([.lounge: 5, .kitchen: 1, .bedroom: 2, .bathroom: 3, .laundry: 1, .exterior: 1])
        let stills = walk([
            Part(n: 6, plan: "Lounge Room", label: "Lounge room"),
            Part(n: 6, plan: "Kitchen", label: "Kitchen"),
            Part(n: 6, plan: "Bedroom", label: "Bedroom", things: ["bed"]),
            Part(n: 6, plan: "Bathroom", label: "Bathroom", things: ["shower"]),
        ])
        let got = r.sortScanStills(stills)
        let filmed = Set(got.areas)
        let gone = r.dropEmptyCopies(filmed: filmed)
        XCTAssertEqual(Set(gone), ["Lounge Room 2", "Lounge Room 3", "Lounge Room 4", "Lounge Room 5", "Bedroom 2", "Bathroom 2", "Bathroom 3"])
        XCTAssertEqual(r.rooms.map(\.name), ["Lounge Room", "Kitchen", "Bedroom", "Bathroom", "Laundry", "Exterior"])
        r.markNotFilmed(filmed: filmed)
        let laundry = r.rooms.first { $0.name == "Laundry" }
        XCTAssertNotNil(laundry)
        XCTAssertTrue(laundry.map { r.isNotFilmed($0) } ?? false, "not filmed: one line, not a blank table")
        XCTAssertFalse(r.rooms.first { $0.name == "Kitchen" }.map { r.isNotFilmed($0) } ?? true)
    }

    func testAnOutdoorKitchenAndPoolOnTheGroundAreTheAlfrescoNotTheBalcony() {
        var r = layoutReport([.lounge: 1, .kitchen: 1, .bedroom: 1, .bathroom: 1, .balcony: 1, .exterior: 1])
        let stills = walk([
            Part(n: 6, plan: "Lounge Room", label: "Lounge room"),
            // The plan had a "balcony" where the alfresco is.
            Part(n: 6, plan: "Balcony", label: "Outdoor kitchen", floor: 0, things: ["stove"]),
            Part(n: 6, plan: "Balcony", label: "Pool", floor: 0),
            Part(n: 4, plan: "Balcony", label: "Balcony", floor: 0),
        ])
        let got = r.sortScanStills(stills)
        XCTAssertEqual(Array(got.areas[6...]), Array(repeating: ScanSorting.alfrescoName, count: 16))
        XCTAssertFalse(got.areas.contains("Balcony"))
        XCTAssertFalse(got.areas.contains("Kitchen"), "a barbecue's hotplate doesn't make the alfresco the kitchen")
        XCTAssertTrue(r.rooms.contains { $0.name == "Alfresco / Pool area" })
        XCTAssertEqual(r.scanAreaName(for: "Balcony", floor: 1), "Balcony", "upstairs a balcony is a balcony")
        XCTAssertEqual(r.scanAreaName(for: "Balcony", floor: 0), ScanSorting.alfrescoName)
        XCTAssertEqual(r.scanAreaName(for: "BBQ area", floor: nil), ScanSorting.alfrescoName)
        XCTAssertEqual(r.scanAreaName(for: "Front exterior", floor: 0), "Exterior")
        // Matched by name, an alfresco or pool never lands on the balcony.
        XCTAssertNotEqual(r.matchRoom(named: "Pool area").map { r.rooms[$0].name }, "Balcony")
        XCTAssertEqual(r.matchRoom(named: "Alfresco").map { r.rooms[$0].name }, ScanSorting.alfrescoName)
    }

    func testPhotosAreDatedFromWhenTheScanWasFilmed() {
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        let seconds = 660.0
        let created = end.addingTimeInterval(-seconds - 30)
        XCTAssertEqual(VideoUpload.scanStart(created: created, modified: end, seconds: seconds), created)
        // A file copied later has an unbelievable creation date: the end less the video's length.
        XCTAssertEqual(VideoUpload.scanStart(created: end.addingTimeInterval(3600), modified: end, seconds: seconds),
                       end.addingTimeInterval(-seconds))
        XCTAssertEqual(VideoUpload.scanStart(created: nil, modified: end, seconds: seconds), end.addingTimeInterval(-seconds))
        // A still 7 minutes in is stamped 7 minutes after the start.
        let source = VideoSource(uploaded: false, filmedAt: created)
        XCTAssertEqual(source.date(at: 420), created.addingTimeInterval(420))
    }
}
