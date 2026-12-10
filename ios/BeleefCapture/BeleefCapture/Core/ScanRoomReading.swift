import Foundation

// How a scan's rooms are read when the plan is built (PlanBuilder.buildFloor), from what stands in them:
// shower screens told from walls, flights of stairs RoomPlan reported in two pieces joined, open-plan
// spaces named for what is in them, and a small room off the kitchen named as its pantry. All of it runs
// at import, before the plan's anchor is taken, so the FaithfulGuard never sees a wall taken away later.

/// A glass or part-height screen standing inside a bathroom is a shower screen, not a wall between two
/// rooms. It is drawn as a thin line, so the bathroom stays one room (Dylan's townhouse: the shower's glass
/// cut the bathroom in two, and the shower half became "HALL 2").
public enum ShowerScreens {
    /// Longest screen (m): a shower is never wider than this.
    public static let longest = 2.0
    /// A wall this short with an end standing free is a fixed panel, not a wall.
    public static let panel = 1.4
    /// How deep each side may be (m), and the whole space across the screen.
    public static let deepest = 3.0
    public static let widest = 4.5
    /// Things that never stand in a bathroom: a wall with any of them beside it is a real wall.
    static let dry: Set<String> = ["bed", "sofa", "table", "chair", "stove", "oven", "refrigerator", "dishwasher",
                                   "television", "fireplace", "stairs"]
    static let wet: Set<String> = ["toilet", "bathtub"]

    /// The walls (indices into `walls`) that are shower screens.
    /// - glass, low confidence, well short of the ceiling, or a short panel with a free end;
    /// - a toilet or bath beside it, and nothing that never stands in a bathroom on either side;
    /// - walls straight across it on both sides, close (a bathroom, not a hall or a living room), and the
    ///   space either side closed off near its ends (not a passage running on past it);
    /// - no door or opening in it, and never glass the user named (that is a wall: Belmore's partitions).
    public static func find(walls: [ScanSurface], objects: [ScanObject], openings: [ScanSurface], usualHeight: Double) -> Set<Int> {
        var out = Set<Int>()
        for i in walls.indices {
            let s = walls[i]
            guard s.userLabel == nil, s.width >= 0.4, s.width <= longest else { continue }
            let partial = s.height < usualHeight - 0.5
            let freeEnd = loose(s.a, of: i, in: walls) || loose(s.b, of: i, in: walls)
            let weak = s.glass || s.confidence == 0 || partial || (s.width <= panel && freeEnd)
            guard weak else { continue }
            // A door or opening in it: it is the bathroom's own wall.
            let doorway = openings.contains { o in
                let d = o.center - s.center
                return abs(o.axis.cross(s.axis)) < 0.26 && abs(d.cross(s.axis)) < 0.3 && abs(d.dot(s.axis)) <= s.width / 2 + 0.1
            }
            if doorway { continue }
            let normal = s.axis.perpendicular
            var depths: [Double] = []
            var beside: [[ScanObject]] = []
            for sign in [1.0, -1.0] {
                let dir = normal * sign
                guard let d = cast(from: s.center, dir, walls: walls, skip: i), d >= 0.5, d <= deepest else { break }
                // The space on this side ends near the screen's ends, both ways (a passage runs on).
                let mid = s.center + dir * (d / 2)
                let reach = min(2.5, s.width / 2 + 1.0)
                guard let left = cast(from: mid, s.axis, walls: walls, skip: i), let right = cast(from: mid, -s.axis, walls: walls, skip: i),
                      left <= reach, right <= reach else { break }
                depths.append(d)
                beside.append(objects.filter { o in
                    let v = o.center - s.center
                    let across = v.dot(dir)
                    return across > 0 && across < d && abs(v.dot(s.axis)) <= max(left, right) + 0.2
                })
            }
            guard depths.count == 2, depths[0] + depths[1] <= widest else { continue }
            let all = beside.flatMap { $0 }.map(\.category)
            guard Set(all).isDisjoint(with: dry), !Set(all).isDisjoint(with: wet) else { continue }
            out.insert(i)
        }
        return out
    }

    /// The fixture drawn for a screen: a thin line where it stood.
    public static func icon(for s: ScanSurface) -> PlacedIcon {
        var icon = PlacedIcon(symbol: symbol, position: s.center, rotation: atan2(s.axis.y, s.axis.x), width: s.width, depth: 0.06)
        icon.source = "scan"
        icon.confidence = s.confidence
        return icon
    }

