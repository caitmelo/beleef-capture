import Foundation

// Shapes a scan can hold that a plain "walls and rooms" reading gets wrong: flights of stairs that
// turn, posts and columns, and a room that was scanned twice.

/// The shape of a staircase, read from the path walked up it.
public enum StairShape {
    public enum Kind: String, Sendable { case straight, lShape, uShape, spiral }

    /// One straight run of treads.
    public struct Leg: Equatable, Sendable {
        public var center: Point2
        /// Unit vector in the direction of climb.
        public var direction: Point2
        public var length: Double
    }

    /// Points at least `step` apart along the path, so jitter in the walk does not read as turning.
    static func thinned(_ path: [Point2], step: Double = 0.3) -> [Point2] {
        var out: [Point2] = []
        for p in path {
            if let last = out.last, last.distance(to: p) < step { continue }
            out.append(p)
        }
        if let end = path.last, let last = out.last, last.distance(to: end) > 0.05 { out.append(end) }
        return out
    }

    static func wrapped(_ a: Double) -> Double {
        var v = a
        while v > Double.pi { v -= 2 * Double.pi }
        while v < -Double.pi { v += 2 * Double.pi }
        return v
    }

    /// Straight, L, U or spiral, with a leg for each straight run (none for a spiral).
    public static func classify(_ path: [Point2]) -> (kind: Kind, legs: [Leg]) {
        let pts = thinned(path)
        guard pts.count >= 2 else { return (.straight, []) }
        var headings: [Double] = []
        for i in 1..<pts.count {
            let d = pts[i] - pts[i - 1]
            headings.append(atan2(d.y, d.x))
        }
        // Turning so far, at each point after the first.
        var turned: [Double] = [0]
        if headings.count >= 2 {
            for i in 1..<headings.count { turned.append(turned[i - 1] + wrapped(headings[i] - headings[i - 1])) }
        }
        let total = turned.last ?? 0
        let degrees = abs(total) * 180 / Double.pi
        let kind: Kind = degrees < 35 ? .straight : (degrees < 135 ? .lShape : (degrees < 235 ? .uShape : .spiral))
        if kind == .spiral { return (kind, []) }
        let corners = kind == .straight ? 0 : (kind == .lShape ? 1 : 2)
        // Each corner is where the turning passes the middle of its quarter turn.
        var cuts: [Int] = [0]
        if corners > 0 {
            for k in 1...corners {
                let mark = abs(total) * (Double(k) - 0.5) / Double(corners)
                if let i = turned.firstIndex(where: { abs($0) >= mark }) {
                    // `turned[i]` belongs to the segment ending at point i + 1; the corner is at point i.
                    let at = min(max(i, 1), pts.count - 2)
                    if at > (cuts.last ?? 0) { cuts.append(at) }
                }
            }
        }
        cuts.append(pts.count - 1)
        var legs: [Leg] = []
        for i in 1..<cuts.count {
            let a = pts[cuts[i - 1]], b = pts[cuts[i]]
            let run = b - a
            let len = run.length
            guard len >= 0.6 else { continue }
            legs.append(Leg(center: (a + b) / 2, direction: Point2(run.x / len, run.y / len), length: len))
        }
        if legs.isEmpty, let first = pts.first, let last = pts.last, first.distance(to: last) >= 0.6 {
            let run = last - first
            let len = run.length
            legs = [Leg(center: (first + last) / 2, direction: Point2(run.x / len, run.y / len), length: len)]
        }
        return (kind, legs)
    }

    /// The box round a path: its middle and its larger side.
    public static func footprint(_ path: [Point2]) -> (center: Point2, side: Double)? {
        guard let first = path.first else { return nil }
        var lo = first, hi = first
        for p in path {
            lo = Point2(min(lo.x, p.x), min(lo.y, p.y))
            hi = Point2(max(hi.x, p.x), max(hi.y, p.y))
        }
        return (Point2((lo.x + hi.x) / 2, (lo.y + hi.y) / 2), max(hi.x - lo.x, hi.y - lo.y))
    }
}

