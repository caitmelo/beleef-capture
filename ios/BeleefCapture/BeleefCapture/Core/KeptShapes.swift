import Foundation

// Shapes the house really has, kept as they are rather than squared off: curved walls (RoomPlan reports
// them on iOS 17 and they are drawn as an arc of short walls), bay windows (two or three short walls at
// 30–60° standing out of a straight wall) and angled walls with a window in them. Every automatic
// squaring step leaves these walls alone. A room whose walls stand at clearly different heights has a
// raked (sloped) ceiling: it is labelled with the lowest and highest height rather than one.

public enum KeptShapes {
    /// The angle a bay's side walls make with the wall the bay stands out of (30–60°, a little slack).
    public static let bayAngles = 25.0...65.0
    /// How far a bay stands out of its wall, metres.
    public static let bayDepth = 0.3...1.5
    /// The two sides of a bay mirror each other within this many degrees.
    public static let bayMirror = 10.0
    /// A side wall of a bay is short: no longer than this.
    public static let bayWallLength = 3.0
    /// A wall with a window in it, turned at least this far off the level, is angled on purpose.
    public static let windowWallDegrees = 20.0
    /// Walls of one room differing in height by more than this: a raked ceiling.
    public static let rakedSpread = 0.4

    /// "Raked ceiling 2.4–3.6 m" (or in feet and inches).
    public static func rakedText(_ range: ClosedRange<Double>, units: PlanNumbers.Units = PlanNumbers.units) -> String {
        switch units {
        case .metric: return "Raked ceiling \(PlanNumbers.metres(range.lowerBound))–\(PlanNumbers.metres(range.upperBound)) m"
        case .imperial: return "Raked ceiling \(PlanNumbers.feetInches(range.lowerBound))–\(PlanNumbers.feetInches(range.upperBound))"
        }
    }
}

extension Wall {
    /// One of the short walls a curved wall is drawn with. Never squared; drawn as a smooth arc.
    public var isCurved: Bool {
        get { curved ?? false }
        set { curved = newValue ? true : nil }
    }
}

extension Room {
    /// The lowest and highest ceiling of a room with a raked (sloped) ceiling. Nil for a flat ceiling.
    public var rakedRange: ClosedRange<Double>? {
        guard let r = rakedCeiling, r.count == 2, r[0].isFinite, r[1].isFinite, r[1] > r[0] else { return nil }
        return r[0]...r[1]
    }
}

extension Floor {
    // MARK: Walls the squaring leaves alone

    /// Walls no automatic squaring step turns, moves or takes away: curved walls, the angled sides of a
    /// bay, and angled walls with a window in them.
    public func keptShapeWalls() -> Set<UUID> {
        var out = Set(walls.filter { $0.isCurved }.map(\.id))
        guard walls.count >= 3 else { return out }
        out.formUnion(bayWalls())
        out.formUnion(angledWindowWalls())
        return out
    }

    /// The angled side walls of bays: a chain of two or three walls leaving a straight wall and coming back
    /// to its line, the sides at 30–60° to it mirroring each other, standing 0.3–1.5 m out of it.
    public func bayWalls() -> Set<UUID> {
        var byVertex: [UUID: [Wall]] = [:]
        let real = walls.filter { !$0.isDivider && !$0.isAssumed && !$0.isCurved }
        for w in real {
            byVertex[w.start, default: []].append(w)
            byVertex[w.end, default: []].append(w)
        }
        func far(_ w: Wall, _ v: UUID) -> UUID { w.start == v ? w.end : w.start }
        var out = Set<UUID>()
        for first in real {
            for from in [first.start, first.end] {
                let p1 = far(first, from)
                for second in byVertex[p1] ?? [] where second.id != first.id {
                    if let sides = baySides([first, second], from: from) { out.formUnion(sides) }
                    let p2 = far(second, p1)
                    for third in byVertex[p2] ?? [] where third.id != second.id && third.id != first.id {
                        if let sides = baySides([first, second, third], from: from) { out.formUnion(sides) }
                    }
                }
            }
        }
        return out
    }

    /// The angle in degrees (0–180) between two directions.
    static func degreesBetween(_ u: Point2, _ v: Point2) -> Double {
        guard u.length > 1e-9, v.length > 1e-9 else { return 0 }
        let c = max(-1, min(1, u.normalized.dot(v.normalized)))
        return acos(c) * 180 / .pi
    }

