import Foundation

// Putting the sorter's words for a place onto the report's areas, and keeping every part of the
// footage in the area it shows. The sorter speaks of a "kitchen", a "male toilet", an "office" or the
// "stairs"; a commercial form has Kitchenette, Amenities, Offices, Open plan. Each is matched to its
// area here (164A Belmore Rd, 11 Dec: a kitchen, toilets, a shower and offices filmed for six minutes
// came out as one "General"). A kind of place the form lacks (the stairs) becomes an area of its own,
// the same kind of area on two floors becomes two areas, and a stretch of video the sorter couldn't
// read is shared between the areas either side of it, never given whole to one. Pure Foundation,
// tested with `swift test`.

/// The areas of a commercial form and the words that say each.
public enum CommercialAreas {
    /// Each kind of commercial area, the area a form has for it, and the words that say it (whole
    /// words or phrases). The longest phrase found wins: "upstairs open office" is open plan, not an
    /// office; "office kitchen" is the kitchenette.
    static let kinds: [(key: String, area: String, words: [String])] = [
        ("reception", "Reception", ["reception", "lobby", "foyer", "entry", "entrance", "waiting", "waiting area", "front entrance",
                                    "front entry", "lift lobby", "reception area"]),
        ("openplan", "Open plan", ["open plan", "openplan", "open office", "open plan office", "open area", "workspace", "work area",
                                   "workstations", "workstation area", "office floor", "office area", "general office", "desk area",
                                   "breakout", "breakout area", "break room", "staff room", "showroom", "warehouse", "retail",
                                   "shop floor", "sales floor"]),
        ("offices", "Offices", ["office", "offices", "private office", "glass office", "study", "consulting room", "consult room",
                                "manager", "managers office", "director", "directors office"]),
        ("meeting", "Meeting rooms", ["meeting", "meeting room", "meeting rooms", "boardroom", "board room", "boardrooms",
                                      "conference", "conference room", "interview room", "training room"]),
        ("kitchenette", "Kitchenette", ["kitchenette", "kitchen", "staff kitchen", "tea room", "tearoom", "tea point", "pantry",
                                        "lunch room", "lunchroom", "kitchen area"]),
        ("amenities", "Amenities", ["amenities", "toilet", "toilets", "wc", "wcs", "bathroom", "bathrooms", "shower", "showers",
                                    "shower room", "washroom", "restroom", "restrooms", "lavatory", "powder room", "ensuite",
                                    "male", "female", "unisex", "accessible toilet", "accessible wc", "disabled toilet", "change room"]),
        ("comms", "Comms room", ["comms", "comms room", "communications", "server", "server room", "data room", "network",
                                 "comms cupboard", "plant", "plant room", "switch room"]),
        ("store", "Store", ["store", "storage", "storeroom", "store room", "storage room", "cupboard", "print", "print room",
                            "printing", "copy room", "utility", "cleaner", "cleaners", "archive", "archives", "stock room", "stockroom"]),
        ("stairs", "Stairs", ["stairs", "stair", "staircase", "stairway", "stairwell", "landing", "steps", "fire stairs", "fire stair"]),
        ("corridor", "Corridor", ["corridor", "hall", "hallway", "passage", "passageway"]),
        ("external", "External / signage", ["external", "exterior", "outside", "outdoor", "outdoors", "shopfront", "shop front",
                                            "street", "streetscape", "facade", "signage", "sign", "awning", "car park", "carpark",
                                            "parking", "car space", "car spaces", "footpath", "front exterior", "loading", "loading dock",
                                            "bin area", "balcony", "terrace", "courtyard", "rooftop", "garage"]),
    ]

    /// Kinds that are ways through the building, not rooms: kept apart from the rooms either side.
    public static let circulation: Set<String> = ["stairs", "corridor"]

    /// The kind of commercial area a name says ("Male toilet" is amenities), or nil.
    public static func kind(of name: String) -> String? {
        let ws = RoomMatcher.words(name)
        guard !ws.isEmpty else { return nil }
        let joined = " " + ws.joined(separator: " ") + " "
        var best: (key: String, length: Int)?
        for entry in kinds {
            for w in entry.words where joined.contains(" " + w + " ") {
                if best == nil || w.count > best!.length { best = (entry.key, w.count) }
            }
        }
        return best?.key
    }

    /// The form's area for a kind ("amenities" is "Amenities").
    public static func area(forKind key: String) -> String? {
        kinds.first { $0.key == key }?.area
    }

    /// The commercial form's area names, normalised, by which a list of names is known to be one.
    static let templateKeys: [String] = ["reception", "openplan", "offices", "meetingrooms", "kitchenette", "amenities",
                                         "commsroom", "externalsignage", "fireandservices"]

