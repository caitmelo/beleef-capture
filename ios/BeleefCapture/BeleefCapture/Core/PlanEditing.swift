import Foundation

// MARK: - Reading the plan

extension Floor {
    public func vertexIndex(_ id: UUID) -> Int? { vertices.firstIndex { $0.id == id } }

    public func point(_ id: UUID) -> Point2? { vertices.first { $0.id == id }?.position }

    public func wall(_ id: UUID) -> Wall? { walls.first { $0.id == id } }

    public func ends(of wall: Wall) -> (Point2, Point2)? {
        guard let a = point(wall.start), let b = point(wall.end) else { return nil }
        return (a, b)
    }

    public func length(of wall: Wall) -> Double {
        guard case let (a, b)? = ends(of: wall) else { return 0 }
        return a.distance(to: b)
    }

    public func polygon(of room: Room) -> [Point2] { room.vertexIDs.compactMap { point($0) } }

    /// A room's floor area, measured to the inside face of its walls (see `insidePolygon`).
    public func area(of room: Room) -> Double { Geometry.area(insidePolygon(of: room)) }

    /// Length × width of the room along its longest wall, measured to the inside face of its walls.
    /// A size the user typed is shown exactly as typed for as long as the walls still agree with it.
    public func size(of room: Room) -> (length: Double, width: Double)? {
        guard let measured = Geometry.orientedExtents(insidePolygon(of: room)) else { return nil }
        if let t = room.typedSize, t.count == 2,
           abs(t[0] - measured.length) < 0.06, abs(t[1] - measured.width) < 0.06 {
            return (t[0], t[1])
        }
        return measured
    }

    /// A hand-drawn section counts only when it is a real indoor room kind: a void or an unnamed
    /// section never adds to the internal size.
    ///
    /// The floor covered by the counted rooms, each place once: two open-plan rooms drawn over each
    /// other (a kitchen and a dining room scanned as overlapping boxes) are not counted twice.
    /// Checked against the level's outer outline: when the walls close round every counted room,
    /// the internal size is never more than the area the outer walls enclose.
    public var internalArea: Double {
        let counted = rooms.filter { countsTowardInternal($0) }
        let shapes = counted.map { insidePolygon(of: $0) }
        var covered = Geometry.unionArea(shapes)
        // A void (open to the level below) drawn over part of a room is not floor: it is counted once,
        // on the level below.
        let voids = rooms.filter { $0.isVoid && !$0.isHiddenOnPlan }.map { insidePolygon(of: $0) }.filter { $0.count >= 3 }
        if !voids.isEmpty, covered > 0 {
            covered = max(0, Geometry.unionArea(shapes + voids) - Geometry.unionArea(voids))
        }
        guard covered > 1, !counted.contains(where: { $0.isSection }), let check = outline(closing: counted) else { return covered }
        return check.closed ? min(covered, check.area) : covered
    }

    /// The area the walls close in, walls included: the level's outer outline. Nil without walls.
    public var outlineArea: Double? { outline(closing: []).map { $0.area } }

    /// The outer outline's area, and whether the walls close round each of the given rooms (a room
    /// left open to the outside by a missing wall reads as outside the outline).
    func outline(closing these: [Room]) -> (area: Double, closed: Bool)? {
        guard let grid = InsideGrid(self) else { return nil }
        var n = 0
        for r in 0..<grid.rows {
            for c in 0..<grid.cols where grid.isInterior(c, r) || grid.isWall(at: grid.point(c, r)) { n += 1 }
        }
        let closed = these.allSatisfy { room in
            guard let p = Floor.insidePoint(insidePolygon(of: room)) else { return false }
            return grid.isInterior(at: p)
        }
        return (Double(n) * grid.step * grid.step, closed)
    }

    /// Whether a room adds to the internal size. A void or a hidden section never does; a hand-added
    /// room follows the user's switch when they have set it, and otherwise its kind. An outdoor area
    /// (a front yard, garden, porch or driveway, whatever kind it was given) never does.
    public func countsTowardInternal(_ room: Room) -> Bool {
        if room.isVoid || room.isHiddenOnPlan { return false }
        if let chosen = room.countInInternal { return chosen }
        if room.isOutdoorArea || Floor.namedOutdoor(room.name) { return false }
        return !room.kind.isExternal && !(room.isSection && room.kind == .other)
    }

    /// A name that says the area is outside: Front Yard, Garden, Porch, Driveway. A pool house or
    /// another indoor room borrowing an outdoor word is not one.
    public static func namedOutdoor(_ name: String) -> Bool {
        guard soundsOutdoor(name) else { return false }
        if let extra = HomeRooms.extra(forName: name) { return extra.kind.isExternal }
        return true
    }
    /// Outdoor living: alfresco, patio, deck, balcony. The garage is counted on its own.
    public var externalArea: Double { rooms.filter { $0.kind.isExternal && $0.kind != .garage && !$0.isHiddenOnPlan && !$0.isVoid && $0.countInInternal != true }.reduce(0) { $0 + area(of: $1) } }
    public var garageArea: Double { rooms.filter { $0.kind == .garage && !$0.isHiddenOnPlan && $0.countInInternal != true }.reduce(0) { $0 + area(of: $1) } }


    public func walls(touching vertexID: UUID) -> [Wall] {
        walls.filter { $0.start == vertexID || $0.end == vertexID }
    }

    /// Centre of an opening on the plan.
    public func center(of opening: Opening) -> Point2? {
        guard let wall = self.wall(opening.wallID), case let (a, b)? = ends(of: wall) else { return nil }
        return a + (b - a).normalized * opening.offset
    }

    /// The two ends of an opening on the plan.
    public func span(of opening: Opening) -> (Point2, Point2)? {
        guard let wall = self.wall(opening.wallID), case let (a, b)? = ends(of: wall) else { return nil }
        let d = (b - a).normalized
        let c = a + d * opening.offset
        return (c - d * (opening.width / 2), c + d * (opening.width / 2))
    }

    /// Everything that has a position, used to frame the drawing.
    public var allPoints: [Point2] {
        vertices.map(\.position) + icons.map(\.position) + labels.map(\.position)
            + dimensions.flatMap { [$0.start, $0.end] }
    }

    public var bounds: (min: Point2, max: Point2)? {
        let pts = allPoints
        guard let first = pts.first else { return nil }
        var lo = first, hi = first
        for p in pts {
            lo = Point2(Swift.min(lo.x, p.x), Swift.min(lo.y, p.y))
            hi = Point2(Swift.max(hi.x, p.x), Swift.max(hi.y, p.y))
        }
        return (lo, hi)
    }

    // MARK: Hit testing

    public func nearestVertex(to p: Point2, within tol: Double) -> Vertex? {
        vertices
            .map { ($0, $0.position.distance(to: p)) }
            .filter { $0.1 <= tol }
            .min { $0.1 < $1.1 }?.0
    }

