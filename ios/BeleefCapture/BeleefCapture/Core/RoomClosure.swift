import Foundation

// "Is this room done?" while scanning. Dylan: "With Roomio the wall would go purple. It felt like I knew the
// room was completed." RoomPlan's walls of the room being scanned are drawn as a thin outline over the camera
// until they close round the user; then they turn solid with the floor filled, and "Room done" shows once.
// Pure, so it is tested without a phone. The drawing is in the scan engine.

public enum RoomClosure {
    /// Two wall ends this close (m) meet; an end this close to another wall's side meets it there.
    public static let joinReach = 0.4
    /// Walls shorter than this are scraps, not sides of the room.
    public static let shortestWall = 0.3
    /// A closed loop smaller than this (m²) is a cupboard or a column, not the room.
    public static let smallestRoom = 1.5

    public struct Segment: Equatable, Sendable {
        public var a: Point2
        public var b: Point2
        public init(_ a: Point2, _ b: Point2) {
            self.a = a
            self.b = b
        }
        public var length: Double { a.distance(to: b) }
    }

    /// Wall ends that meet nothing: gaps the scan has not closed yet.
    public static func looseEnds(_ walls: [Segment], reach: Double = joinReach) -> [Point2] {
        var out: [Point2] = []
        for i in walls.indices {
            for p in [walls[i].a, walls[i].b] {
                let joined = walls.indices.contains { j in j != i && Geometry.distance(from: p, toSegment: walls[j].a, walls[j].b) < reach }
                if !joined { out.append(p) }
            }
        }
        return out
    }

    /// The room's corners in order, when its walls chain end to end into one loop round `eye` (any loop when
    /// `eye` is nil). Nil when they don't.
    public static func outline(_ walls: [Segment], around eye: Point2? = nil, reach: Double = joinReach) -> [Point2]? {
        let ws = walls.filter { $0.length >= shortestWall }
        guard ws.count >= 3 else { return nil }
        for start in ws.indices {
            var used: Set<Int> = [start]
            var poly = [ws[start].a]
            var here = ws[start].b
            var closed = false
            while used.count <= ws.count {
                if used.count >= 3, here.distance(to: poly[0]) < reach {
                    closed = true
                    break
                }
                var best: (index: Int, far: Point2, near: Point2, gap: Double)?
                for j in ws.indices where !used.contains(j) {
                    let da = here.distance(to: ws[j].a), db = here.distance(to: ws[j].b)
                    let gap = min(da, db)
                    guard gap < reach else { continue }
                    if best == nil || gap < best!.gap {
                        best = da <= db ? (j, ws[j].b, ws[j].a, gap) : (j, ws[j].a, ws[j].b, gap)
                    }
                }
                guard let step = best else { break }
                used.insert(step.index)
                poly.append((here + step.near) / 2)
                here = step.far
            }
            guard closed, Geometry.area(poly) >= smallestRoom else { continue }
            if let eye, !Geometry.contains(poly, eye), Geometry.distance(from: eye, toPolygon: poly) > 0.5 { continue }
            return poly
        }
        return nil
    }

    /// True when the walls close round the user: no gaps, at least three real walls, a room-sized space,
    /// and the user inside it (or within half a metre of it, standing in its doorway).
    public static func isClosed(_ walls: [Segment], around eye: Point2?) -> Bool {
        let ws = walls.filter { $0.length >= shortestWall }
        guard ws.count >= 3, looseEnds(ws).isEmpty else { return false }
        if outline(ws, around: eye) != nil { return true }
        // A loop that doesn't hold the user is another space (a cupboard seen through its door).
        if eye != nil, outline(ws) != nil { return false }
        // Walls that meet at T-junctions don't chain end to end: the box round them stands in.
        let xs = ws.flatMap { [$0.a.x, $0.b.x] }, ys = ws.flatMap { [$0.a.y, $0.b.y] }
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max(),
              (x1 - x0) * (y1 - y0) >= smallestRoom else { return false }
        guard let eye else { return true }
        return eye.x >= x0 - 0.5 && eye.x <= x1 + 0.5 && eye.y >= y0 - 0.5 && eye.y <= y1 + 0.5
    }

