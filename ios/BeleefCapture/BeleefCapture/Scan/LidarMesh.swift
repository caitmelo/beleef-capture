import ARKit
import RealityKit
import UIKit
import simd

/// Geometry for what is drawn over the camera: thin white lines along the walls, doors, windows and object
/// boxes RoomPlan reports (Apple's room-scanner look), and the LiDAR mesh read into triangles for the scan file.
/// The older green wireframe, tint and wall panels are still here but no longer drawn.
enum LidarMesh {
    struct Triangle {
        var a: SIMD3<Float>
        var b: SIMD3<Float>
        var c: SIMD3<Float>
        var normal: SIMD3<Float>
    }

    /// The tint on what has been scanned: strongest in the middle of the view.
    static let washOpacities: [Float] = [0.14, 0.10, 0.06, 0.03]
    /// The scan's colour: vivid green (#00E676), seen on white walls and on dark floors.
    static let scanColour = UIColor(red: 0, green: 0.902, blue: 0.463, alpha: 1)

    private static let wireHalfWidth: Float = 0.0032
    private static let wireLift: Float = 0.008
    private static let washLift: Float = 0.003
    private static let vertexBudget = 45_000

    static func triangles(from anchors: [ARMeshAnchor], limit: Int = 22_000) -> [Triangle] {
        let total = anchors.reduce(0) { $0 + $1.geometry.faces.count }
        guard total > 0 else { return [] }
        let step = max(1, total / max(limit, 1))
        var result: [Triangle] = []
        result.reserveCapacity(min(total, limit + anchors.count))
        for anchor in anchors {
            let faces = anchor.geometry.faces
            guard faces.indexCountPerPrimitive == 3, faces.bytesPerIndex == 2 || faces.bytesPerIndex == 4 else { continue }
            let transform = anchor.transform
            var face = 0
            while face < faces.count {
                let base = face * 3
                guard
                    let p0 = vertex(anchor.geometry.vertices, index: faceIndex(faces, index: base)),
                    let p1 = vertex(anchor.geometry.vertices, index: faceIndex(faces, index: base + 1)),
                    let p2 = vertex(anchor.geometry.vertices, index: faceIndex(faces, index: base + 2))
                else {
                    face += step
                    continue
                }
                let a = world(p0, transform)
                let b = world(p1, transform)
                let c = world(p2, transform)
                let cross = simd_cross(b - a, c - a)
                let length = simd_length(cross)
                if length > 0.00001 {
                    result.append(Triangle(a: a, b: b, c: c, normal: cross / length))
                }
                face += step
            }
        }
        return result
    }

    static func wireDescriptors(triangles: [Triangle]) -> [MeshDescriptor] {
        var edges: [EdgeKey: EdgeAccum] = [:]
        edges.reserveCapacity(triangles.count)
        for triangle in triangles {
            accumulate(&edges, triangle.a, triangle.b, triangle.normal)
            accumulate(&edges, triangle.b, triangle.c, triangle.normal)
            accumulate(&edges, triangle.c, triangle.a, triangle.normal)
            if edges.count > 40_000 { break }
        }
        var builder = ChunkBuilder()
        for edge in edges.values {
            var normal = edge.normal
            let length = simd_length(normal)
            guard length > 0.0001 else { continue }
            normal /= length
            appendWire(a: edge.a + normal * wireLift, b: edge.b + normal * wireLift, to: &builder)
        }
        builder.flush()
        return builder.descriptors
    }

    /// One descriptor list per opacity band, from the middle of the view outward.
    static func washDescriptors(
        triangles: [Triangle],
        cameraPosition: SIMD3<Float>,
        cameraForward: SIMD3<Float>,
        viewport: CGSize,
        project: (SIMD3<Float>) -> CGPoint?
    ) -> [[MeshDescriptor]] {
        var builders = Array(repeating: ChunkBuilder(), count: washOpacities.count)
        guard viewport.width > 1, viewport.height > 1 else {
            return Array(repeating: [], count: washOpacities.count)
        }
        for triangle in triangles {
            let centroid = (triangle.a + triangle.b + triangle.c) / 3
            guard let band = band(
                centroid: centroid,
                normal: triangle.normal,
                cameraPosition: cameraPosition,
                cameraForward: cameraForward,
                viewport: viewport,
                project: project
            ) else { continue }
            let lift = triangle.normal * washLift
            appendWash(
                a: triangle.a + lift,
                b: triangle.b + lift,
                c: triangle.c + lift,
                to: &builders[band]
            )
        }
        for index in builders.indices {
            builders[index].flush()
        }
        return builders.map(\.descriptors)
    }

