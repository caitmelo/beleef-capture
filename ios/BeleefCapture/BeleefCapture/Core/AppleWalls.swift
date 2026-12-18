import Foundation

// The "Apple walls" plan: the plan is Apple's own walls, doors, windows and openings, exactly as RoomPlan returned
// them (StructureBuilder's join where it agrees with the room captures, otherwise the captures themselves in the
// walk's shared coordinates, see `parts`). Nothing is invented: no gap is closed, no glass is guessed from the
// mesh, no wall is run on, squared or moved (beyond joining wall ends that already meet within 10 cm), no part of
// the scan is stitched on at an angle. A room is made only where real scanned walls (or Apple's own doors and
// openings) close round it; its size and area come from those walls. Space the walls don't close gets no room
// and no area, only a quiet note. The full clean-up (PlanBuilder + PlanPipeline) is kept behind the setting
// `PlanMode.fullCleanup` so the two can be compared.

/// How a plan is made from a scan.
public enum PlanMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Apple's walls, doors and windows exactly as scanned (the default).
    case appleWalls = "apple"
    /// Every clean-up step: gaps closed, walls squared, glass from the mesh, pieces fitted, open plans split.
    case fullCleanup = "full"

    public var id: String { rawValue }

    /// The setting's key (Settings → Plan cleanup).
    public static let settingKey = "beleef.planMode"

    /// The mode new scans and Rebuild use: the user's choice, Apple walls until they choose otherwise.
    public static var current: PlanMode {
        UserDefaults.standard.string(forKey: settingKey).flatMap(PlanMode.init(rawValue:)) ?? .appleWalls
    }

    public static func choose(_ mode: PlanMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: settingKey)
    }

    public var title: String {
        switch self {
        case .appleWalls: return "Apple walls"
        case .fullCleanup: return "Full cleanup"
        }
    }

    public var detail: String {
        switch self {
        case .appleWalls:
            return "The walls, doors and windows exactly as the scanner returned them. Rooms and areas only where the scanned walls close. Nothing is guessed."
        case .fullCleanup:
            return "Closes gaps, squares walls, adds glass seen in the mesh, fits loose parts back and splits open-plan spaces. Some lines are guesses."
        }
    }
}

public enum AppleWalls {
    /// Wall ends (and a wall end and another wall's side) closer than this already meet: they are one corner.
    public static let endJoin = 0.10
    /// Two scanned walls whose ends are both within this of each other (a wall seen in two captures) are the same wall, drawn once.
    public static let sameWall = 0.05
    /// A door, window or opening this close to a wall's line sits in that wall.
    public static let holdReach = 0.15
    /// Rooms smaller than this (m²) are not made.
    public static let smallestRoom = 0.5

    /// One part of the scan as Apple joined it, on one level.
    struct Part {
        var data: ScanData
        var level: Int
        /// The axes it was scanned in (nil: the main part's).
        var axes: Int?
        /// 0 for the structure the phone joined first, then the pieces in order.
        var order: Int
        var wallLength: Double { data.surfaces.filter { $0.kind == .wall }.reduce(0) { $0 + $1.width } }
        var wallCount: Int { data.surfaces.filter { $0.kind == .wall }.count }
    }

    /// Where each part of the plan comes from, for the notes.
    struct Source {
        var level: Int
        var fromCaptures: Bool
        var captures: Int
    }

    /// The parts of a scan, each on the level it was scanned on, in the coordinates it was scanned in.
    ///
    /// Everything scanned in one camera session (one set of axes, no lost place between) shares one world: each room
    /// capture (stretch) is already where it belongs. Apple's joined structure for those captures is used, as Beleef
    /// Floorplans does (StructureBuilder may move walls when it joins), unless it is clearly broken (`broken`: a capture
    /// turned in the join, most of the walls dropped); then the captures are drawn as RoomPlan returned them, in their
    /// shared coordinates, with no turning or fitting. A part scanned after the camera lost
    /// its place has axes of its own: it is never stitched on. A structure whose walls stand at two clearly different
    /// floor heights (a scan made before floors were tracked) gives one part per floor; nothing is moved.
    static func parts(of input: ScanData, sources: inout [Source]) -> [Part] {
        var reasons: [String] = []
        return parts(of: input, sources: &sources, reasons: &reasons)
    }

    static func parts(of input: ScanData, sources: inout [Source], reasons: inout [String]) -> [Part] {
        // Apple's joined structures: the main one, then the pieces, each with its axes (frame) and floor.
        var main = input
        main.pieces = []
        main.rawStretches = []
        var structures: [(data: ScanData, frame: Int, level: Int, order: Int)] = [(main, input.axes ?? 0, input.trackedLevel ?? 0, 0)]
        for (n, piece) in input.pieces.enumerated() {
            structures.append((piece, piece.axes ?? -1 - n, piece.trackedLevel ?? piece.pieceLevel, n + 1))
        }
        // Each capture goes with the structure that holds its walls (RoomPlan keeps their identifiers).
        var owner: [Int: Int] = [:]
        for (k, raw) in input.rawStretches.enumerated() {
            let ids = Set(raw.data.surfaces.compactMap(\.identifier))
            guard !ids.isEmpty else { continue }
            var best: (index: Int, shared: Int)?
            for (i, st) in structures.enumerated() {
                let shared = st.data.surfaces.filter { $0.identifier.map(ids.contains) == true }.count
                if shared > 0, shared > (best?.shared ?? 0) { best = (i, shared) }
            }
            if let found = best { owner[k] = found.index }
        }
        // A capture none of whose walls Apple kept goes with the other captures of its part of the walk.
        for k in input.rawStretches.indices where owner[k] == nil {
            let part = input.rawStretches[k].part
            if let mate = input.rawStretches.indices.first(where: { owner[$0] != nil && input.rawStretches[$0].part == part }) {
                owner[k] = owner[mate]
            }
        }
        // One group per frame and floor: the structures and the captures in it.
        var keys: [(frame: Int, level: Int)] = []
        for st in structures where !keys.contains(where: { $0.frame == st.frame && $0.level == st.level }) {
            keys.append((st.frame, st.level))
        }
        var out: [Part] = []
        for (g, key) in keys.enumerated() {
            let members = structures.indices.filter { structures[$0].frame == key.frame && structures[$0].level == key.level }
            let order = members.map { structures[$0].order }.min() ?? g
            var built = ScanData()
            for i in members { merge(structures[i].data, into: &built) }
            built.trackedLevel = key.level
            let captures = input.rawStretches.indices.filter { owner[$0].map(members.contains) == true }
            var data = built
            var fromCaptures = false
            if !captures.isEmpty {
                var raw = ScanData()
                for k in captures { merge(input.rawStretches[k].data, into: &raw) }
                let captureData = captures.map { input.rawStretches[$0].data }
                if let why = broken(built: built.surfaces, captures: captureData) {
                    reasons.append("\(Floor.defaultName(level: key.level)): \(why)")
                    // The user's answers, in these axes, on the captures; balconies and stair walks stay as marked.
                    ScanCorrections.apply(input.corrections, to: &raw, axes: key.frame)
                    raw.outdoor = built.outdoor
                    raw.stairPaths = built.stairPaths
                    data = raw
                    fromCaptures = true
                }
            }
            data.startHeading = input.startHeading
            data.capture = input.capture
            let before = out.count
            add(data, base: key.level, axes: key.frame, order: order, into: &out)
            for p in out[before...] { sources.append(Source(level: p.level, fromCaptures: fromCaptures, captures: captures.count)) }
        }
        return out
    }

