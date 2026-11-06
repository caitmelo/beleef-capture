import ARKit
import CoreImage
import RealityKit
import RoomPlan
import UIKit
import Vision

/// One ARSession, created here, is handed to both RoomPlan and the ARView.
/// RoomCaptureView is not used: it would draw object boxes and wall outlines.
final class CaptureViewController: UIViewController, RoomCaptureSessionDelegate {
    var model: CaptureModel?
    private let arSession = ARSession()
    private lazy var roomSession = RoomCaptureSession(arSession: arSession)
    private var arView: ARView!
    private let meshRoot = AnchorEntity(world: matrix_identity_float4x4)
    private var wireEntities: [ModelEntity] = []
    private var washEntities: [ModelEntity] = []
    private var displayLink: CADisplayLink?
    private var cameraAttached = false
    private var cachedTriangles: [LidarMesh.Triangle] = []
    private var lastWireAt: TimeInterval = 0
    private var lastWashAt: TimeInterval = 0
    private var meshAttempts = 0
    private var lastMeshAttempt: TimeInterval = 0
    private var occlusionOn = false
    private var trackingNormal = false
    private var showedBriefTip = false
    private var briefTipUntil: Date?
    private var liveInstruction: RoomCaptureSession.Instruction = .normal
    private var rooms: [CapturedRoom] = []
    private var latest: CapturedRoom?
    private var finishing = false
    private var reviewing = false
    private var sessionRunning = false
    private var origin: SIMD3<Float>?
    private var lastCamera: SIMD3<Float>?
    private var lastStamp: TimeInterval?
    private var speed: Float = 0
    private var viewport = CGSize.zero
    private var observers: [NSObjectProtocol] = []
    private var idleDisabled = false
    private var pausedBySystem = false
    private var recovering = false
    private var autoAttempts = 0
    private var normalSince: Date?
    private var lastData: CapturedRoomData?
    private var exportTask: Task<Void, Never>?
    private var lastKeyframeAt = Date.distantPast

    private lazy var wireMaterial: UnlitMaterial = {
        UnlitMaterial(color: .white)
    }()

    private lazy var washMaterials: [UnlitMaterial] = LidarMesh.washOpacities.map { opacity in
        var material = UnlitMaterial(color: UIColor(red: 0.62, green: 0.70, blue: 0.98, alpha: 1))
        material.blending = .transparent(opacity: .init(scale: opacity))
        return material
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        arView = ARView(frame: view.bounds, cameraMode: .ar, automaticallyConfigureSession: false)
        arView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        arView.automaticallyConfigureSession = false
        arView.environment.background = .cameraFeed()
        arView.renderOptions.insert(.disableMotionBlur)
        arView.renderOptions.insert(.disableDepthOfField)
        arView.renderOptions.insert(.disablePersonOcclusion)
        // Bind the view to the one session before it is on screen, so ARView
        // never starts a session of its own. Do not touch arSession.delegate.
        arView.session = arSession
        arView.scene.addAnchor(meshRoot)
        cameraAttached = true
        view.addSubview(arView)
        roomSession.delegate = self
        model?.completeScan = { [weak self] in self?.complete() }
        model?.resumeScan = { [weak self] in self?.resume() }
        model?.finishHome = { [weak self] in self?.finish() }
        model?.cancelScan = { [weak self] in self?.cancel() }
        model?.keepScan = { [weak self] in self?.keepPartial() }
        observeInterruptions()
    }

