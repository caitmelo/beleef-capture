import Foundation

// The AI plan check, kept apart from the network: what the AI is shown, how its answer is read,
// and how each fix is applied to the plan. Nothing here talks to the internet, so it can all be
// tested on its own. The AI only ever names rooms and things by the short ids it was given; a fix
// that doesn't make sense for the plan as drawn is dropped, never forced.

/// Where a project stands with the AI check. Saved with the home.
public struct AICheck: Codable, Hashable, Sendable {
    public enum State: String, Codable, Sendable {
        /// Waiting for a signal (or for its turn).
        case pending
        /// The AI looked and its fixes, if any, are in the plan.
        case checked
        /// This build has no AI key: said plainly, never skipped quietly.
        case noKey
        /// The last try failed; it will try again.
        case failed
        /// The AI's fixes were taken back with Undo. It is not run again unless asked.
        case undone
    }

    public var state: State
    public var at: Date?
    /// What was fixed, one short line each.
    public var fixes: [String]
    /// What the AI wasn't sure of: shown as one small "worth a look" line, never as jobs.
    public var doubts: [String]
    /// Why it hasn't run, when it hasn't.
    public var message: String?
    /// The result hasn't been shown in the editor yet.
    public var fresh: Bool

    public init(state: State, at: Date? = nil, fixes: [String] = [], doubts: [String] = [], message: String? = nil, fresh: Bool = false) {
        self.state = state
        self.at = at
        self.fixes = fixes
        self.doubts = doubts
        self.message = message
        self.fresh = fresh
    }

    public static let pending = AICheck(state: .pending)

    enum CodingKeys: String, CodingKey { case state, at, fixes, doubts, message, fresh }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = (try? c.decodeIfPresent(State.self, forKey: .state)) ?? .pending
        at = try? c.decodeIfPresent(Date.self, forKey: .at)
        fixes = (try? c.decodeIfPresent([String].self, forKey: .fixes)) ?? []
        doubts = (try? c.decodeIfPresent([String].self, forKey: .doubts)) ?? []
        message = try? c.decodeIfPresent(String.self, forKey: .message)
        fresh = (try? c.decodeIfPresent(Bool.self, forKey: .fresh)) ?? false
    }
}

/// Which side of the page a wall faces, as the AI sees the drawn plan: up the page is "top".
public enum PlanSide: String, Codable, Sendable {
    case top, bottom, left, right

    public var vector: Point2 {
        switch self {
        case .top: return Point2(0, -1)
        case .bottom: return Point2(0, 1)
        case .left: return Point2(-1, 0)
        case .right: return Point2(1, 0)
        }
    }

    /// The side a direction points to (page y runs down).
    public static func facing(_ d: Point2) -> PlanSide {
        abs(d.x) > abs(d.y) ? (d.x > 0 ? .right : .left) : (d.y > 0 ? .bottom : .top)
    }
}

public struct AIOpenPart: Equatable, Sendable {
    public var kind: RoomKind
    /// Where along the room's long axis this part runs, from 0 to 1.
    public var from: Double
    public var to: Double
    public init(kind: RoomKind, from: Double, to: Double) { self.kind = kind; self.from = from; self.to = to }
}

/// One change the AI asked for, already tied to real ids and judged confident.
public enum AIFix: Equatable, Sendable {
    case rename(room: UUID, kind: RoomKind)
    case removeIcon(icon: UUID)
    case addOutdoor(room: UUID, kind: RoomKind, side: PlanSide, width: Double?, depth: Double?)
    case addRobe(room: UUID, side: PlanSide, width: Double?)
    /// A cupboard the video shows being opened (linen, pantry, robe, store), added as joinery with its name.
    case addCupboard(room: UUID, side: PlanSide, width: Double?, symbol: String)
    case splitOpenPlan(room: UUID, parts: [AIOpenPart])
    /// A loose wall end the scan left, settled by what the video shows there.
    case resolveEnd(vertex: UUID, action: AIEndAction)
    /// An approximate leftover piece that the video shows is not a real room.
    case removeFragment(room: UUID)
    /// A glass wall or partition the scan drew that the video shows is not there.
    case removeGlass(wall: UUID)
}

