import Foundation

/// "What's this?" with a window, a cupboard and glass all in view: the card shows a small picture of the thing it
/// asks about, cut from the camera frame around it with its outline drawn on. This works out where: the thing's box
/// projected into the camera picture, the piece of the picture to cut (with room around it), and the outline's
/// edges in that piece's pixels. Nil when the box can't be projected (behind the camera, or out of the picture):
/// the card then shows the whole frame with no outline.
public enum QuestionShot {
    public struct Cut: Equatable, Sendable {
        /// The piece of the camera picture to keep, in its pixels (origin top left).
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double
        /// The box's twelve edges, in the piece's pixels.
        public var edges: [[Point2]]
    }

    /// Room left around the thing, as a share of its size each side.
    public static let margin = 0.35
    /// The piece is never smaller than this share of the picture's shorter side.
    public static let smallest = 0.3

    /// The eight corners of the thing's box, in the scan's coordinates.
    public static func corners(of thing: LiveThing) -> [Vec3] {
        let along = Point2(cos(thing.heading), sin(thing.heading)), across = Point2(-sin(thing.heading), cos(thing.heading))
        let w = max(thing.width, 0.05) / 2, d = max(thing.depth, 0.05) / 2, h = max(thing.height, 0.05) / 2
        var out: [Vec3] = []
        for sy in [-1.0, 1.0] {
            for (sa, sb) in [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)] {
                let p = Point2(thing.x, thing.z) + along * (sa * w) + across * (sb * d)
                out.append(Vec3(p.x, thing.y + sy * h, p.y))
            }
        }
        return out
    }

    /// The pixel showing a point (it may fall outside the picture). Nil when it is behind or level with the camera.
    public static func project(_ p: Vec3, camera c: GroundCamera) -> Point2? {
        let d = p - c.position
        let xc = d.dot(c.right), yc = d.dot(c.up), zc = d.dot(c.back)
        guard zc < -0.05 else { return nil }
        return Point2(c.cx + c.fx * xc / -zc, c.cy - c.fy * yc / -zc)
    }

    /// Where to cut the picture for `thing`, and its outline there. Nil when any corner is behind the camera or
    /// the box lies outside the picture.
    public static func cut(_ thing: LiveThing, camera c: GroundCamera) -> Cut? {
        guard c.width > 1, c.height > 1 else { return nil }
        let pts = corners(of: thing).map { project($0, camera: c) }
        guard pts.allSatisfy({ $0 != nil }) else { return nil }
        let px = pts.compactMap { $0 }
        guard let lo = px.first else { return nil }
        var minX = lo.x, maxX = lo.x, minY = lo.y, maxY = lo.y
        for p in px {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        // Some of it must be in the picture.
        guard maxX > 0, maxY > 0, minX < c.width, minY < c.height else { return nil }
        let side = min(c.width, c.height) * smallest
        var w = max((maxX - minX) * (1 + 2 * margin), side), h = max((maxY - minY) * (1 + 2 * margin), side)
        w = min(w, c.width)
        h = min(h, c.height)
        let mid = Point2((minX + maxX) / 2, (minY + maxY) / 2)
        let x = min(max(mid.x - w / 2, 0), c.width - w), y = min(max(mid.y - h / 2, 0), c.height - h)
        let o = Point2(x, y)
        // Bottom face 0–3, top face 4–7.
        let pairs = [(0, 1), (1, 2), (2, 3), (3, 0), (4, 5), (5, 6), (6, 7), (7, 4), (0, 4), (1, 5), (2, 6), (3, 7)]
        let edges = pairs.map { [px[$0.0] - o, px[$0.1] - o] }
        return Cut(x: x, y: y, width: w, height: h, edges: edges)
    }
}
