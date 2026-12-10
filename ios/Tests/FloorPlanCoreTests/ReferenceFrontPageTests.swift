import XCTest
@testable import FloorPlanCore

/// The owner's reference reports, page 1 and the tables: tenants, lease dates, inspector and water
/// meter read from the report and kept on the property for the next report; the agency's heading;
/// image numbers through the whole report with "Refer to image" on the rows; and comments printed
/// only where there is something to note.
final class ReferenceFrontPageTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let address = "68 Clarendon Road, Peakhurst NSW 2210"

    // MARK: Page 1's details

    func testFrontDetailsAreReadFromTheReportAndOnlyTheBlankOnesAsked() {
        let blank = ConditionReport(kind: .ingoing, address: address, now: now)
        XCTAssertEqual(blank.frontDetails().missing(kind: .ingoing, commercial: false),
                       [.tenants, .leaseStart, .inspector, .waterMeterLocation, .waterMeterReading])
        XCTAssertEqual(FrontDetails.fields(kind: .periodic, commercial: false), [.tenants, .leaseStart, .leaseEnd, .rent, .inspector])
        XCTAssertTrue(FrontDetails.fields(kind: .outgoing, commercial: false).contains(.leaseEnd))

        var r = blank
        r.setTenants([TenantParty(name: "Hanna Margetson")])
        r.setFront(.leaseStart, "10/07/26")
        r.setFront(.waterMeterLocation, "Front garden, left of the driveway")
        r.setFront(.waterMeterReading, "732")
        let f = r.frontDetails(inspector: "Josiah Montoya")
        XCTAssertEqual(f.tenants, ["Hanna Margetson"])
        XCTAssertEqual(f.leaseStart, "10/07/26")
        XCTAssertEqual(f.inspector, "Josiah Montoya", "the inspector in the app's settings when none was typed")
        XCTAssertEqual(f.waterMeterLocation, "Front garden, left of the driveway")
        XCTAssertEqual(f.waterMeterReading, "732")
        XCTAssertFalse(f.inspectionDate.isEmpty)
        XCTAssertEqual(f.missing(kind: .ingoing, commercial: false), [])
        // A name typed on the report wins over the settings.
        r.setFront(.inspector, "Kim Lee")
        XCTAssertEqual(r.frontDetails(inspector: "Josiah Montoya").inspector, "Kim Lee")
        XCTAssertEqual(FrontDetails.names("Hanna Margetson; Salim El Saouda"), ["Hanna Margetson", "Salim El Saouda"])
    }

    func testARoutineReportReadsAndWritesItsTenancyBox() {
        var r = ConditionReport(kind: .periodic, address: address, now: now)
        var data = r.routineData
        data.tenantNames = "Hanna Margetson, Salim El Saouda"
        data.tenancyStart = "10/07/2026"
        data.tenancyEnd = "09/07/2027"
        r.routine = data
        r.setFront(.rent, "$870.00 per week")
        let f = r.frontDetails()
        XCTAssertEqual(f.tenants, ["Hanna Margetson", "Salim El Saouda"])
        XCTAssertEqual(f.leaseStart, "10/07/2026")
        XCTAssertEqual(f.leaseEnd, "09/07/2027")
        XCTAssertEqual(f.rent, "$870.00 per week")
        XCTAssertEqual(r.routineData.rentAmount, "$870.00 per week", "the routine report's own box too")
    }

    func testDetailsAreKeptOnThePropertyAndReusedByTheNextReport() {
        var ingoing = ConditionReport(kind: .ingoing, address: address, now: now)
        ingoing.setTenants([TenantParty(name: "Hanna Margetson")])
        ingoing.setFront(.leaseStart, "10/07/26")
        ingoing.setFront(.waterMeterLocation, "Front garden, left of the driveway")
        guard let property = PropertyLinker.link(existing: [], reports: [LinkableReport(ingoing)], now: now).first else {
            return XCTFail("a property")
        }
        XCTAssertEqual(property.waterMeterLocation, "Front garden, left of the driveway")
        XCTAssertEqual(property.currentTenancy?.start, "10/07/26", "an ingoing report's lease start goes on the tenancy")
        XCTAssertEqual(property.currentTenancy?.tenants, ["Hanna Margetson"])

        // The routine inspection months later starts with all of it.
        let fill = RepeatVisit.prefill(address: address, kind: .periodic, property: property, reports: [ingoing], rememberedLayout: nil)
        XCTAssertEqual(fill.waterMeterLocation, "Front garden, left of the driveway")
        XCTAssertEqual(fill.tenancyStart, "10/07/26")
        var next = ConditionReport(kind: .periodic, address: address, now: now.addingTimeInterval(90 * 86_400))
        next.applyPrefill(fill)
        XCTAssertEqual(next.frontDetails().tenants, ["Hanna Margetson"])
        XCTAssertEqual(next.frontDetails().leaseStart, "10/07/26")
        XCTAssertEqual(next.edgeData.waterMeterLocation, "Front garden, left of the driveway")

        // A new tenancy: the meter stays where it is, the old tenants don't carry over.
        let fresh = RepeatVisit.prefill(address: address, kind: .ingoing, property: property, reports: [ingoing], rememberedLayout: nil)
        XCTAssertEqual(fresh.waterMeterLocation, "Front garden, left of the driveway")
        XCTAssertTrue(fresh.tenants.isEmpty)
        XCTAssertEqual(fresh.tenancyStart, "")
    }

    // MARK: The agency's heading

    func testTheAgencyHeadingLines() {
        let a = AgencyDetails(name: "Ausrealty", officeAddress: "166 Belmore Road, Riverwood NSW 2210", phone: "02 9011 6888",
                              inspector: "Josiah Montoya")
        XCTAssertEqual(a.addressLines, ["166 Belmore Road", "Riverwood NSW 2210"])
        XCTAssertEqual(a.headingLines, ["166 Belmore Road", "Riverwood NSW 2210", "T: 02 9011 6888", "Inspector: Josiah Montoya"])
        XCTAssertEqual(AgencyDetails(officeAddress: "166 Belmore Road\nRiverwood NSW 2210").addressLines, ["166 Belmore Road", "Riverwood NSW 2210"])
        XCTAssertEqual(AgencyDetails(officeAddress: "166 Belmore Road, Riverwood, NSW, 2210").addressLines, ["166 Belmore Road", "Riverwood NSW 2210"])
        XCTAssertTrue(AgencyDetails().isEmpty)
        XCTAssertEqual(ReportHeading.title(kind: .ingoing, commercial: false), "INGOING CONDITION REPORT")
        XCTAssertEqual(ReportHeading.title(kind: .outgoing, commercial: false), "OUTGOING CONDITION REPORT")
        XCTAssertEqual(ReportHeading.title(kind: .periodic, commercial: false), "ROUTINE INSPECTION REPORT")
    }

    // MARK: Image numbers and "Refer to image"

    func testImagesAreNumberedThroughTheReportAndRowsReferToThem() {
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        r.applyLayout(PropertyLayout(counts: [.kitchen: 1, .bedroom: 1]))
        func photo(_ n: Int) -> ReportPhoto { ReportPhoto(fileName: "\(n).jpg", phase: .start) }
        var unchecked = photo(3)
        unchecked.labelCheck = LabelVerdict.unsure.rawValue
        r.rooms[0].items[0].photos = [photo(1)]                 // Kitchen · Ceiling
        r.rooms[0].items[11].photos = [photo(2), unchecked]     // Kitchen · Walls/Tiles
        r.rooms[1].items[2].photos = [photo(4)]                 // Bedroom · Walls
        r.rooms[1].loosePhotos = [photo(5)]
        let images = r.numberedImages
        XCTAssertEqual(images.map(\.number), [1, 2, 3, 4, 5], "numbered through the report, not from 1 in each area")
        XCTAssertEqual(images.map(\.label), ["Image 1: Ceiling", "Image 2: Walls/Tiles", "Image 3", "Image 4: Walls",
                                             "Image 5: Marked during the walk-through"])
        let walls = r.rooms[0].items[11].id
        XCTAssertEqual(r.imageReferences[walls]?[.start], [2], "a photo whose name wasn't checked isn't referred to")
        XCTAssertEqual(r.referText(row: r.rooms[1].items[2].id, phase: .start), "Refer to image: 4")
        XCTAssertEqual(r.referText(row: r.rooms[0].items[0].id, phase: .end), "")
        // The per-area numbers are still there for the app's own lists.
        XCTAssertEqual(r.areaImages.map(\.number), [1, 2, 3, 1, 2])
    }

    // MARK: Comments only where there is something to note

    func testACommentIsPrintedOnlyWhenThereIsSomethingToNote() {
        let plain = ItemState(clean: .yes, undamaged: .yes, comment: "The floor appears clean and in good condition with no visible damage or staining.")
        XCTAssertFalse(CommentRule.isNoteworthy(plain))
        XCTAssertEqual(CommentRule.printed(plain), "")
        XCTAssertFalse(CommentRule.isNoteworthy(ItemState(clean: .yes, undamaged: .yes, comment: "The blinds are clean and intact.")))
        XCTAssertTrue(CommentRule.isNoteworthy(ItemState(clean: .yes, undamaged: .yes,
                                                         comment: "There are 2 ceiling light fittings visible, both fitted with illuminated globes.")),
                      "a count worth recording")
        XCTAssertTrue(CommentRule.isNoteworthy(ItemState(clean: .yes, undamaged: .yes, comment: "Scuff marks low on the wall by the door.")),
                      "a defect")
        XCTAssertTrue(CommentRule.isNoteworthy(ItemState(clean: .no, undamaged: .yes)), "an N tick")
        XCTAssertTrue(CommentRule.isNoteworthy(ItemState(clean: .yes, undamaged: .yes, comment: "Freshly painted.")))
        XCTAssertFalse(CommentRule.isNoteworthy(ItemState()))
        let worth = ItemState(clean: .yes, undamaged: .no, comment: "Chipped paint on the door frame.")
        XCTAssertEqual(CommentRule.printed(worth), "Chipped paint on the door frame.")
    }

    // MARK: The web report

    func testTheWebReportCarriesPageOneAndTheImageNumbers() {
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        r.applyLayout(PropertyLayout(counts: [.kitchen: 1, .bedroom: 1]))
        r.setTenants([TenantParty(name: "Hanna Margetson")])
        r.setFront(.leaseStart, "10/07/26")
        r.setFront(.waterMeterLocation, "Front garden")
        r.rooms[0].items[0].photos = [ReportPhoto(fileName: "1.jpg", phase: .start)]
        r.rooms[0].items[11].photos = [ReportPhoto(fileName: "2.jpg", phase: .start), ReportPhoto(fileName: "3.jpg", phase: .start)]
        let e = InspectionExport.make(report: r, property: nil, changes: [])
        XCTAssertEqual(e.report.front?.leaseStart, "10/07/26")
        XCTAssertEqual(e.report.front?.waterMeterLocation, "Front garden")
        XCTAssertEqual(e.photos.compactMap(\.number).sorted(), [1, 2, 3])
        let html = ReportWebPage.html(e) { _ in "data:image/jpeg;base64,AAAA" }
        XCTAssertTrue(html.contains("Refer to image: 2 3"))
        XCTAssertTrue(html.contains("Image 1: "))
        XCTAssertTrue(html.contains("Water meter location"))
        XCTAssertTrue(html.contains("Hanna Margetson"))
    }

    // MARK: The routine report

    func testRoutineAreasCarryTheirTicksAndOverall() {
        var r = ConditionReport(kind: .periodic, address: address, now: now)
        let b = r.rooms.firstIndex { $0.name == "Bathroom" }!
        r.rooms[b].items[0].start = ItemState(clean: .yes, undamaged: .no, comment: "Cracked tile")
        let bathroom = r.routineAreas().first { $0.kind == .bathroom }
        XCTAssertEqual(bathroom?.clean, .yes)
        XCTAssertEqual(bathroom?.undamaged, .no)
        XCTAssertEqual(bathroom?.overall, "Requires attention")
        XCTAssertEqual(RoutineAreaView.tick([.yes, .unset, .yes]), .yes)
        XCTAssertEqual(RoutineAreaView.tick([.yes, .no]), .no)
        XCTAssertEqual(RoutineAreaView.tick([]), .unset)
        XCTAssertEqual(FrontDetails.longDate("10/07/2026"), "Friday 10/07/2026")
        XCTAssertEqual(FrontDetails.longDate("10/07/26"), "Friday 10/07/2026")
        XCTAssertEqual(FrontDetails.longDate("Not known"), "Not known")
    }
}
