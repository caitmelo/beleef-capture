import Foundation

/// Fixes what can safely be fixed before a plan is shown: parts turned a few degrees put back square,
/// near-square walls squared, doubled walls merged, overshooting walls trimmed, slivers removed,
/// tangled rooms rebuilt from the walls, and furniture outside the walls brought in or taken away.
/// Each fix is described in a short line; the caller shows "Tidied N things · Undo".
extension Floor {
    @discardableResult
    public mutating func tidyForQuality(atBuild: Bool = true) -> [String] {
        // The quality gate: a tidy that leaves the level worse than it was is rolled back, and a gentler pass
        // (joins and squaring only) is tried instead.
        let before = self
        var done = tidyForQualityUnguarded(atBuild: atBuild)
        if !PlanGate.floorFailures(self, against: before).isEmpty {
            self = before
            let wasOpenEnds = openEnds.count
            gentlePass()
            done = openEnds.count < wasOpenEnds ? ["Joined wall ends"] : []
            if !PlanGate.floorFailures(self, against: before).isEmpty { self = before; done = [] }
        }
        return done
    }

    private mutating func tidyForQualityUnguarded(atBuild: Bool) -> [String] {
        var done: [String] = []
        let anchors = openingCentres()
        let savedOpenings = openings

        // 0. Whole pieces turned 15–35° against the level (rooms the scan joined at an angle): squared
        // and slid onto the walls they share with the rest. Nothing is left at an odd angle.
        done += tidyJumbledPieces()

        // 1. Parts turned a few degrees against the rest: turn them back, then slide them so they meet
        // the rest where they joined it.
        for group in PlanQuality.turnedGroups(self) where group.walls.count >= 2 && group.length >= 3 {
            if squareUpPart(walls: group.walls, degrees: group.degrees) { done.append("Lined up a part turned \(Int(abs(group.degrees).rounded()))°") }
        }

        // 2. Walls a few degrees off square, squared with their corners still joined.
        let squared = straighten(within: 5)
        // A lone wall still a little off ("A wall is slightly crooked") is squared too, rather than asked about.
        var lone = 0
        for group in PlanQuality.turnedGroups(self) where !(group.walls.count >= 2 && group.length >= 3) {
            for id in group.walls where wall(id) != nil { lone += straighten(only: id) }
        }
        let allSquared = squared + lone
        if allSquared > 0 { done.append(allSquared == 1 ? "Squared 1 wall" : "Squared \(allSquared) walls") }

        // 3. Walls drawn twice.
        var merged = 0
        for _ in 0..<40 {
            var any = false
            for pair in PlanQuality.duplicateWalls(self) where wall(pair.drop) != nil && wall(pair.keep) != nil {
                if mergeDuplicate(drop: pair.drop, into: pair.keep) { any = true; break }
            }
            if !any { break }
            merged += 1
        }
        if merged > 0 { done.append(merged == 1 ? "Merged 1 doubled wall" : "Merged \(merged) doubled walls") }

        // 4. Walls crossing: trim a short overshoot back to the wall it passes, otherwise join them there.
        var trimmed = 0, joined = 0
        for _ in 0..<60 {
            guard let fix = fixOneCrossing() else { break }
            if fix { trimmed += 1 } else { joined += 1 }
        }
        if trimmed > 0 { done.append(trimmed == 1 ? "Trimmed 1 overshooting wall" : "Trimmed \(trimmed) overshooting walls") }
        if joined > 0 { done.append(joined == 1 ? "Joined 2 crossing walls" : "Joined \(joined) pairs of crossing walls") }

        // 5. Slivers under 15 cm.
        let stubs = removeSlivers()
        if stubs > 0 { done.append(stubs == 1 ? "Removed 1 tiny wall" : "Removed \(stubs) tiny walls") }

        // 5b. Walls out past the rooms that are joined to none of them: a stray line from the scan.
        let strays = strayWallGroups()
        if !strays.isEmpty {
            let gone = Set(strays.flatMap { $0 })
            walls.removeAll { gone.contains($0.id) }
            openings.removeAll { gone.contains($0.wallID) }
            pruneVertices()
            done.append(gone.count == 1 ? "Removed 1 stray wall outside the plan" : "Removed \(gone.count) stray walls outside the plan")
        }

        // 5c. Dashed lines running out past the rooms are cut back; small loose pieces away from the plan go.
        done += tidyLooseLines()

        // 6. Rooms with a tangled or broken outline go; rooms are rebuilt from the walls.
        let bad = rooms.filter { r in
            let poly = polygon(of: r)
            return !r.isSection && (poly.count < 3 || poly.count != r.vertexIDs.count || PlanQuality.selfIntersects(poly))
        }
        if !bad.isEmpty {
            let gone = Set(bad.map(\.id))
            rooms.removeAll { gone.contains($0.id) }
            adoptNewRooms()
            done.append(bad.count == 1 ? "Rebuilt 1 tangled room" : "Rebuilt \(bad.count) tangled rooms")
        }
        if PlanQuality.check(self).contains(where: { $0.kind == .overlappingRooms }) {
            let before = rooms.count
            adoptNewRooms()
            if rooms.count != before || !PlanQuality.check(self).contains(where: { $0.kind == .overlappingRooms }) {
                done.append("Redrew overlapping rooms from the walls")
            }
        }

        // 7. Rooms over 60 m² closed by a guessed wall: try the walls that were left short, then leave
        // the guessed walls out so the room stays open rather than invented.
        func bigAndGuessed(_ f: Floor) -> Bool {
            f.rooms.contains { r in
                !r.isSection && f.area(of: r) > PlanQuality.largestGuessedRoom && f.walls(of: r).contains { $0.isAssumed && !$0.isDivider }
            }
        }
        if bigAndGuessed(self) {
            _ = splitOversizedRooms(over: PlanQuality.largestGuessedRoom)
            refreshApproximate()
        }
        for r in rooms where !r.isSection && area(of: r) > PlanQuality.largestGuessedRoom {
            let guessed = walls(of: r).filter { $0.isAssumed && !$0.isDivider }.map(\.id)
            guard !guessed.isEmpty else { continue }
            walls.removeAll { guessed.contains($0.id) }
            openings.removeAll { guessed.contains($0.wallID) }
            if let i = rooms.firstIndex(where: { $0.id == r.id }) { rooms[i].approximate = true }
            done.append("Left \(r.name.isEmpty ? "a large room" : r.name) open where the scan didn't close it")
        }

        // 8. Furniture and fittings: outside every room, brought in if close, otherwise removed; and
        // the same item drawn twice in one place.
        if atBuild {
            done += tidyItems()
        }

        // Doors and windows on a wall that was merged or trimmed away go onto the wall now there.
        let present = Set(openings.map(\.id))
        let wallIDs = Set(walls.map(\.id))
        for o in savedOpenings where !present.contains(o.id) && !wallIDs.contains(o.wallID) { openings.append(o) }
        reattachOpenings(anchors)
        pruneVertices()
        // 8. Ends that nearly meet, loose bits and leftover slivers, then fixtures square to what's left.
        if atBuild { done += tidyScanLeftovers() }
        return done
    }

