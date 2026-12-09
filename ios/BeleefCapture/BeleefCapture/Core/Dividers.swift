import Foundation

// Open-plan dividers. A divider is a wall the plan knows about but never prints: it splits one big
// space into Kitchen, Dining and Living for names and sizes, and the finished plan stays open.

/// What a group of fixtures says a space is used for.
public enum SpaceUse: String, Sendable, CaseIterable {
    case kitchen, dining, living

    public var kind: RoomKind {
        switch self {
        case .kitchen: return .kitchen
        case .dining: return .dining
        case .living: return .living
        }
    }

    public static func use(ofSymbol symbol: String) -> SpaceUse? {
        switch symbol {
        case "stove.fill", "oven.fill", "refrigerator.fill", "dishwasher.fill": return .kitchen
        case "table.furniture.fill": return .dining
        case "sofa.fill", "tv.fill", "fireplace.fill": return .living
        default: return nil
        }
    }

    /// The same, for a big room that may be open plan: a kitchen sink or island counts as kitchen
    /// fittings too, so a kitchen with only a sink and a bench is still found.
    public static func openPlanUse(ofSymbol symbol: String) -> SpaceUse? {
        switch symbol {
        case "sink.kitchen", "bench.island", "sink.fill": return .kitchen
        default: return use(ofSymbol: symbol)
        }
    }
}

extension Floor {
    public var dividers: [Wall] { walls.filter(\.isDivider) }

    /// What one item says its part of an open-plan space is used for. A table in front of a sofa
    /// with no chairs round it is the coffee table: part of the living area, not a dining table.
    public func openPlanUse(of icon: PlacedIcon) -> SpaceUse? {
        if icon.symbol == "table.furniture.fill", isCoffeeTable(icon) { return .living }
        return SpaceUse.openPlanUse(ofSymbol: icon.symbol)
    }

    func isCoffeeTable(_ table: PlacedIcon) -> Bool {
        let bySofa = icons.contains { $0.symbol == "sofa.fill" && $0.position.distance(to: table.position) < 1.8 }
        let chairs = icons.contains { $0.symbol == "chair.fill" && $0.position.distance(to: table.position) < max(1.0, max(table.width, table.depth) / 2 + 0.6) }
        return bySofa && !chairs
    }

    /// The room kind the fixtures inside a shape suggest, if they suggest one.
    public func guessedKind(inside poly: [Point2]) -> RoomKind? {
        var votes: [SpaceUse: Int] = [:]
        for icon in icons where Geometry.contains(poly, icon.position) {
            let said: SpaceUse? = icon.symbol == "table.furniture.fill" && isCoffeeTable(icon) ? .living : SpaceUse.use(ofSymbol: icon.symbol)
            if let u = said { votes[u, default: 0] += 1 }
        }
        // A cooktop or fridge decides it: tables turn up in kitchens, ovens don't turn up in lounges.
        if (votes[.kitchen] ?? 0) > 0 { return .kitchen }
        if let best = votes.max(by: { $0.value < $1.value }) { return best.key.kind }
        return nil
    }

    /// The corner on the room's edge nearest `p`: an existing corner if one is close, otherwise a new
    /// corner made by splitting the wall there.
    private mutating func cornerOnEdge(of roomID: UUID, near p: Point2) -> UUID? {
        guard let room = rooms.first(where: { $0.id == roomID }) else { return nil }
        let ids = room.vertexIDs
        var best: (wall: Wall, point: Point2, distance: Double)?
        for i in ids.indices {
            let u = ids[i], v = ids[(i + 1) % ids.count]
            guard let w = walls.first(where: { ($0.start == u && $0.end == v) || ($0.start == v && $0.end == u) }),
                  let a = point(w.start), let b = point(w.end) else { continue }
            let len = a.distance(to: b)
            guard len > 1e-6 else { continue }
            let t = min(max(Geometry.projectedOffset(of: p, onto: a, b), 0), len)
            let q = a + (b - a) / len * t
            let d = q.distance(to: p)
            if best == nil || d < best!.distance { best = (w, q, d) }
        }
        guard let hit = best, let a = point(hit.wall.start), let b = point(hit.wall.end) else { return nil }
        if hit.point.distance(to: a) < 0.15 { return hit.wall.start }
        if hit.point.distance(to: b) < 0.15 { return hit.wall.end }
        return splitWall(hit.wall.id, at: hit.point)
    }

