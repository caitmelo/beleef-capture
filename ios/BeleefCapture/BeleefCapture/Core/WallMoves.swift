import Foundation

// Moving a whole wall, lining walls up, squaring crooked walls, and stretching fixtures.

public extension Floor {
    /// The direction most walls run in, in radians from 0 up to a quarter turn. Plans are drawn
    /// square to this, so "straight" means along it or at right angles to it.
    var dominantAngle: Double {
        var sx = 0.0, sy = 0.0
        var total = 0.0, square = 0.0
        for w in walls where !w.isDivider {
            guard case let (a, b)? = ends(of: w) else { continue }
            let d = b - a
            let len = d.length
            guard len > 0.05 else { continue }
            total += len
            // Within two degrees of level or upright on the page.
            if min(abs(d.x), abs(d.y)) <= len * 0.035 { square += len }
            let angle = atan2(d.y, d.x) * 4
            sx += cos(angle) * len
            sy += sin(angle) * len
        }
        // Most plans are already square to the page: then the page is the reference, exactly.
        if total > 0, square >= total * 0.5 { return 0 }
        guard abs(sx) + abs(sy) > 1e-9 else { return 0 }
        var a = atan2(sy, sx) / 4
        if a < 0 { a += .pi / 2 }
        return a
    }

    /// Moves a wall sideways by `distance` metres, at right angles to itself, so it stays parallel
    /// to where it was. Walls that meet it end-on get longer or shorter. Where a wall carries on
    /// in the same line past its end, a short step is added so that wall stays straight too.
    @discardableResult
    mutating func moveWall(_ id: UUID, by distance: Double) -> Bool {
        guard abs(distance) > 1e-6, let w = wall(id), case let (a, b)? = ends(of: w),
              a.distance(to: b) > 0.01 else { return false }
        let n = (b - a).normalized.perpendicular
        let shift = n * distance
        let before = self
        let corners: [(isStart: Bool, vertex: UUID)] = [(true, w.start), (false, w.end)]
        for end in corners {
            guard let p = point(end.vertex) else { continue }
            let others = walls.filter { $0.id != id && ($0.start == end.vertex || $0.end == end.vertex) }
            // A wall that runs in the direction of travel just changes length. Any other wall would be skewed.
            var wouldSkew = false
            var along: Wall?
            for o in others {
                guard let q = point(o.start == end.vertex ? o.end : o.start) else { continue }
                let d = q - p
                let len = d.length
                if len < 1e-6 { continue }
                if abs(d.dot(n)) / len < 0.94 {
                    wouldSkew = true
                } else if d.dot(shift) > 0 {
                    along = o
                }
            }
            if !wouldSkew {
                if let i = vertexIndex(end.vertex) { vertices[i].position = p + shift }
                continue
            }
            // Leave this corner where it is and give the moved wall a corner of its own.
            var newCorner: UUID?
            if let along, let q = point(along.start == end.vertex ? along.end : along.start),
               q.distance(to: p) > abs(distance) + 0.02 {
                // A wall already runs that way from here: the new corner sits on it.
                newCorner = splitWall(along.id, at: p + shift)
            }
            if newCorner == nil {
                let v = Vertex(position: p + shift)
                vertices.append(v)
                walls.append(Wall(start: end.vertex, end: v.id, thickness: w.thickness, height: w.height))
                newCorner = v.id
            }
            if let corner = newCorner, let wi = walls.firstIndex(where: { $0.id == id }) {
                if end.isStart { walls[wi].start = corner } else { walls[wi].end = corner }
            }
        }
        reproject(openingsFrom: before, moving: { $0 })
        collapseTinyWalls()
        adoptNewRooms()
        refreshApproximate()
        return true
    }

