import XCTest
@testable import FloorPlanCore

/// The interactive page's photos show with no script running (Quick Look, mail previews): every
/// <img> on it carries its picture's data, and no row points at a photo the page doesn't have.
final class ReportWebPhotoTests: XCTestCase {
    /// Every src="…" of a photo tile on the page.
    func tileSources(_ html: String) -> [String] {
        var out: [String] = []
        var rest = html[...]
        while let r = rest.range(of: "<img class=\"ph\"") {
            let tagEnd = rest.range(of: ">", range: r.upperBound..<rest.endIndex)!.lowerBound
            let tag = String(rest[r.lowerBound..<tagEnd])
            if let s = tag.range(of: "src=\"") {
                let e = tag.range(of: "\"", range: s.upperBound..<tag.endIndex)!.lowerBound
                out.append(String(tag[s.upperBound..<e]))
            } else {
                out.append("")
            }
            rest = rest[tagEnd...]
        }
        return out
    }

    func report() -> ConditionReport {
        var r = ConditionReport(kind: .ingoing, address: "166 Belmore Rd")
        // One still on two rows, saved as two records of the same file (different ids).
        r.rooms[0].items[0].photos = [ReportPhoto(fileName: "still-1.jpg", phase: .start), ReportPhoto(fileName: "still-2.jpg", phase: .start)]
        r.rooms[0].items[1].photos = [ReportPhoto(fileName: "still-1.jpg", phase: .start)]
        r.rooms[1].loosePhotos = [ReportPhoto(fileName: "room.jpg", phase: .start)]
        return r
    }

    func testEveryPhotoTileCarriesItsDataInSrc() {
        let e = InspectionExport.make(report: report(), property: nil, changes: [], now: Date(timeIntervalSince1970: 0))
        let html = ReportWebPage.html(e) { p in "data:image/jpeg;base64," + p.fileName.replacingOccurrences(of: ".", with: "") }
        let sources = tileSources(html)
        XCTAssertEqual(sources.count, 4)
        XCTAssertTrue(sources.allSatisfy { $0.hasPrefix("data:image/jpeg;base64,") }, "\(sources)")
        // The row that shares the still shows it too.
        XCTAssertEqual(sources.filter { $0.hasSuffix("still-1jpg") }.count, 2)
        // Nothing depends on a script to fill the photos in, and nothing is loaded from elsewhere.
        XCTAssertFalse(html.contains("beleef-photos"))
        XCTAssertFalse(html.contains("loading=\"lazy\""))
        // Every id a row lists is an exported photo.
        let ids = Set(e.photos.map(\.id))
        for a in e.report.areas {
            for id in a.photoIDs { XCTAssertTrue(ids.contains(id)) }
            for i in a.items { for id in i.photoIDs { XCTAssertTrue(ids.contains(id), "\(a.name) · \(i.name)") } }
        }
        // The phone sizes the page with how many times each photo is shown.
        let uses = ReportWebPage.photoUses(e)
        XCTAssertEqual(uses.values.reduce(0, +), 4)
        XCTAssertEqual(uses[e.photos.first { $0.fileName == "still-1.jpg" }!.id], 2)
    }

    func testAPhotoThatCannotBeReadIsLeftOffNotShownEmpty() {
        let e = InspectionExport.make(report: report(), property: nil, changes: [], now: Date(timeIntervalSince1970: 0))
        let html = ReportWebPage.html(e) { p in p.fileName == "room.jpg" ? nil : "data:image/jpeg;base64,AAAA" }
        let sources = tileSources(html)
        XCTAssertEqual(sources.count, 3)
        XCTAssertFalse(sources.contains(""))
        XCTAssertTrue(ReportWebPage.html(e) { _ in nil }.contains("<img class=\"ph\"") == false)
    }
}