public enum PolygonOverlap {
    /// How much of the smaller of two outlines lies inside the other, 0 to 1. Measured by sampling,
    /// which is plenty for "is this the same room scanned twice".
    public static func share(_ a: [Point2], _ b: [Point2], samples: Int = 24) -> Double {
        guard a.count >= 3, b.count >= 3 else { return 0 }
        let small = Geometry.area(a) <= Geometry.area(b) ? a : b
        let big = Geometry.area(a) <= Geometry.area(b) ? b : a
        let xs = small.map(\.x), ys = small.map(\.y)
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max(), x1 > x0, y1 > y0 else { return 0 }
        var inSmall = 0, inBoth = 0
        for i in 0..<samples {
            for j in 0..<samples {
                let p = Point2(x0 + (x1 - x0) * (Double(i) + 0.5) / Double(samples), y0 + (y1 - y0) * (Double(j) + 0.5) / Double(samples))
                guard Geometry.contains(small, p) else { continue }
                inSmall += 1
                if Geometry.contains(big, p) { inBoth += 1 }
            }
        }
        return inSmall == 0 ? 0 : Double(inBoth) / Double(inSmall)
    }
}

extension Floor {
    /// A small closed loop of walls standing on its own (a post, a column, a chimney breast seen from
    /// all sides) is a column, not a room. Returns how many were changed.
    @discardableResult
    public mutating func replaceTinyLoopsWithColumns(maxSide: Double = 0.6) -> Int {
        var made = 0
        // The usual face search drops anything under 0.6 m², which is every post: look at small faces too.
        for ring in PlanTopology.faces(vertices: vertices, walls: walls, minArea: 0.01) {
            let poly = ring.compactMap { point($0) }
            guard poly.count >= 3, poly.count == ring.count, Geometry.area(poly) >= 0.01,
                  let extents = Geometry.orientedExtents(poly), extents.length <= maxSide else { continue }
            let ids = Set(ring)
            // Standing free: no wall runs from the loop to anything else.
            if walls.contains(where: { ids.contains($0.start) != ids.contains($0.end) }) { continue }
            let loopWalls = Set(walls.filter { ids.contains($0.start) && ids.contains($0.end) }.map(\.id))
            if openings.contains(where: { loopWalls.contains($0.wallID) }) { continue }
            let xs = poly.map(\.x), ys = poly.map(\.y)
            let w = (xs.max() ?? 0) - (xs.min() ?? 0), d = (ys.max() ?? 0) - (ys.min() ?? 0)
            walls.removeAll { loopWalls.contains($0.id) }
            rooms.removeAll { room in room.vertexIDs.allSatisfy { ids.contains($0) } }
            icons.append(PlacedIcon(symbol: "column.square", position: Geometry.centroid(poly), rotation: 0,
                                    width: max(0.15, w), depth: max(0.15, d)))
            made += 1
        }
        if made > 0 { pruneVertices() }
        return made
    }

    /// The rooms of a piece about to be merged that are already on this plan: the same room scanned
    /// a second time. A room here that is only an estimate does not count, so a better scan of it
    /// still goes in.
    public func repeatedRooms(in piece: Floor, angle: Double, offset: Point2, share: Double = 0.7) -> Set<UUID> {
        var out = Set<UUID>()
        for theirs in piece.rooms {
            let poly = piece.polygon(of: theirs).map { piece.placed($0, angle: angle, offset: offset) }
            guard poly.count >= 3 else { continue }
            for mine in rooms where !mine.isApproximate && !mine.isSection {
                let other = polygon(of: mine)
                guard other.count >= 3 else { continue }
                let areaRatio = Geometry.area(poly) / max(0.01, Geometry.area(other))
                if areaRatio > 0.6, areaRatio < 1.6, PolygonOverlap.share(poly, other) >= share {
                    out.insert(theirs.id)
                    break
                }
            }
        }
        return out
    }
}