    /// The side walls of a bay when `chain` (walls joined end to end, starting at corner `from`) is one.
    func baySides(_ chain: [Wall], from: UUID) -> [UUID]? {
        var ids = [from]
        for w in chain {
            guard let last = ids.last, w.start == last || w.end == last else { return nil }
            ids.append(w.start == last ? w.end : w.start)
        }
        guard Set(ids).count == ids.count else { return nil }
        let pts = ids.compactMap { point($0) }
        guard pts.count == ids.count, let a = pts.first, let b = pts.last else { return nil }
        let ab = b - a
        let span = ab.length
        guard span >= 0.6, span <= 6 else { return nil }
        let along = ab / span
        let side = along.perpendicular
        // Every side wall short.
        for k in 0..<(pts.count - 1) where pts[k].distance(to: pts[k + 1]) > KeptShapes.bayWallLength { return nil }
        // The corners in between all stand out on one side of the line, as deep as a bay.
        let depths = pts.dropFirst().dropLast().map { ($0 - a).dot(side) }
        guard let deepest = depths.map({ abs($0) }).max(), KeptShapes.bayDepth.contains(deepest) else { return nil }
        guard depths.allSatisfy({ abs($0) > 0.05 }), depths.allSatisfy({ ($0 > 0) == (depths[0] > 0) }) else { return nil }
        // The two sides at 30–60° to the line, mirroring each other.
        let firstAngle = Floor.degreesBetween(pts[1] - a, ab)
        let lastAngle = Floor.degreesBetween(pts[pts.count - 2] - b, a - b)
        guard KeptShapes.bayAngles.contains(firstAngle), KeptShapes.bayAngles.contains(lastAngle),
              abs(firstAngle - lastAngle) <= KeptShapes.bayMirror else { return nil }
        // A three-wall bay's front runs along the wall it stands out of.
        if chain.count == 3 {
            let front = Floor.degreesBetween(pts[2] - pts[1], ab)
            guard front <= 10 else { return nil }
        }
        // It stands out of a straight wall: a wall carries on along the line at each end.
        let inChain = Set(chain.map(\.id))
        func carriesOn(_ corner: UUID, _ at: Point2) -> Bool {
            walls.contains { w in
                guard !inChain.contains(w.id), !w.isDivider, w.start == corner || w.end == corner,
                      let q = point(w.start == corner ? w.end : w.start) else { return false }
                let t = Floor.degreesBetween(q - at, ab)
                return t <= 10 || t >= 170
            }
        }
        guard carriesOn(ids[0], a), carriesOn(ids[ids.count - 1], b) else { return nil }
        return [chain[0].id, chain[chain.count - 1].id]
    }

    /// Walls turned well off the level (20°+) with a window in them, standing on their own at that angle
    /// (no wall joined to them shares it, so they are not part of a piece that drifted): a deliberate
    /// angled wall, such as a corner window.
    public func angledWindowWalls() -> Set<UUID> {
        guard let main = PlanQuality.mainDirection(self) else { return [] }
        let windowed = Set(openings.filter { $0.kind == .window }.map(\.wallID))
        guard !windowed.isEmpty else { return [] }
        var out = Set<UUID>()
        for w in walls where windowed.contains(w.id) && !w.isDivider {
            guard let t = repairTurn(w, main: main), abs(t) >= KeptShapes.windowWallDegrees, case let (a, b)? = ends(of: w) else { continue }
            let folded = PlanQuality.folded(b - a)
            let shared = walls.contains { o in
                guard o.id != w.id, !o.isDivider, o.start == w.start || o.start == w.end || o.end == w.start || o.end == w.end,
                      case let (p, q)? = ends(of: o), p.distance(to: q) >= 0.3 else { return false }
                return abs(PlanQuality.turn(PlanQuality.folded(q - p), from: folded)) <= 3
            }
            if !shared { out.insert(w.id) }
        }
        return out
    }

    // MARK: Raked ceilings

    /// The lowest and highest ceiling over a room whose full-height walls differ by more than 0.4 m: a
    /// raked ceiling. Nil for a flat ceiling, a stairwell (tall walls there run up to the level above),
    /// a void or a section. `covered` says the level above has a floor over the room: its ceiling is flat.
    public func rakedCeiling(of room: Room, covered: Bool = false) -> ClosedRange<Double>? {
        guard !covered, !room.isSection, !room.isVoid, room.kind != .stairs else { return nil }
        let poly = polygon(of: room)
        guard poly.count >= 3 else { return nil }
        if icons.contains(where: { $0.symbol.hasPrefix("stairs") && Geometry.contains(poly, $0.position) }) { return nil }
        let heights = walls(of: room).filter { w in
            !w.isDivider && !w.isAssumed && !w.isLow && !w.isGlass && (w.scanConfidence ?? 1) >= 1 && length(of: w) >= 0.8
        }.map(\.height)
        guard heights.count >= 3, let lo = heights.min(), let hi = heights.max(), hi - lo > KeptShapes.rakedSpread else { return nil }
        return lo...hi
    }
}

extension Project {
    /// Marks every room with a raked ceiling with its lowest and highest height (and clears the mark from a
    /// room whose ceiling is flat). A room under a floor of the level above is never raked. Returns notes.
    @discardableResult
    public mutating func markRakedCeilings() -> [String] {
        var notes: [String] = []
        for i in floors.indices {
            let floor = floors[i]
            let above = floors.filter { $0.building == floor.building && $0.level == floor.level + 1 }
            for r in floor.rooms.indices {
                let room = floor.rooms[r]
                var covered = false
                if let inside = Floor.insidePoint(floor.polygon(of: room)) {
                    covered = above.contains { up in
                        up.rooms.contains { !$0.isVoid && !$0.isSection && Geometry.contains(up.polygon(of: $0), inside) }
                    }
                }
                let range = floor.rakedCeiling(of: room, covered: covered)
                floors[i].rooms[r].rakedCeiling = range.map { [$0.lowerBound, $0.upperBound] }
                if let range = range {
                    let name = room.name.isEmpty ? room.kind.title : room.name
                    notes.append("\(KeptShapes.rakedText(range, units: .metric)) (\(floor.name), \(name))")
                }
            }
        }
        return notes
    }
}