    static func merge(_ d: ScanData, into all: inout ScanData) {
        all.surfaces += d.surfaces
        all.objects += d.objects
        all.sections += d.sections
        all.outdoor += d.outdoor
        all.stairPaths += d.stairPaths
    }

    /// Splits one part by floor heights (nothing is moved) and adds a part per floor.
    static func add(_ whole: ScanData, base: Int, axes: Int?, order: Int, into out: inout [Part]) {
        var d = whole
        _ = PlanBuilder.regroupStories(&d)
        let stories = d.stories
        guard let first = stories.first else { return }
        for story in stories {
            var one = ScanData()
            one.surfaces = d.surfaces.filter { $0.story == story }
            one.objects = d.objects.filter { $0.story == story }
            one.sections = d.sections.filter { $0.story == story }
            one.outdoor = story == first ? d.outdoor : []
            one.startHeading = d.startHeading
            one.capture = d.capture
            let level = base + story - first
            for i in one.surfaces.indices { one.surfaces[i].story = level }
            for i in one.objects.indices { one.objects[i].story = level }
            for i in one.sections.indices { one.sections[i].story = level }
            for i in one.outdoor.indices { one.outdoor[i].story = level }
            out.append(Part(data: one, level: level, axes: axes, order: order))
        }
    }

    /// Why Apple's joined structure can't be used for these captures, or nil when it can. Broken means: a capture's
    /// walls came out turned more than 8° against another capture's in the join (166 Belmore Rd, 18 Dec: about 75°),
    /// or moved more than a metre against it; a capture with walls has none of them in the join; or the join kept
    /// under half of the captured wall length.
    static func broken(built: [ScanSurface], captures: [ScanData]) -> String? {
        let joined = built.filter { $0.kind == .wall }
        guard !joined.isEmpty else { return "no joined structure was saved" }
        var byID: [UUID: ScanSurface] = [:]
        for w in joined { if let id = w.identifier { byID[id] = w } }
        var capturedLength = 0.0
        // How far each capture was turned in the join (signed, folded to ±90°). The join may turn the whole drawing;
        // only captures turned against each other are broken.
        var turnOf: [(capture: Int, degrees: Double)] = []
        for (n, capture) in captures.enumerated() {
            let walls = capture.surfaces.filter { $0.kind == .wall && !$0.curved }
            capturedLength += walls.reduce(0) { $0 + $1.width }
            var turns: [Double] = []
            for w in walls where w.width >= 0.5 {
                guard let id = w.identifier, let j = byID[id], !j.curved else { continue }
                var d = atan2(w.axis.cross(j.axis), w.axis.dot(j.axis)) * 180 / .pi
                while d > 90 { d -= 180 }
                while d <= -90 { d += 180 }
                turns.append(d)
            }
            if !turns.isEmpty {
                let sorted = turns.sorted()
                turnOf.append((n, sorted[sorted.count / 2]))
            }
            let capturedWalls = walls.filter { $0.width >= 0.5 }
            if capturedWalls.count >= 2, !capturedWalls.contains(where: { $0.identifier.map { byID[$0] != nil } == true }) {
                return "room capture \(n + 1) was dropped from Apple's join"
            }
        }
        // Where each capture landed in the join, once the join's own turn is taken out: captures the join slid apart
        // by more than a metre (a room put beside a room it overlaps in the walk, 120 Uhrig Rd) are broken too. The
        // turn is the one of the capture with the most walls in the join.
        var counts: [Int: Int] = [:]
        for (n, capture) in captures.enumerated() {
            counts[n] = capture.surfaces.filter { $0.kind == .wall && $0.identifier.map { byID[$0] != nil } == true }.count
        }
        if let reference = turnOf.max(by: { (counts[$0.capture] ?? 0) < (counts[$1.capture] ?? 0) }) {
            let a = reference.degrees * .pi / 180, cs = cos(a), sn = sin(a)
            var shifts: [(capture: Int, by: Point2)] = []
            for t in turnOf {
                var d = abs(t.degrees - reference.degrees)
                if d > 90 { d = 180 - d }
                guard d <= 8 else { continue }
                var xs: [Double] = [], ys: [Double] = []
                for w in captures[t.capture].surfaces where w.kind == .wall && w.width >= 0.5 {
                    guard let id = w.identifier, let j = byID[id] else { continue }
                    let turned = Point2(w.center.x * cs - w.center.y * sn, w.center.x * sn + w.center.y * cs)
                    xs.append(j.center.x - turned.x)
                    ys.append(j.center.y - turned.y)
                }
                guard !xs.isEmpty else { continue }
                xs.sort()
                ys.sort()
                shifts.append((t.capture, Point2(xs[xs.count / 2], ys[ys.count / 2])))
            }
            for i in shifts.indices {
                for k in shifts.indices where k > i {
                    let gap = shifts[i].by.distance(to: shifts[k].by)
                    if gap > 1.0 {
                        return String(format: "room capture %d was moved %.1f m against room capture %d in Apple's join",
                                      shifts[k].capture + 1, gap, shifts[i].capture + 1)
                    }
                }
            }
        }
        for i in turnOf.indices {
            for k in turnOf.indices where k > i {
                var d = abs(turnOf[i].degrees - turnOf[k].degrees)
                if d > 90 { d = 180 - d }
                if d > 8 {
                    return String(format: "room capture %d came out turned %.0f° against room capture %d in Apple's join",
                                  turnOf[k].capture + 1, d, turnOf[i].capture + 1)
                }
            }
        }
        let joinedLength = joined.reduce(0) { $0 + $1.width }
        if capturedLength > 2, joinedLength < capturedLength * 0.5 {
            return String(format: "Apple's join kept %.0f m of %.0f m of wall", joinedLength, capturedLength)
        }
        return nil
    }