    /// Splits a room in two along a line from near `p` to near `q` (each end snaps to the room's
    /// edge). Returns the divider and the two rooms, the first being the one that kept the old id.
    @discardableResult
    public mutating func splitRoom(_ roomID: UUID, from p: Point2, to q: Point2) -> (divider: UUID, rooms: [UUID])? {
        guard rooms.contains(where: { $0.id == roomID }) else { return nil }
        let before = self
        guard let a = cornerOnEdge(of: roomID, near: p), let b = cornerOnEdge(of: roomID, near: q), a != b,
              let ri = rooms.firstIndex(where: { $0.id == roomID }) else { self = before; return nil }
        let ids = rooms[ri].vertexIDs
        guard let i = ids.firstIndex(of: a), let j = ids.firstIndex(of: b) else { self = before; return nil }
        let lo = min(i, j), hi = max(i, j)
        let first = Array(ids[lo...hi])
        let second = Array(ids[hi...]) + Array(ids[...lo])
        // Next-door corners would make a sliver, not a room.
        guard first.count >= 3, second.count >= 3,
              !walls.contains(where: { ($0.start == a && $0.end == b) || ($0.start == b && $0.end == a) }) else {
            self = before
            return nil
        }
        let areaOne = Geometry.area(first.compactMap { point($0) }), areaTwo = Geometry.area(second.compactMap { point($0) })
        guard areaOne > 0.5, areaTwo > 0.5 else { self = before; return nil }

        var line = Wall(start: a, end: b, thickness: 0.02)
        line.isDivider = true
        walls.append(line)

        // The bigger part keeps the room (its id, name and any dragged label); the other is new.
        let old = rooms[ri]
        var kept = old
        kept.vertexIDs = areaOne >= areaTwo ? first : second
        kept.typedSize = nil
        kept.labelOffset = .zero
        var fresh = Room(name: "", kind: old.kind, vertexIDs: areaOne >= areaTwo ? second : first)
        fresh.showSize = true
        rooms[ri] = kept
        rooms.append(fresh)

        // Name each part from what is in it.
        let keptGuess = guessedKind(inside: polygon(of: kept)), freshGuess = guessedKind(inside: polygon(of: fresh))
        if let g = freshGuess, g != keptGuess ?? old.kind {
            setKind(g, of: fresh.id)
        } else if freshGuess == nil, let k = keptGuess {
            // Only the kept part says what it is: the new part takes the usual partner.
            setKind(k == .kitchen ? .dining : (k == .dining ? .living : .dining), of: fresh.id)
        } else if freshGuess == nil, keptGuess == nil {
            setKind(old.kind == .living ? .dining : (old.kind == .dining ? .living : old.kind), of: fresh.id)
        }
        if let k = keptGuess, k != old.kind, old.name.isEmpty || PlanNames.isAutomatic(old.name) { setKind(k, of: kept.id) }
        renumberRooms()
        refreshApproximate()
        return (line.id, [kept.id, fresh.id])
    }

    /// Sets a room's kind and lets the automatic name follow it.
    public mutating func setKind(_ kind: RoomKind, of roomID: UUID) {
        guard let i = rooms.firstIndex(where: { $0.id == roomID }) else { return }
        rooms[i].kind = kind
        if rooms[i].name.isEmpty || PlanNames.isAutomatic(rooms[i].name) { rooms[i].name = "" }
    }

    /// Where a straight line through `c` along `d` meets the room's edge on each side of `c`.
    public func chord(of room: Room, through c: Point2, along d: Point2) -> (Point2, Point2)? {
        let poly = polygon(of: room)
        guard poly.count >= 3, Geometry.contains(poly, c), d.length > 1e-9 else { return nil }
        let dir = d.normalized
        var ahead: Double?, behind: Double?
        for i in poly.indices {
            let a = poly[i], e = poly[(i + 1) % poly.count] - a
            let den = dir.cross(e)
            guard abs(den) > 1e-9 else { continue }
            let t = (a - c).cross(e) / den
            let s = (a - c).cross(dir) / den
            guard s >= -1e-6, s <= 1 + 1e-6 else { continue }
            if t > 1e-6, ahead == nil || t < ahead! { ahead = t }
            if t < -1e-6, behind == nil || t > behind! { behind = t }
        }
        guard let f = ahead, let b = behind else { return nil }
        return (c + dir * b, c + dir * f)
    }