    public static let symbol = "screen.glass"

    /// True when no other wall comes within 0.3 m of this end.
    static func loose(_ p: Point2, of i: Int, in walls: [ScanSurface]) -> Bool {
        !walls.indices.contains { j in j != i && Geometry.distance(from: p, toSegment: walls[j].a, walls[j].b) < 0.3 }
    }

    /// How far from `p` along `dir` the nearest other wall is.
    static func cast(from p: Point2, _ dir: Point2, walls: [ScanSurface], skip: Int) -> Double? {
        var best: Double?
        for (j, w) in walls.enumerated() where j != skip {
            let e = w.b - w.a
            let denom = dir.cross(e)
            guard abs(denom) > 1e-6 else { continue }
            let t = (w.a - p).cross(e) / denom
            let u = (w.a - p).cross(dir) / denom
            guard t > 0.05, u >= -0.05, u <= 1.05 else { continue }
            if best == nil || t < best! { best = t }
        }
        return best
    }
}

/// RoomPlan sometimes reports one flight of stairs as two boxes, end to end. They are one flight: one
/// STAIRS block with one arrow. And a flight whose top is at this level's floor goes down from it.
public enum StairPieces {
    /// Two pieces this close (m), and turned the same way within this angle (radians), are one flight.
    public static let gap = 0.35
    public static let turn = 0.35
    /// The tag for a flight RoomPlan saw going down from its level: drawn "DN", and kept like any it saw.
    public static let seenDown = "seenDown"

    /// Joins touching, lined-up stair boxes on each level. Returns how many were joined into another.
    @discardableResult
    public static func join(_ objects: inout [ScanObject]) -> Int {
        var joined = 0
        var changed = true
        while changed {
            changed = false
            let stairs = objects.indices.filter { objects[$0].category == "stairs" && objects[$0].tag == nil }
            outer: for x in stairs {
                for y in stairs where y > x && objects[y].story == objects[x].story {
                    guard let merged = merge(objects[x], objects[y]) else { continue }
                    objects[x] = merged
                    objects.remove(at: y)
                    joined += 1
                    changed = true
                    break outer
                }
            }
        }
        return joined
    }

    /// One box round both pieces, in the bigger one's frame, or nil when they are not one flight.
    public static func merge(_ p: ScanObject, _ q: ScanObject) -> ScanObject? {
        let big = p.width * p.depth >= q.width * q.depth ? p : q
        let small = p.width * p.depth >= q.width * q.depth ? q : p
        var d = abs(big.rotation - small.rotation).truncatingRemainder(dividingBy: .pi)
        if d > .pi / 2 { d = .pi - d }
        guard d <= turn else { return nil }
        let ax = Point2(cos(big.rotation), sin(big.rotation)), ay = Point2(-sin(big.rotation), cos(big.rotation))
        let v = small.center - big.center
        let vx = v.dot(ax), vy = v.dot(ay)
        guard abs(vx) <= (big.width + small.width) / 2 + gap, abs(vy) <= (big.depth + small.depth) / 2 + gap else { return nil }
        // Out to one side and at another height: the turn of the flight (an L or U), not more of it.
        if abs(vx) > max(0.35, big.width * 0.4), let bc = big.centerY, let sc = small.centerY, abs(bc - sc) >= 0.3 { return nil }
        let x0 = min(-big.width / 2, vx - small.width / 2), x1 = max(big.width / 2, vx + small.width / 2)
        let y0 = min(-big.depth / 2, vy - small.depth / 2), y1 = max(big.depth / 2, vy + small.depth / 2)
        var out = big
        out.center = big.center + ax * ((x0 + x1) / 2) + ay * ((y0 + y1) / 2)
        out.width = x1 - x0
        out.depth = y1 - y0
        out.confidence = [big.confidence, small.confidence].compactMap { $0 }.max()
        if let bc = big.centerY, let bh = big.height, let sc = small.centerY, let sh = small.height {
            let top = max(bc + bh / 2, sc + sh / 2), bottom = min(bc - bh / 2, sc - sh / 2)
            out.centerY = (top + bottom) / 2
            out.height = top - bottom
        }
        return out
    }

