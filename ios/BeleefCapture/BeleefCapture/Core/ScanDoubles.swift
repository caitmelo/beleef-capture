import Foundation

// The same room walked twice (out to the yard and back in, or a second pass to be sure) gives the
// same table, door and wall twice. Each is kept once, the one the scanner was surest of. Walls and
// doors the scanner was unsure of and that make no sense where they stand are left out, and an
// outdoor area or a line drawn while outside is settled without asking.

public enum ScanDoubles {
    /// Two things of the same kind with middles closer than this are one thing.
    public static let sameSpot = 0.4
    /// Two footprints sharing this much (intersection over union) are one thing.
    public static let sameShare = 0.4
    /// Two walls running along each other no further apart than this are one wall.
    public static let wallGap = 0.15
    /// Two doors on one wall closer than this are one door scanned twice.
    public static let doorGap = 0.5

    /// RoomPlan's confidence ("high" or {"high": {}}): 0 low, 1 medium, 2 high; nil when not given.
    public static func confidence(_ value: Any?) -> Int? {
        var word = ""
        if let s = value as? String { word = s }
        if let d = value as? [String: Any], let k = d.keys.first { word = k }
        switch word.lowercased() {
        case "low": return 0
        case "medium": return 1
        case "high": return 2
        default: return nil
        }
    }

    /// Takes out doubles and lone low-confidence walls. Returns lines for the scan's notes.
    @discardableResult
    public static func clean(_ scan: inout ScanData) -> [String] {
        var notes: [String] = []
        let before = scan.objects.count
        scan.objects = objects(scan.objects)
        let items = before - scan.objects.count
        if items > 0 { notes.append("\(items) item\(items == 1 ? "" : "s") scanned twice kept once") }
        // A built-in seen twice, or in two halves along one wall, is one built-in.
        let units = scan.objects.count
        scan.objects = joinBuiltIns(scan.objects)
        let joined = units - scan.objects.count
        if joined > 0 { notes.append("\(joined) built-in\(joined == 1 ? "" : "s") seen twice along a wall joined into one") }

        let wallIndices = scan.surfaces.indices.filter { scan.surfaces[$0].kind == .wall }
        let walls = wallIndices.map { scan.surfaces[$0] }
        let phantom = phantomWalls(walls)
        var drop = Set(phantom.map { wallIndices[$0] })
        let kept = walls.enumerated().filter { !phantom.contains($0.offset) }.map(\.element)
        let gone = phantom.map { walls[$0] }
        // A low-confidence door or window held only by a wall that went goes with it.
        for i in scan.surfaces.indices where scan.surfaces[i].kind != .wall && scan.surfaces[i].confidence == 0 {
            let s = scan.surfaces[i]
            if gone.contains(where: { holds($0, s) }), !kept.contains(where: { holds($0, s) }) { drop.insert(i) }
        }
        // Doors and windows scanned twice.
        let others = scan.surfaces.indices.filter { scan.surfaces[$0].kind != .wall && !drop.contains($0) }
        let keepOpenings = Set(openingIndices(others.map { scan.surfaces[$0] }).map { others[$0] })
        var twice = 0
        for i in others where !keepOpenings.contains(i) {
            drop.insert(i)
            twice += 1
        }
        if twice > 0 { notes.append("\(twice) door\(twice == 1 ? "" : "s") or window\(twice == 1 ? "" : "s") scanned twice kept once") }
        if !phantom.isEmpty { notes.append("\(phantom.count) lone wall\(phantom.count == 1 ? "" : "s") the scanner was unsure of left out") }
        if !drop.isEmpty {
            scan.surfaces = scan.surfaces.enumerated().filter { !drop.contains($0.offset) }.map(\.element)
        }
        return notes
    }

    static func holds(_ wall: ScanSurface, _ s: ScanSurface) -> Bool {
        guard abs(wall.axis.cross(s.axis)) < 0.26 else { return false }
        let d = s.center - wall.center
        return abs(d.cross(wall.axis)) < 0.4 && abs(d.dot(wall.axis)) <= wall.width / 2 + 0.2
    }

    // MARK: Objects