    /// Whether Apple's joined walls are where the room captures put them: every captured wall lies along a joined
    /// wall, and every joined wall's ends lie on captured walls, within 10 cm.
    static func agrees(built: [ScanSurface], raw: [ScanSurface]) -> Bool {
        let b = built.filter { $0.kind == .wall }
        let r = raw.filter { $0.kind == .wall && $0.width >= 0.3 }
        guard !b.isEmpty else { return r.isEmpty }
        let reach = endJoin
        func near(_ p: Point2, _ list: [ScanSurface]) -> Bool {
            list.contains { Geometry.distance(from: p, toSegment: $0.a, $0.b) <= reach }
        }
        for w in r where !b.contains(where: { Geometry.distance(from: w.a, toSegment: $0.a, $0.b) <= reach
                                                && Geometry.distance(from: w.b, toSegment: $0.a, $0.b) <= reach }) {
            return false
        }
        for w in b where w.width >= 0.3 && !(near(w.a, raw.filter { $0.kind == .wall }) && near(w.b, raw.filter { $0.kind == .wall })) {
            return false
        }
        return true
    }

    /// Builds the plan. One structure per level is drawn: the one Apple joined with the most wall. Any other
    /// structure on that level (rooms StructureBuilder would not join) is left off and listed for a rescan.
    public static func build(_ input: ScanData, options: PlanBuilder.Options = PlanBuilder.Options()) -> PlanBuilder.Result {
        var diag = ScanDiagnostic()
        diag.planMode = PlanMode.appleWalls.rawValue
        diag.stretches = input.capture.stretches
        diag.frameBreaks = input.capture.frameBreaks
        diag.thermalPauses = input.capture.thermalPauses
        diag.wallsIn = input.surfaces.filter { $0.kind == .wall }.count
            + input.pieces.reduce(0) { $0 + $1.surfaces.filter { $0.kind == .wall }.count }
        var notes: [String] = ["Plan: Apple walls (the walls, doors and windows exactly as scanned)"]

        var sources: [Source] = []
        var reasons: [String] = []
        let all = parts(of: input, sources: &sources, reasons: &reasons).filter { $0.wallCount > 0 }
        for src in sources {
            if src.fromCaptures {
                notes.append("\(Floor.defaultName(level: src.level)): drawn from the \(src.captures) room capture\(src.captures == 1 ? "" : "s") as RoomPlan returned them, in the walk's own coordinates (Apple's join was broken)")
            } else {
                notes.append("\(Floor.defaultName(level: src.level)): Apple's joined structure")
            }
        }
        notes += reasons
        let levels = Array(Set(all.map(\.level))).sorted()
        var chosen: [Part] = []
        var leftOff: [Int: [Part]] = [:]
        for level in levels {
            let here = all.filter { $0.level == level }
            guard let best = here.max(by: { a, b in
                a.wallLength != b.wallLength ? a.wallLength < b.wallLength : a.order > b.order
            }) else { continue }
            chosen.append(best)
            leftOff[level] = here.filter { $0.order != best.order }
        }

        // Each level is turned square to the page as a whole (no length or angle in it changes). Levels whose walls
        // run the same way as the lowest level's (within 2°) share its turn and place, so they stay over each other;
        // a level that came out turned against it (the camera drifted, or it was scanned in axes of its own) is
        // turned square on its own and never stitched on at an angle.
        let mainAxes = input.axes
        let quarter = Double.pi / 2
        func turn(_ p: Part) -> Double {
            options.squareToPage ? squareTurn(p.data.surfaces.filter { $0.kind == .wall }) : 0
        }
        func centre(_ p: Part) -> Point2 {
            let walls = p.data.surfaces.filter { $0.kind == .wall }
            return walls.isEmpty ? .zero : walls.map(\.center).reduce(.zero, +) / Double(walls.count)
        }
        let base = chosen.first { $0.order == 0 } ?? chosen.first
        let angle = base.map(turn) ?? 0
        let pivot = base.map(centre) ?? .zero
        func sameFrame(_ p: Part) -> Bool {
            guard p.order == 0 || p.axes == nil || p.axes == mainAxes else { return false }
            var d = (turn(p) - angle).truncatingRemainder(dividingBy: quarter)
            if d < 0 { d += quarter }
            return min(d, quarter - d) <= 2 * Double.pi / 180
        }

        var floors: [Floor] = []
        var floorYs: [Int: Double] = [:]
        var frames: [Int: (angle: Double, pivot: Point2, own: Bool)] = [:]
        var userRooms: [(level: Int, at: Point2, name: String)] = []
        for part in chosen {
            var log: [String] = []
            var floor = buildLevel(part.data, level: part.level, options: options, log: &log)
            guard !floor.walls.isEmpty else { continue }
            notes += log
            for other in leftOff[part.level] ?? [] {
                let text = String(format: "Part of this floor (%d wall%@, %.1f m) couldn't be joined by the scanner, so it is left off. Rescan it.",
                                  other.wallCount, other.wallCount == 1 ? "" : "s", other.wallLength)
                var list = floor.checks ?? []
                list.append(PlanCheck(kind: PlanCheck.notJoined, text: text))
                floor.checks = list
                notes.append("\(floor.name): part \(other.order) not joined — rescan (\(other.wallCount) walls left off)")
            }
            let own = !sameFrame(part)
            let a = own ? turn(part) : angle
            let c = own ? centre(part) : pivot
            if a != 0 { floor.rotate(by: a, about: c) }
            frames[floor.level] = (a, c, own)
            if own { notes.append("\(floor.name) came out turned against the floor below (or in axes of its own): squared on its own, not stitched on") }
            let bottoms = part.data.surfaces.filter { $0.kind == .wall }.map { $0.centerY - $0.height / 2 }.sorted()
            if !bottoms.isEmpty { floorYs[floor.level] = bottoms[bottoms.count / 2] }
            for s in part.data.sections {
                guard let name = s.userName, !name.isEmpty else { continue }
                userRooms.append((floor.level, s.center, name))
            }
            floors.append(floor)
        }

        // The drawing starts near the origin; levels in the main axes keep their place over each other.
        var lo: Point2?
        for f in floors where frames[f.level]?.own != true {
            guard let m = f.bounds?.min else { continue }
            lo = lo.map { Point2(min($0.x, m.x), min($0.y, m.y)) } ?? m
        }
        var shifts: [Int: Point2] = [:]
        for i in floors.indices {
            let own = frames[floors[i].level]?.own == true
            let shift = own ? (floors[i].bounds?.min ?? .zero) : (lo ?? .zero)
            floors[i].translate(by: -shift)
            shifts[floors[i].level] = shift
        }

        var bearing: Double?
        if let h = input.startHeading { bearing = PlanBuilder.normalizeDegrees(h - angle * 180 / .pi) }
        var result = PlanBuilder.Result(floors: floors, planUpBearing: bearing,
                                        transform: PlanTransform(angle: angle, pivot: pivot, shift: lo ?? .zero))
        result.floorYs = floorYs
        for f in floors {
            guard let frame = frames[f.level] else { continue }
            let t = PlanTransform(angle: frame.angle, pivot: frame.pivot, shift: shifts[f.level] ?? .zero)
            if frame.own { result.levelTransforms[f.level] = t }
        }
        for named in userRooms {
            let t = result.levelTransforms[named.level] ?? result.transform
            result.userRooms.append(UserRoomName(level: named.level, at: t.apply(named.at), name: named.name))
        }
        diag.wallsOut = floors.reduce(0) { $0 + $1.walls.count }
        diag.levels = floors.count
        diag.rooms = floors.reduce(0) { $0 + $1.rooms.count }
        diag.piecesAligned = 0
        diag.piecesLoose = leftOff.values.reduce(0) { $0 + $1.count }
        diag.outdoorAreas = all.reduce(0) { $0 + $1.data.outdoor.count }
        if let events = input.capture.levelEvents, !events.isEmpty {
            notes.append("Floor tracker: " + events.suffix(40).joined(separator: "; "))
        }
        diag.notes = notes
        result.diagnostic = diag
        return result
    }

