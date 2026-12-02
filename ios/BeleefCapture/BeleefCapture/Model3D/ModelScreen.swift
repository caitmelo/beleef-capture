import SceneKit
import SwiftUI

struct ModelScreen: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var mode = Mode.overview
    @State private var showVideo = false
    @State private var watching: RoomVideoTarget?

    enum Mode: String, CaseIterable, Identifiable {
        case overview = "3D view"
        case walk = "Walk through"
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                switch mode {
                case .overview:
                    OverviewView(floor: model.floor, options: .forProject(model.project, template: .iso3D),
                                 onRoomTap: { watching = RoomVideoTarget(roomID: $0) })
                        .ignoresSafeArea(edges: .bottom)
                case .walk:
                    WalkView(floor: model.floor, options: .forProject(model.project, template: .iso3D),
                             onRoomTap: { watching = RoomVideoTarget(roomID: $0) })
                        .ignoresSafeArea(edges: .bottom)
                }
                Text(mode == .overview
                     ? "Drag to turn, pinch to zoom, tap a room for its video."
                     : "Left thumb walks. Drag to look. Tap a room for its video.")
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .font(.footnote)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, mode == .walk ? 170 : 24)
                    .allowsHitTesting(false)
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Mode", selection: $mode) {
                        ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .bottomBar) {
                    Button { showVideo = true } label: { Label("Make a walk-through video", systemImage: "video") }
                }
                if model.project.floors.count > 1 {
                    ToolbarItem(placement: .cancellationAction) {
                        Menu(model.floor.name) {
                            ForEach(Array(model.project.floors.enumerated()), id: \.element.id) { i, f in
                                Button(f.name) { model.floorIndex = i }
                            }
                        }
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .fullScreenCover(item: $watching) { target in
                RoomVideoScreen(project: model.project, floor: model.floor, roomID: target.roomID)
            }
            .sheet(isPresented: $showVideo) {
                ScrollView { WalkthroughVideoSection(model: model).padding(20) }
                    .background(Theme.paper)
                    .presentationDetents([.medium])
            }
        }
        .tint(Theme.ink)
    }
}

/// Orbitable model, starting from the listing's isometric angle.
private struct OverviewView: UIViewRepresentable {
    var floor: Floor
    var options: PlanScene.Options
    var onRoomTap: (UUID) -> Void = { _ in }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        context.coordinator.onRoomTap = onRoomTap
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:))))
        view.backgroundColor = .white
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = true
        // A turntable: it spins and tilts but can never be rolled over or taken under the floor.
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.minimumVerticalAngle = 15
        view.defaultCameraController.maximumVerticalAngle = 85
        view.defaultCameraController.interactionMode = .orbitTurntable
        configure(view)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let key = "\(options.showFixtures)\(options.showFurniture)"
        if context.coordinator.floor != floor || context.coordinator.key != key { configure(view) }
        context.coordinator.floor = floor
        context.coordinator.key = key
        context.coordinator.onRoomTap = onRoomTap
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator: NSObject {
        var floor: Floor?
        var key = ""
        var onRoomTap: ((UUID) -> Void)?

        @MainActor
        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let view = g.view as? SCNView, let id = PlanScene.roomID(at: g.location(in: view), in: view) else { return }
            onRoomTap?(id)
        }
    }

    private func configure(_ view: SCNView) {
        let built = PlanScene.build(floor, options: options)
        let camera = PlanScene.isoCamera(for: built)
        camera.camera?.usesOrthographicProjection = false
        camera.camera?.fieldOfView = 35
        built.scene.rootNode.addChildNode(camera)
        view.scene = built.scene
        view.pointOfView = camera
        view.defaultCameraController.target = built.center
    }
}

/// First-person walk at eye height, with a thumbstick and drag-to-look. Walls stop you; doorways don't.
private struct WalkView: UIViewRepresentable {
    var floor: Floor
    var options: PlanScene.Options
    var onRoomTap: (UUID) -> Void = { _ in }

    func makeUIView(context: Context) -> WalkSceneView {
        let view = WalkSceneView()
        view.onRoomTap = onRoomTap
        view.load(floor, options: options)
        return view
    }

    func updateUIView(_ view: WalkSceneView, context: Context) {
        view.onRoomTap = onRoomTap
        if view.floor != floor { view.load(floor, options: options) }
    }
}

final class WalkSceneView: UIView {
    private let scnView = SCNView()
    private let camera = SCNNode()
    private let stickBase = UIView()
    private let stickKnob = UIView()
    private(set) var floor: Floor?
    var onRoomTap: ((UUID) -> Void)?
    private var solids: [(Point2, Point2)] = []
    private var position = Point2.zero
    private var yaw: Double = 0      // radians; 0 looks up the page (−z)
    private var pitch: Double = 0
    private var move = CGVector.zero // thumbstick, −1…1
    private var lastTime: CFTimeInterval = 0
    private var link: CADisplayLink?
    private let eye: Float = 1.6
    private let radius = 0.25