    public func nearestWall(to p: Point2, within tol: Double) -> Wall? {
        walls
            .compactMap { w -> (Wall, Double)? in
                guard case let (a, b)? = ends(of: w) else { return nil }
                return (w, Geometry.distance(from: p, toSegment: a, b))
            }
            .filter { $0.1 <= tol }
            .min { $0.1 < $1.1 }?.0
    }

    public func nearestOpening(to p: Point2, within tol: Double) -> Opening? {
        openings
            .compactMap { o -> (Opening, Double)? in
                guard case let (a, b)? = span(of: o) else { return nil }
                return (o, Geometry.distance(from: p, toSegment: a, b))
            }
            .filter { $0.1 <= tol }
            .min { $0.1 < $1.1 }?.0
    }

    /// The smallest room containing the point.
    public func room(containing p: Point2) -> Room? {
        rooms
            .filter { Geometry.contains(polygon(of: $0), p) }
            .min { area(of: $0) < area(of: $1) }
    }
}

// MARK: - Editing

public enum StretchAnchor: String, Codable, Sendable {
    /// The wall's start stays put; its end, and everything past it, moves.
    case keepStart
    /// The wall's end stays put; its start, and everything before it, moves.
    case keepEnd
}

extension Floor {
    /// Sets a wall to an exact length.
    ///
    /// Like a CAD stretch: everything on the far side of the moving end shifts along the wall,
    /// so walls at right angles stay square and rooms grow or shrink with it. Returns false if
    /// the wall is missing or the length is not usable.
    @discardableResult
    public mutating func setLength(ofWall id: UUID, to newLength: Double, keep: StretchAnchor = .keepStart) -> Bool {
        guard newLength >= 0.05, let wall = self.wall(id), case let (a, b)? = ends(of: wall) else { return false }
        // A typed length means the user has measured it.
        if let i = walls.firstIndex(where: { $0.id == id }) { walls[i].isAssumed = false }
        refreshApproximate()
        let old = a.distance(to: b)
        guard old > 1e-6 else { return false }
        let dirAB = (b - a) / old
        let delta = newLength - old
        if abs(delta) < 1e-9 { return true }

        let pivot = keep == .keepStart ? b : a
        let outward = keep == .keepStart ? dirAB : -dirAB
        let fixedID = keep == .keepStart ? wall.start : wall.end
        let movingID = keep == .keepStart ? wall.end : wall.start
        slide(from: [movingID], holding: [fixedID], pivot: pivot, outward: outward, by: delta)
        return true
    }

    /// Slides part of the plan by `distance` along `outward`, keeping every room's shape.
    ///
    /// The corners in `seeds` move. A wall that crosses the direction of travel moves whole, so it
    /// keeps its angle and takes its other corner with it; a wall that runs along the direction of
    /// travel gets longer or shorter instead. Everything clearly past the moving side shifts too,
    /// so the rest of the house stays joined. Corners in `fixed` never move.
    mutating func slide(from seeds: Set<UUID>, holding fixed: Set<UUID>, pivot: Point2, outward: Point2, by distance: Double) {
        let shift = outward * distance
        var moving = seeds.subtracting(fixed)
        var queue = Array(moving)
        while let v = queue.popLast() {
            for w in walls where w.start == v || w.end == v {
                let other = w.start == v ? w.end : w.start
                if moving.contains(other) || fixed.contains(other) { continue }
                guard let p = point(v), let q = point(other) else { continue }
                let d = q - p
                let len = d.length
                if len < 1e-6 { moving.insert(other); queue.append(other); continue }
                // Within about 20 degrees of the direction of travel: this wall stretches.
                if abs(d.dot(outward)) / len > 0.94 { continue }
                moving.insert(other)
                queue.append(other)
            }
        }
        func beyond(_ p: Point2) -> Bool { (p - pivot).dot(outward) >= 0.10 }

        let before = self
        let movedPositions = vertices.filter { moving.contains($0.id) }.map(\.position)
        for i in vertices.indices {
            let v = vertices[i]
            if fixed.contains(v.id) { continue }
            if moving.contains(v.id) || beyond(v.position) {
                vertices[i].position = v.position + shift
            }
        }
        // Doors, fixtures and notes follow the part of the plan they sit in.
        let move: (Point2) -> Point2 = { p in
            if beyond(p) { return p + shift }
            if movedPositions.contains(where: { $0.distance(to: p) < 0.02 }) { return p + shift }
            return p
        }
        reproject(openingsFrom: before, moving: move)
        shiftAnnotations(move)
    }

    /// Moves one corner. Walls and rooms that use it follow.
    public mutating func moveVertex(_ id: UUID, to p: Point2) {
        guard let i = vertexIndex(id) else { return }
        let before = self
        vertices[i].position = p
        reproject(openingsFrom: before, moving: { $0 })
    }

    /// Puts every room name and wall length back where the app would place it.
    public mutating func resetLabelPositions() {
        for i in rooms.indices { rooms[i].labelOffset = .zero }
    }

    /// Moves every vertex and annotation by the same amount.
    public mutating func translate(by d: Point2) {
        for i in vertices.indices { vertices[i].position = vertices[i].position + d }
        shiftAnnotations { $0 + d }
    }

    /// Scales the whole floor about the origin. Used by calibration.
    public mutating func scale(by s: Double) {
        guard s > 0 else { return }
        for i in vertices.indices { vertices[i].position = vertices[i].position * s }
        for i in openings.indices {
            openings[i].offset *= s
            openings[i].width *= s
        }
        for i in icons.indices {
            icons[i].position = icons[i].position * s
            icons[i].width *= s
            icons[i].depth *= s
        }
        for i in labels.indices { labels[i].position = labels[i].position * s }
        for i in dimensions.indices {
            dimensions[i].start = dimensions[i].start * s
            dimensions[i].end = dimensions[i].end * s
        }
        for i in walls.indices { walls[i].labelOffset = walls[i].labelOffset * s }
        for i in rooms.indices { rooms[i].labelOffset = rooms[i].labelOffset * s }
    }

    /// Rotates the whole floor about a point. Radians, clockwise on the page.
    public mutating func rotate(by angle: Double, about c: Point2) {
        let cs = cos(angle), sn = sin(angle)
        func r(_ p: Point2) -> Point2 {
            let d = p - c
            return c + Point2(d.x * cs - d.y * sn, d.x * sn + d.y * cs)
        }
        for i in vertices.indices { vertices[i].position = r(vertices[i].position) }
        for i in icons.indices {
            icons[i].position = r(icons[i].position)
            icons[i].rotation += angle
        }
        for i in labels.indices { labels[i].position = r(labels[i].position) }
        for i in dimensions.indices {
            dimensions[i].start = r(dimensions[i].start)
            dimensions[i].end = r(dimensions[i].end)
        }
        // Dragged label offsets are directions from their wall or room, so they turn too.
        func turn(_ v: Point2) -> Point2 { Point2(v.x * cs - v.y * sn, v.x * sn + v.y * cs) }
        for i in walls.indices { walls[i].labelOffset = turn(walls[i].labelOffset) }
        for i in rooms.indices { rooms[i].labelOffset = turn(rooms[i].labelOffset) }
    }

