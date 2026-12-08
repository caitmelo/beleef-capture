import XCTest
@testable import FloorPlanCore

/// Photos on the routine report go under the area the AI saw in them, poor photos are left out,
/// the cover is only ever a front photo, and notes and recommendations read naturally.
final class PhotoPlacementTests: XCTestCase {
    private func photo(_ name: String, room: String? = nil, view: String? = "wide", time: Double? = nil) -> ReportPhoto {
        var p = ReportPhoto(fileName: name, time: time, phase: .start)
        p.seenRoom = room
        p.seenView = room == nil ? nil : view
        return p
    }

    private var slots: [PhotoPlacement.Slot] {
        RoutineAreaKind.allCases.map { PhotoPlacement.Slot(id: $0.rawValue, kind: $0) }
    }

    func testLabelsNameTheirArea() {
        let cases: [(String, RoutineAreaKind?)] = [
            ("Laundry", .bathroom), ("Front exterior", .exterior), ("Facade", .exterior), ("Outside", .exterior),
            ("Garage", .exterior), ("Bedroom 2", .bedrooms), ("Walk-in robe", .bedrooms), ("Study", .living),
            ("Kitchen", .kitchen), ("Unknown", nil), ("Doorway", nil), ("Front bedroom", .bedrooms),
        ]
        for (label, kind) in cases { XCTAssertEqual(PhotoPlacement.area(forLabel: label), kind, label) }
    }

    func testViewWords() {
        XCTAssertEqual(PhotoView(label: "wide"), .wide)
        XCTAssertEqual(PhotoView(label: "mostly ceiling"), .ceiling)
        XCTAssertEqual(PhotoView(label: "plain wall"), .wall)
        XCTAssertEqual(PhotoView(label: "Blurry"), .blurry)
        XCTAssertEqual(PhotoView(label: "tilted"), .tilted)
        XCTAssertEqual(PhotoView(label: "front"), .front)
        XCTAssertTrue(PhotoView.detail.isGood)
        XCTAssertFalse(PhotoView.ceiling.isGood)
    }

    func testAPhotoAgreesOnlyWithItsOwnKindOfRoom() {
        XCTAssertTrue(PhotoPlacement.agrees(label: "Bedroom 1", view: "wide", with: "Bedroom 3"))
        XCTAssertFalse(PhotoPlacement.agrees(label: "Laundry", view: "wide", with: "Lounge room"))
        XCTAssertFalse(PhotoPlacement.agrees(label: "Unknown", view: "wide", with: "Kitchen"), "unsure is left out")
        XCTAssertFalse(PhotoPlacement.agrees(label: "Kitchen", view: "ceiling", with: "Kitchen"), "a poor photo is left out")
        XCTAssertTrue(PhotoPlacement.agrees(label: nil, view: nil, with: "Kitchen"), "not asked: trusted")
        XCTAssertTrue(PhotoPlacement.agrees(label: "Garage", view: "wide", with: "Outside"))
        XCTAssertFalse(PhotoPlacement.agrees(label: "Bedroom", view: "wide", with: "Garage"))
    }

    func testPhotosMoveToTheAreaTheLabelNamesOrAreDropped() {
        let laundry = photo("laundry.jpg", room: "Laundry")
        let bedroom = photo("bed.jpg", room: "Bedroom 2")
        let lounge = photo("lounge.jpg", room: "Lounge room")
        let unsure = photo("unsure.jpg", room: "Unknown")
        let ceiling = photo("ceiling.jpg", room: "Kitchen", view: "ceiling")
        let old = photo("old.jpg")
        let byHand = photo("hand.jpg", room: "Bedroom 1")
        let candidates = [
            PhotoPlacement.Candidate(area: "living", photo: laundry),
            PhotoPlacement.Candidate(area: "living", photo: lounge),
            PhotoPlacement.Candidate(area: "exterior", photo: bedroom),
            PhotoPlacement.Candidate(area: "exterior", photo: unsure),
            PhotoPlacement.Candidate(area: "kitchen", photo: ceiling),
            PhotoPlacement.Candidate(area: "kitchen", photo: old),
            PhotoPlacement.Candidate(area: "exterior", photo: byHand, pinned: true),
            PhotoPlacement.Candidate(area: "bedrooms", photo: photo("b1.jpg", room: "Bedroom 1")),
        ]
        let out = PhotoPlacement.assign(candidates, slots: slots)
        XCTAssertEqual(out["living"]?.map(\.fileName), ["lounge.jpg"])
        XCTAssertEqual(out["bathroom"]?.map(\.fileName), ["laundry.jpg"])
        XCTAssertEqual(out["bedrooms"]?.map(\.fileName), ["b1.jpg", "bed.jpg"], "moved photos come after the area's own")
        XCTAssertEqual(out["exterior"]?.map(\.fileName), ["hand.jpg"], "only the photo put there by hand stays")
        XCTAssertEqual(out["kitchen"]?.map(\.fileName), ["old.jpg"], "no label: stays; ceiling: dropped")
        XCTAssertFalse(out.values.joined().contains { $0.fileName == "unsure.jpg" })
    }