    /// Each object once: of two of the same kind in the same place, the surer one (then the bigger) stays.
    public static func objects(_ list: [ScanObject]) -> [ScanObject] {
        let order = list.indices.sorted { a, b in
            let ca = list[a].confidence ?? 1, cb = list[b].confidence ?? 1
            if ca != cb { return ca > cb }
            let sa = list[a].width * list[a].depth, sb = list[b].width * list[b].depth
            if sa != sb { return sa > sb }
            return a < b
        }
        var kept: [Int] = []
        for i in order where !kept.contains(where: { sameObject(list[$0], list[i]) }) { kept.append(i) }
        return kept.sorted().map { list[$0] }
    }

    public static func sameObject(_ a: ScanObject, _ b: ScanObject) -> Bool {
        guard a.story == b.story, a.category.lowercased() == b.category.lowercased(), a.tag == b.tag else { return false }
        // Small things (chairs) stand close together: their middles must be closer still.
        let smallest = min(min(a.width, a.depth), min(b.width, b.depth))
        let reach = min(sameSpot, max(0.15, 0.6 * smallest))
        if a.center.distance(to: b.center) < reach { return true }
        return footprintShare(a, b) >= sameShare
    }

    /// Intersection over union of two footprints.
    public static func footprintShare(_ a: ScanObject, _ b: ScanObject) -> Double {
        let sa = max(a.width * a.depth, 1e-6), sb = max(b.width * b.depth, 1e-6)
        let shared = PlanBuilder.overlapShare(a, b) * min(sa, sb)
        return shared / max(sa + sb - shared, 1e-6)
    }

    // MARK: Doors and windows

    /// Doors, windows and openings, each once: the positions in `list` of those kept, in order.
    static func openingIndices(_ list: [ScanSurface]) -> [Int] {
        let order = list.indices.sorted { a, b in
            let ca = list[a].confidence ?? 1, cb = list[b].confidence ?? 1
            if ca != cb { return ca > cb }
            if list[a].width != list[b].width { return list[a].width > list[b].width }
            return a < b
        }
        var kept: [Int] = []
        for i in order where !kept.contains(where: { sameOpening(list[$0], list[i]) }) { kept.append(i) }
        return kept.sorted()
    }

    public static func openings(_ list: [ScanSurface]) -> [ScanSurface] {
        openingIndices(list).map { list[$0] }
    }

    public static func sameOpening(_ p: ScanSurface, _ q: ScanSurface) -> Bool {
        guard p.kind == q.kind, p.kind != .wall, p.story == q.story, abs(p.axis.cross(q.axis)) < 0.26 else { return false }
        let d = q.center - p.center
        guard abs(d.cross(p.axis)) < 0.3 else { return false }
        if p.center.distance(to: q.center) < sameSpot { return true }
        let along = d.dot(p.axis)
        let lo = max(-p.width / 2, along - q.width / 2), hi = min(p.width / 2, along + q.width / 2)
        let shared = max(0, hi - lo)
        return shared / max(p.width + q.width - shared, 1e-6) >= sameShare
    }

    // MARK: Walls

    /// Walls running along each other within 15 cm, overlapping for most of the shorter one, become one
    /// wall covering both, down their middle.
    public static func mergeWalls(_ list: [ScanSurface]) -> [ScanSurface] {
        let order = list.indices.sorted { a, b in
            list[a].width != list[b].width ? list[a].width > list[b].width : a < b
        }
        var out: [ScanSurface] = []
        var weight: [Double] = []
        for i in order {
            let w = list[i]
            if let k = out.indices.first(where: { sameWall(out[$0], w) }) {
                out[k] = merged(out[k], w, weight: weight[k])
                weight[k] += w.width
            } else {
                out.append(w)
                weight.append(w.width)
            }
        }
        return out
    }

    public static func sameWall(_ p: ScanSurface, _ q: ScanSurface) -> Bool {
        guard p.kind == .wall, q.kind == .wall, p.story == q.story, p.glass == q.glass else { return false }
        guard abs(p.axis.cross(q.axis)) < 0.1 else { return false }
        let n = p.axis.perpendicular
        guard abs((q.a - p.center).dot(n)) <= wallGap, abs((q.b - p.center).dot(n)) <= wallGap else { return false }
        let ta = (q.a - p.center).dot(p.axis), tb = (q.b - p.center).dot(p.axis)
        let lo = max(-p.width / 2, min(ta, tb)), hi = min(p.width / 2, max(ta, tb))
        return hi - lo >= 0.6 * min(p.width, q.width)
    }