    /// After vertices move, keeps each door and window where it was (or where `moving` puts it),
    /// measured along its wall's new line.
    mutating func reproject(openingsFrom before: Floor, moving: (Point2) -> Point2) {
        for i in openings.indices {
            let o = openings[i]
            guard let oldCenter = before.center(of: o),
                  let wall = self.wall(o.wallID), case let (a, b)? = ends(of: wall) else { continue }
            let len = a.distance(to: b)
            let target = moving(oldCenter)
            let t = Geometry.projectedOffset(of: target, onto: a, b)
            let half = min(o.width / 2, len / 2)
            openings[i].offset = min(max(t, half), len - half)
        }
    }

    private mutating func shiftAnnotations(_ f: (Point2) -> Point2) {
        for i in icons.indices { icons[i].position = f(icons[i].position) }
        for i in labels.indices { labels[i].position = f(labels[i].position) }
        for i in dimensions.indices {
            dimensions[i].start = f(dimensions[i].start)
            dimensions[i].end = f(dimensions[i].end)
        }
    }

    /// Finds a corner near `p`, or splits a wall that passes near it, or makes a new corner.
    public mutating func vertex(at p: Point2, snap tol: Double) -> UUID {
        // A corner of an outline only (a balcony outlined or estimated, with no walls) is taken last:
        // a wall joined to it would stand apart from the house and never close a room.
        let wallEnds = Set(walls.flatMap { [$0.start, $0.end] })
        let outlineOnly = Set(rooms.filter(\.isSection).flatMap(\.vertexIDs)).subtracting(wallEnds)
        let real = vertices
            .filter { !outlineOnly.contains($0.id) }
            .map { ($0, $0.position.distance(to: p)) }
            .filter { $0.1 <= tol }
            .min { $0.1 < $1.1 }?.0
        if let v = real { return v.id }
        if let w = nearestWall(to: p, within: tol), case let (a, b)? = ends(of: w) {
            let t = Geometry.projectedOffset(of: p, onto: a, b)
            let onWall = a + (b - a).normalized * t
            if let id = splitWall(w.id, at: onWall) { return id }
        }
        if let v = nearestVertex(to: p, within: tol) { return v.id }
        let v = Vertex(position: p)
        vertices.append(v)
        return v.id
    }

    /// Splits a wall in two at a point along it. Doors and windows stay on the right half.
    @discardableResult
    public mutating func splitWall(_ id: UUID, at p: Point2) -> UUID? {
        guard let wi = walls.firstIndex(where: { $0.id == id }), case let (a, b)? = ends(of: walls[wi]) else { return nil }
        let len = a.distance(to: b)
        let t = Geometry.projectedOffset(of: p, onto: a, b)
        guard t > 0.01, t < len - 0.01 else { return nil }
        let mid = Vertex(position: a + (b - a).normalized * t)
        vertices.append(mid)
        let old = walls[wi]
        var second = Wall(start: mid.id, end: old.end, thickness: old.thickness, height: old.height, isAssumed: old.isAssumed)
        second.id = UUID()
        second.divider = old.divider
        second.scanThickness = old.scanThickness
        second.curved = old.curved
        walls[wi].end = mid.id
        walls.append(second)
        for i in openings.indices where openings[i].wallID == old.id && openings[i].offset > t {
            openings[i].wallID = second.id
            openings[i].offset -= t
        }
        // Rooms that ran along this wall now pass through the new corner.
        for r in rooms.indices {
            var ids = rooms[r].vertexIDs
            var j = 0
            while j < ids.count {
                let u = ids[j], v = ids[(j + 1) % ids.count]
                if (u == old.start && v == old.end) || (u == old.end && v == old.start) {
                    ids.insert(mid.id, at: j + 1)
                    j += 1
                }
                j += 1
            }
            rooms[r].vertexIDs = ids
        }
        return mid.id
    }

    /// Draws a new wall, joining existing corners or walls within `snap` metres.
    @discardableResult
    public mutating func addWall(from p: Point2, to q: Point2, snap: Double = 0.15, thickness: Double = 0.11) -> UUID? {
        guard p.distance(to: q) >= 0.1 else { return nil }
        let a = vertex(at: p, snap: snap)
        let b = vertex(at: q, snap: snap)
        guard a != b else { return nil }
        if walls.contains(where: { ($0.start == a && $0.end == b) || ($0.start == b && $0.end == a) }) { return nil }
        let w = Wall(start: a, end: b, thickness: thickness)
        walls.append(w)
        return w.id
    }

    public mutating func deleteWall(_ id: UUID) {
        // Taking a divider away puts the two rooms back together.
        if wall(id)?.isDivider == true { removeDivider(id); return }
        walls.removeAll { $0.id == id }
        openings.removeAll { $0.wallID == id }
        // The rooms either side are one space now: their outline, size and area must follow the walls.
        syncRoomsToWalls()
        pruneVertices()
    }

    /// A point inside a shape: its centre when that falls inside, otherwise the middle of one of its ears.
    static func insidePoint(_ poly: [Point2]) -> Point2? {
        guard poly.count >= 3 else { return nil }
        let c = Geometry.centroid(poly)
        if Geometry.contains(poly, c) { return c }
        for i in poly.indices {
            let a = poly[i], b = poly[(i + 1) % poly.count], d = poly[(i + 2) % poly.count]
            let m = Point2((a.x + b.x + d.x) / 3, (a.y + b.y + d.y) / 3)
            if Geometry.contains(poly, m) { return m }
        }
        return nil
    }

    /// Makes every room's outline the enclosed area its walls really make.
    ///
    /// After a wall is deleted, the rooms either side used to keep their old outlines, so the size in
    /// the room and the internal size were worked out from shapes that were no longer on the plan.
    /// Here each enclosed area takes the biggest room that sat inside it (its name, kind and id) and
    /// the others it swallowed are dropped. A typed size is forgotten when the outline changes.
    /// Rooms no enclosed area holds (walls still open) and hand-drawn sections are left alone.
    /// Returns true if anything changed.
    @discardableResult
    public mutating func syncRoomsToWalls() -> Bool {
        let faces = PlanTopology.faces(vertices: vertices, walls: walls)
        guard !faces.isEmpty else { return false }
        let polys = faces.map { ring in ring.compactMap { point($0) } }
        // Which enclosed area each room now sits in: the smallest one holding a point inside the room.
        var holder: [UUID: Int] = [:]
        for room in rooms where !room.isSection {
            guard let probe = Floor.insidePoint(polygon(of: room)) else { continue }
            var best: (index: Int, area: Double)?
            for (i, poly) in polys.enumerated() where Geometry.contains(poly, probe) {
                let a = Geometry.area(poly)
                if best == nil || a < best!.area { best = (i, a) }
            }
            if let best { holder[room.id] = best.index }
        }
        var changed = false
        var drop = Set<UUID>()
        for (i, ring) in faces.enumerated() {
            let inside = rooms.filter { holder[$0.id] == i }
            guard let keep = inside.max(by: { area(of: $0) < area(of: $1) }),
                  let k = rooms.firstIndex(where: { $0.id == keep.id }) else { continue }
            for other in inside where other.id != keep.id { drop.insert(other.id) }
            if Set(rooms[k].vertexIDs) != Set(ring) || rooms[k].vertexIDs.count != ring.count {
                rooms[k].vertexIDs = ring
                rooms[k].typedSize = nil
                rooms[k].labelOffset = .zero
                rooms[k].showSize = rooms[k].showSize || Floor.showsSize(kind: rooms[k].kind, area: Geometry.area(polys[i]))
                changed = true
            }
        }
        if !drop.isEmpty {
            rooms.removeAll { drop.contains($0.id) }
            changed = true
        }
        if changed {
            renumberRooms()
            refreshApproximate()
        }
        return changed
    }