/// What a loose wall end is, once the AI has looked at the video where it is.
public enum AIEndAction: String, Sendable {
    /// A real opening or doorway: the gap becomes an opening.
    case opening
    /// A real wall that should meet the next one: joined.
    case join
    /// A real wall that carries on in line: run on to the next wall.
    case extend
    /// Scan junk: taken away.
    case delete
}

/// What the AI is shown: the plan as short ids and numbers. Ids go back to the real ones when its
/// answer is read.
public struct AIPlanDescription: Sendable {
    public var json: String
    /// "R3" → the room's real id, and which level it is on.
    public var rooms: [String: UUID] = [:]
    public var roomFloor: [String: UUID] = [:]
    public var icons: [String: UUID] = [:]
    /// "E2" → a loose wall end's corner, and which level it is on.
    public var ends: [String: UUID] = [:]
    public var endFloor: [String: UUID] = [:]
    /// "G1" → a glass wall.
    public var glass: [String: UUID] = [:]
    /// Room short ids in drawing order, level by level: the numbers drawn on the plan images.
    public var roomOrder: [[String]] = []
    /// Up to this many things are described, so a huge home still fits one request.
    static let maxRooms = 60, maxIcons = 120

    public init(json: String) { self.json = json }

    public static func make(_ project: Project) -> AIPlanDescription {
        var rooms: [String: UUID] = [:], roomFloor: [String: UUID] = [:], iconIDs: [String: UUID] = [:]
        var endIDs: [String: UUID] = [:], endFloors: [String: UUID] = [:], glassIDs: [String: UUID] = [:]
        var glassN = 0
        var order: [[String]] = []
        var floorsOut: [[String: Any]] = []
        var roomN = 0, iconN = 0, endN = 0
        func r1(_ v: Double) -> Double { (v * 10).rounded() / 10 }
        for (fi, floor) in project.floors.enumerated() {
            var roomShort: [UUID: String] = [:]
            var roomsOut: [[String: Any]] = []
            var floorOrder: [String] = []
            for room in floor.rooms.prefix(maxRooms) {
                roomN += 1
                let short = "R\(roomN)"
                roomShort[room.id] = short
                rooms[short] = room.id
                roomFloor[short] = floor.id
                floorOrder.append(short)
                let poly = floor.polygon(of: room)
                var item: [String: Any] = ["id": short, "kind": room.kind.rawValue,
                                           "name": room.name.isEmpty ? room.kind.title : room.name,
                                           "areaM2": r1(floor.area(of: room))]
                if let lo = poly.map(\.x).min(), let hi = poly.map(\.x).max(), let top = poly.map(\.y).min(), let bottom = poly.map(\.y).max() {
                    item["x"] = [r1(lo), r1(hi)]
                    item["y"] = [r1(top), r1(bottom)]
                }
                if room.isSection { item["drawnByHand"] = true }
                if room.isApproximate { item["approximate"] = true }
                if room.isVoid { item["void"] = true }
                if room.kind.isExternal { item["external"] = true }
                let alongDivider = floor.walls(of: room).contains { $0.isDivider }
                if alongDivider { item["splitByDivider"] = true }
                roomsOut.append(item)
            }
            var iconsOut: [[String: Any]] = []
            for icon in floor.icons where !icon.isShape && icon.symbol != "chair.fill" && icon.symbol != "location.north.fill" {
                guard iconN < maxIcons else { break }
                iconN += 1
                let short = "I\(iconN)"
                iconIDs[short] = icon.id
                var item: [String: Any] = ["id": short, "symbol": icon.symbol, "at": [r1(icon.position.x), r1(icon.position.y)],
                                           "sizeM": [r1(icon.width), r1(icon.depth)]]
                if let room = floor.room(containing: icon.position), let s = roomShort[room.id] { item["room"] = s }
                iconsOut.append(item)
            }
            var doorsOut: [[String: Any]] = []
            for opening in floor.openings where opening.kind != .window {
                guard let wall = floor.wall(opening.wallID), let at = floor.center(of: opening) else { continue }
                let beside = floor.rooms(besideWall: wall.id)
                guard let inner = beside.first, let s = roomShort[inner.id] else { continue }
                var item: [String: Any] = ["room": s, "kind": opening.kind.rawValue, "widthM": r1(opening.width),
                                           "toOutside": beside.count == 1]
                let centre = Geometry.centroid(floor.polygon(of: inner))
                item["side"] = PlanSide.facing(at - centre).rawValue
                doorsOut.append(item)
            }
            // Loose wall ends the offline pass could not settle: each is asked about, with its stills.
            var endsOut: [[String: Any]] = []
            let open = floor.openEnds
            for end in open.prefix(12) {
                endN += 1
                let short = "E\(endN)"
                endIDs[short] = end.vertexID
                endFloors[short] = floor.id
                var item: [String: Any] = ["id": short, "at": [r1(end.position.x), r1(end.position.y)]]
                if let w = floor.walls.first(where: { $0.start == end.vertexID || $0.end == end.vertexID }), let ab = floor.ends(of: w) {
                    item["wallLengthM"] = r1(ab.0.distance(to: ab.1))
                }
                if let near = open.filter({ $0.vertexID != end.vertexID }).map({ $0.position.distance(to: end.position) }).min() {
                    item["nearestOtherEndM"] = r1(near)
                }
                endsOut.append(item)
            }
            // Glass walls and partitions drawn on the plan (from the mesh or the scan): each is checked against the video.
            var glassOut: [[String: Any]] = []
            var degree: [UUID: Int] = [:]
            for w in floor.walls { degree[w.start, default: 0] += 1; degree[w.end, default: 0] += 1 }
            let ring = Set(floor.rooms.flatMap { floor.walls(of: $0).map(\.id) })
            for w in floor.walls where w.isGlass && glassOut.count < 8 {
                guard let ab = floor.ends(of: w) else { continue }
                glassN += 1
                let short = "G\(glassN)"
                glassIDs[short] = w.id
                let mid = (ab.0 + ab.1) / 2
                glassOut.append(["id": short, "at": [r1(mid.x), r1(mid.y)], "lengthM": r1(ab.0.distance(to: ab.1)),
                                 "hasFreeEnd": (degree[w.start] ?? 0) <= 1 || (degree[w.end] ?? 0) <= 1,
                                 "closesARoom": ring.contains(w.id)])
            }
            floorsOut.append(["floor": fi + 1, "name": floor.name, "rooms": roomsOut, "things": iconsOut, "doors": doorsOut,
                              "looseWallEnds": endsOut, "glassWalls": glassOut])
            order.append(floorOrder)
        }
        let root: [String: Any] = ["levels": floorsOut]
        let data = (try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])) ?? Data("{}".utf8)
        var out = AIPlanDescription(json: String(data: data, encoding: .utf8) ?? "{}")
        out.rooms = rooms
        out.roomFloor = roomFloor
        out.icons = iconIDs
        out.ends = endIDs
        out.endFloor = endFloors
        out.glass = glassIDs
        out.roomOrder = order
        return out
    }
}

