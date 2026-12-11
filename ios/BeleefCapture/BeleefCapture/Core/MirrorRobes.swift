import Foundation

// Mirrored robe doors and big mirrors. The scanner can't see a mirror: it reads mirrored sliding robe doors as
// a wide door, or as glass, and the LiDAR sees the room again "behind" the glass. On 8 Short St the second
// bedroom's mirrored robe doors came out as a 1.8 m door in an outside wall upstairs (a door to nowhere),
// and with no bed seen and a "sofa" the room was named Living.
//
// The rule, decided before the plan is checked against the scan (PlanPipeline.closed), so the guard sees
// the robe as part of what was scanned:
// - a door or opening 1.2–3.8 m wide in an outside wall (one room beside it, no outdoor area past it), in a
//   room that is not a wet room, kitchen, laundry, garage, stairs or outdoor area;
// - and the far side is not outside: the LiDAR mesh saw glass just past the wall (a mirror reads as glass)
//   with no floor past it, or items of the room appear again past the wall, mirrored across it.
// The door becomes sliding robe doors, a 0.6 m robe is drawn behind them (BIR), the items seen in the mirror
// go, and the room, if the app named it (never the user), is a bedroom.

public enum MirrorRobes {
    /// Robe doors: two to four sliding panels.
    public static let narrowest = 1.2
    public static let widest = 3.8
    /// How deep a built-in robe is drawn behind its doors.
    public static let robeDepth = 0.6

    /// What the LiDAR mesh saw just past an opening in an outside wall.
    public struct Beyond: Equatable, Sendable {
        /// Share of the band 0.15–0.6 m past the wall where glass was seen.
        public var glass: Double
        /// Share of the band 0.3–1.2 m past the wall where a floor was seen.
        public var floor: Double
        public init(glass: Double, floor: Double) {
            self.glass = glass
            self.floor = floor
        }
    }

    /// Rooms robe doors never open from.
    static let noRobe: Set<RoomKind> = [.bathroom, .ensuite, .wc, .kitchen, .laundry, .garage, .stairs]

    /// Whether a door or opening in an outside wall is a mirror: `reflected` is how many of the room's items
    /// were seen again past the wall, mirrored across it.
    public static func isMirror(width: Double, roomKind: RoomKind, beyond: Beyond?, reflected: Int = 0) -> Bool {
        guard width >= narrowest, width <= widest, !noRobe.contains(roomKind), !roomKind.isExternal else { return false }
        if reflected >= 2 { return true }
        guard let b = beyond else { return false }
        // A door out has the outside past it: a balcony's floor, or nothing at all. A mirror has glass
        // "behind" it (the LiDAR reads the reflection) and never a floor.
        return b.glass >= 0.4 && b.floor < 0.2
    }

    /// The share of samples past a wall line that have the flag. `flags` gives the mesh's bits at a plan point.
    static func share(_ flags: (Point2) -> UInt8, bit: UInt8, from a: Point2, along u: Point2, width: Double,
                      out n: Point2, near: Double, far: Double) -> Double {
        var hit = 0, all = 0
        var t = -width / 2 + 0.1
        while t <= width / 2 - 0.1 + 1e-9 {
            var d = near
            while d <= far + 1e-9 {
                all += 1
                if flags(a + u * t + n * d) & bit != 0 { hit += 1 }
                d += 0.1
            }
            t += 0.1
        }
        return all == 0 ? 0 : Double(hit) / Double(all)
    }

    /// Items past a wall line whose mirror image across it lands on an item of the same kind inside the room.
    static func reflections(_ icons: [PlacedIcon], line a: Point2, along u: Point2, out n: Point2, inside room: [Point2],
                            span: Double, rooms: [[Point2]]) -> [UUID] {
        var out: [UUID] = []
        for icon in icons {
            let rel = icon.position - a
            let past = rel.dot(n), along = rel.dot(u)
            guard past > 0.2, past < 6, abs(along) <= span / 2 + 1.5 else { continue }
            // Only what stands outside every room: a thing in the next room is that room's.
            if rooms.contains(where: { Geometry.contains($0, icon.position) }) { continue }
            let image = icon.position - n * (2 * past)
            guard Geometry.contains(room, image) else { continue }
            if icons.contains(where: { $0.id != icon.id && $0.symbol == icon.symbol && $0.position.distance(to: image) <= 0.6 }) {
                out.append(icon.id)
            }
        }
        return out
    }
}