    static func merged(_ p: ScanSurface, _ q: ScanSurface, weight: Double) -> ScanSurface {
        let n = p.axis.perpendicular
        let ta = (q.a - p.center).dot(p.axis), tb = (q.b - p.center).dot(p.axis)
        let lo = min(-p.width / 2, min(ta, tb)), hi = max(p.width / 2, max(ta, tb))
        let shift = (q.center - p.center).dot(n) * q.width / max(weight + q.width, 1e-6)
        var out = p
        out.center = p.center + p.axis * ((lo + hi) / 2) + n * shift
        out.width = hi - lo
        if q.height > p.height {
            out.height = q.height
            out.centerY = q.centerY
        }
        out.confidence = [p.confidence, q.confidence].compactMap { $0 }.max()
        return out
    }

    /// Low-confidence walls standing alone (no other wall within 50 cm of either end), or short
    /// (under a metre) with a loose end. Glass the user marked is never one. Returns their positions.
    public static func phantomWalls(_ walls: [ScanSurface]) -> Set<Int> {
        var drop = Set<Int>()
        for (i, w) in walls.enumerated() where w.kind == .wall && w.confidence == 0 && !w.glass {
            let others = walls.enumerated().filter { $0.offset != i && $0.element.story == w.story }.map(\.element)
            func reach(_ p: Point2) -> Double {
                others.map { Geometry.distance(from: p, toSegment: $0.a, $0.b) }.min() ?? .infinity
            }
            let ra = reach(w.a), rb = reach(w.b)
            let alone = ra > 0.5 && rb > 0.5
            let shortLoose = w.width < 1.0 && max(ra, rb) > 0.3
            if alone || shortLoose { drop.insert(i) }
        }
        return drop
    }
}

// MARK: - On the floor

extension Floor {
    /// The solid room at a point (the smallest), if any.
    func solidRoomID(at p: Point2) -> UUID? {
        rooms.filter { !$0.isSection && Geometry.contains(polygon(of: $0), p) }.min { area(of: $0) < area(of: $1) }?.id
    }

    /// After the scan's rooms are made: a low-confidence wall cutting a sliver off a room, or standing
    /// loose inside one with floor on both sides, is taken out; a low-confidence door with no room on
    /// either side, or the same room on both, goes; and two doors on one wall within 50 cm are one.
    mutating func dropPhantoms(lowWalls: Set<UUID>, openingConfidence: [UUID: Int]) {
        for id in lowWalls {
            guard let w = wall(id), !w.isDivider, !openings.contains(where: { $0.wallID == id }) else { continue }
            let beside = rooms(besideWall: id).filter { !$0.isSection }
            if beside.count == 2 {
                let thin = beside.contains { r in
                    let poly = polygon(of: r)
                    return Geometry.area(poly) < 1.2 || (Geometry.orientedExtents(poly)?.width ?? 1) < 0.5
                }
                if thin { deleteWall(id) }
                continue
            }
            guard case let (a, b)? = ends(of: w) else { continue }
            let loose = walls(touching: w.start).count == 1 || walls(touching: w.end).count == 1
            guard loose else { continue }
            let mid = (a + b) / 2, n = (b - a).normalized.perpendicular * 0.3
            guard let home = solidRoomID(at: mid + n), home == solidRoomID(at: mid - n) else { continue }
            if beside.count == 1, beside[0].id != home { continue }
            deleteWall(id)
        }
        var gone = Set<UUID>()
        for o in openings where o.kind != .window && openingConfidence[o.id] == 0 {
            guard let w = wall(o.wallID), let c = center(of: o), case let (a, b)? = ends(of: w) else { continue }
            let n = (b - a).normalized.perpendicular * 0.45
            let one = solidRoomID(at: c + n), two = solidRoomID(at: c - n)
            if (one == nil && two == nil) || (one != nil && one == two) { gone.insert(o.id) }
        }
        if !gone.isEmpty { openings.removeAll { gone.contains($0.id) } }
        removeDoubleOpenings(confidence: openingConfidence)
    }