public struct AIPlanReply: Sendable {
    /// Fixes the AI was confident about: these are applied.
    public var fixes: [AIFix] = []
    /// Things it raised with less than high confidence, or that could not be applied. Short lines.
    public var doubts: [String] = []
    public init() {}
}

public enum AIPlanParser {
    /// Reads the AI's reply. Only fixes marked high confidence become `fixes`; the rest are counted
    /// as doubts. Anything naming an id that doesn't exist is ignored. A robe or cupboard is only
    /// added from what a still shows: with no stills, one the AI names is a doubt, never drawn.
    public static func parse(_ text: String, plan: AIPlanDescription, hasStills: Bool = true) -> AIPlanReply {
        var reply = AIPlanReply()
        guard let data = FindingParser.jsonSlice(text),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return reply }
        func string(_ v: Any?) -> String { (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        func number(_ v: Any?) -> Double? {
            if let n = v as? NSNumber { return n.doubleValue }
            if let s = v as? String { return Double(s) }
            return nil
        }
        for raw in (root["fixes"] as? [[String: Any]]) ?? [] {
            let type = string(raw["type"])
            let confident = string(raw["confidence"]).lowercased() == "high"
            let why = string(raw["why"])
            func doubt() {
                let line = why.isEmpty ? "Something here may be worth a look" : why
                if reply.doubts.count < 5, !reply.doubts.contains(line) { reply.doubts.append(line) }
            }
            guard confident else { doubt(); continue }
            switch type {
            case "rename":
                guard let room = plan.rooms[string(raw["room"])], let kind = RoomKind(rawValue: string(raw["kind"])) else { continue }
                reply.fixes.append(.rename(room: room, kind: kind))
            case "removeIcon":
                guard let icon = plan.icons[string(raw["icon"])] else { continue }
                reply.fixes.append(.removeIcon(icon: icon))
            case "addBalcony", "addOutdoor":
                guard let room = plan.rooms[string(raw["room"])], let side = PlanSide(rawValue: string(raw["side"]).lowercased()) else { continue }
                var kind = RoomKind(rawValue: string(raw["kind"]).lowercased()) ?? .balcony
                if !kind.isExternal || kind == .garage { kind = .balcony }
                reply.fixes.append(.addOutdoor(room: room, kind: kind, side: side, width: number(raw["width"]), depth: number(raw["depth"])))
            case "addRobe":
                guard hasStills else { doubt(); continue }
                guard let room = plan.rooms[string(raw["room"])], let side = PlanSide(rawValue: string(raw["side"]).lowercased()) else { continue }
                reply.fixes.append(.addRobe(room: room, side: side, width: number(raw["width"])))
            case "addCupboard":
                guard hasStills else { doubt(); continue }
                guard let room = plan.rooms[string(raw["room"])], let side = PlanSide(rawValue: string(raw["side"]).lowercased()) else { continue }
                let symbol: String
                switch string(raw["name"]).lowercased() {
                case "linen", "linen cupboard": symbol = "linen.builtin"
                case "pantry": symbol = "pantry.builtin"
                case "robe", "bir", "built-in robe", "wardrobe": symbol = "robe.builtin"
                case "store", "storage": symbol = "store.builtin"
                default: symbol = "cabinet.fill"
                }
                reply.fixes.append(.addCupboard(room: room, side: side, width: number(raw["width"]), symbol: symbol))
            case "splitOpenPlan":
                guard let room = plan.rooms[string(raw["room"])] else { continue }
                var parts: [AIOpenPart] = []
                for p in (raw["parts"] as? [[String: Any]]) ?? [] {
                    guard let kind = RoomKind(rawValue: string(p["kind"]).lowercased()),
                          let from = number(p["from"]), let to = number(p["to"]) else { parts = []; break }
                    parts.append(AIOpenPart(kind: kind, from: from, to: to))
                }
                guard parts.count >= 2 else { continue }
                reply.fixes.append(.splitOpenPlan(room: room, parts: parts))
            case "resolveEnd":
                guard let vertex = plan.ends[string(raw["end"])], let action = AIEndAction(rawValue: string(raw["action"]).lowercased()) else { continue }
                reply.fixes.append(.resolveEnd(vertex: vertex, action: action))
            case "removeGlass":
                guard let wall = plan.glass[string(raw["wall"])] else { continue }
                reply.fixes.append(.removeGlass(wall: wall))
            case "removeRoom":
                guard let room = plan.rooms[string(raw["room"])] else { continue }
                reply.fixes.append(.removeFragment(room: room))
            default:
                break
            }
        }
        for d in (root["doubts"] as? [Any]) ?? [] {
            let line = string(d)
            if !line.isEmpty, reply.doubts.count < 5, !reply.doubts.contains(line) { reply.doubts.append(line) }
        }
        return reply
    }
}

// MARK: - Applying

extension Floor {
    /// The edge of a room that faces `side` best, with its wall: the longest edge whose outward normal
    /// is within about 30° of that side.
    func edge(of room: Room, facing side: PlanSide, minLength: Double) -> (a: Point2, b: Point2, wall: Wall, outward: Point2)? {
        let ids = room.vertexIDs
        let poly = polygon(of: room)
        guard ids.count >= 3, poly.count == ids.count else { return nil }
        let centre = Geometry.centroid(poly)
        var best: (a: Point2, b: Point2, wall: Wall, outward: Point2, len: Double)?
        for i in ids.indices {
            let ida = ids[i], idb = ids[(i + 1) % ids.count]
            guard let a = point(ida), let b = point(idb) else { continue }
            let len = a.distance(to: b)
            guard len >= minLength else { continue }
            guard let wall = walls.first(where: { ($0.start == ida && $0.end == idb) || ($0.start == idb && $0.end == ida) }),
                  !wall.isDivider else { continue }
            var n = (b - a).normalized.perpendicular
            if n.dot((a + b) / 2 - centre) < 0 { n = -n }
            guard n.dot(side.vector) >= 0.85 else { continue }
            if best == nil || len > best!.len { best = (a, b, wall, n, len) }
        }
        guard let e = best else { return nil }
        return (e.a, e.b, e.wall, e.outward)
    }

