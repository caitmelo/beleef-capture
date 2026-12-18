import Foundation

// What the 9 Dec phone test (8 Short St, first floor) showed after Rebuild: walls at odd angles after the
// camera lost its place at the top of the stairs, a fake room made of crossed diagonal walls, stairs floating
// below the plan and the ensuite missing. `repairScan` runs on every level straight after the plan is built
// (the scan review, a new home and every rebuild), before anything is asked or shown. `scanScore` then says
// whether the level scanned well enough to be handed over at all.

public enum FloorRepair {
    /// A wall within this many degrees of the level's main directions is squared onto them.
    public static let squareWithin = 15.0
    /// A part of a level turned up to this far against the rest drifted while scanning and is turned back.
    /// Further than this it is a real angled wing or bay (45°), which stays.
    public static let driftUpTo = 40.0
    /// A room smaller than this with no door, no opening and nothing in it is not a room.
    public static let smallRoomArea = 4.0
    /// Wet fixtures: where one is, there is a bathroom, an ensuite or a WC.
    public static let wetSymbols: Set<String> = ["toilet.fill", "bathtub.fill", "shower.fill"]
    /// Room kinds a small empty space may have been given by mistake.
    static let looseKinds: Set<RoomKind> = [.other, .living, .dining, .family, .study, .bedroom, .entry]
}

extension Floor {
    // MARK: The whole repair

    /// Squares the level, turns back parts that drifted, takes away walls at odd angles that cross the rest,
    /// fake rooms (triangles, crossed outlines, small empty boxes), squares items to the walls, joins the
    /// stairs to the plan and looks for a missing ensuite. Returns a short line for each thing done.
    @discardableResult
    public mutating func repairScan() -> [String] {
        guard walls.filter({ !$0.isDivider }).count >= 3 else { return [] }
        let before = self
        var done: [String] = []
        done += refitDriftedParts()
        let squared = squareToMainDirections(within: FloorRepair.squareWithin)
        if squared > 0 { done.append(squared == 1 ? "Squared 1 wall" : "Squared \(squared) walls") }
        done += removeJunkDiagonals()
        done += removeFakeRooms()
        // Never at the cost of the level: if a third of it went, only the squaring is kept.
        if lostTooMuch(from: before, limit: 0.35) || (PlanGate.isWiped(self) && !PlanGate.isWiped(before)) {
            self = before
            done = []
            let again = squareToMainDirections(within: FloorRepair.squareWithin)
            if again > 0 { done.append(again == 1 ? "Squared 1 wall" : "Squared \(again) walls") }
        }
        let items = squareItemsToMainDirections(within: FloorRepair.squareWithin)
        if items > 0 { done.append(items == 1 ? "Squared 1 item to the walls" : "Squared \(items) items to the walls") }
        done += attachStairs()
        done += findMissingEnsuite()
        return done
    }

    // MARK: Small helpers

    /// How far a wall turns from the level's main direction `main` (degrees, −45 up to 45). Nil for a wall
    /// too short to tell.
    func repairTurn(_ w: Wall, main: Double) -> Double? {
        guard case let (a, b)? = ends(of: w), a.distance(to: b) >= 0.3 else { return nil }
        return PlanQuality.turn(PlanQuality.folded(b - a), from: main)
    }

    /// The wall joining two corners, if there is one.
    func wallBetween(_ p: UUID, _ q: UUID) -> Wall? {
        walls.first { ($0.start == p && $0.end == q) || ($0.start == q && $0.end == p) }
    }

    /// A room's outline with corners that lie on a straight line taken out.
    static func simplified(_ poly: [Point2]) -> [Point2] {
        var pts = poly
        var changed = true
        while changed && pts.count > 3 {
            changed = false
            for i in pts.indices {
                let prev = pts[(i + pts.count - 1) % pts.count], here = pts[i], after = pts[(i + 1) % pts.count]
                let d1 = here - prev, d2 = after - here
                if d1.length < 0.02 || d2.length < 0.02 || abs(d1.normalized.cross(d2.normalized)) < 0.02 {
                    pts.remove(at: i)
                    changed = true
                    break
                }
            }
        }
        return pts
    }

    // MARK: Parts that drifted

    /// Groups of joined walls turned 5–40° against the level, all the same way, square among themselves:
    /// a part of the scan that turned when the camera lost its place. Biggest first.
    func driftedParts() -> [(walls: [UUID], degrees: Double)] {
        guard let main = PlanQuality.mainDirection(self) else { return [] }
        var ids: [UUID] = [], starts: [UUID] = [], ends: [UUID] = [], pa: [Point2] = [], pb: [Point2] = []
        var turns: [Double] = [], lens: [Double] = []
        let kept = keptShapeWalls()
        for w in walls where !w.isDivider && !kept.contains(w.id) {
            guard case let (a, b)? = self.ends(of: w), let t = repairTurn(w, main: main) else { continue }
            guard abs(t) > 5, abs(t) <= FloorRepair.driftUpTo else { continue }
            ids.append(w.id); starts.append(w.start); ends.append(w.end); pa.append(a); pb.append(b)
            turns.append(t); lens.append(a.distance(to: b))
        }
        guard ids.count >= 2 else { return [] }
        var parent = Array(ids.indices)
        func root(_ i: Int) -> Int {
            var r = i
            while parent[r] != r { r = parent[r] }
            return r
        }
        for i in ids.indices {
            for j in ids.indices where j > i {
                guard abs(PlanQuality.turn(turns[i], from: turns[j])) <= 3 else { continue }
                let shared = starts[i] == starts[j] || starts[i] == ends[j] || ends[i] == starts[j] || ends[i] == ends[j]
                let near = Geometry.distance(from: pa[i], toSegment: pa[j], pb[j]) < 0.3
                    || Geometry.distance(from: pb[i], toSegment: pa[j], pb[j]) < 0.3
                    || Geometry.distance(from: pa[j], toSegment: pa[i], pb[i]) < 0.3
                    || Geometry.distance(from: pb[j], toSegment: pa[i], pb[i]) < 0.3
                if shared || near {
                    let ri = root(i), rj = root(j)
                    if ri != rj { parent[ri] = rj }
                }
            }
        }
        var groups: [Int: [Int]] = [:]
        for i in ids.indices { groups[root(i), default: []].append(i) }
        var out: [(walls: [UUID], degrees: Double, length: Double)] = []
        // Groups in a fixed order (a dictionary's order changes from run to run).
        for members in groups.keys.sorted().compactMap({ groups[$0] }) where members.count >= 2 {
            let total = members.reduce(0.0) { $0 + lens[$1] }
            guard total >= 2 else { continue }
            // Square among themselves: two at right angles, or two side by side.
            var square = false
            for x in members where !square {
                for y in members where y != x {
                    let dx = (pb[x] - pa[x]).normalized, dy = (pb[y] - pa[y]).normalized
                    if abs(dx.dot(dy)) < 0.15 { square = true; break }
                    if abs(dx.cross(dy)) < 0.1, Geometry.distance(from: pa[y], toSegment: pa[x] - dx * 100, pb[x] + dx * 100) > 0.5 {
                        square = true
                        break
                    }
                }
            }
            guard square else { continue }
            let mean = members.reduce(0.0) { $0 + turns[$1] * lens[$1] } / total
            out.append((members.map { ids[$0] }, mean, total))
        }
        return out.enumerated().sorted { x, y in
            x.element.length != y.element.length ? x.element.length > y.element.length : x.offset < y.offset
        }.map(\.element).map { (walls: $0.walls, degrees: $0.degrees) }
    }

