import Foundation

/// One thing wrong with a finished plan: where it is, how bad it is, and what one tap can do about it.
public struct PlanIssue: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        case crossingWalls, overlappingRooms, badRoomShape, crookedWall, turnedPart, oversizedRoom
        case openEnd, tinyWall, duplicateWall, strayItem, itemOnWall, overlappingItems
        case scaleOff, areaMismatch, noWindow, unnamedRoom, noAddress, emptyLevel, northNotSet
        /// Walls joined to no room, out past the rooms; a long thin strip stuck onto a room.
        case strayWall, thinStrip
        /// A dashed line (divider or filled-in wall) running out past the rooms; a small piece on its own.
        case strayDivider, isolatedPiece
        /// The level did not scan well (odd angles, crossed walls, fake rooms, loose stairs, much guessed): rescan it.
        case poorScan
    }

    /// A blocker stops the plan being approved or exported. A warning never does.
    public enum Severity: String, Sendable { case blocker, warning }

    /// The one-tap fixes offered for an issue, in the order they are shown.
    public enum Fix: String, Sendable {
        case lineUp, straighten, closeGap, remove, keepScanning, showMe
        case setScale, nameRooms, addAddress, setNorth
    }

    public var id: String
    public var kind: Kind
    public var severity: Severity
    public var floorID: UUID
    public var location: Point2
    public var wallIDs: [UUID]
    public var roomIDs: [UUID]
    public var iconIDs: [UUID]
    public var text: String
    public var fixes: [Fix]
    /// About the printed sheet (names, address, north) rather than the drawing. Only stops export,
    /// never the scan review.
    public var forSheet: Bool
    /// Counted by the quality gate as a serious problem a clean-up step may clear, even when it
    /// no longer stops export (a big room closed by a guessed wall, an item far outside the rooms).
    /// Keeps every automatic step deciding exactly as before the export rules were relaxed.
    public var serious: Bool

    /// Stops export. Only what would make the exported plan wrong or unreadable.
    public var isBlocker: Bool { severity == .blocker }

    init(kind: Kind, severity: Severity, floorID: UUID, location: Point2,
         wallIDs: [UUID] = [], roomIDs: [UUID] = [], iconIDs: [UUID] = [], text: String, fixes: [Fix], forSheet: Bool = false,
         serious: Bool? = nil) {
        let ids = (wallIDs + roomIDs + iconIDs).map(\.uuidString).sorted().joined(separator: ",")
        // Where it is, too: one wall can have two open ends.
        self.id = kind.rawValue + ":" + ids + "@" + String(Int((location.x * 10).rounded())) + "," + String(Int((location.y * 10).rounded()))
        self.kind = kind
        self.severity = severity
        self.floorID = floorID
        self.location = location
        self.wallIDs = wallIDs
        self.roomIDs = roomIDs
        self.iconIDs = iconIDs
        self.text = text
        self.fixes = fixes
        self.forSheet = forSheet
        self.serious = serious ?? (severity == .blocker)
    }
}

/// Checks a plan for the things that make it look jumbled: walls crossing, rooms on top of each
/// other, part of a level turned against the rest, furniture floating outside the walls.
/// Pure: reads a plan, changes nothing.
public enum PlanQuality {
    /// A wall within this many degrees of the level's two directions counts as square.
    public static let squareDegrees = 2.0
    /// Turned further than this, a wall or part is a deliberate angle, not a mistake.
    public static let deliberateDegrees = 15.0
    /// A room larger than this closed by a guessed wall is not believed.
    public static let largestGuessedRoom = 60.0

    // MARK: Small geometry

    /// A direction folded into a quarter turn, in degrees from 0 up to 90.
    static func folded(_ d: Point2) -> Double {
        var a = atan2(d.y, d.x) * 180 / .pi
        a = a.truncatingRemainder(dividingBy: 90)
        if a < 0 { a += 90 }
        return a
    }

    /// Signed difference between two folded directions, −45 up to 45 degrees.
    static func turn(_ a: Double, from b: Double) -> Double {
        var d = (a - b).truncatingRemainder(dividingBy: 90)
        if d > 45 { d -= 90 }
        if d <= -45 { d += 90 }
        return d
    }

    /// Where two segments cross in the middle of both (not at or near an end). Nil otherwise.
    static func crossing(_ a: Point2, _ b: Point2, _ c: Point2, _ d: Point2, endSlack: Double = 0.05) -> Point2? {
        let r = b - a, s = d - c
        let den = r.cross(s)
        let lr = r.length, ls = s.length
        guard abs(den) > 1e-9, lr > 1e-6, ls > 1e-6 else { return nil }
        let t = (c - a).cross(s) / den
        let u = (c - a).cross(r) / den
        let et = endSlack / lr, eu = endSlack / ls
        guard t > et, t < 1 - et, u > eu, u < 1 - eu else { return nil }
        return a + r * t
    }

