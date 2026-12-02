import Foundation
import RoomPlan
import UIKit
import UserNotifications

struct ReviewWall: Identifiable {
    var id: String
    var x1: Double
    var y1: Double
    var x2: Double
    var y2: Double
    var gap: Bool
}

struct ReviewPoint {
    var x: Double
    var y: Double
}

/// A detected surface projected into the camera view, in 0...1 coordinates.
struct ScanFill: Identifiable {
    var id: String
    var points: [CGPoint]
}

struct KeyframeNote: Identifiable, Codable, Equatable {
    var id: String
    var label: String
    var objects: [String]
    var vision: [String]
}

struct ScanJob: Identifiable, Codable, Equatable {
    var id: String
    var address: String
    var status: String
    var agent: String
    var client: String
    var notes: String
    var internalArea: Double?
    var externalArea: Double?
    var styles: [String]
    var includeSite: Bool
    var keyframes: [KeyframeNote]
    var draft: Bool

    init(id: String, address: String, status: String, agent: String = "", client: String = "", notes: String = "", internalArea: Double? = nil, externalArea: Double? = nil, styles: [String] = [], includeSite: Bool = true, keyframes: [KeyframeNote] = [], draft: Bool = false) {
        self.id = id
        self.address = address
        self.status = status
        self.agent = agent
        self.client = client
        self.notes = notes
        self.internalArea = internalArea
        self.externalArea = externalArea
        self.styles = styles
        self.includeSite = includeSite
        self.keyframes = keyframes
        self.draft = draft
    }
}

struct AddressPin: Equatable {
    var latitude: Double
    var longitude: Double
}

enum CapturePhase: Equatable {
    case home
    case scanning
    case review
    case address
    case site
    case tips
    case templates
    case outdoor
    case details
    case drawing
    case plans
    case job
    case saved
    case done(String)
    case failed(String)
}

enum HomeTab: Equatable {
    case home
    case account
}

@MainActor
final class CaptureModel: ObservableObject {
    @Published var addressLine1 = ""
    @Published var addressLine2 = ""
    @Published var serverURL = ""
    @Published var phase: CapturePhase
    @Published var coach = CoachCopy.move
    @Published var scanStartedAt: Date?
    @Published var reviewWalls: [ReviewWall] = []
    @Published var scanFills: [ScanFill] = []
    @Published var scanPaused = false
    @Published var pauseMessage = "The screen locked. Your scan is still here."
    @Published var partialSaved = false
    @Published var warning: String?
    @Published var activeScanID: String?
    @Published var savedScans: [SavedScan] = []
    @Published var statusLine = "Saved on this iPhone."
    @Published var showPlan2D = false
    @Published var canRecover = false
    @Published var youAreHere: ReviewPoint?
    @Published var uploadProgress: Double = 0
    @Published var pin: AddressPin?
    @Published var homeTab: HomeTab = .home
    static let testModeKey = "beleef.developer.testMode"
    @Published var testMode: Bool
    @Published var selectedStyles: Set<PlanStyle>
    @Published var includeSite = true
    @Published var siteSource = "satellite"
    @Published var planRooms: [PlanRoom] = []
    @Published var renamingRoomID: String?
    @Published var planPages: [(PlanStyle, UIImage)] = []
    @Published var jobs: [ScanJob] = []
    @Published var rescanning = false
    @Published var showSiteOnOutput = true
    @Published var editing = false
    @Published var selectedRoomID: String?
    @Published var showHelp = false
    @Published var agent = ""
    @Published var client = ""
    @Published var notes = ""
    @Published var internalOverride: Double?
    @Published var externalOverride: Double?
    @Published var keyframes: [KeyframeNote] = []
    @Published var planIssues: [String] = []
    @Published var jobQuery = ""
    @Published var brand = AgencyBrand.beleef
    @Published var sitePhoto: UIImage?
    @Published var nextFloorName: String?
    var pendingJpegs: [String: Data] = [:]
    var undoStack: [[PlanRoom]] = []
    var redoStack: [[PlanRoom]] = []
    var waitingToPatchAddress = false
    var waitingToSubmit = false

