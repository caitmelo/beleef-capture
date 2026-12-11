import Foundation

// Matching the names people and models use for rooms to the rooms on a report: "Living room",
// "Formal living" and "Family room" are all the report's "Lounge room"; "Bed 2" is "Bedroom 2".
// Names with no room on the report (a study nook, a toilet, a garage) get a room of their own
// rather than being dropped. Pure Foundation, tested with `swift test`.

public enum RoomMatcher {
    /// Families of room, most particular first ("ensuite bathroom" is an ensuite). Each has the words
    /// that say it, as whole words or phrases.
    static let families: [(key: String, words: [String])] = [
        ("security", ["security", "safety"]),
        ("ensuite", ["ensuite", "en suite", "ensuit"]),
        ("laundry", ["laundry", "utility"]),
        ("kitchen", ["kitchen", "kitchenette", "scullery", "butlers pantry", "pantry"]),
        ("toilet", ["toilet", "wc", "powder", "water closet", "lavatory", "loo"]),
        ("bathroom", ["bathroom", "bath", "shower room", "washroom"]),
        ("bedroom", ["bedroom", "bed", "master", "guest room", "nursery", "bedrm"]),
        ("study", ["study", "office", "nook", "den", "library", "studio"]),
        ("garage", ["garage", "carport", "car port", "workshop"]),
        ("dining", ["dining", "meals"]),
        ("lounge", ["lounge", "living", "family", "sitting", "rumpus", "tv room", "media", "theatre", "theater", "retreat"]),
        ("entrance", ["entrance", "entry", "foyer", "hall", "hallway", "corridor", "vestibule", "passage", "landing", "stairs"]),
        ("outside", ["outside", "outdoor", "outdoors", "exterior", "general", "yard", "garden", "balcony", "patio",
                     "deck", "porch", "pool", "courtyard", "alfresco", "verandah", "veranda", "terrace", "grounds", "front", "backyard"]),
    ]

    /// The report's rooms as offered to the AI when it sorts the stills into rooms: only places the
    /// camera can stand in. "General" and "Security / safety" are sections of the form, not rooms; with
    /// them on the list a hallway with a heater was called "General". Footage outside still comes to
    /// "General" through its own words ("Outside", "Front exterior").
    public static func sortingNames(_ names: [String]) -> [String] {
        names.filter { name in
            ConditionReport.normalise(name) != "general" && family(of: name) != "security"
        }
    }

