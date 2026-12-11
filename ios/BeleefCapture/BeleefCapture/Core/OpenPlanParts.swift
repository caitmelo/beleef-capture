import Foundation

// Parts of one big open space that the walls don't separate but a buyer reads as rooms of their own.
// 1178 Forest Rd (11 Dec): the lounge at the front, the entry hall with the stair, the family and dining room up a
// few steps, and the kitchen in the corner beside it were one space with no wall between them. Split by contents
// only (fixtures, furniture), the kitchen's cooktop and ovens stood too close to the family room's sofas to cut
// straight across, and the whole space came out "Living". Each rule below draws a divider (never printed), and
// each is cautious: it needs clear signs, and a room the user named is never touched.

extension Floor {
    /// What says a part of a room is the kitchen: cooking, the fridge, a dishwasher, a kitchen sink.
    static let kitchenFittings: Set<String> = ["stove.fill", "oven.fill", "refrigerator.fill", "dishwasher.fill", "sink.kitchen"]

    /// A room the open-plan rules may divide: an indoor room the app named, not a wet room or a section.
    func dividable(_ room: Room) -> Bool {
        !room.isSection && !room.isVoid && !room.kind.isExternal && !isWetOrAmenity(room)
            && (room.name.isEmpty || PlanNames.isAutomatic(room.name))
    }

    /// The icons standing inside a polygon.
    func icons(inside poly: [Point2]) -> [PlacedIcon] {
        icons.filter { Geometry.contains(poly, $0.position) }
    }

    // MARK: Steps across the room

    /// A flight of a few steps running right across an open space (a change of floor level) parts two rooms: a
    /// divider is drawn along it. The steps must cover at least 80% of the room's width where they stand.
    @discardableResult
    public mutating func splitAtSteps(minArea: Double = 24) -> [String] {
        var made: [String] = []
        for icon in icons where icon.symbol == "steps.level" {
            guard let room = rooms.first(where: { dividable($0) && Geometry.contains(polygon(of: $0), icon.position) }),
                  area(of: room) >= minArea else { continue }
            let along = Point2(cos(icon.rotation), sin(icon.rotation))
            guard let ends = chord(of: room, through: icon.position, along: along) else { continue }
            let span = ends.0.distance(to: ends.1)
            guard span >= 1.2, icon.width >= 0.8 * span, icon.width <= span + 0.6 else { continue }
            var trial = self
            guard let split = trial.splitRoom(room.id, from: ends.0, to: ends.1) else { continue }
            let parts = split.rooms.compactMap { id in trial.rooms.first { $0.id == id } }
            guard parts.count == 2, parts.allSatisfy({ trial.area(of: $0) >= 8 }) else { continue }
            self = trial
            made.append("Steps")
        }
        return made
    }

    // MARK: A kitchen in a wing of the room

    /// Where a ray from `origin` along `dir` first meets the room's edge, ignoring the edges that start or end at
    /// the origin and edges running along the ray.
    func firstHit(of room: Room, from origin: Point2, along dir: Point2) -> Point2? {
        let poly = polygon(of: room)
        guard poly.count >= 3 else { return nil }
        var best: Double?
        for i in poly.indices {
            let a = poly[i], b = poly[(i + 1) % poly.count]
            if a.distance(to: origin) < 0.02 || b.distance(to: origin) < 0.02 { continue }
            let e = b - a
            let den = dir.cross(e)
            guard abs(den) > 1e-9 else { continue }
            let t = (a - origin).cross(e) / den
            let s = (a - origin).cross(dir) / den
            guard s >= -1e-6, s <= 1 + 1e-6, t > 0.3 else { continue }
            if best == nil || t < best! { best = t }
        }
        return best.map { origin + dir * $0 }
    }