    /// The direction a room is longest in.
    public func longAxis(of room: Room) -> Point2 {
        let poly = polygon(of: room)
        var best = Point2(1, 0), bestLen = -1.0
        for i in poly.indices {
            let e = poly[(i + 1) % poly.count] - poly[i]
            if e.length > bestLen { bestLen = e.length; best = e.normalized }
        }
        let us = poly.map { $0.dot(best) }, vs = poly.map { $0.dot(best.perpendicular) }
        let along = (us.max() ?? 0) - (us.min() ?? 0), across = (vs.max() ?? 0) - (vs.min() ?? 0)
        return along >= across ? best : best.perpendicular
    }

    /// Splits a room straight across its short side, at `c` or at its middle.
    @discardableResult
    public mutating func splitRoomAcross(_ roomID: UUID, at c: Point2? = nil) -> (divider: UUID, rooms: [UUID])? {
        guard let room = rooms.first(where: { $0.id == roomID }) else { return nil }
        let axis = longAxis(of: room)
        let poly = polygon(of: room)
        var centre = c ?? Geometry.centroid(poly)
        if !Geometry.contains(poly, centre) {
            // An L-shaped room's middle can fall outside it: use the middle of its long side instead.
            let us = poly.map { $0.dot(axis) }
            let mid = ((us.max() ?? 0) + (us.min() ?? 0)) / 2
            guard let inside = stride(from: -6.0, through: 6.0, by: 0.25)
                .map({ axis * mid + axis.perpendicular * (Geometry.centroid(poly).dot(axis.perpendicular) + $0) })
                .first(where: { Geometry.contains(poly, $0) }) else { return nil }
            centre = inside
        }
        guard let ends = chord(of: room, through: centre, along: axis.perpendicular) else { return nil }
        return splitRoom(roomID, from: ends.0, to: ends.1)
    }

    /// Splits a room into `count` parts along its length and names them in order, if names are given.
    /// Returns the rooms in order along the room.
    @discardableResult
    public mutating func splitRoom(_ roomID: UUID, into count: Int, names: [String] = []) -> [UUID] {
        guard count >= 2, count <= 4, let room = rooms.first(where: { $0.id == roomID }) else { return [] }
        let axis = longAxis(of: room)
        let poly = polygon(of: room)
        let us = poly.map { $0.dot(axis) }
        guard let lo = us.min(), let hi = us.max(), hi - lo > 1.5 else { return [] }
        let across = Geometry.centroid(poly).dot(axis.perpendicular)
        var parts: Set<UUID> = [roomID]
        for k in 1..<count {
            let u = lo + (hi - lo) * Double(k) / Double(count)
            var cut = axis * u + axis.perpendicular * across
            // Find a point on the cut line that is inside one of the parts.
            var target = parts.first { id in rooms.first { $0.id == id }.map { Geometry.contains(polygon(of: $0), cut) } ?? false }
            if target == nil {
                for off in stride(from: -6.0, through: 6.0, by: 0.25) {
                    let p = axis * u + axis.perpendicular * (across + off)
                    if let id = parts.first(where: { id in rooms.first { $0.id == id }.map { Geometry.contains(polygon(of: $0), p) } ?? false }) {
                        target = id
                        cut = p
                        break
                    }
                }
            }
            guard let id = target, let r = rooms.first(where: { $0.id == id }),
                  let ends = chord(of: r, through: cut, along: axis.perpendicular),
                  let made = splitRoom(id, from: ends.0, to: ends.1) else { continue }
            parts.formUnion(made.rooms)
        }
        let ordered = parts.sorted { a, b in
            let ca = rooms.first { $0.id == a }.map { Geometry.centroid(polygon(of: $0)).dot(axis) } ?? 0
            let cb = rooms.first { $0.id == b }.map { Geometry.centroid(polygon(of: $0)).dot(axis) } ?? 0
            return ca < cb
        }
        if !names.isEmpty {
            // Give each name to the part whose fixtures suit it; otherwise in order along the room.
            var free = ordered
            var assigned: [(UUID, String)] = []
            var waiting: [String] = []
            for name in names {
                let kind = PlanNames.kind(forName: name)
                if let k = kind, let hit = free.first(where: { id in
                    rooms.first { $0.id == id }.map { guessedKind(inside: polygon(of: $0)) == k } ?? false
                }) {
                    assigned.append((hit, name))
                    free.removeAll { $0 == hit }
                } else {
                    waiting.append(name)
                }
            }
            for name in waiting {
                guard let id = free.first else { break }
                assigned.append((id, name))
                free.removeFirst()
            }
            for (id, name) in assigned {
                guard let i = rooms.firstIndex(where: { $0.id == id }) else { continue }
                rooms[i].name = name
                if let k = PlanNames.kind(forName: name) { rooms[i].kind = k }
            }
            renumberRooms()
        }
        return ordered
    }

