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
        /// The phone's height in the scan's axes, in metres. Tells a climb up the stairs from a walk
        /// across a floor. Optional so tracks saved before this existed still load.
        public var height: Double?

        public init(time: Double, x: Double, y: Double, heading: Double = 0, height: Double? = nil) {
            self.time = time
            self.x = x
            self.y = y
            self.heading = heading
            self.height = height
        }

        public var point: Point2 { Point2(x, y) }
    }

    /// The pose nearest in time, if one was recorded within three seconds.
    public static func pose(at time: Double, in poses: [Pose]) -> Pose? {
        guard let best = poses.min(by: { abs($0.time - time) < abs($1.time - time) }), abs(best.time - time) <= 3 else { return nil }
        return best
    }

    /// Whether the phone was being carried up or down stairs at this moment of the video.
    public static func onStairs(at time: Double, in poses: [Pose]) -> Bool {
        let samples = poses.compactMap { p in p.height.map { (time: p.time, height: $0) } }
        return StairsDetector.onStairs(samples, at: time)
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
        case .ensuite:
            let n = Int(digits) ?? 1
            return (n > 1 ? "Ensuite \(n)" : "Ensuite", "Ensuite")
        case .bathroom:
            // A second bathroom is a room of its own, not more of the first.
            let n = Int(digits) ?? 1
            return (n > 1 ? "Bathroom \(n)" : "Bathroom", "Bathroom")
        case .wc:
            let n = Int(digits) ?? 1
            return (n > 1 ? "Toilet \(n)" : "Toilet", "Toilet")
        case .garage: return ("Garage", "Garage")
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
        // Built from a layout: "Bedroom 1" is the layout's "Bedroom", "Entrance / hall" its "Entrance Hall".
        if usesLayout, !isShortPeriodic, rooms.contains(where: { $0.stableKey == ReportRoom.key(forName: name) }) { return }
        if isShortPeriodic {
            let room = ReportRoom(name: name, items: [ReportItem(name: ConditionReport.periodicRow)])
            let before = rooms.firstIndex { ConditionReport.normalise($0.name) == "outside" } ?? rooms.count
            rooms.insert(room, at: before)
            return
        }
        if usesLayout {
            // Built from a layout: the reference rows, with their keys.
            var room = ReportRoom(name: name, items: ReferenceAreas.items(forName: name).map { row in
                var item = ReportItem(name: row.name)
                item.key = row.key
                return item
            })
            room.areaKey = ReportRoom.key(forName: name)
            let at = rooms.firstIndex { ConditionReport.normalise($0.name).hasPrefix("security") } ?? rooms.count
            rooms.insert(room, at: at)
            return
        }
        let rows = ConditionReport.templateRooms.first { ConditionReport.normalise($0.0) == ConditionReport.normalise(like) }?.1
            ?? RoomMatcher.rows(forNew: name)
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
        guard let data = jsonSlice(expandCompact(text)), let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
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
            // A row the photos didn't show, or a thing the home doesn't have, is answered elsewhere
            // (from the room as a whole, or N/A), never from this row's empty answers.
            if bool(row["seen"]) == false || bool(row["present"]) == false { continue }
            let key = ConditionReport.normalise(raw)
            guard !key.isEmpty,
                  let item = items.first(where: { ConditionReport.normalise($0) == key })
                    ?? items.first(where: { ConditionReport.normalise($0).contains(key) || key.contains(ConditionReport.normalise($0)) }),
                  !seen.contains(item) else { continue }
            var clean = bool(row["clean"]), undamaged = bool(row["undamaged"]), working = bool(row["working"])
            var comment = (row["comment"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let c = comment, c.isEmpty || c.lowercased() == "null" { comment = nil }
            // Comments are two to four sentences in the reference style: cleaned of gaps, never cut mid-word.
            if let c = comment {
                let tidy = CommentCleaner.limited(CommentCleaner.clean(c, fullStop: CommentCleaner.isSentences(c)))
                comment = tidy.isEmpty ? nil : (tidy.count > 700 ? String(tidy.prefix(700)) : tidy)
            }
            // A row's comment is about its own room: "Bedroom doorway frame" in the hall loses "Bedroom".
            if let c = comment {
                let kept = CommentScrub.scrub(c, room: room, items: items)
                comment = kept.isEmpty ? nil : kept
            }
            // A comment that says "intact" or "clean" is an answer, even if the boxes came back empty.
            if let c = comment {
                // A comment in sentences is read clause by clause, minding "no visible cracks, chips or stains".
                let read = CommentCleaner.isSentences(c) ? DefectReader.ticks(c) : infer(from: c)
                if clean == nil { clean = read.clean }
                if undamaged == nil { undamaged = read.undamaged }
                if working == nil { working = read.working }
            }
            // A wall or a floor is never "working".
            if !ConditionReport.asksWorking(item) { working = nil }
            guard clean != nil || undamaged != nil || working != nil || comment != nil else { continue }
            // "Not sure" only stands when there is no answer at all: an answered row is not unclear.
            let unsure = bool(row["uncertain"]) == true && clean == nil && undamaged == nil && working == nil
            var frame: Int?
            if let n = (row["frameIndex"] as? NSNumber)?.intValue ?? (row["photo"] as? NSNumber)?.intValue,
               photoIndexes.indices.contains(n - 1) {
                frame = photoIndexes[n - 1]
            }
            // Every photo that shows the item, best first, as key-frame indexes.
            let shown = (row["photos"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue }
                .filter { photoIndexes.indices.contains($0 - 1) }.map { photoIndexes[$0 - 1] }
            if frame == nil { frame = shown.first }
            seen.insert(item)
            var finding = InspectionFinding(room: room, item: item, clean: clean, undamaged: undamaged, working: working,
                                            comment: comment, frameIndex: frame, box: frame == nil ? nil : box(row["box"]),
                                            uncertain: unsure)
            if let list = row["defects"] as? [Any] {
                finding.defects = list.compactMap { $0 as? String }.compactMap { DefectType(word: $0)?.rawValue }
            }
            var frames: [Int] = frame.map { [$0] } ?? []
            for f in shown where !frames.contains(f) { frames.append(f) }
            finding.frames = frames.isEmpty ? nil : frames
            if let conf = (row["confidence"] as? String)?.lowercased(), conf.hasPrefix("low") { finding.lowConfidence = true }
            if let n = (row["confidence"] as? NSNumber)?.doubleValue, n < 0.5 { finding.lowConfidence = true }
            // Where the item itself is in each still that shows it.
            let boxes = itemBoxes(row, photoIndexes: photoIndexes, sure: finding.lowConfidence != true, frame: frame, box: finding.box)
            finding.itemBoxes = boxes.isEmpty ? nil : boxes
            // A defect named means its tick is N.
            out.append(TickConsistency.clutterIsNotDamage(TickConsistency.apply(finding, itemName: item)))
        }
        return out
    }

    /// The item's box in each photo: `"boxes": {"3": [x, y, w, h]}` or `[{"photo": 3, "box": [...], "sure": true}]`,
    /// and the one `"box"` on the row's own photo. Photo numbers become still indexes.
    static func itemBoxes(_ row: [String: Any], photoIndexes: [Int], sure: Bool, frame: Int?, box first: [Double]?) -> [FrameBox] {
        var out: [FrameBox] = []
        func add(_ n: Int?, _ raw: Any?, _ entrySure: Bool?) {
            guard let n, photoIndexes.indices.contains(n - 1), let b = box(raw) else { return }
            let index = photoIndexes[n - 1]
            guard !out.contains(where: { $0.frame == index }) else { return }
            out.append(FrameBox(frame: index, box: b, sure: sure && entrySure != false))
        }
        if let dict = row["boxes"] as? [String: Any] {
            for (k, v) in dict.sorted(by: { $0.key < $1.key }) { add(Int(k.filter(\.isNumber)), v, nil) }
        } else if let list = row["boxes"] as? [[String: Any]] {
            for entry in list {
                let n = (entry["photo"] as? NSNumber)?.intValue ?? (entry["photo"] as? String).flatMap { Int($0) }
                add(n, entry["box"], bool(entry["sure"]))
            }
        }
        if let frame, let first, !out.contains(where: { $0.frame == frame }) {
            out.insert(FrameBox(frame: frame, box: first, sure: sure), at: 0)
        }
        return out
    }

    /// What a short description says about an item: "wall surface appears intact" is undamaged,
    /// "stain near the window" is not clean. Nil where the words say nothing either way.
    public static func infer(from comment: String) -> (clean: Bool?, undamaged: Bool?, working: Bool?) {
        // "Dirty clothes on the floor": the tenant's things, not the floor.
        var text = " " + TenantBelongings.withoutDirtyThings(comment) + " "
        func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        func strip(_ pattern: String) { text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression) }
        var clean: Bool?, undamaged: Bool?, working: Bool?

        // "No visible damage", "free of marks", "not working": read the negatives first, then take them out.
        let none = #"\b(no|not any|without|free of|free from)\s+(?:\w+\s+){0,2}?"#
        if has(#"\b(not|isn't|doesn't|does not|won't)\s+(?:be\s+)?(work\w*|function\w*|operat\w*)\b"#) || has(#"\b(faulty|inoperable)\b"#) {
            working = false
            strip(#"\b(not|isn't|doesn't|does not|won't)\s+(?:be\s+)?(work\w*|function\w*|operat\w*)\b"#)
        }
        if has(none + #"(damage\w*|crack\w*|chip\w*|scuff\w*|holes?|dent\w*|scratch\w*|tears?|defects?)\b"#) {
            undamaged = true
            strip(none + #"(damage\w*|crack\w*|chip\w*|scuff\w*|holes?|dent\w*|scratch\w*|tears?|defects?)\b"#)
        }
        if has(none + #"(stain\w*|marks?|dirt\w*|mould\w*|grime|dust|grease)\b"#) {
            clean = true
            strip(none + #"(stain\w*|marks?|dirt\w*|mould\w*|grime|dust|grease)\b"#)
        }
        if has(#"\b(not|isn't)\s+clean\b"#) || has(#"\bunclean\b"#) {
            clean = false
            strip(#"\b(not|isn't)\s+clean\b"#)
        }

        if undamaged == nil {
            if has(#"\b(damage\w*|broken|crack\w*|chip\w*|scuff\w*|holes?|dent\w*|torn|tears?|scratch\w*|missing|peeling|loose(?!\s+(?:\w+\s+)?(?:cables?|cords?|leads?|wires?|items?|objects?|boxes|rugs?|mats?|furniture|belongings|rubbish|debris))|bent|split|gouge\w*|burns?)\b"#) {
                undamaged = false
            } else if has(#"\b(intact|undamaged|good condition|good order|sound|well maintained)\b"#) {
                undamaged = true
            }
        }
        if clean == nil {
            if has(#"\b(dirty|stain\w*|mould\w*|grime|grimy|grease|greasy|dusty|soiled|grubby|marks?|marked|cobwebs?|residue)\b"#) {
                clean = false
            } else if has(#"\b(clean|tidy|spotless)\b"#) {
                clean = true
            }
        }
        if working == nil, has(#"\b(working|works|switched on|turned on|is on|illuminated|lit|operational|functioning)\b"#) {
            working = true
        }
        return (clean, undamaged, working)
    }

    /// The answer to "is there something here worth a closer look?".
    public static func live(from text: String) -> (damage: Bool, what: String, box: [Double]?)? {
        guard let data = jsonSlice(text), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let damage = bool(object["damage"]) else { return nil }
        return (damage, (object["what"] as? String) ?? "", box(object["box"]))
    }
}