    /// The tag of the piece where a flight turns (the winders or landing at its top or foot), and of its copy on
    /// the level above. Drawn "stairs.turn": treads fanning round the corner and the arrow bending with them.
    public static let turnTag = "turn"
    public static let turnTopTag = "turnTop"
    /// A turn piece drawn mirrored left to right (the flight turns left as it climbs).
    public static let mirrored = "mirrored"

    /// Stairs RoomPlan reported as a flight and a second, shorter box that turns with it. Against one end of the
    /// flight (an L, or winders): the flight's arrow climbs towards the higher box, and that box becomes the
    /// turn, entered along the flight and left to the side it stands out on (the walk decides when it stands in
    /// line). Beside the flight, up to 1.2 m across and at another height (the run back of a U, 8 Short St): the
    /// flight climbs towards the end the other run stands at when that run is higher, away from it when lower,
    /// and the other run climbs back the other way. A single flight the walk went up has its arrow set the way
    /// the walk climbed. Returns how many turning flights were found.
    @discardableResult
    public static func turning(_ objects: inout [ScanObject], paths: [ScanStairPath]) -> Int {
        var found = 0
        var done = Set<Int>()
        let stairs = objects.indices.filter { objects[$0].category == "stairs" && objects[$0].tag == nil }
        // Longest flights first: each claims at most one turn piece.
        let order = stairs.sorted { max(objects[$0].width, objects[$0].depth) > max(objects[$1].width, objects[$1].depth) }
        for m in order where !done.contains(m) {
            var main = objects[m]
            // The flight's length along its depth (the drawing's treads run across it).
            if main.width > main.depth {
                (main.width, main.depth) = (main.depth, main.width)
                main.rotation += .pi / 2
            }
            var u = Point2(sin(main.rotation), -cos(main.rotation))
            // At an end of the flight (an L, or winders), or beside it (the run back of a U).
            var best: (index: Int, along: Double, side: Point2, beside: Bool)?
            for t in order where t != m && !done.contains(t) && objects[t].story == main.story {
                let o = objects[t]
                guard max(o.width, o.depth) < main.depth else { continue }
                let v = o.center - main.center
                let along = v.dot(u)
                let side = v - u * along
                // Its reach along the flight and across it.
                let ax = Point2(cos(o.rotation), sin(o.rotation)), ay = Point2(-sin(o.rotation), cos(o.rotation))
                let reachAlong = (abs(ax.dot(u)) * o.width + abs(ay.dot(u)) * o.depth) / 2
                let reachSide = (abs(ax.dot(u.perpendicular)) * o.width + abs(ay.dot(u.perpendicular)) * o.depth) / 2
                let atEnd = abs(along) >= main.depth / 2 - 0.2 && abs(along) - reachAlong - main.depth / 2 <= 0.6
                    && side.length <= main.width / 2 + reachSide + 0.6
                let gap = side.length - main.width / 2 - reachSide
                let beside = !atEnd && abs(along) <= main.depth / 2 + 0.2 && abs(along) >= 0.15 && gap >= -0.1 && gap <= 1.2
                guard atEnd || beside else { continue }
                if best == nil || (best!.beside && atEnd) || (best!.beside == beside && abs(along) < abs(best!.along)) {
                    best = (t, along, side, beside)
                }
            }
            guard let hit = best else { continue }
            let turn = objects[hit.index]
            // Which is higher: the boxes' heights, else the order the walk reached them.
            var turnOnTop: Bool?
            if let a = main.centerY, let b = turn.centerY, abs(a - b) >= 0.2 { turnOnTop = b > a }
            if turnOnTop == nil, let path = paths.first(where: { $0.lowerStory == main.story }), path.points.count >= 2 {
                func first(near p: Point2) -> Int? { path.points.firstIndex { $0.distance(to: p) <= 1.0 } }
                if let i = first(near: main.center), let j = first(near: turn.center), i != j { turnOnTop = j > i }
            }
            guard let onTop = turnOnTop else { continue }
            // The flight climbs towards the turn at its top, away from one at its foot.
            if (hit.along > 0) != onTop {
                main.rotation += .pi
                u = -u
            }
            if hit.beside {
                // A U: the other run climbs back the other way, side by side with this one.
                var run = turn
                let r = atan2(-u.x, u.y)
                let ax0 = Point2(cos(turn.rotation), sin(turn.rotation)), ax = Point2(cos(r), sin(r))
                if abs(ax0.dot(ax)) < 0.5 { (run.width, run.depth) = (run.depth, run.width) }
                run.rotation = r
                objects[hit.index] = run
                objects[m] = main
                done.formUnion([m, hit.index])
                found += 1
                continue
            }
            // The side the turn goes off to: where the box stands out, else the walk's last (or first) steps.
            var sideDir: Point2?
            if hit.side.length >= 0.15 {
                sideDir = hit.side.normalized
            } else if let path = paths.first(where: { $0.lowerStory == main.story }), path.points.count >= 3 {
                let pts = onTop ? Array(path.points.suffix(3)) : Array(path.points.prefix(3))
                let d = pts[pts.count - 1] - pts[0]
                let across = d - u * d.dot(u)
                if across.length >= 0.2 { sideDir = (onTop ? across : -across).normalized }
            }
            guard let out = sideDir else { continue }
            let inDir = onTop ? u : -out
            let outDir = onTop ? out : u
            var piece = turn
            let r = atan2(inDir.x, -inDir.y)
            let ax0 = Point2(cos(turn.rotation), sin(turn.rotation)), ax = Point2(cos(r), sin(r))
            if abs(ax0.dot(ax)) < 0.5 { (piece.width, piece.depth) = (piece.depth, piece.width) }
            piece.rotation = r
            piece.tag = turnTag
            piece.subtype = outDir.dot(ax) < 0 ? mirrored : nil
            objects[hit.index] = piece
            objects[m] = main
            done.formUnion([m, hit.index])
            found += 1
        }
        // A single flight the walk went up: the arrow climbs the way the walk did.
        for i in stairs where !done.contains(i) {
            let o = objects[i]
            guard let path = paths.first(where: { $0.lowerStory == o.story }) else { continue }
            let near = path.points.filter { $0.distance(to: o.center) <= max(o.width, o.depth) / 2 + 0.3 }
            guard near.count >= 2, let a = near.first, let b = near.last else { continue }
            var flight = o
            if flight.width > flight.depth {
                (flight.width, flight.depth) = (flight.depth, flight.width)
                flight.rotation += .pi / 2
            }
            let u = Point2(sin(flight.rotation), -cos(flight.rotation))
            let walk = b - a
            guard walk.length >= 0.5, abs(walk.normalized.dot(u)) >= 0.6 else { continue }
            if walk.dot(u) < 0 { flight.rotation += .pi }
            objects[i] = flight
        }
        return found
    }