    /// Where the end of a divider may be dragged to: along the straight wall it sits on, between that
    /// wall's far corners. Nil if the corner is not a divider end on a straight wall.
    public func slidePoint(forDividerEnd id: UUID, toward p: Point2) -> Point2? {
        let touching = walls(touching: id)
        guard touching.contains(where: \.isDivider) else { return nil }
        let solid = touching.filter { !$0.isDivider }
        guard solid.count == 2, let here = point(id),
              let a = point(solid[0].start == id ? solid[0].end : solid[0].start),
              let b = point(solid[1].start == id ? solid[1].end : solid[1].start) else { return nil }
        let run = b - a
        let len = run.length
        guard len > 0.3, abs((here - a).cross(run)) / len < 0.05 else { return nil }
        let t = min(max(Geometry.projectedOffset(of: p, onto: a, b), 0.1), len - 0.1)
        return a + run / len * t
    }

    /// The two rooms a divider runs between.
    public func rooms(beside dividerID: UUID) -> [Room] {
        guard let w = wall(dividerID) else { return [] }
        return rooms.filter { room in
            let ids = room.vertexIDs
            return ids.indices.contains { i in
                let u = ids[i], v = ids[(i + 1) % ids.count]
                return (u == w.start && v == w.end) || (u == w.end && v == w.start)
            }
        }
    }

    /// Takes a divider away and makes one room of the two it separated. The bigger room's name stays.
    @discardableResult
    public mutating func removeDivider(_ id: UUID) -> Bool {
        guard let w = wall(id), w.isDivider else { return false }
        let sides = rooms(beside: id)
        walls.removeAll { $0.id == id }
        guard sides.count == 2 else { pruneVertices(); return true }
        let big = area(of: sides[0]) >= area(of: sides[1]) ? sides[0] : sides[1]
        let small = big.id == sides[0].id ? sides[1] : sides[0]
        let u = w.start, v = w.end

        /// The ring turned so that it runs from `from` all the way round to `to`, where the ring
        /// holds the edge `to` → `from` (the divider) as its closing step.
        func path(_ ring: [UUID], from: UUID, to: UUID) -> [UUID]? {
            for candidate in [ring, Array(ring.reversed())] {
                let n = candidate.count
                for k in 0..<n where candidate[k] == to && candidate[(k + 1) % n] == from {
                    return (0..<n).map { candidate[(k + 1 + $0) % n] }
                }
            }
            return nil
        }
        guard let one = path(big.vertexIDs, from: v, to: u), let two = path(small.vertexIDs, from: u, to: v),
              let bi = rooms.firstIndex(where: { $0.id == big.id }) else { pruneVertices(); return true }
        let merged = one + Array(two.dropFirst().dropLast())
        rooms[bi].vertexIDs = merged
        rooms[bi].typedSize = nil
        rooms[bi].labelOffset = .zero
        rooms.removeAll { $0.id == small.id }
        pruneVertices()
        renumberRooms()
        refreshApproximate()
        return true
    }

