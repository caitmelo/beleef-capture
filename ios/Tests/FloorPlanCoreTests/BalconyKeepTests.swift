import XCTest
@testable import FloorPlanCore

/// Issue 11: a balcony is never lost and always has its size. Estimated from the video, outlined
/// during the scan, scanned with its own walls, rescanned twice, rebuilt, or lying a little over the
/// house: it stays on the plan once, measured, or the app says it couldn't measure it.
final class BalconyKeepTests: XCTestCase {
    /// A 5 × 4 m bedroom from (0, 0); "top" on the page is y < 0.
    private func house() -> (Floor, UUID) {
        var f = Floor(name: "First", level: 1)
        _ = f.addWall(from: Point2(0, 0), to: Point2(5, 0), snap: 0.01)
        _ = f.addWall(from: Point2(5, 0), to: Point2(5, 4), snap: 0.01)
        _ = f.addWall(from: Point2(5, 4), to: Point2(0, 4), snap: 0.01)
        _ = f.addWall(from: Point2(0, 4), to: Point2(0, 0), snap: 0.01)
        let id = f.addRoom(at: Point2(2.5, 2), kind: .bedroom)!
        return (f, id)
    }

    private func balconies(_ f: Floor) -> [Room] { f.rooms.filter { $0.kind == .balcony } }

    func testABalconyEstimatedFromTheVideoShowsItsSizeAndSaysItIsEstimated() {
        var (f, bed) = house()
        XCTAssertTrue(f.addAIOutdoor(room: bed, kind: .balcony, side: .top, width: 5, depth: 1.5))
        guard let balcony = balconies(f).first else { return XCTFail("no balcony") }
        XCTAssertTrue(balcony.showSize, "drawn with its size like a room")
        XCTAssertNotNil(f.size(of: balcony))
        XCTAssertTrue(f.isEstimatedOutdoor(balcony.id))
        guard let check = f.checks?.first(where: { $0.kind == PlanCheck.outdoorSize }) else { return XCTFail("no check") }
        XCTAssertTrue(check.text.contains("estimated"))
        // "Remove": an estimate that isn't there goes.
        var gone = f
        gone.removeCheck(check.id)
        XCTAssertTrue(balconies(gone).isEmpty)
        // "Type size": the balcony stays.
        f.keepCheck(check.id)
        XCTAssertEqual(balconies(f).count, 1)
    }

    /// The balcony scanned again as a room: three walls out from the house.
    private func rescan() -> Floor {
        var piece = Floor(name: "Piece", level: 1)
        _ = piece.addWall(from: Point2(0, 0), to: Point2(0, -1.5), snap: 0.01)
        _ = piece.addWall(from: Point2(0, -1.5), to: Point2(5, -1.5), snap: 0.01)
        _ = piece.addWall(from: Point2(5, -1.5), to: Point2(5, 0), snap: 0.01)
        return piece
    }

    func testRescanningTheBalconyTwiceKeepsItOnceAndMeasured() {
        var (f, bed) = house()
        XCTAssertTrue(f.addAIOutdoor(room: bed, kind: .balcony, side: .top, width: 5, depth: 1.5))
        for pass in 1...2 {
            _ = f.merge(rescan(), angle: 0, offset: .zero)
            let list = balconies(f)
            XCTAssertEqual(list.count, 1, "pass \(pass): one balcony")
            guard let balcony = list.first else { continue }
            XCTAssertFalse(balcony.isSection, "pass \(pass): now measured by its walls")
            XCTAssertTrue(balcony.showSize, "pass \(pass)")
            XCTAssertEqual(f.area(of: balcony), 7.5, accuracy: 0.6, "pass \(pass)")
            XCTAssertFalse(f.isEstimatedOutdoor(balcony.id), "pass \(pass): no longer an estimate")
        }
        XCTAssertEqual(f.internalArea, 20, accuracy: 0.6, "the balcony is never counted inside")
    }

