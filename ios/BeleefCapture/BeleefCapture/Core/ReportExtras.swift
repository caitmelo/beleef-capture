import Foundation

// Notes on the video, spoken notes, what needs attention, start against end, and the finalised stamp.
// Pure Foundation, so it is tested with `swift test`.

/// A box drawn on the walk-through video with a label.
public struct AreaNote: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// The report room's name.
    public var room: String
    /// Seconds into the video.
    public var time: Double
    /// The box on the upright picture, as fractions of its width and height from the top left.
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var label: String

    public init(id: UUID = UUID(), room: String, time: Double, x: Double, y: Double, width: Double, height: Double, label: String = "Damaged") {
        self.id = id
        self.room = room
        self.time = time
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.label = label
    }

    /// A box from two corners in any order, kept inside the picture. Nil when it is too small to be meant.
    public static func box(from a: Point2, to b: Point2) -> (x: Double, y: Double, width: Double, height: Double)? {
        func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }
        let x1 = clamp(min(a.x, b.x)), x2 = clamp(max(a.x, b.x))
        let y1 = clamp(min(a.y, b.y)), y2 = clamp(max(a.y, b.y))
        guard x2 - x1 >= 0.04, y2 - y1 >= 0.04 else { return nil }
        return (x1, y1, x2 - x1, y2 - y1)
    }

    public var timeLabel: String {
        let s = Int(time.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// How long either side of its moment the box stays on the video.
    public static let window = 3.0
}

/// Something the agent said while filming.
public struct SpokenNote: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var room: String
    public var time: Double
    public var text: String

    public init(id: UUID = UUID(), room: String, time: Double, text: String) {
        self.id = id
        self.room = room
        self.time = time
        self.text = text
    }

    public var timeLabel: String {
        let s = Int(time.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

extension ItemState {
    /// True when something that was fine (or not recorded) at the start is marked wrong here.
    public func isWorse(than start: ItemState) -> Bool {
        func worse(_ before: Tri, _ now: Tri) -> Bool { now == .no && before != .no }
        return worse(start.clean, clean) || worse(start.undamaged, undamaged) || worse(start.working, working)
    }

    /// "clean, damaged, working", leaving out what wasn't answered.
    public var words: String {
        var parts: [String] = []
        if clean != .unset { parts.append(clean == .yes ? "clean" : clean == .no ? "not clean" : "n/a") }
        if undamaged != .unset { parts.append(undamaged == .yes ? "undamaged" : undamaged == .no ? "damaged" : "n/a") }
        if working != .unset { parts.append(working == .yes ? "working" : working == .no ? "not working" : "n/a") }
        return parts.joined(separator: ", ")
    }
}

extension ReportItem {
    /// Worse at the end of the tenancy than at the start.
    public var gotWorse: Bool { end.isWorse(than: start) }
}

extension ConditionReport {
    // MARK: Area notes and spoken notes

    public var areaList: [AreaNote] { areaNotes ?? [] }
    public var spokenList: [SpokenNote] { spokenNotes ?? [] }

    public func areas(in room: String) -> [AreaNote] {
        let key = ConditionReport.normalise(room)
        return areaList.filter { ConditionReport.normalise($0.room) == key }.sorted { $0.time < $1.time }
    }

    public func spoken(in room: String) -> [SpokenNote] {
        let key = ConditionReport.normalise(room)
        return spokenList.filter { ConditionReport.normalise($0.room) == key }.sorted { $0.time < $1.time }
    }

    /// Boxes to draw at this moment of the video.
    public func visibleAreas(at time: Double) -> [AreaNote] {
        areaList.filter { abs($0.time - time) <= AreaNote.window }
    }

    public mutating func removeArea(_ id: UUID) {
        areaNotes = areaList.filter { $0.id != id }
    }

    public mutating func removeSpoken(_ id: UUID) {
        spokenNotes = spokenList.filter { $0.id != id }
    }

    // MARK: What needs attention

    public func isUncertain(_ item: ReportItem) -> Bool {
        (uncertainItems ?? []).contains(item.id.uuidString)
    }

    public mutating func setUncertain(_ on: Bool, item id: UUID) {
        var list = uncertainItems ?? []
        let key = id.uuidString
        if on {
            if !list.contains(key) { list.append(key) }
        } else {
            list.removeAll { $0 == key }
        }
        uncertainItems = list.isEmpty ? nil : list
    }

    /// Damaged, unsure, or not filled in.
    public func wantsAttention(_ item: ReportItem) -> Bool {
        let s = item.state(phase)
        return s.needsAttention || isUncertain(item) || !s.isChecked
    }

    /// Marks every row in the room that isn't flagged as clean, undamaged and working where it was
    /// left blank. Returns how many rows changed.
    @discardableResult
    public mutating func confirmRoom(_ r: Int) -> Int {
        guard rooms.indices.contains(r) else { return 0 }
        var changed = 0
        for i in rooms[r].items.indices {
            let item = rooms[r].items[i]
            var s = item.state(phase)
            if s.needsAttention || isUncertain(item) { continue }
            let before = s
            if s.clean == .unset { s.clean = .yes }
            if s.undamaged == .unset { s.undamaged = .yes }
            if s.working == .unset, ConditionReport.asksWorking(item.name) { s.working = .yes }
            if s != before {
                rooms[r].items[i].setState(s, phase)
                changed += 1
            }
            // Confirming the room is the agent agreeing with what the video filled in.
            if isAIFilled(item) {
                setAIFilled(false, item: item.id)
                changed += 1
            }
        }
        return changed
    }

    // MARK: Start against end

    /// True for an outgoing report that carries what was recorded at the start.
    public var hasComparison: Bool {
        kind == .outgoing && rooms.contains { $0.items.contains { $0.start.isChecked || !$0.start.comment.isEmpty } }
    }

    /// Rows that are worse at the end than at the start, in the order of the form.
    public var worseRows: [(room: String, item: ReportItem)] {
        var out: [(room: String, item: ReportItem)] = []
        for room in rooms {
            for item in room.items where item.gotWorse { out.append((room.name, item)) }
        }
        return out
    }

    // MARK: Finalising

    public var isLocked: Bool { finalisedAt != nil }

    /// The report's contents in a fixed order, for the SHA-256 stamp. The stamp itself, the reminder
    /// and the last-saved time are left out so the same contents always give the same bytes.
    public func sealData() -> Data {
        var r = self
        r.finalisedAt = nil
        r.finalHash = nil
        r.reminderOn = nil
        r.updatedAt = r.createdAt
        // Added after locking: addenda and the kept PDF never change what was locked.
        r.editEdge {
            $0.addenda = nil
            $0.lockedPDF = nil
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(r)) ?? Data()
    }

    /// A copy that can be edited again, with a new id.
    public func editableCopy(id: UUID = UUID(), now: Date = Date()) -> ConditionReport {
        var r = self
        r.id = id
        r.createdAt = now
        r.updatedAt = now
        r.finalisedAt = nil
        r.finalHash = nil
        r.reminderOn = nil
        // A copy to edit is a new version: not sent, not locked, no addenda of its own.
        r.editEdge {
            $0.lockReason = nil
            $0.lockedPDF = nil
            $0.addenda = nil
            $0.tenantSend = nil
        }
        return r
    }
}

// MARK: - Which rows can "work"

extension ConditionReport {
    static let workingWords = ["light", "switch", "power point", "powerpoint", "fan", "heater", "heating", "air con", "door", "window", "lock",
                               "blind", "curtain", "tap", "sink", "basin", "shower", "toilet", "cistern", "bath", "stove", "cooktop",
                               "oven", "griller", "range hood", "exhaust", "dishwasher", "fridge", "refrigerator", "washing", "dryer",
                               "alarm", "intercom", "remote", "tv", "antenna", "phone", "hot water", "pump", "pool", "garage",
                               "gate", "screen", "tub", "appliance", "bell", "sensor", "sprinkler", "key", "socket", "internet",
                               // Commercial premises.
                               "air-con", "ventilation", "security", "access control", "audio", "detector", "hose reel",
                               "extinguisher", "exit sign", "shutter", "roller", "lift", "data outlet", "zip"]

    /// "Working" is only asked of things that work: lights, taps, doors, appliances. A wall, a floor
    /// or a skirting board is clean and undamaged or it isn't; it is never "working".
    public static func asksWorking(_ itemName: String) -> Bool {
        let name = itemName.lowercased()
        if name == "other" || name.isEmpty { return true }
        return workingWords.contains { name.contains($0) }
    }
}

// MARK: - The type bar on the report

/// One change typed into the report's type bar.
public struct ReportEdit: Equatable, Sendable {
    /// Index of the room. Nil for a note about the whole property.
    public var room: Int?
    /// Index of the row in that room. Nil with a room means every row in it.
    public var item: Int?
    public var clean: Tri?
    public var undamaged: Tri?
    public var working: Tri?
    /// Added to the row's comment.
    public var comment: String?
    /// Added to the report's additional comments.
    public var general: String?

    public init(room: Int? = nil, item: Int? = nil, clean: Tri? = nil, undamaged: Tri? = nil, working: Tri? = nil,
                comment: String? = nil, general: String? = nil) {
        self.room = room
        self.item = item
        self.clean = clean
        self.undamaged = undamaged
        self.working = working
        self.comment = comment
        self.general = general
    }

    public var hasState: Bool { clean != nil || undamaged != nil || working != nil }
}

public enum ReportCommandOutcome: Equatable, Sendable {
    case edit(ReportEdit)
    /// Couldn't tell where it goes. The names are the rooms it might mean.
    case unclear([String])
}

/// Reads plain English typed on the condition report, on the phone, with no network.
public enum ReportCommandParser {
    static let swaps: [(String, String)] = [
        (#"\bliving\s+room\b"#, "lounge"), (#"\bliving\b"#, "lounge"),
        (#"\b(?:master|main)\s+bed(?:room)?\b"#, "bedroom 1"), (#"\bbed\s+(\d)\b"#, "bedroom $1"),
        (#"\bhallway\b"#, "hall"), (#"\bentry\b"#, "entrance"),
        (#"\bcarpets?\b"#, "carpet floor coverings"), (#"\brugs?\b"#, "rug floor coverings"),
        (#"\bfloorboards?\b"#, "floorboards floor coverings"),
        (#"\bpaint(?:work)?\b"#, "paint walls"), (#"\bpower\s?point\b"#, "power points"),
        (#"\bbench\s?top\b"#, "bench tops"), (#"\brange\s?hood\b"#, "range hood"),
        (#"\bair\s?con\b"#, "air conditioning"), (#"\bcook\s?top\b"#, "cooktop stove"),
    ]

    /// Lower case, everyday words swapped for the form's, punctuation turned into spaces.
    static func prepare(_ text: String) -> String {
        var out = text.lowercased()
        for (pattern, replacement) in swaps {
            out = out.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        let cleaned = out.map { $0.isLetter || $0.isNumber || $0 == "'" ? $0 : " " }
        return String(cleaned).split(separator: " ").joined(separator: " ")
    }

    static func has(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    /// The words a room can be called by: "Entrance / hall" is "entrance" or "hall".
    static func names(of room: String) -> [String] {
        var out: [String] = []
        for part in room.lowercased().split(separator: "/") {
            var name = part.trimmingCharacters(in: .whitespaces)
            if name.hasSuffix(" room") { name = String(name.dropLast(5)) }
            if !name.isEmpty, name != "general" { out.append(name) }
        }
        return out
    }

    /// Small slips only, and never a different first letter ("walls" is not "hall").
    static func close(_ word: String, _ name: String) -> Bool {
        guard word.count >= 4, name.count >= 5, word.first == name.first, word != name else { return false }
        return CommandParser.distance(word, name) <= (name.count >= 7 ? 2 : 1)
    }

    /// The room a prepared sentence names, if any.
    public static func findRoom(_ prepared: String, in report: ConditionReport) -> Int? {
        let padded = " \(prepared) "
        var best: (index: Int, length: Int)?
        for (i, room) in report.rooms.enumerated() {
            for name in names(of: room.name) where padded.contains(" \(name) ") {
                if best == nil || name.count > best!.length { best = (i, name.count) }
            }
        }
        if let best { return best.index }
        // "bedroom" with no number is the first bedroom.
        if padded.contains(" bedroom "), let i = report.rooms.firstIndex(where: { $0.name.lowercased().hasPrefix("bedroom") }) { return i }
        let words = prepared.split(separator: " ").map(String.init)
        for (i, room) in report.rooms.enumerated() {
            for name in names(of: room.name) where !name.contains(" ") {
                if words.contains(where: { close($0, name) }) { return i }
            }
        }
        return nil
    }

    /// How well a row's name fits the sentence. Zero means not at all.
    static func score(_ itemName: String, words: [String]) -> Int {
        var tokens = Set<String>()
        for token in itemName.lowercased().split(whereSeparator: { $0 == "/" || $0 == " " || $0 == "-" }) {
            var t = String(token)
            if t.count > 3, t.hasSuffix("s") { t = String(t.dropLast()) }
            if t.count >= 3, t != "other" { tokens.insert(t) }
        }
        var total = 0
        for t in tokens {
            if words.contains(where: { $0 == t || $0 == t + "s" || $0 == t + "es" || (t.count >= 5 && $0.hasPrefix(t)) }) {
                total += t.count
            } else if words.contains(where: { close($0, t) }) {
                total += t.count - 1
            }
        }
        return total
    }

    /// The row in a room that a prepared sentence names, if any.
    public static func findItem(_ prepared: String, room r: Int, in report: ConditionReport) -> Int? {
        guard report.rooms.indices.contains(r) else { return nil }
        // The room's own name isn't a row: "bathroom" must not find "bath".
        var rest = " \(prepared) "
        for name in names(of: report.rooms[r].name) { rest = rest.replacingOccurrences(of: " \(name) ", with: " ") }
        let words = rest.split(separator: " ").map(String.init)
        var best: (index: Int, score: Int)?
        for (i, item) in report.rooms[r].items.enumerated() {
            let s = score(item.name, words: words)
            if s >= 3, best == nil || s > best!.score { best = (i, s) }
        }
        return best?.index
    }

    /// What a prepared sentence says about clean, undamaged and working.
    public static func states(_ prepared: String) -> (clean: Tri?, undamaged: Tri?, working: Tri?) {
        var clean: Tri?, undamaged: Tri?, working: Tri?
        if has(#"\b(not clean|unclean|dirty|filthy|stain\w*|grease|greasy|mould\w*|grubby)\b"#, prepared) {
            clean = .no
        } else if has(#"\b(clean|cleaned)\b"#, prepared) {
            clean = .yes
        }
        if has(#"\b(needs?|need(?:s|ed|ing)?|to be|must be|should be|requires?)\s+(?:to\s+be\s+)?(replac\w*|repair\w*|fix\w*)\b"#, prepared)
            || has(#"\b(replac\w*|missing)\b"#, prepared) {
            undamaged = .no
        } else if has(#"\b(undamaged|repaired|fixed|no damage)\b"#, prepared) {
            undamaged = .yes
        } else if has(#"\b(damage\w*|broken|crack\w*|chip\w*|scuff\w*|holes?|dent\w*|torn|scratch\w*|stain\w*)\b"#, prepared) {
            undamaged = .no
        }
        if has(#"\b(not working|doesn't work|doesnt work|does not work|won't work|faulty)\b"#, prepared) {
            working = .no
        } else if has(#"\b(works|working)\b"#, prepared) {
            working = .yes
        }
        return (clean, undamaged, working)
    }

    static func capitalised(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.prefix(1).uppercased() + t.dropFirst()
    }

    /// Rooms whose names are nearest to the words typed, for "Did you mean…".
    public static func nearestRooms(_ prepared: String, in report: ConditionReport, count: Int = 3) -> [String] {
        let words = prepared.split(separator: " ").map(String.init).filter { $0.count >= 3 }
        var scored: [(name: String, d: Int, order: Int)] = []
        for (i, room) in report.rooms.enumerated() {
            var best = 99
            for name in names(of: room.name) {
                for part in name.split(separator: " ") where part.count >= 3 {
                    for w in words { best = min(best, CommandParser.distance(w, String(part))) }
                }
            }
            scored.append((room.name, best, i))
        }
        return scored.sorted { $0.d == $1.d ? $0.order < $1.order : $0.d < $1.d }.prefix(count).map(\.name)
    }

    /// `focusRoom` and `focusItem` are what the user has in front of them: the room that is open or
    /// playing, and the row whose bubble is open. A sentence that names nothing is about those.
    public static func parse(_ raw: String, in report: ConditionReport, focusRoom: Int? = nil, focusItem: Int? = nil) -> ReportCommandOutcome {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .unclear([]) }
        let prepared = prepare(text)
        let startsWithNote = has(#"^(add\s+)?(a\s+)?note\b"#, prepared)

        // What gets written down: the part after a colon, or the sentence without its "note".
        var body: String
        if let colon = text.firstIndex(of: ":"), !text[text.index(after: colon)...].trimmingCharacters(in: .whitespaces).isEmpty {
            body = String(text[text.index(after: colon)...])
        } else {
            body = text.replacingOccurrences(of: #"^\s*(add\s+)?(a\s+)?note\b[,]?\s*(that\s+)?"#, with: "", options: [.regularExpression, .caseInsensitive])
        }
        body = capitalised(body)

        let said = states(prepared)
        let hasColon = text.contains(":")
        let words = prepared.split(separator: " ").count
        // "mark kitchen walls damaged" and "bathroom clean" change the row and write nothing.
        let commandOnly = !hasColon && (has(#"^(mark|set)\b"#, prepared) || (words <= 4 && (said.clean != nil || said.undamaged != nil || said.working != nil)))

        var room = findRoom(prepared, in: report)
        var item: Int?
        // True when the row came from what is open on screen, not from the words typed.
        var viaFocus = false
        if room == nil, let fr = focusRoom, report.rooms.indices.contains(fr), focusItem != nil || !startsWithNote || hasColon {
            if let named = findItem(prepared, room: fr, in: report) {
                room = fr
                item = named
            } else if let fi = focusItem, report.rooms[fr].items.indices.contains(fi) {
                room = fr
                item = fi
                viaFocus = true
            }
        }
        if item != nil {
            // Placed already.
        } else if let r = room {
            item = findItem(prepared, room: r, in: report)
            if item == nil, r == focusRoom, let fi = focusItem, report.rooms[r].items.indices.contains(fi) {
                item = fi
                viaFocus = true
            }
        } else if !startsWithNote || hasColon {
            // No room named: use the row if only one room has it.
            let list = prepared.split(separator: " ").map(String.init)
            var top = 0
            var hits: [(room: Int, item: Int)] = []
            for (r, candidate) in report.rooms.enumerated() {
                for (i, row) in candidate.items.enumerated() {
                    let s = score(row.name, words: list)
                    guard s >= 3 else { continue }
                    if s > top {
                        top = s
                        hits = [(r, i)]
                    } else if s == top {
                        hits.append((r, i))
                    }
                }
            }
            if hits.count == 1 {
                room = hits[0].room
                item = hits[0].item
            } else if hits.count > 1 {
                var names: [String] = []
                for h in hits where !names.contains(report.rooms[h.room].name) { names.append(report.rooms[h.room].name) }
                return .unclear(Array(names.prefix(4)))
            }
        }

        if let r = room, let i = item {
            // A note typed with a row open is written on that row as well as changing its answers.
            let keepWords = viaFocus && !has(#"^(mark|set)\b"#, prepared)
            let working = ConditionReport.asksWorking(report.rooms[r].items[i].name) ? said.working : nil
            return .edit(ReportEdit(room: r, item: i, clean: said.clean, undamaged: said.undamaged, working: working,
                                    comment: (commandOnly && !keepWords) || body.isEmpty ? nil : body))
        }
        if let r = room {
            let name = report.rooms[r].name
            if commandOnly, said.clean != nil || said.undamaged != nil || said.working != nil {
                return .edit(ReportEdit(room: r, clean: said.clean, undamaged: said.undamaged, working: said.working))
            }
            return body.isEmpty ? .unclear([name]) : .edit(ReportEdit(general: "\(name): \(body)"))
        }
        if startsWithNote, !body.isEmpty { return .edit(ReportEdit(general: body)) }
        return .unclear(nearestRooms(prepared, in: report))
    }

    // MARK: Asking the AI when the rules can't place it

    public static func aiPrompt(_ text: String, in report: ConditionReport) -> String {
        let rows = report.rooms.map { "\($0.name): " + $0.items.map(\.name).joined(separator: "; ") }.joined(separator: "\n")
        return """
        A property manager typed this about a rental condition report:
        "\(text)"

        The report's rooms and the rows in each:
        \(rows)

        Reply with JSON only:
        {"room": exact room name or null, "item": exact row name or null, "clean": true|false|null, "undamaged": true|false|null, "working": true|false|null, "comment": "what to write down, or null"}
        Use null for room when it is about the whole property or you can't tell. Use null for item when it is about the whole room. Only set clean, undamaged or working when the text clearly says so.
        """
    }

    /// The change the AI's reply describes. Nil if it couldn't be read.
    public static func edit(fromAI reply: String, original: String, in report: ConditionReport) -> ReportEdit? {
        guard let data = FindingParser.jsonSlice(reply),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func tri(_ v: Any?) -> Tri? { FindingParser.bool(v).map { $0 ? .yes : .no } }
        var comment = (object["comment"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let c = comment, c.isEmpty || c.lowercased() == "null" { comment = nil }
        let clean = tri(object["clean"]), undamaged = tri(object["undamaged"]), working = tri(object["working"])
        guard let roomName = object["room"] as? String, let r = report.roomIndex(named: roomName) else {
            return ReportEdit(general: capitalised(comment ?? original))
        }
        if let itemName = object["item"] as? String, let i = report.itemIndex(named: itemName, inRoom: r) {
            guard clean != nil || undamaged != nil || working != nil || comment != nil else { return nil }
            return ReportEdit(room: r, item: i, clean: clean, undamaged: undamaged, working: working, comment: comment.map(capitalised))
        }
        if clean != nil || undamaged != nil || working != nil {
            return ReportEdit(room: r, clean: clean, undamaged: undamaged, working: working)
        }
        return ReportEdit(general: "\(report.rooms[r].name): \(capitalised(comment ?? original))")
    }
}

extension ConditionReport {
    /// Makes a typed change and returns one line saying what happened. Nil if there was nothing to do.
    @discardableResult
    public mutating func apply(_ edit: ReportEdit) -> String? {
        func set(_ s: inout ItemState) {
            if let v = edit.clean { s.clean = v }
            if let v = edit.undamaged { s.undamaged = v }
            if let v = edit.working { s.working = v }
        }
        if let r = edit.room, rooms.indices.contains(r), let i = edit.item, rooms[r].items.indices.contains(i) {
            var s = rooms[r].items[i].state(phase)
            set(&s)
            if let c = edit.comment, !c.isEmpty {
                s.comment = s.comment.isEmpty ? c : "\(s.comment). \(c)"
            }
            rooms[r].items[i].setState(s, phase)
            setUncertain(false, item: rooms[r].items[i].id)
            let row = rooms[r].items[i].title.replacingOccurrences(of: "/", with: " / ")
            let said = edit.hasState ? ": \(ItemState(clean: edit.clean ?? .unset, undamaged: edit.undamaged ?? .unset, working: edit.working ?? .unset).words)" : ""
            return "\(rooms[r].name) · \(row)\(said)"
        }
        if let r = edit.room, rooms.indices.contains(r), edit.hasState {
            for i in rooms[r].items.indices {
                var s = rooms[r].items[i].state(phase)
                set(&s)
                rooms[r].items[i].setState(s, phase)
            }
            let said = ItemState(clean: edit.clean ?? .unset, undamaged: edit.undamaged ?? .unset, working: edit.working ?? .unset).words
            return "\(rooms[r].name): every row marked \(said)"
        }
        if let note = edit.general, !note.isEmpty {
            additionalComments = additionalComments.isEmpty ? note : "\(additionalComments)\n\(note)"
            return "Added to Additional comments"
        }
        return nil
    }
}

// MARK: - Reading the video later

extension ConditionReport {
    /// `list` in the order of the ids in `order`; a section `order` doesn't have stays after the one
    /// it followed in `list`.
    static func ordered(_ list: [ReportRoom], like order: [UUID]) -> [ReportRoom] {
        let rank = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        var placed = list.filter { rank[$0.id] != nil }.sorted { (rank[$0.id] ?? 0) < (rank[$1.id] ?? 0) }
        for (k, room) in list.enumerated() where rank[room.id] == nil {
            let previous: UUID? = k > 0 ? list[k - 1].id : nil
            let at = previous.flatMap { p in placed.firstIndex { $0.id == p } }.map { $0 + 1 } ?? 0
            placed.insert(room, at: at)
        }
        return placed
    }

    /// Brings the answers from a later reading of the video into the report as it stands now.
    ///
    /// `filled` is `before` after the video was read. `current` is the same report, possibly edited by
    /// hand while that was happening. A row someone has answered or commented on in `current` is never
    /// changed; a row still empty takes what the video gave. Photos, bubbles and the waiting note come
    /// across too.
    /// Sections the reading took off or marked "not filmed", and its order of sections, come across
    /// unless changed by hand meanwhile.
    public static func merging(_ filled: ConditionReport, onto current: ConditionReport, since before: ConditionReport) -> ConditionReport {
        var out = current
        let phase = current.phase
        for r in out.rooms.indices {
            guard let fr = filled.rooms.first(where: { $0.id == out.rooms[r].id }) else { continue }
            let br = before.rooms.first { $0.id == fr.id }
            for i in out.rooms[r].items.indices {
                let item = out.rooms[r].items[i]
                guard let fi = fr.items.first(where: { $0.id == item.id }) else { continue }
                let mine = item.state(phase)
                let placeholder = current.isNotSeenPlaceholder(item)
                let handFilled = !placeholder && (mine.isChecked || !mine.comment.trimmingCharacters(in: .whitespaces).isEmpty)
                let was = br?.items.first { $0.id == item.id }?.state(phase)
                let changedByVideo = was.map { $0 != fi.state(phase) } ?? true
                // A filled row the reading added a problem to (another video) takes it, unless it was
                // changed by hand while the video was being read.
                let added = was.map { $0 == mine && ConditionReport.addsProblem(fi.state(phase), to: $0) } ?? false
                guard !handFilled || added, changedByVideo else { continue }
                out.rooms[r].items[i].setState(fi.state(phase), phase)
                for p in fi.photos where !out.rooms[r].items[i].photos.contains(where: { $0.fileName == p.fileName }) {
                    out.rooms[r].items[i].photos.append(p)
                }
                if filled.uncertainItems?.contains(item.id.uuidString) == true {
                    var list = out.uncertainItems ?? []
                    if !list.contains(item.id.uuidString) { list.append(item.id.uuidString) }
                    out.uncertainItems = list
                }
                if filled.isAIFilled(fi) { out.setAIFilled(true, item: item.id) }
                if filled.isNotTested(fi) { out.setNotTested(true, item: item.id) }
                if filled.isNotInspected(fi) {
                    out.setNotInspected(true, item: item.id)
                } else if placeholder {
                    out.setNotInspected(false, item: item.id)
                }
            }
        }
        // Appliances the reading added or filled in; one changed by hand meanwhile is left as it is.
        if filled.appliances != before.appliances {
            var list = out.applianceList
            for rec in filled.applianceList {
                let was = before.applianceList.first { $0.id == rec.id }
                if let i = list.firstIndex(where: { $0.id == rec.id }) {
                    if list[i] == was { list[i] = rec }
                } else if was == nil {
                    list.append(rec)
                }
            }
            out.appliances = list
        }
        // Rooms the reading found that the report didn't have (a second bathroom, a study), with what
        // it filled in them; one taken off in the meantime stays off.
        let known = Set(before.rooms.map(\.id)).union(current.rooms.map(\.id))
        let names = Set(current.rooms.map { ConditionReport.normalise($0.name) })
        for room in filled.rooms where !known.contains(room.id) && !names.contains(ConditionReport.normalise(room.name)) {
            out.rooms.append(room)
            for item in room.items {
                if filled.isAIFilled(item) { out.setAIFilled(true, item: item.id) }
                if filled.isNotInspected(item) { out.setNotInspected(true, item: item.id) }
                if filled.uncertainItems?.contains(item.id.uuidString) == true {
                    var list = out.uncertainItems ?? []
                    if !list.contains(item.id.uuidString) { list.append(item.id.uuidString) }
                    out.uncertainItems = list
                }
            }
        }
        // Sections the reading took off (copies nothing was filmed in, one whose footage went to the
        // room it shows) go here too, unless changed meanwhile; 1178 Forest Rd printed Lounge Room 2
        // to 5 blank because they came back here.
        let stillThere = Set(filled.rooms.map(\.id))
        out.rooms.removeAll { room in
            guard !stillThere.contains(room.id), let was = before.rooms.first(where: { $0.id == room.id }) else { return false }
            return was == room
        }
        // A section the reading renamed (by what its footage shows, or numbered on in order) takes
        // its new name, unless renamed by hand meanwhile.
        for r in out.rooms.indices {
            guard let fr = filled.rooms.first(where: { $0.id == out.rooms[r].id }),
                  let br = before.rooms.first(where: { $0.id == fr.id }) else { continue }
            if fr.name != br.name, out.rooms[r].name == br.name {
                out.rooms[r].name = fr.name
                out.rooms[r].areaKey = fr.areaKey
            }
        }
        // Areas the reading found were never filmed are the one "not filmed" line here too.
        for room in out.rooms where stillThere.contains(room.id) {
            let key = room.id.uuidString
            let now = filled.edgeData.notFilmedRooms?.contains(key) == true
            let was = before.edgeData.notFilmedRooms?.contains(key) == true
            let mine = current.edgeData.notFilmedRooms?.contains(key) == true
            if now != was, mine == was { out.setNotFilmed(now, room: room.id) }
        }
        // The sections in the reading's order (an area it found goes ahead of Security and the outside).
        out.rooms = ConditionReport.ordered(out.rooms, like: filled.rooms.map(\.id))
        // Smoke alarms and meters the video showed, on the Checks card. What was typed meanwhile stays.
        if filled.checks != before.checks, let now = filled.checks {
            var c = out.checkList
            let was = before.checkList
            // An alarm list is untouched when it is as it was (ids aside), or still the one blank line.
            func same(_ a: [SmokeAlarmCheck], _ b: [SmokeAlarmCheck]) -> Bool {
                a.map { [$0.location, "\($0.present)", "\($0.working)", $0.tested, $0.photo ?? ""] }
                    == b.map { [$0.location, "\($0.present)", "\($0.working)", $0.tested, $0.photo ?? ""] }
            }
            let blank = c.alarms.allSatisfy { $0.location.isEmpty && $0.present == .unset && $0.photo == nil && $0.tested.isEmpty }
            if !c.alarmsNotApplicable, same(c.alarms, was.alarms) || blank { c.alarms = now.alarms }
            if c.water == was.water { c.water = now.water }
            if c.electricity == was.electricity { c.electricity = now.electricity }
            if c.gas == was.gas { c.gas = now.gas }
            out.checks = c
        }
        if out.waterReading.trimmingCharacters(in: .whitespaces).isEmpty, filled.waterReading != before.waterReading {
            out.waterReading = filled.waterReading
        }
        // New bubbles the reading added.
        let had = Set((out.pins ?? []).map(\.id))
        let added = (filled.pins ?? []).filter { !had.contains($0.id) }
        if !added.isEmpty { out.pins = (out.pins ?? []) + added }
        // Where the video is in which room, as the reading sorted it (unless rooms were renamed meanwhile).
        if out.roomSpans == nil || (filled.roomSpans != before.roomSpans && current.roomSpans == before.roomSpans) {
            out.roomSpans = filled.roomSpans ?? out.roomSpans
        }
        if filled.analysis != "none" { out.analysis = filled.analysis }
        out.analysisPending = filled.analysisPending
        // How much of the video has been read so far.
        let read = filled.edgeData
        out.editEdge {
            $0.unreadRooms = read.unreadRooms
            $0.analysedRooms = read.analysedRooms
            $0.totalRooms = read.totalRooms
        }
        // Photos the reading added to a room (taken off since: not put back).
        for r in out.rooms.indices {
            guard let fr = filled.rooms.first(where: { $0.id == out.rooms[r].id }) else { continue }
            let had = Set((before.rooms.first { $0.id == fr.id }?.loosePhotos ?? []).map(\.fileName))
            let have = Set(out.rooms[r].loosePhotos.map(\.fileName))
            out.rooms[r].loosePhotos += fr.loosePhotos.filter { !had.contains($0.fileName) && !have.contains($0.fileName) }
        }
        // A routine report: the notes the AI wrote for its areas, and the front photo for the cover.
        if let fresh = filled.routine {
            var data = out.routineData
            for a in data.areas.indices {
                guard let f = fresh.areas.first(where: { $0.id == data.areas[a].id }), f.autoNote != nil else { continue }
                data.areas[a].autoNote = f.autoNote
            }
            if data.cover == nil { data.cover = fresh.cover }
            if data != out.routineData { out.routine = data }
        }
        return out
    }
}
