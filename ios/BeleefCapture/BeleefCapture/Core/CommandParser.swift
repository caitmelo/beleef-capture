import Foundation

/// Something to show or hide from the type bar.
public enum PlanToggle: String, Sendable {
    case furniture, fixtures, internalSize, roomSizes
}

/// A plain-English change typed into the editor's type bar.
public enum PlanCommand: Equatable, Sendable {
    case rename(room: String, to: String)
    /// Width runs across the page, depth down it.
    case setWidth(room: String, metres: Double)
    case setDepth(room: String, metres: Double)
    case setSize(room: String, width: Double, depth: Double)
    case toggle(PlanToggle, on: Bool)
    case template(PlanTemplate)
    case undo
    case export
    case site
    /// Put the site plan on the sheet (opens the site plan screen if there isn't one yet).
    case siteOn
    case siteOff
    /// "add two cars in the garage": `item` is a key of `CommandParser.catalogue`.
    case addItems(count: Int, item: String, room: String)
    /// "remove the cars", "take out the beds from Bed 2".
    case removeItems(item: String, room: String?)
    case walkthrough
    case deleteDoor(room: String)
    case unknown
}

/// Reads what the user typed. Pure and on-device, so it is quick, private and testable.
public enum CommandParser {
    public static let suggestions = [
        "add two cars in the garage",
        "rename Bed 3 to Study",
        "make Living 5.2 m wide",
        "add site plan",
    ]

    public static let help = "Try: add two cars in the garage · rename Bed 3 to Study · make Living 5.2 m wide"

    /// Things that can be added by typing. `symbol` is the plan symbol; sizes are in metres.
    public struct CatalogueItem: Sendable, Equatable {
        public var symbol: String
        public var singular: String
        public var plural: String
        public var width: Double
        public var depth: Double
    }

    public static let catalogue: [String: CatalogueItem] = [
        "car": CatalogueItem(symbol: "car.fill", singular: "car", plural: "cars", width: 1.9, depth: 4.3),
        "bed": CatalogueItem(symbol: "bed.double.fill", singular: "bed", plural: "beds", width: 1.53, depth: 2.03),
        "sofa": CatalogueItem(symbol: "sofa.fill", singular: "sofa", plural: "sofas", width: 2.2, depth: 0.9),
        "table": CatalogueItem(symbol: "table.furniture.fill", singular: "table", plural: "tables", width: 1.8, depth: 0.9),
        "desk": CatalogueItem(symbol: "table.furniture.fill", singular: "desk", plural: "desks", width: 1.2, depth: 0.6),
        "chair": CatalogueItem(symbol: "chair.fill", singular: "chair", plural: "chairs", width: 0.5, depth: 0.5),
        "toilet": CatalogueItem(symbol: "toilet.fill", singular: "toilet", plural: "toilets", width: 0.4, depth: 0.7),
        "basin": CatalogueItem(symbol: "sink.fill", singular: "basin", plural: "basins", width: 0.6, depth: 0.45),
        "bath": CatalogueItem(symbol: "bathtub.fill", singular: "bath", plural: "baths", width: 1.7, depth: 0.75),
        "shower": CatalogueItem(symbol: "shower.fill", singular: "shower", plural: "showers", width: 0.9, depth: 0.9),
        "fridge": CatalogueItem(symbol: "refrigerator.fill", singular: "fridge", plural: "fridges", width: 0.9, depth: 0.7),
        "tv": CatalogueItem(symbol: "tv.fill", singular: "TV", plural: "TVs", width: 1.4, depth: 0.3),
        "plant": CatalogueItem(symbol: "tree.fill", singular: "plant", plural: "plants", width: 0.5, depth: 0.5),
    ]

    /// Words people type for each catalogue item, singular and plural.
    static let itemWords: [String: String] = [
        "car": "car", "cars": "car",
        "bed": "bed", "beds": "bed",
        "sofa": "sofa", "sofas": "sofa", "couch": "sofa", "couches": "sofa", "lounge": "sofa", "lounges": "sofa",
        "table": "table", "tables": "table", "dining table": "table", "dining tables": "table",
        "desk": "desk", "desks": "desk",
        "chair": "chair", "chairs": "chair",
        "toilet": "toilet", "toilets": "toilet",
        "basin": "basin", "basins": "basin", "sink": "basin", "sinks": "basin", "vanity": "basin", "vanities": "basin",
        "bath": "bath", "baths": "bath", "bathtub": "bath", "bathtubs": "bath",
        "shower": "shower", "showers": "shower",
        "fridge": "fridge", "fridges": "fridge",
        "tv": "tv", "tvs": "tv", "television": "tv", "televisions": "tv",
        "plant": "plant", "plants": "plant",
    ]

