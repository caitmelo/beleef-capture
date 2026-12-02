import Foundation

/// Where a scan's coordinates land on the plan: the same turn and shift PlanBuilder gives the walls.
public struct PlanTransform: Codable, Equatable, Sendable {
    /// Radians, clockwise on the page, about `pivot`.
    public var angle: Double
    public var pivot: Point2
    /// Subtracted after turning, so the drawing starts near the origin.
    public var shift: Point2

    public init(angle: Double = 0, pivot: Point2 = .zero, shift: Point2 = .zero) {
        self.angle = angle
        self.pivot = pivot
        self.shift = shift
    }

    /// A point in the scan's own coordinates (x, z seen from above) as a point on the plan.
    public func apply(_ p: Point2) -> Point2 {
        let cs = cos(angle), sn = sin(angle)
        let d = p - pivot
        return pivot + Point2(d.x * cs - d.y * sn, d.x * sn + d.y * cs) - shift
    }
}

/// Works out which room the camera was in.
public enum RoomLocator {
    /// Where the camera was at one moment of the video.
    public struct Pose: Codable, Equatable, Sendable {
        /// Seconds into the video.
        public var time: Double
        public var x: Double
        public var y: Double
        /// Radians, clockwise from up the page.
        public var heading: Double

        public init(time: Double, x: Double, y: Double, heading: Double = 0) {
            self.time = time
            self.x = x
            self.y = y
            self.heading = heading
        }

        public var point: Point2 { Point2(x, y) }
    }

    /// The pose nearest in time, if one was recorded within three seconds.
    public static func pose(at time: Double, in poses: [Pose]) -> Pose? {
        guard let best = poses.min(by: { abs($0.time - time) < abs($1.time - time) }), abs(best.time - time) <= 3 else { return nil }
        return best
    }

    /// The room that contains the point, or the nearest room within a metre and a half of it.
    public static func planRoom(at p: Point2, floors: [Floor]) -> (floor: Floor, room: Room)? {
        for floor in floors {
            if let room = floor.room(containing: p) { return (floor, room) }
        }
        var best: (Floor, Room, Double)?
        for floor in floors {
            for room in floor.rooms {
                let poly = floor.polygon(of: room)
                guard poly.count >= 3 else { continue }
                var d = Double.greatestFiniteMagnitude
                for i in poly.indices {
                    d = min(d, Geometry.distance(from: p, toSegment: poly[i], poly[(i + 1) % poly.count]))
                }
                if d <= 1.5, best == nil || d < best!.2 { best = (floor, room, d) }
            }
        }
        return best.map { ($0.0, $0.1) }
    }

    /// The condition report's room for a room on the plan, and the form room whose rows it should copy
    /// if the report doesn't have it yet.
    public static func reportRoom(for room: Room) -> (name: String, like: String) {
        let digits = room.name.filter(\.isNumber)
        switch room.kind {
        case .living, .family: return ("Lounge room", "Lounge room")
        case .dining: return ("Dining room", "Dining room")
        case .kitchen: return ("Kitchen", "Kitchen")
        case .bedroom:
            let n = Int(digits) ?? 1
            return ("Bedroom \(max(1, n))", "Bedroom 1")
        case .wir: return ("Bedroom 1", "Bedroom 1")
        case .ensuite: return ("Ensuite", "Ensuite")
        case .bathroom, .wc: return ("Bathroom", "Bathroom")
        case .laundry: return ("Laundry", "Laundry")
        case .hallway, .entry, .stairs: return ("Entrance / hall", "Entrance / hall")
        case .study: return ("Study", "Lounge room")
        default: return ("General", "General")
        }
    }
}

