import ARKit
import RealityKit
import RoomPlan
import SwiftUI
import UIKit

/// What the scan screen shows. Owned by SwiftUI, driven by ScanViewController.
@MainActor
final class ScanSession: ObservableObject {
    enum Phase: Equatable {
        case scanning
        case paused(String)
        /// Building the plan from what was scanned so far.
        case processing
        /// The preview is ready. The user can resume or save.
        case review
        case failed(String)
    }

    @Published var phase: Phase = .scanning
    @Published var coach = CoachCopy.move
    @Published var warning: String?
    @Published var wallCount = 0
    /// Wall ends the scan hasn't joined to anything yet, counted live while scanning.
    @Published var looseEndCount = 0
    /// Gaps in the walls, as the user would count them.
    var gapCount: Int { (looseEndCount + 1) / 2 }
    @Published var startedAt = Date()
    /// The walls read so far, seen from above, for the small map on the scan screen.
    @Published var map = ScanMap()
    /// Plan preview built from the scan so far.
    @Published var preview: [Floor] = []
    /// The LiDAR shape of the home, for the 3D review.
    @Published var meshData: Data?
    /// The finished scan, ready to save as a home.
    private(set) var scanJSON: Data?
    private(set) var usdz: Data?

    let place = PlaceStore()
    /// The video of this scan, for an inspection report from the same walk.
    let video = ScanVideoRecorder()
    /// A frame just looked like it shows damage. Clears itself after a few seconds.
    @Published var damageCue = false

    // Set by the view controller.
    var onComplete: () -> Void = {}
    var onResume: () -> Void = {}
    var onCancel: () -> Void = {}

    /// Sizes typed on the review for rooms the scanner couldn't complete, by room name.
    var enteredSizes: [String: (width: Double, depth: Double)] = [:]

    func complete() { onComplete() }
    func resume() { onResume() }
    func cancel() { onCancel() }

    func finished(json: Data, usdz: Data?) {
        scanJSON = json
        self.usdz = usdz
        // On disk straight away, so nothing is lost if the app closes before the home is saved.
        ScanViewController.savePending(json: json, usdz: usdz)
        var floors = ScanParser.parse(json).map { PlanBuilder.build($0).floors } ?? []
        // The app finishes the plan itself, so every room has a size before anyone leaves the house.
        for i in floors.indices {
            floors[i].completePlan()
            // A size typed on the review survives scanning a bit more.
            for (name, size) in enteredSizes {
                guard let room = floors[i].rooms.first(where: { ApproximateText.name($0) == name && $0.isApproximate }) else { continue }
                if floors[i].setRoomExtent(room.id, horizontal: true, to: size.width),
                   floors[i].setRoomExtent(room.id, horizontal: false, to: size.depth) {
                    floors[i].confirmRoom(room.id)
                }
            }
        }
        preview = floors
        phase = preview.isEmpty ? .failed("No walls were read. Resume and walk the edge of each room.") : .review
    }

    /// RoomPlan's structure, wrapped with what we know about the capture.
    nonisolated static func wrap(structure: CapturedStructure, heading: Double?) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let body = try JSONSerialization.jsonObject(with: try encoder.encode(structure))
        var meta: [String: Any] = [
            "captureMethod": "roomplan-lidar",
            "deviceModel": UIDevice.current.model,
            "capturedAt": ISO8601DateFormatter().string(from: Date()),
        ]
        if let heading { meta["cameraFacingHeadingDeg"] = heading }
        return try JSONSerialization.data(withJSONObject: ["structure": body, "beleef": meta])
    }
}

/// What the small map on the scan screen draws: walls from above, in metres, in the scan's own axes.
struct ScanMap: Equatable {
    struct Wall: Equatable {
        var a: CGPoint
        var b: CGPoint
    }
    var walls: [Wall] = []
    /// Wall ends that don't meet anything yet.
    var loose: [CGPoint] = []
    var phone: CGPoint?
    /// The way the camera faces, as an angle on the map (radians, from +x towards +y).
    var facing: Double = 0
}

