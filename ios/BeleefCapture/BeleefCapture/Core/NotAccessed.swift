import Foundation

// Rooms you can't get into: a locked room, a tenant's room, a sleeping baby. The user says so while scanning
// (the + on the camera, or a tap on the closed door: "Room behind here not accessed"), and the plan draws a
// hatched outline behind that door, labelled "Not accessed". It is not a room the scanner missed: it is never
// counted as missing or approximate, its area is not added (nobody measured it), the quality gate never
// flags it, and the inspection report says "Not accessed (date)" for it.

public enum NotAccessed {
    /// The plan's label, and the word the user picks on the + menu.
    public static let label = "Not accessed"
    /// The choice on the tap card for a closed door.
    public static let doorChoice = "Room behind here not accessed"
    /// How deep and wide the outline is drawn behind the door (nobody measured it).
    public static let depth = 2.4
    public static let width = 2.4
    /// How far from the spot the user marked a door may be.
    public static let doorReach = 2.5

    /// Whether a word the user said or picked means "not accessed".
    public static func means(_ text: String) -> Bool {
        let t = MarkCatalog.tidy(text)
        return t == MarkCatalog.tidy(label) || t == MarkCatalog.tidy(doorChoice) || t == "locked" || t == "locked room"
            || t == "no access" || t == "room not accessed"
    }

    /// The date as stored on the room: 2026-12-11.
    public static func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_AU")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// The report's words for the area: "Not accessed (11 Dec 2026)".
    public static func reportLine(_ stamp: String) -> String {
        let read = DateFormatter()
        read.calendar = Calendar(identifier: .gregorian)
        read.locale = Locale(identifier: "en_AU")
        read.dateFormat = "yyyy-MM-dd"
        guard let date = read.date(from: stamp) else { return label }
        let out = DateFormatter()
        out.calendar = Calendar(identifier: .gregorian)
        out.locale = Locale(identifier: "en_AU")
        out.dateFormat = "d MMM yyyy"
        return "\(label) (\(out.string(from: date)))"
    }
}

extension Room {
    /// A room nobody could get into: drawn hatched, never measured or counted (see NotAccessed).
    public var isNotAccessed: Bool { isSection && notAccessed != nil }
}

extension Floor {
    /// The rooms on this level nobody could get into.
    public var notAccessedRooms: [Room] { rooms.filter(\.isNotAccessed) }

    /// Draws a "Not accessed" outline behind the door nearest `p` (within 2.5 m), on the side no scanned room
    /// is on; with no such door, a 2.4 m square at `p` when `p` is outside every room. `stamp` is the date
    /// (`NotAccessed.stamp`). Returns the new outline, or nil when it is already there or there is no room for it.
    @discardableResult
    public mutating func addNotAccessed(near p: Point2, stamp: String) -> UUID? {
        // Marked twice (a tap on the door, then the + menu): one outline.
        if let same = notAccessedRooms.first(where: { Geometry.distance(from: p, toPolygon: polygon(of: $0)) < 1.0 || Geometry.contains(polygon(of: $0), p) }) {
            return same.id
        }
        let real = rooms.filter { !$0.isSection && !$0.isVoid }
        var corners: [Point2]?
        let doors = openings.filter { $0.kind != .window }.compactMap { o -> (Opening, Point2)? in
            center(of: o).flatMap { c in c.distance(to: p) <= NotAccessed.doorReach ? (o, c) : nil }
        }.sorted { $0.1.distance(to: p) < $1.1.distance(to: p) }
        for (o, c) in doors {
            guard let w = wall(o.wallID), case let (a, b)? = ends(of: w) else { continue }
            let u = (b - a).normalized
            var n = u.perpendicular
            let inside = real.map { polygon(of: $0) }
            let here = inside.contains { Geometry.contains($0, c + n * 0.3) }, there = inside.contains { Geometry.contains($0, c - n * 0.3) }
            // Behind the door is the side no scanned room is on.
            if here && there { continue }
            if here { n = -n }
            let half = max(NotAccessed.width, o.width + 0.6) / 2
            let start = c + n * (w.thickness / 2)
            var depth = NotAccessed.depth
            func box(_ d: Double) -> [Point2] { [start - u * half, start + u * half, start + u * half + n * d, start - u * half + n * d] }
            // Shorter where it would run into a scanned room.
            while depth > 0.9, inside.contains(where: { r in box(depth).contains { Geometry.contains(r, $0) } || Geometry.contains(box(depth), Geometry.centroid(r)) }) {
                depth -= 0.3
            }
            corners = box(depth)
            break
        }
        if corners == nil, room(containing: p) == nil {
            let h = NotAccessed.width / 2
            corners = [p + Point2(-h, -h), p + Point2(h, -h), p + Point2(h, h), p + Point2(-h, h)]
        }
        guard let ring = corners else { return nil }
        let made = ring.map { Vertex(position: $0) }
        vertices.append(contentsOf: made)
        var room = Room(name: NotAccessed.label, kind: .other, vertexIDs: made.map(\.id), showSize: false)
        room.isSection = true
        room.countInInternal = false
        room.notAccessed = stamp
        rooms.append(room)
        // Nothing left to ask about there: the user said why it wasn't scanned.
        checks?.removeAll { $0.kind == "unscanned" }
        return room.id
    }
}

extension ConditionReport {
    /// A room nobody could get into is an area of its own on the report, "Not accessed (11 Dec 2026)", with
    /// no rows to fill in. `where` names the level on a home of more than one ("First Floor").
    public mutating func addNotAccessedArea(stamp: String, where level: String = "") {
        let name = NotAccessed.reportLine(stamp) + (level.isEmpty ? "" : " — \(level)")
        if rooms.contains(where: { ConditionReport.normalise($0.name) == ConditionReport.normalise(name) }) { return }
        let at = rooms.firstIndex { ConditionReport.normalise($0.name).hasPrefix("security") } ?? rooms.count
        rooms.insert(ReportRoom(name: name, items: []), at: at)
    }
}