    /// Two doors on one wall within 50 cm of each other, or two windows mostly over each other: the
    /// surer one (then the wider) stays. Returns how many went.
    @discardableResult
    public mutating func removeDoubleOpenings(confidence: [UUID: Int] = [:]) -> Int {
        let doorKinds: Set<OpeningKind> = [.door, .doubleDoor, .slidingDoor]
        var gone = Set<UUID>()
        func rank(_ o: Opening) -> (Int, Double) { (confidence[o.id] ?? 1, o.width) }
        for i in openings.indices {
            for j in openings.indices where j > i {
                let p = openings[i], q = openings[j]
                guard p.wallID == q.wallID, !gone.contains(p.id), !gone.contains(q.id) else { continue }
                let bothDoors = doorKinds.contains(p.kind) && doorKinds.contains(q.kind)
                let bothWindows = p.kind == .window && q.kind == .window
                guard bothDoors || bothWindows else { continue }
                let apart = abs(p.offset - q.offset)
                if bothDoors {
                    guard apart - (p.width + q.width) / 2 < ScanDoubles.doorGap else { continue }
                } else {
                    let shared = max(0, (p.width + q.width) / 2 - apart)
                    let union = p.width + q.width - min(shared, min(p.width, q.width))
                    guard min(shared, min(p.width, q.width)) / max(union, 1e-6) >= ScanDoubles.sameShare else { continue }
                }
                let rp = rank(p), rq = rank(q)
                let keepP = rp.0 != rq.0 ? rp.0 > rq.0 : rp.1 >= rq.1
                gone.insert(keepP ? q.id : p.id)
            }
        }
        if !gone.isEmpty { openings.removeAll { gone.contains($0.id) } }
        return gone.count
    }

    /// The same fitting or piece of furniture drawn twice over itself: the bigger stays. A robe and a
    /// cupboard in one spot are one built-in (the scan's and the video's, or two passes). Items placed
    /// by hand are never taken out. Returns how many went.
    @discardableResult
    public mutating func removeDoubleItems() -> Int {
        let items = icons.filter { !$0.isShape }
        func asObject(_ i: PlacedIcon) -> ScanObject {
            let kind = FixtureSymbols.isBuiltIn(i.symbol) ? "built-in" : i.symbol
            return ScanObject(category: kind, center: i.position, rotation: i.rotation, width: i.width, depth: i.depth, story: 0)
        }
        let order = items.indices.sorted { a, b in
            let pa = items[a].isByUser ? 1 : 0, pb = items[b].isByUser ? 1 : 0
            if pa != pb { return pa > pb }
            let ca = items[a].confidence ?? 1, cb = items[b].confidence ?? 1
            if ca != cb { return ca > cb }
            return items[a].width * items[a].depth > items[b].width * items[b].depth
        }
        var kept: [Int] = []
        var gone = Set<UUID>()
        for i in order {
            let twin = kept.contains { ScanDoubles.sameObject(asObject(items[$0]), asObject(items[i])) }
            if twin, !items[i].isByUser { gone.insert(items[i].id) } else { kept.append(i) }
        }
        if !gone.isEmpty { icons.removeAll { gone.contains($0.id) } }
        return gone.count
    }

    // MARK: Outdoor areas

    static let outdoorWords = ["yard", "garden", "lawn", "court", "porch", "verand", "terrace", "patio", "deck",
                               "balcon", "alfresco", "driveway", "outdoor", "outside", "grass", "pool"]

    public static func soundsOutdoor(_ name: String) -> Bool {
        let n = name.lowercased()
        return outdoorWords.contains { n.contains($0) }
    }

    /// Rooms that count as the inside of the house.
    var houseRooms: [Room] {
        rooms.filter { !$0.isSection && !$0.isVoid && !$0.kind.isExternal && !Floor.soundsOutdoor($0.name) }
    }

