import Foundation

// What a scan leaves behind that the agent should never have to fix by hand: crooked fixtures,
// wall ends that nearly meet, tiny leftover rooms and floating bits of wall, and wet rooms that
// must never be read as open plan. All offline, all cautious: when in doubt, left as scanned.

extension FixtureSymbols {
    /// Fixtures, appliances and joinery that stand against a wall, with their back to it.
    public static let wallBound: Set<String> = [
        "toilet.fill", "bathtub.fill", "shower.fill", "sink.fill", "sink.kitchen", "vanity.double",
        "stove.fill", "oven.fill", "refrigerator.fill", "dishwasher.fill", "washer.fill", "dryer.fill",
        "cabinet.fill", "robe.builtin", "pantry.builtin", "store.builtin", "joinery.builtin",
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
            guard FixtureSymbols.wallBound.contains(icon.symbol) else { continue }
            if roomIDs != nil, !scope.contains(where: { Geometry.contains($0, icon.position) }) { continue }
            guard let fit = wallFit(for: icon) else { continue }
            let moved = fit.position.distance(to: icon.position) > 0.002
            let turned = abs(fit.rotation - icon.rotation) > 0.0005
            guard moved || turned || fit.swap else { continue }
            var out = icon
            if fit.swap { out.width = icon.depth; out.depth = icon.width }
            out.rotation = fit.rotation
            out.position = fit.position
            icons[i] = out
            changed += 1
        }
        return changed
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

    // MARK: Wall ends that nearly meet

    /// Joins pairs of loose wall ends that nearly meet, and runs a loose end on to the wall just in
    /// front of it. A real stepped facade is left alone: only gaps under `joinWithin` metres are shut.
    @discardableResult
    public mutating func autoJoinNearEnds(joinWithin: Double = 0.4, runOn: Double = 1.2) -> Int {
        var done = 0
        for _ in 0..<16 {
            let ends = openEnds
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
        var removed = 0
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
            guard sliver || standsAlone else { continue }
            removeLeftoverRoom(room.id)
            removed += 1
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
        for (_, group) in members {
            let corners = Set(group.flatMap { [$0.start, $0.end] })
            guard corners.isDisjoint(with: inRooms) else { continue }
            let total = group.reduce(0.0) { sum, w in sum + (ends(of: w).map { $0.0.distance(to: $0.1) } ?? 0) }
            if total < 4 { drop.formUnion(group.map(\.id)) }
        }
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
        return lines
    }
}
