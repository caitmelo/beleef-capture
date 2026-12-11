import XCTest
@testable import FloorPlanCore

final class IngoingFromPDFTests: XCTestCase {
    func testPagesAreBatchedUnderTheLimit() {
        XCTAssertEqual(IngoingPDF.batches([10, 10, 10], maxChars: 25), [0..<2, 2..<3])
        XCTAssertEqual(IngoingPDF.batches([100, 5, 5], maxChars: 25), [0..<1, 1..<3])
        XCTAssertEqual(IngoingPDF.batches([], maxChars: 25), [])
        // Three hundred pages of about 2,000 characters each go in a few dozen requests, every page once.
        let many = IngoingPDF.batches(Array(repeating: 2000, count: 300))
        XCTAssertEqual(many.reduce(0) { $0 + $1.count }, 300)
        XCTAssertTrue(many.allSatisfy { $0.count * 2000 <= IngoingPDF.batchChars })
    }

    func testThePromptMarksEachPage() {
        let text = IngoingPDF.prompt(pages: [(number: 3, text: "Kitchen\nWalls Y Y"), (number: 4, text: "Bedroom 1")])
        XCTAssertTrue(text.contains("=== Page 3 ===\nKitchen\nWalls Y Y"))
        XCTAssertTrue(text.contains("=== Page 4 ===\nBedroom 1"))
    }

    func testAnswersAreRead() {
        XCTAssertEqual(IngoingPDF.tri("Y"), .yes)
        XCTAssertEqual(IngoingPDF.tri(" yes "), .yes)
        XCTAssertEqual(IngoingPDF.tri("✓"), .yes)
        XCTAssertEqual(IngoingPDF.tri("N"), .no)
        XCTAssertEqual(IngoingPDF.tri("x"), .no)
        XCTAssertEqual(IngoingPDF.tri("N/A"), .notApplicable)
        XCTAssertEqual(IngoingPDF.tri(""), .unset)
        XCTAssertEqual(IngoingPDF.tri(nil), .unset)
        XCTAssertEqual(IngoingPDF.tri(true), .yes)
    }

    func testReplyBecomesRooms() {
        let reply = """
        Here is the data:
        ```json
        {"date": "2024-02-03", "rooms": [
          {"name": "Kitchen", "page": "4", "rows": [
            {"item": "Walls", "clean": "Y", "undamaged": "N", "working": "", "comment": "Scuff near door"},
            {"item": "Oven", "clean": "Y", "undamaged": "Y", "working": "Y", "comment": ""},
            {"item": "", "clean": "Y"}
          ]},
          {"name": "  ", "rows": []}
        ]}
        ```
        """
        let parsed = IngoingPDF.parseReply(reply)
        XCTAssertEqual(parsed.rooms.count, 1)
        XCTAssertEqual(parsed.rooms[0].name, "Kitchen")
        XCTAssertEqual(parsed.rooms[0].page, 4)
        XCTAssertEqual(parsed.rooms[0].rows, [
            PDFRow(item: "Walls", clean: .yes, undamaged: .no, working: .unset, comment: "Scuff near door"),
            PDFRow(item: "Oven", clean: .yes, undamaged: .yes, working: .yes),
        ])
        let date = try? XCTUnwrap(parsed.date)
        XCTAssertEqual(date.map(Comparison.dateText), "3 Feb 2024")
        XCTAssertTrue(IngoingPDF.parseReply("Sorry, I can't read that.").rooms.isEmpty)
    }

    func testDatesInAustralianOrder() {
        XCTAssertEqual(IngoingPDF.parseDate("3/02/2024").map(Comparison.dateText), "3 Feb 2024")
        XCTAssertEqual(IngoingPDF.parseDate("03-02-24").map(Comparison.dateText), "3 Feb 2024")
        XCTAssertEqual(IngoingPDF.parseDate("3 February 2024").map(Comparison.dateText), "3 Feb 2024")
        XCTAssertNil(IngoingPDF.parseDate("soon"))
        XCTAssertNil(IngoingPDF.parseDate(""))
    }

    func testARoomRunningOverTwoBatchesIsOneRoom() {
        let a = [PDFRoom(name: "Kitchen", page: 4, rows: [PDFRow(item: "Walls", clean: .yes), PDFRow(item: "Floor", clean: .yes)])]
        let b = [PDFRoom(name: "kitchen", page: 5, rows: [PDFRow(item: "walls", undamaged: .no, comment: "Chip"), PDFRow(item: "Oven", working: .yes)]),
                 PDFRoom(name: "Laundry", page: 6, rows: [PDFRow(item: "Tub", clean: .no)])]
        let merged = IngoingPDF.merge([a, b])
        XCTAssertEqual(merged.map(\.name), ["Kitchen", "Laundry"])
        XCTAssertEqual(merged[0].page, 4)
        XCTAssertEqual(merged[0].rows.map(\.item), ["Walls", "Floor", "Oven"])
        XCTAssertEqual(merged[0].rows[0], PDFRow(item: "Walls", clean: .yes, undamaged: .no, comment: "Chip"))
    }

