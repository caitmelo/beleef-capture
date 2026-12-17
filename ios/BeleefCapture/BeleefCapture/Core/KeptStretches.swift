import Foundation

// 93 Clarke St (14 Dec): an office with matte black walls and a black ceiling, and floor-to-ceiling windows in
// strong sun. Halfway through the walk the phone took the bright, ceiling-less view (the laser reads nothing off a
// black ceiling) for open sky and kept the next stretch "outside", apart from the house: five walls, the far end
// of the office with its big window, never reached the plan. Two small stretches (one ended when the scanner lost
// its place) were left out as scraps. Walls the scanner saw are not thrown away like that any more: a stretch
// kept "outside" that carries on the house's own walls is part of the house, and a scrap's walls that no kept wall
// already covers stay where they were scanned, flagged for the user to check.

/// A wall kept from a small stretch of its own, on the plan, for the user to check.
public struct UnsureWall: Sendable, Equatable {
    public var level: Int
    public var a: Point2
    public var b: Point2
    public var height: Double

    public init(level: Int, a: Point2, b: Point2, height: Double = 2.4) {
        self.level = level
        self.a = a
        self.b = b
        self.height = height
    }
}

extension PlanCheck {
    /// A wall from a small stretch scanned on its own: kept as scanned, "Remove" takes it away.
    public static let unsureWall = "unsureWall"
}

extension RawStretches {
    /// The turn between two lines, in degrees (0–90).
    static func lineTurn(_ u: Point2, _ v: Point2) -> Double {
        var d = abs(atan2(u.cross(v), u.dot(v))) * 180 / Double.pi
        if d > 90 { d = 180 - d }
        return d
    }

    /// `w` carries on `house` along the same face: within 10°, its middle within 20 cm of the house wall's line,
    /// and overlapping it or under 50 cm short of its end.
    static func continues(_ w: ScanSurface, _ house: ScanSurface) -> Bool {
        guard lineTurn(w.axis, house.axis) <= 10 else { return false }
        let n = house.axis.perpendicular
        guard abs((w.center - house.center).dot(n)) <= 0.2 else { return false }
        let ta = (w.a - house.center).dot(house.axis), tb = (w.b - house.center).dot(house.axis)
        let gap = max(min(ta, tb) - house.width / 2, -house.width / 2 - max(ta, tb))
        return gap <= 0.5
    }

    /// The stretches the phone kept "outside" that are part of the house after all: two or more of their walls
    /// (1 m or longer) carry on walls of the house along two parallel lines more than 1.5 m apart. A yard,
    /// a balcony or a courtyard meets the house along one wall, and outside its face, never across the room.
    public static func insideAfterAll(_ yard: [[String: Any]], house: [ScanSurface]) -> [Int] {
        let homeWalls = house.filter { $0.kind == .wall && $0.width >= 0.5 }
        guard !homeWalls.isEmpty else { return [] }
        var out: [Int] = []
        for (k, item) in yard.enumerated() {
            guard let room = item["room"] as? [String: Any] else { continue }
            var data = ScanData()
            ScanParser.read(room, into: &data)
            var lines: [ScanSurface] = []
            for w in data.surfaces where w.kind == .wall && w.width >= 1 {
                guard let h = homeWalls.first(where: { continues(w, $0) }) else { continue }
                lines.append(h)
            }
            let across = lines.contains { p in
                lines.contains { q in lineTurn(p.axis, q.axis) <= 10 && abs((q.center - p.center).dot(p.axis.perpendicular)) > 1.5 }
            }
            if across { out.append(k) }
        }
        return out
    }

    /// The walls of a scrap stretch (50 cm or longer) that no kept wall already covers: none within 10°, 35 cm
    /// of its line and alongside half or more of it.
    public static func uncovered(_ scrap: ScanData, kept: [ScanSurface]) -> [ScanSurface] {
        let others = kept.filter { $0.kind == .wall }
        return scrap.surfaces.filter { w in
            guard w.kind == .wall, w.width >= 0.5 else { return false }
            return !others.contains { o in
                guard lineTurn(w.axis, o.axis) <= 10, abs((w.center - o.center).dot(o.axis.perpendicular)) <= 0.35 else { return false }
                let ta = (w.a - o.center).dot(o.axis), tb = (w.b - o.center).dot(o.axis)
                let overlap = min(max(ta, tb), o.width / 2) - max(min(ta, tb), -o.width / 2)
                return overlap >= w.width / 2
            }
        }
    }
}