    /// True when a ring of points crosses itself.
    static func selfIntersects(_ poly: [Point2]) -> Bool {
        let n = poly.count
        guard n >= 4 else { return false }
        for i in 0..<(n - 2) {
            let a = poly[i], b = poly[(i + 1) % n]
            for j in (i + 2)..<n {
                if i == 0 && j == n - 1 { continue }
                let c = poly[j], d = poly[(j + 1) % n]
                if crossing(a, b, c, d, endSlack: 0.01) != nil { return true }
            }
        }
        return false
    }

    struct Box {
        var minX: Double, minY: Double, maxX: Double, maxY: Double
        init(_ pts: [Point2]) {
            minX = pts.map(\.x).min() ?? 0
            maxX = pts.map(\.x).max() ?? 0
            minY = pts.map(\.y).min() ?? 0
            maxY = pts.map(\.y).max() ?? 0
        }
        func overlaps(_ o: Box) -> Bool { minX < o.maxX && o.minX < maxX && minY < o.maxY && o.minY < maxY }
    }

    /// Roughly how much of `a` lies inside `b`, in square metres, by sampling a grid over `a`.
    static func overlapArea(_ a: [Point2], _ b: [Point2]) -> Double {
        let box = Box(a)
        let w = box.maxX - box.minX, h = box.maxY - box.minY
        guard w > 0, h > 0 else { return 0 }
        let step = max(0.2, (w * h / 900).squareRoot())
        var inside = 0, both = 0
        var y = box.minY + step / 2
        while y < box.maxY {
            var x = box.minX + step / 2
            while x < box.maxX {
                let p = Point2(x, y)
                if Geometry.contains(a, p) {
                    inside += 1
                    if Geometry.contains(b, p) { both += 1 }
                }
                x += step
            }
            y += step
        }
        guard inside > 0 else { return 0 }
        return Geometry.area(a) * Double(both) / Double(inside)
    }

    /// Fixtures that belong outside rooms or on the line between them, and so are never "stray".
    static func mayStandAnywhere(_ icon: PlacedIcon) -> Bool {
        if icon.isShape || icon.pinned == true { return true }
        let s = icon.symbol.lowercased()
        return ["stair", "step", "column", "post", "lift", "car", "tree", "pool", "skylight", "garden", "water", "air.conditioner", "fan.ceiling"].contains { s.contains($0) }
    }

    // MARK: Turned parts

    /// Walls (by id) that sit turned between `squareDegrees` and `deliberateDegrees` off the level,
    /// grouped into parts that touch. Each group carries its signed turn in degrees.
    static func turnedGroups(_ floor: Floor) -> [(walls: [UUID], degrees: Double, length: Double)] {
        let main = floor.dominantAngle * 180 / .pi
        var candidates: [(id: UUID, a: Point2, b: Point2, turn: Double, len: Double)] = []
        let kept = floor.keptShapeWalls()
        for w in floor.walls where !w.isDivider && !kept.contains(w.id) {
            guard case let (a, b)? = floor.ends(of: w) else { continue }
            let len = a.distance(to: b)
            guard len >= 0.3 else { continue }
            let t = turn(folded(b - a), from: main)
            if abs(t) > squareDegrees, abs(t) <= deliberateDegrees {
                candidates.append((w.id, a, b, t, len))
            }
        }
        guard !candidates.isEmpty else { return [] }
        var parent = Array(candidates.indices)
        func find(_ i: Int) -> Int {
            var r = i
            while parent[r] != r { r = parent[r] }
            parent[i] = r
            return r
        }
        func near(_ i: Int, _ j: Int) -> Bool {
            let p = candidates[i], q = candidates[j]
            guard abs(turn(p.turn, from: q.turn)) <= 2 else { return false }
            let ends = [(p.a, q.a, q.b), (p.b, q.a, q.b), (q.a, p.a, p.b), (q.b, p.a, p.b)]
            return ends.contains { Geometry.distance(from: $0.0, toSegment: $0.1, $0.2) < 0.3 }
        }
        for i in candidates.indices {
            for j in candidates.indices where j > i && near(i, j) {
                let ri = find(i), rj = find(j)
                if ri != rj { parent[ri] = rj }
            }
        }
        var groups: [Int: [Int]] = [:]
        for i in candidates.indices { groups[find(i), default: []].append(i) }
        // Groups in a fixed order (a dictionary's order changes from run to run).
        return groups.keys.sorted().compactMap { groups[$0] }.map { members -> (walls: [UUID], degrees: Double, length: Double) in
            let total = members.reduce(0.0) { $0 + candidates[$1].len }
            let mean = members.reduce(0.0) { $0 + candidates[$1].turn * candidates[$1].len } / max(total, 1e-9)
            return (members.map { candidates[$0].id }, mean, total)
        }
    }

    // MARK: The check