    /// True when the names are a commercial form's (at least two of its areas, under any floor).
    public static func looksCommercial(_ names: [String]) -> Bool {
        let keys = Set(names.map(ConditionReport.normalise))
        let hits = templateKeys.filter { t in keys.contains { $0 == t || $0.hasPrefix(t) } }
        return hits.count >= 2
    }

    /// The floor a label or an area name says: 0 for the ground floor ("downstairs"), 1 for the first
    /// ("upstairs", "first floor", "level 1"), and so on. Nil when it says none.
    public static func floor(of name: String) -> Int? {
        let ws = RoomMatcher.words(name)
        guard !ws.isEmpty else { return nil }
        let joined = " " + ws.joined(separator: " ") + " "
        func has(_ phrases: [String]) -> Bool { phrases.contains { joined.contains(" " + $0 + " ") } }
        if has(["third floor", "level 3", "3rd floor", "level three"]) { return 3 }
        if has(["second floor", "level 2", "2nd floor", "level two"]) { return 2 }
        if has(["first floor", "level 1", "1st floor", "level one", "upstairs", "upper floor", "upper level", "mezzanine", "upper"]) { return 1 }
        if has(["ground floor", "ground level", "level 0", "downstairs", "ground", "lower floor", "lower level"]) { return 0 }
        return nil
    }

    /// How a floor is named on the report.
    public static func floorName(_ floor: Int) -> String {
        switch floor {
        case 0: return "Ground floor"
        case 1: return "First floor"
        case 2: return "Second floor"
        case 3: return "Third floor"
        default: return "Level \(floor)"
        }
    }

    /// An area's name on one floor: "Open plan – First floor".
    public static func name(_ area: String, floor: Int) -> String {
        area + " \u{2013} " + floorName(floor)
    }

    /// The area of `names` a sorter's label means, by kind of place (a "kitchen" is the Kitchenette,
    /// a "shower" or "male toilet" Amenities, an "office" Offices, an "upstairs open office" Open plan,
    /// on its own floor when the form has the area on two). Nil when the label is no kind of
    /// commercial area, or the form has no area of its kind.
    public static func index(of label: String, in names: [String]) -> Int? {
        guard let k = kind(of: label) else { return nil }
        let same = names.indices.filter { kind(of: names[$0]) == k }
        guard !same.isEmpty else { return nil }
        if same.count == 1 { return same[0] }
        if let f = floor(of: label), let i = same.first(where: { floor(of: names[$0]) == f }) { return i }
        return same.first { floor(of: names[$0]) == nil } ?? same.first { floor(of: names[$0]) == 0 } ?? same[0]
    }

    /// The rows of a new commercial area of this kind.
    public static func rows(forKind key: String?) -> [String] {
        switch key {
        case "stairs"?:
            return ["walls/partitions", "stair treads/nosings", "balustrade/handrails", "glazing/glass balustrade", "ceiling",
                    "lighting", "floor coverings", "other"]
        case "corridor"?:
            return ["walls/partitions", "doors/hardware/locks", "ceiling tiles/grid", "lighting", "floor coverings",
                    "air-conditioning outlets", "power/data outlets", "other"]
        default:
            let area = key.flatMap(area(forKind:)) ?? ""
            return ConditionReport.commercialTemplateRooms.first { $0.0 == area }?.1 ?? ConditionReport.commercialBase
        }
    }
}

// MARK: - A stretch of video the sorter couldn't read

public enum RoomGaps {
    /// Up to this many stills in a row with no reading (ten seconds: a doorway, a blur) take the area
    /// before them. A longer stretch is shared between the areas either side, half each.
    public static let longGap = 8

    /// Each still's area with the unread ones filled in. `fallback` is used where nothing either
    /// side says (`sorted` false: the AI didn't sort this video, so the room the phone was in stands).
    public static func fill(_ names: [String], fallback: [String], sorted: Bool, longGap: Int = longGap) -> [String] {
        guard fallback.count == names.count else { return names }
        var out = names
        let n = out.count
        var i = 0
        while i < n {
            guard RoomMatcher.isMeaningless(out[i]) else {
                i += 1
                continue
            }
            var j = i
            while j < n, RoomMatcher.isMeaningless(out[j]) { j += 1 }
            let before: String? = i > 0 ? out[i - 1] : nil
            let after: String? = j < n ? out[j] : nil
            let length = j - i
            for k in i..<j {
                var take: String?
                if length > longGap, sorted, let b = before, let a = after {
                    take = (k - i) * 2 < length ? b : a
                } else if let b = before {
                    take = b
                } else if sorted {
                    take = after
                }
                out[k] = take ?? fallback[k]
            }
            i = j
        }
        return out
    }
}