    /// Turns each drifted part back square and slides it onto the walls it shares with the rest.
    @discardableResult
    mutating func refitDriftedParts() -> [String] {
        var done: [String] = []
        var tried = Set<Set<UUID>>()
        for _ in 0..<6 {
            guard let part = driftedParts().first(where: { !tried.contains(Set($0.walls)) }) else { break }
            tried.insert(Set(part.walls))
            if squareTurnedPiece(walls: part.walls, degrees: part.degrees) {
                done.append("Turned back a part of the scan that drifted \(Int(abs(part.degrees).rounded()))°")
            }
        }
        return done
    }

    // MARK: Square walls

    /// Every wall within `degrees` of the level's main directions (where most wall length runs, so a part
    /// turned against the rest can't pull it off) is made exactly straight; walls joined end to end stay joined.
    /// Returns how many walls changed.
    @discardableResult
    public mutating func squareToMainDirections(within degrees: Double) -> Int {
        guard let main = PlanQuality.mainDirection(self) else { return 0 }
        let theta = main * Double.pi / 180
        let u = Point2(cos(theta), sin(theta)), v = Point2(-sin(theta), cos(theta))
        let limit = tan(min(max(degrees, 0.1), 44.9) * Double.pi / 180)
        var parentU: [UUID: UUID] = [:], parentV: [UUID: UUID] = [:]
        func top(_ x: UUID, _ parent: [UUID: UUID]) -> UUID {
            var r = x
            while let p = parent[r], p != r { r = p }
            return r
        }
        func join(_ x: UUID, _ y: UUID, _ parent: inout [UUID: UUID]) {
            if parent[x] == nil { parent[x] = x }
            if parent[y] == nil { parent[y] = y }
            let rx = top(x, parent), ry = top(y, parent)
            if rx != ry { parent[rx] = ry }
        }
        var changed = 0
        // Curved walls, bays and angled walls with a window are left as they are.
        let kept = keptShapeWalls()
        for w in walls where !w.isDivider && !kept.contains(w.id) {
            guard case let (a, b)? = ends(of: w) else { continue }
            let d = b - a
            let du = abs(d.dot(u)), dv = abs(d.dot(v))
            guard du + dv > 0.02 else { continue }
            if dv <= du * limit {
                join(w.start, w.end, &parentV)
                if dv > 1e-4 { changed += 1 }
            } else if du <= dv * limit {
                join(w.start, w.end, &parentU)
                if du > 1e-4 { changed += 1 }
            }
        }
        guard changed > 0 else { return 0 }
        let before = self
        func settle(_ parent: [UUID: UUID], axis: Point2, other: Point2) {
            var groups: [UUID: [UUID]] = [:]
            for id in parent.keys { groups[top(id, parent), default: []].append(id) }
            for (_, members) in groups {
                let values = members.compactMap { point($0)?.dot(axis) }
                guard values.count > 1 else { continue }
                let mean = values.reduce(0, +) / Double(values.count)
                for id in members {
                    guard let i = vertexIndex(id) else { continue }
                    let p = vertices[i].position
                    vertices[i].position = other * p.dot(other) + axis * mean
                }
            }
        }
        // Walls along u share one v value; walls along v share one u value.
        settle(parentV, axis: v, other: u)
        settle(parentU, axis: u, other: v)
        reproject(openingsFrom: before, moving: { $0 })
        return changed
    }

    /// Fixtures, benches and cupboards within `degrees` of the level's directions are turned onto them;
    /// a flight of stairs always is. Returns how many turned.
    @discardableResult
    public mutating func squareItemsToMainDirections(within degrees: Double) -> Int {
        guard let main = PlanQuality.mainDirection(self) else { return 0 }
        let theta = main * Double.pi / 180
        let quarter = Double.pi / 2
        let limit = degrees * Double.pi / 180
        var changed = 0
        for i in icons.indices {
            let symbol = icons[i].symbol
            if symbol == "stairs.spiral" || icons[i].isShape || icons[i].isByUser { continue }
            let stairs = symbol.hasPrefix("stairs")
            let off = (icons[i].rotation - theta).remainder(dividingBy: quarter)
            guard abs(off) > 1e-4, stairs || abs(off) <= limit else { continue }
            icons[i].rotation -= off
            changed += 1
        }
        return changed
    }

    // MARK: Walls at odd angles

