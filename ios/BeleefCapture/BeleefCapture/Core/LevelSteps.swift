import Foundation

/// Steps inside one level: a sunken lounge, a raised platform, a step down to a sun room.
/// Floors within about a metre of each other are one level; where the floor height changes
/// inside it, the plan shows the steps.
public enum LevelSteps {
    /// The plan symbol for a short run of steps inside a level.
    public static let symbol = "steps.level"
    /// A comfortable riser, and how deep one tread is drawn.
    public static let riser = 0.17
    public static let treadDepth = 0.28

    /// How many steps a change in floor height takes: one to six.
    public static func treads(forDrop drop: Double) -> Int {
        max(1, min(6, Int((abs(drop) / riser).rounded())))
    }

    /// How many treads a steps symbol of this depth shows.
    public static func treads(forDepth depth: Double) -> Int {
        max(1, min(8, Int((depth / treadDepth).rounded())))
    }

    /// The smallest change in floor height drawn as a step: one real riser. Anything less is the
    /// scanner's noise (a skirting, a mat, a wall bottom read a little low).
    public static let smallestStep = 0.12

    /// A room's floor against the level's main floor, to the centimetre. Nil when it is level
    /// (within `smallestStep`), when only one wall says so, or when the room's own walls disagree
    /// (most of them must stand within 5 cm of each other), so scan noise never reads as a step.
    public static func offset(bases: [Double], main: Double) -> Double? {
        guard bases.count >= 2 else { return nil }
        let sorted = bases.sorted()
        let median = sorted[sorted.count / 2]
        let agree = sorted.filter { abs($0 - median) <= 0.05 }.count
        guard agree >= 2, Double(agree) >= Double(sorted.count) * 0.6 else { return nil }
        let off = ((median - main) * 100).rounded() / 100
        return abs(off) < smallestStep ? nil : off
    }

    /// The two floor heights a set of wall bases shows, when it clearly shows two (a sunken part
    /// inside one open room): at least 25 cm apart, each with a fair share of the walls.
    public static func twoHeights(_ bases: [Double]) -> (low: Double, high: Double)? {
        guard bases.count >= 4 else { return nil }
        let s = bases.sorted()
        var cut = 0
        var gap = 0.0
        for i in 1..<s.count where s[i] - s[i - 1] > gap {
            gap = s[i] - s[i - 1]
            cut = i
        }
        guard gap >= 0.25, cut >= 2, s.count - cut >= 2 else { return nil }
        let lowPart = Array(s[0..<cut]), highPart = Array(s[cut...])
        return (lowPart[lowPart.count / 2], highPart[highPart.count / 2])
    }

    /// What the editor says under a room's name: "Floor 0.5 m lower".
    public static func note(forOffset offset: Double) -> String {
        let amount = String(format: "%.1f", abs(offset))
        return "Floor \(amount) m \(offset < 0 ? "lower" : "higher")"
    }
}

extension Floor {
    /// The wall on each edge of a room's outline.
    func ringWalls(of room: Room) -> [Wall] {
        let ids = room.vertexIDs
        var out: [Wall] = []
        for i in ids.indices {
            let a = ids[i], b = ids[(i + 1) % ids.count]
            if let w = walls.first(where: { ($0.start == a && $0.end == b) || ($0.start == b && $0.end == a) }) {
                out.append(w)
            }
        }
        return out
    }

    /// The level's main floor height in the scan: the median of where its walls stand.
    func mainFloorBase() -> Double? {
        let bases = walls.filter { !$0.isDivider }.compactMap(\.baseHeight).sorted()
        return bases.isEmpty ? nil : bases[bases.count / 2]
    }

    /// Works out which rooms sit lower or higher than the rest of the level, from where their
    /// walls stand. Returns how many rooms have an offset.
    @discardableResult
    public mutating func applyFloorOffsets() -> Int {
        guard let main = mainFloorBase() else { return 0 }
        var count = 0
        for i in rooms.indices where !rooms[i].isSection {
            let bases = ringWalls(of: rooms[i]).filter { !$0.isDivider && !$0.isAssumed }.compactMap(\.baseHeight)
            // A room whose own walls show two heights is partly sunken: it keeps the main height.
            if LevelSteps.twoHeights(bases) != nil {
                rooms[i].floorOffset = nil
                continue
            }
            rooms[i].floorOffset = LevelSteps.offset(bases: bases, main: main)
            if rooms[i].floorOffset != nil { count += 1 }
        }
        return count
    }