    // MARK: Steps

    /// Where every door and window is, so they can be put back on whatever wall is there afterwards.
    func openingCentres() -> [UUID: Point2] {
        var out: [UUID: Point2] = [:]
        for o in openings { if let c = center(of: o) { out[o.id] = c } }
        return out
    }

    /// Doors and windows whose wall went: onto the nearest wall within 30 cm, otherwise dropped.
    mutating func reattachOpenings(_ anchors: [UUID: Point2]) {
        let ids = Set(walls.map(\.id))
        var keep: [Opening] = []
        for var o in openings {
            if ids.contains(o.wallID) { keep.append(o); continue }
            guard let c = anchors[o.id], let w = nearestWall(to: c, within: 0.3), !w.isDivider,
                  case let (a, b)? = ends(of: w) else { continue }
            let len = a.distance(to: b)
            o.wallID = w.id
            o.offset = min(max(Geometry.projectedOffset(of: c, onto: a, b), min(o.width / 2, len / 2)), max(len - o.width / 2, len / 2))
            keep.append(o)
        }
        openings = keep
    }

    /// One corner takes the place of another everywhere.
    mutating func fuseCorner(_ drop: UUID, into keep: UUID) {
        guard drop != keep else { return }
        for i in walls.indices {
            if walls[i].start == drop { walls[i].start = keep }
            if walls[i].end == drop { walls[i].end = keep }
        }
        for i in rooms.indices {
            var ring: [UUID] = []
            for id in rooms[i].vertexIDs.map({ $0 == drop ? keep : $0 }) where ring.last != id { ring.append(id) }
            if ring.count > 1, ring.first == ring.last { ring.removeLast() }
            rooms[i].vertexIDs = ring
        }
        vertices.removeAll { $0.id == drop }
        // A wall from a corner to itself is nothing.
        let empty = walls.filter { $0.start == $0.end }.map(\.id)
        walls.removeAll { empty.contains($0.id) }
    }

    /// A corner on wall `id` at `p`: an end of the wall when `p` is within `snap` of it, else a new
    /// corner splitting the wall.
    mutating func corner(on id: UUID, at p: Point2, snap: Double) -> UUID? {
        guard let w = wall(id), case let (a, b)? = ends(of: w) else { return nil }
        if p.distance(to: a) <= snap { return w.start }
        if p.distance(to: b) <= snap { return w.end }
        return splitWall(id, at: p)
    }

