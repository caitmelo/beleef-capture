import Foundation

// Tidying a scan before the plan is built: squaring walls to the house's own axes, putting walls
// on the right level, fitting a stretch that lost its place back onto the rest, squaring a walked
// outline, and a short record of what was done. No RoomPlan or UIKit types, so it is testable.

/// An outdoor area the user walked or tapped out during the scan (a balcony, deck or courtyard).
public struct ScanOutdoor: Sendable {
    public var points: [Point2]
    public var story: Int
    /// Height of its floor in the scan's axes, if known. Used to pick the level.
    public var floorY: Double?
    public var kind: String
    public init(points: [Point2], story: Int, floorY: Double? = nil, kind: String = "balcony") {
        self.points = points
        self.story = story
        self.floorY = floorY
        self.kind = kind
    }
}

/// The path walked up or down a staircase, marked by the user with "Going upstairs".
public struct ScanStairPath: Sendable {
    public var points: [Point2]
    public var lowerStory: Int
    public init(points: [Point2], lowerStory: Int) {
        self.points = points
        self.lowerStory = lowerStory
    }
}

/// What the capture itself reported: how many stretches, pauses and lost places.
public struct ScanCaptureNotes: Sendable {
    public var stretches: Int?
    public var frameBreaks: Int?
    public var thermalPauses: Int?
    public var relocalised: Int?
    /// The floor tracker's decisions during the scan, in order.
    public var levelEvents: [String]?
    /// Parts made again from the raw stretches because the joined structure was turned or moved against them.
    public var rejoined: [String]?
    public init() {}
}

/// A short record of how a scan became a plan. Kept with the home and sent with "Report a problem".
public struct ScanDiagnostic: Codable, Hashable, Sendable {
    public var stretches: Int?
    public var frameBreaks: Int?
    public var thermalPauses: Int?
    public var piecesAligned: Int?
    public var piecesLoose: Int?
    public var wallsIn: Int?
    public var wallsOut: Int?
    public var snapped: Int?
    public var levelMoves: Int?
    /// Levels made by separating walls that lay over each other at two angles.
    public var levelsSplit: Int?
    /// Levels set over the plan without stairs or an outline to go by.
    public var levelsUnsure: Int?
    public var levels: Int?
    public var rooms: Int?
    /// Length in metres of each gap the app closed by itself.
    public var closures: [Double]?
    public var openEnds: Int?
    public var outdoorAreas: Int?
    public var notes: [String]?
    /// How the plan was built from the scan: `PlanMode.rawValue` ("apple" or "full"). Nil for homes made before
    /// there was a choice (those were all built with the full clean-up).
    public var planMode: String?

    public init() {}

    public var text: String {
        func n(_ v: Int?) -> String { v.map(String.init) ?? "?" }
        var lines = [
            "Stretches: \(n(stretches)), lost place: \(n(frameBreaks)), heat pauses: \(n(thermalPauses))",
            "Pieces fitted back: \(n(piecesAligned)), pieces left loose: \(n(piecesLoose))",
            "Walls in: \(n(wallsIn)), walls on plan: \(n(wallsOut)), squared: \(n(snapped)), moved level: \(n(levelMoves))",
            "Levels: \(n(levels)), rooms: \(n(rooms)), open ends left: \(n(openEnds)), outdoor areas: \(n(outdoorAreas))",
        ]
        let closed = (closures ?? []).map { String(format: "%.1f", $0) }.joined(separator: ", ")
        lines.append("Gaps closed (m): \(closed.isEmpty ? "none" : closed)")
        for note in notes ?? [] { lines.append(note) }
        return lines.joined(separator: "\n")
    }
}

extension PlanBuilder {
    /// The direction (radians) most wall length runs along, folded into a quarter turn.
    static func dominantAngle(_ walls: [ScanSurface]) -> Double { -squaringAngle(walls) }

