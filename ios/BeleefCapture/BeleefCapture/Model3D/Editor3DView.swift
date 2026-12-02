import SceneKit
import SwiftUI
import UIKit

/// The editor's 3D view: a real model of the current level from the 3D listing camera
/// (orthographic, 55° down, walls cut to 2.2 m). Drag sideways to turn it.
struct Editor3DView: UIViewRepresentable {
    var floor: Floor
    var options: PlanScene.Options
    /// A tap on a room's floor. Turning the model is a drag, so it never counts.
    var onRoomTap: (UUID) -> Void = { _ in }

    func makeUIView(context: Context) -> Editor3DSceneView {
        let view = Editor3DSceneView()
        view.onRoomTap = onRoomTap
        view.load(floor, options: options)
        return view
    }

    func updateUIView(_ view: Editor3DSceneView, context: Context) {
        view.onRoomTap = onRoomTap
        let key = "\(options.showFixtures)\(options.showFurniture)\(options.template.rawValue)"
        if view.floor != floor || view.key != key {
            view.load(floor, options: options)
        }
    }
}

final class Editor3DSceneView: UIView {
    private let scnView = SCNView()
    private var camera: SCNNode?
    private var built: PlanScene.Built?
    private var yaw: Float = PlanScene.defaultYaw
    private var yawAtStart: Float = 0
    private(set) var floor: Floor?
    private(set) var key = ""
    var onRoomTap: ((UUID) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .white
        scnView.backgroundColor = .white
        scnView.antialiasingMode = .multisampling4X
        scnView.allowsCameraControl = false
        addSubview(scnView)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
        scnView.addGestureRecognizer(pan)
        scnView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(onTap(_:))))
        isAccessibilityElement = true
        accessibilityLabel = "3D model of this level. Drag sideways to turn it. Tap a room to watch its video."
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        scnView.frame = bounds
    }

    func load(_ floor: Floor, options: PlanScene.Options) {
        self.floor = floor
        key = "\(options.showFixtures)\(options.showFurniture)\(options.template.rawValue)"
        var cutaway = options
        cutaway.template = .iso3D
        cutaway.wallHeight = 2.2
        let built = PlanScene.build(floor, options: cutaway)
        let cam = PlanScene.isoCamera(for: built, yaw: yaw)
        built.scene.rootNode.addChildNode(cam)
        scnView.scene = built.scene
        scnView.pointOfView = cam
        self.built = built
        camera = cam
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        guard g.state == .ended, let id = PlanScene.roomID(at: g.location(in: scnView), in: scnView) else { return }
        onRoomTap?(id)
    }

    /// Turn only: sideways drag spins the model around its middle.
    @objc private func onPan(_ g: UIPanGestureRecognizer) {
        guard let built, let camera else { return }
        switch g.state {
        case .began:
            yawAtStart = yaw
        case .changed:
            yaw = yawAtStart - Float(g.translation(in: self).x) * 0.01
            PlanScene.place(camera, around: built, yaw: yaw)
        default:
            break
        }
    }
}