    /// Turns the walls of a part back square about its centre, then slides it so the corners it shares
    /// with the rest of the level land back where they were.
    mutating func squareUpPart(walls ids: [UUID], degrees: Double) -> Bool {
        let set = Set(ids)
        var verts = Set<UUID>()
        for w in walls where set.contains(w.id) { verts.insert(w.start); verts.insert(w.end) }
        guard verts.count >= 3 else { return false }
        // Corners also used by walls outside the part tie it to the rest.
        var ties = Set<UUID>()
        for w in walls where !set.contains(w.id) {
            if verts.contains(w.start) { ties.insert(w.start) }
            if verts.contains(w.end) { ties.insert(w.end) }
        }
        let before = self
        let pts = verts.compactMap { point($0) }
        let c = pts.reduce(Point2.zero, +) / Double(pts.count)
        let angle = -degrees * .pi / 180
        let cs = cos(angle), sn = sin(angle)
        func turn(_ p: Point2) -> Point2 {
            let d = p - c
            return c + Point2(d.x * cs - d.y * sn, d.x * sn + d.y * cs)
        }
        var shift = Point2.zero
        if !ties.isEmpty {
            let moves = ties.compactMap { id -> Point2? in point(id).map { $0 - turn($0) } }
            shift = moves.reduce(Point2.zero, +) / Double(max(moves.count, 1))
        }
        // Rooms wholly inside the part carry their furniture and labels with them.
        let carried = rooms.filter { r in !r.vertexIDs.isEmpty && r.vertexIDs.allSatisfy { verts.contains($0) } }.map { polygon(of: $0) }
        for i in vertices.indices where verts.contains(vertices[i].id) {
            vertices[i].position = turn(vertices[i].position) + shift
        }
        for i in icons.indices where carried.contains(where: { Geometry.contains($0, icons[i].position) }) {
            icons[i].position = turn(icons[i].position) + shift
            icons[i].rotation += angle
        }
        for i in labels.indices where carried.contains(where: { Geometry.contains($0, labels[i].position) }) {
            labels[i].position = turn(labels[i].position) + shift
        }
        reproject(openingsFrom: before, moving: { p in
            carried.contains { Geometry.contains($0, p) } ? turn(p) + shift : p
        })
        return true
    }

    /// Takes away wall `drop`, which runs along wall `keep`: its corners are moved onto `keep` (an end
    /// of it if close, otherwise a new corner in it) so the rooms and walls on it stay joined.
    mutating func mergeDuplicate(drop: UUID, into keep: UUID) -> Bool {
        guard let d = wall(drop), case let (a, b)? = ends(of: d), let k0 = wall(keep), case let (ka0, kb0)? = ends(of: k0) else { return false }
        // Only a wall lying wholly along the kept one is merged; a part-overlap stays a warning.
        let len0 = ka0.distance(to: kb0)
        for p in [a, b] {
            let t = Geometry.projectedOffset(of: p, onto: ka0, kb0)
            if t < -0.2 || t > len0 + 0.2 { return false }
        }
        let startID = d.start, endID = d.end
        for (vid, p) in [(startID, a), (endID, b)] {
            guard let k = wall(keep), case let (ka, kb)? = ends(of: k) else { break }
            let t = Geometry.projectedOffset(of: p, onto: ka, kb)
            let len = ka.distance(to: kb)
            let onto = ka + (kb - ka).normalized * min(max(t, 0), len)
            // Find which piece of `keep` now holds the point (it may have been split already).
            let pieces = walls.filter { $0.id != drop && $0.start != vid && $0.end != vid }
            guard let host = pieces.compactMap({ w -> (Wall, Double)? in
                guard w.id != drop, case let (x, y)? = ends(of: w) else { return nil }
                return (w, Geometry.distance(from: onto, toSegment: x, y))
            }).min(by: { $0.1 < $1.1 })?.0,
                  let target = corner(on: host.id, at: onto, snap: 0.2) else { continue }
            fuseCorner(vid, into: target)
        }
        // Whatever is left of the dropped wall goes (it now runs over the kept one).
        if let w = wall(drop) {
            walls.removeAll { $0.id == w.id }
        }
        collapseTinyWalls()
        return true
    }

