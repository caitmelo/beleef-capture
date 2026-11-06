import SceneKit
import SwiftUI

/// Orbit and pinch a saved USDZ. Walls stay white. Floors pick up the scan purple.
struct ModelPreview: UIViewRepresentable {
    var url: URL

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.backgroundColor = UIColor(white: 0.96, alpha: 1)
        view.antialiasingMode = .multisampling4X
        load(into: view)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        if view.scene == nil { load(into: view) }
    }

    private func load(into view: SCNView) {
        guard let scene = try? SCNScene(url: url, options: [.checkConsistency: false]) else { return }
        scene.rootNode.enumerateChildNodes { node, _ in
            guard let geometry = node.geometry else { return }
            let name = (node.name ?? "").lowercased()
            let floor = name.contains("floor") || name.contains("ground")
            for material in geometry.materials {
                if floor {
                    material.diffuse.contents = UIColor(red: 0.49, green: 0.32, blue: 0.98, alpha: 1)
                    material.transparency = 0.82
                } else {
                    material.diffuse.contents = UIColor.white
                    material.emission.contents = UIColor(red: 0.49, green: 0.32, blue: 0.98, alpha: 1)
                    material.emission.intensity = 0.08
                }
                material.isDoubleSided = true
            }
        }
        view.scene = scene
        frame(scene, in: view)
    }

    private func frame(_ scene: SCNScene, in view: SCNView) {
        let (minBound, maxBound) = scene.rootNode.boundingBox
        let size = SCNVector3(maxBound.x - minBound.x, maxBound.y - minBound.y, maxBound.z - minBound.z)
        guard size.x > 0.01 || size.y > 0.01 || size.z > 0.01 else { return }
        let center = SCNVector3(
            (minBound.x + maxBound.x) / 2,
            (minBound.y + maxBound.y) / 2,
            (minBound.z + maxBound.z) / 2
        )
        let radius = max(size.x, max(size.y, size.z))
        let cameraNode = SCNNode()
        let camera = SCNCamera()
        camera.fieldOfView = 40
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(center.x + radius * 0.9, center.y + radius * 0.55, center.z + radius * 1.5)
        cameraNode.look(at: center)
        scene.rootNode.addChildNode(cameraNode)
        view.pointOfView = cameraNode
    }
}
