import Foundation

/// A correction the user made during the scan (tapping a live label, answering a live question, or
/// holding on something and naming it): "this cupboard is a walk-in robe", "this window is mirrored
/// robe doors", "this room is the ensuite", "that isn't there". Kept in the scan file's notes
/// (`beleef.corrections`), so it is applied every time the plan is built from the scan: the first build,
/// a rebuild, and a scan carried on later.
///
/// It is stored against RoomPlan's identifier for the thing, and also where the thing was and what
/// RoomPlan called it, because RoomPlan gives a thing a new identifier when a room is cut, rebuilt or joined.
public struct ScanCorrection: Codable, Equatable, Sendable {
    public enum Target: String, Codable, Sendable { case object, surface, room }
    public var target: Target
    /// RoomPlan's identifier for the thing (or the room).
    public var id: UUID?
    /// What RoomPlan called it: "storage", "window", "door", "opening", or a room's section label.
    public var original: String
    /// What the user said it is: a choice from the menu, or typed. `LiveLabels.notThere` removes it.
    public var label: String
    /// Where it was, in the scan's axes (`y` is height).
    public var x: Double
    public var y: Double
    public var z: Double
    /// The set of axes it was made in (0 is the scan's first).
    public var axes: Int
    public var level: Int
    /// "tap", "question", "mark", "review", or "ai" (a name from the AI over the camera: below the user's).
    public var source: String
    /// A spot just past it, on the far side from the phone: where a balcony or sunroom beyond glass is,
    /// and where the robe goes behind mirrored doors.
    public var bx: Double?
    public var bz: Double?

    public init(target: Target, id: UUID?, original: String, label: String, x: Double, y: Double, z: Double,
                axes: Int = 0, level: Int = 0, source: String = "tap", beyond: Point2? = nil) {
        self.target = target
        self.id = id
        self.original = original
        self.label = label
        self.x = x
        self.y = y
        self.z = z
        self.axes = axes
        self.level = level
        self.source = source
        self.bx = beyond?.x
        self.bz = beyond?.y
    }

    /// `original` for a thing the AI saw that the scanner had not boxed: drawn where it was seen.
    public static let added = "added"

    public var spot: Point2 { Point2(x, z) }
    /// A name from the AI, not from the user.
    public var isAI: Bool { source == LiveLabelAI.source }
    public var beyond: Point2? { bx.flatMap { x in bz.map { Point2(x, $0) } } }
    public var removes: Bool { MarkCatalog.tidy(label) == MarkCatalog.tidy(LiveLabels.notThere) }

    /// The correction for a live thing.
    public static func of(_ thing: LiveThing, label: String, axes: Int, level: Int, source: String, beyond: Point2? = nil) -> ScanCorrection {
        let target: Target = thing.kind == .room ? .room : (thing.kind == .object ? .object : .surface)
        return ScanCorrection(target: target, id: thing.id, original: thing.category, label: label,
                              x: thing.x, y: thing.y, z: thing.z, axes: axes, level: level, source: source, beyond: beyond)
    }

    public var json: [String: Any] {
        var out: [String: Any] = ["target": target.rawValue, "original": original, "label": label, "x": x, "y": y, "z": z,
                                  "axes": axes, "level": level, "source": source]
        if let id { out["id"] = id.uuidString }
        if let a = bx, let b = bz { out["beyond"] = [a, b] }
        return out
    }

    public init?(json: Any?) {
        guard let d = json as? [String: Any], let t = (d["target"] as? String).flatMap(Target.init(rawValue:)),
              let label = d["label"] as? String,
              let x = (d["x"] as? NSNumber)?.doubleValue, let z = (d["z"] as? NSNumber)?.doubleValue else { return nil }
        let b = (d["beyond"] as? [Any])?.compactMap { ($0 as? NSNumber)?.doubleValue } ?? []
        self.init(target: t, id: (d["id"] as? String).flatMap(UUID.init(uuidString:)), original: d["original"] as? String ?? "",
                  label: label, x: x, y: (d["y"] as? NSNumber)?.doubleValue ?? 0, z: z,
                  axes: (d["axes"] as? NSNumber)?.intValue ?? 0, level: (d["level"] as? NSNumber)?.intValue ?? 0,
                  source: d["source"] as? String ?? "tap", beyond: b.count == 2 ? Point2(b[0], b[1]) : nil)
    }