    /// Removes corners nothing uses any more.
    public mutating func pruneVertices() {
        var used = Set<UUID>()
        for w in walls { used.insert(w.start); used.insert(w.end) }
        for r in rooms { used.formUnion(r.vertexIDs) }
        vertices.removeAll { !used.contains($0.id) }
    }

    /// Puts a door or window on the wall nearest `p`.
    @discardableResult
    public mutating func addOpening(_ kind: OpeningKind, near p: Point2, within tol: Double = 0.6) -> UUID? {
        // The nearest real wall: a divider close by never hides the wall that was tapped.
        let nearest = walls.filter { !$0.isDivider }
            .compactMap { w -> (Wall, Double)? in
                guard case let (a, b)? = ends(of: w) else { return nil }
                return (w, Geometry.distance(from: p, toSegment: a, b))
            }
            .filter { $0.1 <= tol }
            .min { $0.1 < $1.1 }?.0
        guard let w = nearest, case let (a, b)? = ends(of: w) else { return nil }
        let len = a.distance(to: b)
        let width = min(kind.defaultWidth, max(0.3, len - 0.1))
        let t = min(max(Geometry.projectedOffset(of: p, onto: a, b), width / 2), len - width / 2)
        // Two doors never sit on top of each other on one wall.
        if openings.contains(where: { $0.wallID == w.id && abs($0.offset - t) < ($0.width + width) / 2 - 0.02 }) { return nil }
        let o = Opening(wallID: w.id, kind: kind, offset: t, width: width)
        openings.append(o)
        return o.id
    }

    /// Makes a room from the enclosed walls around `p`, if they close.
    @discardableResult
    public mutating func addRoom(at p: Point2, kind: RoomKind = .other) -> UUID? {
        let faces = PlanTopology.faces(vertices: vertices, walls: walls)
        let candidates = faces.filter { face in
            Geometry.contains(face.compactMap { point($0) }, p)
        }
        guard let face = candidates.min(by: {
            Geometry.area($0.compactMap { point($0) }) < Geometry.area($1.compactMap { point($0) })
        }) else { return nil }
        let key = Set(face)
        if rooms.contains(where: { Set($0.vertexIDs) == key }) { return nil }
        let room = Room(name: "", kind: kind, vertexIDs: face)
        rooms.append(room)
        renumberRooms()
        return room.id
    }

    /// Cleans up after rooms are added or retyped: Bed 1, Bed 2, and so on.
    public mutating func renumberRooms() {
        // An office: a room closed off after the office names were given is named the same way, never "ROOM".
        if rooms.contains(where: { $0.commercialKind != nil }),
           rooms.contains(where: { !$0.isSection && !$0.isVoid && $0.commercialKind == nil && $0.kind == .other
               && PlanQuality.isPlaceholderName($0.name, section: false) }) {
            nameCommercialRooms(leftoversOnly: true)
        }
        // Only rooms that are on the plan count: a hidden section or a void is not a second laundry.
        var counts: [RoomKind: Int] = [:]
        // A room with its own name ("Butler's Pantry", a kitchen kind) does not make the kitchen "Kitchen 1".
        for r in rooms where !r.isHiddenOnPlan && !r.isVoid && r.commercialKind == nil && (r.name.isEmpty || PlanNames.isAutomatic(r.name)) {
            counts[r.kind, default: 0] += 1
        }
        var seen: [RoomKind: Int] = [:]
        // Number bedrooms biggest first, as listings do.
        let order = rooms.indices.sorted { area(of: rooms[$0]) > area(of: rooms[$1]) }
        for i in order {
            let kind = rooms[i].kind
            // Commercial rooms are named by their own kinds, below.
            guard rooms[i].commercialKind == nil, !rooms[i].isHiddenOnPlan, !rooms[i].isVoid else { continue }
            guard rooms[i].name.isEmpty || PlanNames.isAutomatic(rooms[i].name) else { continue }
            seen[kind, default: 0] += 1
            rooms[i].name = PlanNames.name(for: kind, index: seen[kind] ?? 1, of: counts[kind] ?? 1)
        }
        if rooms.contains(where: { $0.commercialKind != nil }) { renumberCommercialRooms() }
    }
}

extension Project {
    /// Every level's indoor rooms added up, before the listing rules below.
    public var summedInternalArea: Double { floors.reduce(0) { $0 + $1.internalArea } }
    /// Internal size as listings count it: see `listingInternalArea`.
    public var internalArea: Double { listingInternalArea }
    public var externalArea: Double { floors.reduce(0) { $0 + $1.externalArea } }
    public var garageArea: Double { floors.reduce(0) { $0 + $1.garageArea } }
    public var totalArea: Double { internalArea + externalArea + garageArea }

    /// Corrects the whole plan from one trusted measurement (for example a laser-measured wall).
    /// Every floor is scaled by the same factor, so all other lengths are corrected with it.
    @discardableResult
    public mutating func calibrate(wall id: UUID, on floorID: UUID, trueLength: Double) -> Double? {
        guard let f = floors.firstIndex(where: { $0.id == floorID }),
              let wall = floors[f].wall(id) else { return nil }
        let measured = floors[f].length(of: wall)
        guard measured > 0.05, trueLength > 0.05 else { return nil }
        let s = trueLength / measured
        // Refuse anything that is clearly a typo rather than a calibration.
        guard s > 0.8, s < 1.25 else { return nil }
        for i in floors.indices { floors[i].scale(by: s) }
        site.center = site.center * s
        site.boundary = site.boundary.map { $0 * s }
        for i in site.features.indices { site.features[i].scale(by: s) }
        calibrationScale *= s
        return s
    }
}