    func testPhotosGoToTheRoomWhoseHeadingIsOnTheirPage() {
        let rooms = [PDFRoom(name: "Entry", page: 2), PDFRoom(name: "Bedroom 1", page: 5), PDFRoom(name: "Bedroom 10")]
        XCTAssertEqual(IngoingPDF.heading(of: "Condition report\nBedroom 1 (continued)\nWalls Y Y", rooms: rooms.map(\.name)), "Bedroom 1")
        XCTAssertEqual(IngoingPDF.heading(of: "BEDROOM 10\nWalls", rooms: rooms.map(\.name)), "Bedroom 10")
        XCTAssertNil(IngoingPDF.heading(of: "Terms and conditions\nThe tenant must…", rooms: rooms.map(\.name)))
        let headings = [8: "Bedroom 10"]
        let pages = IngoingPDF.pageRooms(pageCount: 9, rooms: rooms, headings: headings)
        XCTAssertNil(pages[1])
        XCTAssertEqual(pages[3], "Entry")
        XCTAssertEqual(pages[6], "Bedroom 1")
        XCTAssertEqual(pages[9], "Bedroom 10")
        let photos = [PDFPagePhoto(fileName: "a.jpg", page: 1), PDFPagePhoto(fileName: "b.jpg", page: 3), PDFPagePhoto(fileName: "c.jpg", page: 9)]
        let byRoom = IngoingPDF.assign(photos, pageRooms: pages)
        XCTAssertEqual(byRoom[""]?.map(\.fileName), ["a.jpg"])
        XCTAssertEqual(byRoom["Entry"]?.map(\.fileName), ["b.jpg"])
        XCTAssertEqual(byRoom["Bedroom 10"]?.map(\.fileName), ["c.jpg"])
    }

    private func pdfIngoing() -> ConditionReport {
        let rooms = [PDFRoom(name: "Kitchen", page: 2, rows: [PDFRow(item: "Walls", clean: .yes, undamaged: .no, comment: "Scuff"),
                                                              PDFRow(item: "Oven", clean: .yes, undamaged: .yes, working: .yes)]),
                     PDFRoom(name: "Sunroom", page: 3, rows: [PDFRow(item: "Floor", clean: .yes, undamaged: .yes)])]
        let photo = ReportPhoto(fileName: "pdf-p2-1.jpg", phase: .start, caption: "From the PDF, page 2")
        let loose = ReportPhoto(fileName: "pdf-p1-1.jpg", phase: .start)
        let dated = IngoingPDF.parseDate("2024-02-03")
        let source = PDFBaselineSource(fileName: "Ingoing.pdf", dated: dated, pages: 212, scannedPages: 3)
        return IngoingPDF.report(address: "14 Short Street, Waterloo NSW 2017", rooms: rooms,
                                 photos: ["Kitchen": [photo], "": [loose]], source: source)
    }

    func testTheBaselineIsAnIngoingReportMarkedFromPDF() {
        let r = pdfIngoing()
        XCTAssertEqual(r.kind, .ingoing)
        XCTAssertEqual(r.rooms.map(\.name), ["Kitchen", "Sunroom", IngoingPDF.unplacedRoom])
        XCTAssertEqual(r.rooms[0].items[0].start.undamaged, .no)
        XCTAssertEqual(r.rooms[0].items[0].start.comment, "Scuff")
        XCTAssertEqual(r.rooms[0].loosePhotos.map(\.fileName), ["pdf-p2-1.jpg"])
        XCTAssertEqual(r.analysis, "pdf")
        XCTAssertEqual(Comparison.dateText(r.createdAt), "3 Feb 2024")
        XCTAssertEqual(r.ingoingLabel, "Ingoing (from PDF, dated 3 Feb 2024)")
        XCTAssertEqual(ConditionReport(kind: .ingoing, address: "x").ingoingLabel, "Ingoing")
        XCTAssertEqual(InspectionPoint(r).label, "Ingoing (from PDF, dated 3 Feb 2024)")
        XCTAssertEqual(LinkableReport(r).fromPDF, true)
    }

    func testTheOutgoingComparesWithItLikeAnyIngoing() {
        let ingoing = pdfIngoing()
        var out = ConditionReport.outgoing(from: ingoing)
        XCTAssertEqual(out.startFromPDF?.fileName, "Ingoing.pdf")
        XCTAssertEqual(out.ingoingLabel, "Ingoing (from PDF, dated 3 Feb 2024)")
        XCTAssertTrue(out.hasComparison)
        // The oven is broken at the end.
        var s = out.rooms[0].items[1].end
        s.clean = .yes
        s.undamaged = .yes
        s.working = .no
        out.rooms[0].items[1].end = s
        let before = InspectionPoint(ingoing)
        let changes = Comparison.compare(ingoing, out, beforePoint: before,
                                         afterPoint: InspectionPoint(reportID: out.id, kind: .outgoing, label: "Outgoing", date: Date()))
        XCTAssertTrue(changes.contains { $0.kind == .notWorking })
        XCTAssertTrue(changes.contains { $0.betweenText(Comparison.dateText).hasPrefix("Between Ingoing (from PDF, dated 3 Feb 2024) and Outgoing") })
    }

    func testAnOutgoingBegunWithoutItTakesItsStart() {
        let ingoing = pdfIngoing()
        var out = ConditionReport(kind: .outgoing, address: ingoing.address)
        out.rooms = [ReportRoom(name: "Kitchen", items: [ReportItem(name: "walls"), ReportItem(name: "Bench")])]
        let rows = out.adoptStart(from: ingoing)
        let added = out.addRooms(missingFrom: ingoing)
        XCTAssertEqual(rows, 1)
        XCTAssertEqual(added, 1)
        XCTAssertEqual(out.rooms.map(\.name), ["Kitchen", "Sunroom", IngoingPDF.unplacedRoom])
        XCTAssertEqual(out.rooms[0].items[0].start.comment, "Scuff")
        XCTAssertEqual(out.startFromPDF?.pages, 212)
        XCTAssertEqual(out.comparedWith, ingoing.id)
    }
}
