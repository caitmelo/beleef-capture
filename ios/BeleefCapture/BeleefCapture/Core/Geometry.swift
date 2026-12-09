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

    /// Shortest distance from `p` to the edge of a polygon.
    public static func distance(from p: Point2, toPolygon poly: [Point2]) -> Double {
        guard poly.count >= 2 else { return poly.first.map { $0.distance(to: p) } ?? .infinity }
        var best = Double.infinity
        for i in poly.indices {
            best = min(best, distance(from: p, toSegment: poly[i], poly[(i + 1) % poly.count]))
        }
        return best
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

    /// Area covered by any of the shapes, counting a place covered twice (two open-plan rooms drawn
    /// over each other) once. Exact: the plane is cut into upright strips at every corner and every
    /// crossing of two edges; inside a strip the covered height changes linearly, so its middle
    /// gives the strip's area.
    public static func unionArea(_ polys: [[Point2]]) -> Double {
        let shapes = polys.filter { $0.count >= 3 }
        if shapes.isEmpty { return 0 }
        if shapes.count == 1 { return area(shapes[0]) }
        var edges: [(Point2, Point2)] = []
        for p in shapes {
            for i in p.indices { edges.append((p[i], p[(i + 1) % p.count])) }
        }
        var xs: [Double] = []
        for e in edges { xs.append(e.0.x); xs.append(e.1.x) }
        for i in edges.indices {
            let (a, b) = edges[i]
            for j in (i + 1)..<edges.count {
                let (c, d) = edges[j]
                let r = b - a, s = d - c
                let den = r.cross(s)
                guard abs(den) > 1e-12 else { continue }
                let t = (c - a).cross(s) / den, u = (c - a).cross(r) / den
                if t > 0, t < 1, u > 0, u < 1 { xs.append(a.x + r.x * t) }
            }
        }
        xs.sort()
        var cuts: [Double] = []
        for x in xs {
            if let last = cuts.last, x - last <= 1e-9 { continue }
            cuts.append(x)
        }
        guard cuts.count >= 2 else { return 0 }
        var total = 0.0
        for k in 0..<(cuts.count - 1) {
            let x0 = cuts[k], x1 = cuts[k + 1]
            let xm = (x0 + x1) / 2
            var spans: [(Double, Double)] = []
            for p in shapes {
                var ys: [Double] = []
                for i in p.indices {
                    let a = p[i], b = p[(i + 1) % p.count]
                    if (a.x <= xm) != (b.x <= xm) { ys.append(a.y + (xm - a.x) * (b.y - a.y) / (b.x - a.x)) }
                }
                ys.sort()
                var i = 0
                while i + 1 < ys.count {
                    spans.append((ys[i], ys[i + 1]))
                    i += 2
                }
            }
            spans.sort { $0.0 < $1.0 }
            var covered = 0.0
            var run: (Double, Double)?
            for sp in spans {
                if let r = run, sp.0 <= r.1 {
                    run = (r.0, max(r.1, sp.1))
                } else {
                    if let r = run { covered += r.1 - r.0 }
                    run = sp
                }
            }
            if let r = run { covered += r.1 - r.0 }
            total += covered * (x1 - x0)
        }
        return total
    }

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

/// Where the floor plan and the site plan go on the sheet, so the plan is drawn as large as the page allows.
public enum SheetFit {
    public struct Box: Equatable, Sendable {
        public var x: Double, y: Double, w: Double, h: Double
        public init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
    }

    public struct Result: Equatable, Sendable {
        public var plan: Box
        public var site: Box?
        /// Points per metre the plan is drawn at.
        public var scale: Double
        /// True when the site plan sits beside the plan, false when it sits under it.
        public var siteBeside: Bool
    }

    /// Points per metre a plan of `planW` x `planH` metres can be drawn at in a box. `fixedW` and
    /// `fixedH` are points the plan cannot use (gaps between levels, the caption under each).
    public static func scale(planW: Double, planH: Double, boxW: Double, boxH: Double,
                             fixedW: Double = 0, fixedH: Double = 0) -> Double {
        guard planW > 0, planH > 0 else { return 0 }
        return max(0, min((boxW - fixedW) / planW, (boxH - fixedH) / planH))
    }

    /// Splits the free area of the page between the plan and the site plan. The site plan goes beside
    /// a tall plan and under a wide one, whichever leaves the plan larger, and never takes more than
    /// about a third. It gives up a little of its share if that keeps the plan near full size.
    public static func blocks(area: Box, planW: Double, planH: Double, fixedW: Double = 0, fixedH: Double = 0,
                              site: Bool, gap: Double = 28) -> Result {
        let full = scale(planW: planW, planH: planH, boxW: area.w, boxH: area.h, fixedW: fixedW, fixedH: fixedH)
        guard site else { return Result(plan: area, site: nil, scale: full, siteBeside: false) }
        var best: Result?
        for share in [0.30, 0.25, 0.20] {
            let sideW = area.w * share, underH = area.h * share
            let besidePlan = Box(x: area.x, y: area.y, w: area.w - sideW - gap, h: area.h)
            let besideSite = Box(x: area.x + area.w - sideW, y: area.y + 10, w: sideW, h: area.h - 20)
            let underPlan = Box(x: area.x, y: area.y, w: area.w, h: area.h - underH - gap)
            let underSite = Box(x: area.x + area.w * 0.15, y: area.y + area.h - underH, w: area.w * 0.7, h: underH)
            let a = scale(planW: planW, planH: planH, boxW: besidePlan.w, boxH: besidePlan.h, fixedW: fixedW, fixedH: fixedH)
            let b = scale(planW: planW, planH: planH, boxW: underPlan.w, boxH: underPlan.h, fixedW: fixedW, fixedH: fixedH)
            let pick = a >= b
                ? Result(plan: besidePlan, site: besideSite, scale: a, siteBeside: true)
                : Result(plan: underPlan, site: underSite, scale: b, siteBeside: false)
            if best == nil || pick.scale > best!.scale { best = pick }
            if pick.scale >= 0.8 * full { return pick }
        }
        return best ?? Result(plan: area, site: nil, scale: full, siteBeside: false)
    }

    /// True when a portrait page draws the plan larger than a landscape one.
    public static func prefersPortrait(landscape: Box, portrait: Box, planW: Double, planH: Double,
                                       fixedW: Double = 0, fixedH: Double = 0, site: Bool) -> Bool {
        let l = blocks(area: landscape, planW: planW, planH: planH, fixedW: fixedW, fixedH: fixedH, site: site).scale
        let p = blocks(area: portrait, planW: planW, planH: planH, fixedW: fixedW, fixedH: fixedH, site: site).scale
        return p > l * 1.02
    }

    /// The largest part of `block` that lies inside `region` and touches none of `obstacles`.
    /// A block is only ever made smaller, never moved or cut through: for each thing in the way, the
    /// side that costs the least area is pulled back past it.
    public static func keepClear(_ block: Box, of obstacles: [Box], inside region: Box, gap: Double = 8) -> Box {
        var x0 = max(block.x, region.x), y0 = max(block.y, region.y)
        var x1 = min(block.x + block.w, region.x + region.w), y1 = min(block.y + block.h, region.y + region.h)
        for o in obstacles {
            let ox0 = o.x - gap, oy0 = o.y - gap, ox1 = o.x + o.w + gap, oy1 = o.y + o.h + gap
            guard x1 > x0, y1 > y0, ox0 < x1, ox1 > x0, oy0 < y1, oy1 > y0 else { continue }
            // Four ways to step clear; keep the one that leaves the most room.
            let w = x1 - x0, h = y1 - y0
            let options: [(area: Double, apply: Int)] = [
                (max(0, ox0 - x0) * h, 0),   // stop short of it on the right
                (max(0, x1 - ox1) * h, 1),   // start after it on the left
                (w * max(0, oy0 - y0), 2),   // stop above it
                (w * max(0, y1 - oy1), 3),   // start below it
            ]
            let best = options.max { $0.area < $1.area }!
            switch best.apply {
            case 0: x1 = max(x0, ox0)
            case 1: x0 = min(x1, ox1)
            case 2: y1 = max(y0, oy0)
            default: y0 = min(y1, oy1)
            }
        }
        return Box(x: x0, y: y0, w: max(0, x1 - x0), h: max(0, y1 - y0))
    }

    /// Whether `inner` lies wholly inside `outer`.
    public static func contains(_ outer: Box, _ inner: Box) -> Bool {
        inner.x >= outer.x - 0.5 && inner.y >= outer.y - 0.5 && inner.x + inner.w <= outer.x + outer.w + 0.5 && inner.y + inner.h <= outer.y + outer.h + 0.5
    }

    /// Whether two boxes share any area.
    public static func overlap(_ a: Box, _ b: Box) -> Bool {
        a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h
    }

    /// Keeps a dragged block on the page: the shift (in points) nearest to `wanted` that leaves `block`
    /// inside `region`. A block bigger than the region is not moved along that side.
    public static func clampShift(block: Box, wanted: Point2, region: Box) -> Point2 {
        func one(_ lo: Double, _ hi: Double, _ v: Double) -> Double { lo > hi ? 0 : min(max(v, lo), hi) }
        return Point2(one(region.x - block.x, region.x + region.w - (block.x + block.w), wanted.x),
                      one(region.y - block.y, region.y + region.h - (block.y + block.h), wanted.y))
    }
}
