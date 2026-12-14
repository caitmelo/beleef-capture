import Foundation

// What a scan leaves behind that the agent should never have to fix by hand: crooked fixtures,
// wall ends that nearly meet, tiny leftover rooms and floating bits of wall, and wet rooms that
// must never be read as open plan. All offline, all cautious: when in doubt, left as scanned.

extension FixtureSymbols {
    /// Fixtures, appliances and joinery that stand against a wall, with their back to it.
    public static let wallBound: Set<String> = [
        "toilet.fill", "bathtub.fill", "shower.fill", "sink.fill", "sink.kitchen", "vanity.double",
        "stove.fill", "oven.fill", "refrigerator.fill", "dishwasher.fill", "washer.fill", "dryer.fill",
        "cabinet.fill", "robe.builtin", "pantry.builtin", "linen.builtin", "store.builtin", "joinery.builtin",
        "bench.builtin", "bar.builtin", "fireplace.fill", "wine.wall", "desk.reception", "rack.server",
    ]
}

extension Floor {
    // MARK: Fixtures square to their wall

    /// Turns each wall-bound fixture so its back is against the nearest wall, square to it (0, 90, 180
    /// or 270° when the wall is square to the page), and moves it flush to that wall. Things standing
    /// in the middle of a room are left alone. With `roomIDs`, only fixtures inside those rooms.
    /// Returns how many were changed.
    @discardableResult
    public mutating func straightenFixtures(in roomIDs: Set<UUID>? = nil) -> Int {
        var scope: [[Point2]] = []
        if let roomIDs { scope = rooms.filter { roomIDs.contains($0.id) }.map { polygon(of: $0) } }
        var changed = 0
        for i in icons.indices {
            let icon = icons[i]
            let isStairs = icon.symbol.hasPrefix("stairs") && icon.symbol != "stairs.spiral"
            guard isStairs || FixtureSymbols.wallBound.contains(icon.symbol) else { continue }
            if roomIDs != nil, !scope.contains(where: { Geometry.contains($0, icon.position) }) { continue }
            // A flight of stairs is turned square to the nearest wall; it is never moved.
            if isStairs {
                if let turn = stairRotation(for: icon) {
                    icons[i].rotation = turn
                    changed += 1
                }
                continue
            }
            guard let fit = wallFit(for: icon) else { continue }
            let moved = fit.position.distance(to: icon.position) > 0.002
            let turned = abs(fit.rotation - icon.rotation) > 0.0005
            guard moved || turned || fit.swap else { continue }
            // Already square to the wall and close to it (within 15 cm and 1°): leave it exactly as placed,
            // so a tidy never nudges or flips fixtures on a plan that is already right.
            let off90 = abs((fit.rotation - icon.rotation).remainder(dividingBy: .pi / 2))
            if off90 < 0.0175, fit.position.distance(to: icon.position) <= 0.15 { continue }
            var out = icon
            if fit.swap { out.width = icon.depth; out.depth = icon.width }
            out.rotation = fit.rotation
            out.position = fit.position
            icons[i] = out
            changed += 1
        }
        return changed
    }

    /// The turn that makes a flight of stairs square to the wall beside it (or to the page), when it is
    /// within 12° of that already: crooked treads straighten, a real diagonal stair is left alone.
    private func stairRotation(for icon: PlacedIcon) -> Double? {
        var base = 0.0
        if let w = nearestWall(to: icon.position, within: 3), !w.isDivider, case let (a, b)? = ends(of: w), a.distance(to: b) >= 1 {
            let d = (b - a).normalized
            base = atan2(d.y, d.x)
        }
        var best: (gap: Double, delta: Double)?
        for k in 0..<4 {
            let delta = StairShape.wrapped(base + Double(k) * .pi / 2 - icon.rotation)
            if best == nil || abs(delta) < abs(best!.delta) { best = (abs(delta), delta) }
        }
        guard let pick = best, pick.gap > 0.0005, pick.gap <= 0.21 else { return nil }
        return icon.rotation + pick.delta
    }