    /// The whole straight run a wall is part of: every wall joined to it end to end along the same
    /// line, across the corners where other walls meet it. What looks like one wall on the plan is
    /// usually several pieces, split wherever another wall joins.
    func run(of id: UUID) -> [UUID] {
        guard let first = wall(id), !first.isDivider, case let (a, b)? = ends(of: first), a.distance(to: b) > 0.01 else { return [id] }
        let dir = (b - a).normalized
        var found: [UUID] = [id]
        var queue: [UUID] = [first.start, first.end]
        var seen = Set<UUID>()
        while let v = queue.popLast() {
            if !seen.insert(v).inserted { continue }
            for w in walls where !w.isDivider && !found.contains(w.id) && (w.start == v || w.end == v) {
                guard case let (p, q)? = ends(of: w), p.distance(to: q) > 0.01 else { continue }
                // Within two degrees of the same direction.
                if abs((q - p).normalized.cross(dir)) < 0.035 {
                    found.append(w.id)
                    queue.append(w.start == v ? w.end : w.start)
                }
            }
        }
        return found
    }

    /// Moves a whole straight run of wall sideways by `distance` metres, staying parallel. Walls
    /// that meet the run part-way along simply get longer or shorter, so every room beside it keeps
    /// its right angles. The two ends of the run behave as a single moved wall's ends do.
    /// `distance` is measured along the perpendicular of the wall `id`.
    @discardableResult
    mutating func moveRun(_ id: UUID, by distance: Double) -> Bool {
        let members = run(of: id)
        guard members.count > 1 else { return moveWall(id, by: distance) }
        guard abs(distance) > 1e-6, let w = wall(id), case let (a, b)? = ends(of: w) else { return false }
        let n = (b - a).normalized.perpendicular
        let shift = n * distance
        let before = self
        // How many of the run's pieces use each corner: one for the run's two ends, two in between.
        var uses: [UUID: Int] = [:]
        for m in members {
            guard let piece = wall(m) else { continue }
            uses[piece.start, default: 0] += 1
            uses[piece.end, default: 0] += 1
        }
        for (vertex, count) in uses {
            guard let p = point(vertex) else { continue }
            if count >= 2 {
                // A corner inside the run: walls meeting here run across the run and just change length.
                if let i = vertexIndex(vertex) { vertices[i].position = p + shift }
                continue
            }
            guard let piece = walls.first(where: { members.contains($0.id) && ($0.start == vertex || $0.end == vertex) }) else { continue }
            let others = walls.filter { !members.contains($0.id) && ($0.start == vertex || $0.end == vertex) }
            var wouldSkew = false
            var along: Wall?
            for o in others {
                guard let q = point(o.start == vertex ? o.end : o.start) else { continue }
                let d = q - p
                let len = d.length
                if len < 1e-6 { continue }
                if abs(d.dot(n)) / len < 0.94 {
                    wouldSkew = true
                } else if d.dot(shift) > 0 {
                    along = o
                }
            }
            if !wouldSkew {
                if let i = vertexIndex(vertex) { vertices[i].position = p + shift }
                continue
            }
            var newCorner: UUID?
            if let along, let q = point(along.start == vertex ? along.end : along.start), q.distance(to: p) > abs(distance) + 0.02 {
                newCorner = splitWall(along.id, at: p + shift)
            }
            if newCorner == nil {
                let v = Vertex(position: p + shift)
                vertices.append(v)
                walls.append(Wall(start: vertex, end: v.id, thickness: piece.thickness, height: piece.height))
                newCorner = v.id
            }
            if let corner = newCorner, let wi = walls.firstIndex(where: { $0.id == piece.id }) {
                if walls[wi].start == vertex { walls[wi].start = corner } else { walls[wi].end = corner }
            }
        }
        reproject(openingsFrom: before, moving: { $0 })
        collapseTinyWalls()
        adoptNewRooms()
        refreshApproximate()
        return true
    }