    override init(frame: CGRect) {
        super.init(frame: frame)
        scnView.backgroundColor = .white
        scnView.antialiasingMode = .multisampling4X
        scnView.isPlaying = true
        addSubview(scnView)

        stickBase.backgroundColor = UIColor.black.withAlphaComponent(0.18)
        stickBase.layer.cornerRadius = 60
        stickKnob.backgroundColor = UIColor.white.withAlphaComponent(0.95)
        stickKnob.layer.cornerRadius = 28
        stickKnob.layer.shadowOpacity = 0.2
        stickKnob.layer.shadowRadius = 6
        stickKnob.isUserInteractionEnabled = false
        stickBase.addSubview(stickKnob)
        addSubview(stickBase)
        stickBase.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(onStick(_:))))

        let look = UIPanGestureRecognizer(target: self, action: #selector(onLook(_:)))
        scnView.addGestureRecognizer(look)
        scnView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(onTap(_:))))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, link == nil {
            let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        } else if window == nil {
            link?.invalidate()
            link = nil
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scnView.frame = bounds
        stickBase.frame = CGRect(x: 28, y: bounds.height - 120 - 40 - safeAreaInsets.bottom, width: 120, height: 120)
        if move == .zero { stickKnob.frame = CGRect(x: 32, y: 32, width: 56, height: 56) }
    }

    func load(_ floor: Floor, options: PlanScene.Options) {
        self.floor = floor
        let built = PlanScene.build(floor, options: options)
        solids = built.solids
        let cam = SCNCamera()
        cam.fieldOfView = 72
        cam.zNear = 0.05
        camera.camera = cam
        built.scene.rootNode.addChildNode(camera)
        scnView.scene = built.scene
        scnView.pointOfView = camera

        // Start in the biggest room, facing its longest side.
        let start = floor.rooms.filter { !$0.kind.isExternal }.max { floor.area(of: $0) < floor.area(of: $1) }
        position = start.map { Geometry.centroid(floor.polygon(of: $0)) }
            ?? Point2(Double(built.center.x), Double(built.center.z))
        yaw = 0
        pitch = 0
        applyCamera()
    }

    private func applyCamera() {
        camera.position = SCNVector3(Float(position.x), eye, Float(position.y))
        camera.eulerAngles = SCNVector3(Float(pitch), Float(yaw), 0)
    }

    @objc private func onStick(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: stickBase)
        let limit: CGFloat = 40
        let len = max(1, hypot(t.x, t.y))
        let clamped = len > limit ? CGPoint(x: t.x / len * limit, y: t.y / len * limit) : t
        switch g.state {
        case .changed, .began:
            move = CGVector(dx: clamped.x / limit, dy: clamped.y / limit)
            stickKnob.frame = CGRect(x: 32 + clamped.x, y: 32 + clamped.y, width: 56, height: 56)
        default:
            move = .zero
            UIView.animate(withDuration: 0.15) { self.stickKnob.frame = CGRect(x: 32, y: 32, width: 56, height: 56) }
        }
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        guard let id = PlanScene.roomID(at: g.location(in: scnView), in: scnView) else { return }
        onRoomTap?(id)
    }

    @objc private func onLook(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: scnView)
        yaw -= Double(t.x) * 0.006
        pitch = min(max(pitch - Double(t.y) * 0.004, -0.9), 0.9)
        g.setTranslation(.zero, in: scnView)
        applyCamera()
    }

    @objc private func tick(_ l: CADisplayLink) {
        let time = l.timestamp
        let dt = lastTime == 0 ? 0 : min(0.05, time - lastTime)
        lastTime = time
        let stick = move
        guard stick != .zero, dt > 0 else { return }
        let speed = 1.4 // metres per second
        // Forward on screen is −z rotated by yaw.
        let forward = Point2(-sin(yaw), -cos(yaw))
        let right = Point2(cos(yaw), -sin(yaw))
        let step = (forward * Double(-stick.dy) + right * Double(stick.dx)) * (speed * dt)
        var next = position + step
        if blocked(next) {
            // Slide along the wall: try each axis on its own.
            let xOnly = Point2(position.x + step.x, position.y)
            let yOnly = Point2(position.x, position.y + step.y)
            if !blocked(xOnly) { next = xOnly } else if !blocked(yOnly) { next = yOnly } else { return }
        }
        position = next
        applyCamera()
    }

    private func blocked(_ p: Point2) -> Bool {
        solids.contains { Geometry.distance(from: p, toSegment: $0.0, $0.1) < radius }
    }
}
