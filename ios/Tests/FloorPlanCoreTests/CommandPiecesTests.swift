import XCTest
@testable import FloorPlanCore

/// Several changes typed in one message are run one by one.
final class CommandPiecesTests: XCTestCase {
    func testCommasSplitAMessageIntoCommands() {
        let parts = CommandParser.pieces("remove cupboards, remove stairs, add swinging doors")
        XCTAssertEqual(parts, ["remove cupboards", "remove stairs", "add swinging doors"])
        XCTAssertEqual(CommandParser.parse(parts[0]), .removeItems(item: "cupboard", room: nil))
        XCTAssertEqual(CommandParser.parse(parts[1]), .removeItems(item: "steps", room: nil))
        XCTAssertEqual(CommandParser.parse(parts[2]), .addOpening(kind: .door, front: false))
    }

    func testAndFullStopsAndNewLinesSplitToo() {
        XCTAssertEqual(CommandParser.pieces("hide furniture and add two cars in the garage"),
                       ["hide furniture", "add two cars in the garage"])
        XCTAssertEqual(CommandParser.pieces("Hide furniture. Rename Bed 3 to Study.\nundo"),
                       ["Hide furniture", "Rename Bed 3 to Study", "undo"])
        XCTAssertEqual(CommandParser.pieces("hide furniture, and then show room sizes"), ["hide furniture", "show room sizes"])
    }

    func testOneCommandStaysWhole() {
        XCTAssertEqual(CommandParser.pieces("make Living 5.2 m wide"), ["make Living 5.2 m wide"])
        XCTAssertEqual(CommandParser.pieces("make Living 5,2 x 3,4"), ["make Living 5,2 x 3,4"])
        XCTAssertEqual(CommandParser.pieces("black and white"), ["black and white"])
        XCTAssertEqual(CommandParser.pieces("split living into kitchen and dining"), ["split living into kitchen and dining"])
        XCTAssertEqual(CommandParser.pieces("split living into kitchen, dining and lounge"), ["split living into kitchen, dining and lounge"])
        XCTAssertEqual(CommandParser.pieces("hide furniture."), ["hide furniture"])
        XCTAssertEqual(CommandParser.pieces("  "), [])
    }

    func testWhatIsntUnderstoodIsKeptForTheReport() {
        XCTAssertEqual(CommandParser.pieces("remove cupboards, paint it blue"), ["remove cupboards", "paint it blue"])
        XCTAssertEqual(CommandParser.parse("paint it blue"), .unknown)
    }

    func testSwingingAndHingedDoors() {
        XCTAssertEqual(CommandParser.parse("add swinging doors"), .addOpening(kind: .door, front: false))
        XCTAssertEqual(CommandParser.parse("add a hinged door"), .addOpening(kind: .door, front: false))
        XCTAssertEqual(CommandParser.parse("add front door"), .addOpening(kind: .door, front: true))
    }

    func testRemoveStairsTakesThePlansStairs() {
        var f = Floor(name: "Ground")
        f.icons = [PlacedIcon(symbol: "stairs", position: Point2(1, 1), width: 1, depth: 3),
                   PlacedIcon(symbol: "stairs.down", position: Point2(2, 1), width: 1, depth: 3),
                   PlacedIcon(symbol: "cabinet.fill", position: Point2(3, 1), width: 1.2, depth: 0.6)]
        XCTAssertEqual(f.removeItems("steps", in: nil), 2)
        XCTAssertEqual(f.icons.map(\.symbol), ["cabinet.fill"])
        XCTAssertEqual(f.removeItems("cupboard", in: nil), 1)
    }
}