extension Floor {
    /// Draws each wall kept from a small stretch scanned on its own where it was scanned, on its own (never
    /// joined into a room), and asks about it: "Remove" takes it away. Returns how many were drawn.
    @discardableResult
    public mutating func addUnsureWalls(_ unsure: [UnsureWall]) -> Int {
        var added = 0
        var list = checks ?? []
        for u in unsure where u.level == level && u.a.distance(to: u.b) >= 0.3 {
            // The same wall seen twice, or noise inside a room, is never drawn (164A Belmore Rd, 15 Dec).
            guard !unsureWallAddsNothing(u.a, u.b) else { continue }
            let a = Vertex(position: u.a), b = Vertex(position: u.b)
            var w = Wall(start: a.id, end: b.id, height: u.height)
            w.scanConfidence = 2
            vertices += [a, b]
            walls.append(w)
            list.append(PlanCheck(kind: PlanCheck.unsureWall,
                                  text: "Wall from a short stretch scanned on its own: check it's really there", wallID: w.id))
            added += 1
        }
        if added > 0 { checks = list }
        return added
    }

    /// How close (metres) a scrap wall may run beside a wall the plan already has and still be that same wall.
    public static let unsureSameWall = 0.8
    /// How far (metres) inside a room's outline a scrap wall must reach to be inside the room.
    public static let unsureInsideRoom = 0.3

    /// 164A Belmore Rd (15 Dec): the kitchen's top wall was drawn twice, a solid wall and a second one 0.4 m inside
    /// it, from a short stretch scanned on its own. A scrap's wall adds nothing, and is not drawn, when it
    /// - runs beside a wall the plan already has (within 10°, its middle under 0.8 m from that wall's line, and
    ///   alongside it for half or more of the shorter of the two): the same wall seen twice; or
    /// - reaches inside a room (a point a quarter, half or three quarters along it is inside a room's outline and more
    ///   than 30 cm from it): rooms are closed already, so a wall across one is noise.
    /// Only a wall no kept wall covers, outside the rooms, is drawn for checking (93 Clarke St's office end).
    public func unsureWallAddsNothing(_ a: Point2, _ b: Point2) -> Bool {
        let len = a.distance(to: b)
        guard len > 1e-6 else { return true }
        let axis = (b - a) / len
        let mid = (a + b) / 2
        for w in walls where !w.isDivider {
            guard case let (p, q)? = ends(of: w) else { continue }
            let wl = p.distance(to: q)
            guard wl > 1e-6 else { continue }
            let wAxis = (q - p) / wl
            guard RawStretches.lineTurn(axis, wAxis) <= 10 else { continue }
            guard abs((mid - p).dot(wAxis.perpendicular)) < Self.unsureSameWall else { continue }
            let ta = (a - p).dot(wAxis), tb = (b - p).dot(wAxis)
            let overlap = min(max(ta, tb), wl) - max(min(ta, tb), 0)
            if overlap >= 0.5 * min(len, wl) { return true }
        }
        for r in rooms where !r.isSection && !r.isVoid {
            let poly = polygon(of: r)
            guard poly.count >= 3 else { continue }
            for f in [0.25, 0.5, 0.75] {
                let pt = a + (b - a) * f
                if Geometry.contains(poly, pt), Geometry.distance(from: pt, toPolygon: poly) > Self.unsureInsideRoom { return true }
            }
        }
        return false
    }

    /// Walls drawn from a small stretch scanned on its own and not yet checked: no tidy step joins or clears them.
    public var unsureWallIDs: Set<UUID> {
        Set((checks ?? []).filter { $0.kind == PlanCheck.unsureWall }.compactMap(\.wallID))
    }
}
