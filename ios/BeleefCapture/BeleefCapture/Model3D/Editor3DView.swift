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
    /// How steeply the view looks down, in degrees, and where it started when a drag began.
    private var pitch: Double = PlanScene.defaultPitch
    private var pitchAtStart: Double = PlanScene.defaultPitch
    /// Zoom: 1 shows the whole level. Bigger is closer.
    private var zoom: Double = 1
    private var zoomAtStart: Double = 1
    /// Two-finger slide, in metres across and up the screen.
    private var slide = CGPoint.zero
    private var slideAtStart = CGPoint.zero
    private(set) var floor: Floor?
    private(set) var key = ""
    var onRoomTap: ((UUID) -> Void)?
    private let resetButton = UIButton(type: .system)

    /// Back to the view the model opens in. Also a double tap.
    @objc private func resetView() {
        yaw = PlanScene.defaultYaw
        pitch = PlanScene.defaultPitch
        zoom = 1
        slide = .zero
        aim()
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = PlanScene.backdrop
        scnView.backgroundColor = PlanScene.backdrop
        scnView.antialiasingMode = .multisampling4X
        scnView.allowsCameraControl = false
        addSubview(scnView)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
        pan.maximumNumberOfTouches = 1
        scnView.addGestureRecognizer(pan)
        let twoFinger = UIPanGestureRecognizer(target: self, action: #selector(onSlide(_:)))
        twoFinger.minimumNumberOfTouches = 2
        twoFinger.maximumNumberOfTouches = 2
        scnView.addGestureRecognizer(twoFinger)
        scnView.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(onPinch(_:))))
        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(resetView))
        doubleTap.numberOfTapsRequired = 2
        tap.require(toFail: doubleTap)
        scnView.addGestureRecognizer(tap)
        scnView.addGestureRecognizer(doubleTap)
        resetButton.setTitle("Reset view", for: .normal)
        resetButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        resetButton.setTitleColor(UIColor(white: 0.07, alpha: 1), for: .normal)
        resetButton.backgroundColor = .white
        resetButton.layer.cornerRadius = 15
        resetButton.layer.borderWidth = 1
        resetButton.layer.borderColor = UIColor(white: 0.85, alpha: 1).cgColor
        resetButton.addTarget(self, action: #selector(resetView), for: .touchUpInside)
        addSubview(resetButton)
        isAccessibilityElement = true
        accessibilityLabel = "3D model of this level. Drag to turn and tilt it, pinch to zoom, slide with two fingers to move it. Tap a room to watch its video."
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        scnView.frame = bounds
        let size = resetButton.sizeThatFits(CGSize(width: 200, height: 30))
        resetButton.frame = CGRect(x: 12, y: 10, width: size.width + 24, height: 30)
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
        aim()
    }

    /// Puts the camera where the turn, tilt, zoom and slide say.
    private func aim() {
        guard let built, let camera else { return }
        PlanScene.place(camera, around: built, yaw: yaw, pitchDegrees: pitch)
        camera.camera?.orthographicScale = Double(built.radius) * 1.2 / zoom
        // The view is orthographic, so sliding the camera across its own plane slides the picture.
        camera.localTranslate(by: SCNVector3(Float(slide.x), Float(slide.y), 0))
    }

    /// Metres of the model per point of the screen at the current zoom.
    private var metresPerPoint: Double {
        guard let built else { return 0.01 }
        return 2 * Double(built.radius) * 1.2 / zoom / Double(max(bounds.height, 1))
    }

    /// Pinch to zoom in and out.
    @objc private func onPinch(_ g: UIPinchGestureRecognizer) {
        switch g.state {
        case .began:
            zoomAtStart = zoom
        case .changed:
            zoom = min(max(zoomAtStart * Double(g.scale), 0.6), 6)
            aim()
        default:
            break
        }
    }

    /// Two fingers slide the model across the screen.
    @objc private func onSlide(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began:
            slideAtStart = slide
        case .changed:
            let t = g.translation(in: self)
            let k = metresPerPoint
            let reach = CGFloat((built?.radius ?? 5) * 2)
            slide = CGPoint(x: min(max(slideAtStart.x - t.x * CGFloat(k), -reach), reach),
                            y: min(max(slideAtStart.y + t.y * CGFloat(k), -reach), reach))
            aim()
        default:
            break
        }
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        guard g.state == .ended, let id = PlanScene.roomID(at: g.location(in: scnView), in: scnView) else { return }
        onRoomTap?(id)
    }

    /// One finger: sideways spins the model around its middle, up and down tilts the view.
    @objc private func onPan(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began:
            yawAtStart = yaw
            pitchAtStart = pitch
        case .changed:
            let t = g.translation(in: self)
            // Measured from where the drag began, so nothing builds up; the turn wraps, the tilt is held
            // between 15° above the floor and 85° (looking almost straight down).
            let turned = OrbitMath.wrapYaw(Double(yawAtStart) * 180 / .pi - Double(t.x) * 0.5)
            yaw = Float(turned * .pi / 180)
            pitch = OrbitMath.clampPitch(pitchAtStart + Double(t.y) * 0.25)
            aim()
        default:
            break
        }
    }
}
