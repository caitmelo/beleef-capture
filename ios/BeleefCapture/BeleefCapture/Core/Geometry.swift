import Foundation

/// A 2D point or vector in plan space. Units are always metres.
/// +x is right, +y is down the page (RoomPlan's +z), seen from above.
public struct Point2: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = Point2(0, 0)

    public static func + (a: Point2, b: Point2) -> Point2 { Point2(a.x + b.x, a.y + b.y) }
    public static func - (a: Point2, b: Point2) -> Point2 { Point2(a.x - b.x, a.y - b.y) }
    public static func * (a: Point2, s: Double) -> Point2 { Point2(a.x * s, a.y * s) }
    public static func / (a: Point2, s: Double) -> Point2 { Point2(a.x / s, a.y / s) }
    public static prefix func - (a: Point2) -> Point2 { Point2(-a.x, -a.y) }

    public var length: Double { (x * x + y * y).squareRoot() }

    public var normalized: Point2 {
        let l = length
        return l > 1e-12 ? self / l : .zero
    }

    /// Rotated 90° (left-hand normal in screen space).
    public var perpendicular: Point2 { Point2(-y, x) }

    public func dot(_ o: Point2) -> Double { x * o.x + y * o.y }
    public func cross(_ o: Point2) -> Double { x * o.y - y * o.x }
    public func distance(to o: Point2) -> Double { (self - o).length }
}

public enum Geometry {
    /// Shortest distance from `p` to the segment `a`–`b`.
    public static func distance(from p: Point2, toSegment a: Point2, _ b: Point2) -> Double {
        let ab = b - a
        let len2 = ab.dot(ab)
        if len2 < 1e-12 { return p.distance(to: a) }
        let t = min(1, max(0, (p - a).dot(ab) / len2))
        return p.distance(to: a + ab * t)
    }

    /// Distance along `a`→`b` of the projection of `p` (not clamped).
    public static func projectedOffset(of p: Point2, onto a: Point2, _ b: Point2) -> Double {
        (p - a).dot((b - a).normalized)
    }

    /// Signed area (shoelace). Positive or negative depending on winding.
    public static func signedArea(_ poly: [Point2]) -> Double {
        guard poly.count >= 3 else { return 0 }
        var s = 0.0
        for i in poly.indices {
            let a = poly[i]
            let b = poly[(i + 1) % poly.count]
            s += a.cross(b)
        }
        return s / 2
    }

    /// Area in square metres.
    public static func area(_ poly: [Point2]) -> Double { abs(signedArea(poly)) }

    public static func perimeter(_ poly: [Point2]) -> Double {
        guard poly.count >= 2 else { return 0 }
        var s = 0.0
        for i in poly.indices { s += poly[i].distance(to: poly[(i + 1) % poly.count]) }
        return s
    }

    /// Area-weighted centroid, falling back to the vertex average.
    public static func centroid(_ poly: [Point2]) -> Point2 {
        guard !poly.isEmpty else { return .zero }
        let a = signedArea(poly)
        if abs(a) < 1e-9 {
            return poly.reduce(.zero, +) / Double(poly.count)
        }
        var cx = 0.0, cy = 0.0
        for i in poly.indices {
            let p = poly[i], q = poly[(i + 1) % poly.count]
            let c = p.cross(q)
            cx += (p.x + q.x) * c
            cy += (p.y + q.y) * c
        }
        return Point2(cx / (6 * a), cy / (6 * a))
    }

    /// Even-odd point-in-polygon test.
    public static func contains(_ poly: [Point2], _ p: Point2) -> Bool {
        guard poly.count >= 3 else { return false }
        var inside = false
        var j = poly.count - 1
        for i in poly.indices {
            let a = poly[i], b = poly[j]
            if (a.y > p.y) != (b.y > p.y) {
                let xCross = (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x
                if p.x < xCross { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    /// Overall width × depth of a room, measured along its longest edge
    /// and the perpendicular. For a rectangle this is exactly its two side lengths.
    public static func orientedExtents(_ poly: [Point2]) -> (length: Double, width: Double)? {
        guard poly.count >= 3 else { return nil }
        var best = Point2(1, 0)
        var bestLen = -1.0
        for i in poly.indices {
            let e = poly[(i + 1) % poly.count] - poly[i]
            if e.length > bestLen { bestLen = e.length; best = e.normalized }
        }
        let n = best.perpendicular
        let us = poly.map { $0.dot(best) }
        let vs = poly.map { $0.dot(n) }
        let a = us.max()! - us.min()!
        let b = vs.max()! - vs.min()!
        return (max(a, b), min(a, b))
    }
}

/// Formats lengths and areas consistently across the app.
public enum MeasureFormat {
    /// e.g. "3.42 m"
    public static func metres(_ m: Double, decimals: Int = 2) -> String {
        String(format: "%.\(decimals)f m", m)
    }

    /// e.g. "3420" (millimetres, as builders mark them)
    public static func millimetres(_ m: Double) -> String {
        String(format: "%.0f", (m * 1000).rounded())
    }

    /// e.g. "12.6 m²"
    public static func area(_ m2: Double) -> String {
        String(format: "%.1f m²", m2)
    }
}