    /// Turns every wall, door and window that is within `tolerance` of the house's two main
    /// directions exactly onto that direction (about its own middle), then brings walls that run
    /// along almost the same line onto one line. Walls genuinely at another angle are left alone.
    /// Returns the tidied surfaces and how many walls were turned.
    static func snapToAxes(_ surfaces: [ScanSurface], dominant: Double,
                           tolerance: Double = 7 * Double.pi / 180) -> (surfaces: [ScanSurface], snapped: Int) {
        var out = surfaces
        var snapped = 0
        let quarter = Double.pi / 2
        // Which of the two main directions each surface runs along (0 or 1), or nil if neither.
        var family = [Int?](repeating: nil, count: out.count)
        for i in out.indices {
            // A piece of a curved wall keeps its own direction: the arc is never flattened.
            if out[i].curved && KeptShapes.enabled { continue }
            let a = atan2(out[i].axis.y, out[i].axis.x)
            let k = ((a - dominant) / quarter).rounded()
            let diff = (a - dominant) - k * quarter
            guard abs(diff) <= tolerance else { continue }
            let target = dominant + k * quarter
            if abs(diff) > 1e-4 {
                out[i].axis = Point2(cos(target), sin(target))
                if out[i].kind == .wall { snapped += 1 }
            }
            family[i] = abs(Int(k)) % 2
        }

        // Walls of one family that sit within 12 cm of the same line and overlap or nearly touch
        // along it are one wall line: put them on their length-weighted average.
        let u = Point2(cos(dominant), sin(dominant)), v = Point2(-sin(dominant), cos(dominant))
        for fam in 0...1 {
            let along = fam == 0 ? u : v, across = fam == 0 ? v : u
            let ids = out.indices.filter { family[$0] == fam && out[$0].kind == .wall }
            guard ids.count > 1 else { continue }
            var parent = Array(0..<ids.count)
            func find(_ i: Int) -> Int {
                var i = i
                while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
                return i
            }
            for x in 0..<ids.count {
                for y in (x + 1)..<ids.count {
                    let p = out[ids[x]], q = out[ids[y]]
                    guard p.story == q.story, abs(p.center.dot(across) - q.center.dot(across)) <= 0.12 else { continue }
                    let pc = p.center.dot(along), qc = q.center.dot(along)
                    let gap = abs(pc - qc) - (p.width + q.width) / 2
                    guard gap <= 0.6 else { continue }
                    let a = find(x), b = find(y)
                    if a != b { parent[b] = a }
                }
            }
            var groups: [Int: [Int]] = [:]
            for x in 0..<ids.count { groups[find(x), default: []].append(ids[x]) }
            for (_, members) in groups where members.count > 1 {
                var sum = 0.0, weight = 0.0
                for m in members {
                    sum += out[m].center.dot(across) * out[m].width
                    weight += out[m].width
                }
                guard weight > 0 else { continue }
                let line = sum / weight
                for m in members {
                    let off = line - out[m].center.dot(across)
                    out[m].center = out[m].center + across * off
                }
            }
        }
        return (out, snapped)
    }

    /// The floor heights the walls stand on, lowest first. One entry for a single-level home.
    static func floorHeights(_ walls: [ScanSurface]) -> [Double] {
        let bases = walls.map { (base: $0.centerY - $0.height / 2, width: $0.width) }.sorted { $0.base < $1.base }
        guard !bases.isEmpty else { return [] }
        // Split where the wall bases jump by more than 1.2 m.
        var groups: [[(base: Double, width: Double)]] = [[bases[0]]]
        for b in bases.dropFirst() {
            if b.base - (groups[groups.count - 1].last?.base ?? b.base) > 1.2 {
                groups.append([b])
            } else {
                groups[groups.count - 1].append(b)
            }
        }
        // A handful of walls part-way up (beside a staircase) are not a level of their own.
        let biggest = groups.map { $0.reduce(0) { $0 + $1.width } }.max() ?? 0
        var kept: [[(base: Double, width: Double)]] = []
        for g in groups {
            let total = g.reduce(0) { $0 + $1.width }
            // Only a few metres of wall part-way up: never a whole floor that was partly captured.
            if !kept.isEmpty, total < 2.5, total < biggest * 0.15 {
                kept[kept.count - 1].append(contentsOf: g)
            } else {
                kept.append(g)
            }
        }
        return kept.map { g in
            let sorted = g.map(\.base).sorted()
            return sorted[sorted.count / 2]
        }
    }

