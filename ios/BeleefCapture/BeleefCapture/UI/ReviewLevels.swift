import SwiftUI
import SceneKit

/// One level at a time on the review, filling the space, with a switcher across the top.
struct ReviewLevelsPlan: View {
    @Binding var floors: [Floor]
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
                    }
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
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
                .font(.system(size: 14, weight: .semibold))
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

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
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
        for (i, floor) in floors.enumerated() {
            let built = PlanScene.build(floor, elevation: Double(i) * gap)
            for child in built.scene.rootNode.childNodes where child.camera == nil && child.light == nil {
                child.removeFromParentNode()
                scene.rootNode.addChildNode(child)
            }
        }
        view.scene = scene
        let (lo, hi) = scene.rootNode.boundingBox
        let center = SCNVector3((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2)
        let size = max(hi.x - lo.x, hi.z - lo.z, hi.y - lo.y, 4)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 40
        camera.camera?.zFar = 500
        camera.position = SCNVector3(center.x - size * 0.6, center.y + size * 1.0, center.z + size * 1.0)
        camera.look(at: center)
        scene.rootNode.addChildNode(camera)
        view.pointOfView = camera
        view.defaultCameraController.target = center
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}
}
