import Foundation

// Rooms are measured the way a tape measure reads them: from the face of one wall to the face of
// the opposite wall. A wall's line on the plan is its scanned face when the scan saw one side of it
// (most outside walls), and the middle of the wall when it saw both sides (walls between rooms).
// Only in the second case is there anything to take off, and then it is half the measured thickness.

extension Floor {
    /// How far the inside face of the wall between two corners sits from the wall's line.
    public func faceInset(between a: UUID, and b: UUID) -> Double {
        for w in walls where (w.start == a && w.end == b) || (w.start == b && w.end == a) {
            if w.isDivider { return 0 }
            guard let t = w.scanThickness, t.isFinite, t > 0 else { return 0 }
            return min(0.2, t / 2)
        }
        return 0
    }

    /// The room's outline moved in to the inside faces of its walls. The same as `polygon(of:)`
    /// when no wall of the room has a measured thickness.
    public func insidePolygon(of room: Room) -> [Point2] {
        let ids = room.vertexIDs.filter { point($0) != nil }
        let poly = ids.compactMap { point($0) }
        guard poly.count >= 3 else { return poly }
        var insets: [Double] = []
        var any = false
        for i in ids.indices {
            let d = faceInset(between: ids[i], and: ids[(i + 1) % ids.count])
            if d > 0 { any = true }
            insets.append(d)
        }
        guard any else { return poly }
        let moved = InsideFace.inset(poly, by: insets)
        // An inset that folds a small room in on itself is worse than none.
        let before = Geometry.area(poly), after = Geometry.area(moved)
        return after > before * 0.5 && after <= before + 1e-6 ? moved : poly
    }
}

public enum InsideFace {
    /// Twice the signed area: positive when the corners run anticlockwise in plan axes.
    static func signedDouble(_ poly: [Point2]) -> Double {
        var s = 0.0
        for i in poly.indices {
            let p = poly[i], q = poly[(i + 1) % poly.count]
            s += p.x * q.y - q.x * p.y
        }
        return s
    }

    /// Moves each edge of a simple polygon inward by its own distance and rejoins the corners.
    /// `distances[i]` belongs to the edge from corner i to corner i + 1.
    public static func inset(_ poly: [Point2], by distances: [Double]) -> [Point2] {
        let n = poly.count
        guard n >= 3, distances.count == n else { return poly }
        let turn = signedDouble(poly) >= 0 ? 1.0 : -1.0
        var dirs: [Point2] = []
        var normals: [Point2] = []
        for i in 0..<n {
            let e = poly[(i + 1) % n] - poly[i]
            let len = e.length
            let d = len > 1e-9 ? Point2(e.x / len, e.y / len) : Point2(1, 0)
            dirs.append(d)
            normals.append(Point2(-d.y * turn, d.x * turn))
        }
        var out: [Point2] = []
        for i in 0..<n {
            let prev = (i + n - 1) % n
            let o0 = distances[prev], o1 = distances[i]
            let a0 = poly[i] + normals[prev] * o0
            let a1 = poly[i] + normals[i] * o1
            let cross = dirs[prev].x * dirs[i].y - dirs[prev].y * dirs[i].x
            var p: Point2
            if abs(cross) < 1e-6 {
                // The two edges run on in one line: step in by the larger of the two.
                p = poly[i] + normals[i] * max(o0, o1)
            } else {
                let dx = a1.x - a0.x, dy = a1.y - a0.y
                let t = (dx * dirs[i].y - dy * dirs[i].x) / cross
                p = Point2(a0.x + dirs[prev].x * t, a0.y + dirs[prev].y * t)
            }
            // A very sharp corner would throw the point far away; keep it near the corner instead.
            let limit = max(o0, o1) * 4 + 1e-9
            if p.distance(to: poly[i]) > limit { p = poly[i] + normals[prev] * o0 + normals[i] * o1 }
            out.append(p)
        }
        return out
    }

    /// The thickness of a wall whose two faces were both scanned: the gap between two parallel
    /// scanned surfaces lying either side of the wall's line. Kept between 70 and 400 mm; nil when
    /// only one face was seen.
    public static func thickness(lineFrom a: Point2, to b: Point2, faces: [(a: Point2, b: Point2)]) -> Double? {
        let v = b - a
        let len = v.length
        guard len > 0.2 else { return nil }
        let dir = Point2(v.x / len, v.y / len)
        let normal = Point2(-dir.y, dir.x)
        var offsets: [Double] = []
        for f in faces {
            let fv = f.b - f.a
            let fl = fv.length
            guard fl > 0.2 else { continue }
            let fd = Point2(fv.x / fl, fv.y / fl)
            guard abs(fd.x * dir.y - fd.y * dir.x) < 0.09 else { continue }   // within about 5 degrees
            // The face must run alongside at least half of the wall (or of itself).
            let s0 = (f.a - a).dot(dir), s1 = (f.b - a).dot(dir)
            let overlap = min(len, max(s0, s1)) - max(0, min(s0, s1))
            guard overlap >= min(len, fl) * 0.5 else { continue }
            let mid = Point2((f.a.x + f.b.x) / 2, (f.a.y + f.b.y) / 2)
            let off = (mid - a).dot(normal)
            guard abs(off) <= 0.25 else { continue }
            offsets.append(off)
        }
        guard let lo = offsets.min(), let hi = offsets.max() else { return nil }
        let gap = hi - lo
        // Both faces, one each side of the line (or very nearly), and a believable wall.
        guard gap >= 0.07, gap <= 0.4, lo < 0.02, hi > -0.02 else { return nil }
        return gap
    }
}
