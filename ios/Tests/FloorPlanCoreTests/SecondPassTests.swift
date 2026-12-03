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
