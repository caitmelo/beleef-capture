import Foundation

// Edge cases in what the scanner reports: curved walls, and rooms that may not be there at all
// (a mirror or a big window can make the scanner see a room beyond the wall).

// MARK: - Curved walls

public enum ScanCurve {
    /// Points along a circular arc from `a` to `b`, both ends included. `side` is +1 when the wall
    /// bulges to the left of the direction a → b and −1 when it bulges to the right. A radius too
    /// small for the chord is treated as a half circle. Never fewer than three points.
    public static func points(from a: Point2, to b: Point2, radius: Double, side: Double, maxStep: Double = 0.35) -> [Point2] {
        let chord = a.distance(to: b)
        guard chord > 0.05, radius.isFinite, radius > 0 else { return [a, b] }
        let r = max(radius, chord / 2)
        let half = asin(min(1, chord / (2 * r)))
        let u = (b - a).normalized
        let n = u.perpendicular * (side < 0 ? -1 : 1)
        let mid = (a + b) / 2
        let centre = mid - n * (r * cos(half))
        let arc = 2 * half * r
        let count = min(24, max(2, Int((arc / max(0.05, maxStep)).rounded(.up))))
        var out: [Point2] = []
        for k in 0...count {
            let phi = -half + 2 * half * Double(k) / Double(count)
            out.append(centre + (u * sin(phi) + n * cos(phi)) * r)
        }
        // Ends exactly on the chord's ends, so the wall still meets its neighbours.
        out[0] = a
        out[out.count - 1] = b
        return out
    }

    /// A curved wall as a run of short straight walls. Nil when the surface is not curved, or the
    /// scan does not say clearly enough which way it bends: it is then kept as one straight wall.
    static func pieces(of straight: ScanSurface, item: [String: Any], transform t: [Double]) -> [ScanSurface]? {
        guard let curve = item["curve"] as? [String: Any] else { return nil }
        func value(_ any: Any?) -> Double? {
            if let n = any as? NSNumber { return n.doubleValue }
            if let d = any as? [String: Any], let n = d["value"] as? NSNumber { return n.doubleValue }
            return nil
        }
        guard let radius = value(curve["radius"]), radius.isFinite, radius > 0.3 else { return nil }
        // The centre of the curve in the wall's own axes says which side it bends away from.
        let centre = (curve["center"] as? [Any])?.compactMap { ($0 as? NSNumber)?.doubleValue } ?? []
        guard let depth = centre.last, abs(depth) > 0.05, t.count >= 16 else { return nil }
        let forward = Point2(t[8], t[10])
        guard forward.length > 1e-6 else { return nil }
        let towardCentre = forward.normalized * (depth > 0 ? 1 : -1)
        let left = straight.axis.perpendicular
        let side: Double = towardCentre.dot(left) > 0 ? -1 : 1
        let pts = points(from: straight.a, to: straight.b, radius: radius, side: side)
        guard pts.count >= 3 else { return nil }
        var out: [ScanSurface] = []
        for k in 0..<(pts.count - 1) {
            let p = pts[k], q = pts[k + 1]
            let len = p.distance(to: q)
            guard len > 0.02 else { continue }
            var piece = straight
            piece.center = (p + q) / 2
            piece.axis = (q - p).normalized
            piece.width = len
            piece.curved = true
            out.append(piece)
        }
        return out.count >= 2 ? out : nil
    }
}

// MARK: - A room that may not be there

extension Floor {
    /// Walls that only this room uses: no other room's outline runs along them.
    func wallsOnlyUsed(by room: Room) -> [UUID] {
        func edges(_ r: Room) -> Set<[UUID]> {
            var out = Set<[UUID]>()
            let ids = r.vertexIDs
            for i in ids.indices { out.insert([ids[i], ids[(i + 1) % ids.count]].sorted { $0.uuidString < $1.uuidString }) }
            return out
        }
        let mine = edges(room)
        var shared = Set<[UUID]>()
        for other in rooms where other.id != room.id { shared.formUnion(edges(other).intersection(mine)) }
        return walls.filter { w in
            let key = [w.start, w.end].sorted { $0.uuidString < $1.uuidString }
            return mine.contains(key) && !shared.contains(key)
        }.map(\.id)
    }

    /// Rooms that nothing leads into: no door, window or opening on any wall, no open-plan divider,
    /// no balustrade and no wall the app filled in. In a home where the other rooms do have doors,
    /// such a room is often a reflection in a mirror or a view through glass. Nothing is removed:
    /// each one is offered as a keep-or-remove row. Returns how many were flagged.
    @discardableResult
    public mutating func flagDoorlessRooms() -> Int {
        let real = rooms.filter { !$0.isSection && !$0.isVoid }
        guard real.count >= 3 else { return 0 }
        func ringWallList(_ r: Room) -> [Wall] {
            let ids = r.vertexIDs
            return walls.filter { w in
                ids.indices.contains { i in
                    let a = ids[i], b = ids[(i + 1) % ids.count]
                    return (a == w.start && b == w.end) || (a == w.end && b == w.start)
                }
            }
        }
        func hasWayIn(_ r: Room) -> Bool {
            let ring = ringWallList(r)
            let ids = Set(ring.map(\.id))
            if openings.contains(where: { ids.contains($0.wallID) }) { return true }
            return ring.contains { $0.isDivider || $0.isAssumed || $0.isLow || $0.isGlass }
        }
        let withDoors = real.filter { hasWayIn($0) }.count
        // Only meaningful when doors were found for most of the home.
        guard withDoors * 2 >= real.count else { return 0 }
        var flagged = 0
        var list = checks ?? []
        for r in real where !hasWayIn(r) && area(of: r) >= 1.5 {
            guard !list.contains(where: { $0.kind == "phantom" && $0.roomID == r.id }) else { continue }
            let name = r.name.isEmpty ? r.kind.title : r.name
            list.append(PlanCheck(kind: "phantom", text: "\(name) has no door. Is it a real room?", roomID: r.id))
            flagged += 1
        }
        if flagged > 0 { checks = list }
        return flagged
    }

    /// "Remove" on a room that isn't there: the room goes, with the walls only it used.
    public mutating func removePhantomRoom(_ roomID: UUID) {
        guard let room = rooms.first(where: { $0.id == roomID }) else { return }
        let own = wallsOnlyUsed(by: room)
        openings.removeAll { own.contains($0.wallID) }
        walls.removeAll { own.contains($0.id) }
        rooms.removeAll { $0.id == roomID }
        pruneVertices()
        _ = syncRoomsToWalls()
        renumberRooms()
        refreshApproximate()
    }
}

// MARK: - Garage doors

extension Floor {
    /// A wide door on the outside wall of a garage or carport is a roller or panel door: it is drawn
    /// as a dashed line across the opening, never as a swinging or sliding door.
    public func isGarageDoor(_ opening: Opening) -> Bool {
        guard opening.kind != .window, opening.width >= 2.2, let wall = self.wall(opening.wallID) else { return false }
        func uses(_ r: Room) -> Bool {
            let ids = r.vertexIDs
            return ids.indices.contains { i in
                let a = ids[i], b = ids[(i + 1) % ids.count]
                return (a == wall.start && b == wall.end) || (a == wall.end && b == wall.start)
            }
        }
        let users = rooms.filter { uses($0) }
        return users.count == 1 && users[0].kind == .garage
    }
}
