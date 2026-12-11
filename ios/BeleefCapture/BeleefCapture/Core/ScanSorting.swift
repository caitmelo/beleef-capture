import Foundation

// A condition report made from a floor plan scan's video, sorted into areas by what the footage
// shows, with the plan only as a hint. 1178 Forest Rd (11 Dec): the phone lost its place upstairs,
// the plan merged rooms and had no alfresco or pool, and because every still went to the plan room
// the camera stood in, the whole first floor, the laundry, the cinema, the stairs, the butler's pantry
// and the pool were missing, three minutes of video were never used, Bedroom 3's only photo was the
// pool and the alfresco was called "Balcony". Here the picture wins wherever it and the plan disagree,
// where the plan has no room, and where the phone's tracking was lost; the plan's room is kept only
// where both say the same (so sizes and plan links still work). Pure Foundation, tested with
// `swift test`.

public enum ScanSorting {
    /// One still of a scan's video: where the plan put the camera, and what the sorter saw.
    public struct Still: Equatable, Sendable {
        /// Seconds into the video.
        public var time: Double
        /// The report section of the plan room the camera was in (or last in); nil when none.
        public var planRoom: String?
        /// The camera stood inside that room's outline on the plan.
        public var inside: Bool
        /// Where the camera stood on the plan, in plan metres; nil when the phone had no position.
        public var position: Point2?
        /// The level the phone's height put it on, when known.
        public var level: Int?
        /// The sorter's words for the place the still shows; nil when it has no reading.
        public var label: String?
        /// The floor the sorter said the camera was on (0 ground, 1 first), when it could tell.
        public var floor: Int?
        /// What the sorter saw in it that says which room it is (a bath, a stove).
        public var things: [String]

        public init(time: Double, planRoom: String?, inside: Bool, position: Point2? = nil, level: Int? = nil,
                    label: String?, floor: Int? = nil, things: [String] = []) {
            self.time = time
            self.planRoom = planRoom
            self.inside = inside
            self.position = position
            self.level = level
            self.label = label
            self.floor = floor
            self.things = things
        }
    }

    /// Stills in a row (about four seconds) that must show another kind of place than the plan's room
    /// before the picture wins there. Fewer is a glance through a doorway.
    public static let disagreeRun = 3
    /// The camera moving further than this between two stills, faster than `maxSpeed`, is the phone
    /// losing its place (nobody walks four metres in a second).
    public static let jumpMetres = 2.5
    public static let maxSpeed = 2.5
    /// After the phone lost its place, its position is believed again once this many stills in a row
    /// stand inside a plan room that the picture agrees with.
    public static let regainRun = 3
    /// A place the plan never had (the stairs, a butler's pantry, the pool) gets a section of its own
    /// once at least this many stills show it.
    public static let newAreaStills = 3

    /// The section an outdoor kitchen, barbecue area, pool or ground-floor patio goes in.
    public static let alfrescoName = "Alfresco / Pool area"
    public static let balconyName = "Balcony"
    public static let stairsName = "Stairs"
    public static let butlersPantryName = "Butler's Pantry"
    public static let cinemaName = "Cinema / Media room"
    public static let outsideName = "Exterior"

    /// Places that are areas of their own, whatever kind of room they are next to: each with the
    /// words that say it (whole words or phrases), most particular first.
    static let places: [(key: String, words: [String])] = [
        ("alfresco", ["alfresco", "pool", "swimming pool", "pool area", "pool deck", "pool fence", "outdoor kitchen",
                      "outdoor dining", "outdoor living", "outdoor entertaining", "entertaining area", "bbq", "barbecue",
                      "barbeque", "patio", "pergola", "cabana", "deck", "courtyard"]),
        ("balcony", ["balcony", "terrace", "juliet balcony"]),
        ("stairs", ["stairs", "stair", "staircase", "stairway", "stairwell", "landing"]),
        ("butlerspantry", ["butler", "butlers", "butlers pantry", "scullery", "walk in pantry"]),
        ("cinema", ["cinema", "theatre", "theater", "home theatre", "home theater", "media room"]),
    ]