    /// Fixes the first pair of crossing walls. Returns true when a short overshoot was trimmed, false
    /// when the two were joined where they cross, nil when nothing crosses.
    mutating func fixOneCrossing() -> Bool? {
        let segs = walls.compactMap { w -> (Wall, Point2, Point2)? in
            guard case let (a, b)? = ends(of: w) else { return nil }
            return (w, a, b)
        }
        for i in segs.indices {
            for j in segs.indices where j > i {
                let (p, pa, pb) = segs[i], (q, qa, qb) = segs[j]
                if p.start == q.start || p.start == q.end || p.end == q.start || p.end == q.end { continue }
                if p.isDivider || q.isDivider { continue }
                guard let x = PlanQuality.crossing(pa, pb, qa, qb) else { continue }
                // An end within 40 cm past the crossing that leads nowhere is an overshoot.
                for (w, a, b) in [(p, pa, pb), (q, qa, qb)] {
                    let other = w.id == p.id ? q.id : p.id
                    for (vid, end) in [(w.start, a), (w.end, b)] where end.distance(to: x) < 0.4 && walls(touching: vid).count == 1 {
                        guard let target = corner(on: other, at: x, snap: 0.05),
                              let vi = vertexIndex(vid) else { continue }
                        vertices[vi].position = x
                        fuseCorner(vid, into: target)
                        return true
                    }
                }
                // Otherwise the walls meet there.
                guard let m = splitWall(p.id, at: x) else { continue }
                if let n = corner(on: q.id, at: x, snap: 0.05) { fuseCorner(n, into: m) }
                return false
            }
        }
        return nil
    }

    /// Walls under 15 cm: a loose one is removed, one between two corners pulls them together.
    mutating func removeSlivers() -> Int {
        var count = 0
        for _ in 0..<200 {
            guard let w = walls.first(where: { w in
                guard case let (a, b)? = ends(of: w) else { return false }
                return a.distance(to: b) < 0.15
            }) else { break }
            let loose = walls(touching: w.start).count == 1 || walls(touching: w.end).count == 1
            if loose {
                walls.removeAll { $0.id == w.id }
                openings.removeAll { $0.wallID == w.id }
            } else {
                let keepEnd = walls(touching: w.start).count >= walls(touching: w.end).count ? w.start : w.end
                fuseCorner(keepEnd == w.start ? w.end : w.start, into: keepEnd)
            }
            count += 1
        }
        if count > 0 { collapseTinyWalls() }
        return count
    }

    /// Groups of joined walls that share no corner with any room and lie wholly outside every room,
    /// at least 30 cm clear of them: a line the scan left out past the plan. Walls of rooms and of
    /// outdoor areas (balconies, decks: rooms too) are never in a group. Nothing is stray on a level
    /// with no rooms, and the level's main run of walls never is.
    public func strayWallGroups(clearance: Double = 0.3) -> [[UUID]] {
        let polys = rooms.filter { !$0.isVoid }.map { polygon(of: $0) }.filter { $0.count >= 3 }
        guard !polys.isEmpty else { return [] }
        let inRooms = Set(rooms.flatMap(\.vertexIDs))
        var parent: [UUID: UUID] = [:]
        func find(_ x: UUID) -> UUID {
            var r = x
            while let p = parent[r], p != r { r = p }
            return r
        }
        let solid = walls.filter { !$0.isDivider }
        for w in solid {
            parent[w.start] = parent[w.start] ?? w.start
            parent[w.end] = parent[w.end] ?? w.end
            let a = find(w.start), b = find(w.end)
            if a != b { parent[a] = b }
        }
        var members: [UUID: [Wall]] = [:]
        for w in solid { members[find(w.start), default: []].append(w) }
        func length(_ group: [Wall]) -> Double { group.reduce(0.0) { sum, w in sum + (ends(of: w).map { $0.0.distance(to: $0.1) } ?? 0) } }
        let biggest = members.values.map(length).max() ?? 0
        var out: [[UUID]] = []
        // Groups in the walls' own order (a dictionary's order changes from run to run).
        var roots: [UUID] = []
        for w in solid where !roots.contains(find(w.start)) { roots.append(find(w.start)) }
        for group in roots.compactMap({ members[$0] }) {
            let corners = Set(group.flatMap { [$0.start, $0.end] })
            guard corners.isDisjoint(with: inRooms), length(group) < biggest * 0.5 else { continue }
            let clear = group.allSatisfy { w in
                guard case let (a, b)? = ends(of: w) else { return true }
                return (0...4).allSatisfy { k in
                    let p = a + (b - a) * (Double(k) / 4)
                    return polys.allSatisfy { !Geometry.contains($0, p) && Geometry.distance(from: p, toPolygon: $0) > clearance }
                }
            }
            if clear { out.append(group.map(\.id)) }
        }
        return out
    }