public enum PlanNames {
    /// Names offered when you tap a room, with the room type each implies.
    public static let common: [(name: String, kind: RoomKind)] = [
        ("Bed 1", .bedroom), ("Bed 2", .bedroom), ("Bed 3", .bedroom), ("Bed 4", .bedroom), ("Master Bed", .bedroom),
        ("Living", .living), ("Lounge", .living), ("Family", .family), ("Dining", .dining), ("Kitchen", .kitchen),
        ("Meals", .dining), ("Bath", .bathroom), ("Ens", .ensuite), ("WC", .wc), ("Powder", .wc),
        ("L'dry", .laundry), ("WIR", .wir), ("Robe", .wir), ("Linen", .storage), ("Study", .study),
        ("Office", .study), ("Media", .family), ("Rumpus", .family), ("Hall", .hallway), ("Entry", .entry),
        ("Foyer", .entry), ("Garage", .garage), ("Carport", .garage), ("Alfresco", .alfresco), ("Patio", .patio),
        ("Deck", .deck), ("Balcony", .balcony), ("Porch", .patio), ("Store", .storage),
    ]

    /// The room type a typed name suggests, if it matches a common name.
    public static func kind(forName name: String) -> RoomKind? {
        let n = name.trimmingCharacters(in: .whitespaces).lowercased()
        if let hit = common.first(where: { $0.name.lowercased() == n }) { return hit.kind }
        if let extra = HomeRooms.extra(forName: n) { return extra.kind }
        if n.hasPrefix("bed") { return .bedroom }
        return nil
    }

    static let automatic: [String] = ["Cupboard", "Bed", "Bath", "Ens", "WC", "Living", "Dining", "Kitchen", "Family", "Laundry",
                                      "WIR", "Study", "Hall", "Entry", "Stairs", "Storage", "Garage", "Alfresco",
                                      "Patio", "Deck", "Balcony", "Room", "Master Bed"]

    /// The kinds' own titles, as the scanner or the room's kind would print them ("Bedroom 3",
    /// "Bathroom"): app names too, so every room of a kind follows one scheme (Bed 1, Bed 2, Bed 3, Bed 4).
    static let kindTitles: [String] = ["Bedroom", "Bathroom", "Ensuite", "Hallway", "Walk-in robe", "Cupboards"]

    public static func isAutomatic(_ name: String) -> Bool {
        let base = name.trimmingCharacters(in: .decimalDigits.union(.whitespaces))
        if automatic.contains(base) { return true }
        return kindTitles.contains { $0.caseInsensitiveCompare(base) == .orderedSame }
            || automatic.contains { $0.caseInsensitiveCompare(base) == .orderedSame }
    }

    public static func name(for kind: RoomKind, index: Int, of count: Int) -> String {
        let base = kind.planLabel
        switch kind {
        case .bedroom:
            return "Bed \(index)"
        default:
            return count > 1 ? "\(base) \(index)" : base
        }
    }
}

// MARK: - Gaps in the walls

/// The end of a wall that doesn't meet another wall.
public struct LooseEnd: Hashable, Sendable {
    public var vertexID: UUID
    public var position: Point2
    /// Unit vector pointing out of the end of its wall.
    public var direction: Point2
}

extension Floor {
    /// Every wall end that doesn't meet another wall.
    public var looseEnds: [LooseEnd] {
        var degree: [UUID: Int] = [:]
        for w in walls { degree[w.start, default: 0] += 1; degree[w.end, default: 0] += 1 }
        var out: [LooseEnd] = []
        for w in walls where !w.isDivider {
            guard case let (a, b)? = ends(of: w) else { continue }
            if degree[w.start] == 1 { out.append(LooseEnd(vertexID: w.start, position: a, direction: (a - b).normalized)) }
            if degree[w.end] == 1 { out.append(LooseEnd(vertexID: w.end, position: b, direction: (b - a).normalized)) }
        }
        return out
    }

    /// Loose ends that leave a gap: those not inside a closed room. A short wall that stops inside
    /// a room (a nib wall or a kitchen bench return) is a real wall end, not a gap.
    public var openEnds: [LooseEnd] {
        let polys = rooms.map { polygon(of: $0) }
        return looseEnds.filter { end in
            // Test a point just back along the wall, so an end sitting on a room's edge counts as outside it.
            let probe = end.position - end.direction * 0.05
            return !polys.contains { Geometry.contains($0, end.position) && Geometry.contains($0, probe) }
        }
    }

    /// The plan can be measured: it has rooms, each with a size, and no gaps in the walls.
    public var isMeasured: Bool {
        guard !rooms.isEmpty, openEnds.isEmpty else { return false }
        return rooms.allSatisfy { room in
            guard let s = size(of: room) else { return false }
            return s.length > 0.05 && s.width > 0.05
        }
    }

    /// Has walls but can't be measured yet.
    public var needsClosing: Bool { !walls.isEmpty && !isMeasured }

    /// Plain words for what is stopping the plan being measured, or nil if nothing is.
    public var measureProblem: String? {
        guard needsClosing else { return nil }
        let gaps = (openEnds.count + 1) / 2
        if gaps > 0 {
            return "\(gaps) gap\(gaps == 1 ? "" : "s") in the walls. Rooms can't be measured until \(gaps == 1 ? "it's" : "they're") closed."
        }
        return "No closed rooms yet, so there is nothing to measure."
    }

    public var assumedWallCount: Int { walls.filter { $0.isAssumed && !$0.isDivider }.count }

    /// For each open end, the open end it would most likely join. Used to draw the gaps.
    public var gapPairs: [(Point2, Point2)] {
        let ends = openEnds
        var out: [(Point2, Point2)] = []
        var seen = Set<String>()
        for e in ends {
            guard let other = ends.filter({ $0.vertexID != e.vertexID })
                .min(by: { $0.position.distance(to: e.position) < $1.position.distance(to: e.position) }) else { continue }
            let key = e.vertexID.uuidString < other.vertexID.uuidString
                ? "\(e.vertexID)|\(other.vertexID)" : "\(other.vertexID)|\(e.vertexID)"
            if seen.insert(key).inserted { out.append((e.position, other.position)) }
        }
        return out
    }

    /// Folds one corner into another. Walls and rooms that used `from` now use `to`.
    private mutating func mergeVertex(_ from: UUID, into to: UUID) {
        guard from != to else { return }
        for i in walls.indices {
            if walls[i].start == from { walls[i].start = to }
            if walls[i].end == from { walls[i].end = to }
        }
        var seen = Set<String>()
        var kept: [Wall] = []
        var removed = Set<UUID>()
        for w in walls {
            let key = w.start.uuidString < w.end.uuidString ? "\(w.start)|\(w.end)" : "\(w.end)|\(w.start)"
            if w.start == w.end || seen.contains(key) {
                removed.insert(w.id)
            } else {
                seen.insert(key)
                kept.append(w)
            }
        }
        walls = kept
        openings.removeAll { removed.contains($0.wallID) }
        for r in rooms.indices { rooms[r].vertexIDs = rooms[r].vertexIDs.map { $0 == from ? to : $0 } }
        vertices.removeAll { $0.id == from }
    }