    /// A balcony, deck or patio off the wall that faces `side`. Only on an outside wall with nothing
    /// drawn beyond it. The size is an estimate (the AI's, within limits): it is printed like any
    /// outdoor area's, and a check says it is estimated, with a one-tap way to type the real size.
    @discardableResult
    public mutating func addAIOutdoor(room roomID: UUID, kind: RoomKind, side: PlanSide, width: Double?, depth: Double?) -> Bool {
        guard let room = rooms.first(where: { $0.id == roomID }), !room.isSection, !room.kind.isExternal,
              let e = edge(of: room, facing: side, minLength: 1.2),
              rooms(besideWall: e.wall.id).count == 1 else { return false }
        let len = e.a.distance(to: e.b)
        let dir = (e.b - e.a).normalized
        // Centred on a door or glass door in that wall when there is one.
        var centre = (e.a + e.b) / 2
        let doors = openings.filter { $0.wallID == e.wall.id && $0.kind != .window }
        if let d = doors.max(by: { $0.width < $1.width }), let c = center(of: d) { centre = c }
        let w = min(max(width ?? 3.0, 1.2), min(len, 6.0))
        let d = min(max(depth ?? 1.5, 1.0), 3.5)
        // Kept inside the wall's run.
        let along = min(max((centre - e.a).dot(dir), w / 2), len - w / 2)
        let mid = e.a + dir * along
        let outline = [mid - dir * (w / 2), mid + dir * (w / 2), mid + dir * (w / 2) + e.outward * d, mid - dir * (w / 2) + e.outward * d]
        // Nothing may already be there.
        for k in 0..<5 {
            for j in 0..<5 {
                let p = mid + dir * ((Double(k) / 4 - 0.5) * (w - 0.2)) + e.outward * (0.1 + Double(j) / 4 * (d - 0.2))
                if self.room(containing: p) != nil { return false }
            }
        }
        guard let id = addOutdoorArea(outline, kind: kind), rooms.contains(where: { $0.id == id }) else { return false }
        // An estimate: drawn and sized like any outdoor area, and said plainly to be estimated, with a
        // one-tap way to type the real size.
        noteEstimatedOutdoor(id)
        return true
    }