    /// Where a fixture should be to sit square and flush against the wall it is nearest, or nil when
    /// it isn't against a wall.
    private func wallFit(for icon: PlacedIcon) -> (rotation: Double, swap: Bool, position: Point2)? {
        let c = icon.position
        var best: (a: Point2, b: Point2, thickness: Double, dist: Double)?
        for w in walls where !w.isDivider {
            guard case let (a, b)? = ends(of: w) else { continue }
            let len = a.distance(to: b)
            guard len > 0.3 else { continue }
            let dir = (b - a) / len
            let along = (c - a).dot(dir)
            let reach = max(icon.width, icon.depth) / 2
            guard along >= -reach * 0.5, along <= len + reach * 0.5 else { continue }
            let dist = abs((c - a).dot(dir.perpendicular))
            if best == nil || dist < best!.dist { best = (a, b, w.thickness, dist) }
        }
        guard let hit = best else { return nil }
        let dir = (hit.b - hit.a).normalized
        let perp = dir.perpendicular
        // The wall is on the side the icon's centre is not.
        let n = (c - hit.a).dot(perp) > 0 ? -perp : perp
        let ax = Point2(cos(icon.rotation), sin(icon.rotation)), ay = Point2(-sin(icon.rotation), cos(icon.rotation))
        let swap = abs(ax.dot(n)) > abs(ay.dot(n))
        let facing = swap ? icon.width : icon.depth
        let gap = hit.dist - hit.thickness / 2 - facing / 2
        guard gap <= 0.4, gap >= -0.3 else { return nil }
        // The back (the top of the drawing) points at the wall.
        var rotation = atan2(n.x, -n.y)
        let degrees = rotation * 180 / .pi
        let square = (degrees / 90).rounded() * 90
        if abs(degrees - square) <= 6 { rotation = square * .pi / 180 }
        let shift = hit.dist - (hit.thickness / 2 + facing / 2)
        return (rotation, swap, c + n * shift)
    }

    // MARK: Wet rooms

    /// A bathroom, WC, amenities, powder room, laundry, or any room with a toilet, bath or shower in
    /// it. Never read as open plan, never given a kitchen or a lounge.
    public func isWetOrAmenity(_ room: Room) -> Bool {
        let wet: Set<RoomKind> = [.bathroom, .ensuite, .wc, .laundry]
        if wet.contains(room.kind) { return true }
        let name = room.name.lowercased()
        for word in ["amenit", "toilet", "wc", "bath", "powder", "shower", "ensuite", "laundry", "restroom"] where name.contains(word) {
            return true
        }
        let poly = polygon(of: room)
        guard poly.count >= 3 else { return false }
        return icons.contains { ["toilet.fill", "bathtub.fill", "shower.fill"].contains($0.symbol) && Geometry.contains(poly, $0.position) }
    }

    // MARK: A powder room inside a bigger room

