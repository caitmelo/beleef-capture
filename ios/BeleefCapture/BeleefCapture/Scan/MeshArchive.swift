import ARKit
import SceneKit
import UIKit

/// The raw LiDAR shape of the home, kept so the scan can be reviewed in 3D.
/// Stored as little-endian Float32 triples, three vertices per triangle.
enum MeshArchive {
    /// Collects the whole session's LiDAR mesh.
    static func capture(from session: ARSession, limit: Int = 160_000) -> Data? {
        guard let anchors = session.currentFrame?.anchors.compactMap({ $0 as? ARMeshAnchor }), !anchors.isEmpty else { return nil }
        return encode(LidarMesh.triangles(from: anchors, limit: limit))
    }

    static func encode(_ triangles: [LidarMesh.Triangle]) -> Data? {
        guard !triangles.isEmpty else { return nil }
        var floats: [Float] = []
        floats.reserveCapacity(triangles.count * 9)
        for t in triangles {
            floats.append(contentsOf: [t.a.x, t.a.y, t.a.z, t.b.x, t.b.y, t.b.z, t.c.x, t.c.y, t.c.z])
        }
        return floats.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// A lit, solid grey model of the scan.
    static func node(from data: Data) -> SCNNode? {
        let count = data.count / MemoryLayout<Float>.size
        guard count >= 9 else { return nil }
        var floats = [Float](repeating: 0, count: count)
        _ = floats.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        vertices.reserveCapacity(count / 3)
        normals.reserveCapacity(count / 3)
        var i = 0
        while i + 8 < count {
            let a = SIMD3<Float>(floats[i], floats[i + 1], floats[i + 2])
            let b = SIMD3<Float>(floats[i + 3], floats[i + 4], floats[i + 5])
            let c = SIMD3<Float>(floats[i + 6], floats[i + 7], floats[i + 8])
            let n = simd_normalize(simd_cross(b - a, c - a))
            let nv = SCNVector3(n.x, n.y, n.z)
            for p in [a, b, c] {
                vertices.append(SCNVector3(p.x, p.y, p.z))
                normals.append(nv)
            }
            i += 9
        }
        let indices = (0..<Int32(vertices.count)).map { $0 }
        let geometry = SCNGeometry(
            sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)],
            elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)]
        )
        let material = SCNMaterial()
        material.diffuse.contents = UIColor(white: 0.82, alpha: 1)
        material.lightingModel = .physicallyBased
        material.roughness.contents = 0.9
        material.isDoubleSided = true
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }
}