    /// The kind of place a name says, when it is one that is an area of its own: "alfresco",
    /// "balcony", "stairs", "butlerspantry", "cinema", or "outside" for the rest of the outside (the
    /// front, the yard). Nil for an ordinary room ("Kitchen", "Bedroom 2").
    public static func placeKind(of name: String) -> String? {
        let ws = RoomMatcher.words(name)
        guard !ws.isEmpty else { return nil }
        let joined = " " + ws.joined(separator: " ") + " "
        for entry in places {
            for w in entry.words where joined.contains(" " + w + " ") { return entry.key }
        }
        if RoomMatcher.family(of: name) == "outside", ConditionReport.normalise(name) != "general" { return "outside" }
        return nil
    }

    /// True when the plan's room and the sorter's reading can be the same place: the same kind of
    /// area of its own (both the alfresco), or rooms of kinds that can be one room (kitchen and
    /// dining, bathroom and ensuite). A balcony and an alfresco, a kitchen and a butler's pantry, a
    /// lounge and a cinema are not.
    public static func agrees(plan: String, label: String) -> Bool {
        let kp = placeKind(of: plan), kl = placeKind(of: label)
        if kp != nil || kl != nil { return kp == kl }
        return RoomEvidence.compatible(RoomMatcher.family(of: plan), RoomMatcher.family(of: label))
    }

    static func says(_ label: String?) -> Bool {
        guard let l = label else { return false }
        return !RoomMatcher.isMeaningless(l)
    }

    /// Stills taken while the phone had lost its place: from a jump (further than `jumpMetres` faster
    /// than `maxSpeed`) until `regainRun` stills in a row stand inside a plan room the picture agrees
    /// with; and every still with no position at all.
    public static func lostTracking(_ stills: [Still], labels: [String?]) -> [Bool] {
        let n = stills.count
        var out = Array(repeating: false, count: n)
        guard labels.count == n else { return out }
        var lost = false
        var agreeing = 0
        var lastSpot: Point2?
        var lastTime = 0.0
        for i in 0..<n {
            let s = stills[i]
            guard let p = s.position else {
                out[i] = true
                continue
            }
            if let q = lastSpot {
                let d = (p - q).length
                let dt = max(s.time - lastTime, 0.1)
                if d > jumpMetres, d / dt > maxSpeed {
                    lost = true
                    agreeing = 0
                }
            }
            lastSpot = p
            lastTime = s.time
            if lost {
                if let plan = s.planRoom, s.inside, says(labels[i]), let l = labels[i], agrees(plan: plan, label: l) {
                    agreeing += 1
                } else if says(labels[i]) || !s.inside {
                    agreeing = 0
                }
                if agreeing >= regainRun { lost = false }
            }
            out[i] = lost
        }
        return out
    }

    /// Which stills keep the plan's room: the camera stood in a plan room, the phone had its place,
    /// and the picture doesn't show another kind of place for `disagreeRun` stills or more. A still
    /// outside every room's outline keeps the room before only when the picture says the same.
    public static func trusted(_ stills: [Still], labels: [String?]) -> [Bool] {
        let n = stills.count
        guard labels.count == n else { return Array(repeating: false, count: n) }
        let lost = lostTracking(stills, labels: labels)
        var disagree = Array(repeating: false, count: n)
        var agree = Array(repeating: false, count: n)
        for i in 0..<n {
            guard let plan = stills[i].planRoom, says(labels[i]), let l = labels[i] else { continue }
            if agrees(plan: plan, label: l) { agree[i] = true } else { disagree[i] = true }
        }
        // Runs of disagreement; a still with no reading between two that disagree doesn't break one.
        var long = Array(repeating: false, count: n)
        var k = 0
        while k < n {
            guard disagree[k] else {
                k += 1
                continue
            }
            var j = k
            var end = k
            var hits = 0
            while j < n {
                if disagree[j] {
                    hits += 1
                    end = j
                    j += 1
                } else if !says(labels[j]), j + 1 < n, disagree[j + 1] {
                    j += 1
                } else {
                    break
                }
            }
            if hits >= disagreeRun { for i in k...end { long[i] = true } }
            k = end + 1
        }
        return (0..<n).map { i in
            guard stills[i].planRoom != nil, !lost[i], !long[i] else { return false }
            return stills[i].inside || agree[i]
        }
    }
}

