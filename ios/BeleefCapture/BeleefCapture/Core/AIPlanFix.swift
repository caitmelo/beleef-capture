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
    case splitOpenPlan(room: UUID, parts: [AIOpenPart])
}

/// What the AI is shown: the plan as short ids and numbers. Ids go back to the real ones when its
/// answer is read.
public struct AIPlanDescription: Sendable {
    public var json: String
    /// "R3" → the room's real id, and which level it is on.
    public var rooms: [String: UUID] = [:]
    public var roomFloor: [String: UUID] = [:]
    public var icons: [String: UUID] = [:]
    /// Room short ids in drawing order, level by level: the numbers drawn on the plan images.
    public var roomOrder: [[String]] = []
    /// Up to this many things are described, so a huge home still fits one request.
    static let maxRooms = 60, maxIcons = 120

    public init(json: String) { self.json = json }

    public static func make(_ project: Project) -> AIPlanDescription {
        var rooms: [String: UUID] = [:], roomFloor: [String: UUID] = [:], iconIDs: [String: UUID] = [:]
        var order: [[String]] = []
        var floorsOut: [[String: Any]] = []
        var roomN = 0, iconN = 0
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
            floorsOut.append(["floor": fi + 1, "name": floor.name, "rooms": roomsOut, "things": iconsOut, "doors": doorsOut])
            order.append(floorOrder)
        }
        let root: [String: Any] = ["levels": floorsOut]
        let data = (try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])) ?? Data("{}".utf8)
        var out = AIPlanDescription(json: String(data: data, encoding: .utf8) ?? "{}")
        out.rooms = rooms
        out.roomFloor = roomFloor
        out.icons = iconIDs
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
    /// as doubts. Anything naming an id that doesn't exist is ignored.
    public static func parse(_ text: String, plan: AIPlanDescription) -> AIPlanReply {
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
                guard let room = plan.rooms[string(raw["room"])], let side = PlanSide(rawValue: string(raw["side"]).lowercased()) else { continue }
                reply.fixes.append(.addRobe(room: room, side: side, width: number(raw["width"])))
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
    /// drawn beyond it. The size is an estimate (the AI's, within limits) and is not printed.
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
                if room(containing: p) != nil { return false }
            }
        }
        guard let id = addOutdoorArea(outline, kind: kind), let i = rooms.firstIndex(where: { $0.id == id }) else { return false }
        // An estimate: the area is drawn and counted as outdoor, but its size is not printed.
        rooms[i].showSize = false
        return true
    }

    /// A built-in robe along the wall that faces `side`, inside a bedroom or robe room.
    @discardableResult
    public mutating func addAIRobe(room roomID: UUID, side: PlanSide, width: Double?) -> Bool {
        guard let room = rooms.first(where: { $0.id == roomID }), !room.isSection,
              room.kind == .bedroom || room.kind == .wir || room.kind == .other,
              let e = edge(of: room, facing: side, minLength: 1.0) else { return false }
        let poly = polygon(of: room)
        // Not where a robe or cupboard already stands.
        if icons.contains(where: { $0.symbol == "robe.builtin" && Geometry.contains(poly, $0.position) }) { return false }
        let len = e.a.distance(to: e.b)
        let dir = (e.b - e.a).normalized
        let w = min(max(width ?? 2.4, 0.8), len - 0.1)
        let depth = 0.6
        let mid = (e.a + e.b) / 2 - e.outward * (depth / 2 + 0.05)
        guard Geometry.contains(poly, mid) else { return false }
        // Not on top of a door.
        let doorSpots = openings.filter { $0.wallID == e.wall.id && $0.kind != .window }.compactMap { center(of: $0) }
        if doorSpots.contains(where: { abs(($0 - mid).dot(dir)) < w / 2 + 0.3 }) { return false }
        var icon = PlacedIcon(symbol: "robe.builtin", position: mid, rotation: atan2(dir.y, dir.x), width: w, depth: depth)
        icon.pinned = true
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

extension Project {
    /// Applies the AI's confident fixes. Returns one short line for each that was made. Anything that
    /// doesn't fit the plan as drawn is skipped.
    @discardableResult
    public mutating func applyAIFixes(_ fixes: [AIFix]) -> [String] {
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
                if floors[fi].addAIRobe(room: id, side: side, width: width) { done.append("Added a built-in robe in \(name)") }
            case .splitOpenPlan(let id, let parts):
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
        return done
    }
}
