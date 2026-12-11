import Foundation

// The report filling itself from the video: smoke alarms and meters found in it (with a photo and a
// reading when one can be read), the video split into the right rooms by what is in them (a bath is a
// bathroom, a bed a bedroom, a stove a kitchen; two bathrooms are two rooms), and what is named while
// filming going onto its row. Pure Foundation, tested with `swift test`.

// MARK: - Smoke alarms and meters

/// A smoke alarm or meter the AI saw in a still.
public struct SafetySighting: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case smokeAlarm, waterMeter, electricityMeter, gasMeter

        /// From the model's word: "smoke alarm", "water", "electricity meter", "gas".
        public init?(word: String) {
            let t = word.lowercased()
            if t.contains("smoke") || t.contains("alarm") || t.contains("detector") { self = .smokeAlarm; return }
            if t.contains("water") { self = .waterMeter; return }
            if t.contains("electric") || t.contains("power") { self = .electricityMeter; return }
            if t.contains("gas") { self = .gasMeter; return }
            return nil
        }
    }

    public var kind: Kind
    public var room: String
    /// The still that shows it best.
    public var frameIndex: Int?
    /// Where it is, in a few words ("hallway ceiling").
    public var location: String
    /// A meter's reading, only when it could be read clearly.
    public var reading: String?
    public var box: [Double]?
    public var sure: Bool
    /// A smoke alarm's light was seen on.
    public var lightOn: Bool?

    public init(kind: Kind, room: String, frameIndex: Int? = nil, location: String = "", reading: String? = nil,
                box: [Double]? = nil, sure: Bool = true, lightOn: Bool? = nil) {
        self.kind = kind
        self.room = room
        self.frameIndex = frameIndex
        self.location = location
        self.reading = reading
        self.box = box
        self.sure = sure
        self.lightOn = lightOn
    }
}