extension ConditionReport {
    /// The section a sorter's reading goes in when it is a place of its own: an outdoor kitchen, a
    /// pool or a patio is the "Alfresco / Pool area"; a balcony is the "Balcony" only upstairs (or
    /// when the floor is unknown), on the ground floor it is the alfresco; the stairs, a butler's
    /// pantry and a cinema are their own; the front or the yard is the report's outside section.
    /// Any other reading is returned as it is.
    public func scanAreaName(for label: String, floor: Int?) -> String {
        guard let kind = ScanSorting.placeKind(of: label) else { return label }
        switch kind {
        case "alfresco": return ScanSorting.alfrescoName
        case "balcony": return floor == 0 ? ScanSorting.alfrescoName : ScanSorting.balconyName
        case "stairs": return ScanSorting.stairsName
        case "butlerspantry": return ScanSorting.butlersPantryName
        case "cinema": return ScanSorting.cinemaName
        default:
            return rooms.first { ScanSorting.placeKind(of: $0.name) == "outside" && ConditionReport.normalise($0.name) != "general" }?.name
                ?? ScanSorting.outsideName
        }
    }

    /// A section for a place of its own (see `scanAreaName`), with rows that fit it, ahead of the
    /// Security, General and Outside sections. Returns its index; an existing one of that name is used.
    @discardableResult
    public mutating func addScanArea(named name: String) -> Int {
        let key = ConditionReport.normalise(name)
        if let i = rooms.firstIndex(where: { ConditionReport.normalise($0.name) == key }) { return i }
        let rows: [LayoutItem]
        let areaKey: String
        switch ScanSorting.placeKind(of: name) {
        case "alfresco"?:
            rows = [LayoutItem("floor", "Floor/Paving"), LayoutItem("ceiling", "Ceiling/Awning"), LayoutItem("lights", "Lights/Fixtures"),
                    LayoutItem("powerpoints", "Powerpoints/Fixtures"), LayoutItem("outdoorKitchen", "Outdoor Kitchen/BBQ"),
                    LayoutItem("pool", "Pool/Spa"), LayoutItem("poolFence", "Pool Fence/Gate"), LayoutItem("door", "Door/Doorframe")]
            areaKey = "other-" + key
        case "stairs"?:
            rows = [LayoutItem("treads", "Stair Treads/Nosings"), LayoutItem("balustrade", "Balustrade/Handrail"),
                    LayoutItem("walls", "Walls"), LayoutItem("lights", "Lights/Fixtures"), LayoutItem("windows", "Windows"),
                    LayoutItem("ceiling", "Ceiling")]
            areaKey = "other-" + key
        case "butlerspantry"?:
            rows = [LayoutItem("benchtops", "Benchtops/Tiling"), LayoutItem("cupboards", "Cupboards"), LayoutItem("sink", "Sink/Taps"),
                    LayoutItem("shelving", "Shelving"), LayoutItem("walls", "Walls/Tiles"), LayoutItem("floor", "Floor/Tiles"),
                    LayoutItem("powerpoints", "Powerpoints/Fixtures"), LayoutItem("lights", "Lights/Fixtures"), LayoutItem("ceiling", "Ceiling")]
            areaKey = "other-" + key
        case "cinema"?:
            // A cinema has no robes or blinds to speak of: its carpet, its walls (often dark), its
            // screen and speaker points.
            rows = [LayoutItem("floor", "Floor/Carpet"), LayoutItem("walls", "Walls"), LayoutItem("door", "Door/Doorframe"),
                    LayoutItem("powerpoints", "Powerpoints/Fixtures"), LayoutItem("tvPoints", "TV/Speaker/Data Points"),
                    LayoutItem("lights", "Lights/Fixtures"), LayoutItem("windows", "Windows/Blinds"), LayoutItem("ceiling", "Ceiling")]
            areaKey = "other-" + key
        default:
            rows = ReferenceAreas.items(forName: name)
            areaKey = ReportRoom.key(forName: name)
        }
        var room = ReportRoom(name: name, items: (isShortPeriodic ? [LayoutItem("overall", ConditionReport.periodicRow)] : rows).map { row in
            var item = ReportItem(name: row.name)
            item.key = row.key
            return item
        })
        room.areaKey = areaKey
        let tail: Set<String> = ["security", "outside"]
        let outdoor = ScanSorting.placeKind(of: name).map { ["alfresco", "balcony", "outside"].contains($0) } ?? false
        // An outdoor area goes with the outside; any other ahead of it.
        let before = outdoor
            ? (rooms.firstIndex { ConditionReport.normalise($0.name) == "general" || RoomMatcher.family(of: $0.name) == "security" } ?? rooms.count)
            : (rooms.firstIndex { tail.contains(RoomMatcher.family(of: $0.name) ?? "") } ?? rooms.count)
        rooms.insert(room, at: before)
        return before
    }

