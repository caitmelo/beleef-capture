import XCTest
@testable import FloorPlanCore

final class ComparisonKeysTests: XCTestCase {
    func testBedroomNamesShareAKey() {
        XCTAssertEqual(ComparisonKeys.areaKey("Bedroom 2"), "bedroom-2")
        XCTAssertEqual(ComparisonKeys.areaKey("Bed 2"), "bedroom-2")
        XCTAssertEqual(ComparisonKeys.areaKey("Second bedroom"), "bedroom-2")
        XCTAssertEqual(ComparisonKeys.areaKey("bedroom two"), "bedroom-2")
        XCTAssertEqual(ComparisonKeys.areaKey("Bed2"), "bedroom-2")
        XCTAssertEqual(ComparisonKeys.areaKey("Master bedroom"), "bedroom-1")
        XCTAssertEqual(ComparisonKeys.areaKey("Bedroom 1"), "bedroom-1")
    }

    func testOtherRooms() {
        XCTAssertEqual(ComparisonKeys.areaKey("Lounge room"), ComparisonKeys.areaKey("Living room"))
        XCTAssertEqual(ComparisonKeys.areaKey("Kitchen"), "kitchen-1")
        XCTAssertEqual(ComparisonKeys.areaKey("Bathroom 2"), "bathroom-2")
        XCTAssertNotEqual(ComparisonKeys.areaKey("Ensuite"), ComparisonKeys.areaKey("Bathroom"))
        XCTAssertTrue(ComparisonKeys.areaKey("Wine cellar").hasPrefix("other-"))
        // The layout's own key for an area is the comparison's key.
        XCTAssertEqual(ComparisonKeys.areaKey("Bedroom 3"), ReportRoom.key(forName: "Bedroom 3"))
    }

    func testRepeatedKindsStayUnique() {
        let names = ["General", "Security / safety", "Kitchen"]
        let keys = ComparisonKeys.areaKeys(names)
        XCTAssertEqual(keys[0], ComparisonKeys.areaKey("General"))
        XCTAssertEqual(Set(keys).count, 3)
        // Same names give the same keys every time.
        XCTAssertEqual(keys, ComparisonKeys.areaKeys(names))
    }

    func testItemKeys() {
        XCTAssertEqual(ComparisonKeys.itemKey("walls/picture hooks"), "walls")
        XCTAssertEqual(ComparisonKeys.itemKey("Walls"), "walls")
        XCTAssertEqual(ComparisonKeys.itemKey("walls/tiles"), "walls")
        XCTAssertEqual(ComparisonKeys.itemKey("floor coverings"), "floor")
        XCTAssertEqual(ComparisonKeys.itemKey("floor tiles/floor coverings"), "floor")
        XCTAssertEqual(ComparisonKeys.itemKey("built-in wardrobe/shelves"), "robes")
        XCTAssertEqual(ComparisonKeys.itemKey("toilet roll holder"), "toiletRoll")
        XCTAssertEqual(ComparisonKeys.itemKeys(["other", "other"]).count, 2)
        XCTAssertEqual(Set(ComparisonKeys.itemKeys(["other", "other"])).count, 2)
    }

    func testStoredKeysWin() {
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        r.rooms[0].areaKey = "entranceHall-1"
        r.rooms[0].items[0].key = "frontDoor"
        XCTAssertEqual(r.areaKeysByRoom[r.rooms[0].id], "entranceHall-1")
        XCTAssertEqual(r.itemKeysByItem(in: r.rooms[0])[r.rooms[0].items[0].id], "frontDoor")
    }

    func testEveryTemplateRoomHasUniqueKeys() {
        let r = ConditionReport(kind: .ingoing, address: "1 Test St")
        XCTAssertEqual(Set(r.areaKeysByRoom.values).count, r.rooms.count)
        for room in r.rooms {
            XCTAssertEqual(Set(r.itemKeysByItem(in: room).values).count, room.items.count, room.name)
        }
    }
}

final class PropertyLinkTests: XCTestCase {
    let day: TimeInterval = 86_400