    /// A built-in robe along the wall that faces `side`, inside a bedroom or robe room.
    @discardableResult
    public mutating func addAIRobe(room roomID: UUID, side: PlanSide, width: Double?, anyRoom: Bool = false) -> Bool {
        guard let room = rooms.first(where: { $0.id == roomID }), !room.isSection,
              anyRoom || room.kind == .bedroom || room.kind == .wir || room.kind == .other,
              let e = edge(of: room, facing: side, minLength: 1.0) else { return false }
        let poly = polygon(of: room)
        // Not where a robe already stands, nor in a bedroom that already has a built-in of any name.
        if !anyRoom, icons.contains(where: { FixtureSymbols.isBuiltIn($0.symbol) && Geometry.contains(poly, $0.position) }) { return false }
        let len = e.a.distance(to: e.b)
        let dir = (e.b - e.a).normalized
        let w = min(max(width ?? 2.4, 0.8), len - 0.1)
        let depth = 0.6
        let mid = (e.a + e.b) / 2 - e.outward * (depth / 2 + 0.05)
        guard Geometry.contains(poly, mid) else { return false }
        if anyRoom, icons.contains(where: { FixtureSymbols.isBuiltIn($0.symbol) && $0.position.distance(to: mid) < 0.6 }) { return false }
        let probe = PlacedIcon(symbol: "robe.builtin", position: mid, rotation: atan2(dir.y, dir.x), width: w, depth: depth)
        // Never over a built-in already drawn along that wall.
        if icons.contains(where: { FixtureSymbols.isBuiltIn($0.symbol) && ItemOverlap.overlap($0, probe).cover > 0.1 }) { return false }
        // Not on top of a door.
        let doorSpots = openings.filter { $0.wallID == e.wall.id && $0.kind != .window }.compactMap { center(of: $0) }
        if doorSpots.contains(where: { abs(($0 - mid).dot(dir)) < w / 2 + 0.3 }) { return false }
        var icon = probe
        // Seen in the video: shown with the fixed items, removed in one tap like any built-in.
        icon.source = "video"
        // Along the wall, clear of the bed or anything else already there.
        if !isClearSpot(icon, roomPolygon: poly), let spot = freeSpot(for: icon) { icon.position = spot }
        icons.append(icon)
        return true
    }