    /// After a move brings two corners together: a wall with no length goes, and its two corners become one.
    mutating func collapseTinyWalls() {
        var again = true
        while again {
            again = false
            for w in walls {
                guard case let (a, b)? = ends(of: w), a.distance(to: b) < 0.005 else { continue }
                let keep = w.start, drop = w.end
                walls.removeAll { $0.id == w.id }
                openings.removeAll { $0.wallID == w.id }
                if keep != drop {
                    for i in walls.indices {
                        if walls[i].start == drop { walls[i].start = keep }
                        if walls[i].end == drop { walls[i].end = keep }
                    }
                    for i in rooms.indices {
                        var ring: [UUID] = []
                        for id in rooms[i].vertexIDs.map({ $0 == drop ? keep : $0 }) where ring.last != id { ring.append(id) }
                        if ring.count > 1, ring.first == ring.last { ring.removeLast() }
                        rooms[i].vertexIDs = ring
                    }
                    vertices.removeAll { $0.id == drop }
                }
                again = true
                break
            }
        }
        // Two walls between the same two corners are one wall.
        var seen = Set<[UUID]>()
        var doubles: [UUID] = []
        for w in walls {
            let key = [w.start, w.end].sorted { $0.uuidString < $1.uuidString }
            if !seen.insert(key).inserted { doubles.append(w.id) }
        }
        if !doubles.isEmpty {
            openings.removeAll { doubles.contains($0.wallID) }
            walls.removeAll { doubles.contains($0.id) }
        }
    }

    /// While a wall is dragged sideways: the nearest other wall running the same way whose line the
    /// moved wall would sit on, if one is within `tolerance` metres of `offset`. Returns the offset
    /// that lines them up exactly and a line to draw through both.
    func wallAlignment(for id: UUID, offset: Double, tolerance: Double) -> (offset: Double, guide: (Point2, Point2))? {
        guard let w = wall(id), case let (a, b)? = ends(of: w), a.distance(to: b) > 0.01 else { return nil }
        let dir = (b - a).normalized
        let n = dir.perpendicular
        var best: (offset: Double, guide: (Point2, Point2))?
        for o in walls where o.id != id && !o.isDivider {
            guard case let (p, q)? = ends(of: o), p.distance(to: q) > 0.05 else { continue }
            let od = (q - p).normalized
            // Within about five degrees of parallel.
            guard abs(od.dot(dir)) > 0.996 else { continue }
            let t = (((p + q) / 2) - a).dot(n)
            guard abs(t - offset) <= tolerance else { continue }
            if let b0 = best, abs(b0.offset - offset) <= abs(t - offset) { continue }
            // The guide runs from one far end to the other, through both walls.
            let origin = a + n * t
            let along = [0.0, (b - a).dot(dir), (p - origin).dot(dir), (q - origin).dot(dir)]
            best = (t, (origin + dir * (along.min()! - 0.3), origin + dir * (along.max()! + 0.3)))
        }
        return best
    }

    /// Squares walls that are nearly straight: a wall within `degrees` of the plan's two directions is
    /// made exactly straight, and walls joined end to end stay joined. Pass `only` to square one wall
    /// however crooked it is (it goes to whichever direction is nearer). Returns how many walls changed.
    @discardableResult
    mutating func straighten(only: UUID? = nil, within degrees: Double = 5) -> Int {
        let theta = dominantAngle
        let u = Point2(cos(theta), sin(theta)), v = Point2(-sin(theta), cos(theta))
        let limit = tan(min(max(degrees, 0.1), 44.9) * .pi / 180)
        // Corners that must share a line: grouped so a run of walls stays in one line.
        var parentU: [UUID: UUID] = [:], parentV: [UUID: UUID] = [:]
        func find(_ x: UUID, _ parent: inout [UUID: UUID]) -> UUID {
            var r = x
            while let p = parent[r], p != r { r = p }
            parent[x] = r
            return r
        }
        func union(_ x: UUID, _ y: UUID, _ parent: inout [UUID: UUID]) {
            let rx = find(x, &parent), ry = find(y, &parent)
            if rx != ry { parent[rx] = ry }
        }
        var changed = 0
        // Curved walls, bays and angled walls with a window stay as they are, unless one is picked by hand.
        let kept: Set<UUID> = only == nil ? keptShapeWalls() : Set<UUID>()
        for w in walls where !w.isDivider && !kept.contains(w.id) {
            if let only, w.id != only { continue }
            guard case let (a, b)? = ends(of: w) else { continue }
            let d = b - a
            let du = abs(d.dot(u)), dv = abs(d.dot(v))
            guard du + dv > 0.02 else { continue }
            if only != nil {
                // One wall, any angle: the nearer direction wins.
                if dv <= du { union(w.start, w.end, &parentV) } else { union(w.start, w.end, &parentU) }
                if min(du, dv) > 1e-4 { changed += 1 }
            } else if dv <= du * limit {
                union(w.start, w.end, &parentV)
                if dv > 1e-4 { changed += 1 }
            } else if du <= dv * limit {
                union(w.start, w.end, &parentU)
                if du > 1e-4 { changed += 1 }
            }
        }
        guard changed > 0 else { return 0 }
        let before = self
        func settle(_ parent: inout [UUID: UUID], axis: Point2, other: Point2) {
            var groups: [UUID: [UUID]] = [:]
            for id in Array(parent.keys) { groups[find(id, &parent), default: []].append(id) }
            for (root, members) in groups {
                var ids = Set(members)
                ids.insert(root)
                let values = ids.compactMap { point($0)?.dot(axis) }
                guard values.count > 1 else { continue }
                let mean = values.reduce(0, +) / Double(values.count)
                for id in ids {
                    guard let i = vertexIndex(id) else { continue }
                    let p = vertices[i].position
                    vertices[i].position = other * p.dot(other) + axis * mean
                }
            }
        }
        // Walls along u share one v value; walls along v share one u value.
        settle(&parentV, axis: v, other: u)
        settle(&parentU, axis: u, other: v)
        reproject(openingsFrom: before, moving: { $0 })
        return changed
    }