    /// The turn (radians, clockwise on the page) that brings the level's main run of walls square to the page: the
    /// direction most wall length runs along (a wall at an angle, a curve or a part scanned turned does not pull it
    /// off square), averaged over the walls within 4° of it.
    static func squareTurn(_ walls: [ScanSurface]) -> Double {
        let quarter = Double.pi / 2
        func folded(_ w: ScanSurface) -> Double {
            var a = atan2(w.axis.y, w.axis.x).truncatingRemainder(dividingBy: quarter)
            if a < 0 { a += quarter }
            return a
        }
        let straight = walls.filter { !$0.curved && $0.width >= 0.3 }
        guard !straight.isEmpty else { return PlanBuilder.squaringAngle(walls) }
        var bins = [Double](repeating: 0, count: 90)
        for w in straight { bins[min(89, Int(folded(w) / quarter * 90))] += w.width }
        var best = 0, bestWeight = -1.0
        for k in 0..<90 {
            var weight = 0.0
            for d in -2...2 { weight += bins[(k + d + 90) % 90] }
            if weight > bestWeight + 1e-9 { best = k; bestWeight = weight }
        }
        let peak = (Double(best) + 0.5) / 90 * quarter
        var sx = 0.0, sy = 0.0
        for w in straight {
            var d = abs(folded(w) - peak)
            d = min(d, quarter - d)
            guard d <= 4 * Double.pi / 180 else { continue }
            let a = atan2(w.axis.y, w.axis.x)
            sx += cos(4 * a) * w.width
            sy += sin(4 * a) * w.width
        }
        guard sx != 0 || sy != 0 else { return -peak }
        return -atan2(sy, sx) / 4
    }

    // MARK: One level

    /// A line of the plan and the scanned surface it came from.
    struct Line {
        var a: Point2
        var b: Point2
        var height: Double
        var bottom: Double
        var confidence: Int?
        var glass: Bool
        var curved: Bool
        /// A door or opening with no wall under it: the line is the door itself, and the door fills it.
        var surface: Int?
    }

    /// One level from one structure: Apple's walls, and Apple's doors and openings where no wall stands under them.
    static func buildLevel(_ data: ScanData, level: Int, options: PlanBuilder.Options, log: inout [String]) -> Floor {
        var floor = Floor(name: Floor.defaultName(level: level), level: level)
        floor.appleWalls = true
        let surfaces = data.surfaces
        let wallSurfaces = surfaces.filter { $0.kind == .wall && $0.width >= 0.05 }
        let floorY = wallSurfaces.map { $0.centerY - $0.height / 2 }.min() ?? 0

        // Apple's walls. Two scanned lines that are the same wall (every end within 5 cm: one wall seen in two captures) are drawn once.
        var lines: [Line] = []
        var doubles = 0
        for s in wallSurfaces {
            let same = lines.contains { l in
                (l.a.distance(to: s.a) <= sameWall && l.b.distance(to: s.b) <= sameWall)
                    || (l.a.distance(to: s.b) <= sameWall && l.b.distance(to: s.a) <= sameWall)
            }
            if same { doubles += 1; continue }
            lines.append(Line(a: s.a, b: s.b, height: s.height, bottom: s.centerY - s.height / 2,
                              confidence: s.confidence, glass: s.glass, curved: s.curved, surface: nil))
        }
        if doubles > 0 { log.append("\(floor.name): \(doubles) wall\(doubles == 1 ? "" : "s") scanned twice in the same place, drawn once") }

        // A door or opening Apple returned with no wall under it (a glass slider, an opening between rooms) is
        // drawn as itself: the line is the door. A window is drawn the same way, so it is never lost.
        let others = surfaces.indices.filter { surfaces[$0].kind != .wall && surfaces[$0].width >= 0.1 }
        for k in others {
            let s = surfaces[k]
            let held = wallSurfaces.contains { w in holds(w.a, w.b, s) != nil }
            if held { continue }
            lines.append(Line(a: s.a, b: s.b, height: s.height, bottom: s.centerY - s.height / 2,
                              confidence: s.confidence, glass: false, curved: false, surface: k))
        }

        let graph = Graph(lines: lines)
        log += graph.notes.map { "\(floor.name): \($0)" }

        // The plan's corners and walls.
        var ids: [Int: UUID] = [:]
        for (k, node) in graph.nodes.enumerated() where graph.used.contains(k) {
            let v = Vertex(position: node)
            ids[k] = v.id
            floor.vertices.append(v)
        }
        var lineOfWall: [UUID: Int] = [:]
        for e in graph.edges {
            guard let a = ids[e.a], let b = ids[e.b] else { continue }
            let line = lines[e.line]
            var wall = Wall(start: a, end: b, height: line.height)
            wall.baseHeight = line.bottom - floorY
            wall.scanConfidence = line.confidence
            if line.curved { wall.curved = true }
            if line.glass { wall.isGlass = true }
            floor.walls.append(wall)
            lineOfWall[wall.id] = e.line
        }

        // Doors, windows and openings onto the wall they stand in.
        for k in others {
            let s = surfaces[k]
            var best: (wall: Wall, t: Double, len: Double, gap: Double)?
            for w in floor.walls {
                guard case let (a, b)? = floor.ends(of: w) else { continue }
                // A door that is its own line goes on that line and nowhere else.
                if let own = lineOfWall[w.id].flatMap({ lines[$0].surface }) {
                    guard own == k else { continue }
                } else if lines.contains(where: { $0.surface == k }) {
                    continue
                }
                guard let hold = holds(a, b, s) else { continue }
                if best == nil || hold.gap < best!.gap { best = (w, hold.t, a.distance(to: b), hold.gap) }
            }
            guard let found = best else { continue }
            let width = min(s.width, found.len)
            let t = min(max(found.t, width / 2), found.len - width / 2)
            let kind = openingKind(s)
            let sill = kind.kind == .window ? max(0, s.centerY - s.height / 2 - floorY) : 0
            var opening = Opening(wallID: found.wall.id, kind: kind.kind, offset: t, width: width, height: s.height, sill: sill)
            if kind.glass { opening.isGlassDoor = true }
            if let leaf = kind.leaf, kind.kind == .door { opening.leaf = leaf }
            floor.openings.append(opening)
        }

        // Two scanned walls side by side (not the same wall): both are kept, and the user is asked.
        for pair in sideBySide(floor) {
            var list = floor.checks ?? []
            list.append(PlanCheck(kind: PlanCheck.sideBySide,
                                  text: "Two scanned walls run side by side here. Remove one if they are the same wall.",
                                  wallID: pair))
            floor.checks = list
        }

        // Rooms: only where the scanned walls close.
        nameRooms(&floor, data: data, floorY: floorY)
        // A wall that closes no room is measured on the plan, like every scanned wall: its length as scanned.
        floor.dimensions += openWallLengths(floor, lineOfWall: lineOfWall, lines: lines)
        // Balconies and decks the user walked or tapped out: drawn where they were marked.
        for area in data.outdoor {
            _ = floor.addOutdoorArea(area.points, kind: RoomKind(rawValue: area.kind) ?? .balcony)
        }
        floor.namePantries(objects: data.objects)
        floor.renumberRooms()
        floor.guessDoorSwings()
        addItems(&floor, data: data, floorY: floorY, options: options, log: &log)

        // Space the walls don't close: no room and no area, and one quiet note.
        if !floor.openEnds.isEmpty {
            var list = floor.checks ?? []
            list.append(PlanCheck(kind: PlanCheck.openArea, text: AppleWalls.openAreaText))
            floor.checks = list
        }
        return floor
    }