    func testReportsLinkByNormalisedAddress() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let ingoing = LinkableReport(id: UUID(), kind: .ingoing, address: "Unit 3/14 Short Street, Waterloo NSW 2017", date: t0,
                                     tenants: ["Sam Lee"], rent: "$650 pw")
        let p1 = LinkableReport(id: UUID(), kind: .periodic, address: "3/14 short st waterloo", date: t0 + 90 * day)
        let p2 = LinkableReport(id: UUID(), kind: .periodic, address: "3/14 Short St, Waterloo", date: t0 + 180 * day)
        let out = LinkableReport(id: UUID(), kind: .outgoing, address: "3/14 Short Street Waterloo", date: t0 + 365 * day, comparedWith: ingoing.id)
        let other = LinkableReport(id: UUID(), kind: .ingoing, address: "4/14 Short Street Waterloo", date: t0)
        let plan = LinkablePlan(id: UUID(), address: "3/14 Short Street, Waterloo")
        let props = PropertyLinker.link(existing: [], reports: [p2, out, ingoing, other, p1], plans: [plan])
        XCTAssertEqual(props.count, 2)
        let home = props.first { $0.addressKey == ConditionReport.addressKey("3/14 short st waterloo") }!
        XCTAssertEqual(home.inspections.map(\.label), ["Ingoing", "Periodic 1", "Periodic 2", "Outgoing"])
        XCTAssertEqual(home.tenancies.count, 1)
        XCTAssertEqual(home.tenancies[0].id, ingoing.id)
        XCTAssertEqual(home.tenancies[0].tenants, ["Sam Lee"])
        XCTAssertEqual(home.tenancies[0].outgoingReportID, out.id)
        XCTAssertEqual(home.floorPlanIDs, [plan.id])
    }

    func testEditsSurviveRelinkingAndNewTenancyStarts() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let a = LinkableReport(id: UUID(), kind: .ingoing, address: "1 Test St", date: t0)
        let b = LinkableReport(id: UUID(), kind: .outgoing, address: "1 Test St", date: t0 + 300 * day)
        var props = PropertyLinker.link(existing: [], reports: [a, b])
        props[0].beleefPropertyID = "BEL-42"
        props[0].tenancies[0].rent = "$700 pw"
        props[0].tenancies[0].editedByHand = true
        let c = LinkableReport(id: UUID(), kind: .ingoing, address: "1 Test Street", date: t0 + 320 * day)
        let d = LinkableReport(id: UUID(), kind: .periodic, address: "1 Test St", date: t0 + 400 * day)
        props = PropertyLinker.link(existing: props, reports: [a, b, c, d])
        XCTAssertEqual(props.count, 1)
        XCTAssertEqual(props[0].beleefPropertyID, "BEL-42")
        XCTAssertEqual(props[0].tenancies.count, 2)
        XCTAssertEqual(props[0].tenancies[0].rent, "$700 pw")
        XCTAssertEqual(props[0].inspections.last?.label, "Periodic 1")
        XCTAssertEqual(props[0].inspections.last?.tenancyID, c.id)
    }

    func testPeriodicWithoutIngoingStartsATenancy() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let p = LinkableReport(id: UUID(), kind: .periodic, address: "9 Elm Rd", date: t0)
        let props = PropertyLinker.link(existing: [], reports: [p])
        XCTAssertEqual(props[0].tenancies.count, 1)
        XCTAssertNil(props[0].tenancies[0].ingoingReportID)
        XCTAssertEqual(props[0].inspections[0].label, "Periodic 1")
    }

    func testRecordRoundTripsAsJSON() throws {
        var p = PropertyRecord(address: "1 Test St")
        p.inspections = [InspectionEntry(reportID: UUID(), kind: .ingoing, date: Date(timeIntervalSince1970: 0))]
        let data = try JSONEncoder().encode([p])
        XCTAssertEqual(try JSONDecoder().decode([PropertyRecord].self, from: data), [p])
    }
}

enum ComparisonFixtures {
    /// An ingoing report and an outgoing one made from it, with a wall damaged in bedroom 2.
    static func pair() -> (ConditionReport, ConditionReport) {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var ingoing = ConditionReport(kind: .ingoing, address: "1 Test St", now: t0)
        for r in ingoing.rooms.indices {
            for i in ingoing.rooms[r].items.indices {
                ingoing.rooms[r].items[i].start = ItemState(clean: .yes, undamaged: .yes, working: .yes, comment: "Clean, no damage")
            }
        }
        let b2 = ingoing.rooms.firstIndex { $0.name == "Bedroom 2" }!
        ingoing.rooms[b2].items[0].photos = [ReportPhoto(fileName: "in-wall.jpg", phase: .start)]
        var outgoing = ConditionReport.outgoing(from: ingoing, now: t0 + 365 * 86_400)
        for r in outgoing.rooms.indices {
            for i in outgoing.rooms[r].items.indices {
                outgoing.rooms[r].items[i].end = ItemState(clean: .yes, undamaged: .yes, working: .yes)
            }
        }
        outgoing.rooms[b2].items[0].end = ItemState(clean: .yes, undamaged: .no, working: .yes, comment: "Large scratch and hole beside the bed")
        outgoing.rooms[b2].items[0].photos.append(ReportPhoto(fileName: "out-wall.jpg", phase: .end))
        return (ingoing, outgoing)
    }
}