extension FindingParser {
    /// Smoke alarms and meters in a room's reply:
    /// `"safety": {"smokeAlarms": [{"photo": 3, "location": "hallway ceiling", "box": [...], "sure": true, "lightOn": true}],
    ///             "meters": [{"type": "water", "photo": 5, "reading": "01234.5", "box": [...], "sure": true}]}`.
    public static func safety(from text: String, room: String, photoIndexes: [Int]) -> [SafetySighting] {
        guard let data = jsonSlice(expandCompact(text)), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let safety = object["safety"] as? [String: Any] else { return [] }
        func frame(_ row: [String: Any]) -> Int? {
            let n = (row["photo"] as? NSNumber)?.intValue ?? (row["photo"] as? String).flatMap { Int($0) }
            guard let n, photoIndexes.indices.contains(n - 1) else { return nil }
            return photoIndexes[n - 1]
        }
        func str(_ v: Any?) -> String {
            let s = (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return s.lowercased() == "null" ? "" : s
        }
        var out: [SafetySighting] = []
        for row in safety["smokeAlarms"] as? [[String: Any]] ?? [] {
            out.append(SafetySighting(kind: .smokeAlarm, room: room, frameIndex: frame(row), location: str(row["location"]),
                                      box: box(row["box"]), sure: bool(row["sure"]) != false, lightOn: bool(row["lightOn"])))
        }
        for row in safety["meters"] as? [[String: Any]] ?? [] {
            guard let kind = SafetySighting.Kind(word: str(row["type"])), kind != .smokeAlarm else { continue }
            let raw = (row["reading"] as? NSNumber).map { $0.stringValue } ?? str(row["reading"])
            // A reading is digits (and a point): anything else wasn't read.
            let reading = raw.filter { $0.isNumber || $0 == "." }
            out.append(SafetySighting(kind: kind, room: room, frameIndex: frame(row), location: str(row["location"]),
                                      reading: reading.count >= 2 ? reading : nil, box: box(row["box"]), sure: bool(row["sure"]) != false))
        }
        return out
    }
}

extension ConditionReport {
    /// Fills the Checks card from what the video showed: each smoke alarm (once, however many stills
    /// show it) with its room, where it is and a still of it; each meter's photo, and its reading when
    /// it could be read clearly. Only what nobody has filled in is changed, and "Not applicable" is
    /// never set: that is for the inspector to say. The "smoke alarms" row of the safety section is
    /// answered too. `photo` saves a still and gives its file name; `time` gives a still's moment in
    /// the video, so "From the video" opens there. Returns how many things were filled.
    /// An alarm the AI saw is always Present on the card: when it saw none it was sure of, the ones it
    /// wasn't sure of go on with "(check)" after the place, rather than the card staying blank.
    @discardableResult
    public mutating func applySafety(_ sightings: [SafetySighting], time: ((Int) -> Double?)? = nil, photo: (Int) -> String?) -> Int {
        guard kind != .periodic else { return 0 }
        var c = checkList
        var filled = 0
        var timed = false
        // Smoke alarms: one per room and place.
        let sureAlarms = sightings.filter { $0.kind == .smokeAlarm && $0.sure }
        let unsureOnly = sureAlarms.isEmpty
        let alarms = unsureOnly ? sightings.filter { $0.kind == .smokeAlarm } : sureAlarms
        let blank = c.alarms.allSatisfy { $0.location.isEmpty && $0.present == .unset && $0.photo == nil }
        if !alarms.isEmpty, !c.alarmsNotApplicable, blank || c.alarms.allSatisfy({ $0.fromVideo == true }) {
            var list: [SmokeAlarmCheck] = []
            var seen = Set<String>()
            for a in alarms {
                let room = matchRoom(named: a.room).map { rooms[$0].name } ?? a.room
                let place = a.location.isEmpty ? room : "\(room), \(a.location)"
                let key = ConditionReport.normalise(room) + "|" + ConditionReport.normalise(a.location)
                // The same room with no place given twice is one alarm.
                let roomKey = ConditionReport.normalise(room) + "|"
                guard !seen.contains(key), !(a.location.isEmpty && seen.contains { $0.hasPrefix(roomKey) }) else { continue }
                seen.insert(key)
                var check = SmokeAlarmCheck(location: unsureOnly ? place + " (check)" : place, present: .yes,
                                            working: a.lightOn == true ? .yes : .unset)
                check.photo = a.frameIndex.flatMap(photo)
                check.videoTime = a.frameIndex.flatMap { f in time?(f) }
                check.fromVideo = true
                list.append(check)
            }
            if !list.isEmpty {
                c.alarms = list
                filled += list.count
            }
        }
        // Meters: the photo, and the reading when it was read clearly.
        for kind in [SafetySighting.Kind.waterMeter, .electricityMeter, .gasMeter] {
            let seen = sightings.filter { $0.kind == kind && $0.sure }
            guard let best = seen.first(where: { $0.reading != nil }) ?? seen.first else { continue }
            var meter: MeterCheck
            switch kind {
            case .waterMeter: meter = c.water
            case .electricityMeter: meter = c.electricity
            default: meter = c.gas
            }
            guard !meter.notApplicable else { continue }
            if meter.photo == nil, let f = best.frameIndex, let file = photo(f) {
                meter.photo = file
                filled += 1
            }
            if meter.videoTime == nil, let f = best.frameIndex, let t = time?(f) {
                meter.videoTime = t
                timed = true
            }
            if let reading = best.reading {
                if kind == .waterMeter {
                    if waterReading.trimmingCharacters(in: .whitespaces).isEmpty { waterReading = reading; filled += 1 }
                } else if meter.reading.trimmingCharacters(in: .whitespaces).isEmpty {
                    meter.reading = reading
                    filled += 1
                }
            }
            switch kind {
            case .waterMeter: c.water = meter
            case .electricityMeter: c.electricity = meter
            default: c.gas = meter
            }
        }
        if filled > 0 || timed { checks = c }
        // The safety section's "smoke alarms" row.
        if !alarms.isEmpty, let r = rooms.firstIndex(where: { RoomMatcher.family(of: $0.name) == "security" }),
           let i = rooms[r].items.firstIndex(where: { $0.name.lowercased().contains("smoke") }) {
            let item = rooms[r].items[i]
            var s = item.state(phase)
            if s.clean == .unset && s.undamaged == .unset && s.comment.isEmpty {
                let n = c.alarms.filter { $0.fromVideo == true }.count
                s.clean = .yes
                s.undamaged = .yes
                s.comment = "\(n) smoke alarm\(n == 1 ? "" : "s") seen: " + c.alarms.map(\.location).joined(separator: "; ") + "."
                if c.alarms.allSatisfy({ $0.working == .yes }) { s.working = .yes }
                rooms[r].items[i].setState(s, phase)
                filled += 1
            }
        }
        return filled
    }
}

// MARK: - Rooms by what is in them

/// What a still shows that says which room it is.
public enum RoomEvidence {
    /// Things that settle it: a bath or shower is a bathroom, a bed a bedroom, a stove a kitchen.
    static let strong: [(family: String, words: [String])] = [
        ("bathroom", ["bath", "bathtub", "shower", "vanity"]),
        ("toilet", ["toilet"]),
        ("bedroom", ["bed", "bedhead", "mattress", "cot"]),
        ("kitchen", ["stove", "oven", "cooktop", "stovetop", "rangehood", "range hood", "kitchen sink", "dishwasher"]),
        ("laundry", ["washing machine", "laundry tub", "washing tub", "dryer"]),
        ("garage", ["car", "garage door", "roller door"]),
    ]
    /// Things that only back up what the AI already said: a sofa in a lounge, a table in a dining room.
    static let weak: [(family: String, words: [String])] = [
        ("lounge", ["sofa", "couch", "television", "tv", "armchair"]),
        ("dining", ["dining table", "dining chairs"]),
        ("study", ["desk"]),
    ]