    /// Whether this is about the same thing as another correction (the later one wins).
    public func sameThing(as other: ScanCorrection) -> Bool {
        guard target == other.target else { return false }
        if let a = id, let b = other.id, a == b { return true }
        let reach = target == .room ? 0.8 : 0.4
        return axes == other.axes && original == other.original && spot.distance(to: other.spot) <= reach
    }
}

/// Where a room the user named ends up on the built plan.
public struct UserRoomName: Equatable, Sendable {
    public var level: Int
    public var at: Point2
    public var name: String
}

public enum ScanCorrections {
    /// Adds a correction, replacing any earlier one about the same thing.
    public static func record(_ c: ScanCorrection, into list: inout [ScanCorrection]) {
        list.removeAll { $0.sameThing(as: c) }
        list.append(c)
    }

    /// A name the AI gave: kept unless the user has named the same thing, which always wins. Returns
    /// whether it was kept. (A user's correction, recorded later, replaces the AI's in `record`.)
    @discardableResult
    public static func recordAI(_ c: ScanCorrection, into list: inout [ScanCorrection]) -> Bool {
        if list.contains(where: { !$0.isAI && $0.sameThing(as: c) }) { return false }
        record(c, into: &list)
        return true
    }

    /// Whether a correction is about this live thing.
    static func matches(_ c: ScanCorrection, _ thing: LiveThing, axes: Int) -> Bool {
        if let id = c.id, id == thing.id { return true }
        guard c.axes == axes, c.original != ScanCorrection.added else { return false }
        // A room is named from anywhere inside it (a name given by holding on its floor).
        if thing.kind == .room {
            return c.target == .room && abs(c.x - thing.x) <= thing.width / 2 && abs(c.z - thing.z) <= thing.depth / 2
        }
        return c.original == thing.category && c.spot.distance(to: thing.spot) <= 0.4
    }

    /// The correction for a live thing: the user's if there is one, else the AI's.
    public static func correction(for thing: LiveThing, in list: [ScanCorrection], axes: Int) -> ScanCorrection? {
        userCorrection(for: thing, in: list, axes: axes) ?? list.last { $0.isAI && matches($0, thing, axes: axes) }
    }

    /// The user's own correction for a live thing, if any.
    public static func userCorrection(for thing: LiveThing, in list: [ScanCorrection], axes: Int) -> ScanCorrection? {
        list.last { !$0.isAI && matches($0, thing, axes: axes) }
    }

    /// The name for a live thing, if anyone gave one: the user's answer, else the AI's.
    public static func label(for thing: LiveThing, in list: [ScanCorrection], axes: Int) -> String? {
        correction(for: thing, in: list, axes: axes)?.label
    }