    func testAnAreaMarkedNATakesNoPhotos() {
        var s = slots
        s[s.firstIndex { $0.kind == .pool }!].closed = true
        let out = PhotoPlacement.assign([PhotoPlacement.Candidate(area: "exterior", photo: photo("p.jpg", room: "Swimming pool"))], slots: s)
        XCTAssertNil(out["pool"])
    }

    func testTheRoutineReportPlacesPhotosByLabel() {
        var r = ConditionReport(kind: .periodic, address: "1 Test St")
        let lounge = r.rooms.firstIndex { $0.name == "Lounge room" }!
        r.rooms[lounge].loosePhotos = [photo("laundry.jpg", room: "Laundry", time: 10), photo("lounge.jpg", room: "Lounge", time: 20),
                                       photo("wall.jpg", room: "Lounge", view: "wall", time: 30)]
        let areas = r.routineAreas()
        XCTAssertEqual(areas.first { $0.kind == .living }?.photos.map(\.fileName), ["lounge.jpg"])
        XCTAssertEqual(areas.first { $0.kind == .bathroom }?.photos.map(\.fileName), ["laundry.jpg"])
        // An area with photos but no findings still gets a note.
        XCTAssertFalse(areas.first { $0.kind == .bathroom }!.note.isEmpty)
    }

    func testPlannerSkipsPoorAndWrongRoomStills() {
        let frames = [
            PhotoCandidate(index: 0, time: 0, room: "Kitchen", label: "Kitchen", view: "ceiling"),
            PhotoCandidate(index: 1, time: 4, room: "Kitchen", label: "Laundry", view: "wide"),
            PhotoCandidate(index: 2, time: 8, room: "Kitchen", label: "Kitchen", view: "wide"),
            PhotoCandidate(index: 3, time: 12, room: "Kitchen", label: "Kitchen", view: "blurry"),
            PhotoCandidate(index: 4, time: 16, room: "Outside", label: "Front exterior", view: "front"),
        ]
        var planner = PhotoPlanner(frames: frames)
        XCTAssertEqual(planner.gallery(room: "Kitchen", want: 4), [2])
        XCTAssertEqual(planner.frontFrame(), 4)
    }

    func testTheCoverIsOnlyEverAFrontPhoto() {
        var r = ConditionReport(kind: .periodic, address: "1 Test St")
        let lounge = r.rooms.firstIndex { $0.name == "Lounge room" }!
        r.rooms[lounge].loosePhotos = [photo("lounge.jpg", room: "Lounge", time: 20), photo("old.jpg")]
        XCTAssertNil(r.routineCoverPhoto(r.routineAreas()), "no front photo: none, so the inspector is asked")
        let front = photo("front.jpg", room: "Front exterior", view: "front", time: 1)
        r.rooms[lounge].loosePhotos.append(front)
        XCTAssertEqual(r.routineCoverPhoto()?.fileName, "front.jpg")
        var data = r.routineData
        data.cover = photo("taken.jpg")
        r.routine = data
        XCTAssertEqual(r.routineCoverPhoto()?.fileName, "taken.jpg")
    }

