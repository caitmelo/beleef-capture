import Foundation

/// Something the user pressed and held on while scanning, and named: "Fireplace", "Zen garden".
/// Kept with the scan in the scan's own coordinates.
public struct ScanMark: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var x: Double
    /// Height in the scan's axes.
    public var y: Double
    public var z: Double
    public var level: Int
    public var label: String
    /// "feature" for a labelled thing.
    public var kind: String
    /// File name of the still taken when it was marked.
    public var photo: String?
    /// Seconds since the scan started.
    public var time: Double
    public var outside: Bool?

    public init(id: UUID = UUID(), x: Double, y: Double, z: Double, level: Int, label: String = "", kind: String = "feature",
                photo: String? = nil, time: Double = 0, outside: Bool? = nil) {
        self.id = id
        self.x = x
        self.y = y
        self.z = z
        self.level = level
        self.label = label
        self.kind = kind
        self.photo = photo
        self.time = time
        self.outside = outside
    }

    public var json: [String: Any] {
        var out: [String: Any] = ["id": id.uuidString, "x": x, "y": y, "z": z, "level": level, "label": label, "kind": kind, "time": time]
        if let photo { out["photo"] = photo }
        if let outside { out["outside"] = outside }
        return out
    }

    public init?(json: Any?) {
        guard let d = json as? [String: Any],
              let x = (d["x"] as? NSNumber)?.doubleValue, let y = (d["y"] as? NSNumber)?.doubleValue,
              let z = (d["z"] as? NSNumber)?.doubleValue else { return nil }
        self.init(id: (d["id"] as? String).flatMap(UUID.init(uuidString:)) ?? UUID(), x: x, y: y, z: z,
                  level: (d["level"] as? NSNumber)?.intValue ?? 0, label: d["label"] as? String ?? "",
                  kind: d["kind"] as? String ?? "feature", photo: d["photo"] as? String,
                  time: (d["time"] as? NSNumber)?.doubleValue ?? 0, outside: d["outside"] as? Bool)
    }

    /// The marks a scan file carries, if any.
    public static func list(fromScanJSON data: Data) -> [ScanMark] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let meta = root["beleef"] as? [String: Any] else { return [] }
        return (meta["marks"] as? [Any] ?? []).compactMap { ScanMark(json: $0) }
    }
}

/// Turns the name typed or said for a mark into something to draw on the plan.
public enum MarkCatalog {
    public enum Item: Equatable, Sendable {
        /// A symbol the plan already knows how to draw.
        case fixture(symbol: String, width: Double, depth: Double)
        /// Anything else: a small labelled box the user can stretch.
        case shape
    }

    /// Offered before the user has labelled anything.
    public static let seeds = ["Fireplace", "Zen garden", "Wine wall"]

    /// Other words for things in the library, by the library title they mean.
    static let alsoCalled: [String: String] = [
        "fire place": "fireplace", "fire": "fireplace", "gas fire": "fireplace", "wood heater": "fireplace", "heater": "fireplace",
        "sky light": "skylight", "roof window": "skylight",
        "stone garden": "zen garden", "indoor garden": "zen garden", "rock garden": "zen garden", "garden": "zen garden",
        "wine rack": "wine wall", "wine": "wine wall", "wine cellar": "wine wall",
        "fountain": "water feature", "pond": "water feature",
        "aircon": "air con", "air conditioner": "air con", "split system": "air con",
        "fan": "ceiling fan", "pillar": "column", "post": "column",
        "cupboards": "cupboard", "wardrobe": "robe", "basin": "basin", "vanity": "basin",
        "stair": "stairs", "bench": "built-in bench", "seat": "built-in bench",
    ]