/// Writes the mid-scan safety copy, one at a time, away from the camera.
private let scanCheckpointQueue = DispatchQueue(label: "scan.checkpoint", qos: .utility)

/// One continuous RoomPlan capture for the whole home, stairs and upper levels included.
///
/// A single ARSession is shared by RoomPlan and an ARView that draws the LiDAR mesh as a fine
/// white wireframe. RoomCaptureView is not used, so there are no object boxes or wall outlines.
/// Adapted from the earlier CaptureViewController.
final class ScanViewController: UIViewController, RoomCaptureSessionDelegate {
    let session: ScanSession
    private let arSession = ARSession()
    private lazy var roomSession = RoomCaptureSession(arSession: arSession)
    private var arView: ARView!
    private let meshRoot = AnchorEntity(world: matrix_identity_float4x4)
    private var wireEntities: [ModelEntity] = []
    private var washEntities: [ModelEntity] = []
    private var displayLink: CADisplayLink?
    private var cachedTriangles: [LidarMesh.Triangle] = []
    private var lastWireAt: TimeInterval = 0
    private var lastWashAt: TimeInterval = 0
    private var meshAttempts = 0
    private var lastMeshAttempt: TimeInterval = 0
    private var occlusionOn = false

    private var rooms: [CapturedRoom] = []
    private var running = false
    private var cancelled = false
    private var lastGapCheck: CFTimeInterval = 0
    /// When what has been scanned so far was last written to disk, in case the app is closed mid-scan.
    private var lastCheckpoint: CFTimeInterval = 0
    private var lastMapAt: CFTimeInterval = 0
    private var lastPhoneAt: CFTimeInterval = 0
    /// Walls from stretches of the walk that have already ended (after a pause or "Keep scanning").
    private var earlierSegments: [ScanMap.Wall] = []
    private var completing = false
    private var interrupted = false
    private var origin: SIMD3<Float>?
    private var lastCamera: SIMD3<Float>?
    private var lastStamp: TimeInterval?
    private var speed: Float = 0
    private var trackingNormal = false
    private var shownTip = false
    private var tipUntil: Date?
    private var instruction: RoomCaptureSession.Instruction = .normal
    private var observers: [NSObjectProtocol] = []
    private var viewport = CGSize.zero
    private var heading: Double?
    /// Running sum of compass readings taken all through the scan, as a direction (east, north part),
    /// each weighted by how sure the compass was. One reading indoors can be well out; many are not.
    private var headingSum = (x: 0.0, y: 0.0)
    private var headingSeen = 0