    static let numberWords: [String: Int] = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6]

    /// The catalogue key for what was typed ("couches" → "sofa"), if it's something that can be added.
    public static func item(_ word: String) -> String? {
        var w = word.trimmingCharacters(in: .whitespaces).lowercased()
        if w.hasPrefix("the ") { w = String(w.dropFirst(4)) }
        return itemWords[w]
    }

    private static let unit = #"(?:m|mm|metres?|meters?)?"#

    public static func parse(_ raw: String) -> PlanCommand {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .unknown }
        let low = text.lowercased()

        if let g = match(#"^(?:rename|call|change|name)\s+(.+?)\s+(?:to|as)\s+(.+)$"#, text) {
            return .rename(room: g[0], to: g[1].trimmingCharacters(in: .whitespaces))
        }
        if let g = match(#"^(?:make|set)\s+(.+?)\s+(?:to\s+)?([\d.,]+)\s*\#(unit)\s*(?:x|by|×)\s*([\d.,]+)\s*\#(unit)$"#, low),
           let w = metres(g[1]), let d = metres(g[2]) {
            return .setSize(room: g[0], width: w, depth: d)
        }
        if let g = match(#"^(?:make|set)\s+(.+?)\s+(?:to\s+)?([\d.,]+)\s*\#(unit)\s+(wide|width|long|length|deep|depth)$"#, low),
           let v = metres(g[1]) {
            return g[2].hasPrefix("wid") ? .setWidth(room: g[0], metres: v) : .setDepth(room: g[0], metres: v)
        }
        if let g = match(#"^(?:add|put|place)\s+(?:(a|an|one|two|three|four|five|six|\d+)\s+)?(.+?)\s+(?:in|into|to)\s+(?:the\s+)?(.+)$"#, low),
           let key = item(g[1]) {
            let count = g[0].isEmpty ? 1 : (numberWords[g[0]] ?? Int(g[0]) ?? 1)
            return .addItems(count: min(max(count, 1), 20), item: key, room: g[2])
        }
        if let g = match(#"^(?:remove|delete|take out)\s+(?:all\s+)?(?:the\s+)?(.+?)(?:\s+(?:from|in)\s+(?:the\s+)?(.+))?$"#, low),
           let key = item(g[0]) {
            return .removeItems(item: key, room: g[1].isEmpty ? nil : g[1])
        }
        if match(#"^(?:add|show|turn on)\s+(?:a\s+|the\s+)?site(?:\s+plan)?$"#, low) != nil { return .siteOn }
        if match(#"^(?:remove|hide|turn off)\s+(?:the\s+)?site(?:\s+plan)?$"#, low) != nil { return .siteOff }
        if let g = match(#"^(hide|show|turn off|turn on|remove|add)\s+(?:the\s+)?(furniture|fixtures|internal size|area|sizes|room sizes)$"#, low) {
            let on = ["show", "turn on", "add"].contains(g[0])
            let what: PlanToggle
            switch g[1] {
            case "furniture": what = .furniture
            case "fixtures": what = .fixtures
            case "internal size", "area": what = .internalSize
            default: what = .roomSizes
            }
            return .toggle(what, on: on)
        }
        if match(#"^(black and white|b&w|bw|mono|monochrome)"#, low) != nil { return .template(.mono) }
        if match(#"^colou?r"#, low) != nil { return .template(.colour) }
        if low.hasPrefix("3d") { return .template(.iso3D) }
        if low.hasPrefix("undo") { return .undo }
        if match(#"^(export|pdf|png|share)"#, low) != nil { return .export }
        if let g = match(#"^(?:delete|remove)\s+(?:the\s+)?(.+?)\s+door$"#, low) { return .deleteDoor(room: g[0]) }
        if low.contains("site") { return .site }
        if match(#"(walk|video|tour)"#, low) != nil { return .walkthrough }
        return .unknown
    }

    /// "5.2" → 5.2 m; "5200" → 5.2 m (whole numbers of 100 or more are millimetres); "5,2" works too.
    public static func metres(_ s: String) -> Double? {
        let cleaned = s.replacingOccurrences(of: ",", with: ".")
        guard let v = Double(cleaned), v > 0 else { return nil }
        return v >= 100 ? v / 1000 : v
    }

    /// Finds a room by what the user called it: exact name, then the start of a name, then anywhere in one.
    public static func findRoom(_ query: String, in floor: Floor) -> Room? {
        var q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if q.hasPrefix("the ") { q = String(q.dropFirst(4)) }
        if q.hasSuffix(" room") { q = String(q.dropLast(5)) }
        guard !q.isEmpty else { return nil }
        let rooms = floor.rooms
        return rooms.first { $0.name.lowercased() == q }
            ?? rooms.first { $0.name.lowercased().hasPrefix(q) }
            ?? rooms.first { $0.name.lowercased().contains(q) }
            ?? rooms.first { $0.kind.title.lowercased() == q }
    }

    private static func match(_ pattern: String, _ text: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = re.firstMatch(in: text, range: range) else { return nil }
        var groups: [String] = []
        for i in 1..<max(1, m.numberOfRanges) {
            guard let r = Range(m.range(at: i), in: text) else { groups.append(""); continue }
            groups.append(String(text[r]))
        }
        return groups
    }
}

extension Floor {
    /// Makes a room a set size across the page (`horizontal`) or down it, by stretching one of its own
    /// walls that runs that way. Like dragging its far wall: everything beyond moves too.
    @discardableResult
    public mutating func setRoomExtent(_ roomID: UUID, horizontal: Bool, to target: Double) -> Bool {
        guard target >= 0.3, let room = rooms.first(where: { $0.id == roomID }) else { return false }
        let poly = polygon(of: room)
        guard poly.count >= 3 else { return false }
        let values = poly.map { horizontal ? $0.x : $0.y }
        let current = values.max()! - values.min()!
        let delta = target - current
        if abs(delta) < 0.0005 { return true }

        // The room's own wall pieces that run the requested way.
        let ids = room.vertexIDs
        var best: (wall: Wall, along: Double)?
        for i in ids.indices {
            let u = ids[i], v = ids[(i + 1) % ids.count]
            guard let w = walls.first(where: { ($0.start == u && $0.end == v) || ($0.start == v && $0.end == u) }),
                  case let (a, b)? = ends(of: w) else { continue }
            let d = (b - a).normalized
            let along = abs(horizontal ? d.x : d.y)
            if best == nil || along > best!.along + 1e-6 { best = (w, along) }
        }
        guard let pick = best, pick.along > 0.7, case let (a, b)? = ends(of: pick.wall) else { return false }
        let wall = pick.wall, along = pick.along
        let len = a.distance(to: b)
        let newLength = len + delta / along
        guard newLength >= 0.05 else { return false }
        // Keep the end nearer the room's left (or top) side, so the far side moves out.
        let startIsNear = horizontal ? a.x <= b.x : a.y <= b.y
        return setLength(ofWall: wall.id, to: newLength, keep: startIsNear ? .keepStart : .keepEnd)
    }

    /// Adds `count` of a catalogue item inside a room, in rows from its top-left inside corner.
    /// Returns how many were placed.
    @discardableResult
    public mutating func addItems(_ key: String, count: Int, in roomID: UUID) -> Int {
        guard let item = CommandParser.catalogue[key], count > 0,
              let room = rooms.first(where: { $0.id == roomID }) else { return 0 }
        let poly = polygon(of: room)
        guard poly.count >= 3 else { return 0 }
        let xs = poly.map(\.x), ys = poly.map(\.y)
        let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!
        let gap = 0.35
        var x = minX + gap, y = minY + gap
        for _ in 0..<count {
            if x + item.width > maxX - 0.2, x > minX + gap {
                x = minX + gap
                y += item.depth + gap
            }
            icons.append(PlacedIcon(symbol: item.symbol, position: Point2(x + item.width / 2, y + item.depth / 2),
                                    width: item.width, depth: item.depth))
            x += item.width + gap
        }
        return count
    }

    /// Removes icons of a catalogue item, only those inside the given room if there is one. Returns how many.
    @discardableResult
    public mutating func removeItems(_ key: String, in roomID: UUID?) -> Int {
        guard let item = CommandParser.catalogue[key] else { return 0 }
        let poly = roomID.flatMap { id in rooms.first { $0.id == id } }.map { polygon(of: $0) }
        let before = icons.count
        icons.removeAll { icon in
            icon.symbol == item.symbol && (poly.map { Geometry.contains($0, icon.position) } ?? true)
        }
        return before - icons.count
    }

    /// Removes the door on one of the room's walls nearest its middle.
    @discardableResult
    public mutating func deleteDoor(in roomID: UUID) -> Bool {
        guard let room = rooms.first(where: { $0.id == roomID }) else { return false }
        let ids = room.vertexIDs
        var roomWalls = Set<UUID>()
        for i in ids.indices {
            let u = ids[i], v = ids[(i + 1) % ids.count]
            for w in walls where (w.start == u && w.end == v) || (w.start == v && w.end == u) { roomWalls.insert(w.id) }
        }
        let c = Geometry.centroid(polygon(of: room))
        let doors = openings.filter { roomWalls.contains($0.wallID) && [.door, .doubleDoor, .slidingDoor].contains($0.kind) }
        guard let nearest = doors.min(by: { (center(of: $0) ?? c).distance(to: c) < (center(of: $1) ?? c).distance(to: c) }) else {
            return false
        }
        openings.removeAll { $0.id == nearest.id }
        return true
    }
}
