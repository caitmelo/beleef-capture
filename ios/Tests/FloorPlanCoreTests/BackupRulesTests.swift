import XCTest
@testable import FloorPlanCore

final class BackupRulesTests: XCTestCase {
    private let id = UUID(uuidString: "3F2A9C11-2222-3333-4444-555566667777")!

    func testFileNamesAreSafeAndTagged() {
        XCTAssertEqual(BackupNaming.fileName(title: "14 Short St, Waterloo", id: id, kind: .scan), "14 Short St, Waterloo 3F2A9C.beleefscan")
        XCTAssertEqual(BackupNaming.fileName(title: "Unit 3/14 Short St: rear", id: id, kind: .report), "Unit 3 14 Short St rear 3F2A9C.beleefreport")
        XCTAssertEqual(BackupNaming.fileName(title: "  ", id: id, kind: .scan), "Scan 3F2A9C.beleefscan")
        XCTAssertEqual(BackupNaming.fileName(title: "", id: id, kind: .report), "Report 3F2A9C.beleefreport")
        XCTAssertEqual(BackupNaming.fileName(title: "..hidden", id: id, kind: .scan), "hidden 3F2A9C.beleefscan")
        XCTAssertLessThanOrEqual(BackupNaming.safe(String(repeating: "a", count: 300)).count, 80)
        XCTAssertEqual(BackupNaming.reportTitle(address: "14 Short St", kindTitle: "Ingoing"), "14 Short St - Ingoing")
        XCTAssertEqual(BackupNaming.reportTitle(address: "", kindTitle: "Outgoing"), "Outgoing")
    }

    func testTheTagIsReadBackFromTheName() {
        let name = BackupNaming.fileName(title: "14 Short St", id: id, kind: .report)
        XCTAssertEqual(BackupNaming.idTag(name), "3F2A9C")
        XCTAssertEqual(BackupNaming.kind(of: name), .report)
        XCTAssertNil(BackupNaming.idTag("Holiday photos.jpg"))
        XCTAssertNil(BackupNaming.idTag("My scan.beleefscan"))
        XCTAssertNil(BackupNaming.idTag("Scan zzzzzz.beleefscan"))
    }

    func testOnlyChangedItemsAreDueOldestFirst() {
        let a = UUID(), b = UUID(), c = UUID()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let changed = [a: t0.addingTimeInterval(50), b: t0.addingTimeInterval(10), c: t0.addingTimeInterval(5)]
        let copied = [a: t0.addingTimeInterval(20), c: t0.addingTimeInterval(5)]
        XCTAssertEqual(BackupPlanner.due(changed: changed, copied: copied), [b, a])
    }

    func testWiFiOnlyWaitsForWiFi() {
        XCTAssertFalse(BackupPlanner.mayRun(online: true, onWiFi: false, wifiOnly: true))
        XCTAssertTrue(BackupPlanner.mayRun(online: true, onWiFi: false, wifiOnly: false))
        XCTAssertTrue(BackupPlanner.mayRun(online: true, onWiFi: true, wifiOnly: true))
        XCTAssertFalse(BackupPlanner.mayRun(online: false, onWiFi: true, wifiOnly: false))
    }

    func testRestoreSkipsWhatIsAlreadyHere() {
        let here = UUID(uuidString: "AAAAAA00-0000-0000-0000-000000000000")!
        let files = ["14 Short St AAAAAA.beleefscan", "14 Short St - Ingoing BBBBBB.beleefreport", "notes.txt",
                     "9 Long Rd CCCCCC.beleefscan", "Old DDDDDD.beleefreport", "Copy BBBBBB.beleefreport"]
        let out = BackupPlanner.toRestore(files: files, existing: [here], skipTags: ["DDDDDD"])
        XCTAssertEqual(out, ["14 Short St - Ingoing BBBBBB.beleefreport", "9 Long Rd CCCCCC.beleefscan"])
    }

    func testLastBackedUpLine() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Australia/Sydney")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 16))!
        XCTAssertEqual(BackupPlanner.lastText(nil, now: now, calendar: cal), "Not backed up yet")
        let today = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 15, minute: 10))!
        XCTAssertEqual(BackupPlanner.lastText(today, now: now, calendar: cal), "Last backed up today, 3:10 pm")
        let older = cal.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 18, minute: 10))!
        XCTAssertEqual(BackupPlanner.lastText(older, now: now, calendar: cal), "Last backed up 2 Dec 2026, 6:10 pm")
    }

    func testReportFileRoundTrips() throws {
        let json = Data(String(repeating: "{\"rooms\":[]}", count: 400).utf8)
        let photo = Data((0..<5000).map { UInt8(truncatingIfNeeded: $0 &* 2654435761 >> 7) })
        let manifest = BeleefArchive.Manifest(reportID: id, address: "14 Short St", kind: "ingoing", savedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let packed = BeleefArchive.pack(manifest: manifest, files: [("report.json", json), ("photos/a.jpg", photo), ("../evil", Data([1]))])
        XCTAssertLessThan(packed.count, json.count + photo.count)
        let back = try XCTUnwrap(BeleefArchive.unpack(packed))
        XCTAssertEqual(back.manifest, manifest)
        XCTAssertEqual(back.files["report.json"], json)
        XCTAssertEqual(back.files["photos/a.jpg"], photo)
        XCTAssertNil(back.files["../evil"])
        XCTAssertNil(BeleefArchive.unpack(packed.prefix(packed.count - 10)))
        XCTAssertNil(BeleefArchive.unpack(Data("hello".utf8)))
    }

    func testWrittenFileReadsBack() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("report.json")
        try Data("{}".utf8).write(to: a)
        let target = dir.appendingPathComponent("out.beleefreport")
        let manifest = BeleefArchive.Manifest(reportID: id, address: "", kind: "outgoing", savedAt: Date(timeIntervalSince1970: 0))
        try BeleefArchive.write(manifest: manifest, files: [("report.json", a)], to: target)
        let back = try XCTUnwrap(BeleefArchive.unpack(Data(contentsOf: target)))
        XCTAssertEqual(back.files["report.json"], Data("{}".utf8))
    }

    func testVideoAndFramesStayOut() {
        XCTAssertTrue(BeleefArchive.includes("report.json"))
        XCTAssertTrue(BeleefArchive.includes("photos/x.jpg"))
        XCTAssertTrue(BeleefArchive.includes("reference/ingoing.pdf"))
        XCTAssertFalse(BeleefArchive.includes("video.mov"))
        XCTAssertFalse(BeleefArchive.includes("clip-2.mov"))
        XCTAssertFalse(BeleefArchive.includes("frames/frame-1.jpg"))
        XCTAssertFalse(BeleefArchive.includes(".DS_Store"))
    }
}