    public static let openAreaText = "Open area — walls not closed. It has no room or area on the plan."
    public static let openAreaNote = "Open areas (walls not closed) are not counted"

    /// Where a door, window or opening sits on the line a–b: along it (within its length) and within `holdReach`
    /// of it. Nil when it isn't in that line.
    static func holds(_ a: Point2, _ b: Point2, _ s: ScanSurface) -> (t: Double, gap: Double)? {
        let len = a.distance(to: b)
        guard len > 0.01 else { return nil }
        let dir = (b - a) / len
        guard abs(dir.cross(s.axis)) < 0.26 else { return nil }
        let t = (s.center - a).dot(dir)
        guard t >= -0.05, t <= len + 0.05 else { return nil }
        let gap = abs((s.center - a).cross(dir))
        return gap <= holdReach ? (t, gap) : nil
    }

    /// What a door, window or opening is drawn as: the scanner's kind, or what the user said it is.
    static func openingKind(_ s: ScanSurface) -> (kind: OpeningKind, glass: Bool, leaf: String?) {
        var kind: OpeningKind
        switch s.kind {
        case .door: kind = Opening.sensibleKind(.door, width: s.width)
        case .window: kind = .window
        default: kind = .opening
        }
        var glass = false
        var leaf: String?
        if let said = s.userLabel {
            switch MarkCatalog.tidy(said) {
            case "cavity slider", "pocket door":
                kind = .door
                leaf = "pocket"
            case "sliding door": kind = .slidingDoor
            case "glass door":
                kind = s.width > 1.2 ? .slidingDoor : .door
                glass = true
            case "sliding glass door":
                kind = .slidingDoor
                glass = true
            case "double door": kind = .doubleDoor
            case "door": kind = .door
            case "glass swing door":
                kind = .door
                glass = true
            case "window": kind = .window
            case "opening": kind = .opening
            case _ where TapName.isFolding(said):
                kind = .door
                leaf = "bifold"
            default: break
            }
        }
        return (kind, glass, leaf)
    }

    /// Pairs of walls running side by side, 10–30 cm apart, along at least 30 cm of each other: each pair as the
    /// shorter wall's id. Nothing is removed.
    static func sideBySide(_ floor: Floor) -> [UUID] {
        var segs: [(id: UUID, a: Point2, b: Point2, len: Double)] = []
        for w in floor.walls {
            guard case let (a, b)? = floor.ends(of: w) else { continue }
            segs.append((w.id, a, b, a.distance(to: b)))
        }
        var out: [UUID] = []
        for i in segs.indices {
            for j in segs.indices where j > i {
                let p = segs[i], q = segs[j]
                guard p.len >= 0.3, q.len >= 0.3 else { continue }
                let u = (p.b - p.a) / p.len, v = (q.b - q.a) / q.len
                guard abs(u.cross(v)) < 0.09 else { continue }
                let d1 = abs((q.a - p.a).cross(u)), d2 = abs((q.b - p.a).cross(u))
                guard max(d1, d2) <= 0.3, min(d1, d2) > endJoin else { continue }
                let s0 = (q.a - p.a).dot(u), s1 = (q.b - p.a).dot(u)
                let overlap = min(max(s0, s1), p.len) - max(min(s0, s1), 0)
                guard overlap >= 0.3 else { continue }
                let shorter = p.len <= q.len ? p.id : q.id
                if !out.contains(shorter) { out.append(shorter) }
            }
        }
        return out
    }

    // MARK: The wall network

    /// Apple's lines as a network of corners and walls. Wall ends within `endJoin` of each other are one corner (at
    /// their middle); an end within `endJoin` of another wall's side meets it there; two walls that cross are split
    /// where they cross, and an end left sticking out past the crossing by less than `endJoin` is the corner.
    /// No wall is added, lengthened beyond `endJoin`, turned or squared.
    struct Graph {
        var nodes: [Point2] = []
        var edges: [(a: Int, b: Int, line: Int)] = []
        var notes: [String] = []
        var used: Set<Int> { Set(edges.flatMap { [$0.a, $0.b] }) }