    /// Furniture and fittings outside the walls, and doubles.
    mutating func tidyItems() -> [String] {
        var notes: [String] = []
        let polys = rooms.filter { !$0.isHiddenOnPlan }.map { polygon(of: $0) }.filter { $0.count >= 3 }
        var drop = Set<UUID>()
        var moved = 0
        for i in icons.indices where !PlanQuality.mayStandAnywhere(icons[i]) {
            let p = icons[i].position
            if polys.contains(where: { Geometry.contains($0, p) }) { continue }
            let near = polys.map { ($0, Geometry.distance(from: p, toPolygon: $0)) }.min { $0.1 < $1.1 }
            if let near, near.1 <= 0.5 {
                // In along the line to the room's middle, far enough for half the item.
                let middle = Floor.insidePoint(near.0) ?? Geometry.centroid(near.0)
                let dir = (middle - p).normalized
                let reach = near.1 + 0.5 * min(icons[i].width, icons[i].depth) + 0.05
                var q = p + dir * reach
                if !Geometry.contains(near.0, q) { q = middle }
                icons[i].position = q
                moved += 1
            } else {
                drop.insert(icons[i].id)
                notes.append("Removed \(FixtureName.of(icons[i].symbol).lowercased()) outside the walls")
            }
        }
        if moved > 0 { notes.append(moved == 1 ? "Moved 1 item inside its room" : "Moved \(moved) items inside their rooms") }
        // The same item twice in one place.
        let items = icons.filter { !$0.isShape }
        var doubles = 0
        for i in items.indices where !drop.contains(items[i].id) {
            for j in items.indices where j > i && !drop.contains(items[j].id) {
                let a = items[i], b = items[j]
                let reach = 0.3 * min(min(a.width, a.depth), min(b.width, b.depth))
                if a.symbol == b.symbol, a.position.distance(to: b.position) < max(reach, 0.1) {
                    drop.insert(b.id)
                    doubles += 1
                }
            }
        }
        if doubles > 0 { notes.append(doubles == 1 ? "Removed 1 item drawn twice" : "Removed \(doubles) items drawn twice") }
        icons.removeAll { drop.contains($0.id) }
        return notes
    }
}

extension Project {
    /// Tidies every level. Returns what was done, one line per fix.
    @discardableResult
    public mutating func tidyForQuality(atBuild: Bool = true) -> [String] {
        var all: [String] = []
        for i in floors.indices { all += floors[i].tidyForQuality(atBuild: atBuild) }
        return all
    }
}

// MARK: Pieces turned far, dashed lines past the rooms, small loose pieces

extension PlanQuality {
    /// The furthest a piece of a level may be turned against the rest and still be taken for a
    /// scanning mistake (a group of rooms joined at an angle). Past this it is a real angled wing.
    public static let pieceSnapDegrees = 35.0
    /// A piece of joined walls smaller than this, on its own away from the rest of the level, is a scrap.
    public static let tinyPieceArea = 2.0

    /// The level's main direction in degrees (0 up to 90): where most wall length runs, so a piece
    /// turned against the rest doesn't pull it off the way an average would.
    static func mainDirection(_ floor: Floor) -> Double? {
        var bins = [Double](repeating: 0, count: 90)
        var lines: [(f: Double, len: Double)] = []
        for w in floor.walls where !w.isDivider {
            guard case let (a, b)? = floor.ends(of: w) else { continue }
            let len = a.distance(to: b)
            guard len >= 0.3 else { continue }
            let f = folded(b - a)
            bins[Int(f.rounded()) % 90] += len
            lines.append((f, len))
        }
        guard !lines.isEmpty else { return nil }
        var peak = 0
        var peakScore = -1.0
        for i in 0..<90 {
            var s = 0.0
            for k in -2...2 { s += bins[(i + k + 90) % 90] }
            if s > peakScore {
                peakScore = s
                peak = i
            }
        }
        var sum = 0.0, weight = 0.0
        for line in lines {
            let t = turn(line.f, from: Double(peak))
            if abs(t) <= 3 {
                sum += t * line.len
                weight += line.len
            }
        }
        var d = Double(peak) + (weight > 0 ? sum / weight : 0)
        d = d.truncatingRemainder(dividingBy: 90)
        if d < 0 { d += 90 }
        return d
    }