    let place = PlaceStore()
    var completeScan: () -> Void = {}
    var resumeScan: () -> Void = {}
    var finishHome: () -> Void = {}
    var cancelScan: () -> Void = {}
    var keepScan: () -> Void = {}

    init() {
        if let url = Bundle.main.object(forInfoDictionaryKey: "BeleefUploadURL") as? String,
           UploadQueue.usableEndpoint(url) != nil {
            serverURL = url
        }
        savedScans = ScanArchive.list()
        canRecover = ScanArchive.hasUnrecoveredPartial()
        let mode: Bool
        if UserDefaults.standard.object(forKey: Self.testModeKey) == nil {
            mode = true
        } else {
            mode = UserDefaults.standard.bool(forKey: Self.testModeKey)
        }
        testMode = mode
        selectedStyles = mode ? Set(PlanStyle.allCases) : [.stone2d]
        phase = .home
        ScanArchive.installSyntheticSampleIfMissing()
        jobs = ScanArchive.loadJobs()
        if let stored = ScanArchive.loadBrand() { brand = stored }
        UploadQueue.shared.start()
    }

    var shownInternal: Double { internalOverride ?? PlanGeometry.round1(FloorPlanKit.internalArea(planRooms)) }
    var shownExternal: Double { externalOverride ?? PlanGeometry.round1(FloorPlanKit.externalArea(planRooms)) }

    func startScan() {
        homeTab = .home
        phase = .tips
    }

    func beginCapture() {
        homeTab = .home
        coach = CoachCopy.move
        if scanStartedAt == nil { scanStartedAt = Date() }
        phase = .scanning
    }

    func openAddress() {
        phase = .address
    }

    /// The model is already on this iPhone. The network stays in the background.
    func saveMyScan() {
        let line = addressLine1.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        addressLine1 = line
        statusLine = "Saved on this iPhone."
        phase = .site
        if let id = activeScanID {
            ScanArchive.updateAddress(id: id, line1: addressLine1, line2: addressLine2)
            waitingToPatchAddress = false
        } else {
            waitingToPatchAddress = true
        }
        savedScans = ScanArchive.list()
        autosave()
    }

    func noteExportReady() {
        flushKeyframes()
        autosave()
        guard let id = activeScanID else { return }
        if waitingToPatchAddress || phase == .templates || phase == .saved || phase == .plans {
            ScanArchive.updateAddress(id: id, line1: addressLine1, line2: addressLine2)
            waitingToPatchAddress = false
        }
    }

    func setTestMode(_ on: Bool) {
        testMode = on
        UserDefaults.standard.set(on, forKey: Self.testModeKey)
        if on {
            selectedStyles = Set(PlanStyle.allCases)
        } else {
            selectedStyles = [selectedStyles.sorted { $0.rawValue < $1.rawValue }.first ?? .stone2d]
        }
    }

    func chooseStyle(_ style: PlanStyle) {
        if testMode {
            if selectedStyles.contains(style) {
                guard selectedStyles.count > 1 else { return }
                selectedStyles.remove(style)
            } else {
                selectedStyles.insert(style)
            }
        } else {
            selectedStyles = [style]
        }
    }

    func submitOrder() {
        guard !selectedStyles.isEmpty else {
            statusLine = "Choose a plan."
            return
        }
        if planRooms.isEmpty {
            statusLine = "No rooms were read. Walk the home again."
            phase = .review
            return
        }
        let id = activeScanID ?? UUID().uuidString
        activeScanID = id
        let address = addressLine1.isEmpty ? "Untitled home" : addressLine1
        let job = makeJob(id: id, address: address, status: "Processing")
        if let index = jobs.firstIndex(where: { $0.id == id }) {
            jobs[index] = job
        } else {
            jobs.insert(job, at: 0)
        }
        phase = .drawing
        statusLine = "Processing"
        autosave()
        finishRender(id: id)
    }

