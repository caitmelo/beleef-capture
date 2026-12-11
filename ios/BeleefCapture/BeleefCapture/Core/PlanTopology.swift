import Foundation

/// Finds the enclosed areas (rooms) in a network of walls.
public enum PlanTopology {
    /// Every enclosed face of the wall graph, as rings of vertex ids.
    /// Faces smaller than `minArea` square metres, and the outside of the building, are dropped.
    ///
    /// Same left-hand walk as the original ScanLayout and processor/src/scan-faces.ts:
    /// edges around each corner are sorted by angle, and each step turns to the
    /// previous edge in that order.
    public static func faces(vertices: [Vertex], walls: [Wall], minArea: Double = 0.6) -> [[UUID]] {
        var pos: [UUID: Point2] = [:]
        for v in vertices { pos[v.id] = v.position }

        var adj: [UUID: [UUID]] = [:]
        var seenEdge = Set<String>()
        for w in walls where w.start != w.end {
            guard pos[w.start] != nil, pos[w.end] != nil else { continue }
            let key = w.start.uuidString < w.end.uuidString ? "\(w.start)|\(w.end)" : "\(w.end)|\(w.start)"
            if seenEdge.contains(key) { continue }
            seenEdge.insert(key)
            adj[w.start, default: []].append(w.end)
            adj[w.end, default: []].append(w.start)
        }
        for (id, list) in adj {
            let o = pos[id]!
            adj[id] = list.sorted {
                let a = pos[$0]! - o, b = pos[$1]! - o
                return atan2(a.y, a.x) < atan2(b.y, b.x)
            }
        }

        func next(from u: UUID, via v: UUID) -> UUID? {
            guard let list = adj[v], let at = list.firstIndex(of: u) else { return nil }
            return list[(at - 1 + list.count) % list.count]
        }

        var used = Set<String>()
        var result: [[UUID]] = []
        let limit = max(8, vertices.count + 4)
        // In the vertices' own order, never the dictionary's (which differs from one run to the next), so the
        // same walls always give the same rooms in the same order.
        for vertex in vertices {
            let start = vertex.id
            guard let list = adj[start] else { continue }
            for first in list {
                if used.contains("\(start)>\(first)") { continue }
                var ring: [UUID] = []
                var u = start, v = first
                var closed = false
                for _ in 0..<limit {
                    let key = "\(u)>\(v)"
                    if used.contains(key) { break }
                    used.insert(key)
                    ring.append(u)
                    guard let w = next(from: u, via: v) else { break }
                    u = v
                    v = w
                    if u == start && v == first { closed = true; break }
                }
                guard closed, ring.count >= 3 else { continue }
                let poly = ring.compactMap { pos[$0] }
                if Geometry.signedArea(poly) > minArea { result.append(ring) }
            }
        }
        return result
    }
}