    /// Pieces of a level turned between `deliberateDegrees` and `pieceSnapDegrees` against the level:
    /// at least three joined walls, 3 m or more of them, square among themselves (two of them at right
    /// angles), all turned the same way. A lone angled wall or a 45° bay is not a piece.
    public static func turnedPieces(_ floor: Floor) -> [(walls: [UUID], degrees: Double, length: Double)] {
        guard let main = mainDirection(floor) else { return [] }
        var lines: [(id: UUID, start: UUID, end: UUID, a: Point2, b: Point2, turn: Double, len: Double)] = []
        let kept = floor.keptShapeWalls()
        for w in floor.walls where !w.isDivider && !kept.contains(w.id) {
            guard case let (a, b)? = floor.ends(of: w) else { continue }
            let len = a.distance(to: b)
            guard len >= 0.3 else { continue }
            let t = turn(folded(b - a), from: main)
            if abs(t) > deliberateDegrees, abs(t) <= pieceSnapDegrees {
                lines.append((w.id, w.start, w.end, a, b, t, len))
            }
        }
        guard lines.count >= 3 else { return [] }
        var parent = Array(lines.indices)
        func find(_ i: Int) -> Int {
            var r = i
            while parent[r] != r { r = parent[r] }
            parent[i] = r
            return r
        }
        for i in lines.indices {
            for j in lines.indices where j > i {
                let p = lines[i], q = lines[j]
                guard abs(turn(p.turn, from: q.turn)) <= 3 else { continue }
                let shared = p.start == q.start || p.start == q.end || p.end == q.start || p.end == q.end
                let near = [(p.a, q.a, q.b), (p.b, q.a, q.b), (q.a, p.a, p.b), (q.b, p.a, p.b)]
                    .contains { Geometry.distance(from: $0.0, toSegment: $0.1, $0.2) < 0.3 }
                if shared || near {
                    let ri = find(i), rj = find(j)
                    if ri != rj { parent[ri] = rj }
                }
            }
        }
        var groups: [Int: [Int]] = [:]
        for i in lines.indices { groups[find(i), default: []].append(i) }
        var out: [(walls: [UUID], degrees: Double, length: Double)] = []
        // Groups in a fixed order (a dictionary's order changes from run to run).
        for members in groups.keys.sorted().compactMap({ groups[$0] }) where members.count >= 3 {
            let total = members.reduce(0.0) { $0 + lines[$1].len }
            guard total >= 3 else { continue }
            let dirs = members.map { (lines[$0].b - lines[$0].a).normalized }
            var square = false
            for i in dirs.indices where !square {
                for j in dirs.indices where j > i && abs(dirs[i].dot(dirs[j])) < 0.1 { square = true; break }
            }
            guard square else { continue }
            let mean = members.reduce(0.0) { $0 + lines[$1].turn * lines[$1].len } / total
            out.append((members.map { lines[$0].id }, mean, total))
        }
        return out
    }
}

extension Floor {
    /// Squares a piece turned 15–35° back onto the level's directions about its own middle, then slides
    /// it so its walls lie along the walls of the rest where the two meet.
    @discardableResult
    mutating func squareTurnedPiece(walls ids: [UUID], degrees: Double) -> Bool {
        guard squareUpPart(walls: ids, degrees: degrees) else { return false }
        let shift = refitShift(of: Set(ids))
        if shift.length > 0.01 { shiftPart(walls: ids, by: shift) }
        return true
    }

    /// How far to slide a part (already square) so the most wall length lies along the rest's walls:
    /// each way worked out on its own, at most a metre, and only when at least 80 cm matches.
    func refitShift(of ids: Set<UUID>) -> Point2 {
        let theta = dominantAngle
        let u = Point2(cos(theta), sin(theta)), v = Point2(-sin(theta), cos(theta))
        var partVerts = Set<UUID>()
        for w in walls where ids.contains(w.id) {
            partVerts.insert(w.start)
            partVerts.insert(w.end)
        }
        var mine: [(Point2, Point2)] = []
        var others: [(Point2, Point2)] = []
        for w in walls where !w.isDivider {
            guard case let (a, b)? = ends(of: w), a.distance(to: b) >= 0.3 else { continue }
            if ids.contains(w.id) {
                mine.append((a, b))
            } else if !partVerts.contains(w.start), !partVerts.contains(w.end) {
                others.append((a, b))
            }
        }
        func bestOffset(along axis: Point2, across: Point2) -> Double {
            func runs(_ s: (Point2, Point2)) -> Bool { abs((s.1 - s.0).normalized.dot(axis)) > 0.995 }
            let pm = mine.filter(runs), po = others.filter(runs)
            func overlap(_ p: (Point2, Point2), _ o: (Point2, Point2)) -> Double {
                let p0 = min(p.0.dot(axis), p.1.dot(axis)), p1 = max(p.0.dot(axis), p.1.dot(axis))
                let o0 = min(o.0.dot(axis), o.1.dot(axis)), o1 = max(o.0.dot(axis), o.1.dot(axis))
                return min(p1, o1) - max(p0, o0)
            }
            var offers: [Double] = []
            for p in pm {
                for o in po where overlap(p, o) > 0.3 {
                    let off = o.0.dot(across) - p.0.dot(across)
                    if abs(off) <= 1.0 { offers.append(off) }
                }
            }
            var best = 0.0, bestScore = 0.0
            for offer in offers {
                var score = 0.0
                for p in pm {
                    for o in po where abs(o.0.dot(across) - p.0.dot(across) - offer) < 0.12 {
                        score += max(0, overlap(p, o))
                    }
                }
                if score > bestScore + 1e-9 || (abs(score - bestScore) <= 1e-9 && abs(offer) < abs(best)) {
                    bestScore = score
                    best = offer
                }
            }
            return bestScore >= 0.8 ? best : 0
        }
        return v * bestOffset(along: u, across: v) + u * bestOffset(along: v, across: u)
    }