    /// After a scan: a big room holding a kitchen, a dining table and a lounge is split into those
    /// parts with dividers, so each has its own name and size. Returns the names made, in order, or
    /// an empty list if nothing was split. Deliberately cautious: clear groups, well apart.
    @discardableResult
    public mutating func splitOpenPlan(minArea: Double = 16, minSeparation: Double = 2.0, commercial: Bool = false) -> [String] {
        var made: [String] = []
        // An office is never read as living, dining and kitchen; a bathroom or amenities is never open plan.
        guard !commercial else { return made }
        for room in rooms where !room.kind.isExternal && !room.isSection && !isWetOrAmenity(room) && area(of: room) > minArea {
            let poly = polygon(of: room)
            var groups: [SpaceUse: [Point2]] = [:]
            for icon in icons where Geometry.contains(poly, icon.position) {
                if let use = openPlanUse(of: icon) { groups[use, default: []].append(icon.position) }
            }
            guard groups.count >= 2 else { continue }
            // Read the room left to right (or top to bottom), whichever way its corners wind, so the
            // names come back in the same order every time.
            var axis = longAxis(of: room)
            if axis.x < -1e-9 || (abs(axis.x) <= 1e-9 && axis.y < 0) { axis = -axis }
            let centres = groups.map { (use: $0.key, at: $0.value.reduce(.zero, +) / Double($0.value.count)) }
                .sorted { $0.at.dot(axis) < $1.at.dot(axis) }
            // Every group must sit clear of its neighbour along the room.
            var clear = true
            for k in 1..<centres.count where centres[k].at.dot(axis) - centres[k - 1].at.dot(axis) < minSeparation { clear = false }
            guard clear else { continue }
            var parts: Set<UUID> = [room.id]
            var ok = true
            for k in 1..<centres.count {
                let cut = (centres[k - 1].at + centres[k].at) / 2
                guard let id = parts.first(where: { id in rooms.first { $0.id == id }.map { Geometry.contains(polygon(of: $0), cut) } ?? false }),
                      let r = rooms.first(where: { $0.id == id }),
                      let ends = chord(of: r, through: cut, along: axis.perpendicular),
                      let split = splitRoom(id, from: ends.0, to: ends.1) else { ok = false; break }
                parts.formUnion(split.rooms)
            }
            guard ok, parts.count == centres.count else { continue }
            // Name each part for the group that sits in it.
            for c in centres {
                guard let i = rooms.firstIndex(where: { parts.contains($0.id) && Geometry.contains(polygon(of: $0), c.at) }) else { continue }
                rooms[i].kind = c.use.kind
                rooms[i].name = ""
                made.append(c.use.kind.title)
            }
            renumberRooms()
        }
        return made
    }
}

extension Floor {
    /// A rectangle drawn by hand for an area that was not scanned or needs no size. It has no walls
    /// of its own: it is a shaded, named area whose corners can be dragged.
    @discardableResult
    public mutating func addSection(from p: Point2, to q: Point2, name: String = "Garage") -> UUID? {
        let lo = Point2(min(p.x, q.x), min(p.y, q.y)), hi = Point2(max(p.x, q.x), max(p.y, q.y))
        guard hi.x - lo.x >= 0.3, hi.y - lo.y >= 0.3 else { return nil }
        let corners = [lo, Point2(hi.x, lo.y), hi, Point2(lo.x, hi.y)].map { Vertex(position: $0) }
        vertices.append(contentsOf: corners)
        var room = Room(name: name, kind: Floor.sectionKind(forName: name), vertexIDs: corners.map(\.id), showSize: false)
        room.isSection = true
        // A balcony, deck, courtyard or terrace is an outdoor area: outdoor style, with its size.
        if Floor.isOutdoorKind(room.kind) {
            room.outdoorArea = true
            room.showSize = true
        }
        rooms.append(room)
        return room.id
    }

    /// Names offered for a section, with the kind of area each is.
    public static let sectionNames: [(name: String, kind: RoomKind)] = [
        ("Garage", .garage), ("Carport", .garage), ("Store", .storage), ("Void", .other),
        ("Courtyard", .patio), ("Deck", .deck), ("Balcony", .balcony), ("Terrace", .alfresco), ("Other", .other),
    ]

    public static func isOutdoorKind(_ kind: RoomKind) -> Bool { kind.isExternal && kind != .garage }

    public static func sectionKind(forName name: String) -> RoomKind {
        let n = name.trimmingCharacters(in: .whitespaces).lowercased()
        return sectionNames.first { $0.name.lowercased() == n }?.kind ?? PlanNames.kind(forName: name) ?? .other
    }