    private static func families(_ things: [String], in table: [(family: String, words: [String])]) -> [String] {
        let list = things.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        var out: [String] = []
        for (family, words) in table where list.contains(where: { t in words.contains { t == $0 || t.hasPrefix($0 + " ") || t.hasSuffix(" " + $0) } }) {
            out.append(family)
        }
        return out
    }

    /// The kind of room the things in a still settle, or nil. A bath or shower makes a toilet a
    /// bathroom; things of two different rooms (a bed seen through to a bath) settle nothing.
    public static func family(of things: [String], label: String? = nil) -> String? {
        var found = families(things, in: strong)
        if found.contains("bathroom") { found.removeAll { $0 == "toilet" } }
        if found.count == 1 { return found[0] }
        if found.isEmpty, let label, let said = RoomMatcher.family(of: label), families(things, in: weak).contains(said) { return said }
        return nil
    }

    /// Two kinds that can be the same room: an ensuite is a bathroom, a bathroom has a toilet,
    /// some laundries are in the bathroom, a kitchen opens onto the dining and living rooms.
    public static func compatible(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return true }
        if a == b { return true }
        let wet: Set<String> = ["bathroom", "ensuite", "toilet", "laundry"]
        if wet.contains(a) && wet.contains(b) { return true }
        let open: Set<String> = ["kitchen", "dining", "lounge"]
        return open.contains(a) && open.contains(b)
    }

    /// A plain name for a kind of room.
    public static func name(of family: String) -> String {
        switch family {
        case "bathroom": return "Bathroom"
        case "ensuite": return "Ensuite"
        case "toilet": return "Toilet"
        case "bedroom": return "Bedroom"
        case "kitchen": return "Kitchen"
        case "laundry": return "Laundry"
        case "garage": return "Garage"
        case "lounge": return "Lounge room"
        case "dining": return "Dining room"
        case "study": return "Study"
        default: return family.prefix(1).uppercased() + family.dropFirst()
        }
    }
}

/// Splitting a walk-through into the report's rooms when the agent didn't pick them.
public enum RoomSplit {
    /// A picked area stands unless this many stills in a row clearly show another kind of room
    /// (the agent tapped "Lounge" once and walked the whole house).
    public static let overrideRun = 3
    /// A picked area also gives way to the AI's own sorting when this many stills in a row (about
    /// five seconds of footage) all say the camera is in another kind of room: the agent tapped
    /// "Lounge room" and walked on into the hall without tapping again.
    public static let labelRun = 4