    /// Walls more than 15° off the level's directions that cross another wall, hang loose, or stand alone at an
    /// angle no other wall shares: what a camera that lost its place draws. A real 45° bay (its walls joined at
    /// both ends, crossing nothing) or an angled wing (two or more walls side by side at one angle) stays.
    func junkDiagonals() -> Set<UUID> {
        guard let main = PlanQuality.mainDirection(self) else { return [] }
        var degree: [UUID: Int] = [:]
        for w in walls { degree[w.start, default: 0] += 1; degree[w.end, default: 0] += 1 }
        var ids: [UUID] = [], pa: [Point2] = [], pb: [Point2] = [], turns: [Double] = [], divider: [Bool] = []
        for w in walls {
            guard case let (a, b)? = ends(of: w), a.distance(to: b) >= 0.05 else { continue }
            ids.append(w.id); pa.append(a); pb.append(b); divider.append(w.isDivider)
            turns.append(PlanQuality.turn(PlanQuality.folded(b - a), from: main))
        }
        var drop = Set<UUID>()
        let kept = keptShapeWalls()
        for i in ids.indices where !divider[i] && !kept.contains(ids[i]) && abs(turns[i]) > FloorRepair.squareWithin {
            guard let w = wall(ids[i]) else { continue }
            let crosses = ids.indices.contains { j in
                j != i && !divider[j] && PlanQuality.crossing(pa[i], pb[i], pa[j], pb[j], endSlack: 0.1) != nil
            }
            let loose = (degree[w.start] ?? 0) <= 1 || (degree[w.end] ?? 0) <= 1
            let dir = (pb[i] - pa[i]).normalized
            let partner = ids.indices.contains { j in
                guard j != i, !divider[j], pa[j].distance(to: pb[j]) >= 0.5 else { return false }
                let other = (pb[j] - pa[j]).normalized
                guard abs(other.cross(dir)) < 0.07 else { return false }
                // Side by side, not two pieces of one line.
                return Geometry.distance(from: pa[j], toSegment: pa[i] - dir * 100, pb[i] + dir * 100) > 0.3
            }
            let real = abs(turns[i]) > FloorRepair.driftUpTo || partner
            if crosses || loose || !real { drop.insert(ids[i]) }
        }
        return drop
    }

    /// Takes away the walls `junkDiagonals` finds and makes the rooms again from what is left.
    @discardableResult
    mutating func removeJunkDiagonals() -> [String] {
        let drop = junkDiagonals()
        guard !drop.isEmpty else { return [] }
        walls.removeAll { drop.contains($0.id) }
        openings.removeAll { drop.contains($0.wallID) }
        remakeRoomsAfterWallChange()
        return [drop.count == 1 ? "Removed 1 wall at an odd angle" : "Removed \(drop.count) walls at odd angles"]
    }

    /// After walls were taken away: rooms follow the walls, rooms no longer walled all round go, and the
    /// rooms are made again from the walls that are left. A new room standing where a named one was takes its name.
    mutating func remakeRoomsAfterWallChange() {
        syncRoomsToWalls()
        var was: [(at: Point2, kind: RoomKind, name: String)] = []
        var broken = Set<UUID>()
        for r in rooms where !r.isSection {
            let poly = polygon(of: r)
            guard walls(of: r).count < r.vertexIDs.count || poly.count != r.vertexIDs.count || isFakeShape(r) else { continue }
            broken.insert(r.id)
            if let p = Floor.insidePoint(poly) { was.append((p, r.kind, r.name)) }
        }
        rooms.removeAll { broken.contains($0.id) }
        pruneVertices()
        completePlan()
        for old in was where old.kind != .other {
            guard let i = rooms.firstIndex(where: { r in
                !r.isSection && r.kind == .other && (r.name.isEmpty || PlanNames.isAutomatic(r.name)) && Geometry.contains(polygon(of: r), old.at)
            }) else { continue }
            rooms[i].kind = old.kind
            rooms[i].name = PlanNames.isAutomatic(old.name) ? "" : old.name
        }
        renumberRooms()
        refreshApproximate()
    }

    // MARK: Fake rooms

    /// A room that can't be real: a triangle, or an outline that crosses itself.
    func isFakeShape(_ room: Room) -> Bool {
        guard !room.isSection, !room.isVoid else { return false }
        let poly = polygon(of: room)
        guard poly.count >= 3 else { return true }
        return Floor.simplified(poly).count <= 3 || PlanQuality.selfIntersects(poly)
    }

    /// A small space with no door, no opening and nothing in it, that nobody named: not a room.
    func isEmptySmallRoom(_ room: Room) -> Bool {
        guard !room.isSection, !room.isVoid, FloorRepair.looseKinds.contains(room.kind) else { return false }
        guard room.name.isEmpty || PlanNames.isAutomatic(room.name) else { return false }
        let a = area(of: room)
        guard a < FloorRepair.smallRoomArea, a > 0.3 else { return false }
        let mine = walls(of: room)
        if mine.contains(where: { $0.isDivider }) { return false }
        let ids = Set(mine.map(\.id))
        if openings.contains(where: { ids.contains($0.wallID) && $0.kind != .window }) { return false }
        let poly = polygon(of: room)
        return !icons.contains { Geometry.contains(poly, $0.position) }
    }

    /// Takes away a small empty room. Tucked into the house (half its outline or more shared with one room) it
    /// joins that room: the walls between them go. Sticking out or standing loose, its own walls go.
    mutating func takeAwaySmallRoom(_ room: Room) {
        let mine = walls(of: room)
        var byNeighbour: [UUID: [Wall]] = [:]
        var own: [Wall] = []
        for w in mine {
            let others = rooms(besideWall: w.id).filter { $0.id != room.id }
            if let other = others.first { byNeighbour[other.id, default: []].append(w) } else { own.append(w) }
        }
        let total = mine.reduce(0.0) { $0 + length(of: $1) }
        let best = byNeighbour.max { a, b in
            a.value.reduce(0.0) { $0 + length(of: $1) } < b.value.reduce(0.0) { $0 + length(of: $1) }
        }
        let shared = best?.value.reduce(0.0) { $0 + length(of: $1) } ?? 0
        rooms.removeAll { $0.id == room.id }
        let gone: Set<UUID>
        if let best, total > 0, shared / total >= 0.5 {
            gone = Set(best.value.map(\.id))
        } else {
            gone = Set(own.map(\.id))
        }
        walls.removeAll { gone.contains($0.id) }
        let kept = Set(walls.map(\.id))
        openings.removeAll { !kept.contains($0.wallID) }
        syncRoomsToWalls()
        removeStubs(shorterThan: 2.5)
        pruneVertices()
    }