// MARK: - Areas on the report

extension ConditionReport {
    /// The commercial area a sorter's label means, by exact name first, then by kind of place. Nil
    /// for a kind of place the form has no area for (the stairs): it gets an area of its own.
    func commercialMatch(_ name: String) -> (index: Int?, decided: Bool) {
        let names = rooms.map(\.name)
        let key = ConditionReport.normalise(name)
        guard !key.isEmpty else { return (nil, false) }
        if let i = names.firstIndex(where: { ConditionReport.normalise($0) == key }) { return (i, true) }
        if let i = CommercialAreas.index(of: name, in: names) { return (i, true) }
        return (nil, CommercialAreas.kind(of: name) != nil)
    }

    /// A new area on a commercial form, named as the form names its kind ("Stairs", "Offices"), with
    /// that kind's rows, ahead of External / signage, Fire and services and General.
    mutating func addCommercialArea(for label: String) -> Int {
        let kind = CommercialAreas.kind(of: label)
        var name = kind.flatMap(CommercialAreas.area(forKind:)) ?? RoomMatcher.tidyName(label)
        if let f = CommercialAreas.floor(of: label), kind != nil, CommercialAreas.floor(of: name) == nil,
           rooms.contains(where: { CommercialAreas.kind(of: $0.name) == kind }) {
            name = CommercialAreas.name(name, floor: f)
        }
        let key = ConditionReport.normalise(name)
        if let i = rooms.firstIndex(where: { ConditionReport.normalise($0.name) == key }) { return i }
        let room = ReportRoom(name: name, items: CommercialAreas.rows(forKind: kind).map { ReportItem(name: $0) })
        let tail: Set<String> = ["externalsignage", "fireandservices", "general"]
        let before = rooms.firstIndex { tail.contains(ConditionReport.normalise($0.name)) } ?? rooms.count
        rooms.insert(room, at: before)
        return before
    }