    /// The kind of room the AI's sorting gave each still (nil for "Unknown" or a name of no kind).
    public static func labelFamilies(_ labels: [String?]) -> [String?] {
        labels.map { label in
            guard let label, !RoomMatcher.isMeaningless(label) else { return nil }
            return RoomMatcher.family(of: label)
        }
    }

    /// Which picked stills are overruled by what they show: runs of at least `run` stills
    /// whose contents settle a kind of room that can't be the picked one.
    public static func overruled(picked: [String], chosen: [Bool], evidence: [String?], run: Int = overrideRun) -> [Bool] {
        let n = picked.count
        var out = Array(repeating: false, count: n)
        var k = 0
        while k < n {
            guard chosen[k], let e = evidence[k], !RoomEvidence.compatible(e, RoomMatcher.family(of: picked[k])) else { k += 1; continue }
            // Stills in a row under the same pick that show that kind of room; one still showing
            // nothing either way between two that do doesn't break the run.
            var hits = [k]
            var j = k + 1
            while j < n, chosen[j], picked[j] == picked[k] {
                if evidence[j] == e {
                    hits.append(j)
                    j += 1
                } else if evidence[j] == nil, j + 1 < n, evidence[j + 1] == e, chosen[j + 1], picked[j + 1] == picked[k] {
                    j += 1
                } else {
                    break
                }
            }
            if hits.count >= run, let a = hits.first, let b = hits.last { for i in a...b { out[i] = true } }
            k = max(j, k + 1)
        }
        return out
    }

    /// Kinds of room the report can have more than one of, and that are told apart by visit.
    static let counted: [[String]] = [["bedroom"], ["bathroom", "ensuite"], ["toilet"]]

    /// The report room for each still, with rooms of a kind there are several of (bedrooms,
    /// bathrooms) told apart by visit: each separate stretch in a bedroom is the next bedroom on the
    /// report, a bathroom next to a bedroom is its ensuite, the next bathroom is "Bathroom 2". A
    /// bedroom left for its ensuite and come back to is still the one bedroom. What was picked by hand
    /// stands. `names` are the stills' rooms already in the report's names (or plain names);
    /// `report` the report's rooms in order. Rooms that run out are numbered on ("Bedroom 4"), unless
    /// `fixed` (a layout was set), when the last one is used again.
    public static func instances(_ names: [String], chosen: [Bool], report: [String], fixed: Bool) -> [String] {
        guard names.count == chosen.count, !names.isEmpty else { return names }
        var out = names
        // Runs of one kind of room.
        struct Run { var family: String?; var start: Int; var end: Int; var chosen: Bool; var name: String }
        var runs: [Run] = []
        for (k, name) in names.enumerated() {
            let fam = RoomMatcher.family(of: name)
            if let last = runs.last, last.name == name, last.chosen == chosen[k] {
                runs[runs.count - 1].end = k
            } else {
                runs.append(Run(family: fam, start: k, end: k, chosen: chosen[k], name: name))
            }
        }
        for group in counted {
            let rooms = report.filter { group.contains(RoomMatcher.family(of: $0) ?? "") }
            guard !rooms.isEmpty || group == ["bedroom"] || group.contains("bathroom") else { continue }
            var used: [String] = runs.filter { $0.chosen && group.contains($0.family ?? "") }.map(\.name)
            var lastRun: Int?
            var assigned: [Int: String] = [:]
            for (r, run) in runs.enumerated() where !run.chosen && group.contains(run.family ?? "") {
                var name: String?
                // Back from an attached room (bedroom → ensuite → bedroom): the same room.
                if let p = lastRun, let prev = assigned[p] {
                    let between = runs[(p + 1)..<r]
                    let attached = between.allSatisfy { b in Self.attached(b.family, to: group) } && between.reduce(0) { $0 + $1.end - $1.start + 1 } <= 8
                    if attached && !between.isEmpty { name = prev }
                }
                if name == nil, group.contains("bathroom") {
                    let saidEnsuite = run.family == "ensuite"
                    let before = r > 0 && runs[r - 1].family == "bedroom"
                    let after = r + 1 < runs.count && runs[r + 1].family == "bedroom"
                    let plainLeft = rooms.contains { RoomMatcher.family(of: $0) == "bathroom" && !used.contains($0) }
                    // Off a bedroom and back to it, or next to one when the plain bathrooms are taken: the ensuite.
                    let ensuite = saidEnsuite || (before && after) || ((before || after) && !plainLeft)
                    if ensuite, let e = rooms.first(where: { RoomMatcher.family(of: $0) == "ensuite" && !used.contains($0) }) {
                        name = e
                    } else if saidEnsuite, !fixed {
                        // An ensuite the report doesn't have (upstairs, off a bedroom the plan missed) is one of its own.
                        var candidate = "Ensuite"
                        var k = 2
                        while used.contains(candidate) || report.contains(candidate) {
                            candidate = "Ensuite \(k)"
                            k += 1
                        }
                        name = candidate
                    } else {
                        name = rooms.first { RoomMatcher.family(of: $0) == "bathroom" && !used.contains($0) }
                            ?? rooms.first { !used.contains($0) }
                    }
                } else if name == nil {
                    name = rooms.first { !used.contains($0) }
                }
                if name == nil {
                    if fixed || rooms.isEmpty {
                        name = rooms.isEmpty ? run.name : (assigned[lastRun ?? -1] ?? rooms.last)
                    } else {
                        let base = RoomEvidence.name(of: group[0])
                        var n = rooms.count + 1
                        while used.contains("\(base) \(n)") || report.contains("\(base) \(n)") { n += 1 }
                        name = "\(base) \(n)"
                    }
                }
                let chosenName = name ?? run.name
                if !used.contains(chosenName) { used.append(chosenName) }
                assigned[r] = chosenName
                lastRun = r
                for k in run.start...run.end { out[k] = chosenName }
            }
        }
        return out
    }