    static func tidy(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "-", with: " ")
            .components(separatedBy: CharacterSet.alphanumerics.union(.whitespaces).inverted).joined()
            .split(separator: " ").joined(separator: " ")
    }

    /// The library item a label means, or a plain labelled shape when it isn't one the plan can draw.
    public static func item(for label: String) -> Item {
        var wanted = tidy(label)
        guard !wanted.isEmpty else { return .shape }
        if let known = alsoCalled[wanted] { wanted = known }
        var best: (item: FixtureSymbols.Item, score: Int)?
        for entry in FixtureSymbols.library {
            if entry.symbol.hasPrefix("shape.") || entry.symbol == "location.north.fill" { continue }
            let title = tidy(entry.title)
            var score = 0
            if title == wanted {
                score = 100
            } else if title.count >= 4, wanted.count >= 4, title.contains(wanted) || wanted.contains(title) {
                score = 60 - abs(title.count - wanted.count)
            } else if wanted.count >= 5, wanted.first == title.first,
                      CommandParser.distance(wanted, title) <= (title.count >= 8 ? 2 : 1) {
                score = 50
            }
            if score > 0, best == nil || score > best!.score { best = (entry, score) }
        }
        guard let hit = best else { return .shape }
        return .fixture(symbol: hit.item.symbol, width: hit.item.width, depth: hit.item.depth)
    }

    /// Labels that name part of the building's shell (a window, a glass wall, a door), not a thing standing in
    /// a room. A box for one of these lands on the wall line as a grey "Rectangle" with a WINDOW label over the
    /// wall (166 Belmore Rd, 10 Dec rescan): doors, windows and glass are drawn by the walls, never as marks.
    static let shellWords: Set<String> = [
        "window", "windows", "glass", "glazing", "glass wall", "glass walls", "glass partition", "partition", "glass panel",
        "glass window", "window wall", "wall", "walls", "door", "doors", "glass door", "glass doors", "sliding door",
        "sliding glass door", "sliding doors", "doorway", "opening", "blind", "blinds", "curtain", "curtains",
        "bi fold door", "bi fold doors", "bifold door", "bifold doors", "folding door", "folding doors",
    ]

    /// True when a label names a window, door, wall or glass rather than a thing.
    public static func namesBuildingShell(_ label: String) -> Bool {
        shellWords.contains(tidy(label))
    }

    /// Whether two labels name the same thing ("Fire place", "fireplace").
    public static func same(_ a: String, _ b: String) -> Bool {
        let x = tidy(a), y = tidy(b)
        return (alsoCalled[x] ?? x).replacingOccurrences(of: " ", with: "") == (alsoCalled[y] ?? y).replacingOccurrences(of: " ", with: "")
    }

    /// The three labels to offer as chips: the ones used most, then the seeds.
    public static func suggestions(counts: [String: Int]) -> [String] {
        var out = counts.filter { $0.value > 0 }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        for seed in seeds where !out.contains(where: { $0.lowercased() == seed.lowercased() }) { out.append(seed) }
        return Array(out.prefix(3))
    }

    /// The level whose floor a point at this height stands on.
    public static func level(forHeight y: Double, floorYs: [Int: Double], fallback: Int) -> Int {
        guard !floorYs.isEmpty else { return fallback }
        let below = floorYs.filter { $0.value <= y + 0.3 }
        if let top = below.max(by: { $0.value < $1.value }) { return top.key }
        return floorYs.min(by: { $0.value < $1.value })?.key ?? fallback
    }
}

extension Floor {
    /// Puts a marked thing on this floor at `p`: its own symbol when the plan has one, otherwise a
    /// small labelled box. Something marked on a wall is turned to sit along it. Returns the new icon's id.
    /// A label naming a window, door, wall or glass adds nothing (nil): those are drawn by the walls.
    @discardableResult
    public mutating func addMark(label: String, at p: Point2) -> UUID? {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if MarkCatalog.namesBuildingShell(name) { return nil }
        // "Not accessed" is drawn as the hatched room behind the door (NotAccessed), never as a box.
        if NotAccessed.means(name) { return nil }
        var width = 1.0, depth = 0.6
        var symbol = "shape.rect"
        if case .fixture(let s, let w, let d) = MarkCatalog.item(for: name) {
            symbol = s
            width = w
            depth = d
        }
        // The nearest wall within reach decides which way it faces, and it is moved off the wall line.
        var spot = p
        var turn = 0.0
        var nearest = 0.7
        for wall in walls where wall.isDivider != true {
            guard let pair = ends(of: wall) else { continue }
            let a = pair.0, b = pair.1
            let run = b - a
            let length = run.length
            guard length > 0.2 else { continue }
            let along = run / length
            let t = max(0, min(length, (p - a).dot(along)))
            let foot = a + along * t
            let away = p.distance(to: foot)
            guard away < nearest else { continue }
            nearest = away
            turn = atan2(along.y, along.x)
            // Step into whichever side the room the mark was made from is on.
            let normal = Point2(-along.y, along.x)
            let side = (p - foot).dot(normal) >= 0 ? 1.0 : -1.0
            let inside = room(containing: foot + normal * (side * 0.3)) != nil ? side : -side
            spot = foot + normal * (inside * (depth / 2 + wall.thickness / 2))
        }
        var icon = PlacedIcon(symbol: symbol, position: spot, rotation: turn, width: width, depth: depth)
        icon.pinned = true
        if symbol == "shape.rect" {
            icon.fill = "light"
            icon.outline = "thin"
            if !name.isEmpty { labels.append(TextLabel(text: name, position: spot, size: 0.2)) }
        }
        icons.append(icon)
        return icon.id
    }
}