    deinit {
        displayLink?.invalidate()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        if idleDisabled {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private func observeInterruptions() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.pauseForBackground()
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.returnFromBackground()
        })
    }

    private func setIdleTimer(disabled: Bool) {
        idleDisabled = disabled
        UIApplication.shared.isIdleTimerDisabled = disabled
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        viewport = view.bounds.size
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // RoomPlan crashes if run() happens before the view is on screen.
        if !sessionRunning, !reviewing {
            startSession()
        }
    }

    private func startSession() {
        sessionRunning = true
        pausedBySystem = false
        recovering = false
        meshAttempts = 0
        setIdleTimer(disabled: true)
        UIDevice.current.isBatteryMonitoringEnabled = true
        let world = ARWorldTrackingConfiguration()
        world.planeDetection = [.horizontal, .vertical]
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            world.sceneReconstruction = .mesh
        }
        arSession.run(world)
        var configuration = RoomCaptureSession.Configuration()
        configuration.isCoachingEnabled = false
        roomSession.run(configuration: configuration)
        startDisplayLink()
    }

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
        guard sessionRunning, !reviewing, cameraAttached else { return }
        guard let frame = arSession.currentFrame else { return }
        enableMeshIfNeeded()
        let now = CACurrentMediaTime()
        if now - lastWireAt > 0.45 {
            lastWireAt = now
            let anchors = frame.anchors.compactMap { $0 as? ARMeshAnchor }
            if !anchors.isEmpty {
                cachedTriangles = LidarMesh.triangles(from: anchors, limit: 12_000)
                let descriptors = LidarMesh.wireDescriptors(triangles: cachedTriangles)
                if !descriptors.isEmpty {
                    present(descriptors, material: wireMaterial, into: &wireEntities)
                }
            }
        }
        if now - lastWashAt > 0.22 {
            lastWashAt = now
            presentWash(frame)
        }
    }

    /// RoomPlan's session is the only one running. If it has not turned on the
    /// LiDAR mesh yet, add that flag to its configuration and keep the same session.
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
        for entity in store { entity.removeFromParent() }
        store.removeAll(keepingCapacity: true)
        for descriptor in descriptors {
            guard let mesh = try? MeshResource.generate(from: [descriptor]) else { continue }
            let entity = ModelEntity(mesh: mesh, materials: [material])
            meshRoot.addChild(entity)
            store.append(entity)
        }
    }

    private func presentWash(_ frame: ARFrame) {
        let camera = frame.camera.transform
        let position = SIMD3<Float>(camera.columns.3.x, camera.columns.3.y, camera.columns.3.z)
        let forward = simd_normalize(-SIMD3<Float>(camera.columns.2.x, camera.columns.2.y, camera.columns.2.z))
        let size = viewport
        let orientation = captureOrientation
        let bands = LidarMesh.washDescriptors(
            triangles: cachedTriangles,
            cameraPosition: position,
            cameraForward: forward,
            viewport: size
        ) { point in
            frame.camera.projectPoint(point, orientation: orientation, viewportSize: size)
        }
        for entity in washEntities { entity.removeFromParent() }
        washEntities.removeAll(keepingCapacity: true)
        for (index, descriptors) in bands.enumerated() where index < washMaterials.count {
            let material = washMaterials[index]
            for descriptor in descriptors {
                guard let mesh = try? MeshResource.generate(from: [descriptor]) else { continue }
                let entity = ModelEntity(mesh: mesh, materials: [material])
                meshRoot.addChild(entity)
                washEntities.append(entity)
            }
        }
    }

    private var captureOrientation: UIInterfaceOrientation {
        view.window?.windowScene?.interfaceOrientation ?? .portrait
    }

    private func clearMesh() {
        cachedTriangles = []
        for entity in wireEntities + washEntities {
            entity.removeFromParent()
        }
        wireEntities.removeAll()
        washEntities.removeAll()
    }

    private func pauseForBackground() {
        guard sessionRunning, !reviewing, !finishing else { return }
        pausedBySystem = true
        recovering = true
        sessionRunning = false
        stopDisplayLink()
        roomSession.stop(pauseARSession: true)
        model?.scanPaused = true
        model?.pauseMessage = "The screen locked. Your scan is still here."
        model?.coach = CoachCopy.relocalize
        if let latest { remember(latest) }
    }

    private func returnFromBackground() {
        guard pausedBySystem || model?.scanPaused == true else { return }
        guard !reviewing, !finishing else { return }
        guard autoAttempts < 2 else { return }
        autoAttempts += 1
        model?.coach = CoachCopy.relocalize
        resume()
    }

    private func complete() {
        reviewing = true
        finishing = false
        sessionRunning = false
        stopDisplayLink()
        clearMesh()
        roomSession.stop(pauseARSession: false)
        setIdleTimer(disabled: false)
        Task { @MainActor in
            self.model?.scanPaused = false
            self.model?.phase = .review
            self.model?.scanFills = []
        }
    }

    private func resume() {
        reviewing = false
        finishing = false
        Task { @MainActor in
            self.model?.phase = .scanning
        }
        startSession()
    }

    private func cancel() {
        reviewing = false
        finishing = false
        sessionRunning = false
        stopDisplayLink()
        clearMesh()
        roomSession.stop(pauseARSession: true)
        setIdleTimer(disabled: false)
        rooms.removeAll()
        latest = nil
        lastData = nil
        Task { @MainActor in
            self.model?.scanPaused = false
            self.model?.partialSaved = false
            self.model?.warning = nil
            self.model?.phase = .home
            self.model?.scanStartedAt = nil
            self.model?.reviewWalls = []
            self.model?.scanFills = []
        }
    }

    private func finish() {
        finishing = true
        reviewing = false
        setIdleTimer(disabled: false)
        if sessionRunning {
            sessionRunning = false
            stopDisplayLink()
            roomSession.stop(pauseARSession: true)
            return
        }
        Task {
            await self.exportTask?.value
            if self.model?.activeScanID == nil { await self.exportModel() }
            await self.showSaved()
        }
    }

    func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        let frame = session.arSession.currentFrame
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.latest = room
            if let frame {
                self.trackSpeed(frame)
                self.noteTracking(frame)
                self.noteConditions(frame)
                self.maybeKeyframe(frame: frame, room: room)
            }
        }
    }

    func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.liveInstruction = instruction
            self.publishLiveCoach()
        }
    }

    func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: Error?) {
        lastData = data
        savePartial(data)
        let interrupted = pausedBySystem || recovering || error != nil
        if interrupted, !reviewing, !finishing {
            let message = error.map(friendly) ?? CoachCopy.relocalize
            let camera = lastCamera
            Task {
                let built = try? await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: data)
                await MainActor.run {
                if let built {
                    self.store(built)
                } else if let latest = self.latest {
                    self.remember(latest)
                }
                self.publishReview(camera: camera)
                self.model?.partialSaved = true
                guard !self.sessionRunning else { return }
                self.model?.scanPaused = true
                self.model?.pauseMessage = "Your scan is still here."
                self.model?.coach = message
                }
            }
            return
        }
        let camera = lastCamera
        Task {
            let built = try? await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: data)
            await MainActor.run {
                if let built { self.rooms.append(built) }
                self.publishReview(camera: camera)
                self.model?.scanPaused = false
                self.model?.phase = .review
                self.model?.statusLine = "Saving the 3D model…"
            }
            self.exportTask = Task {
                await self.exportModel()
                if self.finishing { await self.showSaved() }
            }
        }
    }

    private func friendly(_ error: Error) -> String {
        let text = error.localizedDescription.lowercased()
        if text.contains("world tracking") || text.contains("relocal") {
            return CoachCopy.relocalize
        }
        if text.contains("hot") || text.contains("thermal") {
            return CoachCopy.hot
        }
        if text.contains("light") || text.contains("feature") {
            return CoachCopy.dark
        }
        return CoachCopy.slower
    }

    private func noteTracking(_ frame: ARFrame) {
        switch frame.camera.trackingState {
        case .normal:
            trackingNormal = true
            if normalSince == nil { normalSince = Date() }
            if let normalSince, Date().timeIntervalSince(normalSince) > 1.2, sessionRunning {
                autoAttempts = 0
                recovering = false
                pausedBySystem = false
                model?.scanPaused = false
            }
            publishLiveCoach()
        case .limited(let reason):
            trackingNormal = false
            normalSince = nil
            switch reason {
            case .excessiveMotion:
                model?.coach = CoachCopy.slower
            case .insufficientFeatures:
                model?.coach = CoachCopy.dark
            case .relocalizing:
                model?.coach = CoachCopy.relocalize
                model?.scanPaused = false
            case .initializing:
                model?.coach = CoachCopy.move
            @unknown default:
                model?.coach = CoachCopy.slower
            }
        case .notAvailable:
            trackingNormal = false
            normalSince = nil
            guard !recovering else { return }
            recovering = true
            sessionRunning = false
            roomSession.stop(pauseARSession: false)
            model?.scanPaused = true
            model?.pauseMessage = "Tracking paused. Your scan is still here."
            model?.coach = CoachCopy.relocalize
            if let latest { remember(latest) }
            guard autoAttempts < 2 else {
                if let lastData { savePartial(lastData) }
                return
            }
            autoAttempts += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, !self.reviewing, !self.finishing else { return }
                self.resume()
            }
        }
    }

    private func noteConditions(_ frame: ARFrame) {
        var notes: [String] = []
        if let lux = frame.lightEstimate?.ambientIntensity, lux < 80 {
            notes.append(CoachCopy.dark)
        }
        if speed > 0.7 {
            notes.append(CoachCopy.slower)
        }
        let battery = UIDevice.current.batteryLevel
        if battery >= 0, battery < 0.2 {
            notes.append(CoachCopy.battery)
        }
        let thermal = ProcessInfo.processInfo.thermalState
        if thermal == .serious || thermal == .critical {
            notes.append(CoachCopy.hot)
        }
        model?.warning = notes.first
    }

    /// "Move iPhone to start" stays until the phone actually moves. One short tip follows.
    /// After that, the line is quiet unless tracking, light, or speed needs it.
    private func publishLiveCoach() {
        guard model?.scanPaused != true else { return }
        switch liveInstruction {
        case .slowDown:
            model?.coach = CoachCopy.slow
            return
        case .turnOnLight, .lowTexture:
            model?.coach = CoachCopy.dark
            return
        default:
            break
        }
        guard trackingNormal else { return }
        let moved = lastCamera.flatMap { position in origin.map { simd_distance(position, $0) > 0.25 } } ?? false
        if !moved {
            model?.coach = CoachCopy.move
            return
        }
        if !showedBriefTip {
            showedBriefTip = true
            briefTipUntil = Date().addingTimeInterval(4)
            model?.coach = CoachCopy.brief
            return
        }
        if let briefTipUntil, Date() < briefTipUntil {
            return
        }
        model?.coach = ""
    }

    private func remember(_ room: CapturedRoom) {
        if rooms.isEmpty {
            rooms.append(room)
        }
    }

    private func store(_ room: CapturedRoom) {
        let newID = room.walls.first?.identifier
        let lastID = rooms.last?.walls.first?.identifier
        if rooms.isEmpty || newID != lastID {
            rooms.append(room)
        } else {
            rooms[rooms.count - 1] = room
        }
    }

    private func savePartial(_ data: CapturedRoomData) {
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = folder.appendingPathComponent("partial-scan.room")
        guard let archived = try? NSKeyedArchiver.archivedData(withRootObject: data, requiringSecureCoding: true) else { return }
        try? archived.write(to: url, options: .atomic)
        DispatchQueue.main.async { [weak self] in
            self?.model?.partialSaved = true
        }
    }

    private func keepPartial() {
        reviewing = true
        finishing = false
        if sessionRunning {
            sessionRunning = false
            stopDisplayLink()
            roomSession.stop(pauseARSession: true)
        }
        setIdleTimer(disabled: false)
        if rooms.isEmpty, let latest {
            rooms.append(latest)
        }
        let camera = lastCamera
        Task {
            await MainActor.run {
                self.publishReview(camera: camera)
                self.model?.scanPaused = false
                self.model?.phase = .review
                self.model?.scanFills = []
                self.model?.statusLine = "Saving the 3D model…"
            }
            await self.exportModel()
        }
    }

    private func trackSpeed(_ frame: ARFrame) {
        let column = frame.camera.transform.columns.3
        let position = SIMD3<Float>(column.x, column.y, column.z)
        if origin == nil { origin = position }
        if let lastCamera, let lastStamp {
            let dt = frame.timestamp - lastStamp
            if dt > 0.08 {
                speed = simd_distance(position, lastCamera) / Float(dt)
                self.lastCamera = position
                self.lastStamp = frame.timestamp
            }
        } else {
            lastCamera = position
            lastStamp = frame.timestamp
        }
    }

    private func endpoints(_ wall: CapturedRoom.Surface) -> (SIMD2<Float>, SIMD2<Float>) {
        let center = wall.transform.columns.3
        let axis = wall.transform.columns.0
        let half = wall.dimensions.x / 2
        let a = SIMD3<Float>(center.x, center.y, center.z) - SIMD3<Float>(axis.x, axis.y, axis.z) * half
        let b = SIMD3<Float>(center.x, center.y, center.z) + SIMD3<Float>(axis.x, axis.y, axis.z) * half
        return (SIMD2(a.x, a.z), SIMD2(b.x, b.z))
    }

    private func publishReview(camera: SIMD3<Float>?) {
        var walls: [ReviewWall] = []
        let source = rooms.isEmpty ? (latest.map { [$0] } ?? []) : rooms
        for room in source {
            for wall in room.walls {
                let ends = endpoints(wall)
                walls.append(ReviewWall(
                    id: wall.identifier.uuidString,
                    x1: Double(ends.0.x),
                    y1: Double(ends.0.y),
                    x2: Double(ends.1.x),
                    y2: Double(ends.1.y),
                    gap: false
                ))
            }
        }
        func near(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double) -> Bool {
            hypot(ax - bx, ay - by) < 0.35
        }
        for index in walls.indices {
            let wall = walls[index]
            let startOpen = !walls.enumerated().contains { other in
                other.offset != index && (near(wall.x1, wall.y1, other.element.x1, other.element.y1) || near(wall.x1, wall.y1, other.element.x2, other.element.y2))
            }
            let endOpen = !walls.enumerated().contains { other in
                other.offset != index && (near(wall.x2, wall.y2, other.element.x1, other.element.y1) || near(wall.x2, wall.y2, other.element.x2, other.element.y2))
            }
            walls[index].gap = startOpen || endOpen
        }
        let squared = PlanGeometry.square(walls: walls)
        model?.reviewWalls = squared
        if let camera {
            model?.youAreHere = ReviewPoint(x: Double(camera.x), y: Double(camera.z))
        }
        let sketched = sketchRooms()
        model?.adoptScan(sketched)
    }

    private func maybeKeyframe(frame: ARFrame, room: CapturedRoom) {
        let now = Date()
        guard now.timeIntervalSince(lastKeyframeAt) > 6 else { return }
        lastKeyframeAt = now
        let objects = room.objects.map { Self.objectName($0.category) }
        let buffer = frame.capturedImage
        let id = UUID().uuidString
        DispatchQueue.global(qos: .utility).async {
            let image = CIImage(cvPixelBuffer: buffer)
            let context = CIContext(options: nil)
            guard let cg = context.createCGImage(image, from: image.extent) else {
                DispatchQueue.main.async { self.model?.noteKeyframe(id: id, objects: objects, vision: [], jpeg: nil) }
                return
            }
            let request = VNClassifyImageRequest()
            try? VNImageRequestHandler(cgImage: cg).perform([request])
            let vision = (request.results ?? []).filter { $0.confidence > Float(0.08) }.prefix(3).map(\.identifier)
            let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.35)
            DispatchQueue.main.async {
                self.model?.noteKeyframe(id: id, objects: objects, vision: Array(vision), jpeg: jpeg)
            }
        }
    }

    private static func objectName(_ category: CapturedRoom.Object.Category) -> String {
        switch category {
        case .storage: return "storage"
        case .refrigerator: return "refrigerator"
        case .stove: return "stove"
        case .bed: return "bed"
        case .sink: return "sink"
        case .washerDryer: return "washer"
        case .toilet: return "toilet"
        case .bathtub: return "bathtub"
        case .oven: return "oven"
        case .dishwasher: return "dishwasher"
        case .table: return "table"
        case .sofa: return "sofa"
        case .chair: return "chair"
        case .fireplace: return "fireplace"
        case .television: return "television"
        case .stairs: return "stairs"
        @unknown default: return "object"
        }
    }

    private func sketchRooms() -> [PlanRoom] {
        let source = rooms.isEmpty ? (latest.map { [$0] } ?? []) : rooms
        var walls: [ScanSeg] = []
        var doors: [ScanSeg] = []
        var windows: [ScanSeg] = []
        var objects: [ScanMark] = []
        var sections: [ScanSection] = []
        for room in source {
            walls.append(contentsOf: room.walls.map(seg))
            doors.append(contentsOf: room.doors.map(seg))
            windows.append(contentsOf: room.windows.map(seg))
            for object in room.objects {
                let center = object.transform.columns.3
                objects.append(ScanMark(
                    kind: Self.objectName(object.category),
                    x: Double(center.x),
                    y: Double(center.z),
                    w: Double(object.dimensions.x),
                    d: Double(max(object.dimensions.z, object.dimensions.y))
                ))
            }
            if #available(iOS 17.0, *) {
                for section in room.sections {
                    sections.append(ScanSection(x: Double(section.center.x), y: Double(section.center.z), kind: Self.sectionKind(section.label)))
                }
            }
        }
        let floor = model?.nextFloorName ?? "Ground floor"
        let split = ScanLayout.rooms(walls: walls, doors: doors, windows: windows, objects: objects, sections: sections, floor: floor)
        if !split.isEmpty { return split }
        return boundingRooms(source)
    }

    private func seg(_ surface: CapturedRoom.Surface) -> ScanSeg {
        let ends = endpoints(surface)
        return ScanSeg(x1: Double(ends.0.x), y1: Double(ends.0.y), x2: Double(ends.1.x), y2: Double(ends.1.y))
    }

    @available(iOS 17.0, *)
    private static func sectionKind(_ label: CapturedRoom.Section.Label) -> String {
        switch label {
        case .bathroom: return "bathroom"
        case .bedroom: return "bedroom"
        case .diningRoom: return "dining"
        case .kitchen: return "kitchen"
        case .livingRoom: return "living"
        case .laundryRoom: return "laundry"
        case .storage: return "wir"
        case .unidentified: return "room"
        @unknown default: return "room"
        }
    }

    /// Last resort when the wall graph does not close. Still keeps real openings and fixtures.
    private func boundingRooms(_ source: [CapturedRoom]) -> [PlanRoom] {
        var built: [PlanRoom] = []
        for (index, room) in source.enumerated() {
            guard !room.walls.isEmpty else { continue }
            var minX = Double.greatestFiniteMagnitude
            var minY = Double.greatestFiniteMagnitude
            var maxX = -Double.greatestFiniteMagnitude
            var maxY = -Double.greatestFiniteMagnitude
            var ring: [PlanPoint] = []
            for wall in room.walls {
                let ends = endpoints(wall)
                for point in [ends.0, ends.1] {
                    minX = min(minX, Double(point.x))
                    minY = min(minY, Double(point.y))
                    maxX = max(maxX, Double(point.x))
                    maxY = max(maxY, Double(point.y))
                }
            }
            ring = [
                PlanPoint(x: minX, y: minY),
                PlanPoint(x: maxX, y: minY),
                PlanPoint(x: maxX, y: maxY),
                PlanPoint(x: minX, y: maxY),
            ]
            let objects = room.objects.map { object -> PlanFixture in
                let center = object.transform.columns.3
                return PlanFixture(kind: Self.objectName(object.category), x: Double(center.x), y: Double(center.z), w: Double(max(0.45, object.dimensions.x)), d: Double(max(0.45, object.dimensions.z)))
            }
            let openings = (room.doors.map { (seg($0), "door") } + room.windows.map { (seg($0), "window") }).map { item in
                PlanOpening(kind: item.1, x1: item.0.x1, y1: item.0.y1, x2: item.0.x2, y2: item.0.y2)
            }
            let names = objects.map(\.kind)
            let floor = model?.nextFloorName ?? (index == 0 ? "Ground floor" : "First floor")
            built.append(PlanRoom(
                id: room.walls.first?.identifier.uuidString ?? UUID().uuidString,
                name: "",
                kind: PlanGeometry.kind(for: names),
                floor: floor,
                x: minX,
                y: minY,
                width: max(0.6, maxX - minX),
                depth: max(0.6, maxY - minY),
                objects: names,
                confidence: PlanGeometry.confidence(objectCount: names.count, openWall: true),
                polygon: ring,
                openings: openings,
                fixtures: objects
            ))
        }
        return built
    }

    /// Writes the USDZ and JSON into Documents before any network call.
    private func exportModel() async {
        let captured = rooms
        guard !captured.isEmpty else {
            await MainActor.run {
                self.model?.statusLine = "Nothing to save yet. Walk a wall, then complete the scan."
            }
            return
        }
        do {
            let structure = try await StructureBuilder(options: [.beautifyObjects]).capturedStructure(from: captured)
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            let usdzURL = scratch.appendingPathComponent("home.usdz")
            try structure.export(to: usdzURL)
            let usdz = try Data(contentsOf: usdzURL)
            let json = try await MainActor.run { try self.model?.wrappedCapture(structure: structure) }
            guard let json else { return }
            let address1 = await MainActor.run { self.model?.addressLine1 ?? "" }
            let address2 = await MainActor.run { self.model?.addressLine2 ?? "" }
            let saved = ScanArchive.saveExport(usdz: usdz, json: json, addressLine1: address1, addressLine2: address2)
            await MainActor.run {
                self.model?.activeScanID = saved.id
                self.model?.savedScans = ScanArchive.list()
                self.model?.statusLine = "Saved on this iPhone."
                self.model?.noteExportReady()
            }
        } catch {
            await MainActor.run {
                self.model?.statusLine = "The raw scan is saved on this iPhone. The 3D file could not be built yet."
                self.model?.partialSaved = true
            }
        }
    }

    private func showSaved() async {
        await MainActor.run {
            self.model?.savedScans = ScanArchive.list()
            self.model?.scanFills = []
            if self.model?.phase == .review || self.model?.phase == .scanning {
                self.model?.phase = .address
            }
        }
    }
}