    /// Draws steps where the floor height changes inside the level: at a doorway or opening between
    /// two rooms at different heights, and in a room whose own walls show two heights. Returns how
    /// many were added. Steps already on the plan nearby are left alone.
    @discardableResult
    public mutating func addLevelSteps() -> Int {
        var added = 0
        func alreadyThere(_ p: Point2) -> Bool {
            icons.contains { ($0.symbol == LevelSteps.symbol || $0.symbol == "stairs" || $0.symbol == "stairs.down") && $0.position.distance(to: p) < 1.0 }
        }
        // 1. Between two rooms, at the door or opening that joins them.
        for o in openings where o.kind != .window {
            guard let wall = wall(o.wallID), case let (a, b)? = ends(of: wall), let c = center(of: o) else { continue }
            let beside = rooms(besideWall: wall.id).filter { !$0.isSection }
            guard beside.count == 2 else { continue }
            let h0 = beside[0].floorOffset ?? 0, h1 = beside[1].floorOffset ?? 0
            let drop = abs(h0 - h1)
            guard drop >= LevelSteps.smallestStep - 1e-9 else { continue }
            let lower = h0 < h1 ? beside[0] : beside[1]
            let along = (b - a).normalized
            var normal = Point2(-along.y, along.x)
            // Point the steps into the lower room.
            let poly = polygon(of: lower)
            if !Geometry.contains(poly, c + normal * 0.3) { normal = normal * -1 }
            let n = LevelSteps.treads(forDrop: drop)
            let depth = Double(n) * LevelSteps.treadDepth
            let position = c + normal * (depth / 2 + wall.thickness / 2)
            if alreadyThere(position) { continue }
            icons.append(PlacedIcon(symbol: LevelSteps.symbol, position: position, rotation: atan2(normal.x, -normal.y),
                                    width: max(0.6, min(o.width, 3.0)), depth: depth))
            added += 1
        }
        // 2. Inside one open room: where a wall standing on the lower floor meets one on the higher floor.
        for room in rooms where !room.isSection {
            let ring = ringWalls(of: room).filter { !$0.isDivider && !$0.isAssumed && $0.baseHeight != nil }
            guard let two = LevelSteps.twoHeights(ring.compactMap(\.baseHeight)) else { continue }
            let split = (two.low + two.high) / 2
            let poly = polygon(of: room)
            guard poly.count >= 3 else { continue }
            let centre = Geometry.centroid(poly)
            var placed = false
            for w in ring where !placed {
                guard let base = w.baseHeight, base < split, case let (a, b)? = ends(of: w) else { continue }
                // An end of this lower wall that is shared with a higher wall is where the floor steps.
                for (corner, other) in [(a, b), (b, a)] {
                    let cornerID = corner == a ? w.start : w.end
                    let meetsHigher = ring.contains { h in
                        h.id != w.id && (h.start == cornerID || h.end == cornerID) && (h.baseHeight ?? split) >= split
                    }
                    guard meetsHigher else { continue }
                    let along = (other - corner).normalized          // into the lower part, along its wall
                    var inward = Point2(-along.y, along.x)
                    if (centre - corner).dot(inward) < 0 { inward = inward * -1 }
                    let n = LevelSteps.treads(forDrop: two.high - two.low)
                    let depth = Double(n) * LevelSteps.treadDepth
                    let width = 1.2
                    let position = corner + along * (depth / 2) + inward * (width / 2 + w.thickness / 2)
                    guard Geometry.contains(poly, position), !alreadyThere(position) else { continue }
                    icons.append(PlacedIcon(symbol: LevelSteps.symbol, position: position, rotation: atan2(along.x, -along.y),
                                            width: width, depth: depth))
                    added += 1
                    placed = true
                    break
                }
            }
        }
        return added
    }
}