extension Floor {
    /// Finds mirrored robe doors (see MirrorRobes) and draws them as robe doors with the robe behind. `flags`
    /// gives the LiDAR mesh's bits at a plan point (nil without a mesh). Returns a note for each one found.
    @discardableResult
    public mutating func mirrorRobes(flags: ((Point2) -> UInt8)?) -> [String] {
        var notes: [String] = []
        let candidates = openings.filter { o in
            [.door, .doubleDoor, .slidingDoor, .opening].contains(o.kind) && o.width >= MirrorRobes.narrowest && o.width <= MirrorRobes.widest
        }
        for o in candidates {
            guard let w = wall(o.wallID), !w.isDivider, case let (a, b)? = ends(of: w) else { continue }
            let len = a.distance(to: b)
            guard len > 0.5 else { continue }
            let sides = rooms(besideWall: w.id).filter { !$0.isSection }
            guard sides.count == 1, let room = sides.first else { continue }
            let poly = polygon(of: room)
            let u = (b - a) / len
            var n = u.perpendicular
            let c = a + u * o.offset
            if Geometry.contains(poly, c + n * 0.3) { n = -n }
            guard !Geometry.contains(poly, c + n * 0.3) else { continue }
            // An outdoor area drawn past it: a real door out.
            if rooms.contains(where: { $0.isSection && Geometry.contains(polygon(of: $0), c + n * 0.8) }) { continue }
            let others = rooms.filter { $0.id != room.id && !$0.isSection }.map { polygon(of: $0) }
            if others.contains(where: { Geometry.contains($0, c + n * 0.3) }) { continue }
            let mirrored = MirrorRobes.reflections(icons, line: c, along: u, out: n, inside: poly, span: o.width, rooms: others + [poly])
            var beyond: MirrorRobes.Beyond?
            if let flags {
                beyond = MirrorRobes.Beyond(
                    glass: MirrorRobes.share(flags, bit: MeshGrid.glass, from: c, along: u, width: o.width, out: n, near: 0.15, far: 0.6),
                    floor: MirrorRobes.share(flags, bit: MeshGrid.floor, from: c, along: u, width: o.width, out: n, near: 0.3, far: 1.2))
            }
            guard MirrorRobes.isMirror(width: o.width, roomKind: room.kind, beyond: beyond, reflected: mirrored.count) else { continue }
            // Nothing already stands where the robe would go.
            let s0 = max(0, o.offset - o.width / 2), s1 = min(len, o.offset + o.width / 2)
            let p0 = a + u * s0, p1 = a + u * s1
            let q0 = p0 + n * MirrorRobes.robeDepth, q1 = p1 + n * MirrorRobes.robeDepth
            let robe = [p0, p1, q1, q0]
            let mid = (p0 + q1) / 2
            let blocked = walls.contains { other in
                guard other.id != w.id, case let (x, y)? = ends(of: other) else { return false }
                return Geometry.distance(from: mid, toSegment: x, y) < MirrorRobes.robeDepth / 2 + 0.02
                    || Geometry.contains(robe, (x + y) / 2)
            }
            guard !blocked else { continue }
            // The mirror's reflections go.
            let gone = Set(mirrored)
            icons.removeAll { gone.contains($0.id) }
            if let k = openings.firstIndex(where: { $0.id == o.id }) {
                openings[k].kind = .slidingDoor
                openings[k].sill = 0
            }
            if let k = walls.firstIndex(where: { $0.id == w.id }) { walls[k].isGlass = false }
            guard let side0 = addWall(from: p0, to: q0, snap: 0.12, thickness: w.thickness),
                  let side1 = addWall(from: p1, to: q1, snap: 0.12, thickness: w.thickness),
                  let back = addWall(from: q0, to: q1, snap: 0.05, thickness: w.thickness),
                  let first = wall(side0), let second = wall(side1), wall(back) != nil else { continue }
            for id in [side0, side1, back] {
                if let k = walls.firstIndex(where: { $0.id == id }) { walls[k].height = w.height }
            }
            rooms.append(Room(name: "BIR", kind: .storage, vertexIDs: [first.start, second.start, second.end, first.end], showSize: false))
            // A room the app named is a bedroom: a built-in robe makes it one.
            if let k = rooms.firstIndex(where: { $0.id == room.id }), [.other, .living, .family, .dining, .study].contains(rooms[k].kind),
               rooms[k].name.isEmpty || PlanNames.isAutomatic(rooms[k].name) {
                rooms[k].kind = .bedroom
                rooms[k].name = ""
            }
            notes.append(String(format: "Mirrored robe doors (%@): a %.1f m door in an outside wall with %@ past it is robe doors, with the robe behind",
                                name, o.width, mirrored.count >= 2 ? "the room mirrored" : "glass and no floor"))
        }
        if !notes.isEmpty { renumberRooms() }
        return notes
    }
}

extension PlanBuilder.Result {
    /// The LiDAR mesh's bits at a point on this floor, cell by cell, or nil without a mesh for its level.
    public func meshFlags(for floor: Floor) -> ((Point2) -> UInt8)? {
        guard let grid = meshGrid, let y = floorYs[floor.level], let level = grid.level(nearFloorY: y) else { return nil }
        let view = MeshGridPass.GridView(grid: grid, level: level, transform: transform)
        return { p in view.flags(p, reach: 0) }
    }
}