    /// A yard, garden or other outdoor area lying over the house is redrawn as an outdoor area beside
    /// it: the strip on the side where most of it lies, along the house, no deeper than it reached.
    /// Nothing is asked. Returns what was done.
    @discardableResult
    public mutating func settleOutdoorPieces() -> [String] {
        let house = houseRooms.map { polygon(of: $0) }.filter { $0.count >= 3 }
        guard !house.isEmpty else { return [] }
        let all = house.flatMap { $0 }
        let hb = PlanQuality.Box(all)
        var done: [String] = []
        for room in rooms where !room.isVoid && !room.isHiddenOnPlan {
            let outdoor = room.isOutdoorArea || (room.kind.isExternal && room.kind != .garage) || Floor.soundsOutdoor(room.name)
            guard outdoor else { continue }
            // A balcony or deck scanned with its own walls is measured where it stands: never redrawn.
            let raised = room.kind == .balcony || room.kind == .deck
            if raised, !room.isSection { continue }
            let poly = polygon(of: room)
            guard poly.count >= 3 else { continue }
            let box = PlanQuality.Box(poly)
            let step = max(0.2, ((box.maxX - box.minX) * (box.maxY - box.minY) / 2500).squareRoot())
            var inHouse = 0
            var out: [Point2] = []
            var y = box.minY + step / 2
            while y < box.maxY {
                var x = box.minX + step / 2
                while x < box.maxX {
                    let p = Point2(x, y)
                    if Geometry.contains(poly, p) {
                        if house.contains(where: { Geometry.contains($0, p) }) { inHouse += 1 } else { out.append(p) }
                    }
                    x += step
                }
                y += step
            }
            guard Double(inHouse) * step * step >= 1.0, !out.isEmpty else { continue }
            let c = out.reduce(Point2.zero, +) / Double(out.count)
            let ob = PlanQuality.Box(out)
            let deepest = 12.0
            let sides: [(Double, Int)] = [(hb.minX - c.x, 0), (c.x - hb.maxX, 1), (hb.minY - c.y, 2), (c.y - hb.maxY, 3)]
            guard let side = sides.max(by: { $0.0 < $1.0 }), side.0 > 0 else { continue }
            var lo = Point2(0, 0), hi = Point2(0, 0)
            switch side.1 {
            case 0:
                lo = Point2(max(ob.minX - step / 2, hb.minX - deepest), max(box.minY, hb.minY))
                hi = Point2(hb.minX, min(box.maxY, hb.maxY))
            case 1:
                lo = Point2(hb.maxX, max(box.minY, hb.minY))
                hi = Point2(min(ob.maxX + step / 2, hb.maxX + deepest), min(box.maxY, hb.maxY))
            case 2:
                lo = Point2(max(box.minX, hb.minX), max(ob.minY - step / 2, hb.minY - deepest))
                hi = Point2(min(box.maxX, hb.maxX), hb.minY)
            default:
                lo = Point2(max(box.minX, hb.minX), hb.maxY)
                hi = Point2(min(box.maxX, hb.maxX), min(ob.maxY + step / 2, hb.maxY + deepest))
            }
            guard hi.x - lo.x >= 1.0, hi.y - lo.y >= 1.0 else { continue }
            // A balcony or deck is never shrunk to a scrap: the strip keeps at least half of what lay outside.
            if raised, (hi.x - lo.x) * (hi.y - lo.y) < 0.5 * Double(out.count) * step * step { continue }
            let corners = [lo, Point2(hi.x, lo.y), hi, Point2(lo.x, hi.y)].map { Vertex(position: $0) }
            guard let k = rooms.firstIndex(where: { $0.id == room.id }) else { continue }
            let oldEdges = room.isSection ? [] : walls(of: room).filter(\.isAssumed).map(\.id)
            vertices.append(contentsOf: corners)
            rooms[k].vertexIDs = corners.map(\.id)
            rooms[k].isSection = true
            rooms[k].outdoorArea = true
            if !(rooms[k].kind.isExternal && rooms[k].kind != .garage) { rooms[k].kind = .patio }
            rooms[k].showSize = true
            rooms[k].labelOffset = .zero
            rooms[k].typedSize = nil
            rooms[k].approximate = nil
            // Guessed walls that only closed the old outline are not walls of the house.
            for id in oldEdges where rooms(besideWall: id).filter({ !$0.isSection }).isEmpty {
                walls.removeAll { $0.id == id }
                openings.removeAll { $0.wallID == id }
            }
            pruneVertices()
            let name = room.name.isEmpty ? "The outdoor area" : room.name
            done.append("\(name) drawn as an outdoor area beside the house")
        }
        return done
    }