    /// Moves a part (its walls' corners, and the rooms, items and labels wholly inside it) by `d`.
    mutating func shiftPart(walls ids: [UUID], by d: Point2) {
        let set = Set(ids)
        var verts = Set<UUID>()
        for w in walls where set.contains(w.id) {
            verts.insert(w.start)
            verts.insert(w.end)
        }
        let before = self
        let carried = rooms.filter { r in !r.vertexIDs.isEmpty && r.vertexIDs.allSatisfy { verts.contains($0) } }.map { polygon(of: $0) }
        for i in vertices.indices where verts.contains(vertices[i].id) {
            vertices[i].position = vertices[i].position + d
        }
        for i in icons.indices where carried.contains(where: { Geometry.contains($0, icons[i].position) }) {
            icons[i].position = icons[i].position + d
        }
        for i in labels.indices where carried.contains(where: { Geometry.contains($0, labels[i].position) }) {
            labels[i].position = labels[i].position + d
        }
        reproject(openingsFrom: before, moving: { p in carried.contains { Geometry.contains($0, p) } ? p + d : p })
    }

    /// For a dashed line (a divider or a wall the app filled in): the part of it to keep, as fractions
    /// from its start, when it runs more than 30 cm out past every room. (0, 0) means none of it.
    /// Nil when it stays with the rooms.
    func dashedOverrun(_ w: Wall, rooms polys: [[Point2]]) -> (from: Double, to: Double)? {
        guard w.isDivider || w.isAssumed, !polys.isEmpty, case let (a, b)? = ends(of: w) else { return nil }
        let len = a.distance(to: b)
        guard len > 0.3 else { return nil }
        let steps = max(8, Int(len / 0.1))
        var inside: [Bool] = []
        for k in 0...steps {
            let p = a + (b - a) * (Double(k) / Double(steps))
            inside.append(polys.contains { Geometry.contains($0, p) || Geometry.distance(from: p, toPolygon: $0) < 0.15 })
        }
        if !inside.contains(false) { return nil }
        var bestStart = -1, bestEnd = -1, runStart = -1
        for k in 0...steps {
            if inside[k] {
                if runStart < 0 { runStart = k }
                if bestStart < 0 || k - runStart > bestEnd - bestStart {
                    bestStart = runStart
                    bestEnd = k
                }
            } else {
                runStart = -1
            }
        }
        let kept = bestStart < 0 ? 0 : Double(bestEnd - bestStart) / Double(steps) * len
        guard len - kept > 0.3 else { return nil }
        if kept < 0.5 { return (0, 0) }
        return (Double(bestStart) / Double(steps), Double(bestEnd) / Double(steps))
    }

    /// The rooms a dashed line may run inside.
    var dashedLineRooms: [[Point2]] {
        rooms.filter { !$0.isHiddenOnPlan }.map { polygon(of: $0) }.filter { $0.count >= 3 }
    }

    /// Dashed lines (dividers, walls the app filled in) that run out past the rooms.
    public func dashedLinesPastRooms() -> [UUID] {
        let polys = dashedLineRooms
        return walls.filter { dashedOverrun($0, rooms: polys) != nil }.map(\.id)
    }

    /// Cuts dashed lines back to the rooms they belong to; a line with almost nothing inside a room
    /// goes. Returns how many lines changed.
    @discardableResult
    mutating func clipDashedLines() -> Int {
        let polys = dashedLineRooms
        guard !polys.isEmpty else { return 0 }
        let anchors = openingCentres()
        var count = 0
        for w in walls {
            guard let keep = dashedOverrun(w, rooms: polys), case let (a, b)? = ends(of: w),
                  let wi = walls.firstIndex(where: { $0.id == w.id }) else { continue }
            count += 1
            if keep.to <= keep.from {
                walls.remove(at: wi)
                openings.removeAll { $0.wallID == w.id }
                continue
            }
            if keep.from > 0 {
                let v = Vertex(position: a + (b - a) * keep.from)
                vertices.append(v)
                walls[wi].start = v.id
            }
            if keep.to < 1 {
                let v = Vertex(position: a + (b - a) * keep.to)
                vertices.append(v)
                walls[wi].end = v.id
            }
            // Doors and windows on it stay where they were, or go if that part was cut off.
            if case let (na, nb)? = ends(of: walls[wi]) {
                let len = na.distance(to: nb)
                for i in openings.indices.reversed() where openings[i].wallID == w.id {
                    guard let c = anchors[openings[i].id] else { continue }
                    let t = Geometry.projectedOffset(of: c, onto: na, nb)
                    if t < 0 || t > len { openings.remove(at: i) } else { openings[i].offset = t }
                }
            }
        }
        if count > 0 { pruneVertices() }
        return count
    }