    /// Puts every wall on the level whose floor it stands on, and doors, windows and objects on the
    /// level they are in, going by height. When the heights show only one level, everything goes on it. Returns how many walls changed level.
    @discardableResult
    static func regroupStories(_ scan: inout ScanData) -> Int {
        let walls = scan.surfaces.filter { $0.kind == .wall }
        let floors = floorHeights(walls)
        scan.floorHeights = floors
        let first = scan.stories.first ?? 0
        // Floors within about a metre of each other (a sunken lounge, a few steps, a split threshold)
        // are one level, whatever level numbers the scanner gave them.
        if floors.count == 1 {
            // Unless the scanner's own levels lie over each other: those are stacked floors whose
            // heights were lost (the camera lost its place on the stairs). They stay apart.
            if LevelSeparation.storiesAreStacked(scan) { return 0 }
            var merged = 0
            for i in scan.surfaces.indices where scan.surfaces[i].story != first {
                if scan.surfaces[i].kind == .wall { merged += 1 }
                scan.surfaces[i].story = first
            }
            for i in scan.objects.indices { scan.objects[i].story = first }
            for i in scan.sections.indices { scan.sections[i].story = first }
            return merged
        }
        guard floors.count >= 2 else { return 0 }
        func level(standingAt base: Double) -> Int {
            var best = 0
            for (k, f) in floors.enumerated() where abs(base - f) < abs(base - floors[best]) { best = k }
            return best
        }
        func level(containing y: Double) -> Int {
            var best = 0
            for (k, f) in floors.enumerated() where y >= f - 0.4 { best = k }
            return best
        }
        var moved = 0
        for i in scan.surfaces.indices {
            let s = scan.surfaces[i]
            let k = s.kind == .wall ? level(standingAt: s.centerY - s.height / 2) : level(containing: s.centerY)
            if s.kind == .wall, s.story != first + k { moved += 1 }
            scan.surfaces[i].story = first + k
        }
        for i in scan.objects.indices {
            guard let y = scan.objects[i].centerY else { continue }
            scan.objects[i].story = first + level(containing: y)
        }
        for i in scan.sections.indices {
            guard let y = scan.sections[i].centerY else { continue }
            scan.sections[i].story = first + level(containing: y + 0.5)
        }
        return moved
    }

    /// The level whose floor is nearest a height, or `fallback` when heights are not known.
    static func story(forFloorY y: Double?, in scan: ScanData, fallback: Int) -> Int {
        guard let y, scan.floorHeights.count >= 2 else { return fallback }
        var best = 0
        for (k, f) in scan.floorHeights.enumerated() where abs(y - f) < abs(y - scan.floorHeights[best]) { best = k }
        return (scan.stories.first ?? 0) + best
    }
}

/// Fits a stretch of scan that lost its place (the phone was locked, or got too hot) back onto the
/// rest of the scan, using the walls both of them saw.
public enum StretchAligner {
    public struct Fit: Sendable {
        /// The piece is turned by this much about the origin, then moved by `shift`.
        public var angle: Double
        public var shift: Point2
        /// Metres of the piece's wall that land on a wall of the base.
        public var matched: Double
    }

    static func turn(_ p: Point2, _ angle: Double) -> Point2 {
        let c = cos(angle), s = sin(angle)
        return Point2(p.x * c - p.y * s, p.x * s + p.y * c)
    }

    public static func place(_ p: Point2, _ fit: Fit) -> Point2 { turn(p, fit.angle) + fit.shift }

    /// A wall of the piece (already placed) crossing a base wall well away from both walls' ends.
    /// Real walls don't pass through each other, so each crossing counts against a placement.
    static func crosses(_ p: ScanSurface, _ b: ScanSurface) -> Bool {
        let r = p.axis * p.width, q = b.axis * b.width
        let den = r.cross(q)
        guard abs(den) > 1e-9 else { return false }
        let w = b.a - p.a
        let t = w.cross(q) / den, u = w.cross(r) / den
        return t * p.width > 0.4 && (1 - t) * p.width > 0.4 && u * b.width > 0.4 && (1 - u) * b.width > 0.4
    }