    /// Lines hanging off the house into the open, bounding no room (a fence or a wall of the house
    /// seen from the yard): peeled off from their loose end, as long as they stay clear of every room.
    /// Only lines that reach out past the house start a peel. Returns how many walls went.
    @discardableResult
    public mutating func removeOutsideSpurs() -> Int {
        let house = houseRooms.map { polygon(of: $0) }.filter { $0.count >= 3 }
        guard house.count >= 2 else { return 0 }
        let hb = PlanQuality.Box(house.flatMap { $0 })
        let before = self
        let total = drawnWallLength
        var removed = 0.0, count = 0
        var freed = Set<UUID>()
        var changed = true
        while changed {
            changed = false
            for w in walls where !w.isDivider {
                guard case let (a, b)? = ends(of: w) else { continue }
                let startLoose = walls(touching: w.start).count == 1, endLoose = walls(touching: w.end).count == 1
                guard startLoose || endLoose else { continue }
                guard !openings.contains(where: { $0.wallID == w.id }),
                      rooms(besideWall: w.id).filter({ !$0.isSection }).isEmpty else { continue }
                let mid = (a + b) / 2
                let nearRoom = house.contains { Geometry.contains($0, mid) || Geometry.distance(from: mid, toPolygon: $0) < 0.3 }
                if nearRoom { continue }
                let outside = mid.x < hb.minX - 0.3 || mid.x > hb.maxX + 0.3 || mid.y < hb.minY - 0.3 || mid.y > hb.maxY + 0.3
                let follows = (startLoose && freed.contains(w.start)) || (endLoose && freed.contains(w.end))
                guard outside || follows else { continue }
                removed += a.distance(to: b)
                count += 1
                freed.insert(w.start)
                freed.insert(w.end)
                walls.removeAll { $0.id == w.id }
                changed = true
                break
            }
        }
        guard count > 0 else { return 0 }
        if total > 0, removed > total * 0.25 {
            self = before
            return 0
        }
        pruneVertices()
        return count
    }

    /// Rooms of the house that reach outside its walls are redrawn from the walls they stand in, when
    /// that leaves every one of them in place. Returns true when it did.
    @discardableResult
    public mutating func fitRoomsReachingOutside() -> Bool {
        guard !PlanQuality.roomsReachingOutside(self).isEmpty else { return false }
        let before = self
        let solid = rooms.filter { !$0.isSection }.count
        syncRoomsToWalls()
        if rooms.filter({ !$0.isSection }).count < solid || PlanQuality.roomsReachingOutside(self).count >= PlanQuality.roomsReachingOutside(before).count {
            self = before
            return false
        }
        return true
    }
}

// MARK: Double walls

extension Floor {
    /// Two parallel walls closer than this with nothing between them are one wall drawn twice.
    public static let doubleWallGap = 0.45

    /// Rooms of the house for the double-wall rule: everything with a floor inside, outdoor areas left out.
    private var indoorRoomPolygons: (ids: Set<UUID>, polys: [[Point2]]) {
        let indoor = rooms.filter { r in
            !r.isVoid && !r.isHiddenOnPlan && !r.isOutdoorArea && !(r.kind.isExternal && r.kind != .garage) && !Floor.namedOutdoor(r.name)
        }
        return (Set(indoor.map(\.id)), indoor.map { polygon(of: $0) }.filter { $0.count >= 3 })
    }

    /// Two parallel walls this far apart are a corridor, never one wall drawn twice.
    public static let corridorGap = (from: 0.7, to: 1.6)

    /// True when another wall runs alongside `w`, a corridor's width away, for at least half of `w`'s length.
    func isCorridorSide(_ w: Wall) -> Bool {
        guard case let (a, b)? = ends(of: w) else { return false }
        let len = a.distance(to: b)
        guard len >= 0.5 else { return false }
        let u = (b - a) / len, n = u.perpendicular
        for v in walls where v.id != w.id && !v.isDivider {
            guard case let (p, q)? = ends(of: v) else { continue }
            let lv = p.distance(to: q)
            guard lv >= 0.5, abs(((q - p) / lv).cross(u)) < 0.1 else { continue }
            let gap = abs(((p - a).dot(n) + (q - a).dot(n)) / 2)
            guard gap >= Floor.corridorGap.from, gap <= Floor.corridorGap.to else { continue }
            let tp = (p - a).dot(u), tq = (q - a).dot(u)
            let shared = min(len, max(tp, tq)) - max(0, min(tp, tq))
            if shared >= 0.5 * len { return true }
        }
        return false
    }

