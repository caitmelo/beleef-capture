import XCTest
@testable import FloorPlanCore

/// Josiah's ingoing report, issues 2, 4, 5 and 6: defects named and ticked, comments in the
/// reference style and clean, example comments for the AI, photos on every row and their labels.
final class IngoingCommentTests: XCTestCase {
    // MARK: Defects read from a comment

    func testDefectsInTheReferenceExamples() {
        let walls = "The walls exhibit multiple areas of visible scuff marks, stains, and small holes with chipped paint, particularly near the baseboards and mid-wall sections. The corner trims have minor paint damage. The overall wall surfaces show signs of wear but are structurally intact."
        XCTAssertEqual(DefectReader.defects(in: walls), [.scuff, .stain, .hole, .chip])
        let blinds = "The roller blind shows slight surface marks and small spots on the fabric. The blind appears intact and functional with no visible tears or damage."
        XCTAssertEqual(DefectReader.defects(in: blinds), [.marks])
        let floor = "The floor tiles appear clean and in good condition with no visible cracks, chips, or stains. The grout lines are intact and consistent throughout the visible area."
        XCTAssertEqual(DefectReader.defects(in: floor), [])
        let ticks = DefectReader.ticks(floor)
        XCTAssertEqual(ticks.clean, true)
        XCTAssertEqual(ticks.undamaged, true)
        XCTAssertEqual(DefectReader.ticks(blinds).clean, false)
        XCTAssertEqual(DefectReader.ticks(blinds).undamaged, true)
        XCTAssertEqual(DefectReader.ticks(blinds).working, true)
    }

    func testNegationsAndWearAndTear() {
        XCTAssertEqual(DefectReader.defects(in: "No stains but a small chip near the door."), [.chip])
        XCTAssertEqual(DefectReader.defects(in: "Shows fair wear and tear consistent with age. Nothing missing."), [])
        XCTAssertEqual(DefectReader.defects(in: "The exhaust fan is not working."), [.notWorking])
        XCTAssertEqual(DefectReader.defects(in: "The stainless steel sink is clean."), [], "stainless is not a stain")
        XCTAssertEqual(DefectReader.defects(in: "The light switch cover is missing."), [.missingPart])
        XCTAssertEqual(DefectReader.defects(in: "Dark mould spotting along the silicone."), [.mould])
    }

    // MARK: Ticks agree with the comment

    func testADefectInTheCommentMeansAnNTick() {
        let said = InspectionFinding(room: "Bedroom", item: "Walls", clean: true, undamaged: true,
                                     comment: "The walls show scuff marks near the light switch. The walls are otherwise clean.")
        XCTAssertFalse(TickConsistency.agrees(said))
        let fixed = TickConsistency.apply(said)
        XCTAssertEqual(fixed.undamaged, false)
        XCTAssertEqual(fixed.clean, true, "a scuff is damage, not dirt")
        XCTAssertEqual(fixed.defects, ["scuff"])
        XCTAssertTrue(TickConsistency.agrees(fixed))
        // Defects the AI listed count too, and nothing is ever turned to Y.
        var listed = InspectionFinding(room: "Kitchen", item: "Floor/Tiles", clean: true, undamaged: false, comment: "The floor tiles appear in good condition.")
        listed.defects = ["stain"]
        let out = TickConsistency.apply(listed)
        XCTAssertEqual(out.clean, false)
        XCTAssertEqual(out.undamaged, false)
    }