    /// Splits a big room along its long axis at the given fractions, naming each part. Only a room
    /// with no divider yet; every part at least 1.5 m long.
    @discardableResult
    public mutating func splitOpenPlanAt(room roomID: UUID, parts: [AIOpenPart]) -> Bool {
        guard parts.count >= 2, parts.count <= 3, let room = rooms.first(where: { $0.id == roomID }),
              !room.isSection, !room.kind.isExternal, area(of: room) >= 16,
              !walls(of: room).contains(where: { $0.isDivider }) else { return false }
        let allowed: Set<RoomKind> = [.living, .dining, .kitchen, .family]
        guard parts.allSatisfy({ allowed.contains($0.kind) }), Set(parts.map(\.kind)).count == parts.count else { return false }
        let sorted = parts.sorted { $0.from < $1.from }
        // Each part starts where the one before stopped, within a tenth, and every part has a real length.
        guard sorted[0].from <= 0.1, sorted[sorted.count - 1].to >= 0.9 else { return false }
        for k in sorted.indices {
            guard sorted[k].to - sorted[k].from >= 0.15 else { return false }
            if k > 0, abs(sorted[k].from - sorted[k - 1].to) > 0.1 { return false }
        }
        // Left to right along a wide room, top to bottom along a tall one: the way the AI is told to count.
        var axis = longAxis(of: room).normalized
        let backwards = abs(axis.x) >= abs(axis.y) ? (axis.x < 0) : (axis.y < 0)
        if backwards { axis = -axis }
        let poly = polygon(of: room)
        let us = poly.map { $0.dot(axis) }
        guard let lo = us.min(), let hi = us.max(), hi - lo >= 4 else { return false }
        for k in sorted.indices {
            guard (sorted[k].to - sorted[k].from) * (hi - lo) >= 1.5 else { return false }
        }
        let before = self
        let centre = Geometry.centroid(poly)
        var made: Set<UUID> = [room.id]
        for k in 1..<sorted.count {
            let u = lo + (sorted[k - 1].to + sorted[k].from) / 2 * (hi - lo)
            let cut = axis * u + axis.perpendicular * centre.dot(axis.perpendicular)
            guard let id = made.first(where: { id in rooms.first { $0.id == id }.map { Geometry.contains(polygon(of: $0), cut) } ?? false }),
                  let r = rooms.first(where: { $0.id == id }),
                  let ends = chord(of: r, through: cut, along: axis.perpendicular),
                  let split = splitRoom(id, from: ends.0, to: ends.1) else { self = before; return false }
            made.formUnion(split.rooms)
        }
        guard made.count == sorted.count else { self = before; return false }
        for part in sorted {
            let u = lo + (part.from + part.to) / 2 * (hi - lo)
            let spot = axis * u + axis.perpendicular * centre.dot(axis.perpendicular)
            guard let i = rooms.firstIndex(where: { made.contains($0.id) && Geometry.contains(polygon(of: $0), spot) }) else { continue }
            rooms[i].kind = part.kind
            rooms[i].name = ""
        }
        renumberRooms()
        return true
    }
}

extension Floor {
    /// The nearest other loose end to this one, within `reach` metres.
    private func nearestOpenEnd(to id: UUID, within reach: Double) -> LooseEnd? {
        let open = openEnds
        guard let me = open.first(where: { $0.vertexID == id }) else { return nil }
        return open.filter { other in
            other.vertexID != id
                && !walls.contains { ($0.start == id && $0.end == other.vertexID) || ($0.end == id && $0.start == other.vertexID) }
        }
        .filter { $0.position.distance(to: me.position) <= reach }
        .min { $0.position.distance(to: me.position) < $1.position.distance(to: me.position) }
    }