    /// The corrections a scan file carries.
    public static func list(fromScanJSON data: Data) -> [ScanCorrection] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let meta = root["beleef"] as? [String: Any] else { return [] }
        return list(fromNotes: meta)
    }

    public static func list(fromNotes meta: [String: Any]) -> [ScanCorrection] {
        (meta["corrections"] as? [Any] ?? []).compactMap { ScanCorrection(json: $0) }
    }

    /// The scan file with one more correction in its notes (an answer given on the review).
    public static func adding(_ c: ScanCorrection, toScanJSON data: Data) -> Data? {
        guard var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var meta = root["beleef"] as? [String: Any] ?? [:]
        var list = list(fromNotes: meta)
        record(c, into: &list)
        meta["corrections"] = list.map(\.json)
        root["beleef"] = meta
        return try? JSONSerialization.data(withJSONObject: root)
    }

    /// Applies the corrections to a parsed scan and every piece of it, each in its own axes.
    public static func applyAll(_ list: [ScanCorrection], to scan: inout ScanData) {
        guard !list.isEmpty else { return }
        apply(list, to: &scan, axes: scan.axes ?? 0)
        for i in scan.pieces.indices {
            apply(list, to: &scan.pieces[i], axes: scan.pieces[i].axes ?? -1)
        }
    }

    /// Applies the corrections to one part of a scan in the axes `axes`. A thing is matched by RoomPlan's
    /// identifier, or (in the same axes) by being the same kind of thing in the same place: the same robe
    /// seen again after a room cut or a second pass gets the same answer.
    public static func apply(_ list: [ScanCorrection], to scan: inout ScanData, axes: Int) {
        // The AI's names first, so the user's answers about the same things land on top of them.
        for c in list.filter(\.isAI) + list.filter({ !$0.isAI }) {
            switch c.target {
            case .object: applyObject(c, to: &scan, axes: axes)
            case .surface: applySurface(c, to: &scan, axes: axes)
            case .room:
                guard c.axes == axes else { continue }
                scan.sections.append(ScanSectionMark(label: "user", center: c.spot, story: c.level, centerY: c.y, userName: c.label))
            }
        }
    }

    static func matchesObject(_ o: ScanObject, _ c: ScanCorrection, axes: Int) -> Bool {
        if let id = c.id, o.identifier == id { return true }
        // Something the AI added is only ever itself.
        if c.original == ScanCorrection.added || o.tag == ScanCorrection.added { return false }
        guard c.axes == axes, o.category == c.original || o.userLabel != nil else { return false }
        guard o.center.distance(to: c.spot) <= max(0.6, max(o.width, o.depth) / 2) else { return false }
        if let y = o.centerY, abs(y - c.y) > 1.5 { return false }
        return true
    }

    static func matchesSurface(_ s: ScanSurface, _ c: ScanCorrection, axes: Int) -> Bool {
        if let id = c.id, s.identifier == id { return true }
        guard c.axes == axes, s.kind != .wall || s.userLabel != nil, s.kind.rawValue == c.original || s.userLabel != nil else { return false }
        guard Geometry.distance(from: c.spot, toSegment: s.a, s.b) <= 0.5, s.center.distance(to: c.spot) <= s.width / 2 + 0.5 else { return false }
        return abs(s.centerY - c.y) <= 1.5
    }

    static func applyObject(_ c: ScanCorrection, to scan: inout ScanData, axes: Int) {
        // The very thing, when it is still in the scan: never its neighbours too. Matching by place is
        // only for a thing seen again under a new identifier (a room cut, a second pass).
        let exact = scan.objects.indices.filter { c.id != nil && scan.objects[$0].identifier == c.id }
        let hits = !exact.isEmpty ? exact : scan.objects.indices.filter { matchesObject(scan.objects[$0], c, axes: axes) }
        guard !hits.isEmpty else {
            if let thing = addedObject(c, axes: axes) { scan.objects.append(thing) }
            return
        }
        if c.removes {
            let gone = Set(hits)
            scan.objects = scan.objects.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
            return
        }
        for i in hits {
            scan.objects[i].userLabel = c.label
            if let category = LiveLabels.category(forLabel: c.label) { scan.objects[i].category = category }
        }
        // "Walk-in robe" on a cupboard names the room it stands in too.
        if LiveLabels.roomPick(c.label).kind == .wir, let o = hits.first.map({ scan.objects[$0] }) {
            scan.sections.append(ScanSectionMark(label: "user", center: o.center, story: o.story,
                                                 centerY: o.centerY.map { $0 - (o.height ?? 1) / 2 }, userName: "Walk-in robe"))
        }
    }

    /// A thing the AI (or the user, on its chip) said is there where the scanner boxed nothing: a small
    /// object of that kind where it was seen, in its own axes only.
    static func addedObject(_ c: ScanCorrection, axes: Int) -> ScanObject? {
        guard c.original == ScanCorrection.added, c.axes == axes, !c.removes else { return nil }
        let base = LiveLabels.symbol(forLabel: c.label).flatMap { FixtureSymbols.item($0) }
        var o = ScanObject(category: LiveLabels.category(forLabel: c.label) ?? ScanCorrection.added, center: c.spot, rotation: 0,
                           width: base?.width ?? 0.6, depth: base?.depth ?? 0.6, story: c.level, centerY: c.y,
                           confidence: 1, height: nil, identifier: c.id, userLabel: c.label)
        o.tag = ScanCorrection.added
        return o
    }

    static func applySurface(_ c: ScanCorrection, to scan: inout ScanData, axes: Int) {
        let exact = scan.surfaces.indices.filter { c.id != nil && scan.surfaces[$0].kind != .wall && scan.surfaces[$0].identifier == c.id }
        let hits = !exact.isEmpty ? exact
            : scan.surfaces.indices.filter { scan.surfaces[$0].kind != .wall && matchesSurface(scan.surfaces[$0], c, axes: axes) }
        // "Glass wall" on glass RoomPlan has since dropped (it often loses a window at the end of a stretch):
        // the user saw a wall there, so it is one. Glass partitions are walls.
        if hits.isEmpty, !c.removes, MarkCatalog.tidy(c.label) == "glass wall", c.axes == axes {
            addGlassWall(c, to: &scan)
            return
        }
        // A door, window, opening or balustrade the user said is in a plain wall (tapped on the wall itself).
        if hits.isEmpty, !c.removes, c.original == "wall", c.axes == axes {
            addInWall(c, to: &scan)
            return
        }
        guard !hits.isEmpty else { return }
        // "Mirror" on a door or glass: a mirror on a solid wall. The door goes; the wall it stood in stays.
        if c.removes || MarkCatalog.tidy(c.label) == "mirror" {
            let gone = Set(hits)
            scan.surfaces = scan.surfaces.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
            return
        }
        let t = MarkCatalog.tidy(c.label)
        var robes: [ScanObject] = []
        for i in hits {
            var s = scan.surfaces[i]
            s.userLabel = c.label
            switch t {
            case "door", "sliding door", "glass door", "double door", "glass swing door", "cavity slider":
                s.kind = .door
            case _ where TapName.isFolding(t):
                // A folding door: a door, named as the user said.
                s.kind = .door
            case "sliding glass door":
                // Drawn as a sliding glass door: the plan builder knows it by that name.
                s.kind = .door
            case "window", "just a window":
                s.kind = .window
            case "opening":
                s.kind = .opening
            case "glass wall":
                s.kind = .wall
                s.glass = true
            case "balustrade", "glass balustrade":
                // A glass balustrade: a low glass wall at the edge, so the area it edges is a balcony.
                let bottom = s.centerY - s.height / 2
                s.kind = .wall
                s.glass = true
                s.height = min(s.height, 1.0)
                s.centerY = bottom + s.height / 2
            case "mirror wardrobe", "mirror robe", "robe", "wardrobe", "wardrobe doors":
                // Mirrored sliding robe doors: a solid wall with sliding doors in it, and the robe behind.
                s.kind = .door
                s.userLabel = "Sliding door"
                let behind = c.beyond.map { b in s.center + (b - c.spot).normalized * 0.3 } ?? s.center
                robes.append(ScanObject(category: "storage", center: behind, rotation: atan2(s.axis.y, s.axis.x),
                                        width: s.width, depth: 0.6, story: s.story, centerY: s.centerY,
                                        confidence: 2, height: s.height, identifier: nil, userLabel: "Robe"))
            default:
                break
            }
            scan.surfaces[i] = s
        }
        scan.objects += robes
        // Past the glass: a balcony or a sunroom, named where it is.
        if let b = c.beyond, ["balcony", "sunroom", "deck", "patio"].contains(t) {
            let s = scan.surfaces[hits[0]]
            if s.kind == .window { scan.surfaces[hits[0]].kind = .door }
            scan.sections.append(ScanSectionMark(label: "user", center: b, story: s.story,
                                                 centerY: s.centerY - s.height / 2, userName: c.label))
        }
        // "Room behind here not accessed" on a closed door: the door stays, the outline goes behind it.
        if NotAccessed.means(c.label) {
            let s = scan.surfaces[hits[0]]
            scan.sections.append(ScanSectionMark(label: "user", center: c.beyond ?? s.center, story: s.story,
                                                 centerY: s.centerY - s.height / 2, userName: NotAccessed.label))
        }
    }

    /// What the user said is in a plain wall they tapped: a window, a door of some kind or an opening is put
    /// in the nearest wall (within 50 cm) at the tapped spot, at its usual size; a balustrade makes that wall
    /// low glass. Nothing happens when no wall of this part runs there.
    static func addInWall(_ c: ScanCorrection, to scan: inout ScanData) {
        let t = MarkCatalog.tidy(c.label)
        let walls = scan.surfaces.indices.filter { i in
            let w = scan.surfaces[i]
            return w.kind == .wall && abs(w.centerY - c.y) <= w.height / 2 + 0.3
        }
        func gap(_ i: Int) -> Double { Geometry.distance(from: c.spot, toSegment: scan.surfaces[i].a, scan.surfaces[i].b) }
        guard let near = walls.min(by: { gap($0) < gap($1) }), gap(near) <= 0.5 else { return }
        let w = scan.surfaces[near]
        let base = w.centerY - w.height / 2
        if t == "balustrade" || t == "glass balustrade" {
            scan.surfaces[near].glass = true
            scan.surfaces[near].height = min(w.height, 1.0)
            scan.surfaces[near].centerY = base + scan.surfaces[near].height / 2
            scan.surfaces[near].userLabel = c.label
            return
        }
        let kind: ScanSurface.Kind
        var width = 0.82, height = 2.04, sill = 0.0
        switch t {
        case "window", "just a window":
            kind = .window
            width = 1.2
            height = 1.2
            sill = 0.9
        case "door", "glass swing door", "cavity slider", "glass door":
            kind = .door
        case "double door":
            kind = .door
            width = 1.64
        case _ where TapName.isFolding(t):
            kind = .door
            width = 1.64
        case "sliding door", "sliding glass door":
            kind = .door
            width = 2.1
        case "opening":
            kind = .opening
            width = 0.9
        default:
            return
        }
        width = min(width, w.width)
        height = min(height, w.height)
        let along = min(max(Geometry.projectedOffset(of: c.spot, onto: w.a, w.b), width / 2), max(width / 2, w.width - width / 2))
        var s = ScanSurface(kind: kind, center: w.a + w.axis * along, axis: w.axis, width: width, height: height,
                            centerY: base + sill + height / 2, story: w.story)
        s.piece = w.piece
        s.confidence = 2
        s.userLabel = c.label
        scan.surfaces.append(s)
    }

    /// A glass wall where the user said there is one and the scan has no surface left. When a wall of this part
    /// already runs there (within 50 cm, square to the glass's facing) that wall is made glass; otherwise a
    /// glass wall is drawn across, from the wall on one side to the wall on the other (or 1.5 m wide).
    static func addGlassWall(_ c: ScanCorrection, to scan: inout ScanData) {
        guard let beyond = c.beyond, beyond.distance(to: c.spot) > 0.05 else { return }
        let facing = (beyond - c.spot).normalized
        let along = facing.perpendicular
        // Walls standing at the height the glass was seen, on this part.
        let walls = scan.surfaces.indices.filter { i in
            let w = scan.surfaces[i]
            return w.kind == .wall && c.y >= w.centerY - w.height / 2 - 0.3 && c.y <= w.centerY + w.height / 2 + 0.3
        }
        guard let near = walls.min(by: {
            Geometry.distance(from: c.spot, toSegment: scan.surfaces[$0].a, scan.surfaces[$0].b)
                < Geometry.distance(from: c.spot, toSegment: scan.surfaces[$1].a, scan.surfaces[$1].b)
        }), Geometry.distance(from: c.spot, toSegment: scan.surfaces[near].a, scan.surfaces[near].b) < 10 else { return }
        if Geometry.distance(from: c.spot, toSegment: scan.surfaces[near].a, scan.surfaces[near].b) <= 0.5,
           abs(scan.surfaces[near].axis.cross(along)) < 0.26 {
            scan.surfaces[near].glass = true
            scan.surfaces[near].userLabel = c.label
            return
        }
        // How far the glass runs each way before it meets a wall.
        func reach(_ dir: Point2) -> Double? {
            var best: Double?
            for i in walls {
                let w = scan.surfaces[i]
                let e = w.b - w.a
                let denom = dir.cross(e)
                guard abs(denom) > 1e-6 else { continue }
                let t = (w.a - c.spot).cross(e) / denom
                let u = (w.a - c.spot).cross(dir) / denom
                guard t > 0.05, t < 10, u >= -0.05, u <= 1.05 else { continue }
                if best == nil || t < best! { best = t }
            }
            return best
        }
        let plus = reach(along) ?? 0.75, minus = reach(-along) ?? 0.75
        let a = c.spot - along * minus, b = c.spot + along * plus
        let host = scan.surfaces[near]
        var glass = ScanSurface(kind: .wall, center: (a + b) / 2, axis: along, width: a.distance(to: b),
                                height: host.height, centerY: host.centerY, story: host.story)
        glass.glass = true
        glass.confidence = 2
        glass.piece = host.piece
        glass.userLabel = c.label
        scan.surfaces.append(glass)
    }

    /// The rooms the user named, where they land on the built plan.
    public static func userRooms(in scan: ScanData, transform: PlanTransform) -> [UserRoomName] {
        scan.sections.compactMap { s in
            guard let name = s.userName, !name.isEmpty else { return nil }
            return UserRoomName(level: s.story, at: transform.apply(s.center), name: name)
        }
    }
}

