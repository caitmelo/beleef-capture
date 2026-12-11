import XCTest
@testable import FloorPlanCore

/// A report made from a scan's video says only what the footage shows (1178 Forest Rd, made again on
/// 11 Dec from a ground-floor video: the family room, the dining room's fireplace wall and the cinema
/// printed as Bedroom, Bedroom 2 and Bedroom 3; the pool bathroom, the WC and the alfresco twice;
/// Lounge Room 2-5 and Bathroom 3 blank; the shed and lawns ticked Y with no photo; ovens nobody
/// turned on "Working: N"; a person in the pool photos).
final class FootageEvidenceTests: XCTestCase {
    private func layoutReport(_ counts: [AreaType: Int]) -> ConditionReport {
        var r = ConditionReport(kind: .ingoing, address: "1178 Forest Rd")
        r.applyLayout(PropertyLayout(counts: counts))
        return r
    }

    /// One still: the plan room the camera stood in, the sorter's reading, what it saw.
    private struct S {
        var plan: String
        var label: String?
        var things: [String] = []
    }

    /// Stills a second and a quarter apart, half a metre apart.
    private func walk(_ list: [S]) -> [ScanSorting.Still] {
        var out: [ScanSorting.Still] = []
        for (k, s) in list.enumerated() {
            out.append(ScanSorting.Still(time: 0.5 + Double(k) * FrameSampling.keyFrameEvery, planRoom: s.plan, inside: true,
                                         position: Point2(Double(k) * 0.5, 0), label: s.label, things: s.things))
        }
        return out
    }

    private func run(_ n: Int, _ plan: String, _ label: String?, things: [String] = []) -> [S] {
        Array(repeating: S(plan: plan, label: label, things: things), count: n)
    }

    /// The plan's room with the sorter saying it (often, from the plan's list) every other still, and what it shows between.
    private func mixed(_ n: Int, _ plan: String, said: String, shows: String, things: [String] = []) -> [S] {
        var out: [S] = []
        for k in 0..<n {
            out.append(k % 2 == 0 ? S(plan: plan, label: said, things: things) : S(plan: plan, label: shows))
        }
        return out
    }

    // MARK: 1. Names come from the footage

    func testASectionIsNamedByWhatItsFootageShowsNotByThePlan() {
        var r = layoutReport([.entranceHall: 1, .lounge: 1, .dining: 1, .kitchen: 1, .bedroom: 3, .bathroom: 1, .garage: 1, .exterior: 1])
        let parts = run(6, "Entrance Hall", "Entrance hall")
            + run(6, "Lounge Room", "Lounge room")
            + run(5, "Dining Room", "Dining room")
            // The family room: sofa and the pool through the windows, under the plan's "Bedroom".
            + mixed(8, "Bedroom", said: "Bedroom", shows: "Living room")
            // The dining room's fireplace wall under "Bedroom 2".
            + mixed(6, "Bedroom 2", said: "Bedroom 2", shows: "Dining room")
            + run(6, "Kitchen", "Kitchen", things: ["stove"])
            + run(5, "Garage", "Garage", things: ["car"])
            // The empty carpeted cinema beside the garage under "Bedroom 3".
            + mixed(8, "Bedroom 3", said: "Bedroom 3", shows: "Cinema")
        let stills = walk(parts)
        let got = r.sortScanStills(stills)
        XCTAssertEqual(got.areas.count, stills.count)
        XCTAssertEqual(Array(got.areas[17..<25]), Array(repeating: ScanSorting.familyRoomName, count: 8),
                       "the family room is not a bedroom; the lounge has its own footage")
        XCTAssertEqual(Array(got.areas[25..<31]), Array(repeating: "Dining Room", count: 6), "the fireplace wall is the dining room")
        XCTAssertEqual(Array(got.areas[42...]), Array(repeating: ScanSorting.cinemaName, count: 8), "the cinema is the cinema")
        XCTAssertFalse(got.areas.contains { RoomMatcher.family(of: $0) == "bedroom" }, "no bed or robe was filmed: no bedroom")
        let family = r.rooms.first { $0.name == ScanSorting.familyRoomName }
        XCTAssertNotNil(family)
        XCTAssertFalse(family?.items.contains { $0.name.lowercased().contains("robe") } ?? true, "a living room's rows")
        let cinema = r.rooms.first { $0.name == ScanSorting.cinemaName }
        XCTAssertTrue(cinema?.items.contains { $0.name.contains("Speaker") } ?? false, "a cinema's rows")
        // The plan's bedrooms got no footage: the copies go, the first is the one "not filmed" line.
        let filmed = Set(got.areas)
        r.dropEmptyCopies(filmed: filmed)
        XCTAssertFalse(r.rooms.contains { $0.name == "Bedroom 2" || $0.name == "Bedroom 3" })
        r.markNotFilmed(filmed: filmed)
        XCTAssertTrue(r.rooms.first { $0.name == "Bedroom" }.map { r.isNotFilmed($0) } ?? true)
        // The smoke alarm seen in the cinema is the cinema's.
        r.applySafety([SafetySighting(kind: .smokeAlarm, room: ScanSorting.cinemaName, frameIndex: 44, location: "high on wall beside door")]) { _ in nil }
        XCTAssertTrue(r.checkList.alarms.first?.location.hasPrefix(ScanSorting.cinemaName) ?? false)
        // A living room's stills are never put in the cinema by name.
        XCTAssertEqual(r.matchRoom(named: "Living room").map { r.rooms[$0].name }, "Lounge Room")
    }