final class ComparisonRuleTests: XCTestCase {
    func testDefectTermsRespectNegation() {
        XCTAssertEqual(Comparison.terms(in: "Clean, no marks, scuffs or holes").damage, [])
        XCTAssertEqual(Comparison.terms(in: "Clean, no marks, scuffs or holes").cleaning, [])
        XCTAssertEqual(Comparison.terms(in: "No visible damage").damage, [])
        XCTAssertEqual(Comparison.terms(in: "Scratches on the door and a small dent").damage, ["scratch", "dent"])
        XCTAssertEqual(Comparison.terms(in: "No damage. Grease on the rangehood").cleaning, ["grease"])
        XCTAssertEqual(Comparison.terms(in: "Not damaged but chipped tile").damage, ["chip"])
    }

    func testTickFromYesToNoIsNewDamage() {
        let before = ItemState(clean: .yes, undamaged: .yes, working: .yes, comment: "Good condition")
        let after = ItemState(clean: .yes, undamaged: .no, working: .yes, comment: "Hole in wall near door")
        let found = Comparison.itemChange(before: before, after: after)
        XCTAssertEqual(found?.kind, .newDamage)
        XCTAssertEqual(found?.terms, ["hole"])
    }

    func testDamageAlreadyThereIsNotNew() {
        let before = ItemState(clean: .yes, undamaged: .no, comment: "Scratch on benchtop")
        let after = ItemState(clean: .yes, undamaged: .no, comment: "Scratch on benchtop")
        XCTAssertNil(Comparison.itemChange(before: before, after: after))
    }

    func testNewWordsInTheCommentCountEvenWithoutTicks() {
        let before = ItemState(clean: .yes, undamaged: .no, comment: "Scratch on benchtop")
        let after = ItemState(clean: .yes, undamaged: .no, comment: "Scratch on benchtop, new burn mark near the cooktop")
        XCTAssertEqual(Comparison.itemChange(before: before, after: after)?.kind, .newDamage)
        XCTAssertEqual(Comparison.itemChange(before: before, after: after)?.terms, ["burn"])
    }

    func testCleaningRepairedAndNotInspected() {
        let good = ItemState(clean: .yes, undamaged: .yes)
        XCTAssertEqual(Comparison.itemChange(before: good, after: ItemState(clean: .no, undamaged: .yes, comment: "Dusty"))?.kind, .cleaning)
        XCTAssertEqual(Comparison.itemChange(before: ItemState(clean: .yes, undamaged: .no), after: good)?.kind, .repaired)
        XCTAssertEqual(Comparison.itemChange(before: good, after: ItemState(), afterNotInspected: true)?.kind, .notInspected)
        XCTAssertNil(Comparison.itemChange(before: good, after: good))
        XCTAssertEqual(Comparison.itemChange(before: good, after: ItemState(clean: .yes, undamaged: .yes, working: .no))?.kind, .notWorking)
    }

    func testOutgoingAgainstIngoingItemByItem() {
        let (ingoing, outgoing) = ComparisonFixtures.pair()
        let changes = Comparison.compare(ingoing, outgoing)
        XCTAssertEqual(changes.count, 1)
        let c = changes[0]
        XCTAssertEqual(c.areaKey, "bedroom-2")
        XCTAssertEqual(c.itemKey, "walls")
        XCTAssertEqual(c.kind, .newDamage)
        XCTAssertEqual(c.terms, ["scratch", "hole"])
        XCTAssertEqual(c.before?.photos.map(\.fileName), ["in-wall.jpg"])
        XCTAssertEqual(c.after.photos.map(\.fileName), ["out-wall.jpg"])
        XCTAssertEqual(c.before?.point.reportID, ingoing.id)
        XCTAssertEqual(c.after.point.reportID, outgoing.id)
        XCTAssertEqual(c.before?.undamaged, .yes)
        // The same pair compared again gives the same id.
        XCTAssertEqual(Comparison.compare(ingoing, outgoing)[0].id, c.id)
    }