    /// Whether a flight RoomPlan saw runs down from a level whose floor is at `floorY`: its top at the floor,
    /// its foot well below it.
    public static func goesDown(_ o: ScanObject, floorY: Double) -> Bool {
        guard let c = o.centerY, let h = o.height, h >= 1.0 else { return false }
        return abs(c + h / 2 - floorY) <= 0.5 && floorY - (c - h / 2) >= 1.0
    }
}

/// Room names read from what is in a space.
public enum ScanRoomNames {
    static let kitchenFittings: Set<String> = ["stove", "oven", "refrigerator", "dishwasher"]

    /// A kitchen in the space: a cooktop, oven, fridge or dishwasher, or a sink with joinery (an island
    /// bench) in a room too big to be a bathroom or laundry.
    public static func hasKitchen(_ objects: [String], area: Double) -> Bool {
        let has = Set(objects)
        if !has.isDisjoint(with: kitchenFittings) { return true }
        return has.contains("sink") && has.contains("storage") && area >= 12
    }

    /// A dining setting: a table with chairs round it.
    public static func hasDining(_ objects: [String]) -> Bool {
        objects.contains("table") && objects.filter { $0 == "chair" }.count >= 2
    }

    public static func hasLiving(_ objects: [String]) -> Bool {
        !Set(objects).isDisjoint(with: ["sofa", "television", "fireplace"])
    }

    /// The names an open-plan space is given.
    public static let openPlanNames = ["Kitchen / Living / Dining", "Living / Dining", "Kitchen / Living", "Kitchen / Dining"]

    public static func isOpenPlanName(_ name: String) -> Bool { openPlanNames.contains(name) }