    /// A room with kitchen fittings is the kitchen, even when it is a small area beside the stairs.
    /// A small room is simply renamed; a bigger living space with the fittings at one end has that end
    /// divided off. Returns the names made when a room was divided.
    @discardableResult
    public mutating func nameKitchens() -> [String] {
        var made: [String] = []
        let fittings: Set<String> = ["stove.fill", "oven.fill", "refrigerator.fill", "dishwasher.fill"]
        // One kitchen to a level: a second room with a fridge in it is not another kitchen.
        guard !rooms.contains(where: { $0.kind == .kitchen && !$0.isSection }) else { return made }
        for room in rooms where !room.kind.isExternal && !room.isSection && room.kind != .kitchen && !isWetOrAmenity(room) {
            guard room.name.isEmpty || PlanNames.isAutomatic(room.name) else { continue }
            let poly = polygon(of: room)
            let spots = icons.filter { fittings.contains($0.symbol) && Geometry.contains(poly, $0.position) }.map(\.position)
            guard !spots.isEmpty else { continue }
            let size = area(of: room)
            if size < 12 {
                setKind(.kitchen, of: room.id)
                continue
            }
            // Bigger: only when the fittings sit clearly at one end.
            let axis = longAxis(of: room)
            let us = poly.map { $0.dot(axis) }
            guard let lo = us.min(), let hi = us.max() else { continue }
            let ks = spots.map { $0.dot(axis) }
            guard let kLo = ks.min(), let kHi = ks.max() else { continue }
            let centre = spots.reduce(.zero, +) / Double(spots.count)
            let nearStart = (kLo + kHi) / 2 - lo < hi - (kLo + kHi) / 2
            let cutU = nearStart ? kHi + 1.0 : kLo - 1.0
            guard nearStart ? (cutU - lo >= 1.5 && hi - cutU >= 2.5) : (hi - cutU >= 1.5 && cutU - lo >= 2.5) else { continue }
            let cut = axis * cutU + axis.perpendicular * centre.dot(axis.perpendicular)
            guard let ends = chord(of: room, through: cut, along: axis.perpendicular),
                  let split = splitRoom(room.id, from: ends.0, to: ends.1) else { continue }
            for id in split.rooms {
                guard let r = rooms.first(where: { $0.id == id }) else { continue }
                if Geometry.contains(polygon(of: r), centre) {
                    setKind(.kitchen, of: id)
                } else if r.kind == .kitchen {
                    setKind(room.kind == .kitchen ? .living : room.kind, of: id)
                }
            }
            renumberRooms()
            made.append(contentsOf: ["Kitchen", (room.kind == .other ? RoomKind.living : room.kind).title])
        }
        renumberRooms()
        return made
    }

    /// Everything done by itself after a scan to name an open-plan space: the big kitchen, dining and
    /// living split, then any kitchen that is still part of another room.
    @discardableResult
    public mutating func tidyOpenPlan(commercial: Bool = false) -> [String] {
        // An office keeps the names the commercial naming gives it (Office, Boardroom, Kitchenette).
        guard !commercial else { return [] }
        let first = splitOpenPlan()
        let second = nameKitchens()
        nameRoomsFromContents()
        return first.isEmpty ? second : first
    }

    /// A room the scan could only call "Room" is named from what stands in it: a sofa or TV makes it
    /// the living room, a bed a bedroom, a table the dining room. With nothing to go by it stays
    /// "Room", and the sheet checks quietly ask for a name. Returns how many were named.
    @discardableResult
    public mutating func nameRoomsFromContents() -> Int {
        var named = 0
        for room in rooms where room.kind == .other && !room.isSection && !room.isVoid {
            guard room.name.isEmpty || PlanNames.isAutomatic(room.name), !Floor.namedOutdoor(room.name) else { continue }
            let poly = polygon(of: room)
            guard poly.count >= 3 else { continue }
            var kind = guessedKind(inside: poly)
            if kind == nil, icons.contains(where: { $0.symbol == "bed.double.fill" && Geometry.contains(poly, $0.position) }) { kind = .bedroom }
            guard let k = kind else { continue }
            setKind(k, of: room.id)
            named += 1
        }
        if named > 0 { renumberRooms() }
        return named
    }
}

public enum OpenPlanText {
    /// "Open-plan area split into Kitchen, Dining and Living. Tap a dashed line to change it."
    public static func note(_ all: [String]) -> String? {
        // Each name once, in the order first made: "Living, Dining, Living, Dining and Kitchen" is three names.
        var names: [String] = []
        // An entry can itself be a list ("Living, Dining and Kitchen"), so each is broken into single names first.
        for entry in all {
            let parts = entry.replacingOccurrences(of: " and ", with: ", ").components(separatedBy: ",")
            for part in parts {
                let name = part.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty, !names.contains(name) { names.append(name) }
            }
        }
        guard names.count >= 2 else { return nil }
        let list = names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
        return "Open-plan area split into \(list). Tap a dashed line to change it."
    }
}