    /// Rooms that open off a room of this kind: going into one and back is not a new visit.
    static func attached(_ family: String?, to group: [String]) -> Bool {
        guard let family else { return true }
        if group == ["bedroom"] { return ["ensuite", "bathroom", "toilet"].contains(family) }
        if group.contains("bathroom") { return family == "bedroom" }
        return false
    }
}

// MARK: - Naming things while filming

/// What is named while filming: the main thing in view, from the phone's own classifier at once and
/// from the live AI check when it answers.
public enum LiveNaming {
    /// The phone's classifier labels (Vision's identifiers) that name a thing on the form.
    static let classifier: [(id: String, item: String)] = [
        ("stove", "Oven"), ("oven", "Oven"), ("microwave", "Microwave"), ("refrigerator", "Fridge space"),
        ("dishwasher", "Dishwasher"), ("sink", "Sink"), ("toilet", "Toilet"), ("bathtub", "Bath"), ("shower", "Shower"),
        ("bed", "Bed"), ("window_shade", "Blinds"), ("blind", "Blinds"), ("curtain", "Curtains"), ("window", "Window"),
        ("door", "Door"), ("chandelier", "Lights"), ("lamp", "Lights"), ("light", "Lights"), ("rug", "Floor coverings"),
        ("carpet", "Floor coverings"), ("tile", "Tiles"), ("mirror", "Mirror"), ("cabinet", "Cupboards"), ("cupboard", "Cupboards"),
        ("washing_machine", "Washing machine"), ("washer", "Washing machine"), ("fan", "Fan"), ("air_conditioner", "Air conditioner"),
        ("smoke_detector", "Smoke alarm"), ("staircase", "Stairs"), ("wardrobe", "Wardrobe"),
    ]

    /// The thing a classifier label names, or nil. Labels are tried in the order given (most likely first).
    public static func item(forClassifierLabels labels: [String]) -> String? {
        for label in labels {
            let id = label.lowercased()
            if let hit = classifier.first(where: { id == $0.id || id.hasPrefix($0.id + "_") || id.hasSuffix("_" + $0.id) }) { return hit.item }
        }
        return nil
    }