    /// Makes rooms from any newly enclosed areas, leaving existing rooms alone.
    public mutating func adoptNewRooms() {
        // First bring the rooms there are into line with the walls, then make rooms of what is new.
        syncRoomsToWalls()
        // A balcony or deck only outlined (or estimated) doesn't stop walls around it becoming a room:
        // that room is the same outdoor area, measured, and takes its place.
        let existing = rooms.filter { !$0.isOutdoorArea }.map { polygon(of: $0) }
        var added = false
        var made = Set<UUID>()
        for ring in PlanTopology.faces(vertices: vertices, walls: walls) {
            let key = Set(ring)
            if rooms.contains(where: { Set($0.vertexIDs) == key }) { continue }
            let poly = ring.compactMap { point($0) }
            guard poly.count >= 3 else { continue }
            // Skip an area that an existing room already covers.
            let c = Geometry.centroid(poly)
            if Geometry.contains(poly, c), existing.contains(where: { Geometry.contains($0, c) }) { continue }
            var room = Room(name: "", kind: .other, vertexIDs: ring)
            if let e = Geometry.orientedExtents(poly), e.width < 1.6, e.length > 2.5 * e.width { room.kind = .hallway }
            room.showSize = Floor.showsSize(kind: room.kind, area: Geometry.area(poly))
            rooms.append(room)
            made.insert(room.id)
            added = true
        }
        absorbOutdoorSections(newRooms: made)
        if added { renumberRooms() }
    }

    /// Whether a room of this kind and area prints its size unless the user says otherwise.
    public static func showsSize(kind: RoomKind, area: Double) -> Bool {
        kind.showsSizeByDefault && area >= 1.5
    }

    /// Closes the gap between two loose wall ends. Walls that would meet at a corner are both run on
    /// until they do; otherwise a straight wall joins them. New walls are marked as assumed.
    @discardableResult
    public mutating func joinEnds(_ a: UUID, _ b: UUID) -> Bool {
        let ends = looseEnds
        guard a != b, let ea = ends.first(where: { $0.vertexID == a }),
              let eb = ends.first(where: { $0.vertexID == b }) else { return false }
        let before = self
        let wallA = walls.first(where: { $0.start == a || $0.end == a })?.id
        let wallB = walls.first(where: { $0.start == b || $0.end == b })?.id
        let gap = eb.position - ea.position
        let dist = gap.length
        var joined = false
        if dist < 0.02 {
            mergeVertex(b, into: a)
            joined = true
        } else {
            let cross = ea.direction.cross(eb.direction)
            if abs(cross) > 0.3 {
                // The two walls would meet at a corner: pu + du·t = pv + dv·s.
                let t = gap.cross(eb.direction) / cross
                let s = gap.cross(ea.direction) / cross
                let limit = dist * 3 + 1
                if t >= -0.5, s >= -0.5, t <= limit, s <= limit, let i = vertexIndex(a) {
                    vertices[i].position = ea.position + ea.direction * t
                    mergeVertex(b, into: a)
                    // The two walls now carry a stretch nobody scanned.
                    for w in walls.indices {
                        if walls[w].id == wallA, t > 0.3 { walls[w].isAssumed = true }
                        if walls[w].id == wallB, s > 0.3 { walls[w].isAssumed = true }
                    }
                    joined = true
                }
            }
        }
        if !joined {
            let like = walls.first(where: { $0.start == a || $0.end == a })
            walls.append(Wall(start: a, end: b, thickness: like?.thickness ?? 0.11, height: like?.height ?? 2.7, isAssumed: true))
        }
        reproject(openingsFrom: before, moving: { $0 })
        adoptNewRooms()
        return true
    }

    /// Runs a loose wall end on until it meets the wall in front of it, within `maxGap` metres.
    @discardableResult
    public mutating func extendEnd(_ id: UUID, maxGap: Double) -> Bool {
        guard let hit = wallAhead(of: id, maxGap: maxGap) else { return false }
        return applyExtension(id, hit: hit)
    }

    private func wallAhead(of id: UUID, maxGap: Double) -> (wall: UUID, point: Point2, distance: Double)? {
        guard let e = looseEnds.first(where: { $0.vertexID == id }) else { return nil }
        var best: (UUID, Point2, Double)?
        for w in walls where w.start != id && w.end != id && !w.isDivider {
            guard case let (a, b)? = ends(of: w) else { continue }
            let seg = b - a
            let denom = e.direction.cross(seg)
            guard abs(denom) > 1e-6 else { continue }
            let t = (a - e.position).cross(seg) / denom
            let s = (a - e.position).cross(e.direction) / denom
            guard t > 0.02, t <= maxGap, s >= -0.02, s <= 1.02 else { continue }
            if best == nil || t < best!.2 { best = (w.id, e.position + e.direction * t, t) }
        }
        return best.map { (wall: $0.0, point: $0.1, distance: $0.2) }
    }

    private mutating func applyExtension(_ id: UUID, hit: (wall: UUID, point: Point2, distance: Double)) -> Bool {
        guard let target = wall(hit.wall), case let (a, b)? = ends(of: target), let i = vertexIndex(id) else { return false }
        let before = self
        let runOn = walls.first(where: { $0.start == id || $0.end == id })?.id
        if hit.point.distance(to: a) < 0.15 {
            vertices[i].position = a
            mergeVertex(id, into: target.start)
        } else if hit.point.distance(to: b) < 0.15 {
            vertices[i].position = b
            mergeVertex(id, into: target.end)
        } else {
            guard let mid = splitWall(hit.wall, at: hit.point) else { return false }
            mergeVertex(id, into: mid)
        }
        if hit.distance > 0.3, let runOn, let w = walls.firstIndex(where: { $0.id == runOn }) {
            walls[w].isAssumed = true
        }
        reproject(openingsFrom: before, moving: { $0 })
        return true
    }

    /// How far the app will close a gap by itself, in metres. It only ever runs a wall straight on
    /// or squares off a corner; it never draws a slanted wall across a gap.
    public enum Reach {
        /// A wall run on to the wall in front of it, or two walls run on to meet at a corner.
        public static let join = 3.0
        /// Two wall ends facing each other along the same line (a missed stretch of one wall).
        public static let straight = 6.0
        /// A last straight run-on, so a room that is nearly closed still gets a size. Marked as estimated.
        public static let lastResort = 12.0
    }

    /// Closes gaps by itself, nearest first, in the only three ways a real wall would close them:
    /// an open end runs straight on to the wall in front of it; two open ends on one line are joined
    /// by the missing stretch; two open ends at right angles are both run on to meet at a corner.
    /// Two ends that would need a slanted wall between them are left open. `maxGap` caps the first
    /// and third (never above `Reach.join` unless `longRuns` is set); the second goes to `Reach.straight`.
    /// Returns how many gaps it closed. Everything it adds is marked as assumed.
    @discardableResult
    public mutating func autoClose(maxGap: Double = Reach.join, longRuns: Bool = false) -> Int {
        var log: [Double] = []
        return autoClose(maxGap: maxGap, longRuns: longRuns, log: &log)
    }