    /// The best rigid fit of `piece` onto `base`, or nil when they share too little wall to be sure,
    /// or when a different placement fits nearly as well (a square house can match itself turned
    /// round). A piece that can't be placed for certain is left for the user to line up.
    public static func fit(piece: [ScanSurface], onto base: [ScanSurface]) -> Fit? {
        let pw = piece.filter { $0.kind == .wall && $0.width >= 0.5 }
        let bw = base.filter { $0.kind == .wall && $0.width >= 0.5 }
        guard pw.count >= 2, bw.count >= 2 else { return nil }
        let turnBy = PlanBuilder.dominantAngle(bw) - PlanBuilder.dominantAngle(pw)
        let total = pw.reduce(0) { $0 + $1.width }
        // The box around everything the base saw.
        var lo = bw[0].a, hi = bw[0].a
        for b in bw {
            for e in [b.a, b.b] {
                lo = Point2(min(lo.x, e.x), min(lo.y, e.y))
                hi = Point2(max(hi.x, e.x), max(hi.y, e.y))
            }
        }
        var found: [(score: Double, fit: Fit)] = []

        for quarter in 0..<4 {
            let angle = turnBy + Double(quarter) * Double.pi / 2
            let turned: [ScanSurface] = pw.map { s in
                var t = s
                t.center = turn(s.center, angle)
                t.axis = turn(s.axis, angle)
                return t
            }
            // Try sliding each of the piece's longest walls onto each base wall of about its length.
            let longest = turned.sorted { $0.width > $1.width }.prefix(12)
            var shifts: [Point2] = []
            for p in longest {
                for b in bw where abs(p.axis.cross(b.axis)) < 0.09 && abs(p.width - b.width) <= max(0.3, 0.15 * b.width) {
                    shifts.append(b.center - p.center)
                }
            }
            let refAxis = turned[0].axis
            for shift in shifts {
                var matched = 0.0
                var first = 0.0, second = 0.0   // matched length in each of the two wall directions
                var crossings = 0.0, stray = 0.0
                for wall in turned {
                    var p = wall
                    p.center = wall.center + shift
                    var top = 0.0
                    for b in bw {
                        if abs(p.axis.cross(b.axis)) >= 0.09 {
                            if crosses(p, b) { crossings += 1 }
                            continue
                        }
                        let d = p.center - b.center
                        guard abs(d.cross(b.axis)) <= 0.15 else { continue }
                        let overlap = min(p.width, b.width, (p.width + b.width) / 2 - abs(d.dot(b.axis)))
                        if overlap > top { top = overlap }
                    }
                    if top <= 0.3 {
                        // A wall of the piece sitting unmatched in the middle of what the base already
                        // scanned is a sign of a wrong placement.
                        let c = p.center
                        if c.x > lo.x + 0.5, c.x < hi.x - 0.5, c.y > lo.y + 0.5, c.y < hi.y - 0.5 { stray += p.width }
                        continue
                    }
                    matched += top
                    if abs(p.axis.cross(refAxis)) < 0.5 { first += top } else { second += top }
                }
                guard first >= 0.8, second >= 0.8 else { continue }
                found.append((matched - 2 * crossings - stray, Fit(angle: angle, shift: shift, matched: matched)))
            }
        }
        found.sort { $0.score > $1.score }
        guard let best = found.first, best.score >= max(2.5, total * 0.2) else { return nil }
        for other in found.dropFirst() {
            let turnApart = abs((other.fit.angle - best.fit.angle).remainder(dividingBy: 2 * Double.pi))
            let same = turnApart < 0.05 && other.fit.shift.distance(to: best.fit.shift) < 0.5
            if same { continue }
            if other.score > best.score * 0.85 { return nil }
            break
        }
        return best.fit
    }

    /// Moves everything in a scan by a fit.
    public static func apply(_ fit: Fit, to scan: inout ScanData) {
        for i in scan.surfaces.indices {
            scan.surfaces[i].center = place(scan.surfaces[i].center, fit)
            scan.surfaces[i].axis = turn(scan.surfaces[i].axis, fit.angle)
        }
        for i in scan.objects.indices {
            scan.objects[i].center = place(scan.objects[i].center, fit)
            scan.objects[i].rotation += fit.angle
        }
        for i in scan.sections.indices { scan.sections[i].center = place(scan.sections[i].center, fit) }
        for i in scan.outdoor.indices { scan.outdoor[i].points = scan.outdoor[i].points.map { place($0, fit) } }
        for i in scan.stairPaths.indices { scan.stairPaths[i].points = scan.stairPaths[i].points.map { place($0, fit) } }
    }
}