    /// The form's row for a thing named while filming ("oven" is "Oven" or "oven/griller"), or nil.
    public static func row(for thing: String, in items: [String]) -> String? {
        let t = ConditionReport.normalise(thing)
        guard t.count >= 3 else { return nil }
        for item in items {
            let parts = LabelSanity.parts(of: item).map(ConditionReport.normalise)
            if parts.contains(where: { $0 == t || $0 == t + "s" || t == $0 + "s" }) { return item }
        }
        return items.first { item in LabelSanity.parts(of: item).map(ConditionReport.normalise).contains { $0.hasPrefix(t) || t.hasPrefix($0) && $0.count >= 4 } }
    }
}

/// One thing the live check named while filming.
public struct LiveSighting: Equatable, Sendable {
    /// Seconds into the video.
    public var time: Double
    public var item: String
    public var clean: Bool?
    public var undamaged: Bool?
    public var box: [Double]?
    public var sure: Bool
    /// The still kept nearest that moment.
    public var frameIndex: Int?

    public init(time: Double, item: String, clean: Bool? = nil, undamaged: Bool? = nil, box: [Double]? = nil, sure: Bool = true, frameIndex: Int? = nil) {
        self.time = time
        self.item = item
        self.clean = clean
        self.undamaged = undamaged
        self.box = box
        self.sure = sure
        self.frameIndex = frameIndex
    }
}

extension FindingParser {
    /// The live check's answer about the main thing in view:
    /// `{"item": "oven", "itemBox": [...], "clean": true, "undamaged": true, "sure": true}`. Nil when it named nothing.
    public static func liveItem(from text: String, time: Double) -> LiveSighting? {
        guard let data = jsonSlice(text), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = (object["item"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, raw.lowercased() != "null", raw.lowercased() != "none" else { return nil }
        return LiveSighting(time: time, item: raw, clean: bool(object["clean"]), undamaged: bool(object["undamaged"]),
                            box: box(object["itemBox"]), sure: bool(object["sure"]) == true)
    }
}

extension FindingParser {
    /// A meter reading in the live check's answer: `"reading": "01234.5"`, digits only. Nil when none.
    public static func liveReading(from text: String) -> String? {
        guard let data = jsonSlice(text), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let raw = (object["reading"] as? NSNumber).map { $0.stringValue } ?? (object["reading"] as? String) ?? ""
        let digits = raw.filter { $0.isNumber || $0 == "." }
        return digits.count >= 2 ? digits : nil
    }
}

extension ConditionReport {
    /// What was named while filming, as findings for the rows still blank: the room the video was in
    /// at that moment, the row the thing names, and only what the live check was sure of. The whole
    /// video's reading comes first; these fill what it left.
    public func liveFindings(_ sightings: [LiveSighting]) -> [InspectionFinding] {
        var out: [InspectionFinding] = []
        var done = Set<String>()
        for s in sightings where s.sure && (s.clean != nil || s.undamaged != nil) {
            guard let roomName = room(at: s.time), let r = roomIndex(named: roomName),
                  let row = LiveNaming.row(for: s.item, in: rooms[r].items.map(\.name)) else { continue }
            let key = rooms[r].name + "|" + row
            guard !done.contains(key) else { continue }
            done.insert(key)
            var f = InspectionFinding(room: rooms[r].name, item: row, clean: s.clean, undamaged: s.undamaged, frameIndex: s.frameIndex)
            f.photoCheck = LabelVerdict.unsure.rawValue
            if let b = s.box, let frame = s.frameIndex {
                f.itemBoxes = [FrameBox(frame: frame, box: b, sure: true)]
                f.box = b
            }
            // The still kept is a moment off the picture the live check saw: its name isn't shown until kept.
            out.append(f)
        }
        return out
    }
}

/// When the live checks run while filming.
public enum LiveCuePolicy {
    /// On unless the phone is hot: off at serious and critical, as the scan's heat ladder does.
    public static func allowed(_ level: HeatLevel) -> Bool { level < .serious }
}