    /// Triangles, crossed outlines and small empty boxes go. Returns a line for what went.
    @discardableResult
    mutating func removeFakeRooms() -> [String] {
        var done: [String] = []
        var shapes = 0
        for _ in 0..<10 {
            guard let fake = rooms.first(where: { isFakeShape($0) }) else { break }
            // Its longest slanted wall goes too, so the walls left can't make it again.
            if let main = PlanQuality.mainDirection(self) {
                let slanted = walls(of: fake).filter { w in
                    !w.isDivider && abs(repairTurn(w, main: main) ?? 0) > PlanQuality.squareDegrees
                }
                if let longest = slanted.max(by: { length(of: $0) < length(of: $1) }) {
                    walls.removeAll { $0.id == longest.id }
                    openings.removeAll { $0.wallID == longest.id }
                }
            }
            rooms.removeAll { $0.id == fake.id }
            shapes += 1
        }
        if shapes > 0 {
            remakeRoomsAfterWallChange()
            // Whatever the walls still make of it is not a room either.
            let still = Set(rooms.filter { isFakeShape($0) }.map(\.id))
            rooms.removeAll { still.contains($0.id) }
            done.append(shapes == 1 ? "Removed a room made of crossed walls" : "Removed \(shapes) rooms made of crossed walls")
        }
        var small = 0
        for _ in 0..<12 {
            guard let room = rooms.first(where: { isEmptySmallRoom($0) }) else { break }
            takeAwaySmallRoom(room)
            small += 1
        }
        if small > 0 {
            renumberRooms()
            done.append(small == 1 ? "Removed a small empty space that isn't a room" : "Removed \(small) small empty spaces that aren't rooms")
        }
        return done
    }

    // MARK: Stairs joined to the plan

    /// Stairs are part of the plan: a flight lying outside every room is brought into the nearest room
    /// (a stair room, void or hall first) within 4 m and set flush against the wall beside its long side.
    @discardableResult
    mutating func attachStairs() -> [String] {
        let polys = rooms.filter { !$0.isOutdoorArea && !$0.isHiddenOnPlan }.map { (room: $0, poly: polygon(of: $0)) }.filter { $0.poly.count >= 3 }
        guard !polys.isEmpty else { return [] }
        var moved = 0
        for i in icons.indices where icons[i].symbol == "stairs" || icons[i].symbol == "stairs.down" {
            let p = icons[i].position
            if polys.contains(where: { Geometry.contains($0.poly, p) }) { continue }
            var best: (poly: [Point2], score: Double, dist: Double)?
            for entry in polys {
                let d = Geometry.distance(from: p, toPolygon: entry.poly)
                let preferred = entry.room.kind == .stairs || entry.room.isVoid || entry.room.kind == .hallway
                let score = d - (preferred ? 1 : 0)
                if best == nil || score < best!.score { best = (entry.poly, score, d) }
            }
            guard let target = best, target.dist <= 4 else { continue }
            let middle = Floor.insidePoint(target.poly) ?? Geometry.centroid(target.poly)
            let dir = (middle - p).normalized
            let r = icons[i].rotation
            let ax = Point2(cos(r), sin(r)), ay = Point2(-sin(r), cos(r))
            let span = abs(ax.dot(dir)) * icons[i].width + abs(ay.dot(dir)) * icons[i].depth
            var q = p + dir * (target.dist + span / 2 + 0.05)
            if !Geometry.contains(target.poly, q) { q = middle }
            icons[i].position = q
            icons[i].position = flushToWall(icons[i])
            moved += 1
        }
        return moved == 0 ? [] : [moved == 1 ? "Joined the stairs to the plan" : "Joined \(moved) flights of stairs to the plan"]
    }

    /// Where a flight sits with its long side against the nearest wall that runs beside it, within 1 m.
    func flushToWall(_ icon: PlacedIcon) -> Point2 {
        let r = icon.rotation
        let ay = Point2(-sin(r), cos(r))
        var best: (shift: Point2, gap: Double)?
        for w in walls where !w.isDivider {
            guard case let (a, b)? = ends(of: w), a.distance(to: b) >= 0.8 else { continue }
            let d = (b - a).normalized
            guard abs(d.cross(ay)) < 0.1 else { continue }
            // The flight lies alongside this wall.
            let along = Geometry.projectedOffset(of: icon.position, onto: a, b)
            guard along >= -0.2, along <= a.distance(to: b) + 0.2 else { continue }
            let off = (icon.position - a).dot(d.perpendicular)
            let gap = abs(off) - icon.width / 2 - w.thickness / 2
            guard gap > 0.02, gap <= 1.0 else { continue }
            let toward = off > 0 ? -d.perpendicular : d.perpendicular
            if best == nil || gap < best!.gap { best = (toward * gap, gap) }
        }
        return best.map { icon.position + $0.shift } ?? icon.position
    }

    // MARK: The missing ensuite