/// Reads the AI's list of built-in features seen in stills from the scan.
public enum FeatureSpotParser {
    public struct Spot: Equatable, Sendable {
        public var frame: Int
        public var what: String
        /// Where in the still, 0…1 across and down.
        public var x: Double
        public var y: Double
    }

    /// Things the room scanner reports itself, or that aren't part of the building.
    static let ignored: Set<String> = [
        "sofa", "couch", "bed", "table", "chair", "tv", "television", "toilet", "sink", "basin", "bath", "bathtub", "oven",
        "fridge", "refrigerator", "stove", "cooktop", "dishwasher", "washer", "dryer", "window", "door", "wall", "floor",
        "ceiling", "person", "rug", "lamp", "plant", "curtain", "picture", "cupboard", "stairs", "staircase",
    ]

    /// Accepts `[{"frame": 3, "what": "fireplace", "x": 0.4, "y": 0.6}, …]`, with or without words around it.
    public static func spots(from text: String, frames: Int) -> [Spot] {
        guard let open = text.firstIndex(of: "["), let close = text.lastIndex(of: "]"), open < close,
              let data = String(text[open...close]).data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        var out: [Spot] = []
        for entry in list {
            guard let d = entry as? [String: Any], let frame = (d["frame"] as? NSNumber)?.intValue, frame >= 0, frame < frames,
                  let raw = d["what"] as? String else { continue }
            let what = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !what.isEmpty, what.count <= 40, !ignored.contains(what.lowercased()), !MarkCatalog.namesBuildingShell(what) else { continue }
            let x = min(1, max(0, (d["x"] as? NSNumber)?.doubleValue ?? 0.5))
            let y = min(1, max(0, (d["y"] as? NSNumber)?.doubleValue ?? 0.5))
            // The same thing seen in several stills is kept once per still here; the caller merges by place.
            out.append(Spot(frame: frame, what: what.prefix(1).uppercased() + what.dropFirst(), x: x, y: y))
            if out.count >= 30 { break }
        }
        return out
    }

    /// Times of stills to send: spread along the walk by distance, at most `limit`.
    public static func sampleTimes(_ poses: [RoomLocator.Pose], limit: Int = 24, every metres: Double = 1.5) -> [Double] {
        var picked: [Double] = []
        var last: Point2?
        for pose in poses {
            let here = Point2(pose.x, pose.y)
            if let was = last, was.distance(to: here) < metres { continue }
            last = here
            picked.append(pose.time)
        }
        guard picked.count > limit, limit > 0 else { return picked }
        var thinned: [Double] = []
        for k in 0..<limit { thinned.append(picked[k * picked.count / limit]) }
        return thinned
    }

    /// True when `p` is within a metre of something already there with the same name.
    public static func isRepeat(_ what: String, at p: Point2, among placed: [(what: String, at: Point2)], within metres: Double = 1.0) -> Bool {
        let name = MarkCatalog.tidy(what)
        return placed.contains { MarkCatalog.tidy($0.what) == name && $0.at.distance(to: p) < metres }
    }
}

/// Damage the user recorded with Mark while scanning for an inspection.
public struct DamageNote: Codable, Equatable, Sendable {
    /// Seconds into the scan's video.
    public var time: Double
    /// What looked damaged, in a word or two ("wall", "blinds"). Empty when the user marked it unprompted.
    public var item: String
    public var note: String

    public init(time: Double, item: String = "", note: String = "") {
        self.time = time
        self.item = item
        self.note = note
    }
}

extension ConditionReport {
    /// Records damage marked during the scan against the row it belongs to: answered "damaged", with
    /// the note as its comment. With no row to put it on, it is kept as a note under the room.
    /// Returns true when a row was found.
    @discardableResult
    public mutating func applyDamage(_ damage: DamageNote, room roomName: String) -> Bool {
        let said = damage.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !damage.item.isEmpty, let r = roomIndex(named: roomName),
           let i = ReportCommandParser.findItem(ReportCommandParser.prepare(damage.item), room: r, in: self) {
            var state = rooms[r].items[i].state(phase)
            state.undamaged = .no
            if !said.isEmpty {
                state.comment = state.comment.isEmpty ? said : state.comment + " " + said
            } else if state.comment.isEmpty {
                state.comment = "Marked as damaged during the inspection."
            }
            rooms[r].items[i].setState(state, phase)
            return true
        }
        let what = damage.item.isEmpty ? "Marked as damaged" : "Marked as damaged: \(damage.item)"
        var notes = spokenNotes ?? []
        notes.append(SpokenNote(room: roomName, time: damage.time, text: said.isEmpty ? what + "." : what + ". " + said))
        spokenNotes = notes
        return false
    }
}