    /// The same kind of commercial area filmed on two floors ("Open plan" downstairs and up) becomes
    /// two areas, "Open plan – Ground floor" and "Open plan – First floor", each with its own stills.
    /// A still's floor is what its label says ("upstairs open office"), else counted from the stairs:
    /// each climb or descent (two stills or more of the stairs) changes floor. `names` are the stills'
    /// areas in the order filmed, `labels` the sorter's words for each. Returns the stills' areas.
    public mutating func splitAreasByFloor(_ names: [String], labels: [String?], minStills: Int = 4) -> [String] {
        guard names.count == labels.count, names.count > 1 else { return names }
        struct Run { var name: String; var start: Int; var end: Int; var count: Int { end - start + 1 } }
        var runs: [Run] = []
        for (k, n) in names.enumerated() {
            if let last = runs.last, last.name == n { runs[runs.count - 1].end = k } else { runs.append(Run(name: n, start: k, end: k)) }
        }
        let isStairs = runs.map { CommercialAreas.kind(of: $0.name) == "stairs" }
        let climbs = runs.indices.filter { isStairs[$0] && runs[$0].count >= 2 }
        let said = labels.map { $0.flatMap(CommercialAreas.floor(of:)) }
        guard !climbs.isEmpty || said.contains(where: { $0 != nil }) else { return names }
        var floorOf: [Int?] = Array(repeating: nil, count: runs.count)
        var current = 0
        for (r, run) in runs.enumerated() {
            if isStairs[r] {
                if run.count >= 2 { current = current == 0 ? 1 : 0 }
                continue
            }
            var counts: [Int: Int] = [:]
            for k in run.start...run.end { if let f = said[k] { counts[f, default: 0] += 1 } }
            if let top = counts.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }) {
                current = top.key
                floorOf[r] = top.key
            } else if !climbs.isEmpty {
                floorOf[r] = current
            }
        }
        var out = names
        let areaNames = Array(Set(runs.map(\.name))).sorted()
        for area in areaNames {
            guard CommercialAreas.floor(of: area) == nil, let kind = CommercialAreas.kind(of: area),
                  !CommercialAreas.circulation.contains(kind),
                  let r0 = rooms.firstIndex(where: { $0.name == area }) else { continue }
            let mine = runs.indices.filter { runs[$0].name == area }
            var stills: [Int: Int] = [:]
            for r in mine { if let f = floorOf[r] { stills[f, default: 0] += runs[r].count } }
            let floors = stills.filter { $0.value >= minStills }.keys.sorted()
            guard floors.count >= 2 else { continue }
            // Each visit's floor; a visit with none known (or too few stills there) takes the nearest visit's.
            func nearest(_ r: Int) -> Int {
                if let f = floorOf[r], floors.contains(f) { return f }
                let known = mine.filter { run in
                    guard let f = floorOf[run] else { return false }
                    return floors.contains(f)
                }
                guard let near = known.min(by: { abs($0 - r) < abs($1 - r) }), let f = floorOf[near] else { return floors[0] }
                return f
            }
            let original = rooms[r0]
            renameRoom(original.id, to: CommercialAreas.name(area, floor: floors[0]))
            var at = r0 + 1
            for f in floors.dropFirst() {
                let copy = ReportRoom(name: CommercialAreas.name(area, floor: f), items: original.items.map { item in
                    var row = ReportItem(name: item.name)
                    row.key = item.key
                    return row
                })
                rooms.insert(copy, at: at)
                at += 1
            }
            for r in mine {
                let f = nearest(r)
                for k in runs[r].start...runs[r].end { out[k] = CommercialAreas.name(area, floor: f) }
            }
        }
        return out
    }

    // MARK: Areas the video never went into

    /// Areas of the form left out of the footage: shown once as "Not in this property / not filmed"
    /// and printed as one line, not a table of blank rows, until something is filled in on them.
    public func isNotFilmed(_ room: ReportRoom) -> Bool {
        guard edgeData.notFilmedRooms?.contains(room.id.uuidString) == true else { return false }
        if !room.loosePhotos.isEmpty { return false }
        return !room.items.contains { item in
            let s = item.state(phase)
            return s.isChecked || !s.comment.trimmingCharacters(in: .whitespaces).isEmpty || !item.photos.isEmpty
        }
    }

    public mutating func setNotFilmed(_ on: Bool, room id: UUID) {
        editEdge { $0.notFilmedRooms = ConditionReport.toggled($0.notFilmedRooms, id.uuidString, on: on) }
    }

    /// Words shown and printed for an area the video never went into.
    public static let notFilmedWords = "Not in this property / not filmed"

    /// Marks the form's areas the video never went into, once the footage has been sorted: each area
    /// with no stills, nothing filled in and no photos. Sections of the whole building (General,
    /// Security, Fire and services) are never marked: their rows are answered from anywhere. Returns
    /// the areas marked.
    @discardableResult
    public mutating func markNotFilmed(filmed: Set<String>) -> [String] {
        var marked: [String] = []
        let filmedKeys = Set(filmed.map(ConditionReport.normalise))
        for room in rooms {
            let key = ConditionReport.normalise(room.name)
            if filmedKeys.contains(key) || isNotApplicable(room) { continue }
            if key == "general" || RoomMatcher.family(of: room.name) == "security" || FrameSampling.isBuildingWide(room.name) { continue }
            if !room.loosePhotos.isEmpty { continue }
            let touched = room.items.contains { item in
                let s = item.state(phase)
                return s.isChecked || !s.comment.trimmingCharacters(in: .whitespaces).isEmpty || !item.photos.isEmpty
            }
            if touched { continue }
            setNotFilmed(true, room: room.id)
            marked.append(room.name)
        }
        return marked
    }

    /// Takes off the form, in one go, every area the video never went into that is still empty.
    @discardableResult
    public mutating func removeNotFilmed() -> Int {
        let gone = Set(rooms.filter { isNotFilmed($0) }.map(\.id))
        rooms.removeAll { gone.contains($0.id) }
        editEdge { e in
            let left = (e.notFilmedRooms ?? []).filter { id in !gone.contains { $0.uuidString == id } }
            e.notFilmedRooms = left.isEmpty ? nil : left
        }
        return gone.count
    }

    // MARK: Appliances

    /// The area an appliance goes under on the register: the area of the still it was seen in, as
    /// the stills were sorted. A kitchen appliance read under a section of the whole building
    /// (General, Fire and services) goes to the kitchen when the report has one.
    public func applianceArea(_ sighting: ApplianceSighting, stillAreas: [Int: String]) -> String {
        var area = sighting.room
        if let f = sighting.frameIndex ?? sighting.plateFrames.first, let seen = stillAreas[f], !seen.isEmpty { area = seen }
        let key = ConditionReport.normalise(area)
        let wholeBuilding = key == "general" || FrameSampling.isBuildingWide(area) || area.isEmpty
        let kitchenKinds: Set<ApplianceKind> = [.oven, .cooktop, .rangehood, .dishwasher, .microwave, .garbageDisposal, .fridge]
        if wholeBuilding, kitchenKinds.contains(sighting.kind),
           let k = rooms.first(where: { RoomMatcher.family(of: $0.name) == "kitchen" || CommercialAreas.kind(of: $0.name) == "kitchenette" }) {
            return k.name
        }
        return area
    }
}