    /// Looks for a bathroom the scan missed: an enclosed space beside a bathroom no room holds becomes an
    /// ensuite; a toilet, bath or shower outside every room, or a bathroom with a second door leading to
    /// nothing, is asked about once ("Add it" draws it). Returns a line for each.
    @discardableResult
    mutating func findMissingEnsuite() -> [String] {
        var done: [String] = []
        let wetRooms: Set<RoomKind> = [.bathroom, .ensuite, .wc]
        // 1. An enclosed space no room holds, beside a bathroom or with a wet fixture in it.
        for ring in PlanTopology.faces(vertices: vertices, walls: walls) {
            let poly = ring.compactMap { point($0) }
            guard poly.count >= 3 else { continue }
            let a = Geometry.area(poly)
            guard a >= 2, a <= 12, let probe = Floor.insidePoint(poly) else { continue }
            if rooms.contains(where: { !$0.isOutdoorArea && Geometry.contains(polygon(of: $0), probe) }) { continue }
            var beside: [Room] = []
            for k in ring.indices {
                guard let w = wallBetween(ring[k], ring[(k + 1) % ring.count]) else { continue }
                beside += rooms(besideWall: w.id)
            }
            let wet = icons.contains { FloorRepair.wetSymbols.contains($0.symbol) && Geometry.contains(poly, $0.position) }
            let byBath = beside.contains { wetRooms.contains($0.kind) }
            let byBed = beside.contains { $0.kind == .bedroom }
            guard wet || byBath else { continue }
            var room = Room(name: "", kind: byBed ? .ensuite : .bathroom, vertexIDs: ring)
            room.showSize = true
            rooms.append(room)
            done.append(byBed ? "Added the ensuite beside the bedroom" : "Added a second bathroom")
        }
        if !done.isEmpty { renumberRooms() }
        var list = checks ?? []
        func ask(_ wall: UUID, _ text: String) {
            if list.contains(where: { $0.kind == PlanCheck.ensuite || $0.wallID == wall }) { return }
            list.append(PlanCheck(kind: PlanCheck.ensuite, text: text, wallID: wall))
        }
        // 2. A wet fixture outside every room: the wall of a bathroom or bedroom nearest it, with nothing beyond.
        for icon in icons where FloorRepair.wetSymbols.contains(icon.symbol) {
            if rooms.contains(where: { !$0.isSection && Geometry.contains(polygon(of: $0), icon.position) }) { continue }
            var best: (id: UUID, d: Double)?
            for w in walls where !w.isDivider {
                guard case let (a, b)? = ends(of: w) else { continue }
                let next = rooms(besideWall: w.id)
                guard next.count == 1, let only = next.first, wetRooms.contains(only.kind) || only.kind == .bedroom else { continue }
                let d = Geometry.distance(from: icon.position, toSegment: a, b)
                if d <= 3, best == nil || d < best!.d { best = (w.id, d) }
            }
            if let best {
                ask(best.id, "A \(FixtureName.of(icon.symbol).lowercased()) was scanned outside the rooms. Is there an ensuite here?")
            }
        }
        // 3. A bathroom with a second door that leads to no room.
        for room in rooms where !room.isSection && (room.kind == .bathroom || room.kind == .ensuite) {
            let mine = walls(of: room).filter { !$0.isDivider }
            let doors = openings.filter { o in o.kind != .window && mine.contains { $0.id == o.wallID } }
            guard doors.count >= 2 else { continue }
            for door in doors where rooms(besideWall: door.wallID).count == 1 {
                let name = room.name.isEmpty ? room.kind.planLabel : room.name
                ask(door.wallID, "\(name) has a second door. Is there an ensuite or a second bathroom through it?")
                break
            }
        }
        // 4. A bedroom door that opens onto nothing scanned, right beside a bathroom (8 Short St: the ensuite door
        // off Bed 1, next to the bathroom, with the ensuite itself never walked into).
        let baths = rooms.filter { wetRooms.contains($0.kind) }.map { polygon(of: $0) }.filter { $0.count >= 3 }
        for room in rooms where !room.isSection && room.kind == .bedroom && !baths.isEmpty {
            guard let inside = Floor.insidePoint(polygon(of: room)) else { continue }
            let mine = walls(of: room).filter { !$0.isDivider }
            for door in openings where door.kind != .window && door.kind != .opening {
                guard let w = mine.first(where: { $0.id == door.wallID }), rooms(besideWall: w.id).count == 1,
                      case let (a, b)? = ends(of: w), let c = center(of: door) else { continue }
                var n = (b - a).normalized.perpendicular
                if (inside - a).dot(n) > 0 { n = -n }
                let probe = c + n * 1.0
                guard baths.contains(where: { Geometry.distance(from: probe, toPolygon: $0) <= 2.0 }) else { continue }
                let name = room.name.isEmpty ? room.kind.planLabel : room.name
                ask(w.id, "\(name) has a door to a space that wasn't scanned, beside the bathroom. Is it an ensuite?")
            }
        }
        if list.count != (checks ?? []).count {
            done.append("Asked about a possible ensuite")
            checks = list
        }
        return done
    }

    /// "Add it" to the ensuite question: a 2 m deep room drawn past the wall, on the side away from the
    /// rooms, named Ensuite, with its size ready to be typed over.
    @discardableResult
    public mutating func addEnsuiteByHand(pastWall wallID: UUID) -> UUID? {
        guard let w = wall(wallID), case let (a, b)? = ends(of: w) else { return nil }
        let d = (b - a).normalized
        var n = d.perpendicular
        if let room = rooms(besideWall: wallID).first, let inside = Floor.insidePoint(polygon(of: room)), (inside - a).dot(n) > 0 {
            n = -n
        }
        let len = min(2.4, max(1.5, a.distance(to: b)))
        let mid = (a + b) / 2
        let p0 = mid - d * (len / 2) + n * (w.thickness / 2)
        guard let id = addSection(from: p0, to: p0 + d * len + n * 2.0, name: "Ensuite"),
              let i = rooms.firstIndex(where: { $0.id == id }) else { return nil }
        rooms[i].kind = .ensuite
        rooms[i].name = ""
        rooms[i].showSize = true
        rooms[i].countInInternal = true
        rooms[i].approximate = true
        renumberRooms()
        return id
    }
}

extension PlanCheck {
    /// "Is there an ensuite here?": Add it draws one past `wallID`.
    public static let ensuite = "ensuite"
}

// MARK: - How well a level scanned

/// Whether a level scanned well enough to hand over. A level that fails is never shown as ready: the user
/// is asked to rescan it (or to use it anyway).
public struct FloorScanScore: Equatable, Sendable {
    /// Walls 3–40° off the level's directions.
    public var angledWalls = 0
    /// Walls crossing each other.
    public var crossingWalls = 0
    /// Triangles and crossed outlines.
    public var fakeRooms = 0
    /// Flights of stairs not joined to any room.
    public var looseStairs = 0
    /// Rooms the app had to guess a wall for.
    public var approximateRooms: [String] = []
    /// Share of the room area that is guessed, 0 to 1.
    public var guessedShare = 0.0
    /// Wall ends left open: parts of the level missing.
    public var openEnds = 0
    /// 0 to 100.
    public var points = 100
    /// Plain reasons, worst first. Empty when it passes.
    public var reasons: [String] = []