    @discardableResult
    public mutating func autoClose(maxGap: Double, longRuns: Bool, log: inout [Double]) -> Int {
        enum Move {
            case pair(UUID, UUID)
            case extend(UUID)
        }
        let runOn = longRuns ? maxGap : min(maxGap, Reach.join)
        let corner = min(maxGap, Reach.join)
        let straight = min(max(maxGap, Reach.join), Reach.straight)
        var closed = 0
        for _ in 0..<200 {
            let ends = openEnds
            guard !ends.isEmpty else { break }
            var best: (Double, Move)?
            for (i, e) in ends.enumerated() {
                if let hit = wallAhead(of: e.vertexID, maxGap: runOn), hit.distance <= Reach.join || longRunFits(e, hit.distance) {
                    // Slightly preferred: a wall that simply carries on is the likeliest truth.
                    let cost = hit.distance * 0.9
                    if best == nil || cost < best!.0 { best = (cost, .extend(e.vertexID)) }
                }
                for j in (i + 1)..<max(i + 1, ends.count) {
                    let o = ends[j]
                    guard let cost = Floor.squareJoinCost(e, o, corner: corner, straight: straight) else { continue }
                    if best == nil || cost < best!.0 { best = (cost, .pair(e.vertexID, o.vertexID)) }
                }
            }
            guard let found = best else { break }
            let ok: Bool
            switch found.1 {
            case .pair(let a, let b):
                levelUp(a, b)
                ok = joinEnds(a, b)
            case .extend(let id): ok = extendEnd(id, maxGap: runOn)
            }
            guard ok else { break }
            closed += 1
            log.append(found.0)
            adoptNewRooms()
        }
        adoptNewRooms()
        return closed
    }

    /// A last-resort run-on (longer than `Reach.join`) only carries a wall that runs square to the level (within 5°)
    /// and never runs beside another wall under 60 cm away: a short slanted piece run on for metres is a diagonal
    /// across the room, and two lines that close a strip nobody can stand in (93 Clarke St).
    func longRunFits(_ e: LooseEnd, _ length: Double) -> Bool {
        if let main = PlanQuality.mainDirection(self) {
            let t = abs(PlanQuality.turn(PlanQuality.folded(e.direction), from: main))
            if min(t, 90 - t) > 5 { return false }
        }
        let far = e.position + e.direction * length
        for w in walls where !w.isDivider {
            guard case let (a, b)? = ends(of: w), a.distance(to: b) > 0.3 else { continue }
            let d = (b - a).normalized
            guard abs(d.cross(e.direction)) < 0.17 else { continue }
            let gap = abs((e.position - a).cross(d))
            guard gap > 0.05, gap < 0.6 else { continue }
            // How much of the run-on lies alongside it.
            let t0 = (e.position - a).dot(d), t1 = (far - a).dot(d), span = a.distance(to: b)
            let overlap = min(max(t0, t1), span) - max(min(t0, t1), 0)
            if overlap > length / 2 { return false }
        }
        return true
    }

    /// For two open ends pointing the same way, runs the one that stops short straight on until it
    /// is level with the other, so the wall that joins them is square to both.
    private mutating func levelUp(_ a: UUID, _ b: UUID) {
        let ends = looseEnds
        guard let ea = ends.first(where: { $0.vertexID == a }), let eb = ends.first(where: { $0.vertexID == b }),
              ea.direction.dot(eb.direction) > 0.996 else { return }
        let along = (eb.position - ea.position).dot(ea.direction)
        guard abs(along) > 0.02 else { return }
        let lagging = along > 0 ? ea : eb
        guard let i = vertexIndex(lagging.vertexID) else { return }
        let before = self
        vertices[i].position = vertices[i].position + lagging.direction * abs(along)
        if abs(along) > 0.3, let w = walls.firstIndex(where: { $0.start == lagging.vertexID || $0.end == lagging.vertexID }) {
            walls[w].isAssumed = true
        }
        reproject(openingsFrom: before, moving: { $0 })
    }

    /// The length of wall needed to join two open ends squarely, or nil if they could only be joined
    /// by a slanted wall or are too far apart. Straight: the ends face each other on one line (within
    /// 5°). Corner: the two walls, run on, meet at close to a right angle.
    static func squareJoinCost(_ e: LooseEnd, _ o: LooseEnd, corner: Double, straight: Double) -> Double? {
        let gap = o.position - e.position
        let d = gap.length
        if d < 0.02 { return 0 }
        let cross = e.direction.cross(o.direction), dot = e.direction.dot(o.direction)
        // Facing each other along one line.
        if dot < -0.996 {
            let along = gap.dot(e.direction), across = abs(gap.cross(e.direction))
            if along > 0, along <= straight, across <= 0.2 { return along }
            return nil
        }
        // Side by side and pointing the same way (a room whose end wall was never seen): the end wall
        // joins them squarely, once the wall that stops short is run on level with the other.
        if dot > 0.996 {
            let along = abs(gap.dot(e.direction)), across = abs(gap.cross(e.direction))
            // The run-on is never longer than the end wall it leads to: two walls far apart along
            // their own line are different rooms, not one room missing its end.
            if across > 0.3, across <= straight, along <= min(corner, across) { return across + along }
            return nil
        }
        // Meeting at a right-angled corner (within about 12° of square).
        if abs(cross) > 0.978 {
            let t = gap.cross(o.direction) / cross
            let s = gap.cross(e.direction) / cross
            if t >= -0.3, s >= -0.3, t <= corner, s <= corner { return abs(t) + abs(s) }
        }
        return nil
    }

    /// A very large room with wall ends stopping short inside it is usually several rooms the scan
    /// did not quite close. Each such end is run straight on to the wall in front of it (up to 3 m),
    /// which divides the room along walls that were really seen. Returns how many ends were run on.
    @discardableResult
    public mutating func splitOversizedRooms(over limit: Double = 60) -> Int {
        var done = 0
        for _ in 0..<40 {
            let big = rooms.filter { !$0.isSection && area(of: $0) > limit }.map { polygon(of: $0) }
            guard !big.isEmpty else { break }
            let inside = looseEnds.filter { end in
                let probe = end.position - end.direction * 0.05
                return big.contains { Geometry.contains($0, end.position) && Geometry.contains($0, probe) }
            }
            var moved = false
            for end in inside {
                if extendEnd(end.vertexID, maxGap: Reach.join) {
                    moved = true
                    done += 1
                    break
                }
            }
            if !moved { break }
            adoptNewRooms()
        }
        return done
    }

    /// The user has checked this wall against the house.
    public mutating func confirmWall(_ id: UUID) {
        if let i = walls.firstIndex(where: { $0.id == id }) { walls[i].isAssumed = false }
        refreshApproximate()
    }

    // MARK: Finishing the plan without a rescan