    /// A toilet and basin standing in one end of a big room (amenities that share a space with a meeting
    /// room, say) get a divider, so the powder room is its own room and no wet fixture sits in the
    /// meeting room. Only plain rectangular rooms over `minArea`. Returns how many were split.
    @discardableResult
    public mutating func separatePowderRooms(minArea: Double = 12) -> Int {
        let wetSymbols: Set<String> = ["toilet.fill", "sink.fill", "vanity.double", "bathtub.fill", "shower.fill", "screen.glass"]
        var made = 0
        for room in rooms where !room.isSection && !room.isVoid && !room.kind.isExternal {
            guard let current = rooms.first(where: { $0.id == room.id }) else { continue }
            let poly = polygon(of: current)
            guard poly.count >= 3, area(of: current) >= minArea else { continue }
            let wet = icons.filter { wetSymbols.contains($0.symbol) && Geometry.contains(poly, $0.position) }
            guard wet.contains(where: { $0.symbol == "toilet.fill" }) else { continue }
            let xs = poly.map(\.x), ys = poly.map(\.y)
            guard let loX = xs.min(), let hiX = xs.max(), let loY = ys.min(), let hiY = ys.max() else { continue }
            // Plain rectangles only: the room fills its box.
            guard area(of: current) >= (hiX - loX) * (hiY - loY) * 0.9 else { continue }
            let fx = wet.map { $0.position.x - max($0.width, $0.depth) / 2 }.min() ?? loX
            let tx = wet.map { $0.position.x + max($0.width, $0.depth) / 2 }.max() ?? hiX
            let fy = wet.map { $0.position.y - max($0.width, $0.depth) / 2 }.min() ?? loY
            let ty = wet.map { $0.position.y + max($0.width, $0.depth) / 2 }.max() ?? hiY
            // What belongs to the rest of the room (a meeting table, chairs, a desk) never ends up in the powder room.
            let dry = icons.filter { !wetSymbols.contains($0.symbol) && Geometry.contains(poly, $0.position)
                && !FixtureSymbols.isBuiltIn($0.symbol) && !$0.symbol.hasPrefix("stairs") }.map(\.position)
            func clear(_ a: Point2, _ b: Point2) -> Bool {
                let x0 = min(a.x, b.x), x1 = max(a.x, b.x), y0 = min(a.y, b.y), y1 = max(a.y, b.y)
                return !dry.contains { $0.x > x0 && $0.x < x1 && $0.y > y0 && $0.y < y1 }
            }
            // A cut across the room, past the fixtures and a door's width from them, leaving a real room on the far side.
            func cut(_ lo: Double, _ hi: Double, _ from: Double, _ to: Double) -> Double? {
                let span = hi - lo
                if from - lo <= 1.0, hi - to >= 2.5 {
                    let c = to + 0.9
                    return (c - lo >= 1.2 && c - lo <= span * 0.6 && hi - c >= 2.0) ? c : nil
                }
                if hi - to <= 1.0, from - lo >= 2.5 {
                    let c = from - 0.9
                    return (hi - c >= 1.2 && hi - c <= span * 0.6 && c - lo >= 2.0) ? c : nil
                }
                return nil
            }
            var line: (Point2, Point2)?
            var smallest = Double.greatestFiniteMagnitude
            let wetMid = Point2((fx + tx) / 2, (fy + ty) / 2)
            if let c = cut(loX, hiX, fx, tx), clear(Point2(wetMid.x < c ? loX : c, loY), Point2(wetMid.x < c ? c : hiX, hiY)) {
                let part = min(c - loX, hiX - c) * (hiY - loY)
                if part < smallest { smallest = part; line = (Point2(c, loY), Point2(c, hiY)) }
            }
            if let c = cut(loY, hiY, fy, ty), clear(Point2(loX, wetMid.y < c ? loY : c), Point2(hiX, wetMid.y < c ? c : hiY)) {
                let part = min(c - loY, hiY - c) * (hiX - loX)
                if part < smallest { smallest = part; line = (Point2(loX, c), Point2(hiX, c)) }
            }
            guard let line else {
                // No clean cut across: the powder room is the corner the fixtures stand in, drawn as a zone.
                var x0 = fx - 0.4, x1 = tx + 0.4, y0 = fy - 0.4, y1 = ty + 0.4
                if x0 - loX < 1.2 { x0 = loX }
                if hiX - x1 < 1.2 { x1 = hiX }
                if y0 - loY < 1.2 { y0 = loY }
                if hiY - y1 < 1.2 { y1 = hiY }
                x0 = max(x0, loX); x1 = min(x1, hiX); y0 = max(y0, loY); y1 = min(y1, hiY)
                let size = (x1 - x0) * (y1 - y0)
                guard size >= 1.5, size <= 8, clear(Point2(x0, y0), Point2(x1, y1)),
                      !rooms.contains(where: { $0.isSection && Geometry.contains(polygon(of: $0), wetMid) }),
                      let id = addSection(from: Point2(x0, y0), to: Point2(x1, y1), name: "Powder Room"),
                      let i = rooms.firstIndex(where: { $0.id == id }) else { continue }
                rooms[i].kind = .wc
                rooms[i].showSize = true
                rooms[i].countInInternal = true
                made += 1
                continue
            }
            guard let split = splitRoom(current.id, from: line.0, to: line.1) else { continue }
            for id in split.rooms {
                guard let part = rooms.first(where: { $0.id == id }) else { continue }
                let inside = polygon(of: part)
                if wet.contains(where: { Geometry.contains(inside, $0.position) }) {
                    setKind(.wc, of: id)
                    if let i = rooms.firstIndex(where: { $0.id == id }) { rooms[i].name = "Powder Room"; rooms[i].showSize = true }
                } else if let i = rooms.firstIndex(where: { $0.id == id }) {
                    // The other part is not wet, whatever the whole room was called.
                    let name = rooms[i].name.lowercased()
                    if isWetOrAmenity(rooms[i]) || ["amenit", "toilet", "wc", "bath", "powder"].contains(where: { name.contains($0) }) {
                        setKind(.other, of: id)
                        rooms[i].name = ""
                    }
                }
            }
            renumberRooms()
            made += 1
        }
        return made
    }