    /// An L-shaped open space whose kitchen (cooktop, oven, fridge) stands in one wing: the wing is divided off as
    /// the Kitchen, along the line of the wall that ends at the inside corner. The wing must hold every kitchen
    /// fitting of the room and no dining table, sofa, TV or fireplace (the rest of the room has one), and be 6 m² or
    /// more and at most 60% of the room.
    @discardableResult
    public mutating func splitKitchenWings(minArea: Double = 20) -> [String] {
        var made: [String] = []
        for listed in rooms {
            // A whole open plan already called Kitchen (for the fittings in its corner) is looked at too.
            guard let room = rooms.first(where: { $0.id == listed.id }), dividable(room), area(of: room) >= minArea else { continue }
            let poly = polygon(of: room)
            let fittings = icons(inside: poly).filter { Floor.kitchenFittings.contains($0.symbol) }
            guard fittings.contains(where: { $0.symbol == "stove.fill" || $0.symbol == "oven.fill" }) else { continue }
            let total = area(of: room)
            let n = poly.count
            guard n >= 5 else { continue }
            let turning = Geometry.signedArea(poly) >= 0 ? 1.0 : -1.0
            // Cuts from each inside corner (or the free end of a wall standing into the room) along its walls.
            var cuts: [(Point2, Point2)] = []
            for i in 0..<n {
                let prev = poly[(i + n - 1) % n], here = poly[i], after = poly[(i + 1) % n]
                let inDir = here - prev, outDir = after - here
                guard inDir.length > 0.05, outDir.length > 0.05 else { continue }
                let turn = inDir.cross(outDir) * turning
                let spike = inDir.normalized.dot(outDir.normalized) < -0.95
                guard turn < -1e-6 || spike else { continue }
                for dir in [inDir.normalized, (-outDir).normalized] {
                    if let hit = firstHit(of: room, from: here, along: dir) { cuts.append((here, hit)) }
                }
            }
            var best: (trial: Floor, kitchen: UUID, size: Double)?
            for cut in cuts {
                var trial = self
                guard let split = trial.splitRoom(room.id, from: cut.0, to: cut.1) else { continue }
                let parts = split.rooms.compactMap { id in trial.rooms.first { $0.id == id } }
                guard parts.count == 2 else { continue }
                let sizes = parts.map { trial.area(of: $0) }
                // A clean cut: the two parts make the room again.
                guard abs(sizes[0] + sizes[1] - total) < 0.5 else { continue }
                guard let k = parts.indices.first(where: { j in
                    let p = trial.polygon(of: parts[j])
                    return fittings.allSatisfy { Geometry.contains(p, $0.position) }
                }) else { continue }
                // The wing has nothing of a dining or living room; the rest has.
                func lived(_ part: Room) -> Bool {
                    trial.icons(inside: trial.polygon(of: part)).contains { icon in
                        guard let use = trial.openPlanUse(of: icon) else { return false }
                        return use != .kitchen
                    }
                }
                guard !lived(parts[k]), lived(parts[1 - k]), sizes[k] >= 6, sizes[k] <= 0.6 * total, sizes[1 - k] >= 8 else { continue }
                if best == nil || sizes[k] < best!.size { best = (trial, parts[k].id, sizes[k]) }
            }
            guard let chosen = best else { continue }
            self = chosen.trial
            setKind(.kitchen, of: chosen.kitchen)
            renumberRooms()
            made.append("Kitchen")
        }
        return made
    }

    // MARK: The hall at the far end of a lounge

    /// Whether the room's edge at `p` is open to the next room there: no wall, a divider, a wall the app filled in,
    /// or a door or doorway in the wall. A window is not.
    func edgeIsOpen(of room: Room, at p: Point2) -> Bool {
        let ids = room.vertexIDs
        guard ids.count >= 3 else { return false }
        var nearest: (u: UUID, v: UUID, d: Double)?
        for i in ids.indices {
            let u = ids[i], v = ids[(i + 1) % ids.count]
            guard let a = point(u), let b = point(v) else { continue }
            let d = Geometry.distance(from: p, toSegment: a, b)
            if nearest == nil || d < nearest!.d { nearest = (u, v, d) }
        }
        guard let edge = nearest, edge.d < 0.05 else { return false }
        guard let w = walls.first(where: { ($0.start == edge.u && $0.end == edge.v) || ($0.start == edge.v && $0.end == edge.u) }) else { return true }
        if w.isDivider || w.isAssumed { return true }
        guard let a = point(w.start), let b = point(w.end) else { return false }
        let along = Geometry.projectedOffset(of: p, onto: a, b)
        return openings.contains { o in
            o.wallID == w.id && o.kind != .window && abs(o.offset - along) <= o.width / 2
        }
    }

