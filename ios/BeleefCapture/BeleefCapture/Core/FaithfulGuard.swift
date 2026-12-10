import Foundation

// The faithful-to-scan guard. What RoomPlan reported is the truth the plan is drawn from: after the plan is
// built (RoomPlan + StructureBuilder, joined and closed into rooms) no later automatic step may
//   - take away or move a wall the scanner was sure of (medium or high confidence),
//   - join two spaces a wall keeps apart,
//   - take away stairs, doors, windows or openings,
//   - change the number of rooms by more than the scan itself implies.
// Steps may square walls a little (the way Polycam does: find the main direction, snap walls that are
// nearly square with the least movement, leave walls that are meant to be angled), set items flush, and
// trim items that overlap. Each step is tried on a copy; if the copy breaks a rule the step did not find
// already broken, the step is put back and a line goes in the scan's notes. See docs/plan-pipeline.md.

/// What the scan said about one level, kept from the plan straight after it was built.
public struct FaithfulAnchor: Hashable, Sendable {
    public struct WallMark: Hashable, Sendable {
        public var a: Point2
        public var b: Point2
    }

    public struct OpeningMark: Hashable, Sendable {
        /// "passage" (door, sliding door, double door, opening) or "window".
        public var group: String
        public var at: Point2
    }

    /// Walls the scanner was sure of, at least `FaithfulGuard.shortestWall` long.
    public var walls: [WallMark] = []
    public var openings: [OpeningMark] = []
    /// Flights of stairs drawn on the level.
    public var stairs = 0
    /// Where each flight stands.
    public var stairSpots: [Point2] = []
    /// A point inside each real room (not a section, void or outdoor area).
    public var rooms: [Point2] = []
    /// Spaces on the level as built (`FaithfulGuard.spaceCount`).
    public var realRooms = 0

    public init(_ floor: Floor) {
        for w in floor.walls where !w.isDivider && !w.isAssumed && (w.scanConfidence ?? 1) >= 1 {
            guard case let (a, b)? = floor.ends(of: w), a.distance(to: b) >= FaithfulGuard.shortestWall else { continue }
            walls.append(WallMark(a: a, b: b))
        }
        for o in floor.openings {
            guard let at = FaithfulGuard.position(of: o, in: floor) else { continue }
            let group = FaithfulGuard.group(o.kind)
            // The same door read twice counts once.
            if openings.contains(where: { $0.group == group && $0.at.distance(to: at) < 0.4 }) { continue }
            openings.append(OpeningMark(group: group, at: at))
        }
        stairs = FaithfulGuard.stairCount(floor)
        stairSpots = floor.icons.filter { FaithfulGuard.isStairs($0.symbol) }.map(\.position)
        rooms = FaithfulGuard.realRooms(floor).compactMap { FaithfulGuard.insidePoint(of: $0, in: floor) }
        realRooms = FaithfulGuard.spaceCount(floor)
    }

    /// Anchors for every level of a build, by level number. Each level is closed into rooms first, as the
    /// plan is before any clean-up runs.
    public static func forLevels(_ floors: [Floor]) -> [Int: FaithfulAnchor] {
        var out: [Int: FaithfulAnchor] = [:]
        for f in floors where out[f.level] == nil { out[f.level] = FaithfulAnchor(f) }
        return out
    }
}

public enum FaithfulGuard {
    /// Walls shorter than this are scan crumbs, not protected.
    public static let shortestWall = 0.5
    /// A scanned wall still stands where a wall runs within this distance of it...
    public static let wallReach = 0.35
    /// ...turned no more than this (degrees): squaring a nearly square wall stays inside it.
    public static let wallTurn = 16.0
    /// ...along at least this share of its length (a short overshoot may be trimmed).
    public static let wallCover = 0.6
    /// A door or window is still there when one of the same sort sits within this distance.
    public static let openingReach = 0.6
    /// Stairs may be set flush or squared, never carried further than this.
    public static let stairReach = 1.0

    /// Rooms on the level counted as spaces: real rooms (no slivers, sections, voids or outdoor areas), with
    /// the parts of an open-plan space split only by dividers counted once. The number the scan's walls give.
    public static func spaceCount(_ floor: Floor) -> Int {
        let rooms = floor.rooms.filter { room in
            guard !room.isSection, !room.isVoid, !room.isOutdoorArea else { return false }
            let poly = floor.polygon(of: room)
            guard poly.count >= 3, let e = Geometry.orientedExtents(poly) else { return false }
            return Geometry.area(poly) >= 1 && e.width >= 0.8
        }
        guard !rooms.isEmpty else { return 0 }
        var parent = Array(rooms.indices)
        func root(_ i: Int) -> Int {
            var r = i
            while parent[r] != r { r = parent[r] }
            return r
        }
        let dividers = rooms.map { r in Set(floor.walls(of: r).filter(\.isDivider).map(\.id)) }
        for i in rooms.indices {
            for j in rooms.indices where j > i && !dividers[i].isDisjoint(with: dividers[j]) {
                let a = root(i), b = root(j)
                if a != b { parent[a] = b }
            }
        }
        return Set(rooms.indices.map(root)).count
    }