    /// Everything wrong with one level.
    public static func check(_ floor: Floor) -> [PlanIssue] {
        var issues: [PlanIssue] = []
        let fid = floor.id
        var segs: [(w: Wall, a: Point2, b: Point2)] = []
        for w in floor.walls {
            guard case let (a, b)? = floor.ends(of: w) else { continue }
            segs.append((w, a, b))
        }

        // Walls crossing walls.
        for i in segs.indices {
            for j in segs.indices where j > i {
                let p = segs[i], q = segs[j]
                if p.w.start == q.w.start || p.w.start == q.w.end || p.w.end == q.w.start || p.w.end == q.w.end { continue }
                // Dividers are never drawn: only real walls make a plan look jumbled.
                if p.w.isDivider || q.w.isDivider { continue }
                guard let x = crossing(p.a, p.b, q.a, q.b) else { continue }
                issues.append(PlanIssue(kind: .crossingWalls, severity: .blocker, floorID: fid, location: x,
                                        wallIDs: [p.w.id, q.w.id], text: "Two walls cross each other",
                                        fixes: [.lineUp, .remove, .showMe]))
            }
        }

        // Parts turned a few degrees against the rest, and single crooked walls.
        for group in turnedGroups(floor) {
            let mids = group.walls.compactMap { id -> Point2? in
                guard let w = floor.wall(id), case let (a, b)? = floor.ends(of: w) else { return nil }
                return (a + b) / 2
            }
            let centre = mids.isEmpty ? Point2.zero : mids.reduce(Point2.zero, +) / Double(mids.count)
            let deg = Int(abs(group.degrees).rounded())
            if group.walls.count >= 2, group.length >= 3 {
                issues.append(PlanIssue(kind: .turnedPart, severity: .blocker, floorID: fid, location: centre,
                                        wallIDs: group.walls,
                                        text: "Part of this level is turned \(max(deg, 1))° from the rest",
                                        fixes: [.lineUp, .showMe]))
            } else {
                issues.append(PlanIssue(kind: .crookedWall, severity: .warning, floorID: fid, location: centre,
                                        wallIDs: group.walls, text: "A wall is slightly crooked",
                                        fixes: [.straighten, .showMe]))
            }
        }

        // Whole pieces turned 15–35°: rooms the scan joined at an angle.
        for piece in turnedPieces(floor) {
            let mids = piece.walls.compactMap { id -> Point2? in
                guard let w = floor.wall(id), case let (a, b)? = floor.ends(of: w) else { return nil }
                return (a + b) / 2
            }
            let centre = mids.isEmpty ? Point2.zero : mids.reduce(Point2.zero, +) / Double(mids.count)
            issues.append(PlanIssue(kind: .turnedPart, severity: .blocker, floorID: fid, location: centre,
                                    wallIDs: piece.walls,
                                    text: "Part of this level is turned \(Int(abs(piece.degrees).rounded()))° from the rest",
                                    fixes: [.lineUp, .showMe]))
        }
        // Dashed lines running off the plan, and small pieces away from it.
        for id in floor.dashedLinesPastRooms() {
            guard let w = floor.wall(id), case let (a, b)? = floor.ends(of: w) else { continue }
            issues.append(PlanIssue(kind: .strayDivider, severity: .warning, floorID: fid, location: (a + b) / 2,
                                    wallIDs: [id], text: "A dashed line runs out past the rooms", fixes: [.remove, .showMe]))
        }
        for piece in floor.tinyIsolatedPieces() {
            let pts = piece.compactMap { id -> Point2? in
                guard let w = floor.wall(id), case let (a, b)? = floor.ends(of: w) else { return nil }
                return (a + b) / 2
            }
            let centre = pts.isEmpty ? Point2.zero : pts.reduce(Point2.zero, +) / Double(pts.count)
            issues.append(PlanIssue(kind: .isolatedPiece, severity: .blocker, floorID: fid, location: centre,
                                    wallIDs: piece, text: "A small piece sits away from the rest of the plan", fixes: [.remove, .showMe]))
        }

        // Rooms: shape, overlap, and big rooms closed by a guess.
        let solidRooms = floor.rooms.filter { !$0.isSection && !$0.isVoid }
        var polys: [UUID: [Point2]] = [:]
        for r in solidRooms { polys[r.id] = floor.polygon(of: r) }
        for r in solidRooms {
            let poly = polys[r.id] ?? []
            let centre = poly.isEmpty ? Point2.zero : poly.reduce(Point2.zero, +) / Double(poly.count)
            if poly.count < 3 || selfIntersects(poly) {
                // Untangled, never removed: "Remove this" here took the whole room away (164A Belmore Rd, 15 Dec).
                issues.append(PlanIssue(kind: .badRoomShape, severity: .blocker, floorID: fid, location: centre,
                                        roomIDs: [r.id], text: "\(r.name.isEmpty ? "A room" : r.name) has a tangled outline",
                                        fixes: [.lineUp, .showMe]))
                continue
            }
            let area = Geometry.area(poly)
            if area > largestGuessedRoom {
                let guessed = floor.walls(of: r).filter { $0.isAssumed }
                if !guessed.isEmpty {
                    // A quiet note, never a blocker: the guessed (dashed) wall prints as dashed, so the
                    // plan is still honest. The gate still counts it, so clean-up steps decide as before.
                    issues.append(PlanIssue(kind: .oversizedRoom, severity: .warning, floorID: fid, location: centre,
                                            wallIDs: guessed.map(\.id), roomIDs: [r.id],
                                            text: "\(r.name.isEmpty ? "A room" : r.name) is \(Int(area.rounded())) m² and closed by a guessed wall",
                                            fixes: [.keepScanning, .remove, .showMe], serious: true))
                }
            }
        }
        for i in solidRooms.indices {
            for j in solidRooms.indices where j > i {
                guard let a = polys[solidRooms[i].id], let b = polys[solidRooms[j].id], a.count >= 3, b.count >= 3,
                      Box(a).overlaps(Box(b)) else { continue }
                let small = Geometry.area(a) <= Geometry.area(b) ? a : b
                let big = Geometry.area(a) <= Geometry.area(b) ? b : a
                let shared = overlapArea(small, big)
                guard shared > 0.5, shared > Geometry.area(small) * 0.1 else { continue }
                let centre = small.reduce(Point2.zero, +) / Double(small.count)
                // No plain "Remove this": it took a whole room away for an overlap (the review asks "Remove smaller").
                issues.append(PlanIssue(kind: .overlappingRooms, severity: .blocker, floorID: fid, location: centre,
                                        roomIDs: [solidRooms[i].id, solidRooms[j].id],
                                        text: "\(solidRooms[i].name) and \(solidRooms[j].name) overlap",
                                        fixes: [.lineUp, .showMe]))
            }
        }

        // Small things: open ends, tiny walls, doubled walls.
        for end in floor.openEnds {
            issues.append(PlanIssue(kind: .openEnd, severity: .warning, floorID: fid, location: end.position,
                                    wallIDs: floor.walls(touching: end.vertexID).map(\.id),
                                    text: "A wall ends without meeting another", fixes: [.closeGap, .keepScanning, .showMe]))
        }
        for s in segs where !s.w.isDivider && s.a.distance(to: s.b) < 0.15 {
            issues.append(PlanIssue(kind: .tinyWall, severity: .warning, floorID: fid, location: (s.a + s.b) / 2,
                                    wallIDs: [s.w.id], text: "A wall shorter than 15 cm", fixes: [.remove]))
        }
        for pair in duplicateWalls(floor) {
            issues.append(PlanIssue(kind: .duplicateWall, severity: .warning, floorID: fid, location: pair.at,
                                    wallIDs: [pair.drop, pair.keep], text: "Two walls drawn on top of each other",
                                    fixes: [.remove]))
        }

        // Walls out on their own past the rooms, and long thin strips stuck onto a room.
        for group in floor.strayWallGroups() {
            let mids = group.compactMap { id -> Point2? in
                guard let w = floor.wall(id), case let (a, b)? = floor.ends(of: w) else { return nil }
                return (a + b) / 2
            }
            let centre = mids.isEmpty ? Point2.zero : mids.reduce(Point2.zero, +) / Double(mids.count)
            issues.append(PlanIssue(kind: .strayWall, severity: .warning, floorID: fid, location: centre, wallIDs: group,
                                    text: "A wall outside the plan isn't joined to any room", fixes: [.remove, .showMe]))
        }
        for r in solidRooms {
            for strip in thinStrips(polys[r.id] ?? []) {
                let name = r.name.isEmpty ? "A room" : r.name
                issues.append(PlanIssue(kind: .thinStrip, severity: .warning, floorID: fid, location: strip.centre, roomIDs: [r.id],
                                        text: "Check \(name): a strip about \(String(format: "%.1f", strip.width)) m wide and \(String(format: "%.1f", strip.length)) m long sticks out of it",
                                        fixes: [.showMe]))
            }
        }

        // Fixtures and furniture.
        let roomPolys = floor.rooms.filter { !$0.isHiddenOnPlan }.map { floor.polygon(of: $0) }.filter { $0.count >= 3 }
        for icon in floor.icons where !mayStandAnywhere(icon) {
            let inRoom = roomPolys.contains { Geometry.contains($0, icon.position) }
            if !inRoom {
                let gap = roomPolys.map { Geometry.distance(from: icon.position, toPolygon: $0) }.min() ?? .infinity
                // A piece of furniture never stops export: the walls and rooms are still right.
                issues.append(PlanIssue(kind: .strayItem, severity: .warning, floorID: fid,
                                        location: icon.position, iconIDs: [icon.id],
                                        text: "\(FixtureName.of(icon.symbol)) is outside the rooms",
                                        fixes: [.remove, .showMe], serious: gap > 0.5))
                continue
            }
            let core = 0.25 * min(icon.width, icon.depth)
            if core > 0.05, segs.contains(where: { !$0.w.isDivider && Geometry.distance(from: icon.position, toSegment: $0.a, $0.b) < core }) {
                issues.append(PlanIssue(kind: .itemOnWall, severity: .warning, floorID: fid, location: icon.position,
                                        iconIDs: [icon.id], text: "\(FixtureName.of(icon.symbol)) sits across a wall",
                                        fixes: [.remove, .showMe]))
            }
        }
        let items = floor.icons.filter { !$0.isShape }
        for i in items.indices {
            for j in items.indices where j > i {
                let a = items[i], b = items[j]
                let reach = 0.3 * min(min(a.width, a.depth), min(b.width, b.depth))
                guard a.symbol == b.symbol, a.position.distance(to: b.position) < max(reach, 0.1) else { continue }
                issues.append(PlanIssue(kind: .overlappingItems, severity: .warning, floorID: fid, location: a.position,
                                        iconIDs: [b.id, a.id], text: "\(FixtureName.of(a.symbol)) is drawn twice",
                                        fixes: [.remove]))
            }
        }
        // An Apple-walls level is Apple's own lines as scanned (PlanMode.appleWalls): what looks odd about them is
        // listed with its fixes, never a reason to stop the review or the export.
        if floor.isAppleWalls {
            let lines: Set<PlanIssue.Kind> = [.turnedPart, .isolatedPiece, .crossingWalls]
            for i in issues.indices where lines.contains(issues[i].kind) { issues[i].severity = .warning }
        }
        return issues
    }

