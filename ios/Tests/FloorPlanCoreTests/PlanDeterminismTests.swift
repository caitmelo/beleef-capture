import XCTest
@testable import FloorPlanCore

/// The same scan always gives the same plan. Ids are made up afresh on every build and a dictionary's order
/// changes from one run to the next, so no step may decide anything by either.
final class PlanDeterminismTests: XCTestCase {
    private func plan(_ name: String, commercial: Bool) throws -> String {
        let run = try FaithfulPlanTests.pipeline(name, commercial: commercial)
        return run.project.floors.map { FaithfulPlanTests.describe($0, walls: true) }.joined() + run.notes.joined(separator: "\n")
    }

    func testEveryRealScanBuildsTheSameEveryTime() throws {
        for (name, commercial) in [("ShortSt", false), ("ShortStFirstFloor", false), ("UhrigRd", false), ("Asimus", false), ("Belmore", true)] {
            let first = try plan(name, commercial: commercial)
            for k in 1..<4 {
                let again = try plan(name, commercial: commercial)
                if again != first {
                    let a = Set(first.split(separator: "\n")), b = Set(again.split(separator: "\n"))
                    XCTFail("\(name) build \(k + 1) differs: \(a.subtracting(b).sorted().prefix(6)) -> \(b.subtracting(a).sorted().prefix(6))")
                    break
                }
            }
        }
    }

    func testShortStGroundFloorIsTheOpenPlanAndTheStairs() throws {
        for _ in 0..<4 {
            let run = try FaithfulPlanTests.pipeline("ShortSt", commercial: false)
            guard let ground = run.project.floors.first(where: { $0.level == 0 }) else { return XCTFail("ground") }
            let names = ground.rooms.map(\.name)
            XCTAssertTrue(names.contains("Kitchen / Living / Dining"), "\(names)")
            XCTAssertTrue(names.contains("Stairs"), "\(names)")
            XCTAssertFalse(names.contains("Room"), "\(names)")
        }
    }
}