    /// The walls that run along a room's edge.
    public func walls(of room: Room) -> [Wall] {
        let ids = room.vertexIDs
        guard ids.count >= 2 else { return [] }
        var pairs = Set<String>()
        for i in ids.indices {
            let a = ids[i], b = ids[(i + 1) % ids.count]
            pairs.insert(a.uuidString < b.uuidString ? "\(a)|\(b)" : "\(b)|\(a)")
        }
        return walls.filter { w in
            pairs.contains(w.start.uuidString < w.end.uuidString ? "\(w.start)|\(w.end)" : "\(w.end)|\(w.start)")
        }
    }

    /// A room is approximate while any of its walls was filled in by the app.
    public mutating func refreshApproximate() {
        for i in rooms.indices {
            rooms[i].isApproximate = !rooms[i].isSection && walls(of: rooms[i]).contains { $0.isAssumed && !$0.isDivider }
        }
    }

    /// The user has checked this room, typed its size or rescanned it: its walls count as real.
    public mutating func confirmRoom(_ id: UUID) {
        guard let room = rooms.first(where: { $0.id == id }) else { return }
        let ids = Set(walls(of: room).map(\.id))
        for i in walls.indices where ids.contains(walls[i].id) { walls[i].isAssumed = false }
        refreshApproximate()
    }

    public var approximateRooms: [Room] { rooms.filter(\.isApproximate) }

    /// Removes short bits of wall that stick out past the rooms and enclose nothing: scanner leftovers
    /// such as a fence line or the edge of a doorway seen from inside. A stub goes only if it is joined
    /// at one end, lies outside every room, carries no door or window, and the run of stubs it belongs
    /// to is shorter than `limit` metres. A short wall inside a room (a nib, a breakfast bar) is kept.
    @discardableResult
    public mutating func removeStubs(shorterThan limit: Double = 2.5) -> Int {
        let polys = rooms.map { polygon(of: $0) }
        guard !polys.isEmpty else { return 0 }
        var roomWalls = Set<UUID>()
        for room in rooms { for w in walls(of: room) { roomWalls.insert(w.id) } }
        var removed = 0
        var budget = limit
        while budget > 0 {
            var degree: [UUID: Int] = [:]
            for w in walls {
                degree[w.start, default: 0] += 1
                degree[w.end, default: 0] += 1
            }
            var found: (index: Int, free: UUID, length: Double)?
            for (i, w) in walls.enumerated() {
                if roomWalls.contains(w.id) || w.isDivider { continue }
                let startFree = (degree[w.start] ?? 0) == 1, endFree = (degree[w.end] ?? 0) == 1
                if startFree == endFree { continue }   // joined at both ends, or at neither
                guard let a = point(w.start), let b = point(w.end) else { continue }
                let length = a.distance(to: b)
                if length >= budget { continue }
                if openings.contains(where: { $0.wallID == w.id }) { continue }
                let free = startFree ? a : b
                let mid = Point2((a.x + b.x) / 2, (a.y + b.y) / 2)
                if polys.contains(where: { Geometry.contains($0, free) || Geometry.contains($0, mid) }) { continue }
                found = (i, startFree ? w.start : w.end, length)
                break
            }
            guard let stub = found else { break }
            walls.remove(at: stub.index)
            vertices.removeAll { $0.id == stub.free }
            budget -= stub.length
            removed += 1
        }
        return removed
    }

    /// Finishes the plan by itself, so rooms have sizes without anyone going back to scan. Gaps are
    /// closed only squarely (see `autoClose`): first the short ones, then, for ends still open, a
    /// straight run-on of up to 12 m to the wall in front. Ends with nothing in front of them stay
    /// open rather than being joined by a slanted wall. Rooms it had to guess a wall for are marked
    /// approximate. Returns true if it changed anything.
    @discardableResult
    public mutating func completePlan() -> Bool {
        var log: [Double] = []
        return completePlan(log: &log)
    }

    @discardableResult
    public mutating func completePlan(log: inout [Double]) -> Bool {
        let before = self
        if !(openEnds.isEmpty && !rooms.isEmpty) {
            autoClose(maxGap: Reach.join, longRuns: false, log: &log)
        }
        if !openEnds.isEmpty {
            autoClose(maxGap: Reach.straight, longRuns: false, log: &log)
        }
        if !openEnds.isEmpty {
            autoClose(maxGap: Reach.lastResort, longRuns: true, log: &log)
        }
        adoptNewRooms()
        closeDoorWalls()
        splitOversizedRooms()
        removeStubs()
        markBalconies()
        nameRoomsFromContents()
        renumberRooms()   // every room leaves with a label as well as a size
        refreshApproximate()
        return self != before
    }

    /// A room still called plain "Room" takes its type from what is in it: a bed, a toilet, kitchen
    /// appliances, a sofa, a flight of stairs.
    public mutating func nameRoomsFromContents() {
        for i in rooms.indices where rooms[i].kind == .other && !rooms[i].isSection {
            guard rooms[i].name.isEmpty || PlanNames.isAutomatic(rooms[i].name) else { continue }
            let poly = polygon(of: rooms[i])
            guard poly.count >= 3 else { continue }
            let inside = icons.filter { Geometry.contains(poly, $0.position) }.map(\.symbol)
            var kind: RoomKind?
            if inside.contains("stairs") || inside.contains("stairs.down") { kind = Geometry.area(poly) < 12 ? .stairs : nil }
            if kind == nil, inside.contains("bed.double.fill") { kind = .bedroom }
            if kind == nil, inside.contains("toilet.fill") || inside.contains("bathtub.fill") || inside.contains("shower.fill") { kind = .bathroom }
            if kind == nil, inside.contains("washer.fill") || inside.contains("dryer.fill") { kind = .laundry }
            if kind == nil { kind = guessedKind(inside: poly) }
            if let kind, kind != .other {
                rooms[i].kind = kind
                rooms[i].name = ""
                rooms[i].showSize = Floor.showsSize(kind: kind, area: Geometry.area(poly))
            }
        }
    }
}

extension Project {
    /// Finishes every level. See `Floor.completePlan`.
    @discardableResult
    public mutating func completePlans() -> Bool {
        var changed = false
        for i in floors.indices where !floors[i].walls.isEmpty {
            if floors[i].completePlan() { changed = true }
        }
        return changed
    }

    /// Rooms whose size is an estimate, with the level each is on.
    public var approximateRooms: [(floor: Int, room: Room)] {
        floors.enumerated().flatMap { i, f in f.approximateRooms.map { (floor: i, room: $0) } }
    }
}

public enum ApproximateText {
    /// "2 rooms are approximate because the scanner couldn't complete them: Bed 3, Deck."
    public static func summary(_ names: [String]) -> String {
        let n = names.count
        let list = names.joined(separator: ", ")
        return n == 1
            ? "1 room is approximate because the scanner couldn't complete it: \(list)."
            : "\(n) rooms are approximate because the scanner couldn't complete them: \(list)."
    }

    public static func name(_ room: Room) -> String { room.name.isEmpty ? room.kind.title : room.name }
}