    func testABedroomWithABedKeepsItsName() {
        var r = layoutReport([.lounge: 1, .bedroom: 1, .exterior: 1])
        let stills = walk(run(6, "Lounge Room", "Lounge room") + mixed(8, "Bedroom", said: "Bedroom", shows: "Living room", things: ["bed"]))
        let got = r.sortScanStills(stills)
        XCTAssertEqual(Array(got.areas[6...]), Array(repeating: "Bedroom", count: 8))
        XCTAssertFalse(r.rooms.contains { $0.name == ScanSorting.familyRoomName })
        // A hall seen from is never what a section is renamed after.
        var h = layoutReport([.entranceHall: 1, .bedroom: 1, .exterior: 1])
        let hall = walk(mixed(8, "Bedroom", said: "Bedroom", shows: "Hallway", things: ["wardrobe"]))
        XCTAssertEqual(Set(h.sortScanStills(hall).areas), ["Bedroom"])
    }

    // MARK: 2. One room filmed in two goes is one section

    func testOneRoomFilmedInTwoGoesIsOneSectionNumberedInOrder() {
        var r = layoutReport([.lounge: 1, .bathroom: 1, .toilet: 1, .bedroom: 3, .exterior: 1])
        r.ensureRoom(named: "Bathroom 2", like: "Bathroom")
        r.ensureRoom(named: "Toilet 2", like: "Toilet")
        r.ensureRoom(named: "Bedroom 4", like: "Bedroom")
        // Damage marked while filming, on the copy.
        let copy = r.rooms.firstIndex { $0.name == "Bathroom 2" }!
        r.rooms[copy].items[0].photos.append(ReportPhoto(fileName: "mark.jpg", time: 20, phase: .start))
        let areas = Array(repeating: "Toilet", count: 3) + Array(repeating: "Toilet 2", count: 2)
            + Array(repeating: "Lounge Room", count: 4)
            + Array(repeating: "Bathroom", count: 3) + Array(repeating: "Bathroom 2", count: 2) + Array(repeating: "Bathroom", count: 3)
            + Array(repeating: "Bedroom 2", count: 3) + Array(repeating: "Lounge Room", count: 4) + Array(repeating: "Bedroom 3", count: 3)
            // The broken plan cut one bedroom in two: a glance out of the door between, the camera in the same place.
            + Array(repeating: "Lounge Room", count: 2) + Array(repeating: "Bedroom 4", count: 3)
        var stills = walk(areas.map { S(plan: $0, label: nil) })
        stills[0].level = 1
        let out = r.nameByFootage(areas, stills: stills, labels: Array(repeating: nil, count: areas.count))
        XCTAssertEqual(Array(out[0..<5]), Array(repeating: "Toilet", count: 5), "the WC filmed in two goes is one WC")
        XCTAssertEqual(Array(out[9..<17]), Array(repeating: "Bathroom", count: 8), "the pool bathroom once")
        XCTAssertEqual(Array(out[17..<20]), Array(repeating: "Bedroom", count: 3), "numbered from 1: the plan's empty Bedroom gives its name up")
        XCTAssertEqual(Array(out[24..<27]) + Array(out[29...]), Array(repeating: "Bedroom 2", count: 6),
                       "two pieces of one bedroom are one; two bedrooms with the hall between stay two")
        XCTAssertEqual(r.rooms.map(\.name).filter { RoomMatcher.family(of: $0) == "bedroom" }, ["Bedroom", "Bedroom 2"], "no gaps in the numbers")
        XCTAssertFalse(r.rooms.contains { $0.name == "Bathroom 2" || $0.name == "Toilet 2" })
        let bathroom = r.rooms.first { $0.name == "Bathroom" }
        XCTAssertTrue(bathroom?.items.contains { $0.photos.contains { $0.fileName == "mark.jpg" } } ?? false, "every photo is kept")
        XCTAssertFalse(ScanSorting.sameRoom("Toilet", "Bathroom", areas: ["Toilet", "Lounge", "Bathroom"], times: [0, 1, 60]))
        // Two bedrooms either side of a landing, a step apart in time, are two: the camera stood metres apart.
        let pair = ["Bedroom 2", "Bedroom 2", "Landing", "Bedroom 3", "Bedroom 3"]
        let times = [0.0, 1.25, 2.5, 3.75, 5.0]
        XCTAssertFalse(ScanSorting.sameRoom("Bedroom 2", "Bedroom 3", areas: pair, times: times,
                                            positions: [Point2(0, 0), Point2(0.5, 0), Point2(3, 0), Point2(7, 0), Point2(7.5, 0)]))
        XCTAssertTrue(ScanSorting.sameRoom("Bedroom 2", "Bedroom 3", areas: pair, times: times,
                                           positions: [Point2(0, 0), Point2(0.5, 0), Point2(1, 0), Point2(1, 0.5), Point2(0.5, 0.5)]))
    }