    /// A name the scan reading gave a room (an open-plan or pantry name), not one the user typed.
    public static func isReadName(_ name: String) -> Bool {
        openPlanNames.contains(name) || name == "Butler's Pantry" || name == "Pantry"
    }

    /// "Kitchen / Living / Dining" for a big space that holds more than one of a kitchen, a lounge and a
    /// dining setting; nil otherwise.
    public static func openPlanName(objects: [String], area: Double) -> String? {
        guard area >= 20 else { return nil }
        let k = hasKitchen(objects, area: area), l = hasLiving(objects), d = hasDining(objects)
        switch (k, l, d) {
        case (true, true, true): return "Kitchen / Living / Dining"
        case (false, true, true): return "Living / Dining"
        case (true, true, false): return "Kitchen / Living"
        case (true, false, true): return "Kitchen / Dining"
        default: return nil
        }
    }

    /// Fittings that make a room wet: it is never a hall, a cupboard or a pantry.
    public static func isWet(_ objects: [String], area: Double) -> Bool {
        let has = Set(objects)
        if has.contains("toilet") || has.contains("bathtub") { return true }
        return has.contains("sink") && area < 8 && !hasKitchen(objects, area: area) && !has.contains("refrigerator")
    }

    /// A small room off the kitchen with joinery, a sink or a fridge in it: "Butler's Pantry", or a plain
    /// "Pantry" when it is tiny and has no sink. Nil when it is something else.
    public static func pantry(objects: [String], area: Double, opensIntoKitchen: Bool) -> (kind: RoomKind, name: String)? {
        guard opensIntoKitchen, area >= 0.6, area < 8 else { return nil }
        let has = Set(objects)
        guard !has.isDisjoint(with: ["storage", "sink", "refrigerator"]) else { return nil }
        guard has.isDisjoint(with: ["toilet", "bathtub", "bed", "washerDryer", "stove", "oven", "sofa", "stairs"]) else { return nil }
        if area < 2, !has.contains("sink") { return (.storage, "Pantry") }
        return (.kitchen, "Butler's Pantry")
    }
}

extension Floor {
    /// Small rooms that open straight into a kitchen and hold joinery, a sink or a fridge: the pantry.
    /// `objects` are the level's scanned things. Rooms the user named, wet rooms and bedrooms are left alone.
    mutating func namePantries(objects: [ScanObject]) {
        let kitchens = rooms.filter { room in
            let poly = polygon(of: room)
            guard poly.count >= 3 else { return false }
            let inside = objects.filter { Geometry.contains(poly, $0.center) }.map(\.category)
            return room.kind == .kitchen || ScanRoomNames.hasKitchen(inside, area: Geometry.area(poly))
        }
        guard !kitchens.isEmpty else { return }
        for i in rooms.indices {
            let room = rooms[i]
            guard room.name.isEmpty, [.other, .storage, .wir, .kitchen, .hallway].contains(room.kind) else { continue }
            let poly = polygon(of: room)
            guard poly.count >= 3 else { continue }
            let size = Geometry.area(poly)
            let inside = objects.filter { Geometry.contains(poly, $0.center) }.map(\.category)
            let adjoins = kitchens.contains { k in
                k.id != room.id && area(of: k) > size && opensInto(room, k)
            }
            guard let pick = ScanRoomNames.pantry(objects: inside, area: size, opensIntoKitchen: adjoins) else { continue }
            rooms[i].kind = pick.kind
            rooms[i].name = pick.name
            rooms[i].showSize = true
        }
    }

    /// Whether a door, doorway or opening joins these two rooms.
    func opensInto(_ a: Room, _ b: Room) -> Bool {
        let pa = polygon(of: a), pb = polygon(of: b)
        for o in openings where o.kind != .window {
            guard let w = wall(o.wallID), case let (s, e)? = ends(of: w), s.distance(to: e) > 1e-6,
                  let at = FaithfulGuard.position(of: o, in: self) else { continue }
            let n = (e - s).normalized.perpendicular
            let one = at + n * 0.3, two = at - n * 0.3
            if (Geometry.contains(pa, one) && Geometry.contains(pb, two)) || (Geometry.contains(pa, two) && Geometry.contains(pb, one)) { return true }
        }
        return false
    }
}