    static func group(_ kind: OpeningKind) -> String { kind == .window ? "window" : "passage" }

    static func position(of o: Opening, in floor: Floor) -> Point2? {
        guard let w = floor.wall(o.wallID), case let (a, b)? = floor.ends(of: w), a.distance(to: b) > 1e-6 else { return nil }
        return a + (b - a).normalized * o.offset
    }

    static func isStairs(_ symbol: String) -> Bool { symbol.hasPrefix("stairs") }

    static func stairCount(_ floor: Floor) -> Int { floor.icons.filter { isStairs($0.symbol) }.count }

    static func realRooms(_ floor: Floor) -> [Room] {
        floor.rooms.filter { !$0.isSection && !$0.isVoid && !$0.isOutdoorArea && floor.polygon(of: $0).count >= 3 }
    }

    static func insidePoint(of room: Room, in floor: Floor) -> Point2? {
        let poly = floor.polygon(of: room)
        guard poly.count >= 3, Geometry.area(poly) >= 1 else { return nil }
        return Floor.insidePoint(poly) ?? Geometry.centroid(poly)
    }

    /// The smallest real room holding `p`, as an index into `rooms`.
    static func home(of p: Point2, rooms: [(room: Room, poly: [Point2], area: Double)]) -> Int? {
        var best: Int?
        for (i, r) in rooms.enumerated() where Geometry.contains(r.poly, p) {
            if best == nil || r.area < rooms[best!].area { best = i }
        }
        return best
    }

    /// Share of a scanned wall that still has a wall along it.
    static func cover(_ mark: FaithfulAnchor.WallMark, by segs: [(a: Point2, b: Point2)]) -> Double {
        let len = mark.a.distance(to: mark.b)
        guard len > 1e-6 else { return 1 }
        let dir = (mark.b - mark.a) / len
        let near = segs.filter { s in
            let l = s.a.distance(to: s.b)
            guard l > 1e-6 else { return false }
            let d = (s.b - s.a) / l
            let turn = asin(min(1, abs(d.cross(dir)))) * 180 / Double.pi
            return turn <= wallTurn
        }
        let steps = max(4, Int(len / 0.2))
        var hit = 0
        for k in 0..<steps {
            let p = mark.a + dir * (len * (Double(k) + 0.5) / Double(steps))
            if near.contains(where: { Geometry.distance(from: p, toSegment: $0.a, $0.b) <= wallReach }) { hit += 1 }
        }
        return Double(hit) / Double(steps)
    }

    /// Every rule `floor` breaks against what the scan gave, as keys ("wall 3", "stairs", "merge 0 2", …).
    /// A step is judged by the keys it adds, so a level that was already off (or edited by hand) is never
    /// blamed on the next step.
    public static func breaks(_ floor: Floor, anchor: FaithfulAnchor) -> Set<String> {
        var out = Set<String>()
        var segs: [(a: Point2, b: Point2)] = []
        for w in floor.walls where !w.isDivider {
            if case let (a, b)? = floor.ends(of: w) { segs.append((a, b)) }
        }
        for (i, mark) in anchor.walls.enumerated() where cover(mark, by: segs) < wallCover {
            out.insert("wall \(i)")
        }
        var now: [(group: String, at: Point2)] = []
        for o in floor.openings {
            if let at = position(of: o, in: floor) { now.append((group(o.kind), at)) }
        }
        for (i, mark) in anchor.openings.enumerated() {
            if !now.contains(where: { $0.group == mark.group && $0.at.distance(to: mark.at) <= openingReach }) {
                out.insert("\(mark.group) \(i)")
            }
        }
        if stairCount(floor) < anchor.stairs { out.insert("stairs") }
        let flights = floor.icons.filter { isStairs($0.symbol) }.map(\.position)
        for (i, spot) in anchor.stairSpots.enumerated() where !flights.contains(where: { $0.distance(to: spot) <= stairReach }) {
            out.insert("stairs moved \(i)")
        }
        let rooms = realRooms(floor).map { r -> (room: Room, poly: [Point2], area: Double) in
            let poly = floor.polygon(of: r)
            return (r, poly, Geometry.area(poly))
        }
        var seen: [Int: Int] = [:]
        for (i, p) in anchor.rooms.enumerated() {
            guard let h = home(of: p, rooms: rooms) else { continue }
            if let j = seen[h] { out.insert("merge \(j) \(i)") } else { seen[h] = i }
        }
        let count = spaceCount(floor)
        if count < anchor.realRooms { out.insert("fewer rooms") }
        if count > anchor.realRooms + 1 { out.insert("more rooms") }
        return out
    }