    /// Long thin parts of a room outline: narrower than `narrow` metres and at least `minLength` long,
    /// stuck onto a room that is wider elsewhere (a 0.5 m by 4 m corridor out of a kitchen). Found by
    /// taking away everything a disc of half `narrow` can reach from the room's wide middle.
    public static func thinStrips(_ poly: [Point2], narrow: Double = 0.7, minLength: Double = 2.0)
        -> [(centre: Point2, width: Double, length: Double)] {
        guard poly.count >= 3, !selfIntersects(poly) else { return [] }
        let box = Box(poly)
        let total = Geometry.area(poly)
        guard total > 1 else { return [] }
        let step = max(0.1, (total / 8000).squareRoot())
        let r = narrow / 2
        let cols = Int(((box.maxX - box.minX) / step).rounded(.up)) + 1
        let rows = Int(((box.maxY - box.minY) / step).rounded(.up)) + 1
        guard cols > 2, rows > 2, cols * rows < 120_000 else { return [] }
        var inside = [Bool](repeating: false, count: cols * rows)
        var core = [Bool](repeating: false, count: cols * rows)
        func at(_ c: Int, _ rr: Int) -> Point2 { Point2(box.minX + (Double(c) + 0.5) * step, box.minY + (Double(rr) + 0.5) * step) }
        var anyCore = false
        for rr in 0..<rows {
            for c in 0..<cols {
                let p = at(c, rr)
                guard Geometry.contains(poly, p) else { continue }
                inside[rr * cols + c] = true
                if Geometry.distance(from: p, toPolygon: poly) > r {
                    core[rr * cols + c] = true
                    anyCore = true
                }
            }
        }
        // A room that is narrow all over (a linen cupboard) has no wide middle: nothing sticks out of it.
        guard anyCore else { return [] }
        let reach = Int(((r + step * 0.75) / step).rounded(.up))
        var left = [Bool](repeating: false, count: cols * rows)
        for rr in 0..<rows {
            for c in 0..<cols where inside[rr * cols + c] {
                let p = at(c, rr)
                var covered = false
                search: for dy in -reach...reach {
                    let y = rr + dy
                    guard y >= 0, y < rows else { continue }
                    for dx in -reach...reach {
                        let x = c + dx
                        guard x >= 0, x < cols, core[y * cols + x] else { continue }
                        if at(x, y).distance(to: p) <= r + step * 0.75 { covered = true; break search }
                    }
                }
                if !covered { left[rr * cols + c] = true }
            }
        }
        // Joined pieces of what is left. Thin bands along a wall (a corridor a little under the width)
        // and the corners of rooms are far too narrow to count.
        var seen = [Bool](repeating: false, count: cols * rows)
        var out: [(centre: Point2, width: Double, length: Double)] = []
        for start in left.indices where left[start] && !seen[start] {
            var stack = [start]
            seen[start] = true
            var cells: [Int] = []
            while let k = stack.popLast() {
                cells.append(k)
                let c = k % cols, rr = k / cols
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let x = c + dx, y = rr + dy
                    guard x >= 0, x < cols, y >= 0, y < rows else { continue }
                    let n = y * cols + x
                    if left[n] && !seen[n] { seen[n] = true; stack.append(n) }
                }
            }
            let pts = cells.map { at($0 % cols, $0 / cols) }
            let area = Double(cells.count) * step * step
            let b = Box(pts)
            let length = max(b.maxX - b.minX, b.maxY - b.minY) + step
            let width = area / max(length, 1e-6)
            guard length >= minLength, width >= 0.25, area < total * 0.5 else { continue }
            out.append((pts.reduce(Point2.zero, +) / Double(pts.count), width, length))
        }
        return out
    }

    /// Two walls drawn on top of each other: nearly parallel, under 20 cm apart and overlapping for
    /// most of the shorter one. `drop` is the one to take away (the shorter, or the guessed one).
    static func duplicateWalls(_ floor: Floor) -> [(drop: UUID, keep: UUID, at: Point2)] {
        var out: [(drop: UUID, keep: UUID, at: Point2)] = []
        var segs: [(w: Wall, a: Point2, b: Point2, len: Double)] = []
        for w in floor.walls where !w.isDivider {
            guard case let (a, b)? = floor.ends(of: w) else { continue }
            let len = a.distance(to: b)
            if len >= 0.15 { segs.append((w, a, b, len)) }
        }
        for i in segs.indices {
            for j in segs.indices where j > i {
                let p = segs[i], q = segs[j]
                let sharedBoth = (p.w.start == q.w.start && p.w.end == q.w.end) || (p.w.start == q.w.end && p.w.end == q.w.start)
                if sharedBoth { continue }
                guard abs(turn(folded(p.b - p.a), from: folded(q.b - q.a))) < 2 else { continue }
                // Same direction or opposite: must run along the same line, not across.
                let dp = (p.b - p.a).normalized, dq = (q.b - q.a).normalized
                guard abs(dp.dot(dq)) > 0.99 else { continue }
                let short = p.len <= q.len ? p : q
                let long = p.len <= q.len ? q : p
                let d1 = Geometry.distance(from: short.a, toSegment: long.a, long.b)
                let d2 = Geometry.distance(from: short.b, toSegment: long.a, long.b)
                guard max(d1, d2) < 0.2 else { continue }
                // How much of the short one lies alongside the long one.
                let u = (long.b - long.a).normalized
                let s0 = (short.a - long.a).dot(u), s1 = (short.b - long.a).dot(u)
                let lo = max(min(s0, s1), 0), hi = min(max(s0, s1), long.len)
                guard hi - lo > short.len * 0.5 else { continue }
                let drop = short.w.isAssumed || !long.w.isAssumed ? short.w.id : long.w.id
                let keep = drop == short.w.id ? long.w.id : short.w.id
                out.append((drop, keep, (short.a + short.b) / 2))
            }
        }
        return out
    }
}