    /// Lower-case words of a name: letters and digits only.
    static func words(_ name: String) -> [String] {
        name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Which family of room a name says, or nil when it says nothing known.
    public static func family(of name: String) -> String? {
        let ws = words(name)
        guard !ws.isEmpty else { return nil }
        let joined = " " + ws.joined(separator: " ") + " "
        for (key, list) in families {
            for w in list where joined.contains(" " + w + " ") { return key }
        }
        // "Bed2", "Bedroom3": the number stuck to the word.
        for (key, list) in families {
            for w in list where !w.contains(" ") && ws.contains(where: { $0.hasPrefix(w) && $0.dropFirst(w.count).allSatisfy(\.isNumber) && $0.count > w.count }) {
                return key
            }
        }
        return nil
    }

    /// The number in a name ("Bedroom 2" is 2). "Master" and "main" bedrooms are bedroom 1.
    public static func number(in name: String) -> Int? {
        let digits = name.filter(\.isNumber)
        if let n = Int(digits), !digits.isEmpty { return n }
        let ws = words(name)
        if ws.contains("master") || ws.contains("main") || ws.contains("primary") { return 1 }
        let spelled = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
                       "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6]
        for w in ws { if let n = spelled[w] { return n } }
        return nil
    }

    /// The report room a name means, out of `names`. Same name first, then the same kind of room
    /// (with the same number, for bedrooms), then a name that starts the same. Nil when nothing fits.
    public static func index(of name: String, in names: [String]) -> Int? {
        let key = ConditionReport.normalise(name)
        guard !key.isEmpty else { return nil }
        if let i = names.firstIndex(where: { ConditionReport.normalise($0) == key }) { return i }
        if let fam = family(of: name) {
            var same = names.indices.filter { family(of: names[$0]) == fam }
            // An alfresco or pool is never the balcony, nor a balcony the alfresco (1178 Forest Rd:
            // the outdoor kitchen and pool printed as "Balcony").
            if fam == "outside", let kind = ScanSorting.placeKind(of: name), kind == "alfresco" || kind == "balcony" {
                let other = kind == "alfresco" ? "balcony" : "alfresco"
                same = same.filter { ScanSorting.placeKind(of: names[$0]) != other }
                if same.isEmpty { return nil }
                let alike = same.filter { ScanSorting.placeKind(of: names[$0]) == kind }
                if !alike.isEmpty { same = alike }
            }
            // A living room is never the cinema ("Cinema / Media room" says "media"), unless a cinema is asked for.
            if fam == "lounge", ScanSorting.placeKind(of: name) != "cinema" {
                same = same.filter { ScanSorting.placeKind(of: names[$0]) != "cinema" }
            }
            if !same.isEmpty {
                let wanted = number(in: name)
                if fam == "bedroom" {
                    if let wanted = wanted {
                        if let i = same.first(where: { number(in: names[$0]) == wanted }) { return i }
                        // "Bedroom 1" is the report's plain "Bedroom" (the reference numbers from the second).
                        if wanted == 1, let i = same.first(where: { number(in: names[$0]) == nil }) { return i }
                        // "Bedroom 4" on a report with three bedrooms is a room of its own.
                        if wanted > 1, same.contains(where: { number(in: names[$0]) == nil }) { return nil }
                        if same.contains(where: { number(in: names[$0]) != nil }) { return nil }
                    }
                    return same.first
                }
                if let wanted = wanted, let i = same.first(where: { number(in: names[$0]) == wanted }) { return i }
                return same.first
            }
            return nil
        }
        return names.firstIndex { ConditionReport.normalise($0).hasPrefix(key) || key.hasPrefix(ConditionReport.normalise($0)) }
    }

    /// Names that mean nothing about where the camera is.
    static let meaningless: Set<String> = ["", "unknown", "none", "null", "unsure", "unclear", "other", "na", "transition", "doorway", "blurry", "blurred"]

    public static func isMeaningless(_ name: String) -> Bool {
        meaningless.contains(ConditionReport.normalise(name))
    }

    /// The rows a new room of this kind starts with.
    public static func rows(forNew name: String) -> [String] {
        func template(_ n: String) -> [String] {
            ConditionReport.templateRooms.first { $0.0 == n }?.1 ?? ConditionReport.standard
        }
        switch family(of: name) {
        case "entrance": return template("Entrance / hall")
        case "kitchen": return template("Kitchen")
        case "bedroom": return template("Bedroom 1")
        case "ensuite": return template("Ensuite")
        case "bathroom": return template("Bathroom")
        case "laundry": return template("Laundry")
        case "outside": return template("General")
        case "security": return template("Security / safety")
        case "toilet":
            return ["walls/tiles", "floor tiles/floor coverings", "doors/doorway frames", "windows/screens/window safety devices",
                    "ceiling/light fittings", "lights/power points", "toilet/cistern/seat", "toilet roll holder",
                    "wash basin/taps", "heating/exhaust fan/vent", "other"]
        case "garage":
            return ["walls", "garage door/remote", "doors/doorway frames", "windows/screens", "ceiling/light fittings",
                    "lights/power points", "floor/slab", "storage/shelves", "other"]
        default: return template("Lounge room")
        }
    }

    /// A tidy name for a new room: trimmed, first letter capital.
    public static func tidyName(_ name: String) -> String {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "  ", with: " ")
        guard let c = t.first else { return t }
        return String(c).uppercased() + t.dropFirst()
    }
}

extension ConditionReport {
    /// The report room for a name from the video or the analysis, matched by kind as well as name.
    /// On a commercial form the sorter's words are matched by kind of place first: a "kitchen" is
    /// the Kitchenette, a "male toilet" or a "shower" Amenities, an "office" Offices.
    public func matchRoom(named name: String) -> Int? {
        if isCommercial {
            let found = commercialMatch(name)
            if found.decided { return found.index }
        }
        return RoomMatcher.index(of: name, in: rooms.map(\.name))
    }

    /// The report room for a name, adding one when the report has nothing like it (a study nook, a
    /// toilet, a garage), so nothing seen in it is lost. Nil only for names that say nothing.
    @discardableResult
    public mutating func resolveRoom(named name: String) -> Int? {
        if RoomMatcher.isMeaningless(name) { return nil }
        if let i = matchRoom(named: name) { return i }
        // A commercial form: the area its kind is called, with that kind's rows (the stairs, a corridor).
        if isCommercial { return addCommercialArea(for: name) }
        let tidy = RoomMatcher.tidyName(name)
        var room: ReportRoom
        if usesLayout, !isShortPeriodic {
            // A report built from a layout gets the reference rows, with their keys.
            room = ReportRoom(name: tidy, items: ReferenceAreas.items(forName: tidy).map { row in
                var item = ReportItem(name: row.name)
                item.key = row.key
                return item
            })
            room.areaKey = ReportRoom.key(forName: tidy)
        } else {
            let rows = isShortPeriodic ? [ConditionReport.periodicRow] : RoomMatcher.rows(forNew: tidy)
            room = ReportRoom(name: tidy, items: rows.map { ReportItem(name: $0) })
        }
        // With the other rooms, ahead of Security, General and Outside.
        let tail: Set<String> = ["security", "outside"]
        let before = rooms.firstIndex { tail.contains(RoomMatcher.family(of: $0.name) ?? "") } ?? rooms.count
        rooms.insert(room, at: before)
        return before
    }