    func testTheKitchenAndTheWCGetTheirOwnFootage() {
        var r = layoutReport([.lounge: 1, .kitchen: 1, .bathroom: 2, .toilet: 1, .exterior: 1])
        // The plan left the kitchen in the lounge's open plan, and called the WC "Bathroom 2".
        let stills = walk(run(4, "Lounge Room", "Lounge room") + run(5, "Lounge Room", "Kitchen", things: ["stove"])
                          + run(3, "Lounge Room", "Lounge room") + run(4, "Bathroom", "Bathroom", things: ["shower"])
                          + run(4, "Bathroom 2", "Bathroom 2", things: ["toilet"]))
        let got = r.sortScanStills(stills)
        XCTAssertEqual(Array(got.areas[4..<9]), Array(repeating: "Kitchen", count: 5), "the kitchen's footage is the kitchen's")
        XCTAssertEqual(Array(got.areas[0..<4]), Array(repeating: "Lounge Room", count: 4))
        XCTAssertEqual(Array(got.areas[12..<16]), Array(repeating: "Bathroom", count: 4))
        XCTAssertEqual(Array(got.areas[16...]), Array(repeating: "Toilet", count: 4), "a room with a toilet and no basin or shower is the WC")
    }

    func testOutdoorsOnTheGroundIsTheAlfrescoEvenInATwoStoreyHouse() {
        var r = layoutReport([.lounge: 1, .bedroom: 1, .balcony: 1, .exterior: 1])
        var stills = walk(run(4, "Bedroom", "Bedroom", things: ["bed"]) + run(4, "Lounge Room", "Lounge room")
                          + run(4, "Balcony", "Balcony"))
        for i in 0..<4 { stills[i].floor = 1 }
        for i in 4..<8 { stills[i].floor = 0 }
        // The phone, lost, thought the alfresco was upstairs.
        for i in 8..<12 { stills[i].level = 1 }
        let got = r.sortScanStills(stills)
        XCTAssertEqual(Array(got.areas[8...]), Array(repeating: ScanSorting.alfrescoName, count: 4))
        XCTAssertFalse(got.areas.contains("Balcony"))
        XCTAssertEqual(ScanSorting.sorterUpstairs(stills)[2], true)
    }