/// A plain name for a fixture symbol, for messages.
enum FixtureName {
    static func of(_ symbol: String) -> String {
        if let title = FixtureSymbols.item(symbol)?.title, !title.isEmpty { return title }
        let first = symbol.split(separator: ".").first.map(String.init) ?? symbol
        let spaced = first.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        guard let c = spaced.first else { return "An item" }
        return String(c).uppercased() + spaced.dropFirst()
    }
}

extension Project {
    /// Every issue on every level and on the sheet, blockers first.
    public var qualityIssues: [PlanIssue] {
        let all = rescanIssues + floors.flatMap { PlanQuality.check($0) } + PlanQuality.checkProject(self)
        return all.enumerated().sorted { l, r in
            let a = l.element.isBlocker ? 0 : 1, b = r.element.isBlocker ? 0 : 1
            return a != b ? a < b : l.offset < r.offset
        }.map(\.element)
    }

    /// What stops export: every blocker, drawing or sheet.
    public var exportBlockers: [PlanIssue] { qualityIssues.filter(\.isBlocker) }

    /// What stops "Looks right" after a scan: drawing blockers only. The address and room names
    /// are asked for later, on the way to export.
    public var reviewBlockers: [PlanIssue] { qualityIssues.filter { $0.isBlocker && !$0.forSheet } }
}