    private static func band(
        centroid: SIMD3<Float>,
        normal: SIMD3<Float>,
        cameraPosition: SIMD3<Float>,
        cameraForward: SIMD3<Float>,
        viewport: CGSize,
        project: (SIMD3<Float>) -> CGPoint?
    ) -> Int? {
        let toward = centroid - cameraPosition
        let distance = simd_length(toward)
        guard distance > 0.18, distance < 4.2 else { return nil }
        let direction = toward / distance
        guard simd_dot(direction, cameraForward) > 0.42 else { return nil }
        guard -simd_dot(normal, direction) > 0.08 else { return nil }
        guard let point = project(centroid), point.x.isFinite, point.y.isFinite else { return nil }
        let nx = (point.x / viewport.width) - 0.5
        let ny = (point.y / viewport.height) - 0.5
        let radius = sqrt((nx / 0.62) * (nx / 0.62) + (ny / 0.62) * (ny / 0.62))
        guard radius < 1.2 else { return nil }
        if radius < 0.42 { return 0 }
        if radius < 0.72 { return 1 }
        if radius < 0.98 { return 2 }
        return 3
    }

    private struct EdgeKey: Hashable {
        var ax: Int32
        var ay: Int32
        var az: Int32
        var bx: Int32
        var by: Int32
        var bz: Int32

        init(_ p: SIMD3<Float>, _ q: SIMD3<Float>) {
            let a = quantize(p)
            let b = quantize(q)
            if (a.x, a.y, a.z) <= (b.x, b.y, b.z) {
                (ax, ay, az) = (a.x, a.y, a.z)
                (bx, by, bz) = (b.x, b.y, b.z)
            } else {
                (ax, ay, az) = (b.x, b.y, b.z)
                (bx, by, bz) = (a.x, a.y, a.z)
            }
        }
    }

    private final class EdgeAccum {
        var a: SIMD3<Float>
        var b: SIMD3<Float>
        var normal: SIMD3<Float>
        init(a: SIMD3<Float>, b: SIMD3<Float>, normal: SIMD3<Float>) {
            self.a = a
            self.b = b
            self.normal = normal
        }
    }

    private struct ChunkBuilder {
        private(set) var descriptors: [MeshDescriptor] = []
        private var positions: [SIMD3<Float>] = []
        private var indices: [UInt32] = []

        mutating func add(positions extra: [SIMD3<Float>], indices extraIndices: [UInt32]) {
            if positions.count + extra.count > vertexBudget {
                flush()
            }
            let base = UInt32(positions.count)
            positions.append(contentsOf: extra)
            indices.append(contentsOf: extraIndices.map { $0 &+ base })
        }

        mutating func flush() {
            guard indices.count >= 3 else {
                positions.removeAll(keepingCapacity: true)
                indices.removeAll(keepingCapacity: true)
                return
            }
            var descriptor = MeshDescriptor(name: "lidar")
            descriptor.positions = MeshBuffers.Positions(positions)
            descriptor.primitives = .triangles(indices)
            descriptors.append(descriptor)
            positions.removeAll(keepingCapacity: true)
            indices.removeAll(keepingCapacity: true)
        }
    }

    private static func quantize(_ point: SIMD3<Float>) -> (x: Int32, y: Int32, z: Int32) {
        func part(_ value: Float) -> Int32 {
            guard value.isFinite else { return 0 }
            let scaled = (value * 200).rounded()
            if scaled >= Float(Int32.max) { return Int32.max }
            if scaled <= Float(Int32.min) { return Int32.min }
            return Int32(scaled)
        }
        return (part(point.x), part(point.y), part(point.z))
    }