    func testNotesDontRepeatThemselves() {
        let items = [
            ReportItem(name: ConditionReport.periodicRow, start: ItemState(clean: .yes, undamaged: .yes, comment: "Clean, no damage; clean, no damage")),
            ReportItem(name: "floor", start: ItemState(clean: .yes, undamaged: .yes, comment: "Floor clean, no damage")),
            ReportItem(name: "benchtop", start: ItemState(clean: .yes, undamaged: .yes, comment: "Benchtop clean and intact.")),
        ]
        let note = ConditionReport.routineNote(items: items, phase: .start)
        XCTAssertEqual(note, "Floor and benchtop clean with no damage.")
        XCTAssertFalse(note.contains(";"))
        XCTAssertTrue(ConditionReport.similarClauses("clean, no damage", "Clean and no damage."))
        XCTAssertFalse(ConditionReport.similarClauses("Carpet stain near window", "Oven dirty"))
        XCTAssertEqual(ConditionReport.distinctClauses(["Oven dirty", "oven is dirty", "Hole in wall"]), ["Oven dirty", "Hole in wall"])
    }

    func testRecommendationsComeFromTheFindings() {
        var r = ConditionReport(kind: .periodic, address: "1 Test St")
        XCTAssertEqual(r.routineRecommendations(r.routineAreas()), ConditionReport.nothingToRecommend)
        let k = r.rooms.firstIndex { $0.name == "Kitchen" }!
        r.rooms[k].items[0].start = ItemState(clean: .no, undamaged: .yes, comment: "Oven dirty")
        let b = r.rooms.firstIndex { $0.name == "Bathroom" }!
        r.rooms[b].items[0].start = ItemState(clean: .yes, undamaged: .no, comment: "Cracked tile")
        let text = r.routineRecommendations(r.routineAreas())
        XCTAssertTrue(text.contains("Kitchen and dining: Ask the tenant to clean: oven dirty."), text)
        XCTAssertTrue(text.contains("Bathroom and laundry: Arrange repairs: cracked tile."), text)
    }

    func testTenancyDetailsAreListedUntilFilledOrNotKnown() {
        var r = ConditionReport(kind: .periodic, address: "1 Test St")
        XCTAssertEqual(r.routineTenancyMissing, ["Tenant/s", "Tenancy start", "Tenancy end", "Lease amount", "Inspected by"])
        var data = r.routineData
        data.tenantNames = "Sam Lee"
        data.tenancyStart = ConditionReport.notKnown
        data.tenancyEnd = ConditionReport.notKnown
        data.rentAmount = "$650 per week"
        r.routine = data
        r.editEdge { $0.inspectedBy = "Josiah" }
        XCTAssertTrue(r.routineTenancyMissing.isEmpty)
    }

    func testTheAIsLabelsAndNotesAreKept() {
        var r = ConditionReport(kind: .periodic, address: "1 Test St")
        let lounge = r.rooms.firstIndex { $0.name == "Lounge room" }!
        let p = photo("x.jpg", time: 3)
        r.rooms[lounge].loosePhotos = [p]
        r.applyRoutineAI(labels: [p.id: PhotoLabel(room: "Laundry", view: "wide")], notes: ["exterior": "Lawn mown, gardens tidy."])
        XCTAssertEqual(r.rooms[lounge].loosePhotos[0].seenRoom, "Laundry")
        let areas = r.routineAreas()
        XCTAssertEqual(areas.first { $0.kind == .exterior }?.note, "Lawn mown, gardens tidy.")
        XCTAssertEqual(areas.first { $0.kind == .bathroom }?.photos.map(\.fileName), ["x.jpg"])
    }

    func testParsingLabelsAndNotes() {
        let labels = FindingParser.photoLabels(from: "```json\n[{\"photo\": 1, \"room\": \"Laundry\", \"view\": \"wide\"}, {\"photo\": 2, \"room\": \"Unknown\"}]\n```")
        XCTAssertEqual(labels[1], PhotoLabel(room: "Laundry", view: "wide"))
        XCTAssertEqual(labels[2]?.room, "Unknown")
        let notes = FindingParser.areaNotes(from: "{\"kitchen\": \"Clean and tidy.\", \"pool\": \"\"}")
        XCTAssertEqual(notes, ["kitchen": "Clean and tidy."])
    }
}