    public var fails: Bool { !reasons.isEmpty }
    public init() {}
}

extension Floor {
    /// How well this level scanned. See `FloorScanScore`.
    public var scanScore: FloorScanScore {
        var s = FloorScanScore()
        let real = walls.filter { !$0.isDivider }
        guard !real.isEmpty else { return s }
        if let main = PlanQuality.mainDirection(self) {
            let kept = keptShapeWalls()
            s.angledWalls = real.filter { w in
                guard !kept.contains(w.id), let t = repairTurn(w, main: main), length(of: w) >= 0.5 else { return false }
                return abs(t) > 3 && abs(t) <= FloorRepair.driftUpTo
            }.count
        }
        var segs: [(Point2, Point2)] = []
        for w in real { if case let (a, b)? = ends(of: w) { segs.append((a, b)) } }
        for i in segs.indices {
            for j in segs.indices where j > i {
                if PlanQuality.crossing(segs[i].0, segs[i].1, segs[j].0, segs[j].1, endSlack: 0.1) != nil { s.crossingWalls += 1 }
            }
        }
        s.fakeRooms = rooms.filter { isFakeShape($0) }.count
        let roomPolys = rooms.filter { !$0.isOutdoorArea }.map { polygon(of: $0) }.filter { $0.count >= 3 }
        s.looseStairs = icons.filter { icon in
            (icon.symbol == "stairs" || icon.symbol == "stairs.down")
                && !roomPolys.contains { Geometry.contains($0, icon.position) || Geometry.distance(from: icon.position, toPolygon: $0) < 0.3 }
        }.count
        let counted = rooms.filter { !$0.isSection && !$0.isVoid }
        let total = counted.reduce(0.0) { $0 + area(of: $1) }
        let guessed = counted.filter(\.isApproximate)
        s.approximateRooms = guessed.map { $0.name.isEmpty ? $0.kind.planLabel : $0.name }
        s.guessedShare = total > 0 ? guessed.reduce(0.0) { $0 + area(of: $1) } / total : 0
        let biggestGuess = guessed.map { area(of: $0) }.max() ?? 0
        s.openEnds = openEnds.count
        var why: [String] = []
        if isAppleWalls {
            // Apple's own lines, nothing guessed (PlanMode.appleWalls): open space and walls at an angle are how the
            // scanner returned them. It asks for a rescan when no room closed at all, or when much of it is open.
            if counted.isEmpty && drawnWallLength >= 8 {
                why.append("no room is closed by the scanned walls")
            } else if s.openEnds >= 8 {
                why.append("parts of it are missing")
            }
            if s.fakeRooms > 0 { why.append("a room is made of crossed walls") }
            s.reasons = why
        } else {
            if s.crossingWalls > 0 { why.append("walls cross each other") }
            if s.fakeRooms > 0 { why.append("a room is made of crossed walls") }
            if s.angledWalls >= 2 { why.append("walls are at odd angles") }
            if s.looseStairs > 0 { why.append("the stairs aren't joined to the plan") }
            if s.guessedShare >= 0.25 || biggestGuess > 20 { why.append("too much of it is guessed") }
            if s.openEnds >= 4 || (counted.isEmpty && drawnWallLength >= 8) { why.append("parts of it are missing") }
            s.reasons = why
        }
        var points = 100.0
        points -= Double(min(s.angledWalls, 4)) * 8
        points -= Double(min(s.crossingWalls, 3)) * 12
        points -= Double(min(s.fakeRooms, 2)) * 15
        points -= Double(min(s.looseStairs, 2)) * 10
        points -= s.guessedShare * 40
        points -= Double(min(s.openEnds, 6)) * 4
        s.points = max(0, min(100, Int(points.rounded())))
        if s.fails { s.points = min(s.points, 60) }
        return s
    }

    /// The level scanned badly and nobody chose to use it anyway.
    public var needsRescan: Bool { scanAccepted != true && scanScore.fails }
}

extension Project {
    /// Levels that scanned badly and haven't been accepted: never shown as ready. Only for plans made from a scan.
    public var levelsToRescan: [Floor] {
        guard scanDiagnostic != nil, !isSample, !isPractice else { return [] }
        return floors.filter { !$0.walls.isEmpty && $0.needsRescan }
    }

    /// The scan-quality blocker for each level to rescan.
    var rescanIssues: [PlanIssue] {
        levelsToRescan.map { f in
            PlanIssue(kind: .poorScan, severity: .blocker, floorID: f.id, location: f.middle,
                      text: "\(f.name) did not scan well", fixes: [.keepScanning, .showMe])
        }
    }

    /// The plan ring: never 100% (or near it) while a level must be rescanned.
    public var planPercent: Int {
        let rooms = floors.reduce(0) { $0 + $1.rooms.count }
        let percent = ProgressPercent.plan(rooms: rooms, openQuestions: qualityIssues.count)
        return levelsToRescan.isEmpty ? percent : min(percent, 40)
    }

    /// "Use it anyway": the level is handed over as it is.
    public mutating func acceptScan(of floorID: UUID) {
        guard let i = floors.firstIndex(where: { $0.id == floorID }) else { return }
        floors[i].scanAccepted = true
    }
}

/// The words for a level that scanned badly.
public enum RescanText {
    public static let title = "This floor did not scan well"
    public static func button(_ floor: Floor) -> String { "Rescan the \(floor.name.lowercased())" }
    public static let useAnyway = "Use it anyway"
    public static func detail(_ score: FloorScanScore) -> String {
        guard let first = score.reasons.first else { return "" }
        return first.prefix(1).uppercased() + first.dropFirst() + "."
    }
    /// "Rescan Bed 1 (30 s)".
    public static func room(_ name: String) -> String { "Rescan \(name) (30 s)" }
}

// MARK: - Tall cupboards scanned as a wall