    /// Settles one loose wall end the way the AI decided from the video. Returns a short line for the
    /// fixes list, or nil when it can't be done safely (it is then left, and noted).
    public mutating func resolveOpenEnd(_ id: UUID, action: AIEndAction) -> String? {
        guard openEnds.contains(where: { $0.vertexID == id }) else { return nil }
        switch action {
        case .delete:
            guard let w = walls.first(where: { ($0.start == id || $0.end == id) && !$0.isDivider }),
                  let ab = ends(of: w), ab.0.distance(to: ab.1) < 3 else { return nil }
            // Never a wall that is part of a room.
            if rooms.contains(where: { walls(of: $0).contains { $0.id == w.id } }) { return nil }
            openings.removeAll { $0.wallID == w.id }
            deleteWall(w.id)
            pruneVertices()
            return "Removed a stray bit of wall"
        case .extend:
            return extendEnd(id, maxGap: 4) ? "Ran a wall on to meet the next wall" : nil
        case .join:
            if let other = nearestOpenEnd(to: id, within: 3), joinEnds(id, other.vertexID) { return "Joined two wall ends" }
            return extendEnd(id, maxGap: 3) ? "Ran a wall on to meet the next wall" : nil
        case .opening:
            guard let other = nearestOpenEnd(to: id, within: 4), joinEnds(id, other.vertexID) else { return nil }
            if let bridge = walls.first(where: { ($0.start == id && $0.end == other.vertexID) || ($0.start == other.vertexID && $0.end == id) }),
               let ab = ends(of: bridge) {
                let length = ab.0.distance(to: ab.1)
                let width = min(max(length - 0.1, 0.3), 2.4)
                openings.append(Opening(wallID: bridge.id, kind: .opening, offset: length / 2, width: width))
                return "Made a doorway where the scan stopped"
            }
            return "Joined two wall ends"
        }
    }
}

extension Project {
    /// Applies the AI's confident fixes. Returns one short line for each that was made. Anything that
    /// doesn't fit the plan as drawn is skipped.
    @discardableResult
    public mutating func applyAIFixes(_ fixes: [AIFix]) -> [String] {
        let original = floors
        // An Apple-walls plan (PlanMode.appleWalls) takes only the AI's room names: nothing drawn is changed.
        let usable = floors.contains(where: \.isAppleWalls) ? fixes.filter { fix in
            if case .rename = fix { return true }
            return false
        } : fixes
        var done = applyAIFixesUnguarded(usable)
        // Never empty a level: any level the fixes would have emptied is put back exactly as it was.
        var kept = false
        for i in floors.indices where original.indices.contains(i)
            && (floors[i].lostTooMuch(from: original[i]) || !PlanGate.floorFailures(floors[i], against: original[i]).isEmpty) {
            floors[i] = original[i]
            kept = true
        }
        if kept { done = ["Skipped some fixes: they would have removed most of a level"] }
        return done
    }