    init(session: ScanSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private lazy var wireMaterial = UnlitMaterial(color: .white)
    private lazy var washMaterials: [UnlitMaterial] = LidarMesh.washOpacities.map { opacity in
        var m = UnlitMaterial(color: UIColor(red: 0.62, green: 0.70, blue: 0.98, alpha: 1))
        m.blending = .transparent(opacity: .init(scale: opacity))
        return m
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        arView = ARView(frame: view.bounds, cameraMode: .ar, automaticallyConfigureSession: false)
        arView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        arView.environment.background = .cameraFeed()
        arView.renderOptions.formUnion([.disableMotionBlur, .disableDepthOfField, .disablePersonOcclusion])
        // Bind the one session before the view is on screen so ARView never starts its own.
        arView.session = arSession
        arView.scene.addAnchor(meshRoot)
        view.addSubview(arView)
        roomSession.delegate = self

        session.onComplete = { [weak self] in self?.complete() }
        session.onResume = { [weak self] in self?.resume() }
        session.onCancel = { [weak self] in self?.cancel() }
        session.place.start()

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.pauseForBackground()
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.returnFromBackground()
        })
    }

    deinit {
        displayLink?.invalidate()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        UIApplication.shared.isIdleTimerDisabled = false
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        viewport = view.bounds.size
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // RoomPlan crashes if run() happens before the view is on screen.
        if !running, session.phase == .scanning { start() }
    }

    // MARK: Session control

    private func start() {
        cancelled = false
        running = true
        interrupted = false
        completing = false
        meshAttempts = 0
        // A fresh scan starts its own safety copy.
        if rooms.isEmpty { Self.clearCheckpoint() }
        lastCheckpoint = CACurrentMediaTime()
        UIApplication.shared.isIdleTimerDisabled = true
        UIDevice.current.isBatteryMonitoringEnabled = true
        let world = ARWorldTrackingConfiguration()
        world.planeDetection = [.horizontal, .vertical]
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            world.sceneReconstruction = .mesh
        }
        // Keep the world origin when resuming, so new rooms line up with the old ones.
        arSession.run(world, options: [])
        var config = RoomCaptureSession.Configuration()
        config.isCoachingEnabled = false
        roomSession.run(configuration: config)
        session.video.onDamage = { [weak self] in self?.showDamageCue() }
        session.video.start(session: arSession)
        startDisplayLink()
        Task { @MainActor in self.session.phase = .scanning }
    }

    private func complete() {
        guard running else {
            // Already stopped (for example after an interruption): build from what we have.
            if session.meshData == nil, let mesh = MeshArchive.encode(cachedTriangles) { session.meshData = mesh }
            completing = true
            Task { await exportStructure() }
            return
        }
        completing = true
        running = false
        stopDisplayLink()
        session.video.pause()
        // Keep the whole LiDAR shape for the 3D review before the drawn wireframe is cleared.
        let mesh = MeshArchive.capture(from: arSession) ?? MeshArchive.encode(cachedTriangles)
        if let mesh { session.meshData = mesh }
        clearMesh()
        UIApplication.shared.isIdleTimerDisabled = false
        Task { @MainActor in self.session.phase = .processing }
        // didEndWith arrives next, then the export runs.
        roomSession.stop(pauseARSession: false)
    }

    private func resume() {
        Task { @MainActor in
            self.session.coach = CoachCopy.relocalize
            self.session.phase = .scanning
        }
        start()
    }

    /// Each wall as a line seen from above: its two ends in metres (x, z).
    nonisolated static func segments(of walls: [CapturedRoom.Surface]) -> [ScanMap.Wall] {
        var segs: [ScanMap.Wall] = []
        for w in walls {
            let c = w.transform.columns.3, x = w.transform.columns.0
            let centre = SIMD2<Float>(c.x, c.z)
            let axis = SIMD2<Float>(x.x, x.z)
            let len = simd_length(axis)
            guard len > 0.0001, w.dimensions.x > 0.15 else { continue }
            let half = axis / len * (w.dimensions.x / 2)
            let a = centre - half, b = centre + half
            segs.append(ScanMap.Wall(a: CGPoint(x: CGFloat(a.x), y: CGFloat(a.y)), b: CGPoint(x: CGFloat(b.x), y: CGFloat(b.y))))
        }
        return segs
    }

    /// Wall ends that neither meet another wall's end nor stop against another wall's side.
    nonisolated static func loosePoints(in segs: [ScanMap.Wall]) -> [CGPoint] {
        var loose: [CGPoint] = []
        for i in segs.indices {
            for p in [segs[i].a, segs[i].b] {
                var joined = false
                for j in segs.indices where j != i {
                    let o = segs[j]
                    let dx = o.b.x - o.a.x, dy = o.b.y - o.a.y
                    let len2 = dx * dx + dy * dy
                    var t: CGFloat = 0
                    if len2 > 0 { t = max(0, min(1, ((p.x - o.a.x) * dx + (p.y - o.a.y) * dy) / len2)) }
                    let qx = o.a.x + dx * t, qy = o.a.y + dy * t
                    let d = ((p.x - qx) * (p.x - qx) + (p.y - qy) * (p.y - qy)).squareRoot()
                    if d < 0.4 { joined = true; break }
                }
                if !joined { loose.append(p) }
            }
        }
        return loose
    }

    nonisolated static func looseEnds(in walls: [CapturedRoom.Surface]) -> Int {
        loosePoints(in: segments(of: walls)).count
    }

    private func showDamageCue() {
        session.damageCue = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            self?.session.damageCue = false
        }
    }

    private func cancel() {
        cancelled = true
        running = false
        stopDisplayLink()
        // The video is finished or discarded by whoever asked for the cancel.
        session.video.pause()
        clearMesh()
        roomSession.stop(pauseARSession: true)
        UIApplication.shared.isIdleTimerDisabled = false
        rooms.removeAll()
        earlierSegments.removeAll()
    }

    private func pauseForBackground() {
        guard running, !completing else { return }
        interrupted = true
        running = false
        stopDisplayLink()
        session.video.pause()
        roomSession.stop(pauseARSession: true)
        Task { @MainActor in
            self.session.phase = .paused("The screen locked. Your scan is still here.")
            self.session.coach = CoachCopy.relocalize
        }
    }

    private func returnFromBackground() {
        guard interrupted, !completing else { return }
        resume()
    }

    // MARK: RoomCaptureSessionDelegate

    func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        let frame = session.arSession.currentFrame
        let walls = room.walls.count
        // Count loose wall ends at most once a second: cheap, and it tells the user about gaps while
        // they are still standing in the house.
        var loose: Int?
        let now = CACurrentMediaTime()
        if now - lastGapCheck >= 1 {
            lastGapCheck = now
            loose = Self.looseEnds(in: room.walls)
        }
        // The small map is redrawn at most twice a second.
        var live: [ScanMap.Wall]?
        if now - lastMapAt >= 0.5 {
            lastMapAt = now
            live = Self.segments(of: room.walls)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.session.wallCount = walls
            if let loose { self.session.looseEndCount = loose }
            if let live {
                let all = self.earlierSegments + live
                self.session.map.walls = all
                self.session.map.loose = Self.loosePoints(in: all)
            }
            // Every 20 seconds what has been scanned so far goes to disk, so closing the app loses very little.
            if self.running, now - self.lastCheckpoint >= 20 {
                self.lastCheckpoint = now
                Self.saveCheckpoint(self.rooms + [room])
            }
            if let frame {
                self.noteHeading(frame)
                self.trackSpeed(frame)
                self.noteTracking(frame)
                self.noteConditions(frame)
            }
        }
    }

    func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        DispatchQueue.main.async { [weak self] in
            self?.instruction = instruction
            self?.publishCoach()
        }
    }

    func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: Error?) {
        // After the scan was approved or discarded there is nothing left to protect.
        if !cancelled { Self.savePartial(data) }
        Task {
            if let room = try? await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: data) {
                let segs = Self.segments(of: room.walls)
                await MainActor.run {
                    self.rooms.append(room)
                    // Kept on the map when scanning carries on.
                    self.earlierSegments.append(contentsOf: segs)
                    // Every stretch so far, not only the last one, is safe on disk (also when the app goes to the background).
                    if !self.cancelled { Self.saveCheckpoint(self.rooms) }
                }
            }
            if self.completing {
                await self.exportStructure()
            } else if let error {
                await MainActor.run {
                    self.running = false
                    self.stopDisplayLink()
                    self.session.phase = .paused(Self.friendly(error))
                }
            }
        }
    }

    /// Joins every stretch of the walk into one structure, then writes JSON and USDZ.
    private func exportStructure() async {
        let captured = await MainActor.run { self.rooms }
        guard !captured.isEmpty else {
            await MainActor.run { self.session.phase = .failed("Nothing was scanned yet. Resume and walk a wall.") }
            return
        }
        do {
            let structure = try await StructureBuilder(options: [.beautifyObjects]).capturedStructure(from: captured)
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).usdz")
            try structure.export(to: tmp)
            let usdz = try? Data(contentsOf: tmp)
            try? FileManager.default.removeItem(at: tmp)
            let heading = await MainActor.run { self.heading }
            let json = try ScanSession.wrap(structure: structure, heading: heading)
            await MainActor.run {
                self.completing = false
                // The scan stays marked as unsaved until a home is made from it or the user discards it.
                self.session.finished(json: json, usdz: usdz)
            }
        } catch {
            await MainActor.run {
                self.completing = false
                self.session.phase = .failed("The scan is saved on this iPhone but couldn't be joined up. Resume and scan a little more.")
            }
        }
    }

    // MARK: North

    /// Records which compass bearing RoomPlan's −Z points at, from the first steady frame
    /// where the compass has a reading. The phone's heading is the way the camera faces, so the
    /// camera's own angle from −Z is taken off.
    private func noteHeading(_ frame: ARFrame) {
        guard case .normal = frame.camera.trackingState,
              let compass = session.place.headingDegrees else { return }
        // Each compass reading is used once, and a poor one (near steel, appliances) is left out.
        let count = session.place.headingCount
        guard count != headingSeen else { return }
        headingSeen = count
        let accuracy = session.place.headingAccuracy
        guard accuracy <= 45 else { return }
        let back = frame.camera.transform.columns.2
        let fx = -Double(back.x), fz = -Double(back.z)
        guard (fx * fx + fz * fz) > 0.25 else { return } // phone pointing at floor or ceiling
        let cameraFromMinusZ = atan2(fx, -fz) * 180 / .pi  // clockwise, seen from above
        let reading = (compass - cameraFromMinusZ) * .pi / 180
        let weight = 1 / max(5, accuracy)
        headingSum.x += sin(reading) * weight
        headingSum.y += cos(reading) * weight
        guard abs(headingSum.x) + abs(headingSum.y) > 1e-9 else { return }
        var h = atan2(headingSum.x, headingSum.y) * 180 / .pi
        h = h.truncatingRemainder(dividingBy: 360)
        heading = h < 0 ? h + 360 : h
    }

    // MARK: Coaching

    private func trackSpeed(_ frame: ARFrame) {
        let c = frame.camera.transform.columns.3
        let p = SIMD3<Float>(c.x, c.y, c.z)
        if origin == nil { origin = p }
        if let last = lastCamera, let stamp = lastStamp {
            let dt = frame.timestamp - stamp
            if dt > 0.08 {
                speed = simd_distance(p, last) / Float(dt)
                lastCamera = p
                lastStamp = frame.timestamp
            }
        } else {
            lastCamera = p
            lastStamp = frame.timestamp
        }
    }

    private func noteTracking(_ frame: ARFrame) {
        switch frame.camera.trackingState {
        case .normal:
            trackingNormal = true
            publishCoach()
        case .limited(let reason):
            trackingNormal = false
            switch reason {
            case .excessiveMotion: session.coach = CoachCopy.slower
            case .insufficientFeatures: session.coach = CoachCopy.dark
            case .relocalizing: session.coach = CoachCopy.relocalize
            case .initializing: session.coach = CoachCopy.move
            @unknown default: session.coach = CoachCopy.slower
            }
        case .notAvailable:
            trackingNormal = false
            session.coach = CoachCopy.relocalize
        }
    }

    private func noteConditions(_ frame: ARFrame) {
        var notes: [String] = []
        if let lux = frame.lightEstimate?.ambientIntensity, lux < 80 { notes.append(CoachCopy.dark) }
        let battery = UIDevice.current.batteryLevel
        if battery >= 0, battery < 0.2 { notes.append(CoachCopy.battery) }
        let thermal = ProcessInfo.processInfo.thermalState
        if thermal == .serious || thermal == .critical { notes.append(CoachCopy.hot) }
        session.warning = notes.first
    }

    /// "Move iPhone to start" until the phone moves, one short tip, then quiet unless needed.
    private func publishCoach() {
        switch instruction {
        case .slowDown:
            session.coach = CoachCopy.slow
            return
        case .turnOnLight, .lowTexture:
            session.coach = CoachCopy.dark
            return
        default:
            break
        }
        if speed > 0.7 {
            session.coach = CoachCopy.slower
            return
        }
        guard trackingNormal else { return }
        let moved = lastCamera.flatMap { p in origin.map { simd_distance(p, $0) > 0.25 } } ?? false
        if !moved {
            session.coach = CoachCopy.move
            return
        }
        if !shownTip {
            shownTip = true
            tipUntil = Date().addingTimeInterval(4)
            session.coach = CoachCopy.brief
            return
        }
        if let tipUntil, Date() < tipUntil { return }
        session.coach = ""
    }

    private static func friendly(_ error: Error) -> String {
        let text = error.localizedDescription.lowercased()
        if text.contains("hot") || text.contains("thermal") { return CoachCopy.hot }
        if text.contains("light") || text.contains("feature") { return CoachCopy.dark }
        return "Tracking was lost. Your scan is still here."
    }

    // MARK: Mesh drawing

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tickMesh))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 12, preferred: 10)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func tickMesh() {
        guard running, let frame = arSession.currentFrame else { return }
        enableMeshIfNeeded()
        let now = CACurrentMediaTime()
        if now - lastPhoneAt >= 0.5 {
            lastPhoneAt = now
            let t = frame.camera.transform
            // The camera looks along −Z of its own axes.
            let fx = -Double(t.columns.2.x), fz = -Double(t.columns.2.z)
            session.map.phone = CGPoint(x: CGFloat(t.columns.3.x), y: CGFloat(t.columns.3.z))
            if fx * fx + fz * fz > 0.04 { session.map.facing = atan2(fz, fx) }
        }
        if now - lastWireAt > 0.45 {
            lastWireAt = now
            let anchors = frame.anchors.compactMap { $0 as? ARMeshAnchor }
            if !anchors.isEmpty {
                cachedTriangles = LidarMesh.triangles(from: anchors, limit: 12_000)
                let descriptors = LidarMesh.wireDescriptors(triangles: cachedTriangles)
                if !descriptors.isEmpty { present(descriptors, material: wireMaterial, into: &wireEntities) }
            }
        }
        if now - lastWashAt > 0.22 {
            lastWashAt = now
            presentWash(frame)
        }
    }

    /// If RoomPlan hasn't turned on the LiDAR mesh, add it to the same session's configuration.
    private func enableMeshIfNeeded() {
        guard let config = arSession.configuration as? ARWorldTrackingConfiguration else { return }
        if config.sceneReconstruction.contains(.mesh) || !cachedTriangles.isEmpty {
            if !occlusionOn {
                arView.environment.sceneUnderstanding.options = [.occlusion]
                occlusionOn = true
            }
            return
        }
        let now = CACurrentMediaTime()
        guard meshAttempts < 3, now - lastMeshAttempt > 1.5 else { return }
        meshAttempts += 1
        lastMeshAttempt = now
        config.sceneReconstruction.insert(.mesh)
        arSession.run(config, options: [])
    }

    private func present(_ descriptors: [MeshDescriptor], material: UnlitMaterial, into store: inout [ModelEntity]) {
        for e in store { e.removeFromParent() }
        store.removeAll(keepingCapacity: true)
        for d in descriptors {
            guard let mesh = try? MeshResource.generate(from: [d]) else { continue }
            let entity = ModelEntity(mesh: mesh, materials: [material])
            meshRoot.addChild(entity)
            store.append(entity)
        }
    }

    private func presentWash(_ frame: ARFrame) {
        let cam = frame.camera.transform
        let position = SIMD3<Float>(cam.columns.3.x, cam.columns.3.y, cam.columns.3.z)
        let forward = simd_normalize(-SIMD3<Float>(cam.columns.2.x, cam.columns.2.y, cam.columns.2.z))
        let size = viewport
        let orientation = view.window?.windowScene?.interfaceOrientation ?? .portrait
        let bands = LidarMesh.washDescriptors(triangles: cachedTriangles, cameraPosition: position,
                                              cameraForward: forward, viewport: size) { point in
            frame.camera.projectPoint(point, orientation: orientation, viewportSize: size)
        }
        for e in washEntities { e.removeFromParent() }
        washEntities.removeAll(keepingCapacity: true)
        for (i, descriptors) in bands.enumerated() where i < washMaterials.count {
            for d in descriptors {
                guard let mesh = try? MeshResource.generate(from: [d]) else { continue }
                let entity = ModelEntity(mesh: mesh, materials: [washMaterials[i]])
                meshRoot.addChild(entity)
                washEntities.append(entity)
            }
        }
    }

    private func clearMesh() {
        cachedTriangles = []
        for e in wireEntities + washEntities { e.removeFromParent() }
        wireEntities.removeAll()
        washEntities.removeAll()
    }

    // MARK: Crash safety

    nonisolated static var partialURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("partial-scan.room")
    }

    nonisolated private static var usedMark: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("partial-scan.recovered")
    }

    nonisolated private static var checkpointURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("scan-checkpoint.json")
    }

    /// Writes every stretch scanned so far, off the main thread. The newest write wins.
    nonisolated static func saveCheckpoint(_ rooms: [CapturedRoom]) {
        guard !rooms.isEmpty else { return }
        scanCheckpointQueue.async {
            guard let data = try? JSONEncoder().encode(rooms) else { return }
            try? data.write(to: checkpointURL, options: .atomic)
            try? FileManager.default.removeItem(at: usedMark)
        }
    }

    nonisolated static func clearCheckpoint() {
        scanCheckpointQueue.async { try? FileManager.default.removeItem(at: checkpointURL) }
    }

    nonisolated static func savePartial(_ data: CapturedRoomData) {
        guard let archived = try? NSKeyedArchiver.archivedData(withRootObject: data, requiringSecureCoding: true) else { return }
        try? archived.write(to: partialURL, options: .atomic)
        try? FileManager.default.removeItem(at: usedMark)
    }

    nonisolated private static var pendingJSON: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("pending-scan.json")
    }

    nonisolated private static var pendingUSDZ: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("pending-scan.usdz")
    }

    /// The whole finished scan, kept until it becomes a home.
    nonisolated static func savePending(json: Data, usdz: Data?) {
        try? json.write(to: pendingJSON, options: .atomic)
        if let usdz { try? usdz.write(to: pendingUSDZ, options: .atomic) }
        try? FileManager.default.removeItem(at: usedMark)
    }

    /// Called once a home has been made from the scan, or the user chose to discard it.
    nonisolated static func markPartialUsed() {
        try? Data().write(to: usedMark)
        try? FileManager.default.removeItem(at: pendingJSON)
        try? FileManager.default.removeItem(at: pendingUSDZ)
        clearCheckpoint()
    }

    nonisolated static var hasUnsavedPartial: Bool {
        let fm = FileManager.default
        return (fm.fileExists(atPath: partialURL.path) || fm.fileExists(atPath: pendingJSON.path)
                || fm.fileExists(atPath: checkpointURL.path))
            && !fm.fileExists(atPath: usedMark.path)
    }

    /// Rebuilds the last scan if the app closed before it was saved.
    nonisolated static func recoverPartial() async -> (json: Data, usdz: Data?)? {
        // The whole finished scan, if the app closed after scanning but before the home was saved.
        if let json = try? Data(contentsOf: pendingJSON) {
            let usdz = try? Data(contentsOf: pendingUSDZ)
            markPartialUsed()
            return (json, usdz)
        }
        // Everything scanned up to the last 20-second safety copy, if the app closed in the middle of a scan.
        if let saved = try? Data(contentsOf: checkpointURL),
           let rooms = try? JSONDecoder().decode([CapturedRoom].self, from: saved), !rooms.isEmpty,
           let structure = try? await StructureBuilder(options: [.beautifyObjects]).capturedStructure(from: rooms),
           let json = try? ScanSession.wrap(structure: structure, heading: nil) {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).usdz")
            try? structure.export(to: tmp)
            let usdz = try? Data(contentsOf: tmp)
            markPartialUsed()
            return (json, usdz)
        }
        guard let raw = try? Data(contentsOf: partialURL),
              // Same call the earlier app used to read this file back.
              let data = (try? NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(raw)) as? CapturedRoomData,
              let room = try? await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: data),
              let structure = try? await StructureBuilder(options: [.beautifyObjects]).capturedStructure(from: [room]),
              let json = try? ScanSession.wrap(structure: structure, heading: nil) else { return nil }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).usdz")
        try? structure.export(to: tmp)
        let usdz = try? Data(contentsOf: tmp)
        markPartialUsed()
        return (json, usdz)
    }
}

/// SwiftUI wrapper.
struct ScanCameraView: UIViewControllerRepresentable {
    let session: ScanSession

    func makeUIViewController(context: Context) -> ScanViewController { ScanViewController(session: session) }
    func updateUIViewController(_ controller: ScanViewController, context: Context) {}
}