// MARK: One-tap fixes

extension Floor {
    /// "Remove this" for an issue: takes away the wall, room or item it is about. Returns true if
    /// anything changed.
    @discardableResult
    public mutating func removeForIssue(_ issue: PlanIssue) -> Bool {
        let before = self
        switch issue.kind {
        case .crossingWalls:
            // The shorter of the two goes.
            let lengths = issue.wallIDs.compactMap { id -> (UUID, Double)? in wall(id).map { (id, length(of: $0)) } }
            if let shortest = lengths.min(by: { $0.1 < $1.1 }) { deleteWall(shortest.0) }
        case .duplicateWall, .tinyWall:
            if let id = issue.wallIDs.first { deleteWall(id) }
        case .badRoomShape:
            rooms.removeAll { issue.roomIDs.contains($0.id) }
            adoptNewRooms()
        case .overlappingRooms:
            let pair = rooms.filter { issue.roomIDs.contains($0.id) }
            if let smaller = pair.min(by: { area(of: $0) < area(of: $1) }) { rooms.removeAll { $0.id == smaller.id } }
        case .oversizedRoom:
            // The guessed walls go; the room is left open where the scan didn't close it.
            walls.removeAll { issue.wallIDs.contains($0.id) }
            openings.removeAll { issue.wallIDs.contains($0.wallID) }
            for i in rooms.indices where issue.roomIDs.contains(rooms[i].id) { rooms[i].approximate = true }
        case .strayWall:
            walls.removeAll { issue.wallIDs.contains($0.id) }
            openings.removeAll { issue.wallIDs.contains($0.wallID) }
            pruneVertices()
        case .strayItem, .itemOnWall, .overlappingItems:
            if let id = issue.iconIDs.first { icons.removeAll { $0.id == id } }
        case .strayDivider:
            clipDashedLines()
        case .isolatedPiece:
            removePiece(walls: issue.wallIDs)
        default:
            break
        }
        return self != before
    }