    /// The section of each still of a scan's video, in the order filmed, sorted by what the footage
    /// shows with the plan as a hint (see `ScanSorting.trusted`): a still keeps its plan room where the
    /// picture agrees; elsewhere the sorter's reading decides, as for an uploaded video, and a stretch
    /// with no reading is shared between the areas either side (`RoomGaps`). A place the plan never had
    /// gets a section of its own (the upstairs bedrooms, the laundry, the stairs, the alfresco), and
    /// bedrooms and bathrooms beyond the plan's are numbered on. Returns each still's section and
    /// whether it kept its plan room.
    /// `apartment`: a unit's balcony is a balcony whatever floor the footage seems to be on.
    public mutating func sortScanStills(_ stills: [ScanSorting.Still], apartment: Bool = false) -> (areas: [String], trusted: [Bool]) {
        guard !stills.isEmpty else { return ([], []) }
        let commercial = isCommercial
        // Footage that never went upstairs is all on the ground: a "balcony" in it is the alfresco.
        let upstairs = ScanSorting.filmedUpstairs(stills)
        // The sorter's words as sections: the alfresco never the balcony downstairs.
        var labels: [String?] = stills.map { s in
            guard let l = s.label, !RoomMatcher.isMeaningless(l) else { return s.label }
            return commercial ? l : scanAreaName(for: l, floor: s.floor ?? s.level ?? (upstairs ? nil : 0))
        }
        let trust = ScanSorting.trusted(stills, labels: labels)
        // Places of their own seen long enough get a section; a glance at one is no reading at all.
        var created: [String] = []
        if !commercial {
            var counts: [String: Int] = [:]
            for label in labels {
                guard let l = label, ScanSorting.placeKind(of: l) != nil else { continue }
                counts[l, default: 0] += 1
            }
            for i in labels.indices {
                guard let l = labels[i], ScanSorting.placeKind(of: l) != nil else { continue }
                let exists = rooms.contains { ConditionReport.normalise($0.name) == ConditionReport.normalise(l) }
                if exists { continue }
                if (counts[l] ?? 0) >= ScanSorting.newAreaStills {
                    addScanArea(named: l)
                    created.append(l)
                } else {
                    labels[i] = "Unknown"
                }
            }
        }
        // What is in a still of the alfresco (a barbecue's hotplate) says nothing about which room it is.
        let things: [[String]] = stills.indices.map { i in
            guard let l = labels[i], ScanSorting.placeKind(of: l) != nil else { return stills[i].things }
            return []
        }
        let filmed = stills.map { $0.planRoom ?? "Unknown" }
        // The plan's room stands for the stills it agrees with; it gives the room its number too.
        let given: [String?] = stills.indices.map { i in
            if trust[i], let plan = stills[i].planRoom, let l = labels[i], ScanSorting.agrees(plan: plan, label: l) { return plan }
            return labels[i]
        }
        let names = frameRooms(filmed: filmed, chosen: trust, labels: given, things: things, numberOn: true)
        // A still that kept its plan room stays in it; one the picture moved never goes back to it.
        let held = FrameRoomLock.apply(assigned: names, original: filmed, placed: trust,
                                       levels: stills.indices.map { trust[$0] ? stills[$0].level : nil })
        // Each section is named by what its footage shows, and one room filmed in two goes is one
        // section (see `nameByFootage`).
        let locked = commercial ? held : nameByFootage(held, stills: stills, labels: labels, apartment: apartment)
        // A section made for a place that the sorting then folded into its neighbours goes again.
        let used = Set(locked.map(ConditionReport.normalise))
        rooms.removeAll { room in
            created.contains(room.name) && !used.contains(ConditionReport.normalise(room.name)) && !ConditionReport.hasContent(room)
        }
        // A still renamed by its footage no longer keeps its plan room.
        var kept = trust
        for i in kept.indices where kept[i] {
            kept[i] = ConditionReport.normalise(stills[i].planRoom ?? "") == ConditionReport.normalise(locked[i])
        }
        return (locked, kept)
    }