/// Turns a walked or tapped outline into a neat shape square to the house.
public enum OutlineSquaring {
    /// Drops points closer than `step` to the one before and points that sit on a straight line.
    public static func simplify(_ points: [Point2], step: Double = 0.25, bend: Double = 0.2) -> [Point2] {
        var kept: [Point2] = []
        for p in points where kept.last.map({ $0.distance(to: p) >= step }) ?? true { kept.append(p) }
        if kept.count > 2, let f = kept.first, let l = kept.last, f.distance(to: l) < step * 2 { kept.removeLast() }
        // Remove points that barely bend the line (Douglas–Peucker, on the closed ring, in a few passes).
        var changed = true
        while changed, kept.count > 4 {
            changed = false
            for i in kept.indices {
                let a = kept[(i + kept.count - 1) % kept.count], b = kept[(i + 1) % kept.count]
                if Geometry.distance(from: kept[i], toSegment: a, b) < bend {
                    kept.remove(at: i)
                    changed = true
                    break
                }
            }
        }
        return kept
    }

    /// Makes each edge that is within 20° of the house's two directions run exactly along it, so a
    /// walked rectangle comes out as a rectangle. `axis` is the house's main direction in radians.
    public static func square(_ points: [Point2], axis: Double) -> [Point2] {
        let ring = simplify(points)
        guard ring.count >= 3 else { return ring }
        let u = Point2(cos(axis), sin(axis)), v = Point2(-sin(axis), cos(axis))
        // Work in the house's own axes.
        var local = ring.map { Point2($0.dot(u), $0.dot(v)) }
        let n = local.count
        // Each edge is "across" (keeps y), "up" (keeps x) or free.
        var kinds: [Int] = []
        for i in 0..<n {
            let d = local[(i + 1) % n] - local[i]
            let a = abs(atan2(d.y, d.x))
            let limit = 20 * Double.pi / 180
            if a < limit || a > Double.pi - limit { kinds.append(0) }
            else if abs(a - Double.pi / 2) < limit { kinds.append(1) }
            else { kinds.append(2) }
        }
        // An "across" edge puts both its ends at their shared average y; an "up" edge the same for x.
        for i in 0..<n {
            let j = (i + 1) % n
            if kinds[i] == 0 {
                let y = (local[i].y + local[j].y) / 2
                local[i].y = y
                local[j].y = y
            }
        }
        for i in 0..<n {
            let j = (i + 1) % n
            if kinds[i] == 1 {
                let x = (local[i].x + local[j].x) / 2
                local[i].x = x
                local[j].x = x
            }
        }
        return local.map { u * $0.x + v * $0.y }
    }
}

/// Spots the part of a walk where the phone was carried up or down stairs, from its height.
public enum StairsDetector {
    /// True when the height at `time` is in a run that rises or falls by more than `rise` metres
    /// within `window` seconds. `samples` are (time, height) pairs in time order.
    public static func onStairs(_ samples: [(time: Double, height: Double)], at time: Double,
                                rise: Double = 1.0, window: Double = 8) -> Bool {
        let near = samples.filter { abs($0.time - time) <= window / 2 }
        guard let lo = near.map(\.height).min(), let hi = near.map(\.height).max(), near.count >= 3 else { return false }
        guard hi - lo >= rise else { return false }
        // The height at this moment has to be part of the climb, not the landing before or after it.
        guard let here = near.min(by: { abs($0.time - time) < abs($1.time - time) })?.height else { return false }
        return here > lo + 0.15 && here < hi - 0.15
    }
}