    // MARK: Wall ends that nearly meet

    /// Joins pairs of loose wall ends that nearly meet, and runs a loose end on to the wall just in
    /// front of it. A real stepped facade is left alone: only gaps under `joinWithin` metres are shut.
    @discardableResult
    public mutating func autoJoinNearEnds(joinWithin: Double = 0.4, runOn: Double = 1.2) -> Int {
        var done = 0
        let unsure = unsureWallIDs
        for _ in 0..<16 {
            // A wall kept from a small stretch scanned on its own is left where it was scanned until it is checked.
            let ends = unsure.isEmpty ? openEnds : openEnds.filter { e in
                !walls.contains { unsure.contains($0.id) && ($0.start == e.vertexID || $0.end == e.vertexID) }
            }
            guard !ends.isEmpty else { break }
            var best: (a: UUID, b: UUID, d: Double)?
            for i in ends.indices {
                for j in (i + 1)..<max(i + 1, ends.count) {
                    let a = ends[i], b = ends[j]
                    let sameWall = walls.contains { ($0.start == a.vertexID && $0.end == b.vertexID) || ($0.start == b.vertexID && $0.end == a.vertexID) }
                    if sameWall { continue }
                    let d = a.position.distance(to: b.position)
                    if d <= joinWithin, best == nil || d < best!.d { best = (a.vertexID, b.vertexID, d) }
                }
            }
            if let pair = best, joinEnds(pair.a, pair.b) {
                done += 1
                continue
            }
            var ran = false
            for end in ends {
                if extendEnd(end.vertexID, maxGap: runOn) { ran = true; done += 1; break }
            }
            if !ran { break }
        }
        return done
    }

    // MARK: Leftovers

    /// Takes a leftover room away in one step: the room, the walls only it used, the doors in them and
    /// the fixtures inside it. Walls it shares with a neighbour stay with the neighbour.
    public mutating func removeLeftoverRoom(_ roomID: UUID) {
        guard let room = rooms.first(where: { $0.id == roomID }) else { return }
        let poly = polygon(of: room)
        let own = Set(wallsOnlyUsed(by: room))
        openings.removeAll { own.contains($0.wallID) }
        walls.removeAll { own.contains($0.id) }
        if poly.count >= 3 { icons.removeAll { !$0.isShape && Geometry.contains(poly, $0.position) } }
        rooms.removeAll { $0.id == roomID }
        checks?.removeAll { $0.roomID == roomID }
        pruneVertices()
        _ = syncRoomsToWalls()
        renumberRooms()
        refreshApproximate()
    }

    /// Tiny crooked "approximate" corridors and halls the scan left beside a room, small approximate
    /// rooms standing on their own with no door and nothing in them, and floating bits of wall that
    /// belong to no room. Returns how many things went.
    @discardableResult
    public mutating func cleanLeftovers() -> Int {
        // Never empty a level: if the clean-up would take away more than 30% of the walls or the room area,
        // none of it is applied and the level stays as it was.
        let before = self
        let removed = cleanLeftoversUnguarded()
        if removed > 0, lostTooMuch(from: before) || !PlanGate.floorFailures(self, against: before).isEmpty {
            self = before
            return 0
        }
        return removed
    }