        init(lines: [Line]) {
            // Corners: ends closer than endJoin, joined in a fixed order.
            var pts: [Point2] = []
            for l in lines { pts.append(l.a); pts.append(l.b) }
            var parent = Array(pts.indices)
            func find(_ i: Int) -> Int {
                var i = i
                while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
                return i
            }
            for i in pts.indices {
                for j in pts.indices where j > i && pts[i].distance(to: pts[j]) <= AppleWalls.endJoin {
                    let ri = find(i), rj = find(j)
                    if ri != rj { parent[max(ri, rj)] = min(ri, rj) }
                }
            }
            var nodeOf: [Int: Int] = [:]
            var sums: [(Point2, Int)] = []
            var index = [Int](repeating: 0, count: pts.count)
            for i in pts.indices {
                let r = find(i)
                if let n = nodeOf[r] {
                    sums[n].0 = sums[n].0 + pts[i]
                    sums[n].1 += 1
                    index[i] = n
                } else {
                    nodeOf[r] = sums.count
                    index[i] = sums.count
                    sums.append((pts[i], 1))
                }
            }
            nodes = sums.map { $0.0 / Double($0.1) }
            for (k, _) in lines.enumerated() {
                let a = index[2 * k], b = index[2 * k + 1]
                if a != b { edges.append((a, b, k)) }
            }
            dedupe()
            var tees = 0, crossings = 0
            // A corner on another wall's side: the wall is split there and the corner sits on its line.
            for _ in 0..<2000 {
                guard let hit = firstTee() else { break }
                let e = edges[hit.edge]
                nodes[hit.node] = hit.at
                edges.remove(at: hit.edge)
                edges.append((e.a, hit.node, e.line))
                edges.append((hit.node, e.b, e.line))
                dedupe()
                tees += 1
            }
            // Two walls crossing: both are split where they cross.
            for _ in 0..<2000 {
                guard let hit = firstCrossing() else { break }
                let p = edges[hit.e], q = edges[hit.f]
                nodes.append(hit.at)
                let n = nodes.count - 1
                for k in [hit.e, hit.f].sorted(by: >) { edges.remove(at: k) }
                edges.append((p.a, n, p.line))
                edges.append((n, p.b, p.line))
                edges.append((q.a, n, q.line))
                edges.append((n, q.b, q.line))
                crossings += 1
            }
            let trimmed = trimStubs()
            dedupe()
            if tees > 0 { notes.append("\(tees) wall end\(tees == 1 ? "" : "s") met another wall's side (within \(Int(AppleWalls.endJoin * 100)) cm)") }
            if crossings > 0 { notes.append("\(crossings) crossing\(crossings == 1 ? "" : "s") of two scanned walls split where they cross") }
            if trimmed > 0 { notes.append("\(trimmed) wall end\(trimmed == 1 ? "" : "s") under \(Int(AppleWalls.endJoin * 100)) cm past a corner joined to it") }
        }

        func length(_ e: (a: Int, b: Int, line: Int)) -> Double { nodes[e.a].distance(to: nodes[e.b]) }

        mutating func dedupe() {
            var seen = Set<Int>()
            var out: [(a: Int, b: Int, line: Int)] = []
            for e in edges where e.a != e.b && length(e) > 0.005 {
                let key = min(e.a, e.b) * 1_000_003 + max(e.a, e.b)
                if seen.insert(key).inserted { out.append(e) }
            }
            edges = out
        }

        /// The first corner lying within `endJoin` of a wall's side (more than `endJoin` from its ends).
        func firstTee() -> (edge: Int, node: Int, at: Point2)? {
            let live = used
            for (k, e) in edges.enumerated() {
                let pa = nodes[e.a], pb = nodes[e.b]
                let len = pa.distance(to: pb)
                guard len > 2 * AppleWalls.endJoin else { continue }
                let dir = (pb - pa) / len
                var best: (node: Int, t: Double)?
                for n in live.sorted() where n != e.a && n != e.b {
                    let p = nodes[n]
                    let t = (p - pa).dot(dir)
                    guard t > AppleWalls.endJoin, t < len - AppleWalls.endJoin else { continue }
                    guard abs((p - pa).cross(dir)) <= AppleWalls.endJoin else { continue }
                    if best == nil || t < best!.t { best = (n, t) }
                }
                if let found = best { return (k, found.node, pa + dir * found.t) }
            }
            return nil
        }

        /// The first two walls that cross each other away from both of their ends.
        func firstCrossing() -> (e: Int, f: Int, at: Point2)? {
            for i in edges.indices {
                for j in edges.indices where j > i {
                    let p = edges[i], q = edges[j]
                    if p.a == q.a || p.a == q.b || p.b == q.a || p.b == q.b { continue }
                    let a = nodes[p.a], b = nodes[p.b], c = nodes[q.a], d = nodes[q.b]
                    let r = b - a, s = d - c
                    let den = r.cross(s)
                    guard abs(den) > 1e-9 else { continue }
                    let t = (c - a).cross(s) / den, u = (c - a).cross(r) / den
                    let lr = r.length, ls = s.length
                    let slackR = 0.001 / max(lr, 1e-9), slackS = 0.001 / max(ls, 1e-9)
                    guard t > slackR, t < 1 - slackR, u > slackS, u < 1 - slackS else { continue }
                    return (i, j, a + r * t)
                }
            }
            return nil
        }

        /// Pieces shorter than `endJoin` left hanging past a corner (an end that overshot the wall it meets) go.
        mutating func trimStubs() -> Int {
            var trimmed = 0
            for _ in 0..<200 {
                var degree: [Int: Int] = [:]
                for e in edges { degree[e.a, default: 0] += 1; degree[e.b, default: 0] += 1 }
                guard let k = edges.indices.first(where: { k in
                    let e = edges[k]
                    let da = degree[e.a] ?? 0, db = degree[e.b] ?? 0
                    return length(e) < AppleWalls.endJoin && min(da, db) == 1 && max(da, db) >= 3
                }) else { break }
                edges.remove(at: k)
                trimmed += 1
            }
            return trimmed
        }
    }

    // MARK: Rooms