    /// Small pieces on their own: joined walls covering under 2 m² that share no wall with the rest
    /// of the level and sit more than 30 cm from it. A scrap the scanner left, drawn as a small square
    /// away from the plan. The level's biggest piece is never one.
    public func tinyIsolatedPieces() -> [[UUID]] {
        var parent: [UUID: UUID] = [:]
        func find(_ x: UUID) -> UUID {
            var r = x
            while let p = parent[r], p != r { r = p }
            return r
        }
        for w in walls {
            parent[w.start] = parent[w.start] ?? w.start
            parent[w.end] = parent[w.end] ?? w.end
            let a = find(w.start), b = find(w.end)
            if a != b { parent[a] = b }
        }
        var groups: [UUID: [(id: UUID, a: Point2, b: Point2)]] = [:]
        for w in walls {
            guard case let (a, b)? = ends(of: w) else { continue }
            groups[find(w.start), default: []].append((w.id, a, b))
        }
        guard groups.count >= 2 else { return [] }
        func length(_ g: [(id: UUID, a: Point2, b: Point2)]) -> Double { g.reduce(0.0) { $0 + $1.a.distance(to: $1.b) } }
        // Pieces in the walls' own order (a dictionary's order changes from run to run).
        var roots: [UUID] = []
        for w in walls where groups[find(w.start)] != nil && !roots.contains(find(w.start)) { roots.append(find(w.start)) }
        let list = roots.compactMap { groups[$0] }
        guard let biggest = list.indices.max(by: { length(list[$0]) < length(list[$1]) }) else { return [] }
        var out: [[UUID]] = []
        for (i, g) in list.enumerated() where i != biggest {
            let pts = g.flatMap { [$0.a, $0.b] }
            let box = PlanQuality.Box(pts)
            guard (box.maxX - box.minX) * (box.maxY - box.minY) < PlanQuality.tinyPieceArea,
                  max(box.maxX - box.minX, box.maxY - box.minY) < 2.5 else { continue }
            var apart = true
            for (j, other) in list.enumerated() where j != i && apart {
                for s in g where apart {
                    for o in other {
                        let d = min(Geometry.distance(from: s.a, toSegment: o.a, o.b), Geometry.distance(from: s.b, toSegment: o.a, o.b),
                                    Geometry.distance(from: o.a, toSegment: s.a, s.b), Geometry.distance(from: o.b, toSegment: s.a, s.b))
                        if d <= 0.3 || PlanQuality.crossing(s.a, s.b, o.a, o.b) != nil { apart = false; break }
                    }
                }
            }
            if apart { out.append(g.map(\.id)) }
        }
        return out
    }

    /// Takes a small loose piece away: its walls, the rooms made only of its corners, and what stands in it.
    mutating func removePiece(walls ids: [UUID]) {
        let set = Set(ids)
        var verts = Set<UUID>()
        var pts: [Point2] = []
        for w in walls where set.contains(w.id) {
            verts.insert(w.start)
            verts.insert(w.end)
            if case let (a, b)? = ends(of: w) { pts += [a, b] }
        }
        guard !pts.isEmpty else { return }
        let box = PlanQuality.Box(pts)
        func within(_ p: Point2) -> Bool { p.x >= box.minX - 0.1 && p.x <= box.maxX + 0.1 && p.y >= box.minY - 0.1 && p.y <= box.maxY + 0.1 }
        let others = rooms.filter { r in !r.vertexIDs.allSatisfy { verts.contains($0) } }.map { polygon(of: $0) }.filter { $0.count >= 3 }
        walls.removeAll { set.contains($0.id) }
        openings.removeAll { set.contains($0.wallID) }
        rooms.removeAll { r in !r.vertexIDs.isEmpty && r.vertexIDs.allSatisfy { verts.contains($0) } }
        icons.removeAll { icon in within(icon.position) && !others.contains { Geometry.contains($0, icon.position) } }
        labels.removeAll { label in within(label.position) && !others.contains { Geometry.contains($0, label.position) } }
        pruneVertices()
    }

    /// Squares far-turned pieces, cuts dashed lines back to the rooms and takes away small loose
    /// pieces. The lines say what was done.
    mutating func tidyJumbledPieces() -> [String] {
        var done: [String] = []
        for piece in PlanQuality.turnedPieces(self) where piece.walls.allSatisfy({ wall($0) != nil }) {
            if squareTurnedPiece(walls: piece.walls, degrees: piece.degrees) {
                done.append("Squared a part turned \(Int(abs(piece.degrees).rounded()))°")
            }
        }
        return done
    }

    mutating func tidyLooseLines() -> [String] {
        var done: [String] = []
        let clipped = clipDashedLines()
        if clipped > 0 { done.append(clipped == 1 ? "Cut back 1 dashed line running past the rooms" : "Cut back \(clipped) dashed lines running past the rooms") }
        let tiny = tinyIsolatedPieces()
        for piece in tiny { removePiece(walls: piece) }
        if !tiny.isEmpty { done.append(tiny.count == 1 ? "Removed 1 small piece away from the plan" : "Removed \(tiny.count) small pieces away from the plan") }
        return done
    }
}