    private mutating func cleanLeftoversUnguarded() -> Int {
        var removed = 0
        // Leftovers are small next to the level they sit on. On a level with one room, or none, nothing is "left over".
        let roomCount = rooms.filter { !$0.isSection && !$0.isVoid }.count
        let totalArea = rooms.filter { !$0.isSection && !$0.isVoid }.reduce(0.0) { $0 + area(of: $1) }
        func small(_ size: Double) -> Bool { roomCount >= 2 && size <= totalArea * 0.3 }
        let kinds: Set<RoomKind> = [.hallway, .other, .storage, .entry]
        let plain: Set<String> = ["core", "hall", "corridor", "lobby", "room"]
        for room in rooms where room.isApproximate && !room.isSection && !room.isVoid && kinds.contains(room.kind) {
            guard rooms.contains(where: { $0.id == room.id }) else { continue }
            let name = room.name.lowercased().trimmingCharacters(in: .decimalDigits.union(.whitespaces))
            guard room.name.isEmpty || PlanNames.isAutomatic(room.name) || plain.contains(name) else { continue }
            let poly = polygon(of: room)
            guard poly.count >= 3, let e = Geometry.orientedExtents(poly) else { continue }
            let size = area(of: room)
            let roomWalls = walls(of: room)
            let own = Set(wallsOnlyUsed(by: room))
            let sliver = e.width < 0.9 && size < 3
            let standsAlone = size < 6 && own.count == roomWalls.count
                && !openings.contains { o in roomWalls.contains { $0.id == o.wallID } }
                && !icons.contains { Geometry.contains(poly, $0.position) }
            guard (sliver || standsAlone), small(size) else { continue }
            removeLeftoverRoom(room.id)
            removed += 1
        }
        // Rooms that cannot be real: a lounge 0.7 m wide, an accessible WC box with no toilet, a hall that
        // touches nothing else. Never one with a fixture in it or a door.
        let habitable: Set<RoomKind> = [.living, .dining, .family, .kitchen, .entry, .other, .study, .bedroom]
        for room in rooms where !room.isSection && !room.isVoid {
            guard rooms.contains(where: { $0.id == room.id }) else { continue }
            let poly = polygon(of: room)
            guard poly.count >= 3, let e = Geometry.orientedExtents(poly) else { continue }
            let size = area(of: room)
            let roomWalls = walls(of: room)
            let hasDoor = openings.contains { o in roomWalls.contains { $0.id == o.wallID } }
            let hasThing = icons.contains { !$0.isShape && Geometry.contains(poly, $0.position) }
            let automatic = room.name.isEmpty || PlanNames.isAutomatic(room.name)
            let own = Set(wallsOnlyUsed(by: room))
            var junk = false
            if habitable.contains(room.kind), automatic, e.width < 1.0, size < 2.5, !hasThing { junk = true }
            if room.isApproximate, room.kind == .wc, size < 6, !hasDoor,
               !icons.contains(where: { $0.symbol == "toilet.fill" && Geometry.contains(poly, $0.position) }) { junk = true }
            if room.isApproximate, [.hallway, .other].contains(room.kind), size < 25, !hasDoor, !hasThing,
               own.count == roomWalls.count, automatic || room.name.lowercased().contains("hall") { junk = true }
            if junk, small(size) {
                removeLeftoverRoom(room.id)
                removed += 1
            }
        }
        // Glass that sticks out into a room with a free end, or hangs on nothing: made up by the mesh.
        var glassDegree: [UUID: Int] = [:]
        for w in walls { glassDegree[w.start, default: 0] += 1; glassDegree[w.end, default: 0] += 1 }
        let ringIDs = Set(rooms.flatMap { walls(of: $0).map(\.id) })
        let strayGlass = walls.filter {
            $0.isGlass && !ringIDs.contains($0.id) && ((glassDegree[$0.start] ?? 0) <= 1 || (glassDegree[$0.end] ?? 0) <= 1)
        }.map(\.id)
        if !strayGlass.isEmpty {
            let gone = Set(strayGlass)
            openings.removeAll { gone.contains($0.wallID) }
            walls.removeAll { gone.contains($0.id) }
            checks?.removeAll { $0.kind == "glass" && ($0.wallID.map { gone.contains($0) } ?? false) }
            removed += strayGlass.count
            pruneVertices()
        }
        // Floating wall that belongs to no room and is short: scan debris.
        let inRooms = Set(rooms.flatMap(\.vertexIDs))
        var parent: [UUID: UUID] = [:]
        func find(_ x: UUID) -> UUID {
            var r = x
            while let p = parent[r], p != r { r = p }
            return r
        }
        for w in walls where !w.isDivider {
            parent[w.start] = parent[w.start] ?? w.start
            parent[w.end] = parent[w.end] ?? w.end
            let a = find(w.start), b = find(w.end)
            if a != b { parent[a] = b }
        }
        var members: [UUID: [Wall]] = [:]
        for w in walls where !w.isDivider { members[find(w.start), default: []].append(w) }
        var drop = Set<UUID>()
        // Walls that never joined up (a scan whose walls are all loose) are not debris. Only small groups next
        // to a big joined-up group of walls are, and only when the level has rooms at all.
        func length(_ group: [Wall]) -> Double { group.reduce(0.0) { sum, w in sum + (ends(of: w).map { $0.0.distance(to: $0.1) } ?? 0) } }
        let biggest = members.values.map(length).max() ?? 0
        if !rooms.isEmpty, biggest >= 8 {
            for (_, group) in members {
                let corners = Set(group.flatMap { [$0.start, $0.end] })
                guard corners.isDisjoint(with: inRooms) else { continue }
                let total = length(group)
                if total < 4, total <= biggest * 0.25 { drop.formUnion(group.map(\.id)) }
            }
        }
        drop.subtract(unsureWallIDs)
        if !drop.isEmpty {
            openings.removeAll { drop.contains($0.wallID) }
            walls.removeAll { drop.contains($0.id) }
            removed += drop.count
            pruneVertices()
        }
        // A divider that stops short at one end splits nothing: it goes.
        var degree: [UUID: Int] = [:]
        for w in walls { degree[w.start, default: 0] += 1; degree[w.end, default: 0] += 1 }
        let hanging = walls.filter { $0.isDivider && ((degree[$0.start] ?? 0) <= 1 || (degree[$0.end] ?? 0) <= 1) }.map(\.id)
        if !hanging.isEmpty {
            walls.removeAll { hanging.contains($0.id) }
            removed += hanging.count
            pruneVertices()
        }
        // A short wall hanging off the plan, outside every room, carrying nothing.
        removed += removeStubs(shorterThan: 0.6)
        if removed > 0 {
            _ = syncRoomsToWalls()
            renumberRooms()
            refreshApproximate()
        }
        return removed
    }