extension Floor {
    /// Adds a balcony, deck or courtyard from its outline. It has no walls of its own, is drawn in the
    /// outdoor style, prints its size and counts as outdoor area, never as internal size.
    @discardableResult
    public mutating func addOutdoorArea(_ outline: [Point2], kind: RoomKind = .balcony) -> UUID? {
        guard outline.count >= 3, Geometry.area(outline) >= 0.5 else { return nil }
        let outdoor0: RoomKind = kind.isExternal && kind != .garage ? kind : .balcony
        // A void drawn where the user has now walked a balcony was the balcony all along.
        let before = rooms.count
        let strayVoids = Set(rooms.filter { $0.isVoid && $0.isSection && Geometry.contains(outline, Geometry.centroid(polygon(of: $0))) }.map(\.id))
        rooms.removeAll { strayVoids.contains($0.id) }
        if rooms.count != before { pruneVertices() }
        // An unnamed room already drawn there becomes the outdoor area rather than gaining a copy.
        if let i = rooms.firstIndex(where: { r in
            r.kind == .other && !r.isSection && (r.name.isEmpty || PlanNames.isAutomatic(r.name))
                && Geometry.contains(outline, Geometry.centroid(polygon(of: r)))
        }) {
            rooms[i].kind = outdoor0
            rooms[i].name = ""
            rooms[i].showSize = true
            renumberRooms()
            return rooms[i].id
        }
        let corners = outline.map { Vertex(position: $0) }
        vertices.append(contentsOf: corners)
        let outdoor: RoomKind = kind.isExternal && kind != .garage ? kind : .balcony
        var room = Room(name: "", kind: outdoor, vertexIDs: corners.map(\.id), showSize: true)
        room.isSection = true
        room.outdoorArea = true
        rooms.append(room)
        renumberRooms()
        return room.id
    }

    /// Doors on an outside wall with nothing drawn beyond them: likely to open onto a balcony or
    /// deck the scanner could not see. Returns the middle of each such door.
    public func doorsToNowhere() -> [Point2] {
        var out: [Point2] = []
        let free = rooms.filter(\.isSection).map { polygon(of: $0) }
        let enclosed = rooms.filter { !$0.isSection }
        for opening in openings where opening.kind != .window && opening.kind != .opening {
            guard let wall = wall(opening.wallID), !wall.isDivider, case let (a, b)? = ends(of: wall),
                  let centre = center(of: opening) else { continue }
            let normal = (b - a).normalized.perpendicular
            // Which sides of the door are inside a room.
            let sides = [centre + normal * 0.6, centre - normal * 0.6]
            let inside = sides.map { p in enclosed.contains { Geometry.contains(polygon(of: $0), p) } }
            guard inside[0] != inside[1] else { continue }
            let beyond = inside[0] ? sides[1] : sides[0]
            let far = inside[0] ? centre - normal * 1.2 : centre + normal * 1.2
            if free.contains(where: { Geometry.contains($0, beyond) || Geometry.contains($0, far) }) { continue }
            out.append(centre)
        }
        return out
    }
}

extension Wall {
    /// A balustrade or half-height wall rather than a full wall: under 1.4 m as scanned.
    public var isLow: Bool { !isDivider && height < 1.4 }
}

extension Floor {
    /// The share (0 to 1) of a ring's edge that runs along low walls.
    public func lowWallShare(ofRing ring: [UUID]) -> Double {
        guard ring.count >= 3 else { return 0 }
        var low = 0.0, total = 0.0
        for i in ring.indices {
            let a = ring[i], b = ring[(i + 1) % ring.count]
            guard let pa = point(a), let pb = point(b) else { continue }
            let length = pa.distance(to: pb)
            total += length
            if let wall = walls.first(where: { ($0.start == a && $0.end == b) || ($0.start == b && $0.end == a) }), wall.isLow {
                low += length
            }
        }
        return total > 0 ? low / total : 0
    }