    // MARK: Stretching a fixture or built-in

    /// The four grab points of an icon: the middle of each side.
    func iconHandles(_ icon: PlacedIcon) -> [(alongWidth: Bool, positive: Bool, point: Point2)] {
        let ax = Point2(cos(icon.rotation), sin(icon.rotation)), ay = Point2(-sin(icon.rotation), cos(icon.rotation))
        return [
            (true, true, icon.position + ax * (icon.width / 2)),
            (true, false, icon.position - ax * (icon.width / 2)),
            (false, true, icon.position + ay * (icon.depth / 2)),
            (false, false, icon.position - ay * (icon.depth / 2)),
        ]
    }

    /// Where a side of an icon could stop as it is dragged outwards: the distance from its opposite
    /// side to each wall face and each neighbouring icon's near edge along the way.
    func iconStops(_ icon: PlacedIcon, alongWidth: Bool, positive: Bool) -> [Double] {
        let ax = Point2(cos(icon.rotation), sin(icon.rotation)), ay = Point2(-sin(icon.rotation), cos(icon.rotation))
        let axis = (alongWidth ? ax : ay) * (positive ? 1 : -1)
        let cross = alongWidth ? ay : ax
        let half = (alongWidth ? icon.width : icon.depth) / 2
        let crossHalf = (alongWidth ? icon.depth : icon.width) / 2
        let fixed = icon.position - axis * half
        var stops: [Double] = []
        for w in walls where !w.isDivider {
            guard case let (a, b)? = ends(of: w) else { continue }
            let d = b - a
            let denom = axis.cross(d)
            guard abs(denom) > 1e-9 else { continue }
            let t = (a - fixed).cross(d) / denom
            let s = (a - fixed).cross(axis) / denom
            // The wall has to cross the icon's path, give or take the icon's own half depth.
            let slack = crossHalf / max(d.length, 1e-6)
            if t > 0.05, s >= -slack, s <= 1 + slack { stops.append(t - w.thickness / 2) }
        }
        for other in icons where other.id != icon.id {
            let rel = other.position - fixed
            let ox = Point2(cos(other.rotation), sin(other.rotation)), oy = Point2(-sin(other.rotation), cos(other.rotation))
            let reach = abs(ox.dot(axis)) * other.width / 2 + abs(oy.dot(axis)) * other.depth / 2
            let side = abs(ox.dot(cross)) * other.width / 2 + abs(oy.dot(cross)) * other.depth / 2
            guard abs(rel.dot(cross)) < side + crossHalf - 0.02 else { continue }
            let near = rel.dot(axis) - reach
            if near > 0.05 { stops.append(near) }
        }
        return stops.filter { $0 >= 0.1 }
    }