extension ConditionReport {
    /// Makes sure the report has this room, copying the rows of a room already on the form.
    public mutating func ensureRoom(named name: String, like: String) {
        let key = ConditionReport.normalise(name)
        if rooms.contains(where: { ConditionReport.normalise($0.name) == key }) { return }
        let rows = ConditionReport.templateRooms.first { ConditionReport.normalise($0.0) == ConditionReport.normalise(like) }?.1
            ?? ConditionReport.templateRooms.first { $0.0 == "Lounge room" }?.1 ?? ["other"]
        let room = ReportRoom(name: name, items: rows.map { ReportItem(name: $0) })
        // Keep it with the other rooms, ahead of the Security and General sections.
        let before = rooms.firstIndex { ConditionReport.normalise($0.name).hasPrefix("security") } ?? rooms.count
        rooms.insert(room, at: before)
    }
}

/// Reads what a vision model wrote back. Models add code fences, stray words and rows nobody asked
/// for, so this takes only what fits the form.
public enum FindingParser {
    /// The JSON inside a reply: from the first bracket or brace to the last.
    public static func jsonSlice(_ text: String) -> Data? {
        guard let start = text.firstIndex(where: { $0 == "[" || $0 == "{" }) else { return nil }
        let close: Character = text[start] == "[" ? "]" : "}"
        guard let end = text.lastIndex(of: close), end > start else { return nil }
        return String(text[start...end]).data(using: .utf8)
    }

    static func bool(_ v: Any?) -> Bool? {
        if let n = v as? NSNumber { return n.boolValue }
        if let s = (v as? String)?.lowercased() {
            if ["true", "yes", "y"].contains(s) { return true }
            if ["false", "no", "n"].contains(s) { return false }
        }
        return nil
    }

    static func box(_ v: Any?) -> [Double]? {
        guard let list = v as? [Any], list.count == 4 else { return nil }
        let nums = list.compactMap { ($0 as? NSNumber)?.doubleValue }
        guard nums.count == 4, nums.allSatisfy({ $0 >= 0 && $0 <= 1 }), nums[2] > 0, nums[3] > 0 else { return nil }
        return nums
    }

    /// Findings for one room. `photoIndexes[k]` is the key-frame index of the photo the model was
    /// shown as "Photo k+1". Rows the form doesn't have, and rows that say nothing, are dropped.
    public static func findings(from text: String, room: String, items: [String], photoIndexes: [Int]) -> [InspectionFinding] {
        guard let data = jsonSlice(text), let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let rows: [[String: Any]]
        if let list = json as? [[String: Any]] {
            rows = list
        } else if let object = json as? [String: Any], let list = object["findings"] as? [[String: Any]] {
            rows = list
        } else {
            return []
        }
        var out: [InspectionFinding] = []
        var seen = Set<String>()
        for row in rows {
            guard let raw = row["item"] as? String else { continue }
            let key = ConditionReport.normalise(raw)
            guard !key.isEmpty,
                  let item = items.first(where: { ConditionReport.normalise($0) == key })
                    ?? items.first(where: { ConditionReport.normalise($0).contains(key) || key.contains(ConditionReport.normalise($0)) }),
                  !seen.contains(item) else { continue }
            let clean = bool(row["clean"]), undamaged = bool(row["undamaged"]), working = bool(row["working"])
            var comment = (row["comment"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let c = comment, c.isEmpty || c.lowercased() == "null" { comment = nil }
            if let c = comment, c.count > 160 { comment = String(c.prefix(160)) }
            guard clean != nil || undamaged != nil || working != nil || comment != nil else { continue }
            var frame: Int?
            if let n = (row["frameIndex"] as? NSNumber)?.intValue ?? (row["photo"] as? NSNumber)?.intValue,
               photoIndexes.indices.contains(n - 1) {
                frame = photoIndexes[n - 1]
            }
            seen.insert(item)
            out.append(InspectionFinding(room: room, item: item, clean: clean, undamaged: undamaged, working: working,
                                         comment: comment, frameIndex: frame, box: frame == nil ? nil : box(row["box"]),
                                         uncertain: bool(row["uncertain"])))
        }
        return out
    }

    /// The answer to "is there something here worth a closer look?".
    public static func live(from text: String) -> (damage: Bool, what: String, box: [Double]?)? {
        guard let data = jsonSlice(text), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let damage = bool(object["damage"]) else { return nil }
        return (damage, (object["what"] as? String) ?? "", box(object["box"]))
    }
}