    /// Every space the walls close is a room, named from what the user said, what RoomPlan called it and what
    /// stands in it (the same naming rules as the full clean-up). Nothing else is made a room.
    static func nameRooms(_ floor: inout Floor, data: ScanData, floorY: Double) {
        let objects = data.objects
        let sections = data.sections
        let walls = data.surfaces.filter { $0.kind == .wall }
        let openingsScanned = data.surfaces.filter { $0.kind != .wall }
        let faces = PlanTopology.faces(vertices: floor.vertices, walls: floor.walls, minArea: smallestRoom)
        let rings = faces.map { $0.compactMap { floor.point($0) } }
        let typical = walls.map(\.height).sorted()
        let usual = typical.isEmpty ? 2.7 : typical[typical.count / 2]
        for face in faces {
            // A wall standing loose inside the room (a nib, a bench return) is part of the walk round it: the room's
            // outline goes round the room only.
            let ring = withoutSpurs(face)
            guard ring.count >= 3 else { continue }
            let poly = ring.compactMap { floor.point($0) }
            let area = Geometry.area(poly)
            let inside = objects.filter { Geometry.contains(poly, $0.center) }.map(\.category)
            let section = sections.first { $0.userName == nil && Geometry.contains(poly, $0.center) }?.label
            var kind = PlanBuilder.roomKind(section: section, objects: inside, area: area)
            var openPlanName = ""
            if [.living, .dining, .kitchen, .family, .other].contains(kind),
               let open = ScanRoomNames.openPlanName(objects: inside, area: area) {
                kind = .living
                openPlanName = open
            }
            let wet = ScanRoomNames.isWet(inside, area: area)
            if kind == .other || kind == .wir, area < 9, !wet {
                let flight = objects.contains { o in
                    guard o.category == "stairs" else { return false }
                    if Geometry.contains(poly, o.center) { return true }
                    return PlanBuilder.touches(o, poly) && !rings.contains { Geometry.contains($0, o.center) }
                }
                let tall = walls.contains { w in
                    w.height >= max(3.4, usual * 1.35) && Geometry.distance(from: w.center, toPolygon: poly) < 0.3
                }
                if flight || tall { kind = .stairs }
            }
            if floor.lowWallShare(ofRing: ring) >= 0.35, kind == .other || kind == .living || kind == .wir || kind == .bedroom {
                if !inside.contains("bed") && !inside.contains("toilet") && !inside.contains("bathtub") { kind = .balcony }
            }
            if kind == .other, !wet, let e = Geometry.orientedExtents(poly), e.width < 1.0, e.length <= 2.6, area < 2.6 {
                kind = .storage
            }
            let furnitureKinds: Set<RoomKind> = [.other, .dining, .living, .family, .study]
            if furnitureKinds.contains(kind), openPlanName.isEmpty, !wet, let e = Geometry.orientedExtents(poly), e.width < 1.6, e.length > 2.5 * e.width {
                kind = .hallway
            }
            var facts = PlanBuilder.robeFacts(poly: poly, objects: objects, surfaces: openingsScanned, rings: rings, sections: sections)
            facts.lowWalls = floor.lowWallShare(ofRing: ring) >= 0.35
            kind = RobeRules.kind(for: facts, proposed: kind)
            var name = kind == .living ? openPlanName : ""
            // What the user named this room during the scan wins over every guess.
            if let said = sections.last(where: { $0.userName != nil && Geometry.contains(poly, $0.center) })?.userName {
                let pick = LiveLabels.roomPick(said)
                kind = pick.kind
                name = pick.name
            }
            var room = Room(name: name, kind: kind, vertexIDs: ring)
            room.showSize = Floor.showsSize(kind: kind, area: area)
            floor.rooms.append(room)
        }
    }

    /// One measurement for each of Apple's walls that bounds no closed room: from end to end as scanned (one line
    /// even where other walls meet it), set just outside the plan.
    static func openWallLengths(_ floor: Floor, lineOfWall: [UUID: Int], lines: [Line]) -> [DimensionLine] {
        var inRoom = Set<UUID>()
        for r in floor.rooms where !r.isSection {
            let ids = r.vertexIDs
            for k in ids.indices {
                let u = ids[k], v = ids[(k + 1) % ids.count]
                for w in floor.walls where (w.start == u && w.end == v) || (w.start == v && w.end == u) { inRoom.insert(w.id) }
            }
        }
        let corners = floor.vertices.map(\.position)
        let middle = corners.isEmpty ? Point2.zero : corners.reduce(.zero, +) / Double(corners.count)
        var byLine: [Int: [Wall]] = [:]
        for w in floor.walls {
            guard let k = lineOfWall[w.id] else { continue }
            byLine[k, default: []].append(w)
        }
        var out: [DimensionLine] = []
        for k in byLine.keys.sorted() {
            guard let walls = byLine[k] else { continue }
            // A wall partly along a room: each piece outside the room is measured on its own.
            let open = walls.filter { !inRoom.contains($0.id) }
            guard !open.isEmpty else { continue }
            let runs: [[Wall]] = open.count == walls.count ? [walls] : open.map { [$0] }
            for run in runs {
                if let d = lengthLine(run, floor: floor, middle: middle) { out.append(d) }
            }
        }
        return out
    }

    /// The measurement from end to end of a run of walls along one line, or nil under 30 cm.
    static func lengthLine(_ walls: [Wall], floor: Floor, middle: Point2) -> DimensionLine? {
        do {
            let pts = walls.compactMap { floor.ends(of: $0) }.flatMap { [$0.0, $0.1] }
            var best: (Point2, Point2, Double)?
            for i in pts.indices {
                for j in pts.indices where j > i {
                    let d = pts[i].distance(to: pts[j])
                    if d > (best?.2 ?? 0) { best = (pts[i], pts[j], d) }
                }
            }
            guard let span = best, span.2 >= 0.3 else { return nil }
            let n = (span.1 - span.0).normalized.perpendicular
            let outward = ((span.0 + span.1) / 2 - middle).dot(n) >= 0
            return DimensionLine(start: span.0, end: span.1, offset: outward ? 0.3 : -0.3)
        }
    }

    /// The ring without its out-and-back runs along walls that stop inside the room.
    static func withoutSpurs(_ ring: [UUID]) -> [UUID] {
        var r = ring
        var changed = true
        while changed && r.count > 3 {
            changed = false
            for i in r.indices {
                let before = r[(i - 1 + r.count) % r.count], after = r[(i + 1) % r.count]
                guard before == after else { continue }
                // …, a, s, a, … becomes …, a, …
                let drop = [i, (i + 1) % r.count].sorted(by: >)
                for k in drop { r.remove(at: k) }
                changed = true
                break
            }
        }
        return r
    }

    // MARK: Fixtures and furniture