extension Floor {
    /// Names the room at `p` as the user said. Returns false when no room is there.
    @discardableResult
    public mutating func applyUserRoom(_ name: String, at p: Point2) -> Bool {
        // A room nobody could get into: the hatched outline behind the door, never a name on a scanned room.
        if NotAccessed.means(name) { return addNotAccessed(near: p, stamp: NotAccessed.stamp(Date())) != nil }
        guard let room = room(containing: p), let i = rooms.firstIndex(where: { $0.id == room.id }) else { return false }
        let pick = LiveLabels.roomPick(name)
        rooms[i].kind = pick.kind
        rooms[i].name = pick.name
        rooms[i].showSize = Floor.showsSize(kind: pick.kind, area: area(of: rooms[i]))
        return true
    }
}

extension Floor {
    /// Full-height glass in a wall between a bedroom and a small room beside it is mirrored sliding robe
    /// doors: a sliding door in a solid wall, never a window or a wall of glass. `kept` are openings the
    /// user named. Returns how many were changed.
    @discardableResult
    public mutating func mirroredRobeDoors(except kept: Set<UUID> = [], keepGlassNear userGlass: [Point2] = []) -> Int {
        var changed = 0
        // A wall of glass the scanner put there (a mirror it couldn't see past) between a bedroom and its robe.
        for wi in walls.indices where walls[wi].isGlass {
            let w = walls[wi]
            guard case let (a, b)? = ends(of: w) else { continue }
            if userGlass.contains(where: { Geometry.distance(from: $0, toSegment: a, b) < 0.5 }) { continue }
            let len = a.distance(to: b)
            let sides = rooms(besideWall: w.id)
            guard RobeRules.isMirroredRobeDoor(sill: 0, height: w.height, width: len,
                                               sides: sides.map(\.kind), sideAreas: sides.map { area(of: $0) }) else { continue }
            walls[wi].isGlass = false
            if !openings.contains(where: { $0.wallID == w.id }) {
                let width = min(len, 3.0)
                openings.append(Opening(wallID: w.id, kind: .slidingDoor, offset: len / 2, width: width))
            }
            changed += 1
        }
        for i in openings.indices where openings[i].kind == .window && !kept.contains(openings[i].id) {
            let o = openings[i]
            let sides = rooms(besideWall: o.wallID)
            guard RobeRules.isMirroredRobeDoor(sill: o.sill, height: o.height, width: o.width,
                                               sides: sides.map(\.kind), sideAreas: sides.map { area(of: $0) }) else { continue }
            openings[i].kind = .slidingDoor
            openings[i].sill = 0
            if let w = walls.firstIndex(where: { $0.id == o.wallID }) { walls[w].isGlass = false }
            changed += 1
        }
        return changed
    }
}