    /// The new breaks in plain words, for the scan's notes.
    public static func describe(_ keys: Set<String>) -> String {
        var parts: [String] = []
        let walls = keys.filter { $0.hasPrefix("wall ") }.count
        if walls > 0 { parts.append(walls == 1 ? "moved or removed a scanned wall" : "moved or removed \(walls) scanned walls") }
        if keys.contains(where: { $0.hasPrefix("merge ") }) { parts.append("joined two spaces a wall keeps apart") }
        if keys.contains("stairs") { parts.append("taken away stairs") }
        if keys.contains(where: { $0.hasPrefix("stairs moved") }) { parts.append("moved stairs away from where they were scanned") }
        let doors = keys.filter { $0.hasPrefix("passage ") }.count
        if doors > 0 { parts.append(doors == 1 ? "taken away a door or opening" : "taken away \(doors) doors or openings") }
        let windows = keys.filter { $0.hasPrefix("window ") }.count
        if windows > 0 { parts.append(windows == 1 ? "taken away a window" : "taken away \(windows) windows") }
        if keys.contains("fewer rooms") { parts.append("left fewer rooms than the scan") }
        if keys.contains("more rooms") { parts.append("made rooms the scan doesn't show") }
        return parts.isEmpty ? "changed what the scan saw" : parts.joined(separator: ", ")
    }
}

extension Floor {
    /// Runs one automatic step on a copy of the level and keeps it only if it breaks no faithful-to-scan rule
    /// that wasn't already broken. A step put back adds a line to `log`. Returns the step's own lines, or
    /// nothing when it was put back.
    @discardableResult
    public mutating func faithfulStep(_ name: String, anchor: FaithfulAnchor?, log: inout [String],
                                      _ body: (inout Floor) -> [String]) -> [String] {
        var trial = self
        let lines = body(&trial)
        guard let anchor else {
            self = trial
            return lines
        }
        let added = FaithfulGuard.breaks(trial, anchor: anchor).subtracting(FaithfulGuard.breaks(self, anchor: anchor))
        if added.isEmpty {
            self = trial
            return lines
        }
        log.append("Kept as scanned (\(self.name)): \(name) would have \(FaithfulGuard.describe(added))")
        return []
    }
}

extension Project {
    /// The same check over a step that works on the whole home: each level is judged against its own
    /// anchor (by level number) and only the levels that broke a rule are put back.
    @discardableResult
    public mutating func faithfulStep<T>(_ name: String, anchors: [Int: FaithfulAnchor], log: inout [String],
                                         _ body: (inout Project) -> T) -> T {
        let before = self
        let result = body(&self)
        // A step that adds or takes away levels (a separate building) is judged by the levels both have.
        for i in floors.indices {
            guard let anchor = anchors[floors[i].level],
                  let was = before.floors.first(where: { $0.id == floors[i].id }) else { continue }
            let added = FaithfulGuard.breaks(floors[i], anchor: anchor).subtracting(FaithfulGuard.breaks(was, anchor: anchor))
            if added.isEmpty { continue }
            log.append("Kept as scanned (\(was.name)): \(name) would have \(FaithfulGuard.describe(added))")
            floors[i] = was
        }
        return result
    }
}

// MARK: - The quality flag

/// Before the plan is shown it is checked, never silently fixed: too many rooms with no name, walls that
/// cross, rooms the app had to guess, or too much wall filled in by the app. The first problem found is
/// shown as one calm line on the plan screen with "Rescan this room".
public enum PlanFlag {
    public struct Issue: Equatable, Sendable {
        /// The plain line, e.g. "3 rooms have no name".
        public var text: String
        /// The level it is on.
        public var floorID: UUID
        /// The room to rescan, when one room stands out.
        public var roomName: String?
    }

    /// The first issue on any level, or nil when the plan is fine.
    public static func issue(_ floors: [Floor]) -> Issue? {
        for f in floors where !f.walls.isEmpty {
            if let text = issue(f) { return Issue(text: text.line, floorID: f.id, roomName: text.room) }
        }
        return nil
    }

    static func issue(_ f: Floor) -> (line: String, room: String?)? {
        let real = f.rooms.filter { !$0.isSection && !$0.isVoid && !$0.isOutdoorArea }
        let unnamed = real.filter { $0.kind == .other && $0.name.trimmingCharacters(in: .whitespaces).isEmpty && $0.commercial == nil }
        if unnamed.count >= 3 { return ("\(unnamed.count) rooms on the \(f.name.lowercased()) have no name", nil) }
        let score = f.scanScore
        if score.crossingWalls > 0 { return ("Walls cross on the \(f.name.lowercased())", nil) }
        if score.approximateRooms.count >= 2 {
            return ("\(score.approximateRooms.count) rooms on the \(f.name.lowercased()) are estimates", score.approximateRooms.first)
        }
        let walls = f.walls.filter { !$0.isDivider }
        let dashed = walls.filter(\.isAssumed).count
        if walls.count >= 4, Double(dashed) > 0.25 * Double(walls.count) {
            return ("Much of the \(f.name.lowercased()) is dashed: the scanner didn't see those walls", nil)
        }
        return nil
    }
}

extension Project {
    /// Adds lines to the scan's notes (what the automatic steps did and what was put back).
    public mutating func addScanNotes(_ lines: [String]) {
        guard !lines.isEmpty else { return }
        var record = scanDiagnostic ?? ScanDiagnostic()
        record.notes = (record.notes ?? []) + lines
        scanDiagnostic = record
    }
}
