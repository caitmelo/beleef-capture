import Foundation

/// Turns a rough finger-drawn outline into a clean shape: a rectangle, a circle, an oval, a
/// straight-edged outline, or an open line. Works in any units (plan metres or screen points).
public enum ShapeRecognizer {
    public enum Result: Equatable, Sendable {
        case rect(center: Point2, width: Double, height: Double, turn: Double)
        case circle(center: Point2, radius: Double)
        case ellipse(center: Point2, width: Double, height: Double)
        case polygon([Point2])
        case line([Point2])

        public var form: ShapeForm {
            switch self {
            case .rect: return .rect
            case .circle: return .circle
            case .ellipse: return .ellipse
            case .polygon: return .polygon
            case .line: return .line
            }
        }
    }

    /// Nil when the stroke is too short to mean anything.
    public static func recognise(_ raw: [Point2]) -> Result? {
        let pts = dedupe(raw)
        guard pts.count >= 3 else { return nil }
        let xs = pts.map(\.x), ys = pts.map(\.y)
        let lo = Point2(xs.min()!, ys.min()!), hi = Point2(xs.max()!, ys.max()!)
        let diag = lo.distance(to: hi)
        guard diag > 1e-6 else { return nil }
        var length = 0.0
        for i in 1..<pts.count { length += pts[i - 1].distance(to: pts[i]) }

        // An open stroke is a line: its ends are far apart compared with how far the finger went.
        let gap = pts.first!.distance(to: pts.last!)
        if gap > 0.3 * length {
            return .line(simplify(pts, tolerance: diag * 0.04))
        }

        // Corners of the closed outline.
        var corners = simplify(pts + [pts[0]], tolerance: diag * 0.06)
        if corners.count > 1, corners.first!.distance(to: corners.last!) < diag * 0.12 { corners.removeLast() }
        corners = mergeClose(corners, within: diag * 0.1)
        corners = dropFlat(corners)

        if corners.count == 4, let r = rectangle(corners) { return r }

        // Round shapes: every point sits near an oval that fills the bounding box.
        let c = Point2((lo.x + hi.x) / 2, (lo.y + hi.y) / 2)
        let a = (hi.x - lo.x) / 2, b = (hi.y - lo.y) / 2
        if a > 1e-6, b > 1e-6 {
            var err = 0.0
            for p in pts {
                let nx = (p.x - c.x) / a, ny = (p.y - c.y) / b
                err += abs((nx * nx + ny * ny).squareRoot() - 1)
            }
            err /= Double(pts.count)
            if err < 0.13, corners.count != 3 {
                let ratio = min(a, b) / max(a, b)
                if ratio > 0.82 { return .circle(center: c, radius: (a + b) / 2) }
                return .ellipse(center: c, width: 2 * a, height: 2 * b)
            }
        }

        if corners.count >= 3 { return .polygon(squareUp(corners)) }
        return .rect(center: c, width: max(2 * a, diag * 0.05), height: max(2 * b, diag * 0.05), turn: 0)
    }

    /// Four corners with roughly square angles become a rectangle; one near level is made level.
    static func rectangle(_ q: [Point2]) -> Result? {
        for i in 0..<4 {
            let p = q[(i + 3) % 4], c = q[i], n = q[(i + 1) % 4]
            let u = (p - c).normalized, v = (n - c).normalized
            if abs(u.dot(v)) > 0.42 { return nil } // more than about 25° off square
        }
        let c = Point2(q.map(\.x).reduce(0, +) / 4, q.map(\.y).reduce(0, +) / 4)
        let e0 = (q[0].distance(to: q[1]) + q[2].distance(to: q[3])) / 2
        let e1 = (q[1].distance(to: q[2]) + q[3].distance(to: q[0])) / 2
        // Direction of the first pair of sides, averaged.
        let d = ((q[1] - q[0]) + (q[2] - q[3])).normalized
        var angle = atan2(d.y, d.x)
        var w = e0, h = e1
        // Bring the angle into (−45°, 45°] by swapping the sides.
        while angle > .pi / 4 { angle -= .pi / 2; swap(&w, &h) }
        while angle <= -.pi / 4 { angle += .pi / 2; swap(&w, &h) }
        if abs(angle) < 12 * .pi / 180 { angle = 0 }
        return .rect(center: c, width: w, height: h, turn: angle)
    }

    /// Edges of a straight-edged outline that are nearly level or upright are made exactly so.
    static func squareUp(_ poly: [Point2]) -> [Point2] {
        var out = poly
        let n = out.count
        for i in 0..<n {
            let j = (i + 1) % n
            let d = out[j] - out[i]
            guard d.length > 1e-9 else { continue }
            let ang = abs(atan2(d.y, d.x))
            let tol = 9 * Double.pi / 180
            if ang < tol || abs(ang - .pi) < tol {
                let y = (out[i].y + out[j].y) / 2
                out[i].y = y; out[j].y = y
            } else if abs(ang - .pi / 2) < tol {
                let x = (out[i].x + out[j].x) / 2
                out[i].x = x; out[j].x = x
            }
        }
        return out
    }

    // MARK: Helpers

    static func dedupe(_ pts: [Point2]) -> [Point2] {
        var out: [Point2] = []
        for p in pts where out.last.map({ $0.distance(to: p) > 1e-9 }) ?? true { out.append(p) }
        return out
    }

    /// Ramer–Douglas–Peucker.
    public static func simplify(_ pts: [Point2], tolerance: Double) -> [Point2] {
        guard pts.count > 2 else { return pts }
        var keep = [Bool](repeating: false, count: pts.count)
        keep[0] = true
        keep[pts.count - 1] = true
        var stack = [(0, pts.count - 1)]
        while let top = stack.popLast() {
            let a = top.0, b = top.1
            guard b > a + 1 else { continue }
            var worst = 0.0, at = -1
            for i in (a + 1)..<b {
                let d = Geometry.distance(from: pts[i], toSegment: pts[a], pts[b])
                if d > worst { worst = d; at = i }
            }
            if worst > tolerance, at > 0 {
                keep[at] = true
                stack.append((a, at))
                stack.append((at, b))
            }
        }
        return pts.indices.filter { keep[$0] }.map { pts[$0] }
    }

    static func mergeClose(_ pts: [Point2], within d: Double) -> [Point2] {
        var out: [Point2] = []
        for p in pts {
            if let last = out.last, last.distance(to: p) < d {
                out[out.count - 1] = (last + p) / 2
            } else {
                out.append(p)
            }
        }
        if out.count > 2, out.first!.distance(to: out.last!) < d {
            out[0] = (out[0] + out[out.count - 1]) / 2
            out.removeLast()
        }
        return out
    }

    /// Removes corners that barely turn.
    static func dropFlat(_ pts: [Point2]) -> [Point2] {
        guard pts.count > 3 else { return pts }
        var out = pts
        var changed = true
        while changed, out.count > 3 {
            changed = false
            for i in out.indices {
                let p = out[(i + out.count - 1) % out.count], c = out[i], n = out[(i + 1) % out.count]
                let u = (c - p).normalized, v = (n - c).normalized
                if u.dot(v) > 0.94 { // under about 20° of turn
                    out.remove(at: i)
                    changed = true
                    break
                }
            }
        }
        return out
    }
}