    private static func accumulate(_ edges: inout [EdgeKey: EdgeAccum], _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ normal: SIMD3<Float>) {
        let length = simd_distance(a, b)
        guard length > 0.004, length < 0.6 else { return }
        let key = EdgeKey(a, b)
        if let existing = edges[key] {
            existing.normal += normal
        } else if edges.count < 40_000 {
            edges[key] = EdgeAccum(a: a, b: b, normal: normal)
        }
    }

    private static func appendWire(a: SIMD3<Float>, b: SIMD3<Float>, to builder: inout ChunkBuilder) {
        let delta = b - a
        let length = simd_length(delta)
        guard length > 0.004 else { return }
        let direction = delta / length
        let helper: SIMD3<Float> = abs(direction.y) > 0.92 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0)
        let side = simd_normalize(simd_cross(direction, helper)) * wireHalfWidth
        builder.add(
            positions: [a - side, a + side, b + side, b - side],
            indices: [0, 1, 2, 0, 2, 3, 0, 2, 1, 0, 3, 2]
        )
    }

    /// Flat ribbons along each segment (for the saved rooms' outline), `halfWidth` either side,
    /// facing up for level lines and facing out for upright ones.
    static func ribbonDescriptors(_ segments: [(SIMD3<Float>, SIMD3<Float>)], halfWidth: Float) -> [MeshDescriptor] {
        var builder = ChunkBuilder()
        for (a, b) in segments {
            let delta = b - a
            let length = simd_length(delta)
            guard length > 0.01 else { continue }
            let direction = delta / length
            let helper: SIMD3<Float> = abs(direction.y) > 0.92 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0)
            let side = simd_normalize(simd_cross(direction, helper)) * halfWidth
            builder.add(positions: [a - side, a + side, b + side, b - side],
                        indices: [0, 1, 2, 0, 2, 3, 0, 2, 1, 0, 3, 2])
        }
        builder.flush()
        return builder.descriptors
    }

    /// Lines over the camera in the style of Apple's room scanner: each segment as two crossed ribbons
    /// `halfWidth` either side, so it reads from any angle and never sinks into the wall it lies on.
    static func lineDescriptors(_ segments: [(SIMD3<Float>, SIMD3<Float>)], halfWidth: Float) -> [MeshDescriptor] {
        var builder = ChunkBuilder()
        for (a, b) in segments {
            let delta = b - a
            let length = simd_length(delta)
            guard length > 0.01 else { continue }
            let direction = delta / length
            let helper: SIMD3<Float> = abs(direction.y) > 0.92 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0)
            let side = simd_normalize(simd_cross(direction, helper))
            let other = simd_normalize(simd_cross(direction, side))
            for s in [side * halfWidth, other * halfWidth] {
                builder.add(positions: [a - s, a + s, b + s, b - s],
                            indices: [0, 1, 2, 0, 2, 3, 0, 2, 1, 0, 3, 2])
            }
        }
        builder.flush()
        return builder.descriptors
    }

    /// The twelve edges of an object's box, `pad` metres out from it so the lines sit just off its surfaces.
    static func boxEdges(transform t: simd_float4x4, size: SIMD3<Float>, pad: Float) -> [(SIMD3<Float>, SIMD3<Float>)] {
        let c = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        let x = simd_normalize(SIMD3<Float>(t.columns.0.x, t.columns.0.y, t.columns.0.z)) * (size.x / 2 + pad)
        let y = simd_normalize(SIMD3<Float>(t.columns.1.x, t.columns.1.y, t.columns.1.z)) * (size.y / 2 + pad)
        let z = simd_normalize(SIMD3<Float>(t.columns.2.x, t.columns.2.y, t.columns.2.z)) * (size.z / 2 + pad)
        var corners: [SIMD3<Float>] = []
        for i in 0..<8 {
            let sx: Float = (i & 1) == 0 ? -1 : 1
            let sy: Float = (i & 2) == 0 ? -1 : 1
            let sz: Float = (i & 4) == 0 ? -1 : 1
            corners.append(c + x * sx + y * sy + z * sz)
        }
        var edges: [(SIMD3<Float>, SIMD3<Float>)] = []
        for i in 0..<8 {
            for bit in [1, 2, 4] where (i & bit) == 0 { edges.append((corners[i], corners[i | bit])) }
        }
        return edges
    }

    /// Each wall as a solid panel, seen from both sides: the walls of a room that is done.
    static func wallPanels(_ walls: [(transform: simd_float4x4, size: SIMD3<Float>)]) -> [MeshDescriptor] {
        var builder = ChunkBuilder()
        for w in walls {
            let t = w.transform
            let c = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
            let x = simd_normalize(SIMD3<Float>(t.columns.0.x, t.columns.0.y, t.columns.0.z)) * (w.size.x / 2)
            let y = simd_normalize(SIMD3<Float>(t.columns.1.x, t.columns.1.y, t.columns.1.z)) * (w.size.y / 2)
            builder.add(positions: [c - x - y, c + x - y, c + x + y, c - x + y],
                        indices: [0, 1, 2, 0, 2, 3, 0, 2, 1, 0, 3, 2])
        }
        builder.flush()
        return builder.descriptors
    }

    /// A flat fill over the floor of a room that is done, just above the floor at `y`. `triangles` index `outline`.
    static func floorFill(_ outline: [SIMD2<Float>], triangles: [(Int, Int, Int)], y: Float) -> [MeshDescriptor] {
        var builder = ChunkBuilder()
        let lift = y + 0.01
        for (i, j, k) in triangles where i < outline.count && j < outline.count && k < outline.count {
            let a = SIMD3<Float>(outline[i].x, lift, outline[i].y)
            let b = SIMD3<Float>(outline[j].x, lift, outline[j].y)
            let c = SIMD3<Float>(outline[k].x, lift, outline[k].y)
            builder.add(positions: [a, b, c], indices: [0, 1, 2, 0, 2, 1])
        }
        builder.flush()
        return builder.descriptors
    }

    /// The edges of each wall (foot, top and both ends), from its transform and size, lifted just
    /// off the floor so the foot line isn't hidden by it.
    static func wallOutline(transform t: simd_float4x4, width: Float, height: Float) -> [(SIMD3<Float>, SIMD3<Float>)] {
        let c = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        let x = simd_normalize(SIMD3<Float>(t.columns.0.x, t.columns.0.y, t.columns.0.z)) * (width / 2)
        let y = simd_normalize(SIMD3<Float>(t.columns.1.x, t.columns.1.y, t.columns.1.z)) * (height / 2)
        let lift = SIMD3<Float>(0, 0.02, 0)
        let a0 = c - x - y + lift, b0 = c + x - y + lift
        let a1 = c - x + y, b1 = c + x + y
        return [(a0, b0), (a1, b1), (a0, a1), (b0, b1)]
    }

    private static func appendWash(a: SIMD3<Float>, b: SIMD3<Float>, c: SIMD3<Float>, to builder: inout ChunkBuilder) {
        builder.add(
            positions: [a, b, c],
            indices: [0, 1, 2, 0, 2, 1]
        )
    }

    private static func vertex(_ source: ARGeometrySource, index: Int) -> SIMD3<Float>? {
        guard index >= 0, index < source.count else { return nil }
        let pointer = source.buffer.contents().advanced(by: source.offset + source.stride * index)
        return SIMD3(
            pointer.load(fromByteOffset: 0, as: Float.self),
            pointer.load(fromByteOffset: 4, as: Float.self),
            pointer.load(fromByteOffset: 8, as: Float.self)
        )
    }

    private static func faceIndex(_ element: ARGeometryElement, index: Int) -> Int {
        let pointer = element.buffer.contents().advanced(by: index * element.bytesPerIndex)
        if element.bytesPerIndex == 2 {
            return Int(pointer.load(as: UInt16.self))
        }
        return Int(pointer.load(as: UInt32.self))
    }

    private static func world(_ point: SIMD3<Float>, _ transform: simd_float4x4) -> SIMD3<Float> {
        let transformed = transform * SIMD4<Float>(point.x, point.y, point.z, 1)
        return SIMD3(transformed.x, transformed.y, transformed.z)
    }
}