extension Floor {
    /// Glass between two rooms is a glass wall, not a window or an open way through (166 Belmore Rd, 10 Dec
    /// rescan: the meeting room's glass front came out as a dotted opening). On a wall with a room of at least
    /// 4 m² and 1.5 m across on each side (never a bedroom, robe, wet room, laundry, store, stairs, garage or
    /// outdoor area), covering 60% of the wall or more:
    /// - a window from the floor to door height (`floorToCeiling`) at least 1.3 m wide, or
    /// - an opening where the scanner saw no wall, with a door between the same two rooms right beside it on
    ///   the same line (within 40 cm): a partition the scanner saw through, with its door.
    /// The wall becomes glass and the window or opening goes; the door stays, a swing door. `kept` are
    /// openings the user named. Returns how many walls were made glass.
    @discardableResult
    public mutating func glassPartitions(floorToCeiling: Set<UUID>, except kept: Set<UUID> = []) -> Int {
        let closed: Set<RoomKind> = [.bedroom, .wir, .storage, .bathroom, .ensuite, .wc, .laundry, .garage, .stairs]
        func roomy(_ r: Room) -> Bool {
            guard !r.isSection, !r.isVoid, !r.kind.isExternal, !closed.contains(r.kind),
                  let e = Geometry.orientedExtents(polygon(of: r)) else { return false }
            return area(of: r) >= 4 && e.width >= 1.5
        }
        let doors = openings.filter { $0.kind == .door || $0.kind == .doubleDoor }
        var glassWalls = Set<UUID>()
        var gone = Set<UUID>()
        for o in openings where !kept.contains(o.id) && (o.kind == .window || o.kind == .opening) {
            guard let w = wall(o.wallID), !w.isDivider, !w.isGlass, case let (a, b)? = ends(of: w) else { continue }
            let len = a.distance(to: b)
            guard len > 0.3, o.width >= len * 0.6 else { continue }
            let sides = rooms(besideWall: w.id).filter { !$0.isSection }
            guard sides.count == 2, sides.allSatisfy(roomy) else { continue }
            var partition = false
            if o.kind == .window {
                partition = floorToCeiling.contains(o.id) && o.width >= 1.3
            } else if w.scanConfidence == nil, let c = center(of: o) {
                // Only where the scanner saw no wall at all (it saw through the glass): an archway in a wall
                // it did see stays an opening (8 Asimus Cct's hall).
                let u = (b - a) / len
                partition = doors.contains { d in
                    // A door between the same two rooms: the partition's own door.
                    guard let dc = center(of: d),
                          Set(rooms(besideWall: d.wallID).filter { !$0.isSection }.map(\.id)) == Set(sides.map(\.id)) else { return false }
                    let off = dc - c
                    // On the same line, and its edge within 40 cm of the opening's edge.
                    guard abs(off.cross(u)) <= 0.15 else { return false }
                    return abs(off.dot(u)) - (o.width + d.width) / 2 <= 0.4
                }
            }
            guard partition else { continue }
            glassWalls.insert(w.id)
            gone.insert(o.id)
        }
        guard !glassWalls.isEmpty else { return 0 }
        openings.removeAll { gone.contains($0.id) }
        for i in walls.indices where glassWalls.contains(walls[i].id) { walls[i].isGlass = true }
        // A door left in a wall that is now glass is a glass door, still hinged.
        for i in openings.indices where glassWalls.contains(openings[i].wallID) && (openings[i].kind == .door || openings[i].kind == .doubleDoor) {
            openings[i].isGlassDoor = true
        }
        return glassWalls.count
    }
}