    /// Each thing RoomPlan saw, drawn where it saw it (or as the user said it is). Nothing is added or moved.
    static func addItems(_ floor: inout Floor, data: ScanData, floorY: Double, options: PlanBuilder.Options, log: inout [String]) {
        for o in data.objects {
            if let said = o.userLabel, !MarkCatalog.namesBuildingShell(said) {
                guard let symbol = LiveLabels.symbol(forLabel: said) else {
                    _ = floor.addMark(label: said, at: o.center)
                    continue
                }
                let base = FixtureSymbols.item(symbol)
                var icon = PlacedIcon(symbol: symbol, position: o.center, rotation: o.rotation,
                                      width: max(0.3, o.width > 0.05 ? o.width : (base?.width ?? 0.6)),
                                      depth: max(0.3, o.depth > 0.05 ? o.depth : (base?.depth ?? 0.6)))
                icon.source = "user"
                icon.confidence = 2
                floor.icons.append(icon)
                continue
            }
            guard var symbol = FixtureSymbols.symbol(forScanCategory: o.category) else { continue }
            if symbol == "stairs", StairPieces.goesDown(o, floorY: floorY) { symbol = "stairs.down" }
            if symbol == "cabinet.fill" {
                let home = floor.room(containing: o.center)
                switch BuiltInEvidence.judge(o, roomKind: home?.kind, walls: floor.wallSegments) {
                case .skip(let why):
                    log.append("Built-in left off (\(floor.name)): storage \(BuiltInEvidence.size(o)) — \(why)")
                    continue
                case .draw:
                    symbol = FixtureSymbols.builtIn(inRoomOf: home?.kind)
                }
            }
            if symbol == "sink.fill" {
                let sinkRoom = floor.room(containing: o.center)?.kind
                if sinkRoom == .kitchen {
                    symbol = "sink.kitchen"
                } else if (sinkRoom == .bathroom || sinkRoom == .ensuite), max(o.width, o.depth) >= 1.2 {
                    symbol = "vanity.double"
                }
            }
            let furniture = FixtureSymbols.isFurniture(symbol)
            guard furniture ? options.includeFurniture : options.includeFixtures else { continue }
            var icon = PlacedIcon(symbol: symbol, position: o.center, rotation: o.rotation,
                                  width: max(0.3, o.width), depth: max(0.3, o.depth))
            icon.source = "scan"
            icon.confidence = o.confidence
            floor.icons.append(icon)
        }
    }
}

extension PlanCheck {
    /// A part of a level the scanner couldn't join to the rest: left off, rescan it.
    public static let notJoined = "notJoined"
    /// Space on an Apple-walls level that the walls don't close: no room, no area.
    public static let openArea = "openArea"
    /// Two scanned walls side by side on an Apple-walls level: both kept, the user decides.
    public static let sideBySide = "sideBySide"
}

extension Floor {
    /// Drawn in the "Apple walls" mode.
    public var isAppleWalls: Bool { appleWalls == true }
}

extension Project {
    /// How this home's plan was built from its scan. Homes made before there was a choice used the full clean-up.
    public var builtWith: PlanMode {
        if let raw = scanDiagnostic?.planMode, let mode = PlanMode(rawValue: raw) { return mode }
        return floors.contains(where: \.isAppleWalls) ? .appleWalls : .fullCleanup
    }

    /// Some space on an Apple-walls plan isn't closed by walls, so it isn't in the total.
    public var hasOpenAreas: Bool {
        floors.contains { $0.isAppleWalls && !$0.openEnds.isEmpty }
    }
}

// MARK: - One way in for every part of the app

/// Builds a plan from a scan file in either mode. The scan review, a new home, Rebuild, and everything that needs
/// to know where the scan lands on the plan (the video, photos, the yard) go through here, so they all agree.
public enum ScanPlan {
    public static func parse(_ data: Data, mode: PlanMode) -> ScanData? {
        ScanParser.parse(data, appleOnly: mode == .appleWalls)
    }

    public static func build(_ scan: ScanData, mode: PlanMode, options: PlanBuilder.Options = PlanBuilder.Options()) -> PlanBuilder.Result {
        switch mode {
        case .appleWalls: return AppleWalls.build(scan, options: options)
        case .fullCleanup:
            var built = PlanBuilder.build(scan, options: options)
            built.diagnostic.planMode = PlanMode.fullCleanup.rawValue
            return built
        }
    }

    /// Parses and builds in one go. Nil when the file holds no walls.
    public static func build(_ data: Data, mode: PlanMode) -> PlanBuilder.Result? {
        parse(data, mode: mode).map { build($0, mode: mode) }
    }

    /// The automatic steps after the build. With Apple walls there are none that touch the drawing: the levels are
    /// returned as built, with their anchors for the steps that only name things.
    public static func finish(_ built: PlanBuilder.Result, mode: PlanMode, commercial: Bool, apartment: Bool = false) -> PlanPipeline.Output {
        switch mode {
        case .fullCleanup:
            return PlanPipeline.finish(built, commercial: commercial, apartment: apartment)
        case .appleWalls:
            var floors = built.floors
            if commercial {
                for i in floors.indices { floors[i].nameCommercialRooms() }
            }
            return PlanPipeline.Output(floors: floors, anchors: FaithfulAnchor.forLevels(floors), notes: [], openPlan: [])
        }
    }

    /// Anchors for the faithful guard, for a build in this mode.
    public static func anchors(_ built: PlanBuilder.Result, mode: PlanMode) -> [Int: FaithfulAnchor] {
        mode == .appleWalls ? FaithfulAnchor.forLevels(built.floors) : PlanPipeline.anchors(built)
    }

    /// The whole-home steps. With Apple walls only the ones that name things or ask a question run: rooms nothing
    /// leads into are offered as keep or remove, raked ceilings are labelled, a loft or basement is named.
    public static func finishProject(_ project: inout Project, anchors: [Int: FaithfulAnchor], mode: PlanMode, log: inout [String]) {
        switch mode {
        case .fullCleanup:
            PlanPipeline.finishProject(&project, anchors: anchors, log: &log)
        case .appleWalls:
            for i in project.floors.indices { _ = project.floors[i].flagDoorlessRooms() }
            _ = project.markRakedCeilings()
            if !project.isCommercial { log.append(contentsOf: project.nameLoftsAndBasements()) }
        }
    }

    /// Where a point in the scan's coordinates lands on `level` of a plan built in this mode.
    public static func transform(_ built: PlanBuilder.Result, level: Int? = nil) -> PlanTransform {
        level.flatMap { built.levelTransforms[$0] } ?? built.transform
    }
}
