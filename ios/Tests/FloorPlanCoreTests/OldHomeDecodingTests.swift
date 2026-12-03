import XCTest
@testable import FloorPlanCore

/// A home saved by the first builds, with only the keys they wrote, must still open.
final class OldHomeDecodingTests: XCTestCase {
    func testFirstBuildProjectStillDecodes() throws {
        let json = """
        {"id":"7F0D3C1A-1111-4A2B-9C3D-000000000001","addressLine1":"1 Test St","addressLine2":"",
         "createdAt":"2026-12-01T00:00:00Z","updatedAt":"2026-12-01T00:00:00Z",
         "floors":[{"id":"7F0D3C1A-1111-4A2B-9C3D-000000000002","name":"Ground Floor","level":0,
           "vertices":[{"id":"7F0D3C1A-1111-4A2B-9C3D-000000000003","position":{"x":0,"y":0}},
                       {"id":"7F0D3C1A-1111-4A2B-9C3D-000000000004","position":{"x":4,"y":0}}],
           "walls":[{"id":"7F0D3C1A-1111-4A2B-9C3D-000000000005","start":"7F0D3C1A-1111-4A2B-9C3D-000000000003",
                     "end":"7F0D3C1A-1111-4A2B-9C3D-000000000004","thickness":0.11,"height":2.4}],
           "openings":[],"rooms":[],"icons":[],"labels":[],"dimensions":[]}],
         "site":{"source":"none","metresPerPixel":0.1,"center":{"x":0,"y":0},"rotation":0,"boundary":[],"showOnPlan":false},
         "template":"colour","agencyName":"","accentHex":"#14B3B8"}
        """
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let project = try d.decode(Project.self, from: Data(json.utf8))
        XCTAssertEqual(project.floors.count, 1)
        XCTAssertEqual(project.floors[0].walls.count, 1)
    }
}