    func testOutgoingOnItsOwnUsesItsStartColumns() {
        let (_, outgoing) = ComparisonFixtures.pair()
        let changes = Comparison.compare(nil, outgoing)
        XCTAssertEqual(changes.map(\.itemKey), ["walls"])
    }

    func testRenamedRoomsStillMatch() {
        var (ingoing, outgoing) = ComparisonFixtures.pair()
        let b2 = outgoing.rooms.firstIndex { $0.name == "Bedroom 2" }!
        outgoing.rooms[b2].name = "Bed 2"
        outgoing.rooms[b2].items[0].name = "Walls"
        ingoing.rooms[b2].id = UUID()
        let changes = Comparison.compare(ingoing, outgoing)
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes[0].before?.comment, "Clean, no damage")
    }

    func testPeriodicFirstSeenIsTraced() {
        let (ingoing, outgoing) = ComparisonFixtures.pair()
        let t0 = ingoing.createdAt
        var p1 = ConditionReport(kind: .periodic, address: "1 Test St", now: t0 + 90 * 86_400)
        var p2 = ConditionReport(kind: .periodic, address: "1 Test St", now: t0 + 180 * 86_400)
        for r in p1.rooms.indices {
            for i in p1.rooms[r].items.indices {
                p1.rooms[r].items[i].start = ItemState(clean: .yes, undamaged: .yes, working: .yes)
                p2.rooms[r].items[i].start = ItemState(clean: .yes, undamaged: .yes, working: .yes)
            }
        }
        let b2 = p2.rooms.firstIndex { $0.name == "Bedroom 2" }!
        p2.rooms[b2].items[0].start = ItemState(clean: .yes, undamaged: .no, working: .yes, comment: "Scratch on the wall")
        let points = [
            (InspectionPoint(reportID: ingoing.id, kind: .ingoing, label: "Ingoing", date: ingoing.createdAt), ingoing),
            (InspectionPoint(reportID: p1.id, kind: .periodic, label: "Periodic 1", date: p1.createdAt), p1),
            (InspectionPoint(reportID: p2.id, kind: .periodic, label: "Periodic 2", date: p2.createdAt), p2),
            (InspectionPoint(reportID: outgoing.id, kind: .outgoing, label: "Outgoing", date: outgoing.createdAt), outgoing),
        ].map { (point: $0.0, report: $0.1) }
        let t = Comparison.timeline(points)
        XCTAssertEqual(t.steps.count, 3)
        XCTAssertEqual(t.steps[0].changes.count, 0, "nothing changed between ingoing and periodic 1")
        XCTAssertEqual(t.steps[1].changes.first?.areaKey, "area-bedrooms")
        XCTAssertEqual(t.steps[2].from.label, "Ingoing", "the outgoing is compared with the ingoing")
        XCTAssertEqual(t.findings.count, 1)
        let f = t.findings[0]
        XCTAssertEqual(f.from?.label, "Periodic 1")
        XCTAssertEqual(f.to.label, "Periodic 2")
        XCTAssertEqual(f.firstSeen?.point.label, "Periodic 2")
        XCTAssertEqual(f.betweenText(Comparison.dateText).hasPrefix("Between Periodic 1"), true)
    }

    func testNotSeenAtAnyVisitHappenedAfterTheLast() {
        let (ingoing, outgoing) = ComparisonFixtures.pair()
        var p1 = ConditionReport(kind: .periodic, address: "1 Test St", now: ingoing.createdAt + 90 * 86_400)
        for r in p1.rooms.indices { for i in p1.rooms[r].items.indices { p1.rooms[r].items[i].start = ItemState(clean: .yes, undamaged: .yes) } }
        let t = Comparison.timeline([
            (point: InspectionPoint(reportID: ingoing.id, kind: .ingoing, label: "Ingoing", date: ingoing.createdAt), report: ingoing),
            (point: InspectionPoint(reportID: p1.id, kind: .periodic, label: "Periodic 1", date: p1.createdAt), report: p1),
            (point: InspectionPoint(reportID: outgoing.id, kind: .outgoing, label: "Outgoing", date: outgoing.createdAt), report: outgoing),
        ])
        XCTAssertEqual(t.findings.count, 1)
        XCTAssertEqual(t.findings[0].from?.label, "Periodic 1")
        XCTAssertEqual(t.findings[0].to.label, "Outgoing")
        XCTAssertNil(t.findings[0].firstSeen)
    }

    func testAIVerdictsAreLaidOver() {
        let (ingoing, outgoing) = ComparisonFixtures.pair()
        let changes = Comparison.compare(ingoing, outgoing)
        XCTAssertEqual(Comparison.needsJudging(changes).count, 1)
        let judged = Comparison.applying([changes[0].id: ChangeVerdict(call: .same, reason: "Same mark in both photos")], to: changes)
        XCTAssertEqual(judged[0].kind, .preExisting)
        XCTAssertEqual(judged[0].decidedBy, "ai")
        XCTAssertFalse(ChangeFilter.newDamage.matches(judged[0].kind))
        let unsure = Comparison.applying([changes[0].id: ChangeVerdict(call: .unclear, reason: "")], to: changes)
        XCTAssertEqual(unsure, changes)
    }
}