    func finishRender(id: String) {
        let styles = selectedStyles
        let address = addressLine1
        let endpoint = serverURL
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            self.prepareGeometry()
            var pages: [(PlanStyle, UIImage)] = []
            for style in PlanStyle.allCases where styles.contains(style) {
                let image = self.renderPage(style)
                _ = FloorPlanKit.save(id: id, style: style, image: image)
                pages.append((style, image))
            }
            self.planPages = pages
            if let index = self.jobs.firstIndex(where: { $0.id == id }) {
                self.jobs[index].status = "Ready"
                self.jobs[index].draft = false
            }
            ScanArchive.saveOrder(id: id, templates: styles.map(\.rawValue), views: styles.map { $0 == .stone3d ? "3d" : "2d" })
            UploadQueue.shared.enqueue(id: id, endpoint: endpoint)
            self.savedScans = ScanArchive.list()
            self.autosave()
            self.notifyReady(address: address)
            self.statusLine = "Your floor plan is ready."
            if self.phase == .drawing { self.phase = .home }
        }
    }

    func openJob(_ job: ScanJob) {
        load(job)
        if job.status == "Draft" || job.draft {
            phase = .templates
            return
        }
        if job.status == "Processing" {
            phase = .drawing
            finishRender(id: job.id)
            return
        }
        guard job.status == "Ready" || FileManager.default.fileExists(atPath: ScanArchive.jsonURL(job.id).path) else { return }
        rebuildFromSavedScanIfNeeded()
        if planPages.isEmpty {
            planPages = FloorPlanKit.savedImages(id: job.id)
        }
        if planPages.isEmpty { regeneratePlans() }
        phase = .job
    }

    /// Redraws the floor plan from structure.json. The USDZ, structure file, and any video stay where they are.
    @discardableResult
    func rebuildFromSavedScanIfNeeded() -> Bool {
        guard let id = activeScanID else { return false }
        let derived = planRooms.contains { !$0.polygon.isEmpty }
        guard !derived else { return false }
        return rebuildFromSavedScan()
    }

    @discardableResult
    func rebuildFromSavedScan() -> Bool {
        guard let id = activeScanID else { return false }
        let url = ScanArchive.jsonURL(id)
        guard let data = try? Data(contentsOf: url) else {
            statusLine = "No saved RoomPlan structure for this job."
            return false
        }
        let rebuilt = FloorPlanKit.label(ScanLayout.rooms(fromJSON: data, floor: planRooms.first?.floor ?? "Ground floor"))
        guard !rebuilt.isEmpty else {
            statusLine = "The saved scan is still here, but no closed rooms could be read from it."
            return false
        }
        let current = ScanArchive.roomsFile(id)
        let backup = ScanArchive.folder(id).appendingPathComponent("rooms-before-regenerate.json")
        if FileManager.default.fileExists(atPath: current.path), !FileManager.default.fileExists(atPath: backup.path) {
            try? FileManager.default.copyItem(at: current, to: backup)
        }
        planRooms = rebuilt
        prepareGeometry()
        statusLine = id == ScanArchive.syntheticSampleID
            ? "Synthetic Cremorne sample redrawn. Not Belmore Rd."
            : "Floor plan redrawn from the saved scan."
        return true
    }

    func openSavedAndPlan(_ scan: SavedScan) {
        openSaved(scan)
        addressLine1 = scan.addressLine1
        addressLine2 = scan.addressLine2
        let stored = ScanArchive.loadRooms(id: scan.id)
        if !stored.isEmpty { planRooms = stored }
        guard rebuildFromSavedScanIfNeeded() || !planRooms.isEmpty else { return }
        if jobs.first(where: { $0.id == scan.id }) == nil {
            jobs.insert(makeJob(id: scan.id, address: scan.addressLine1, status: "Ready"), at: 0)
        }
        regeneratePlans()
        phase = .job
    }

    func load(_ job: ScanJob) {
        activeScanID = job.id
        addressLine1 = job.address
        agent = job.agent
        client = job.client
        notes = job.notes
        internalOverride = job.internalArea
        externalOverride = job.externalArea
        includeSite = job.includeSite
        showSiteOnOutput = job.includeSite
        keyframes = job.keyframes
        let stored = ScanArchive.loadRooms(id: job.id)
        if !stored.isEmpty { planRooms = stored }
        else if planRooms.isEmpty { planRooms = FloorPlanKit.sampleRooms() }
        if let image = UIImage(contentsOfFile: ScanArchive.folder(job.id).appendingPathComponent("site.jpg").path) {
            sitePhoto = image
        }
        if !job.styles.isEmpty {
            let styles = Set(job.styles.compactMap(PlanStyle.init(rawValue:)))
            if !styles.isEmpty { selectedStyles = styles }
        }
    }

    func rescanArea() {
        rescanning = true
        phase = .scanning
    }

    func finishRescan() {
        rescanning = false
        for index in reviewWalls.indices {
            reviewWalls[index].gap = false
        }
        prepareGeometry()
        phase = .review
        autosave()
    }

    func rememberRooms() {
        undoStack.append(planRooms)
        redoStack.removeAll()
    }

    func undoEdit() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(planRooms)
        planRooms = previous
    }

    func redoEdit() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(planRooms)
        planRooms = next
    }

    func applyHelp(_ tools: [HelpTool]) {
        rememberRooms()
        for tool in tools {
            if tool.tool == "set_site_plan" {
                includeSite = tool.include
                showSiteOnOutput = tool.include
                continue
            }
            guard let index = planRooms.firstIndex(where: { $0.name.compare(tool.match, options: .caseInsensitive) == .orderedSame }) else { continue }
            if tool.tool == "rename_room" {
                planRooms[index].name = tool.name
            } else if tool.tool == "set_size" {
                planRooms[index].width = tool.width
                planRooms[index].depth = tool.depth
            }
        }
        regeneratePlans()
    }

    func prepareGeometry() {
        planRooms = PlanGeometry.square(rooms: planRooms)
        reviewWalls = PlanGeometry.square(walls: reviewWalls)
        planIssues = PlanGeometry.issues(rooms: planRooms, walls: reviewWalls, statedInternal: internalOverride).map(\.message)
    }

    func renderPage(_ style: PlanStyle) -> UIImage {
        FloorPlanKit.render(
            style: style,
            rooms: planRooms,
            address: addressLine1,
            includeSite: includeSite && showSiteOnOutput && style != .stone3d,
            brand: brand,
            sitePhoto: sitePhoto,
            internalOverride: internalOverride,
            externalOverride: externalOverride
        )
    }

    func makeJob(id: String, address: String, status: String) -> ScanJob {
        ScanJob(
            id: id,
            address: address,
            status: status,
            agent: agent,
            client: client,
            notes: notes,
            internalArea: internalOverride,
            externalArea: externalOverride,
            styles: selectedStyles.map(\.rawValue),
            includeSite: includeSite,
            keyframes: keyframes,
            draft: status == "Draft"
        )
    }

    func refreshJobRecord() {
        guard let id = activeScanID, let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        let status = jobs[index].status
        jobs[index] = makeJob(id: id, address: addressLine1.isEmpty ? jobs[index].address : addressLine1, status: status)
    }

    func autosave() {
        refreshJobRecord()
        ScanArchive.saveJobs(jobs)
        if let id = activeScanID {
            ScanArchive.saveRooms(id: id, rooms: planRooms)
        }
        flushKeyframes()
        ScanArchive.saveBrand(brand)
    }

    func saveDraft() {
        let id = activeScanID ?? UUID().uuidString
        activeScanID = id
        prepareGeometry()
        let address = addressLine1.isEmpty ? "Untitled home" : addressLine1
        let job = makeJob(id: id, address: address, status: "Draft")
        if let index = jobs.firstIndex(where: { $0.id == id }) {
            jobs[index] = job
        } else {
            jobs.insert(job, at: 0)
        }
        phase = .home
        homeTab = .home
        statusLine = "Draft saved on this iPhone."
        autosave()
    }

    func useSitePhoto(_ image: UIImage) {
        sitePhoto = image
        siteSource = "drone"
        includeSite = true
        showSiteOnOutput = true
        guard let id = activeScanID, let data = image.jpegData(compressionQuality: 0.82) else { return }
        try? FileManager.default.createDirectory(at: ScanArchive.folder(id), withIntermediateDirectories: true)
        try? data.write(to: ScanArchive.folder(id).appendingPathComponent("site.jpg"), options: .atomic)
    }

    func useSatellite() {
        siteSource = "satellite"
        includeSite = true
        showSiteOnOutput = true
        sitePhoto = nil
    }

    func renameRoom(id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = planRooms.firstIndex(where: { $0.id == id }) else { return }
        rememberRooms()
        planRooms[index].name = trimmed
        renamingRoomID = nil
        prepareGeometry()
        autosave()
    }

    func addFloor() {
        rememberRooms()
        let names = Set(planRooms.map(\.floor))
        let floor: String
        if !names.contains("First floor") {
            floor = "First floor"
        } else if !names.contains("Second floor") {
            floor = "Second floor"
        } else {
            floor = "Third floor"
        }
        nextFloorName = floor
        planRooms.append(PlanRoom(id: UUID().uuidString, name: "", kind: "bedroom", floor: floor, x: 0, y: 0, width: 3.5, depth: 3.0, objects: ["bed"], confidence: 0.75))
        planRooms = FloorPlanKit.label(planRooms)
        prepareGeometry()
        statusLine = "\(floor) added. Scan that level, or keep this outline."
        showPlan2D = true
        phase = .review
        autosave()
    }

    func addOutdoor(_ kind: String) {
        rememberRooms()
        let floor = planRooms.first?.floor ?? "Ground floor"
        let maxX = planRooms.filter { $0.floor == floor }.map { $0.x + $0.width }.max() ?? 0
        let title: String
        let roomKind: String
        let width: Double
        let depth: Double
        switch kind {
        case "patio": title = "Patio"; roomKind = "patio"; width = 4; depth = 3
        case "deck": title = "Deck"; roomKind = "deck"; width = 3.2; depth = 2.4
        case "alfresco": title = "Alfresco"; roomKind = "alfresco"; width = 4; depth = 3.2
        case "garage": title = "Lock Up Garage"; roomKind = "garage"; width = 5.6; depth = 6.2
        case "pool": title = "Pool"; roomKind = "pool"; width = 4; depth = 2.4
        default: title = "Balcony"; roomKind = "balcony"; width = 1.8; depth = 4
        }
        planRooms.append(PlanRoom(id: UUID().uuidString, name: title, kind: roomKind, floor: floor, x: maxX, y: 0, width: width, depth: depth, objects: [], confidence: 0.8))
        prepareGeometry()
        showPlan2D = true
        phase = .review
        autosave()
    }

    func adoptScan(_ sketched: [PlanRoom]) {
        guard !sketched.isEmpty else { return }
        if planRooms.isEmpty {
            planRooms = FloorPlanKit.label(sketched)
        } else if let floor = nextFloorName {
            let tagged = sketched.map { room -> PlanRoom in
                var copy = room
                copy.floor = floor
                copy.id = UUID().uuidString
                copy.name = ""
                return copy
            }
            planRooms.append(contentsOf: tagged)
            planRooms = FloorPlanKit.label(planRooms)
            nextFloorName = nil
        }
        prepareGeometry()
        autosave()
    }

    func noteKeyframe(id: String, objects: [String], vision: [String], jpeg: Data?) {
        guard keyframes.count < 8, !keyframes.contains(where: { $0.id == id }) else { return }
        let kind = PlanGeometry.kind(for: objects, vision: vision)
        let named = FloorPlanKit.label([
            PlanRoom(id: id, name: "", kind: kind, floor: nextFloorName ?? "Ground floor", x: 0, y: 0, width: 3, depth: 3, objects: objects, confidence: PlanGeometry.confidence(objectCount: objects.count, openWall: false))
        ])[0]
        keyframes.append(KeyframeNote(id: id, label: named.name.isEmpty ? "Room" : named.name, objects: objects, vision: vision))
        if let jpeg { pendingJpegs[id] = jpeg }
        flushKeyframes()
    }

    func flushKeyframes() {
        guard let id = activeScanID, !pendingJpegs.isEmpty else { return }
        let dir = ScanArchive.folder(id).appendingPathComponent("keyframes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (key, data) in pendingJpegs {
            try? data.write(to: dir.appendingPathComponent("\(key).jpg"), options: .atomic)
        }
        pendingJpegs = [:]
    }

    func queueSupport(question: String, history: [(String, String)], jobID: String?) {
        let payload: [String: Any] = [
            "message": question,
            "escalate": true,
            "jobId": jobID ?? activeScanID ?? "",
            "appVersion": Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "",
            "device": UIDevice.current.model,
            "history": history.map { ["role": $0.0, "content": $0.1] },
        ]
        guard let endpoint = URL(string: serverURL), let url = URL(string: "/api/help", relativeTo: endpoint),
              let body = try? JSONSerialization.data(withJSONObject: payload) else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        URLSession.shared.dataTask(with: request).resume()
    }

    func regeneratePlans() {
        guard let id = activeScanID else { return }
        prepareGeometry()
        var pages: [(PlanStyle, UIImage)] = []
        for style in PlanStyle.allCases where selectedStyles.contains(style) {
            let image = renderPage(style)
            _ = FloorPlanKit.save(id: id, style: style, image: image)
            pages.append((style, image))
        }
        planPages = pages
        editing = false
        statusLine = "Saved again on this iPhone."
        autosave()
    }

    private func notifyReady(address: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Your floor plan is ready"
            content.body = address.isEmpty ? "Open Jobs to see it." : address
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            center.add(request)
        }
    }

    func backHome() {
        homeTab = .home
        scanStartedAt = nil
        phase = .home
        savedScans = ScanArchive.list()
        canRecover = ScanArchive.hasUnrecoveredPartial()
    }

    func recoverLastScan() {
        if PreviewFixture.enabled {
            PreviewFixture.finishRecover(self)
            return
        }
        statusLine = "Opening the scan saved on this iPhone…"
        Task {
            do {
                guard let data = ScanArchive.loadPartial() else {
                    await MainActor.run { self.statusLine = "No saved scan was found on this iPhone." }
                    return
                }
                let room = try await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: data)
                let structure = try await StructureBuilder(options: [.beautifyObjects]).capturedStructure(from: [room])
                let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
                let usdzURL = scratch.appendingPathComponent("home.usdz")
                try structure.export(to: usdzURL)
                let usdz = try Data(contentsOf: usdzURL)
                let json = try wrappedCapture(structure: structure)
                let saved = ScanArchive.saveExport(
                    usdz: usdz,
                    json: json,
                    addressLine1: addressLine1,
                    addressLine2: addressLine2
                )
                ScanArchive.markPartialRecovered()
                await MainActor.run {
                    self.activeScanID = saved.id
                    self.savedScans = ScanArchive.list()
                    self.canRecover = false
                    self.statusLine = "Recovered from this iPhone."
                    self.showPlan2D = false
                    self.phase = .saved
                    self.homeTab = .home
                }
            } catch {
                await MainActor.run {
                    self.canRecover = ScanArchive.hasUnrecoveredPartial()
                    self.statusLine = "The scan is still on this iPhone, but it could not be opened."
                }
            }
        }
    }

    func openSaved(_ scan: SavedScan) {
        activeScanID = scan.id
        statusLine = scan.uploadState == "queued" ? "Saved, uploading when online." : "Saved on this iPhone."
        showPlan2D = false
        phase = .saved
        homeTab = .home
    }

    func wrappedCapture(structure: CapturedStructure) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let structureData = try encoder.encode(structure)
        let structureJSON = try JSONSerialization.jsonObject(with: structureData)
        var beleef: [String: Any] = [
            "addressLine1": addressLine1.isEmpty ? "Untitled scan" : addressLine1,
            "addressLine2": addressLine2,
            "agencyName": "Beleef",
            "logoText": "Beleef",
            "captureMethod": "roomplan-lidar",
            "deviceModel": UIDevice.current.model,
            "level": "Whole home",
            "capturedAt": ISO8601DateFormatter().string(from: Date()),
            "disclaimer": "Indicative only. Dimensions to scanned wall surfaces. Not for construction.",
        ]
        if let headingDegrees = place.headingDegrees {
            beleef["cameraFacingHeadingDeg"] = headingDegrees
        }
        let payload: [String: Any] = ["structure": structureJSON, "beleef": beleef]
        return try JSONSerialization.data(withJSONObject: payload)
    }
}