    /// "Keep it" for an item outside the rooms: it stays where it is and isn't flagged again.
    public mutating func pinIcons(_ ids: [UUID]) {
        for i in icons.indices where ids.contains(icons[i].id) { icons[i].pinned = true }
    }

    /// Redraws a room whose outline crosses itself, keeping the room (its name, kind and size setting):
    /// - the enclosed area of the walls that shares most of its corners (three or more) and is no other room; else
    /// - its outline split where it passes through the same corner twice, keeping the biggest loop that doesn't cross itself.
    /// Returns true when the room's outline no longer crosses itself; false (nothing changed) when it can't be done.
    @discardableResult
    public mutating func untangleRoom(_ id: UUID) -> Bool {
        guard let i = rooms.firstIndex(where: { $0.id == id }) else { return false }
        let ring = rooms[i].vertexIDs
        let poly = polygon(of: rooms[i])
        guard poly.count >= 4, PlanQuality.selfIntersects(poly) else { return poly.count >= 3 }
        let mine = Set(ring)
        let taken = rooms.filter { $0.id != id }.map { Set($0.vertexIDs) }
        var best: (ring: [UUID], shared: Int, area: Double)?
        for face in PlanTopology.faces(vertices: vertices, walls: walls) {
            let key = Set(face)
            if taken.contains(key) { continue }
            let shared = key.intersection(mine).count
            guard shared >= 3 else { continue }
            let pts = face.compactMap { point($0) }
            guard pts.count >= 3, !PlanQuality.selfIntersects(pts) else { continue }
            let area = Geometry.area(pts)
            if let b = best, (b.shared, b.area) >= (shared, area) { continue }
            best = (face, shared, area)
        }
        if let b = best {
            rooms[i].vertexIDs = b.ring
            return true
        }
        // Loops through a corner met twice.
        var loops: [[UUID]] = []
        var stack: [UUID] = []
        for v in ring + [ring[0]] {
            if let at = stack.firstIndex(of: v) {
                loops.append(Array(stack[at...]))
                stack.removeSubrange((at + 1)...)
            } else {
                stack.append(v)
            }
        }
        let simple = loops.filter { loop in
            let pts = loop.compactMap { point($0) }
            return pts.count >= 3 && !PlanQuality.selfIntersects(pts) && Geometry.area(pts) >= 0.6
        }
        guard let keep = simple.max(by: { Geometry.area($0.compactMap { point($0) }) < Geometry.area($1.compactMap { point($0) }) }) else {
            return false
        }
        rooms[i].vertexIDs = keep
        return true
    }

    /// "Keep it" for a room closed by a guessed wall: the guessed walls count as real.
    public mutating func confirmWalls(_ ids: [UUID]) {
        for i in walls.indices where ids.contains(walls[i].id) { walls[i].isAssumed = false }
    }

    /// "Line up this part" / "Straighten": the tidy for this level, then the one wall squared if it
    /// is still crooked. Returns true if anything changed.
    @discardableResult
    public mutating func lineUpForIssue(_ issue: PlanIssue) -> Bool {
        let before = self
        if issue.kind == .badRoomShape {
            // Only the tangled room is redrawn, from its walls; the level's tidy only when that can't be done.
            var all = true
            for id in issue.roomIDs where !untangleRoom(id) { all = false }
            if all, self != before { return true }
        }
        tidyForQuality(atBuild: false)
        if issue.kind == .turnedPart {
            // Asked for by hand: the piece is squared even when the careful tidy held back.
            let ids = Set(issue.wallIDs)
            for piece in PlanQuality.turnedPieces(self) where !ids.isDisjoint(with: piece.walls) {
                squareTurnedPiece(walls: piece.walls, degrees: piece.degrees)
            }
        }
        if issue.kind == .crookedWall {
            for id in issue.wallIDs where wall(id) != nil { _ = straighten(only: id) }
        }
        return self != before
    }
}

// MARK: Settled without asking

extension PlanQuality {
    /// Open wall ends this close to another wall end, or to the wall in front of them, are closed
    /// by the app: a short gap is a missed stretch of wall, never a doorway left open on purpose.
    public static let shortGap = 1.2
    /// Rooms sharing at least this much of the smaller one are the same room seen twice (glass,
    /// a mirror, a second pass): the smaller goes into the bigger.
    public static let sameRoomShare = 0.6
    /// Rooms sharing at most this much only touch over a wall's thickness: redrawn from the walls.
    public static let tinyOverlapShare = 0.25
}