final class ReportWebPageTests: XCTestCase {
    func makeExport() -> InspectionExport {
        let (ingoing, outgoing) = ComparisonFixtures.pair()
        var withGrease = outgoing
        let k = withGrease.rooms.firstIndex { $0.name == "Kitchen" }!
        withGrease.rooms[k].items[0].end = ItemState(clean: .no, undamaged: .yes, comment: "Grease <splatter> & marks")
        let changes = Comparison.compare(ingoing, withGrease)
        var property = PropertyRecord(address: "1 Test St")
        property.inspections = [InspectionEntry(reportID: ingoing.id, kind: .ingoing, date: ingoing.createdAt),
                                InspectionEntry(reportID: outgoing.id, kind: .outgoing, date: outgoing.createdAt)]
        return InspectionExport.make(report: withGrease, property: property, changes: changes, now: Date(timeIntervalSince1970: 0))
    }

    func testSearchIndexFindsRoomsAndDefects() {
        let e = makeExport()
        let index = ReportWebPage.searchIndex(e)
        XCTAssertTrue(index.contains { $0.tab == "report" && $0.text.contains("kitchen") })
        XCTAssertTrue(index.contains { $0.tab == "report" && $0.text.contains("scratch") && $0.area == "Bedroom 2" })
        XCTAssertTrue(index.contains { $0.tab == "changes" && $0.text.contains("scratch") && $0.text.contains("new damage") })
        XCTAssertTrue(index.contains { $0.tab == "changes" && $0.text.contains("grease") })
        // "walls/picture hooks" is found by "walls".
        XCTAssertTrue(index.contains { $0.text.contains("walls picture hooks") })
        XCTAssertEqual(Set(index.map(\.id)).count, index.count)
    }

    func testPageIsSelfContainedAndEscaped() {
        let e = makeExport()
        let html = ReportWebPage.html(e) { _ in "data:image/jpeg;base64,AAAA" }
        XCTAssertTrue(html.hasPrefix("<!DOCTYPE html>"))
        XCTAssertTrue(html.contains("id=\"q\""))
        XCTAssertTrue(html.contains("data-tab=\"changes\""))
        XCTAssertTrue(html.contains("Grease &lt;splatter&gt; &amp; marks"))
        XCTAssertFalse(html.contains("<splatter>"))
        XCTAssertFalse(html.contains("src=\"http"))
        XCTAssertFalse(html.contains("<link "))
        // Each element the index names is on the page.
        for entry in ReportWebPage.searchIndex(e) { XCTAssertTrue(html.contains("id=\"\(entry.id)\""), entry.id) }
        // The structured export inside it can be read back.
        let start = html.range(of: "<script type=\"application/json\" id=\"beleef-data\">")!.upperBound
        let end = html.range(of: "</script>", range: start..<html.endIndex)!.lowerBound
        let json = String(html[start..<end]).replacingOccurrences(of: "<\\/", with: "</")
        let back = try? InspectionExport.decoder.decode(InspectionExport.self, from: Data(json.utf8))
        XCTAssertEqual(back?.schemaVersion, InspectionExport.version)
        XCTAssertEqual(back?.report.areas.first { $0.key == "bedroom-2" }?.items.first?.key, "walls")
    }

    func testExportPhotosAreListedOnceWithPaths() {
        let e = makeExport()
        let files = e.photos.map(\.path)
        XCTAssertEqual(Set(files).count, files.count)
        XCTAssertTrue(e.photos.contains { $0.fileName == "out-wall.jpg" && $0.areaKey == "bedroom-2" && $0.itemKey == "walls" })
        XCTAssertTrue(files.allSatisfy { $0.hasPrefix("photos/") })
    }
}
