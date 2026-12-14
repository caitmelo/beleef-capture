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

    /// Walls drawn from a small stretch scanned on its own and not yet checked: no tidy step joins or clears them.
    public var unsureWallIDs: Set<UUID> {
        Set((checks ?? []).filter { $0.kind == PlanCheck.unsureWall }.compactMap(\.wallID))
    }
}