    /// An outside wall seen twice (from inside and again from the yard) comes out as two thick walls
    /// 20–40 cm apart with nothing between them. A wall that bounds no room of the house, running
    /// alongside other walls within `doubleWallGap` for most (60%) of its length, with no room in
    /// the strip between, goes; its doors and windows move onto the wall beside it. Two walls with a
    /// room between them (a real passage or cupboard) always stay. Returns how many walls went.
    @discardableResult
    public mutating func mergeDoubleWalls() -> Int {
        let house = indoorRoomPolygons
        guard !house.polys.isEmpty else { return 0 }
        var removed = 0
        var changed = true
        while changed {
            changed = false
            for w in walls where !w.isDivider {
                guard rooms(besideWall: w.id).allSatisfy({ !house.ids.contains($0.id) }),
                      case let (a, b)? = ends(of: w) else { continue }
                let len = a.distance(to: b)
                guard len >= 0.3 else { continue }
                // One side of a corridor (another wall running along it 0.7–1.6 m away) is never a doubled wall.
                guard !isCorridorSide(w) else { continue }
                let u = (b - a) / len, n = u.perpendicular
                var spans: [(Double, Double)] = []
                var partners: [(id: UUID, from: Point2, along: Point2, length: Double)] = []
                var roomBetween = false
                for v in walls where v.id != w.id && !v.isDivider {
                    guard case let (p, q)? = ends(of: v) else { continue }
                    let lv = p.distance(to: q)
                    guard lv >= 0.1 else { continue }
                    let uv = (q - p) / lv
                    guard abs(uv.cross(u)) < 0.1 else { continue }
                    let dp = (p - a).dot(n), dq = (q - a).dot(n)
                    let gap = (dp + dq) / 2
                    guard abs(gap) > 0.02, abs(gap) <= Floor.doubleWallGap, abs(dp - dq) < 0.1 else { continue }
                    let tp = (p - a).dot(u), tq = (q - a).dot(u)
                    let t0 = max(0, min(tp, tq)), t1 = min(len, max(tp, tq))
                    guard t1 - t0 > 0.05 else { continue }
                    // Anything with a floor in the strip between the two makes them two real walls.
                    let steps = max(2, Int((t1 - t0) / 0.25))
                    for s in 0...steps {
                        let t = t0 + (t1 - t0) * Double(s) / Double(steps)
                        let mid = a + u * t + n * (gap / 2)
                        if house.polys.contains(where: { Geometry.contains($0, mid) }) { roomBetween = true }
                    }
                    if roomBetween { break }
                    spans.append((t0, t1))
                    partners.append((v.id, p, uv, lv))
                }
                guard !roomBetween, !partners.isEmpty else { continue }
                spans.sort { $0.0 < $1.0 }
                var covered = 0.0
                var run: (Double, Double)?
                for sp in spans {
                    if let r = run, sp.0 <= r.1 { run = (r.0, max(r.1, sp.1)) } else {
                        if let r = run { covered += r.1 - r.0 }
                        run = sp
                    }
                }
                if let r = run { covered += r.1 - r.0 }
                guard covered >= 0.6 * len else { continue }
                // Its doors and windows go onto the wall beside it, unless that wall already has one there.
                for o in openings where o.wallID == w.id {
                    let c = a + u * o.offset
                    for pt in partners {
                        let t = (c - pt.from).dot(pt.along)
                        guard t >= o.width / 2 - 0.05, t <= pt.length - o.width / 2 + 0.05 else { continue }
                        let taken = openings.contains { x in
                            x.wallID == pt.id && abs(x.offset - t) < (x.width + o.width) / 2
                        }
                        if !taken {
                            var moved = o
                            moved.id = UUID()
                            moved.wallID = pt.id
                            moved.offset = min(max(t, o.width / 2), max(o.width / 2, pt.length - o.width / 2))
                            openings.append(moved)
                        }
                        break
                    }
                }
                walls.removeAll { $0.id == w.id }
                openings.removeAll { $0.wallID == w.id }
                removed += 1
                changed = true
                break
            }
        }
        if removed > 0 { pruneVertices() }
        return removed
    }
}