    /// Triangles filling a simple polygon (ear clipping), as index triples into it. Empty when it can't.
    public static func triangles(_ poly: [Point2]) -> [(Int, Int, Int)] {
        guard poly.count >= 3 else { return [] }
        var idx = Array(poly.indices)
        if Geometry.signedArea(poly) < 0 { idx.reverse() }
        var out: [(Int, Int, Int)] = []
        var guardCount = 0
        while idx.count > 3, guardCount < poly.count * poly.count {
            guardCount += 1
            var clipped = false
            for k in idx.indices {
                let i0 = idx[(k + idx.count - 1) % idx.count], i1 = idx[k], i2 = idx[(k + 1) % idx.count]
                let a = poly[i0], b = poly[i1], c = poly[i2]
                guard (b - a).cross(c - b) > 1e-9 else { continue }
                let blocked = idx.contains { j in
                    j != i0 && j != i1 && j != i2 && inside(poly[j], a, b, c)
                }
                if blocked { continue }
                out.append((i0, i1, i2))
                idx.remove(at: k)
                clipped = true
                break
            }
            if !clipped { return [] }
        }
        if idx.count == 3 { out.append((idx[0], idx[1], idx[2])) }
        return out
    }

    static func inside(_ p: Point2, _ a: Point2, _ b: Point2, _ c: Point2) -> Bool {
        let d1 = (b - a).cross(p - a), d2 = (c - b).cross(p - b), d3 = (a - c).cross(p - c)
        return d1 >= 0 && d2 >= 0 && d3 >= 0
    }
}

/// Says "Room done" once per room: when its walls have stayed closed for a moment (a closing that flickers
/// back open as the scanner settles is not announced), and never twice for the same room.
public struct RoomDoneWatch: Equatable, Sendable {
    /// Seconds the walls must stay closed before it is said.
    public static let settle = 1.0
    public private(set) var announced: Set<Int> = []
    private var closedSince: Double?
    private var room = -1

    public init() {}

    /// Feeds whether the room `room` (the capture's number) is closed at `now`. True once, when "Room done" is due.
    public mutating func feed(closed: Bool, room: Int, now: Double) -> Bool {
        if room != self.room {
            self.room = room
            closedSince = nil
        }
        guard closed else {
            closedSince = nil
            return false
        }
        if closedSince == nil { closedSince = now }
        guard let since = closedSince, now - since >= Self.settle, !announced.contains(room) else { return false }
        announced.insert(room)
        return true
    }
}

public extension RoomClosure {
    // MARK: Rooms already done stay done

    /// The middle of an outline (average of its corners).
    static func centre(_ poly: [Point2]) -> Point2 {
        guard !poly.isEmpty else { return Point2(0, 0) }
        let n = Double(poly.count)
        return Point2(poly.reduce(0) { $0 + $1.x } / n, poly.reduce(0) { $0 + $1.y } / n)
    }

    /// Whether a point is inside an outline.
    static func contains(_ poly: [Point2], _ p: Point2) -> Bool {
        poly.count >= 3 && Geometry.contains(poly, p)
    }

    /// Whether a wall lies along one of the outline's sides: both its ends within `within` metres of the
    /// outline's edges. Used to keep a wall green once its room has closed, after the user walks on.
    static func lies(_ wall: Segment, on poly: [Point2], within: Double) -> Bool {
        guard poly.count >= 3 else { return false }
        func near(_ p: Point2) -> Bool {
            for k in poly.indices {
                let a = poly[k], b = poly[(k + 1) % poly.count]
                if Geometry.distance(from: p, toSegment: a, b) <= within { return true }
            }
            return false
        }
        return near(wall.a) && near(wall.b)
    }
}