    func testABalconyOutlinedInARescanComesWithItAndNeverReplacesOneWithNothing() {
        var (f, _) = house()
        var piece = Floor(name: "Piece", level: 1)
        _ = piece.addOutdoorArea([Point2(0, -1.5), Point2(5, -1.5), Point2(5, 0), Point2(0, 0)], kind: .balcony)
        _ = f.merge(piece, angle: 0, offset: .zero)
        XCTAssertEqual(balconies(f).count, 1)
        XCTAssertEqual(balconies(f).first?.showSize, true)
        // A rescan with a smaller outline of the same balcony leaves the bigger one; nothing is lost.
        var smaller = Floor(name: "Piece", level: 1)
        _ = smaller.addOutdoorArea([Point2(1, -1), Point2(4, -1), Point2(4, 0), Point2(1, 0)], kind: .balcony)
        _ = f.merge(smaller, angle: 0, offset: .zero)
        XCTAssertEqual(balconies(f).count, 1)
        if let b = balconies(f).first { XCTAssertEqual(f.area(of: b), 7.5, accuracy: 0.3) }
        // An empty rescan changes nothing.
        _ = f.merge(Floor(name: "Nothing", level: 1), angle: 0, offset: .zero)
        XCTAssertEqual(balconies(f).count, 1)
    }

    func testARebuildKeepsTheBalconyThePlanHad() {
        var (old, bed) = house()
        XCTAssertTrue(old.addAIOutdoor(room: bed, kind: .balcony, side: .top, width: 5, depth: 1.5))
        var (rebuilt, _) = house()
        XCTAssertEqual(rebuilt.keepOutdoorAreas(from: old), 1)
        guard let balcony = balconies(rebuilt).first else { return XCTFail("balcony lost in the rebuild") }
        XCTAssertTrue(balcony.showSize)
        XCTAssertTrue(rebuilt.isEstimatedOutdoor(balcony.id), "still said to be an estimate")
        // Not twice.
        XCTAssertEqual(rebuilt.keepOutdoorAreas(from: old), 0)
        // A plan moved by hand since is not guessed at.
        var (moved, _) = house()
        moved.translate(by: Point2(3, 0))
        XCTAssertEqual(moved.keepOutdoorAreas(from: old), 0)
    }

    func testTheYardRuleNeverDeletesOrShrinksABalcony() {
        var (f, _) = house()
        // An outlined balcony lying 0.6 m over the house.
        _ = f.addOutdoorArea([Point2(1, -1.5), Point2(4, -1.5), Point2(4, 0.6), Point2(1, 0.6)], kind: .balcony)
        f.settleOutdoorPieces()
        guard let balcony = balconies(f).first else { return XCTFail("balcony lost") }
        XCTAssertGreaterThanOrEqual(f.area(of: balcony), 4.0)
        XCTAssertTrue(balcony.showSize)
        // A balcony scanned with its own walls is never redrawn.
        var (walled, _) = house()
        _ = walled.merge(rescan(), angle: 0, offset: .zero)
        guard let i = walled.rooms.firstIndex(where: { $0.kind != .bedroom && !$0.isSection }) else { return XCTFail("no walled balcony") }
        walled.rooms[i].kind = .balcony
        let before = balconies(walled).map { walled.polygon(of: $0) }
        walled.settleOutdoorPieces()
        XCTAssertEqual(balconies(walled).map { walled.polygon(of: $0) }, before)
    }

    func testAnOutdoorAreaThatCantBeMeasuredSaysSo() {
        var (f, _) = house()
        guard let id = f.addOutdoorArea([Point2(0, -0.2), Point2(5, -0.2), Point2(5, 0), Point2(0, 0)], kind: .balcony) else {
            return XCTFail("not added")
        }
        f.measureOutdoorAreas()
        XCTAssertTrue(f.isEstimatedOutdoor(id))
        XCTAssertTrue(f.checks?.contains { $0.roomID == id && $0.text.contains("couldn't be measured") } ?? false)
        // Asked once.
        f.measureOutdoorAreas()
        XCTAssertEqual(f.checks?.filter { $0.roomID == id }.count, 1)
    }
}