    /// A wall that carries a door or window but stops short inside a room is the wall the scanner
    /// lost part of (often a glass sliding door to a balcony). It is run straight on to the wall in
    /// front of it, up to 3 m, so the room stops at the door. Returns how many ends were run on.
    @discardableResult
    public mutating func closeDoorWalls() -> Int {
        var done = 0
        for _ in 0..<20 {
            let open = Set(openEnds.map(\.vertexID))
            var moved = false
            for end in looseEnds where !open.contains(end.vertexID) {
                guard let wall = walls.first(where: { $0.start == end.vertexID || $0.end == end.vertexID }),
                      openings.contains(where: { $0.wallID == wall.id && $0.kind != .opening }) else { continue }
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

    /// Rooms the app has not been able to name that are mostly edged by low walls are balconies.
    public mutating func markBalconies() {
        for i in rooms.indices where rooms[i].kind == .other && !rooms[i].isSection {
            guard rooms[i].name.isEmpty || PlanNames.isAutomatic(rooms[i].name) else { continue }
            if lowWallShare(ofRing: rooms[i].vertexIDs) >= 0.35 {
                rooms[i].kind = .balcony
                rooms[i].name = ""
                rooms[i].showSize = true
            }
        }
    }

    /// "Part of this is outside": cuts a room along a line with a real wall (a door can then be put
    /// on it) and makes the smaller part an outdoor area, out of the internal size. Returns the
    /// outdoor room's id.
    @discardableResult
    public mutating func splitOffOutdoor(_ roomID: UUID, from p: Point2, to q: Point2, kind: RoomKind = .balcony) -> UUID? {
        guard let made = splitRoom(roomID, from: p, to: q) else { return nil }
        if let i = walls.firstIndex(where: { $0.id == made.divider }) {
            walls[i].isDivider = false
            walls[i].isAssumed = false
            walls[i].thickness = walls.filter { !$0.isDivider && $0.id != made.divider }.map(\.thickness).max() ?? 0.11
        }
        let parts = rooms.filter { made.rooms.contains($0.id) }
        guard parts.count == 2, let outer = parts.min(by: { area(of: $0) < area(of: $1) }),
              let i = rooms.firstIndex(where: { $0.id == outer.id }) else { return nil }
        rooms[i].kind = kind
        rooms[i].name = ""
        rooms[i].showSize = true
        // Furniture the scan left on that side stays; the inner room keeps its own name.
        renumberRooms()
        refreshApproximate()
        return outer.id
    }

    /// Marks a room as a void (open to the level below) or back again. A void is drawn with a dashed
    /// edge and a cross, prints "VOID" and is left out of the internal size.
    public mutating func setVoid(_ roomID: UUID, _ on: Bool) {
        guard let i = rooms.firstIndex(where: { $0.id == roomID }) else { return }
        rooms[i].voidSpace = on ? true : nil
        if on {
            rooms[i].name = "Void"
            rooms[i].kind = .other
            rooms[i].showSize = false
        } else if rooms[i].name == "Void" {
            rooms[i].name = ""
            renumberRooms()
        }
    }
}

extension Project {
    /// Where an upper level is open to the one below: a room or pocket on the upper level that sits
    /// over the stairs' own footprint and has no floor fittings in it. Each is marked as a void.
    /// Conservative: only a space on the upper level whose middle is over a flight drawn on the
    /// level below, and which is not itself the stairs. Returns how many were marked.
    @discardableResult
    public mutating func markVoidsOverStairs() -> Int {
        var marked = 0
        let order = floors.indices.sorted { floors[$0].level < floors[$1].level }
        for (n, upper) in order.enumerated() where n > 0 {
            let lower = order[n - 1]
            let flights = floors[lower].icons.filter { $0.symbol == "stairs" }
            for room in floors[upper].rooms where !room.isSection && room.voidSpace != true && room.kind == .other {
                let poly = floors[upper].polygon(of: room)
                guard poly.count >= 3, Geometry.area(poly) < 14 else { continue }
                let c = Geometry.centroid(poly)
                // Over a flight below, but with no flight of its own on this level (that would be the stairwell).
                let over = flights.contains { $0.position.distance(to: c) < max(1.2, $0.depth / 2) }
                let ownFlight = floors[upper].icons.contains { ($0.symbol == "stairs.down" || $0.symbol == "stairs") && Geometry.contains(poly, $0.position) }
                let fitted = floors[upper].icons.contains { Geometry.contains(poly, $0.position) }
                if over, !ownFlight, !fitted {
                    floors[upper].setVoid(room.id, true)
                    marked += 1
                }
            }
        }
        return marked
    }
}