    func testParserReadsDefectsPhotosConfidenceAndFixesTicks() {
        let reply = #"""
        {"findings": [
          {"item": "Walls", "seen": true, "present": true, "defects": ["scuffs", "stain"], "clean": true, "undamaged": true,
           "comment": "The walls show 3 scuff marks near the door , and a small stain beside the window, . The walls are otherwise intact",
           "frameIndex": 2, "photos": [2, 4, 1], "confidence": "high"},
          {"item": "Ceiling", "seen": true, "present": true, "defects": ["none visible"], "clean": true, "undamaged": true,
           "comment": "The ceiling appears clean and in good condition with no visible cracks or stains.", "photos": [3], "confidence": "low"}
        ]}
        """#
        let found = FindingParser.findings(from: reply, room: "Bedroom", items: ["Walls", "Ceiling"], photoIndexes: [10, 11, 12, 13])
        XCTAssertEqual(found.count, 2)
        let walls = found[0]
        XCTAssertEqual(walls.clean, false)
        XCTAssertEqual(walls.undamaged, false)
        XCTAssertEqual(walls.defects, ["scuff", "stain"])
        XCTAssertEqual(walls.frames, [11, 13, 10])
        XCTAssertEqual(walls.comment, "The walls show 3 scuff marks near the door, and a small stain beside the window. The walls are otherwise intact.")
        let ceiling = found[1]
        XCTAssertEqual(ceiling.defects, [])
        XCTAssertEqual(ceiling.clean, true)
        XCTAssertEqual(ceiling.frameIndex, 12)
        XCTAssertEqual(ceiling.lowConfidence, true)
    }

    func testLowConfidenceRowsAreMarkedCheckAndCounted() {
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        r.applyLayout(PropertyLayout(counts: [.bedroom: 1]))
        var f = InspectionFinding(room: "Bedroom", item: "Ceiling", clean: true, undamaged: true, comment: "The ceiling appears clean.")
        f.lowConfidence = true
        f.defects = []
        r.apply([f])
        r.recordAIExtras([f])
        let ceiling = r.rooms[0].items.first { $0.name == "Ceiling" }!
        XCTAssertTrue(r.isCheck(ceiling))
        XCTAssertEqual(r.checkCount, 1)
        XCTAssertTrue(r.completenessLine.hasSuffix("· 1 marked check"))
        r.setCheck(false, item: ceiling.id)
        XCTAssertEqual(r.completenessLine, r.fillLine)
    }

    // MARK: Clean text

    func testCommentCleaning() {
        XCTAssertEqual(CommentCleaner.clean("There are two sliding doors, ."), "There are two sliding doors.")
        XCTAssertEqual(CommentCleaner.clean("Marks near the door , ,and chips ."), "Marks near the door, and chips.")
        XCTAssertEqual(CommentCleaner.clean("the carpet is clean.  the edges are intact and ."), "The carpet is clean. The edges are intact.")
        XCTAssertEqual(CommentCleaner.clean("I can see a crack in the tile (Photo 3)."), "A crack in the tile.")
        XCTAssertEqual(CommentCleaner.clean("Photo 2 shows a stain on the carpet"), "A stain on the carpet.")
        XCTAssertEqual(CommentCleaner.clean("Scuff mark near door", fullStop: false), "Scuff mark near door")
        XCTAssertEqual(CommentCleaner.limited("One. Two. Three. Four. Five."), "One. Two. Three. Four.")
        for text in ["Walls, .", "Floor and .", "Ceiling ,  ."] {
            XCTAssertFalse(CommentCleaner.clean(text).contains(", ."), text)
            XCTAssertFalse(CommentCleaner.clean(text).contains(" ."), text)
        }
    }

    // MARK: Example comments for the AI

    func testExamplesForEveryItemTypeAndStyleOnlyWording() {
        for key in ["walls", "blinds", "floor", "ceiling", "lights", "windows", "door", "cupboards", "benchtops", "oven", "sink",
                    "shower", "toilet", "basin", "vanity", "mirror", "towelRails", "exhaust"] {
            XCTAssertFalse(ReferenceLibrary.examples(forKey: key, extra: []).isEmpty, key)
        }
        XCTAssertTrue(ReferenceLibrary.builtIn.allSatisfy { (2...4).contains(CommentCleaner.sentences($0.comment).count) || $0.comment.count < 120 })
        // Every built-in example's ticks agree with what it says.
        for e in ReferenceLibrary.builtIn {
            let f = InspectionFinding(room: "", item: e.item, clean: e.clean, undamaged: e.undamaged, working: e.working, comment: e.comment)
            XCTAssertTrue(TickConsistency.agrees(f), e.comment)
        }
        let block = ReferenceLibrary.promptBlock(items: ["Walls", "Floor/Tiles", "Blinds/Curtains", "Ceiling"], extra: [])
        XCTAssertTrue(block.contains("STYLE AND LENGTH ONLY"))
        XCTAssertTrue(block.contains("Never copy their facts"))
        XCTAssertTrue(block.contains("The roller blind shows slight surface marks"))
        XCTAssertEqual(block.components(separatedBy: "\n- Walls:").count - 1, 2, "two examples for walls")
    }

    func testMoreExamplesCanBeAddedAsJSON() {
        let json = #"{"examples": [{"item": "skirting", "comment": "The skirting boards are painted white and intact."}, {"item": "", "comment": "x"}]}"#
        let added = ReferenceLibrary.load(Data(json.utf8))
        XCTAssertEqual(added.count, 1)
        XCTAssertEqual(ReferenceLibrary.examples(forKey: "skirting", extra: added).first?.comment, "The skirting boards are painted white and intact.")
        let list = #"[{"item": "walls", "comment": "Added walls example.", "clean": true}]"#
        XCTAssertEqual(ReferenceLibrary.examples(forKey: "walls", extra: ReferenceLibrary.load(Data(list.utf8))).first?.comment,
                       "Added walls example.", "added examples come first")
    }

    // MARK: Photos on every row

    func testEveryRowGetsAPhotoAndTheAreaItsShare() {
        // A minute in a bedroom: a still every 1.25 s, each a different view.
        var candidates: [PhotoCandidate] = []
        var aims: [Int: String] = [:]
        for k in 0..<50 {
            let q = FrameQuality(mean: 0.5, spread: 0.2, sharpness: 0.01, hash: UInt64(k) &* 0x9E3779B97F4A7C15)
            candidates.append(PhotoCandidate(index: k, time: Double(k) * 1.25, room: "Bedroom", quality: q))
            aims[k] = k % 5 == 0 ? "ceiling" : (k % 5 == 1 ? "floor" : "walls")
        }
        var planner = PhotoPlanner(frames: candidates)
        planner.window = 1.0
        let items = ReferenceAreas.items(for: .bedroom).map { ItemPhotoRequest(id: UUID(), key: $0.key) }
        var asked = items
        asked[2].asked = [4, 9, 14]
        let plan = planner.planItemPhotos(room: "Bedroom", items: asked, aims: aims)
        let total = plan.values.reduce(0) { $0 + $1.count }
        XCTAssertGreaterThanOrEqual(total, ItemPhotoQuota.minPerArea)
        XCTAssertLessThanOrEqual(total, ItemPhotoQuota.maxPerArea)
        // Walls, floor and ceiling get a photo by where the camera pointed; other rows only from the
        // AI's own picks (none here), never a guessed still with the wrong name on it.
        for item in asked where item.isSurface { XCTAssertFalse((plan[item.id] ?? []).isEmpty, "\(item.key) has a photo") }
        for item in asked where !item.isSurface { XCTAssertTrue((plan[item.id] ?? []).isEmpty, "\(item.key) isn't guessed") }
        XCTAssertTrue((plan[asked[2].id] ?? []).allSatisfy { planner.labelVerdicts[$0] != nil })
        let all = plan.values.flatMap { $0 }
        XCTAssertEqual(Set(all).count, all.count, "each still once")
        XCTAssertTrue(Set(plan[asked[2].id] ?? []).isSuperset(of: [4, 9, 14]), "the AI's own picks for the walls")
        let ceilingID = asked.first { $0.key == "ceiling" }!.id
        XCTAssertTrue((plan[ceilingID] ?? []).allSatisfy { aims[$0] == "ceiling" }, "ceiling photos are of the ceiling")
    }

    func testPhotoLabelsAndReferences() {
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        r.applyLayout(PropertyLayout(counts: [.kitchen: 1, .bedroom: 1]))
        let stamp = Date(timeIntervalSince1970: 1_800_000_000)
        func photo(_ n: Int) -> ReportPhoto {
            var p = ReportPhoto(fileName: "\(n).jpg", phase: .start)
            p.takenAt = stamp
            return p
        }
        r.rooms[0].items[0].photos = [photo(1)]               // Kitchen · Ceiling
        r.rooms[0].items[11].photos = [photo(2), photo(3)]    // Kitchen · Walls/Tiles
        r.rooms[1].items[2].photos = [photo(4)]               // Bedroom · Walls
        r.rooms[1].loosePhotos = [photo(5)]
        let images = r.areaImages
        XCTAssertEqual(images.map(\.label), ["Image 1: Ceiling", "Image 2: Walls/Tiles", "Image 3: Walls/Tiles",
                                             "Image 1: Walls", "Image 2: Marked during the walk-through"])
        XCTAssertEqual(images.map(\.area), ["Kitchen", "Kitchen", "Kitchen", "Bedroom", "Bedroom"])
        XCTAssertTrue(images.allSatisfy { $0.photo.takenAt == stamp })
        XCTAssertEqual(ConditionReport.referText([4, 3]), "Refer to image: 3 4")
        XCTAssertEqual(ConditionReport.referText([]), "")
    }

    func testPhotosAreCompressedToStayEmailable() {
        XCTAssertEqual(PhotoCompression.settings(photoCount: 100).side, 1200)
        XCTAssertEqual(PhotoCompression.settings(photoCount: 100).quality, 0.6)
        XCTAssertLessThan(PhotoCompression.settings(photoCount: 470).side, 1200)
        XCTAssertGreaterThanOrEqual(PhotoCompression.settings(photoCount: 2000).side, PhotoCompression.smallestSide)
        // A reference-sized report (about 470 photos, 137 pages) stays under 25 MB.
        XCTAssertLessThan(PhotoCompression.estimatedBytes(photoCount: 470, pages: 137), 25_000_000)
        XCTAssertEqual(PhotoCompression.sizeText(18_400_000), "about 18 MB")
    }
}
