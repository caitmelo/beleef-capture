import SwiftUI
import SceneKit
import simd

/// One level at a time on the review, filling the space, with a switcher across the top.
struct ReviewLevelsPlan: View {
    @Binding var floors: [Floor]
    /// What the question on show is about: its level is shown, and the room (or spot) outlined in red.
    var focus: CheckSpot? = nil
    @State private var index = 0
    @State private var renaming = false
    @State private var newName = ""

    var body: some View {
        VStack(spacing: 0) {
            if floors.count > 1 {
                LevelSwitcher(names: floors.map(\.name), index: $index, allTitle: nil) {
                    newName = floors[min(index, floors.count - 1)].name
                    renaming = true
                }
            }
            TabView(selection: $index) {
                ForEach(Array(floors.enumerated()), id: \.element.id) { i, floor in
                    Canvas { context, size in
                        guard let b = floor.bounds else { return }
                        let vp = PlanViewport.fit(min: b.min, max: b.max, in: CGRect(origin: .zero, size: size), margin: 24)
                        context.withCGContext { cg in
                            var options = PlanDrawOptions()
                            options.minimumFontSize = 9
                            options.markAssumed = true
                            PlanRenderer.draw(floor, in: cg, viewport: vp, style: .make(.mono, accent: .black), options: options)
                        }
                        if let focus, focus.floor.id == floor.id { drawFocus(focus, floor: floor, vp: vp, in: &context) }
                    }
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
        .onAppear(perform: showFocusLevel)
        .onChange(of: focus?.floor.id) { _, _ in showFocusLevel() }
        .alert("Name this level", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") {
                let i = min(index, floors.count - 1)
                let name = newName.trimmingCharacters(in: .whitespaces)
                if i >= 0, !name.isEmpty { floors[i].name = name }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

extension ReviewLevelsPlan {
    /// The level the question is about comes to the front.
    private func showFocusLevel() {
        guard let id = focus?.floor.id, let i = floors.firstIndex(where: { $0.id == id }) else { return }
        index = i
    }

    /// The room asked about, tinted and outlined in red; or a red ring round the spot.
    private func drawFocus(_ focus: CheckSpot, floor: Floor, vp: PlanViewport, in context: inout GraphicsContext) {
        let red = Color(uiColor: PlanRenderer.gapRed)
        if let id = focus.room, let room = floor.rooms.first(where: { $0.id == id }) {
            let poly = floor.polygon(of: room)
            if poly.count >= 3 {
                var path = Path()
                path.move(to: vp.screen(poly[0]))
                for p in poly.dropFirst() { path.addLine(to: vp.screen(p)) }
                path.closeSubpath()
                context.fill(path, with: .color(red.opacity(0.14)))
                context.stroke(path, with: .color(red), lineWidth: 3)
                return
            }
        }
        let c = vp.screen(focus.at), r = max(CGFloat(0.7) * vp.scale, 16)
        context.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(red), lineWidth: 3)
    }
}

/// Level names as chips: tap to show that level, tap the shown one again to rename it.
struct LevelSwitcher: View {
    var names: [String]
    @Binding var index: Int
    /// A first chip that shows every level, when there is one ("All levels").
    var allTitle: String?
    var rename: (() -> Void)?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let allTitle {
                    chip(allTitle, on: index == -1) { index = -1 }
                }
                ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                    chip(name, on: index == i) {
                        if index == i { rename?() } else { index = i }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private func chip(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(.subheadline, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(on ? Color.white : Theme.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
                .background(on ? Theme.ink : Color.white, in: Capsule())
                .overlay(Capsule().stroke(Color(white: 0.87)))
        }
        .buttonStyle(.plain)
    }
}

/// Every level in 3D, stacked with a gap so each can be seen, or one level on its own.
struct ReviewLevelsModel: View {
    var floors: [Floor]
    @State private var index = -1

    var body: some View {
        VStack(spacing: 0) {
            if floors.count > 1 {
                LevelSwitcher(names: floors.map(\.name), index: $index, allTitle: "All levels", rename: nil)
            }
            StackedLevelsView(floors: index >= 0 && index < floors.count ? [floors[index]] : floors)
                .id(index)
        }
    }
}

private struct StackedLevelsView: UIViewRepresentable {
    var floors: [Floor]

    func makeUIView(context: Context) -> FittedSceneView {
        let view = FittedSceneView()
        view.backgroundColor = .white
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.minimumVerticalAngle = 15
        view.defaultCameraController.maximumVerticalAngle = 85
        view.autoenablesDefaultLighting = true
        let scene = SCNScene()
        scene.background.contents = UIColor.white
        // Each level raised above the one below with a clear gap, so none hides another.
        let gap = 4.2
        // The whole model's extent, from the plan itself: every level, floor to ceiling.
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for (i, floor) in floors.enumerated() {
            let built = PlanScene.build(floor, elevation: Double(i) * gap)
            for child in built.scene.rootNode.childNodes where child.camera == nil && child.light == nil {
                child.removeFromParentNode()
                scene.rootNode.addChildNode(child)
            }
            if let b = floor.bounds {
                let base = Float(Double(i) * gap)
                lo = pointwiseMin(lo, SIMD3<Float>(Float(b.min.x), base, Float(b.min.y)))
                hi = pointwiseMax(hi, SIMD3<Float>(Float(b.max.x), base + 3, Float(b.max.y)))
            }
        }
        view.scene = scene
        if lo.x > hi.x {
            lo = SIMD3<Float>(-2, 0, -2)
            hi = SIMD3<Float>(2, 3, 2)
        }
        let centre = (lo + hi) / 2
        // Far enough back that a ball round the whole model fits the narrower side of the view.
        let radius = max(simd_length(hi - lo) / 2, 2)
        let fov: Float = 50
        let distance = radius / sin(fov / 2 * .pi / 180) * 1.05
        // Looking down at 45 degrees from a front corner, so the floor and every level are in view.
        let down: Float = 45 * .pi / 180, round: Float = 35 * .pi / 180
        let direction = SIMD3<Float>(-cos(down) * sin(round), sin(down), cos(down) * cos(round))
        let at = centre + direction * distance
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = CGFloat(fov)
        camera.camera?.zNear = 0.1
        camera.camera?.zFar = Double(distance + radius * 4)
        camera.position = SCNVector3(at.x, at.y, at.z)
        let target = SCNVector3(centre.x, centre.y, centre.z)
        camera.look(at: target)
        scene.rootNode.addChildNode(camera)
        view.pointOfView = camera
        view.defaultCameraController.target = target
        return view
    }

    func updateUIView(_ view: FittedSceneView, context: Context) {}
}

/// A scene view whose camera's field of view always applies to the narrower side, so a model fitted
/// to it is never cut off, in portrait or landscape.
final class FittedSceneView: SCNView {
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        pointOfView?.camera?.projectionDirection = bounds.width < bounds.height ? .horizontal : .vertical
    }
}