/// Tall built-in cupboards along a wall often come back from the scanner as a wall of their own (the cupboard
/// fronts). Such a "wall" lies on a face of a storage object the scanner also saw, about as long and as tall as
/// it. It is never drawn as a wall: where the real wall behind was scanned too the front goes, otherwise the
/// wall moves back to the cupboard's back face; the cupboard is drawn as built-in joinery.
public enum StorageWalls {
    public struct Finding: Sendable {
        /// Walls (indices into the list given) that are cupboard fronts and go.
        public var drop = Set<Int>()
        /// Walls that are cupboard fronts with no wall seen behind: moved to the cupboard's back face.
        public var moveBack: [Int: Point2] = [:]
        /// Storage objects (indices into the list given) that are those cupboards: always drawn as built-ins.
        public var cupboards = Set<Int>()
        public var isEmpty: Bool { drop.isEmpty && moveBack.isEmpty }
    }

    public static func find(walls: [ScanSurface], objects: [ScanObject], usualHeight: Double) -> Finding {
        var out = Finding()
        for (k, o) in objects.enumerated() where o.category == "storage" {
            guard let h = o.height, h >= 1.5, o.width >= 0.5 else { continue }
            let ax = Point2(cos(o.rotation), sin(o.rotation)), ay = Point2(-sin(o.rotation), cos(o.rotation))
            // Walls on either face, along the cupboard, about as long and as tall as it.
            var front: [(index: Int, side: Double)] = []
            for (i, w) in walls.enumerated() where !w.glass && w.kind == .wall {
                guard abs(w.axis.cross(ax)) < 0.18 else { continue }
                let d = w.center - o.center
                let across = d.dot(ay)
                guard abs(abs(across) - o.depth / 2) <= 0.15 else { continue }
                guard w.width <= o.width + 0.4, abs(d.dot(ax)) + w.width / 2 <= o.width / 2 + 0.3 else { continue }
                guard abs(w.height - h) <= 0.3 else { continue }
                front.append((i, across >= 0 ? 1 : -1))
            }
            guard !front.isEmpty else { continue }
            // Both faces matched (a cupboard that fills an alcove): the side with less wall, then the lower one, is the front.
            var side = front[0].side
            let sides = Set(front.map(\.side))
            if sides.count > 1 {
                func width(_ s: Double) -> Double { front.filter { $0.side == s }.reduce(0.0) { $0 + walls[$1.index].width } }
                func tallest(_ s: Double) -> Double { front.filter { $0.side == s }.map { walls[$0.index].height }.max() ?? 0 }
                if abs(width(1) - width(-1)) > 0.1 {
                    side = width(1) < width(-1) ? 1 : -1
                } else {
                    side = tallest(1) <= tallest(-1) ? 1 : -1
                }
            }
            for hit in front where hit.side == side {
                let w = walls[hit.index]
                let across = (w.center - o.center).dot(ay)
                // The real wall behind: another wall on the far face, running past the cupboard.
                let behind = walls.enumerated().contains { j, b in
                    j != hit.index && b.kind == .wall && abs(b.axis.cross(ax)) < 0.18
                        && abs((b.center - o.center).dot(ay) + across) <= 0.25
                        && abs((b.center - o.center).dot(ax)) <= b.width / 2 + 0.1
                }
                if behind {
                    out.drop.insert(hit.index)
                } else if w.height < usualHeight - 0.25 {
                    // Stops short of the ceiling: the cupboard tops, not a wall. The real wall is behind them.
                    out.moveBack[hit.index] = w.center - ay * (2 * across)
                } else {
                    continue
                }
                out.cupboards.insert(k)
            }
        }
        return out
    }
}

/// Tall kitchen cupboards RoomPlan reported as a wall with no storage object to go by (8 Short St: the
/// floor-to-ceiling cupboards beside the fridge came back as the room's wall, 0.4 m in front of the real one).
/// Two narrow shapes, in a kitchen only (a cooktop, oven, fridge or dishwasher within 2.5 m, or RoomPlan's
/// "kitchen" label within 5 m), on a wall with no door or window in it:
/// - **in front of a wall**: a short wall (0.6–4 m) standing 0.25–0.7 m in front of a longer wall that runs
///   along it, joined to nothing at either end: the cupboard fronts. It goes.
/// - **a step in the kitchen wall**: a wall (1–3 m) from a corner to a step of 0.25–0.7 m back to the wall the
///   kitchen runs along, with a fridge, oven, cooktop, dishwasher or base cupboard standing against that wall
///   right beside the step: the cupboards stand in front of the wall's line. The face goes back onto that line
///   (the step goes, the corner wall reaches it).
/// Either way the cupboards are drawn as built-in joinery in the strip they fill.
public enum TallCupboardWalls {
    public struct Finding: Sendable {
        /// Walls (indices into the list given) that go.
        public var drop = Set<Int>()
        /// Walls moved: index to (new centre, new width).
        public var move: [Int: (center: Point2, width: Double)] = [:]
        /// The cupboards, as storage objects to draw.
        public var cupboards: [ScanObject] = []
        public var isEmpty: Bool { cupboards.isEmpty }
    }

    static let fittings: Set<String> = ["stove", "oven", "refrigerator", "dishwasher"]