extension Floor {
    /// What the scan review settles by itself before asking anything: short open wall ends are
    /// closed, furniture and cupboards outside every room are dropped (the tidy has already brought
    /// in those close to a room), a room lying almost wholly inside another goes into it, small
    /// overlaps are redrawn from the walls, and stray walls and dashed lines out past the rooms are
    /// taken away. A pass that would lose much of the level's walls is not kept. Returns what it did.
    @discardableResult
    public mutating func settleForReview() -> [String] {
        let before = self
        var done: [String] = []
        // The same thing scanned twice is drawn once.
        let items = removeDoubleItems()
        if items > 0 { done.append(items == 1 ? "Removed 1 item scanned twice" : "Removed \(items) items scanned twice") }
        let doors = removeDoubleOpenings()
        if doors > 0 { done.append(doors == 1 ? "Removed 1 door scanned twice" : "Removed \(doors) doors scanned twice") }
        // Two different things drawn on top of each other (a cupboard over the bed): the surer stays,
        // the other moves to its own spot or, read twice, goes.
        done += resolveItemOverlaps()
        // A yard drawn over the house becomes an outdoor area beside it; lines hanging off into the
        // yard go; a room running outside its walls is redrawn from them. Nothing here is asked.
        done += settleOutdoorPieces()
        let spurs = removeOutsideSpurs()
        if spurs > 0 { done.append(spurs == 1 ? "Removed 1 line running off into the yard" : "Removed \(spurs) lines running off into the yard") }
        let doubled = mergeDoubleWalls()
        if doubled > 0 { done.append(doubled == 1 ? "Joined 1 wall drawn twice" : "Joined \(doubled) walls drawn twice") }
        if fitRoomsReachingOutside() { done.append("Redrew rooms reaching outside the walls") }
        let closed = autoJoinNearEnds(joinWithin: PlanQuality.shortGap, runOn: PlanQuality.shortGap)
        if closed > 0 { done.append(closed == 1 ? "Closed 1 short gap in the walls" : "Closed \(closed) short gaps in the walls") }

        var dropped = 0
        for issue in PlanQuality.check(self) where issue.kind == .strayItem {
            if removeForIssue(issue) { dropped += 1 }
        }
        if dropped > 0 { done.append(dropped == 1 ? "Removed 1 item outside the rooms" : "Removed \(dropped) items outside the rooms") }

        var merged = 0, trimmed = 0
        var tried = Set<String>()
        for _ in 0..<12 {
            guard let issue = PlanQuality.check(self).first(where: { $0.kind == .overlappingRooms && !tried.contains($0.id) }) else { break }
            tried.insert(issue.id)
            let polys = rooms.filter { issue.roomIDs.contains($0.id) }.map { polygon(of: $0) }.filter { $0.count >= 3 }
            guard polys.count == 2 else { continue }
            let small = Geometry.area(polys[0]) <= Geometry.area(polys[1]) ? polys[0] : polys[1]
            let big = Geometry.area(polys[0]) <= Geometry.area(polys[1]) ? polys[1] : polys[0]
            let share = PlanQuality.overlapArea(small, big) / max(Geometry.area(small), 0.01)
            if share >= PlanQuality.sameRoomShare {
                if removeForIssue(issue) { merged += 1 }
            } else if share <= PlanQuality.tinyOverlapShare {
                let was = self
                lineUpForIssue(issue)
                let still = PlanQuality.check(self).contains { $0.kind == .overlappingRooms && Set($0.roomIDs) == Set(issue.roomIDs) }
                if still { self = was } else { trimmed += 1 }
            }
        }
        if merged > 0 { done.append(merged == 1 ? "Joined a room seen twice into one" : "Joined \(merged) rooms seen twice") }
        if trimmed > 0 { done.append(trimmed == 1 ? "Trimmed 1 small overlap" : "Trimmed \(trimmed) small overlaps") }

        var strays = 0
        for issue in PlanQuality.check(self) where issue.kind == .strayWall || issue.kind == .strayDivider {
            if removeForIssue(issue) { strays += 1 }
        }
        if strays > 0 { done.append(strays == 1 ? "Removed 1 line outside the plan" : "Removed \(strays) lines outside the plan") }
        // Every balcony and deck with its size, or a plain word that it couldn't be measured.
        done += measureOutdoorAreas()

        // Never a pass that takes away much of the drawing (a room seen twice going is not a loss).
        let wall = before.drawnWallLength
        if wall >= 5, drawnWallLength < wall * 0.7 {
            self = before
            return []
        }
        // Rooms joined or dropped above leave numbers behind ("Laundry 1" with one laundry left).
        if !done.isEmpty { renumberRooms() }
        return done
    }
}
