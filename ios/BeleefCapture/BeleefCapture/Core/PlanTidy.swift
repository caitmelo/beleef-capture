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
        for (_, group) in members {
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
