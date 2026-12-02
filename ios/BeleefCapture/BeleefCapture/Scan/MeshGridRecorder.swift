import ARKit
import simd

/// Reads the LiDAR mesh as it grows and keeps the floor-plan grid of what it shows: floor, ceiling,
/// glass and how tall things stand. Runs off the main thread, at most once a second, and only on
/// mesh pieces that have changed.
final class MeshGridRecorder {
    private let queue = DispatchQueue(label: "scan.meshgrid", qos: .utility)
    private var columns = MeshColumns()
    private var seenFaces: [UUID: Int] = [:]
    private var busy = false
    private var lastRun: TimeInterval = 0

    /// Call from the main thread with the frame's mesh anchors. Returns straight away.
    func ingest(_ anchors: [ARMeshAnchor], now: TimeInterval, every interval: TimeInterval = 1.0) {
        guard !busy, now - lastRun >= interval, !anchors.isEmpty else { return }
        lastRun = now
        busy = true
        queue.async { [weak self] in
            guard let self else { return }
            var done = 0
            for anchor in anchors {
                let count = anchor.geometry.faces.count
                if self.seenFaces[anchor.identifier] == count { continue }
                self.seenFaces[anchor.identifier] = count
                self.read(anchor)
                done += 1
                // A few pieces a second keeps the phone cool; the rest come on later turns.
                if done >= 8 { break }
            }
            DispatchQueue.main.async { self.busy = false }
        }
    }

    /// The grid so far, as it is saved in the scan file.
    func snapshot() -> [String: Any]? {
        queue.sync { columns.grid()?.json }
    }

    func reset() {
        queue.sync {
            columns = MeshColumns()
            seenFaces = [:]
        }
    }

    private func read(_ anchor: ARMeshAnchor) {
        let geometry = anchor.geometry
        let faces = geometry.faces
        guard faces.indexCountPerPrimitive == 3, faces.bytesPerIndex == 2 || faces.bytesPerIndex == 4, faces.count > 0 else { return }
        let vertices = geometry.vertices
        let classes = geometry.classification
        let transform = anchor.transform
        // At most about 6,000 faces a piece.
        let step = max(1, faces.count / 6000)
        var face = 0
        while face < faces.count {
            defer { face += step }
            let base = face * 3
            guard let p0 = Self.vertex(vertices, Self.index(faces, base)),
                  let p1 = Self.vertex(vertices, Self.index(faces, base + 1)),
                  let p2 = Self.vertex(vertices, Self.index(faces, base + 2)) else { continue }
            let a = Self.world(p0, transform), b = Self.world(p1, transform), c = Self.world(p2, transform)
            let cross = simd_cross(b - a, c - a)
            let length = simd_length(cross)
            guard length > 0.00001 else { continue }
            let normal = cross / length
            var label = 0
            if let classes, face < classes.count {
                label = Int(classes.buffer.contents().advanced(by: classes.offset + classes.stride * face).load(as: UInt8.self))
            }
            // ARMeshClassification: 1 wall, 2 floor, 3 ceiling, 4 table, 5 seat, 6 window, 7 door.
            let kind: MeshColumns.Kind
            if label == 6 || label == 7 {
                guard abs(normal.y) < 0.5 else { continue }
                kind = .glass
            } else if label == 2 {
                kind = .floor
            } else if label == 3 {
                kind = .down
            } else if normal.y > 0.8 {
                kind = .up
            } else if normal.y < -0.8 {
                kind = .down
            } else if abs(normal.y) < 0.35 {
                kind = .upright
            } else {
                continue
            }
            let centre = (a + b + c) / 3
            for p in [centre, a, b, c] {
                columns.add(x: Double(p.x), y: Double(p.y), z: Double(p.z), kind: kind)
            }
        }
    }

    private static func vertex(_ source: ARGeometrySource, _ index: Int) -> SIMD3<Float>? {
        guard index >= 0, index < source.count else { return nil }
        let pointer = source.buffer.contents().advanced(by: source.offset + source.stride * index)
        return SIMD3(pointer.load(fromByteOffset: 0, as: Float.self),
                     pointer.load(fromByteOffset: 4, as: Float.self),
                     pointer.load(fromByteOffset: 8, as: Float.self))
    }

    private static func index(_ element: ARGeometryElement, _ i: Int) -> Int {
        let pointer = element.buffer.contents().advanced(by: i * element.bytesPerIndex)
        if element.bytesPerIndex == 2 { return Int(pointer.load(as: UInt16.self)) }
        return Int(pointer.load(as: UInt32.self))
    }

    private static func world(_ point: SIMD3<Float>, _ transform: simd_float4x4) -> SIMD3<Float> {
        let t = transform * SIMD4<Float>(point.x, point.y, point.z, 1)
        return SIMD3(t.x, t.y, t.z)
    }
}