    /// Drags one side of an icon to `p`; the opposite side stays where it is. The side snaps onto a
    /// wall's face or a neighbouring icon's edge when within `tol`, so a cupboard can fill a gap
    /// exactly. Returns true when it snapped.
    @discardableResult
    mutating func resizeIcon(_ id: UUID, alongWidth: Bool, positive: Bool, to p: Point2, snap tol: Double) -> Bool {
        guard let i = icons.firstIndex(where: { $0.id == id }) else { return false }
        let icon = icons[i]
        let ax = Point2(cos(icon.rotation), sin(icon.rotation)), ay = Point2(-sin(icon.rotation), cos(icon.rotation))
        let axis = (alongWidth ? ax : ay) * (positive ? 1 : -1)
        let half = (alongWidth ? icon.width : icon.depth) / 2
        let fixed = icon.position - axis * half
        var length = max(0.1, (p - fixed).dot(axis))
        var snapped = false
        let stops = iconStops(icon, alongWidth: alongWidth, positive: positive)
        if let stop = stops.min(by: { abs($0 - length) < abs($1 - length) }), abs(stop - length) <= tol {
            length = stop
            snapped = true
        }
        icons[i].position = fixed + axis * (length / 2)
        if alongWidth { icons[i].width = length } else { icons[i].depth = length }
        return snapped
    }

    /// Sets an icon's size along one side, keeping its centre where it is.
    mutating func setIconSize(_ id: UUID, length: Double?, depth: Double?) {
        guard let i = icons.firstIndex(where: { $0.id == id }) else { return }
        let longIsWidth = icons[i].width >= icons[i].depth
        if let length, length >= 0.1 { if longIsWidth { icons[i].width = length } else { icons[i].depth = length } }
        if let depth, depth >= 0.05 { if longIsWidth { icons[i].depth = depth } else { icons[i].width = depth } }
    }

    /// Stretches an icon's long side both ways to the first wall or icon it meets. Returns true if it grew.
    @discardableResult
    mutating func fillGap(withIcon id: UUID, reach: Double = 8) -> Bool {
        guard let start = icons.first(where: { $0.id == id }) else { return false }
        let alongWidth = start.width >= start.depth
        let was = alongWidth ? start.width : start.depth
        for positive in [true, false] {
            guard let i = icons.firstIndex(where: { $0.id == id }) else { continue }
            let icon = icons[i]
            let length = alongWidth ? icon.width : icon.depth
            // The first stop past where the side is now.
            guard let stop = iconStops(icon, alongWidth: alongWidth, positive: positive)
                .filter({ $0 > length + 0.01 && $0 < length + reach }).min() else { continue }
            let ax = Point2(cos(icon.rotation), sin(icon.rotation)), ay = Point2(-sin(icon.rotation), cos(icon.rotation))
            let axis = (alongWidth ? ax : ay) * (positive ? 1 : -1)
            let fixed = icon.position - axis * (length / 2)
            icons[i].position = fixed + axis * (stop / 2)
            if alongWidth { icons[i].width = stop } else { icons[i].depth = stop }
        }
        guard let after = icons.first(where: { $0.id == id }) else { return false }
        return (alongWidth ? after.width : after.depth) > was + 0.01
    }
}

/// Limits for turning the 3D model, kept apart from the view so they can be checked.
public enum OrbitMath {
    /// The camera never goes below 15° above the floor or past 85° (looking straight down).
    public static let minPitch = 15.0
    public static let maxPitch = 85.0

    /// Degrees above the horizon, kept in range.
    public static func clampPitch(_ degrees: Double) -> Double {
        guard degrees.isFinite else { return 55 }
        return min(max(degrees, minPitch), maxPitch)
    }

    /// A turn around the model, kept between 0 and 360.
    public static func wrapYaw(_ degrees: Double) -> Double {
        guard degrees.isFinite else { return 0 }
        let r = degrees.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }
}