    func testFootageOnTheGroundHasNoBalcony() {
        var r = layoutReport([.lounge: 1, .balcony: 1, .exterior: 1])
        let areas = Array(repeating: "Lounge Room", count: 3) + Array(repeating: "Balcony", count: 4)
        let stills = walk(areas.map { S(plan: $0, label: nil) })
        let out = r.nameByFootage(areas, stills: stills, labels: Array(repeating: nil, count: areas.count))
        XCTAssertEqual(Array(out[3...]), Array(repeating: ScanSorting.alfrescoName, count: 4))
        XCTAssertFalse(r.rooms.contains { $0.name == "Balcony" }, "no balcony section from ground-floor footage")
        XCTAssertTrue(r.rooms.contains { $0.name == ScanSorting.alfrescoName })
        // Upstairs, a balcony is a balcony.
        var up = layoutReport([.lounge: 1, .balcony: 1, .exterior: 1])
        var high = walk(areas.map { S(plan: $0, label: nil) })
        for i in 3..<7 { high[i].floor = 1 }
        XCTAssertEqual(Array(up.nameByFootage(areas, stills: high, labels: Array(repeating: nil, count: areas.count))[3...]),
                       Array(repeating: "Balcony", count: 4))
    }

    // MARK: 3. Sections the reading took off stay off

    func testSectionsTheReadingTookOffAreNotBroughtBack() {
        var before = layoutReport([.lounge: 3, .bathroom: 1, .laundry: 1, .exterior: 1])
        before.analysisPending = "Reading the video to fill in the report…"
        var filled = before
        filled.addScanArea(named: "Stairs")
        filled.dropEmptyCopies(filmed: ["Lounge Room", "Bathroom", "Stairs", "Exterior"])
        filled.markNotFilmed(filmed: ["Lounge Room", "Bathroom", "Stairs", "Exterior"])
        filled.analysisPending = nil
        // Meanwhile something was typed in Lounge Room 3.
        var current = before
        let three = current.rooms.firstIndex { $0.name == "Lounge Room 3" }!
        current.rooms[three].items[0].start.comment = "Typed by hand"
        let merged = ConditionReport.merging(filled, onto: current, since: before)
        let names = merged.rooms.map(\.name)
        XCTAssertFalse(names.contains("Lounge Room 2"), "a blank copy the reading took off is not printed")
        XCTAssertTrue(names.contains("Lounge Room 3"), "one typed in meanwhile stays")
        XCTAssertEqual(names.filter { $0 != "Lounge Room 3" }, filled.rooms.map(\.name), "in the reading's order")
        XCTAssertTrue(merged.rooms.first { $0.name == "Laundry" }.map { merged.isNotFilmed($0) } ?? false,
                      "an area not filmed is the one line")
    }

    // MARK: 4-6. Nothing claimed without a still; not tested is NT; words on every row seen