    /// Sections the form was given (from the plan's rooms or the property's remembered layout) that
    /// no footage went into and nothing was recorded on, when they are a second or later one of their
    /// kind ("Lounge Room 2" to "Lounge Room 5" from a plan that cut one living area into five,
    /// "Bathroom 3", "Bedroom 2"). They are taken off rather than printed blank. A first one of its
    /// kind (the only Garage) is left for `markNotFilmed`, the one "Not in this property / not
    /// filmed" line. Returns the sections taken off.
    @discardableResult
    public mutating func dropEmptyCopies(filmed: Set<String>) -> [String] {
        let filmedKeys = Set(filmed.map(ConditionReport.normalise))
        var gone: [String] = []
        var ids = Set<UUID>()
        for room in rooms {
            let key = ConditionReport.normalise(room.name)
            guard !filmedKeys.contains(key), !ConditionReport.hasContent(room), !isNotApplicable(room) else { continue }
            guard let type = AreaType.of(name: room.name), type != .other, type != .exterior,
                  let n = RoomMatcher.number(in: room.name), n >= 2,
                  key.hasPrefix(ConditionReport.normalise(type.baseName)) else { continue }
            gone.append(room.name)
            ids.insert(room.id)
        }
        rooms.removeAll { ids.contains($0.id) }
        return gone
    }
}

extension RoomGaps {
    /// Stretches this long (five seconds) or longer with no reading are sent to the sorter again.
    public static let reSortMin = 4

    /// The stretches of stills, in the order filmed, with no reading from the sorter: each at least
    /// `minLength` long. These are asked again so no part of the video goes unsorted.
    public static func unread(_ read: [Bool], minLength: Int = reSortMin) -> [Range<Int>] {
        var out: [Range<Int>] = []
        var i = 0
        while i < read.count {
            guard !read[i] else {
                i += 1
                continue
            }
            var j = i
            while j < read.count, !read[j] { j += 1 }
            if j - i >= max(1, minLength) { out.append(i..<j) }
            i = j
        }
        return out
    }
}

extension VideoUpload {
    /// When a scan's video started: the file's creation date when it is believable (no later than
    /// the end of the video less its length, and no more than three hours before that), otherwise the
    /// moment the file was last written less the video's length. Photos are stamped from here.
    public static func scanStart(created: Date?, modified: Date?, seconds: Double, now: Date = Date()) -> Date {
        let length = seconds.isFinite ? max(0, seconds) : 0
        let end = modified ?? now
        let fromEnd = end.addingTimeInterval(-length)
        if let c = created, c <= fromEnd.addingTimeInterval(60), c >= fromEnd.addingTimeInterval(-3 * 3600) { return c }
        return fromEnd
    }
}