    /// Every after-scan tidy of this kind, in order: wall ends, leftovers, then fixtures square to the
    /// walls that are left. Returns short lines for the scan's record.
    @discardableResult
    public mutating func tidyScanLeftovers() -> [String] {
        var lines: [String] = []
        let joined = autoJoinNearEnds()
        if joined > 0 { lines.append("Joined \(joined) wall end\(joined == 1 ? "" : "s")") }
        let gone = cleanLeftovers()
        if gone > 0 { lines.append("Cleared \(gone) leftover piece\(gone == 1 ? "" : "s")") }
        let fixtures = straightenFixtures()
        if fixtures > 0 { lines.append("Squared \(fixtures) fixture\(fixtures == 1 ? "" : "s") to the walls") }
        lines += applyBenchmarkRules()
        // Nothing drawn on top of anything else once the fixtures are squared to the walls.
        lines += resolveItemOverlaps()
        return lines
    }
}


extension Floor {
    /// Metres of wall drawn (dividers don't count).
    public var drawnWallLength: Double {
        walls.filter { !$0.isDivider }.reduce(0.0) { sum, w in sum + (ends(of: w).map { $0.0.distance(to: $0.1) } ?? 0) }
    }

    /// Square metres of room drawn (hand-drawn sections and voids don't count).
    public var drawnRoomArea: Double {
        rooms.filter { !$0.isSection && !$0.isVoid }.reduce(0.0) { $0 + area(of: $1) }
    }

    /// True when this level has lost more than `limit` of the wall or room area `before` had.
    public func lostTooMuch(from before: Floor, limit: Double = 0.3) -> Bool {
        let wall = before.drawnWallLength, room = before.drawnRoomArea
        if wall >= 5, drawnWallLength < wall * (1 - limit) { return true }
        if room >= 8, drawnRoomArea < room * (1 - limit) { return true }
        return false
    }
}

extension Project {
    /// A plain sentence when this plan has much less drawn than `original` (over 30% less wall or room area on
    /// any level, or fewer levels), otherwise nil. A rebuild that is emptier than what it replaces is not applied.
    public func emptierReason(than original: Project, limit: Double = 0.3) -> String? {
        if floors.count < original.floors.count {
            return "The rebuild came out with fewer levels than the original, so nothing was changed."
        }
        for (i, was) in original.floors.enumerated() where i < floors.count {
            if floors[i].lostTooMuch(from: was, limit: limit) {
                let a = Int(was.drawnWallLength.rounded()), b = Int(floors[i].drawnWallLength.rounded())
                return "The rebuild would have left \(was.name) with much less drawn (\(b) m of wall against \(a) m), so nothing was changed. The original plan is kept."
            }
        }
        return nil
    }
}