    func testNoTickWithoutEvidenceAndNotTestedIsNeverN() {
        var r = layoutReport([.kitchen: 1, .exterior: 1])
        let before = r
        let photo = { (i: Int) -> ReportPhoto? in ReportPhoto(fileName: "f\(i).jpg", time: Double(i), phase: .start) }
        r.apply([
            InspectionFinding(room: "Exterior", item: "Gate/Fence", clean: true, undamaged: true, frameIndex: 3),
            InspectionFinding(room: "Kitchen", item: "Oven", clean: true, undamaged: true, working: false,
                              comment: "Two black built-in ovens in the tall cupboard.", frameIndex: 5),
            InspectionFinding(room: "Kitchen", item: "Lights/Fixtures", clean: true, undamaged: true, working: false,
                              comment: "One downlight is faulty and does not light.", frameIndex: 6),
            InspectionFinding(room: "Kitchen", item: "Sink/Taps", clean: true, undamaged: true, working: false, frameIndex: 7),
            // Answered with no still and no words.
            InspectionFinding(room: "Kitchen", item: "Dishwasher", clean: true, undamaged: true),
        ], photo: photo)
        r.completeRows(room: "Exterior", impression: RoomImpression(clean: true, undamaged: true))
        r.markAIFilled(since: before)
        let seen: Set<String> = [ConditionReport.rowKey(room: "Exterior", item: "Gate/Fence"),
                                 ConditionReport.rowKey(room: "Kitchen", item: "Oven"),
                                 ConditionReport.rowKey(room: "Kitchen", item: "Lights/Fixtures")]
        XCTAssertGreaterThan(r.withdrawUnbackedTicks(seen: seen), 0)
        func row(_ room: String, _ item: String) -> ReportItem { r.rooms.first { $0.name == room }!.items.first { $0.name == item }! }
        for name in ["Shed", "Letterbox", "Driveway", "Front Lawn", "Back Lawn", "Clothes Line"] {
            let item = row("Exterior", name)
            XCTAssertFalse(item.start.isChecked, "\(name): no photo, no Y")
            XCTAssertTrue(r.isNotInspected(item), "\(name): the area was seen, the item wasn't: NI")
        }
        XCTAssertEqual(row("Exterior", "Gate/Fence").start.clean, .yes, "a photo backs it")
        XCTAssertFalse(row("Kitchen", "Dishwasher").start.isChecked, "no still, no words: no tick")
        // Ovens nobody turned on are not tested, not broken.
        XCTAssertEqual(r.untestedIsNotBroken(), 2)
        XCTAssertTrue(r.isNotTested(row("Kitchen", "Sink/Taps")), "taps nobody ran are NT, not N")
        XCTAssertEqual(row("Kitchen", "Oven").start.working, .unset)
        XCTAssertTrue(r.isNotTested(row("Kitchen", "Oven")))
        XCTAssertEqual(row("Kitchen", "Lights/Fixtures").start.working, .no, "a faulty light stays N")
        // A row seen with a photo has words.
        r.fillPlainComments()
        XCTAssertEqual(row("Exterior", "Gate/Fence").start.comment, "Appears clean and undamaged.")
        XCTAssertEqual(row("Kitchen", "Oven").start.comment, "Two black built-in ovens in the tall cupboard.")
    }

    // MARK: 7. Stills without people first

    func testAStillWithSomeoneInItIsUsedOnlyWhenNothingElseWill() {
        let room = ScanSorting.alfrescoName
        func q(_ hash: UInt64) -> FrameQuality { FrameQuality(mean: 0.5, spread: 0.25, sharpness: 100, hash: hash) }
        let measured: [Int: FrameQuality] = [0: q(0x0000_0000_FFFF_FFFF), 1: q(0xFFFF_FFFF_0000_0000), 2: q(0x00FF_00FF_00FF_00FF)]
        // The sorter saw a swimmer in the first; the phone's face finder saw no face.
        let marked = FrameQuality.withPeople(measured, things: [0: ["person"], 1: [], 2: ["sofa"]])
        XCTAssertTrue(marked[0]?.hasFaces ?? false)
        XCTAssertFalse(marked[1]?.hasFaces ?? true)
        var planner = PhotoPlanner(frames: [PhotoCandidate(index: 0, time: 10, room: room, quality: marked[0]),
                                            PhotoCandidate(index: 1, time: 12, room: room, quality: marked[1])])
        XCTAssertEqual(planner.pick(near: 0, room: room), 1, "the pool without the swimmer")
        var gallery = PhotoPlanner(frames: [PhotoCandidate(index: 0, time: 10, room: room, quality: marked[0]),
                                            PhotoCandidate(index: 1, time: 30, room: room, quality: marked[1])])
        XCTAssertEqual(gallery.gallery(room: room, want: 1), [1])
        // Measures saved before people were counted still read.
        let old = #"{"mean":0.5,"spread":0.2,"sharpness":1,"hash":7,"faces":0}"#.data(using: .utf8)!
        XCTAssertNil(try JSONDecoder().decode(FrameQuality.self, from: old).people)
    }
}