    private mutating func applyAIFixesUnguarded(_ fixes: [AIFix]) -> [String] {
        var done: [String] = []
        var removed = 0
        let iconTotal = floors.reduce(0) { $0 + $1.icons.count }
        let removalCap = max(3, iconTotal / 5)
        func roomName(_ f: Floor, _ id: UUID) -> String {
            guard let r = f.rooms.first(where: { $0.id == id }) else { return "a room" }
            return r.name.isEmpty ? r.kind.title : r.name
        }
        for fix in fixes {
            switch fix {
            case .rename(let id, let kind):
                guard let fi = floors.firstIndex(where: { $0.rooms.contains { $0.id == id } }),
                      let ri = floors[fi].rooms.firstIndex(where: { $0.id == id }) else { continue }
                let room = floors[fi].rooms[ri]
                guard room.kind != kind, !room.isVoid else { continue }
                // An office keeps office names: never Living, Dining or Family.
                let homeKinds: Set<RoomKind> = [.living, .dining, .family]
                if isCommercial, homeKinds.contains(kind) { continue }
                // Never turns a furnished indoor room into an outdoor one, or a drawn outdoor area into a bedroom.
                if kind.isExternal, floors[fi].hasIndoorFurniture(room) { continue }
                if room.isOutdoorArea, !kind.isExternal { continue }
                let was = roomName(floors[fi], id)
                floors[fi].setKind(kind, of: id)
                floors[fi].renumberRooms()
                done.append("\(was) is a \(kind.title)")
            case .removeIcon(let id):
                guard removed < removalCap,
                      let fi = floors.firstIndex(where: { $0.icons.contains { $0.id == id } }),
                      let icon = floors[fi].icons.first(where: { $0.id == id }), !icon.isShape else { continue }
                floors[fi].icons.removeAll { $0.id == id }
                removed += 1
                let title = FixtureSymbols.item(icon.symbol)?.title ?? "item"
                done.append("Removed a misplaced \(title.lowercased())")
            case .addOutdoor(let id, let kind, let side, let width, let depth):
                guard let fi = floors.firstIndex(where: { $0.rooms.contains { $0.id == id } }) else { continue }
                let name = roomName(floors[fi], id)
                if floors[fi].addAIOutdoor(room: id, kind: kind, side: side, width: width, depth: depth) {
                    floors[fi].renumberRooms()
                    done.append("Added a \(kind.title.lowercased()) off \(name) (size estimated)")
                }
            case .addRobe(let id, let side, let width):
                guard let fi = floors.firstIndex(where: { $0.rooms.contains { $0.id == id } }) else { continue }
                let name = roomName(floors[fi], id)
                if floors[fi].addAIRobe(room: id, side: side, width: width) {
                    done.append("Added a built-in robe in \(name) (seen in the video)")
                }
            case .addCupboard(let id, let side, let width, let symbol):
                guard let fi = floors.firstIndex(where: { $0.rooms.contains { $0.id == id } }) else { continue }
                let name = roomName(floors[fi], id)
                let before = floors[fi].icons.count
                if floors[fi].addAIRobe(room: id, side: side, width: width ?? 1.0, anyRoom: true), floors[fi].icons.count == before + 1 {
                    let i = floors[fi].icons.count - 1
                    floors[fi].icons[i].symbol = symbol
                    if symbol != "robe.builtin" { floors[fi].icons[i].depth = min(floors[fi].icons[i].depth, 0.6) }
                    let word = (FixtureSymbols.builtInLabel(symbol) ?? "cupboard").lowercased()
                    done.append(symbol == "robe.builtin" ? "Added a built-in robe in \(name) (seen in the video)"
                                                         : "Added the \(word) cupboard seen in the video in \(name)")
                }
            case .resolveEnd(let vertex, let action):
                guard let fi = floors.firstIndex(where: { $0.vertices.contains { $0.id == vertex } }) else { continue }
                if let line = floors[fi].resolveOpenEnd(vertex, action: action) { done.append(line) }
            case .removeGlass(let wallID):
                guard let fi = floors.firstIndex(where: { $0.walls.contains { $0.id == wallID && $0.isGlass } }) else { continue }
                if let check = floors[fi].checks?.first(where: { $0.kind == "glass" && $0.wallID == wallID }) {
                    floors[fi].removeCheck(check.id)
                }
                if floors[fi].walls.contains(where: { $0.id == wallID }) {
                    floors[fi].openings.removeAll { $0.wallID == wallID }
                    floors[fi].deleteWall(wallID)
                    floors[fi].pruneVertices()
                    _ = floors[fi].syncRoomsToWalls()
                }
                done.append("Removed glass the video shows is not there")
            case .removeFragment(let id):
                guard let fi = floors.firstIndex(where: { $0.rooms.contains { $0.id == id } }),
                      let room = floors[fi].rooms.first(where: { $0.id == id }),
                      room.isApproximate, !room.isSection, floors[fi].area(of: room) < 8 else { continue }
                floors[fi].removeLeftoverRoom(id)
                done.append("Removed a leftover piece the scan made up")
            case .splitOpenPlan(let id, let parts):
                // An office is never split into living, dining and kitchen.
                guard !isCommercial else { continue }
                guard let fi = floors.firstIndex(where: { $0.rooms.contains { $0.id == id } }) else { continue }
                if floors[fi].splitOpenPlanAt(room: id, parts: parts) {
                    done.append("Split an open-plan room into " + parts.sorted { $0.from < $1.from }.map { $0.kind.title }.joined(separator: ", "))
                }
            }
        }
        if !done.isEmpty {
            for i in floors.indices { floors[i].refreshApproximate() }
            renumberRoomsAcrossLevels()
        }
        // Whatever loose end the AI could not settle is asked about once per level, never before it has looked.
        for i in floors.indices {
            // What the mesh asked about (glass, balconies, voids, things seen in the video) has now been looked at
            // against the video: it stays as drawn and is not left as a question.
            floors[i].checks?.removeAll { ["glass", "balcony", "void", "feature"].contains($0.kind) }
            floors[i].flagUnscannedSpaces()
        }
        return done
    }
}
