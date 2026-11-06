import Foundation
import UIKit
import simd

/// Simulator-only path. Launch with `-BeleefPreview -BeleefScreen <name>`.
/// It never starts ARKit. Real devices ignore it unless that argument is set.
@MainActor
enum PreviewFixture {
    static let scanID = "preview-cremorne"

    static var enabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-BeleefPreview")
    }

    static var screen: String {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-BeleefScreen"), index + 1 < args.count else { return "home" }
        return args[index + 1]
    }

    static let walls: [ReviewWall] = [
        ReviewWall(id: "n", x1: -2, y1: -1.5, x2: 2, y2: -1.5, gap: false),
        ReviewWall(id: "e", x1: 2, y1: -1.5, x2: 2, y2: 1.5, gap: false),
        ReviewWall(id: "s", x1: 2, y1: 1.5, x2: -2, y2: 1.5, gap: true),
        ReviewWall(id: "w", x1: -2, y1: 1.5, x2: -2, y2: -1.5, gap: false),
    ]

    /// A room split into small triangles, so the simulator shows a fine wireframe.
    static let meshTriangles: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = {
        func grid(origin: SIMD3<Float>, axisU: SIMD3<Float>, axisV: SIMD3<Float>, columns: Int, rows: Int) -> [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] {
            var triangles: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = []
            for column in 0..<columns {
                for row in 0..<rows {
                    let u0 = Float(column) / Float(columns)
                    let u1 = Float(column + 1) / Float(columns)
                    let v0 = Float(row) / Float(rows)
                    let v1 = Float(row + 1) / Float(rows)
                    let a = origin + axisU * u0 + axisV * v0
                    let b = origin + axisU * u1 + axisV * v0
                    let c = origin + axisU * u1 + axisV * v1
                    let d = origin + axisU * u0 + axisV * v1
                    triangles.append((a, b, c))
                    triangles.append((a, c, d))
                }
            }
            return triangles
        }
        let x0: Float = -1.6, x1: Float = 1.6, y0: Float = 0, y1: Float = 2.3, z0: Float = -2.2, z1: Float = 0.2
        let wide = SIMD3<Float>(x1 - x0, 0, 0)
        let deep = SIMD3<Float>(0, 0, z1 - z0)
        let tall = SIMD3<Float>(0, y1 - y0, 0)
        var triangles: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = []
        triangles += grid(origin: SIMD3(x0, y0, z0), axisU: wide, axisV: deep, columns: 8, rows: 6)
        triangles += grid(origin: SIMD3(x0, y1, z0), axisU: wide, axisV: deep, columns: 8, rows: 6)
        triangles += grid(origin: SIMD3(x0, y0, z0), axisU: wide, axisV: tall, columns: 8, rows: 5)
        triangles += grid(origin: SIMD3(x1, y0, z0), axisU: deep, axisV: tall, columns: 6, rows: 5)
        triangles += grid(origin: SIMD3(x0, y0, z1), axisU: wide, axisV: tall, columns: 8, rows: 5)
        triangles += grid(origin: SIMD3(x0, y0, z0), axisU: deep, axisV: tall, columns: 6, rows: 5)
        return triangles
    }()

    static func prepare(_ model: CaptureModel) {
        guard enabled else { return }
        seed()
        model.savedScans = ScanArchive.list()
        model.canRecover = ScanArchive.hasUnrecoveredPartial()
        model.addressLine1 = "42 Willoughby Road, Cremorne NSW 2090"
        model.addressLine2 = ""
        model.pin = AddressPin(latitude: -33.8265, longitude: 151.2275)
        model.reviewWalls = walls
        model.youAreHere = ReviewPoint(x: 0.2, y: 0.4)
        model.activeScanID = scanID
        model.coach = CoachCopy.move
        model.scanPaused = false
        model.planRooms = FloorPlanKit.sampleRooms()
        model.includeSite = true
        model.showSiteOnOutput = true
        model.jobs = []
        model.keyframes = [KeyframeNote(id: "kf-bed", label: "Bed 1", objects: ["bed"], vision: ["bedroom"])]
        model.setTestMode(true)
        model.completeScan = { model.openAddress() }
        model.resumeScan = { model.rescanArea() }
        switch screen {
        case "tips":
            model.phase = .tips
        case "scan":
            model.phase = .scanning
        case "review":
            model.showPlan2D = false
            model.statusLine = "Saved on this iPhone."
            model.phase = .review
        case "reviewmap":
            model.showPlan2D = true
            model.statusLine = "Saved on this iPhone."
            model.phase = .review
        case "recover":
            model.recoverLastScan()
        case "address":
            model.phase = .address
        case "site":
            model.phase = .site
        case "rescan":
            model.rescanning = true
            model.phase = .scanning
        case "processing":
            model.jobs = [ScanJob(id: scanID, address: model.addressLine1, status: "Processing")]
            model.phase = .home
        case "ready":
            model.jobs = [ScanJob(id: scanID, address: model.addressLine1, status: "Ready")]
            model.statusLine = "Your floor plan is ready."
            model.phase = .home
        case "edit":
            publishPlans(model)
            model.editing = true
            model.selectedRoomID = model.planRooms.first?.id
            model.phase = .job
        case "templates":
            model.phase = .templates
        case "account":
            model.homeTab = .account
            model.phase = .home
        case "drawing":
            model.phase = .drawing
        case "plans":
            publishPlans(model)
        case "submitted", "job":
            publishPlans(model)
            model.phase = .job
        case "rename":
            model.showPlan2D = true
            model.renamingRoomID = "bed1"
            model.phase = .review
        case "outdoor":
            model.phase = .outdoor
        case "floors":
            model.addFloor()
        case "details":
            model.agent = "Caitlin Micallef"
            model.client = "Reservoir listing"
            model.notes = "Include the garage."
            model.phase = .details
        case "draft":
            model.jobs = [ScanJob(id: scanID, address: model.addressLine1, status: "Draft", draft: true)]
            model.phase = .home
        case "search":
            model.jobs = [
                ScanJob(id: scanID, address: model.addressLine1, status: "Ready", client: "Cremorne listing"),
                ScanJob(id: "other-street", address: "10 Other Street, Sydney", status: "Ready"),
            ]
            model.jobQuery = "Cremorne"
            model.phase = .home
        case "help":
            model.homeTab = .account
            model.showHelp = true
            model.phase = .home
        default:
            model.homeTab = .home
            model.phase = .home
        }
        if ["review", "reviewmap", "rename", "floors"].contains(screen) {
            if let index = model.planRooms.firstIndex(where: { $0.id == "bed2" }) {
                model.planRooms[index].confidence = 0.45
            }
        }
        model.prepareGeometry()
    }

    static func publishPlans(_ model: CaptureModel) {
        let id = scanID
        model.activeScanID = id
        var pages: [(PlanStyle, UIImage)] = []
        for style in PlanStyle.allCases {
            let image = FloorPlanKit.render(style: style, rooms: model.planRooms, address: model.addressLine1, includeSite: style != .stone3d)
            _ = FloorPlanKit.save(id: id, style: style, image: image)
            pages.append((style, image))
        }
        model.planPages = pages
        model.statusLine = "Your floor plan is ready."
        model.phase = .plans
    }

    static func seed() {
        let usdz = bundledUSDZ()
        let dir = ScanArchive.folder(scanID)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let usdz {
            try? usdz.write(to: ScanArchive.usdzURL(scanID), options: .atomic)
        }
        let json = Data("{\"beleef\":{\"addressLine1\":\"42 Willoughby Road, Cremorne NSW 2090\"}}".utf8)
        try? json.write(to: ScanArchive.jsonURL(scanID), options: .atomic)
        ScanArchive.upsert(SavedScan(
            id: scanID,
            createdAt: ISO8601DateFormatter().string(from: Date()),
            addressLine1: "42 Willoughby Road, Cremorne NSW 2090",
            addressLine2: "",
            uploadState: "saved"
        ))
        try? Data("preview-partial".utf8).write(to: ScanArchive.partialURL(), options: .atomic)
        try? FileManager.default.removeItem(at: ScanArchive.recoveredMark())
    }

    static func finishRecover(_ model: CaptureModel) {
        seed()
        ScanArchive.markPartialRecovered()
        model.activeScanID = scanID
        model.savedScans = ScanArchive.list()
        model.canRecover = false
        model.showPlan2D = false
        model.statusLine = "Recovered from this iPhone."
        model.phase = .saved
    }

    private static func bundledUSDZ() -> Data? {
        if let url = Bundle.main.url(forResource: "PreviewRoom", withExtension: "usdz"),
           let data = try? Data(contentsOf: url) {
            return data
        }
        return nil
    }
}