    /// A lounge whose far end is the entry hall: one end of the room is walled on both sides for 3 m or more, the
    /// rest opens off to other rooms and holds the stair. The hall is divided off where the walls on either side
    /// first open, so the lounge is sized without it. The lounge needs a sofa, TV or fireplace; the hall part a
    /// flight of stairs and 1.5 m or more of length.
    @discardableResult
    public mutating func splitHallOffLounges(minArea: Double = 18) -> [String] {
        var made: [String] = []
        let stairs: Set<String> = ["stairs", "stairs.down", "stairs.spiral"]
        for listed in rooms {
            guard let room = rooms.first(where: { $0.id == listed.id }), dividable(room), [.living, .family, .other].contains(room.kind),
                  area(of: room) >= minArea else { continue }
            let poly = polygon(of: room)
            guard let e = Geometry.orientedExtents(poly), e.length >= 6.5, e.width >= 2.4 else { continue }
            let axis = longAxis(of: room)
            let us = poly.map { $0.dot(axis) }
            guard let lo = us.min(), let hi = us.max() else { continue }
            let across = axis.perpendicular
            let mid = Geometry.centroid(poly).dot(across)
            var best: (cut: Double, lounge: Point2)?
            for fromLow in [true, false] {
                // Walk away from this end until a side of the room opens.
                var opened: Double?
                var u = fromLow ? lo + 0.3 : hi - 0.3
                var walled = u
                while fromLow ? u < hi - 0.3 : u > lo + 0.3 {
                    let c = axis * u + across * mid
                    if Geometry.contains(poly, c), let ends = chord(of: room, through: c, along: across) {
                        if edgeIsOpen(of: room, at: ends.0) || edgeIsOpen(of: room, at: ends.1) { opened = u; break }
                        walled = u
                    }
                    u += fromLow ? 0.1 : -0.1
                }
                guard let openAt = opened else { continue }
                // The cut goes through the corner where the wall stops, not the next step of the walk.
                let corners = us.filter { min(walled, openAt) - 1e-6 <= $0 && $0 <= max(walled, openAt) + 1e-6 }
                let cut = corners.min(by: { abs($0 - walled) < abs($1 - walled) }) ?? openAt
                let lounge = fromLow ? cut - lo : hi - cut, hall = fromLow ? hi - cut : cut - lo
                guard lounge >= 3, hall >= 1.5 else { continue }
                let side = { (p: Point2) -> Bool in fromLow ? p.dot(axis) < cut : p.dot(axis) > cut }
                let inRoom = icons(inside: poly)
                let sofa = inRoom.contains { side($0.position) && ["sofa.fill", "tv.fill", "fireplace.fill"].contains($0.symbol) }
                let flight = inRoom.contains { !side($0.position) && stairs.contains($0.symbol) }
                guard sofa, flight else { continue }
                if best == nil { best = (cut, axis * (fromLow ? lo + 1 : hi - 1) + across * mid) }
            }
            guard let chosen = best else { continue }
            let c = axis * chosen.cut + across * mid
            guard let ends = chord(of: room, through: c, along: across) else { continue }
            var trial = self
            guard let split = trial.splitRoom(room.id, from: ends.0, to: ends.1) else { continue }
            let parts = split.rooms.compactMap { id in trial.rooms.first { $0.id == id } }
            guard parts.count == 2, let lounge = parts.first(where: { Geometry.contains(trial.polygon(of: $0), chosen.lounge) }),
                  let hall = parts.first(where: { $0.id != lounge.id }) else { continue }
            self = trial
            setKind(room.kind == .other ? .living : room.kind, of: lounge.id)
            // The hall the front door opens into is the entry.
            let front = walls(of: hall).contains { w in
                rooms(besideWall: w.id).count == 1 && openings.contains { $0.wallID == w.id && $0.kind != .window && $0.kind != .opening }
            }
            setKind(front ? .entry : .hallway, of: hall.id)
            renumberRooms()
            made.append(front ? "Entry" : "Hall")
        }
        return made
    }
}