    public static func find(walls: [ScanSurface], openings: [ScanSurface], objects: [ScanObject],
                            sections: [ScanSectionMark]) -> Finding {
        var out = Finding()
        func inKitchen(_ p: Point2) -> Bool {
            if objects.contains(where: { fittings.contains($0.category) && $0.center.distance(to: p) <= 2.5 }) { return true }
            guard let near = sections.min(by: { $0.center.distance(to: p) < $1.center.distance(to: p) }) else { return false }
            return near.label == "kitchen" && near.center.distance(to: p) <= 5
        }
        func parallel(_ u: ScanSurface, _ v: ScanSurface) -> Bool { abs(u.axis.cross(v.axis)) < 0.14 }
        func square(_ u: ScanSurface, _ v: ScanSurface) -> Bool { abs(u.axis.dot(v.axis)) < 0.14 }
        // Wall ends (or a wall's side) within `reach` of `p`, other than the walls in `except`.
        func touching(_ p: Point2, except: Set<Int>, reach: Double = 0.25) -> [Int] {
            walls.indices.filter { j in
                guard !except.contains(j) else { return false }
                let w = walls[j]
                let t = (p - w.center).dot(w.axis)
                let q = w.center + w.axis * max(-w.width / 2, min(w.width / 2, t))
                return q.distance(to: p) <= reach
            }
        }
        func pierced(_ w: ScanSurface) -> Bool {
            openings.contains { o in
                let d = o.center - w.center
                return abs(o.axis.cross(w.axis)) < 0.26 && abs(d.cross(w.axis)) < 0.3 && abs(d.dot(w.axis)) < w.width / 2
            }
        }
        var used = Set<Int>()
        for (i, w) in walls.enumerated() where w.kind == .wall && !w.glass && w.userLabel == nil && !used.contains(i) {
            guard w.width >= 0.6, w.width <= 4, w.height >= 1.8, !pierced(w), inKitchen(w.center) else { continue }
            let n = w.axis.perpendicular
            // In front of a longer wall, joined to nothing.
            let behind = walls.indices.first { j in
                guard j != i, walls[j].kind == .wall, !walls[j].glass, parallel(w, walls[j]), walls[j].width >= w.width else { return false }
                let d = (walls[j].center - w.center).dot(n)
                guard abs(d) >= 0.25, abs(d) <= 0.7 else { return false }
                let t = (w.center - walls[j].center).dot(walls[j].axis)
                return abs(t) + w.width / 2 <= walls[j].width / 2 + 0.1
            }
            if let j = behind, touching(w.a, except: [i]).isEmpty, touching(w.b, except: [i]).isEmpty {
                let d = (walls[j].center - w.center).dot(n)
                out.drop.insert(i)
                used.insert(i)
                out.cupboards.append(cupboard(w, toward: n * (d >= 0 ? 1 : -1), depth: abs(d)))
                continue
            }
            // A step back to the kitchen wall at one end, a corner at the other.
            guard w.width >= 1, w.width <= 3 else { continue }
            for (end, other) in [(w.b, w.a), (w.a, w.b)] {
                let away = (end - other).normalized
                let steps = touching(end, except: [i]).filter { j in
                    walls[j].kind == .wall && square(w, walls[j]) && walls[j].width >= 0.25 && walls[j].width <= 0.75
                }
                var found = false
                for k in steps {
                    let step = walls[k]
                    // The step's far end, and the kitchen wall running on from it, away from this wall.
                    let far = step.a.distance(to: end) > step.b.distance(to: end) ? step.a : step.b
                    let depth = (far - end).dot(n)
                    guard abs(depth) >= 0.25, abs(depth) <= 0.7 else { continue }
                    let back = n * (depth >= 0 ? 1 : -1)
                    let runs = touching(far, except: [i, k]).filter { j in
                        guard walls[j].kind == .wall, parallel(w, walls[j]), walls[j].width >= 1 else { return false }
                        return (walls[j].center - far).dot(away) > 0
                    }
                    guard let r = runs.first else { continue }
                    // Something of the kitchen's against that wall, right beside the step.
                    let fitted = objects.contains { o in
                        guard fittings.contains(o.category) || (o.category == "storage" && (o.height ?? 0) >= 0.7) else { return false }
                        let along = (o.center - end).dot(away)
                        let off = (o.center - far).dot(-back)
                        return along >= 0 && along <= 1.2 && off >= 0 && off <= 0.9
                    }
                    guard fitted else { continue }
                    // A corner at the other end: a wall square to this one.
                    let corners = touching(other, except: [i, k]).filter { square(w, walls[$0]) }
                    guard let c = corners.first else { continue }
                    out.cupboards.append(cupboard(w, toward: back, depth: abs(depth)))
                    out.move[i] = (w.center + back * abs(depth), w.width)
                    out.drop.insert(k)
                    // The corner wall reaches the wall's line, when it ends at the corner.
                    let cw = walls[c]
                    let cornerEnd = cw.a.distance(to: other) < cw.b.distance(to: other) ? cw.a : cw.b
                    if cornerEnd.distance(to: other) <= 0.25, (cw.center - cornerEnd).dot(back) < 0 {
                        let grow = abs(depth)
                        out.move[c] = (cw.center + back * (grow / 2), cw.width + grow)
                        used.insert(c)
                    }
                    used.formUnion([i, k, r])
                    found = true
                    break
                }
                if found { break }
            }
        }
        return out
    }

    /// The cupboards in the strip from the face `w` back by `depth` along `toward`.
    static func cupboard(_ w: ScanSurface, toward: Point2, depth: Double) -> ScanObject {
        var o = ScanObject(category: "storage", center: w.center + toward * (depth / 2), rotation: atan2(w.axis.y, w.axis.x),
                           width: w.width, depth: depth, story: w.story)
        o.height = w.height
        o.centerY = w.centerY
        o.confidence = w.confidence
        o.subtype = "cabinet"
        return o
    }
}

// MARK: - Rescanning a level or a room

extension Floor {
    /// "Rescan the first floor": this level becomes the newly scanned one, turned by `angle` about its middle and
    /// moved by `offset`. Its id, name, level number and building stay, so every other level is untouched.
    public mutating func replaceWithRescan(_ piece: Floor, angle: Double, offset: Point2) {
        var fresh = Floor(id: id, name: name, level: level)
        fresh.building = building
        fresh.sheetOffset = sheetOffset
        _ = fresh.merge(piece, angle: angle, offset: offset)
        fresh.completePlan()
        fresh.repairScan()
        self = fresh
    }

    /// "Rescan Bed 1 (30 s)": the walls the app guessed for this room go, the room is taken off, and the room
    /// just scanned is added in its place, so the walls scanned now close it.
    public mutating func rescanRoom(_ roomID: UUID, with piece: Floor, angle: Double, offset: Point2) {
        if let room = rooms.first(where: { $0.id == roomID }) {
            let guessed = Set(walls(of: room).filter { $0.isAssumed && !$0.isDivider }.map(\.id))
            walls.removeAll { guessed.contains($0.id) }
            openings.removeAll { guessed.contains($0.wallID) }
            rooms.removeAll { $0.id == roomID }
            pruneVertices()
        }
        _ = merge(piece, angle: angle, offset: offset)
        completePlan()
    }
}