    /// Every frame's room put into the report's own room names, adding rooms the report lacked.
    /// Frames whose room says nothing take the room before them.
    public mutating func resolveFrameRooms(_ labels: [String]) -> [String] {
        var out: [String] = []
        var last: String?
        for label in labels {
            if let i = resolveRoom(named: label) {
                last = rooms[i].name
                out.append(rooms[i].name)
            } else {
                out.append(last ?? label)
            }
        }
        // Leading frames with nothing known take the first room that was known.
        if let first = out.firstIndex(where: { n in rooms.contains { $0.name == n } }) {
            for k in 0..<first { out[k] = out[first] }
        }
        return out
    }

    /// True when the camera went into this room: it has a stretch of the video, photos or a bubble.
    public func wasFilmed(_ room: ReportRoom) -> Bool {
        let key = ConditionReport.normalise(room.name)
        if (roomSpans ?? []).contains(where: { ConditionReport.normalise($0.room) == key }) { return true }
        if !room.loosePhotos.isEmpty || room.items.contains(where: { !$0.photos.isEmpty }) { return true }
        return pinList.contains { ConditionReport.normalise($0.room) == key }
    }

    /// What a room's header says: "2 to check", "4 left", "All good", "Filmed · 9 to confirm" or
    /// "Not filmed". A room the video went into is never shown as untouched.
    public func roomStatus(_ room: ReportRoom) -> String {
        let bad = room.attentionCount(phase)
        // "Not seen in video" (not inspected) is an answer, not a row left to do.
        let unchecked = room.items.filter { !$0.state(phase).isChecked && !isNotInspected($0) }.count
        if bad > 0 { return "\(bad) to check" }
        if unchecked == 0 { return room.items.isEmpty ? (wasFilmed(room) ? "Filmed" : "Not checked") : "All good" }
        if unchecked == room.items.count {
            if wasFilmed(room) { return "Filmed · \(unchecked) to confirm" }
            return hasVideo ? "Not filmed" : "Not checked"
        }
        return "\(unchecked) left"
    }

    /// Renames a room everywhere it is named: the form, the bubbles, the video's rooms, area notes
    /// and spoken notes. Returns false when the name is empty or the room isn't there.
    @discardableResult
    public mutating func renameRoom(_ id: UUID, to newName: String) -> Bool {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let i = rooms.firstIndex(where: { $0.id == id }) else { return false }
        let old = rooms[i].name
        guard old != name else { return true }
        renamePins(from: old, to: name)
        if var list = areaNotes {
            for k in list.indices where list[k].room == old { list[k].room = name }
            areaNotes = list
        }
        if var list = spokenNotes {
            for k in list.indices where list[k].room == old { list[k].room = name }
            spokenNotes = list
        }
        rooms[i].name = name
        return true
    }
}

// MARK: - Comments that name another room

/// The analysis sometimes writes "Bedroom doorway frame clean" for the hall, or "living area" for
/// the kitchen. A row's comment is about its own room, so other rooms' names are taken out.
public enum CommentScrub {
    /// Room words with the family they belong to. "Entry" and "entrance" are left alone: an entry door
    /// is in every room.
    static let roomWords: [(pattern: String, family: String, head: String)] = [
        ("master bedroom", "bedroom", "bedroom"), ("bedrooms?(?: \\d)?", "bedroom", "bedroom"), ("bed \\d", "bedroom", "bed"),
        ("living (?:area|room|space)", "lounge", "living"), ("lounge(?: room| area)?", "lounge", "lounge"),
        ("family room", "lounge", "family"), ("kitchen(?: area)?", "kitchen", "kitchen"),
        ("dining(?: area| room)?", "dining", "dining"), ("bathroom", "bathroom", "bathroom"), ("ensuite", "ensuite", "ensuite"),
        ("laundry", "laundry", "laundry"), ("hallway", "entrance", "hallway"), ("garage", "garage", "garage"),
        ("study", "study", "study"), ("toilet room", "toilet", "toilet"),
    ]

    /// The comment without other rooms' names. `items` are the room's row names: a word that is part
    /// of a row's name ("toilet/cistern/seat", "garage/carport") is never taken out.
    public static func scrub(_ comment: String, room: String, items: [String] = []) -> String {
        let own = RoomMatcher.family(of: room)
        let itemWords = Set(items.flatMap { RoomMatcher.words($0) })
        var text = comment
        for entry in roomWords where entry.family != own && !itemWords.contains(entry.head) {
            let full = "(?i)\\s*\\b(?:(?:in|of|near|from|to|into|towards|by|at|between|and)\\s+)?(?:the\\s+)?" + entry.pattern + "(?:'s)?\\b"
            text = text.replacingOccurrences(of: full, with: "", options: .regularExpression)
        }
        guard text != comment else { return comment }
        // Tidy what is left: spaces, stray punctuation and a capital at the start.
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\s+([,.;])", with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?i)\\b(and|in|of|near|the)\\s*([,.;]|$)", with: "$2", options: .regularExpression)
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-").union(.whitespaces))
        text = text.replacingOccurrences(of: "^(?i)(and|in|of|the)\\s+", with: "", options: .regularExpression)
        guard let c = text.first else { return "" }
        return String(c).uppercased() + text.dropFirst()
    }
}
