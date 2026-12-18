import XCTest

/// The scan view: the green LiDAR mesh (Caitlin, 18 Dec 2026: "no one likes the white outline… revert back to
/// the green but make it flow better… one continuous video"). The mesh is drawn a piece at a time and never
/// all torn down and redrawn together, which made the camera look like a video buffering once a second.
final class ScanLookTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("BeleefCapture/BeleefCapture/\(path)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    func testTheScanIsGreenAgain() throws {
        let mesh = try source("Scan/LidarMesh.swift")
        let engine = try source("Scan/ScanEngine.swift")
        XCTAssertTrue(mesh.contains("static let scanColour = UIColor(red: 0, green: 0.902, blue: 0.463, alpha: 1)"))
        XCTAssertTrue(engine.contains("UnlitMaterial(color: LidarMesh.scanColour)"))
        XCTAssertFalse(engine.contains("lineCoreMaterial"), "the white glowing lines are gone")
        XCTAssertFalse(engine.contains("glowOuterMaterial"))
    }

    func testTheMeshGrowsPieceByPiece() throws {
        let engine = try source("Scan/ScanEngine.swift")
        XCTAssertTrue(engine.contains("private func drawMesh(_ frame: ARFrame, now: CFTimeInterval)"))
        XCTAssertTrue(engine.contains("private static let piecesPerTick = 2"))
        // No whole-mesh redraw, and no tint that follows the view and is redrawn every second.
        XCTAssertFalse(engine.contains("presentWash("))
        XCTAssertFalse(engine.contains("present(descriptors"))
        // A blip in tracking hides the mesh as it is; it is not cleared and redrawn.
        XCTAssertTrue(engine.contains("hideMesh(true)"))
    }
}
