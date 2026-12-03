import XCTest
@testable import FloorPlanCore

final class SecondPassTests: XCTestCase {
    func testGarageSizesAndCarCounts() {
        XCTAssertNil(Floor.garageParking(width: 2.0, height: 4.0))
        XCTAssertEqual(Floor.garageParking(width: 3.2, height: 5.8)?.count, 1)
        XCTAssertEqual(Floor.garageParking(width: 3.2, height: 5.8)?.alongX, false)
        XCTAssertEqual(Floor.garageParking(width: 6.2, height: 5.6)?.count, 2)
        XCTAssertEqual(Floor.garageParking(width: 6.2, height: 5.6)?.alongX, true)
    }

    func testNewKitchenAndBathSymbolsAreFixtures() {
        for symbol in ["bench.island", "sink.kitchen", "vanity.double"] {
            XCTAssertFalse(FixtureSymbols.isFurniture(symbol))
            XCTAssertNotNil(FixtureSymbols.item(symbol))
        }
    }
}

final class LabelTurnTests: XCTestCase {
    func testOnlyALongNarrowRoomTurnsItsName() {
        // A galley 60 wide and 200 tall on the page, text 80 x 20: turned.
        XCTAssertTrue(LabelTurn.turnsOnItsSide(roomWidth: 60, roomHeight: 200, textWidth: 80, textHeight: 20, margin: 4))
        // The same text fits across a wider room: left level.
        XCTAssertFalse(LabelTurn.turnsOnItsSide(roomWidth: 120, roomHeight: 300, textWidth: 80, textHeight: 20, margin: 4))
        // A squarish small room is never turned; the text shrinks instead.
        XCTAssertFalse(LabelTurn.turnsOnItsSide(roomWidth: 60, roomHeight: 70, textWidth: 80, textHeight: 20, margin: 4))
    }
}
