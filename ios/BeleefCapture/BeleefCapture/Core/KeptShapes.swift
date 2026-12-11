import Foundation

// Shapes the house really has, kept as they are rather than squared off: curved walls (RoomPlan reports
// them on iOS 17 and they are drawn as an arc of short walls), bay windows (two or three short walls at
// 30–60° standing out of a straight wall) and angled walls with a window in them. Every automatic
// squaring step leaves these walls alone. A room whose walls stand at clearly different heights has a
// raked (sloped) ceiling: it is labelled with the lowest and highest height rather than one.

public enum KeptShapes {
    /// Off only in tests, to show what keeping these shapes changes on a real scan.
    static var enabled = true
    static var bays = true
    static var windows = true
    /// The angle a bay's side walls make with the wall the bay stands out of (30–60°, a little slack).
    public static let bayAngles = 25.0...65.0
    /// How far a bay stands out of its wall, metres.
    public static let bayDepth = 0.3...1.5
    /// The two sides of a bay mirror each other within this many degrees.
    public static let bayMirror = 10.0
    /// A side wall of a bay is short: no longer than this.
    public static let bayWallLength = 3.0
    /// A wall with a window in it, turned this far off the level, is angled on purpose.
    public static let windowWallDegrees = 30.0...60.0
    /// Walls of one room differing in height by more than this: a raked ceiling.
    public static let rakedSpread = 0.4
    /// The low side of a raked ceiling stands at an ordinary wall height.
    public static let rakedLowSide = 2.1...2.8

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
        guard KeptShapes.enabled else { return [] }
        var out = Set(walls.filter { $0.isCurved }.map(\.id))
        guard walls.count >= 3 else { return out }
        if KeptShapes.bays { out.formUnion(bayWalls()) }
        if KeptShapes.windows { out.formUnion(angledWindowWalls()) }
        return out
    }

    /// The angled side walls of bays: a chain of two or three walls leaving a straight wall and coming back
    /// to its line, the sides at 30–60° to it mirroring each other, standing 0.3–1.5 m out of it.
    public func bayWalls() -> Set<UUID> {
        guard let main = PlanQuality.mainDirection(self) else { return [] }
        var byVertex: [UUID: [Wall]] = [:]
        // Only walls the scanner was sure of (or drawn by hand): a bay is never made of scanning noise.
        let real = walls.filter { !$0.isDivider && !$0.isAssumed && !$0.isCurved && $0.scanConfidence != 0 }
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
                    if let sides = baySides([first, second], from: from, main: main) { out.formUnion(sides) }
                    let p2 = far(second, p1)
                    for third in byVertex[p2] ?? [] where third.id != second.id && third.id != first.id {
                        if let sides = baySides([first, second, third], from: from, main: main) { out.formUnion(sides) }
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
    func baySides(_ chain: [Wall], from: UUID, main: Double) -> [UUID]? {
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
        // The wall it stands out of runs along the level's directions.
        guard abs(PlanQuality.turn(PlanQuality.folded(ab), from: main)) <= 5 else { return nil }
        // Its walls cross no other wall.
        for k in 0..<(pts.count - 1) where crossesAnother(pts[k], pts[k + 1], except: Set(chain.map(\.id))) { return nil }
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

    /// Walls at 30–60° to the level with a window in them, between square walls at both ends and crossing
    /// nothing (so not part of a piece that drifted): a deliberate angled wall, such as a corner window.
    /// Whether the segment p–q crosses a wall other than `except` (ends touching don't count).
    func crossesAnother(_ p: Point2, _ q: Point2, except: Set<UUID>) -> Bool {
        walls.contains { o in
            guard !except.contains(o.id), !o.isDivider, case let (c, d)? = ends(of: o) else { return false }
            return PlanQuality.crossing(p, q, c, d, endSlack: 0.1) != nil
        }
    }

    public func angledWindowWalls() -> Set<UUID> {
        guard let main = PlanQuality.mainDirection(self) else { return [] }
        let windowed = Set(openings.filter { $0.kind == .window }.map(\.wallID))
        guard !windowed.isEmpty else { return [] }
        var out = Set<UUID>()
        for w in walls where windowed.contains(w.id) && !w.isDivider && w.scanConfidence != 0 {
            guard let t = repairTurn(w, main: main), KeptShapes.windowWallDegrees.contains(abs(t)),
                  case let (a, b)? = ends(of: w), a.distance(to: b) >= 0.6 else { continue }
            // Square walls on either side, and nothing crossing it: an angle between square rooms, not drift.
            var squareAtBothEnds = true
            for corner in [w.start, w.end] {
                let joined = walls.filter { o in
                    guard o.id != w.id, !o.isDivider, o.start == corner || o.end == corner,
                          case let (p, q)? = ends(of: o) else { return false }
                    return p.distance(to: q) >= 0.3
                }
                let square = joined.allSatisfy { o in
                    guard case let (p, q)? = ends(of: o) else { return false }
                    return abs(PlanQuality.turn(PlanQuality.folded(q - p), from: main)) <= 5
                }
                if joined.isEmpty || !square { squareAtBothEnds = false }
            }
            if squareAtBothEnds && !crossesAnother(a, b, except: [w.id]) { out.insert(w.id) }
        }
        return out
    }

    // MARK: Raked ceilings

    /// The lowest and highest ceiling over a room whose full-height walls differ by more than 0.4 m and
    /// slope consistently (low on one side, high on the opposite one, the walls between in step): a
    /// raked ceiling. Walls shared with stairs or a void are left out. Nil for a flat ceiling, a stairwell (tall walls there run up to the level above),
    /// a void or a section. `covered` says there is a level above: under it a ceiling is flat, and a tall
    /// room there is double height (open to that level), not raked.
    public func rakedCeiling(of room: Room, covered: Bool = false) -> ClosedRange<Double>? {
        guard !covered, !room.isSection, !room.isVoid, room.kind != .stairs else { return nil }
        let poly = polygon(of: room)
        guard poly.count >= 3 else { return nil }
        if icons.contains(where: { $0.symbol.hasPrefix("stairs") && Geometry.contains(poly, $0.position) }) { return nil }
        // Walls shared with stairs or a void run up past the ceiling (a stairwell, a double-height space):
        // they say nothing about this room's ceiling.
        var openWalls = Set<UUID>()
        for other in rooms where other.id != room.id {
            let otherPoly = polygon(of: other)
            let open = other.kind == .stairs || other.isVoid
                || icons.contains { $0.symbol.hasPrefix("stairs") && otherPoly.count >= 3 && Geometry.contains(otherPoly, $0.position) }
            if open { for w in walls(of: other) { openWalls.insert(w.id) } }
        }
        var sides: [(a: Point2, b: Point2, h: Double)] = []
        for w in walls(of: room) where !openWalls.contains(w.id) {
            guard !w.isDivider, !w.isAssumed, !w.isLow, !w.isGlass, (w.scanConfidence ?? 1) >= 1,
                  case let (a, b)? = ends(of: w), a.distance(to: b) >= 0.8 else { continue }
            sides.append((a, b, w.height))
        }
        guard sides.count >= 3, let low = sides.min(by: { $0.h < $1.h }), let high = sides.max(by: { $0.h < $1.h }) else { return nil }
        let lo = low.h, hi = high.h, spread = hi - lo
        // A raked ceiling starts at an ordinary wall height on its low side.
        guard spread > KeptShapes.rakedSpread, KeptShapes.rakedLowSide.contains(lo) else { return nil }
        // A slope: the lowest wall and the highest face each other across the room ...
        let along = (low.b - low.a).normalized
        guard abs(along.cross((high.b - high.a).normalized)) < 0.34 else { return nil }
        var n = along.perpendicular
        let lowMid = (low.a + low.b) / 2, highMid = (high.a + high.b) / 2
        var depth = (highMid - lowMid).dot(n)
        if depth < 0 { n = -n; depth = -depth }
        guard depth >= 1.5 else { return nil }
        // ... and every wall in between stands as high as the slope where it is: a wall along the slope
        // rises with it, an end wall (gable) stands at least as high as the slope's middle.
        var endWalls = 0
        for side in sides {
            let dir = (side.b - side.a).normalized
            if abs(dir.cross(along)) < 0.34 {
                let t = min(max(((side.a + side.b) / 2 - lowMid).dot(n) / depth, 0), 1)
                let expected = lo + spread * t
                if abs(side.h - expected) > max(0.25, spread * 0.25) { return nil }
            } else {
                if side.h < lo + spread * 0.5 - 0.25 { return nil }
                endWalls += 1
            }
        }
        guard endWalls >= 1 else { return nil }
        return lo...hi
    }
}

extension Project {
    /// Marks every room with a raked ceiling with its lowest and highest height (and clears the mark from a
    /// room whose ceiling is flat). Only rooms on a building's top level can be raked. Returns what it found.
    @discardableResult
    public mutating func markRakedCeilings() -> [String] {
        var notes: [String] = []
        for i in floors.indices {
            let floor = floors[i]
            // Raked ceilings are under the roof: on the top level of a building only.
            let covered = floors.contains { $0.building == floor.building && $0.level > floor.level }
            for r in floor.rooms.indices {
                let room = floor.rooms[r]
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