extension Floor {
    /// Applies a correction to a plan already built (an answer given on the review, after the plan was
    /// made): names the room, swaps or removes the fixture, changes or removes the door or window.
    /// `transform` takes the scan's axes onto this plan. Returns false when nothing here matched.
    @discardableResult
    public mutating func applyCorrection(_ c: ScanCorrection, transform: PlanTransform) -> Bool {
        let at = transform.apply(c.spot)
        let t = MarkCatalog.tidy(c.label)
        switch c.target {
        case .room:
            return applyUserRoom(c.label, at: at)
        case .object:
            let near = icons.indices.filter { icons[$0].position.distance(to: at) <= 1.0 }
                .min { icons[$0].position.distance(to: at) < icons[$1].position.distance(to: at) }
            if c.removes {
                guard let i = near else { return false }
                icons.remove(at: i)
                return true
            }
            // A window, door or glass named on a thing: the thing stays as scanned and no box is drawn.
            if MarkCatalog.namesBuildingShell(c.label) { return false }
            if LiveLabels.roomPick(c.label).kind == .wir { applyUserRoom("Walk-in robe", at: at) }
            guard let symbol = LiveLabels.symbol(forLabel: c.label) else {
                if let i = near { icons.remove(at: i) }
                addMark(label: c.label, at: at)
                return true
            }
            if let i = near {
                icons[i].symbol = symbol
                icons[i].source = "user"
            } else {
                let base = FixtureSymbols.item(symbol)
                var icon = PlacedIcon(symbol: symbol, position: at, rotation: 0, width: base?.width ?? 1, depth: base?.depth ?? 0.6)
                icon.source = "user"
                icons.append(icon)
            }
            return true
        case .surface:
            let hit = openings.indices.compactMap { i -> (Int, Double)? in
                guard let p = center(of: openings[i]) else { return nil }
                let d = p.distance(to: at)
                return d <= 1.0 ? (i, d) : nil
            }.min { $0.1 < $1.1 }?.0
            if NotAccessed.means(c.label) { return addNotAccessed(near: at, stamp: NotAccessed.stamp(Date())) != nil }
            if let b = c.beyond, ["balcony", "sunroom", "deck", "patio"].contains(t) {
                if let i = hit, openings[i].kind == .window { openings[i].kind = .slidingDoor }
                return applyUserRoom(c.label, at: transform.apply(b))
            }
            guard let i = hit else { return false }
            switch t {
            case "not there": openings.remove(at: i)
            case "door": openings[i].kind = .door
            case "sliding door", "mirror wardrobe", "mirror robe": openings[i].kind = .slidingDoor
            case "sliding glass door":
                openings[i].kind = .slidingDoor
                openings[i].isGlassDoor = true
            case "glass door":
                openings[i].kind = openings[i].width > 1.2 ? .slidingDoor : .door
                openings[i].isGlassDoor = true
            case "window", "just a window": openings[i].kind = .window
            case _ where TapName.isFolding(t):
                openings[i].kind = .door
                openings[i].leaf = "bifold"
                openings[i].sill = 0
            case "opening": openings[i].kind = .opening
            case "glass wall":
                let wall = openings[i].wallID
                openings.remove(at: i)
                if let w = walls.firstIndex(where: { $0.id == wall }) { walls[w].isGlass = true }
            default: return false
            }
            if ["sliding door", "door", "mirror wardrobe", "mirror robe", "glass door", "sliding glass door"].contains(t) { openings[i].sill = 0 }
            return true
        }
    }
}

extension PlanBuilder.Result {
    /// Puts the user's room names back after the automatic passes, which may have renamed a room
    /// (a balcony from the mesh, a cupboard from its size). The user's word is final.
    public func applyUserRooms(to floor: inout Floor) {
        for named in userRooms where named.level == floor.level {
            floor.applyUserRoom(named.name, at: named.at)
        }
    }
}
