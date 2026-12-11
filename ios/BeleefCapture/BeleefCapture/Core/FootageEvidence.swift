import Foundation

// A report made from a scan's video says only what the footage shows. 1178 Forest Rd, made again
// on 11 Dec: the video covered only the ground floor, yet the report had a "Bedroom" that was the
// family room (a sofa and the pool through the windows), a "Bedroom 2" that was the dining room's
// fireplace wall and a "Bedroom 3" that was the empty cinema beside the garage, all named from the
// plan; the pool bathroom, the WC and the alfresco each printed twice ("Bathroom 2", "Toilet 2",
// "Balcony"); Lounge Room 2-5 and Bathroom 3 printed blank; the shed, letterbox, driveway, lawns and
// clothes line were ticked Y with no photo; ovens nobody turned on printed "Working: N"; and a
// person stood in the pool photos. Pure Foundation, tested with `swift test`.

extension ScanSorting {
    /// Two sections of one kind whose footage is interleaved, or that follow one another this close
    /// with nothing filmed between them, are one room filmed in two goes.
    public static let sameRoomGap = 20.0
    /// A living area whose footage was under another room's name, when the lounge has footage of its own.
    public static let familyRoomName = "Family Room"

    /// Things in a still that make a room a bedroom: the sorter is given the plan's bedrooms by name,
    /// so its word alone doesn't make an empty room one.
    static let bedroomThings: Set<String> = ["bed", "bedhead", "mattress", "cot", "wardrobe", "robe", "built-in robe",
                                             "built in robe", "walk-in robe", "walk in robe"]

    static func showsBedroom(_ things: [String]) -> Bool {
        things.contains { thing in
            let w = thing.lowercased().trimmingCharacters(in: .whitespaces)
            return bedroomThings.contains(w) || w.hasSuffix(" bed") || w.hasSuffix(" robe") || w.hasSuffix(" wardrobe")
        }
    }

    /// The kind of a section, for telling two of one kind apart: a place of its own ("alfresco",
    /// "cinema") or the family of room ("bathroom"). Nil for a name of no kind.
    static func kindKey(_ name: String) -> String? {
        if ConditionReport.normalise(name) == "general" { return nil }
        return placeKind(of: name) ?? RoomMatcher.family(of: name)
    }

    /// For each still: the sorter put the camera upstairs there or within 8 stills of it. The phone's
    /// own level is not used: it is what goes wrong when the phone loses its place.
    public static func sorterUpstairs(_ stills: [Still]) -> [Bool] {
        stills.indices.map { i in
            let lo = max(0, i - 8), hi = min(stills.count - 1, i + 8)
            let near = (lo...hi).filter { stills[$0].floor != nil }.min { abs($0 - i) < abs($1 - i) }
            return near.map { (stills[$0].floor ?? 0) >= 1 } ?? false
        }
    }

    /// The sorter's reading names the section itself ("Kitchen" in the Kitchen).
    static func agreesExactly(section: String, label: String) -> Bool {
        ConditionReport.normalise(section) == ConditionReport.normalise(label)
    }

    /// True when the footage went upstairs: the sorter or the phone put a still on a floor above the ground.
    public static func filmedUpstairs(_ stills: [Still]) -> Bool {
        stills.contains { ($0.floor ?? 0) >= 1 || ($0.level ?? 0) >= 1 }
    }

    /// Stills of other sections (a glance through a doorway, a step onto the landing) that may come
    /// between two pieces of one room filmed in two goes.
    public static let glanceStills = 3
    /// Two pieces of one room: where the camera stood in each is this close (plan metres, middle to middle).
    public static let sameRoomMetres = 3.0

    /// True when sections `a` and `b` of `areas` (one a still, in the order filmed) are one room:
    /// one's footage falls between the other's first and last still; or one follows the other at
    /// most `sameRoomGap` seconds later with at most `glanceStills` stills of anything else between,
    /// and (when the phone knew where it was) the camera stood in the same place for both, within
    /// `sameRoomMetres`. The broken plan of 1178 Forest Rd cut one bedroom into Bedroom 9, 10 and 11.
    public static func sameRoom(_ a: String, _ b: String, areas: [String], times: [Double], positions: [Point2?]? = nil) -> Bool {
        guard areas.count == times.count else { return false }
        let ia = areas.indices.filter { areas[$0] == a }, ib = areas.indices.filter { areas[$0] == b }
        guard let a0 = ia.first, let a1 = ia.last, let b0 = ib.first, let b1 = ib.last else { return false }
        if b0 < a1 && a0 < b1 { return true }
        let firstEnd = a1 < b0 ? a1 : b1
        let secondStart = a1 < b0 ? b0 : a0
        guard firstEnd < secondStart else { return true }
        guard times[secondStart] - times[firstEnd] <= sameRoomGap else { return false }
        let others = areas[(firstEnd + 1)..<secondStart].filter { $0 != a && $0 != b }.count
        if others == 0 { return true }
        guard others <= glanceStills else { return false }
        guard let spots = positions, spots.count == areas.count else { return true }
        func middle(_ list: [Int]) -> Point2? {
            let ps = list.compactMap { spots[$0] }
            guard !ps.isEmpty else { return nil }
            return Point2(ps.map(\.x).reduce(0, +) / Double(ps.count), ps.map(\.y).reduce(0, +) / Double(ps.count))
        }
        guard let ma = middle(ia), let mb = middle(ib) else { return true }
        return (ma - mb).length <= sameRoomMetres
    }

    /// Which of two sections that are one room keeps its name: the plain or lower-numbered one
    /// ("Bathroom" over "Bathroom 2"), then the one with more footage.
    static func survivor(_ a: String, _ b: String, areas: [String]) -> String {
        let na = RoomMatcher.number(in: a) ?? 1, nb = RoomMatcher.number(in: b) ?? 1
        if na != nb { return na < nb ? a : b }
        let ca = areas.filter { $0 == a }.count, cb = areas.filter { $0 == b }.count
        return cb > ca ? b : a
    }
}

extension ConditionReport {
    /// The sections of a scan's stills (one a still, in the order filmed) named by what the footage
    /// shows, not by the plan or the remembered layout:
    /// - footage that never went upstairs has no balcony: a balcony section is the alfresco, and an
    ///   empty "Balcony" from the plan goes;
    /// - a section most of whose read stills show another kind of room (3 or more) takes that room's
    ///   name (more than half of the stills read): the family room under "Bedroom" is the "Family Room" (or the lounge, when the lounge
    ///   has no footage of its own), the dining room's fireplace wall under "Bedroom 2" goes into
    ///   the dining room, the cinema under "Bedroom 3" is the "Cinema / Media room". A bedroom's name
    ///   stands only where a still shows a bed or a robe: the sorter was given the plan's bedrooms by
    ///   name, so its "Bedroom 3" for an empty room says nothing. A section is never renamed after
    ///   the hall or stairs it was seen from;
    /// - two sections of one kind that are one room filmed in two goes (see `ScanSorting.sameRoom`)
    ///   are one section, with everything on either.
    /// `labels` are the sorter's readings as section names (nil or "Unknown" where it had none).
    /// Sections left with no footage are left for `dropEmptyCopies` and `markNotFilmed`.
    public mutating func nameByFootage(_ areas: [String], stills: [ScanSorting.Still], labels: [String?],
                                       apartment: Bool = false) -> [String] {
        guard !isCommercial, !areas.isEmpty, areas.count == stills.count, labels.count == stills.count else { return areas }
        var out = areas
        var labels = labels
        if !apartment {
            // Outdoors on the ground is the alfresco: a balcony section (or reading) stands only where
            // the sorter put the camera upstairs, at that still or close by.
            let up = ScanSorting.sorterUpstairs(stills)
            for i in labels.indices where !up[i] {
                if let l = labels[i], ScanSorting.placeKind(of: l) == "balcony" { labels[i] = ScanSorting.alfrescoName }
            }
            let balconies = Set(out.filter { ScanSorting.placeKind(of: $0) == "balcony" })
            var lowered = Set<String>()
            for b in balconies where !out.indices.contains(where: { out[$0] == b && up[$0] }) { lowered.insert(b) }
            if !lowered.isEmpty {
                let at = addScanArea(named: ScanSorting.alfrescoName)
                let name = rooms[at].name
                for b in lowered { moveSectionContent(from: b, into: name) }
                out = out.map { lowered.contains($0) ? name : $0 }
            }
            if !ScanSorting.filmedUpstairs(stills) {
                rooms.removeAll { ScanSorting.placeKind(of: $0.name) == "balcony" && !ConditionReport.hasContent($0) }
            }
        }
        out = renameUnsupported(out, stills: stills, labels: labels)
        out = toiletsByWhatIsInThem(out, stills: stills)
        out = moveStretches(out, stills: stills, labels: labels)
        out = mergeSameRoom(out, times: stills.map(\.time), positions: stills.map(\.position))
        out = renumberFilmed(out)
        return out
    }

    /// Within a section, a stretch of 3 or more stills in a row (a still with no reading between
    /// doesn't break it) that all show another kind of room goes to that room: the kitchen filmed
    /// while the plan said "Lounge Room" (an open plan the plan didn't split) is the Kitchen, the WC
    /// filmed inside a plan bathroom is the Toilet. Not where the stills show what the section is
    /// (a toilet close-up in a bathroom with a shower in view), never to the hall or stairs, and a
    /// bedroom only with a bed or robe in view.
    mutating func moveStretches(_ areas: [String], stills: [ScanSorting.Still], labels: [String?]) -> [String] {
        var out = areas
        let n = out.count
        var k = 0
        while k < n {
            guard let l = labels[k], ScanSorting.says(l), let kind = ScanSorting.kindKey(l), kind != ScanSorting.kindKey(out[k]),
                  !ScanSorting.agreesExactly(section: out[k], label: l) else {
                k += 1
                continue
            }
            let area = out[k]
            var hits = [k]
            var j = k + 1
            while j < n, out[j] == area {
                if let m = labels[j], ScanSorting.says(m) {
                    guard ScanSorting.kindKey(m) == kind else { break }
                    hits.append(j)
                    j += 1
                } else if j + 1 < n, out[j + 1] == area, let m = labels[j + 1], ScanSorting.says(m), ScanSorting.kindKey(m) == kind {
                    j += 1
                } else {
                    break
                }
            }
            defer { k = max(j, k + 1) }
            guard hits.count >= ScanSorting.newAreaStills, let first = hits.first, let last = hits.last else { continue }
            let fam = RoomMatcher.family(of: l)
            if fam == "entrance" || ScanSorting.placeKind(of: l) == "stairs" { continue }
            if fam == "bedroom", !hits.contains(where: { ScanSorting.showsBedroom(stills[$0].things) }) { continue }
            let own = RoomMatcher.family(of: area)
            if own != nil, hits.contains(where: { RoomEvidence.family(of: stills[$0].things) == own }) { continue }
            // One wet room for another (the WC inside a plan bathroom) only where the stills show it.
            let wet: Set<String> = ["bathroom", "ensuite", "toilet", "laundry"]
            if let o = own, let f = fam, wet.contains(o), wet.contains(f),
               !hits.contains(where: { RoomEvidence.family(of: stills[$0].things) == f }) { continue }
            let target = footageSection(for: l, leaving: area, areas: out, mine: Set(first...last), secondLiving: false)
            guard ConditionReport.normalise(target) != ConditionReport.normalise(area) else { continue }
            for i in first...last { out[i] = target }
        }
        return out
    }

    /// A "bathroom" whose stills show a toilet (twice or more) and never a bath, shower or vanity is
    /// the WC: 1178 Forest Rd's WC printed blank while its footage was under "Bathroom 6".
    mutating func toiletsByWhatIsInThem(_ areas: [String], stills: [ScanSorting.Still]) -> [String] {
        var out = areas
        var order: [String] = []
        for a in areas where !order.contains(a) { order.append(a) }
        let washing: Set<String> = ["bath", "bathtub", "shower", "vanity"]
        for area in order where ["bathroom", "ensuite"].contains(RoomMatcher.family(of: area) ?? "") {
            let mine = out.indices.filter { out[$0] == area }
            guard mine.count >= ScanSorting.newAreaStills else { continue }
            let things = mine.map { stills[$0].things.map { $0.lowercased() } }
            guard !things.contains(where: { list in list.contains { washing.contains($0) } }),
                  things.filter({ $0.contains("toilet") }).count >= 2 else { continue }
            let target = footageSection(for: "Toilet", leaving: area, areas: out, mine: Set(mine), secondLiving: false)
            guard ConditionReport.normalise(target) != ConditionReport.normalise(area) else { continue }
            moveSectionContent(from: area, into: target)
            for i in mine { out[i] = target }
        }
        return out
    }

    /// Bedrooms, bathrooms, ensuites and toilets with footage numbered 1, 2, 3 in the order of their
    /// numbers ("Bedroom 11" beside "Bedroom 8" from a plan cut into pieces is not printed); a copy
    /// with no footage and nothing on it in the way goes. Names that aren't a plain "Bedroom 4"
    /// (a "Master bedroom") are left as they are.
    mutating func renumberFilmed(_ areas: [String]) -> [String] {
        var out = areas
        let filmed = Set(out)
        var renames: [String: String] = [:]
        for type in [AreaType.bedroom, .bathroom, .ensuite, .toilet] {
            let base = ConditionReport.normalise(type.baseName)
            func plain(_ name: String) -> Bool {
                let key = ConditionReport.normalise(name)
                guard key.hasPrefix(base) else { return false }
                let rest = key.dropFirst(base.count)
                return rest.isEmpty || rest.allSatisfy(\.isNumber)
            }
            let mine = rooms.map(\.name).filter { plain($0) && AreaType.of(name: $0) == type }
            let shot = mine.filter { filmed.contains($0) }
            guard !shot.isEmpty else { continue }
            let ordered = shot.sorted { (RoomMatcher.number(in: $0) ?? 1) < (RoomMatcher.number(in: $1) ?? 1) }
            for (k, name) in ordered.enumerated() {
                let wanted = k == 0 ? type.baseName : "\(type.baseName) \(k + 1)"
                if wanted != name { renames[name] = wanted }
            }
        }
        guard !renames.isEmpty else { return out }
        // A copy with no footage and nothing on it gives its name up (it would go anyway); any other
        // room keeps its name, and the room that wanted it is not renamed.
        var settled = false
        while !settled {
            settled = true
            for (old, new) in renames {
                guard let holder = rooms.firstIndex(where: { $0.name == new }), renames[rooms[holder].name] == nil else { continue }
                if !filmed.contains(new), !ConditionReport.hasContent(rooms[holder]) {
                    rooms.remove(at: holder)
                } else {
                    renames[old] = nil
                }
                settled = false
                break
            }
        }
        for i in rooms.indices {
            guard let new = renames[rooms[i].name] else { continue }
            let old = rooms[i].name
            if rooms[i].areaKey == nil || rooms[i].areaKey == ReportRoom.key(forName: old) { rooms[i].areaKey = ReportRoom.key(forName: new) }
            rooms[i].name = new
        }
        out = out.map { renames[$0] ?? $0 }
        return out
    }

    /// See `nameByFootage`: each section whose footage shows another kind of room goes to that room.
    mutating func renameUnsupported(_ areas: [String], stills: [ScanSorting.Still], labels: [String?]) -> [String] {
        var out = areas
        var order: [String] = []
        for a in areas where !order.contains(a) { order.append(a) }
        for area in order {
            let mine = out.indices.filter { out[$0] == area }
            guard !mine.isEmpty, ScanSorting.kindKey(area) != "security" else { continue }
            let proof = mine.contains { ScanSorting.showsBedroom(stills[$0].things) }
            var support = 0
            var votes: [String: Int] = [:]
            var said: [String: String] = [:]
            for i in mine {
                guard let l = labels[i], ScanSorting.says(l) else { continue }
                let fam = RoomMatcher.family(of: l)
                // A bedroom is only a bedroom with a bed or a robe in view.
                if fam == "bedroom", !proof { continue }
                if ScanSorting.agrees(plan: area, label: l) {
                    support += 1
                    continue
                }
                // Never renamed after the hall or the stairs it was seen from.
                if fam == "entrance" || ScanSorting.placeKind(of: l) == "stairs" { continue }
                let key = ScanSorting.kindKey(l) ?? ConditionReport.normalise(l)
                votes[key, default: 0] += 1
                if said[key] == nil { said[key] = l }
            }
            guard let top = votes.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }),
                  top.value >= ScanSorting.newAreaStills, top.value * 2 > support + votes.values.reduce(0, +),
                  let label = said[top.key] else { continue }
            let target = footageSection(for: label, leaving: area, areas: out, mine: Set(mine))
            guard ConditionReport.normalise(target) != ConditionReport.normalise(area) else { continue }
            moveSectionContent(from: area, into: target)
            for i in mine { out[i] = target }
        }
        return out
    }

    /// The section for footage the sorter read as `label`, moved off `area`: a place of its own gets
    /// its section; a room the report has takes it (a second living area is the "Family Room" when
    /// the lounge has footage of its own); otherwise a section of that kind is added.
    mutating func footageSection(for label: String, leaving area: String, areas: [String], mine: Set<Int>,
                                 secondLiving: Bool = true) -> String {
        if ScanSorting.placeKind(of: label) != nil { return rooms[addScanArea(named: scanAreaName(for: label, floor: nil))].name }
        if let m = matchRoom(named: label), ConditionReport.normalise(rooms[m].name) != ConditionReport.normalise(area) {
            let name = rooms[m].name
            let theirs = areas.indices.contains { !mine.contains($0) && areas[$0] == name }
            if secondLiving, RoomMatcher.family(of: label) == "lounge", theirs {
                return rooms[addFootageRoom(named: ScanSorting.familyRoomName, like: .lounge)].name
            }
            return name
        }
        let tidy = RoomMatcher.tidyName(label)
        return rooms[addFootageRoom(named: tidy, like: AreaType.of(name: tidy))].name
    }

    /// A section named for what the footage shows, with the rows of its kind, ahead of Security and
    /// the outside. An existing one of that name is used. Returns its index.
    @discardableResult
    mutating func addFootageRoom(named name: String, like type: AreaType?) -> Int {
        let key = ConditionReport.normalise(name)
        if let i = rooms.firstIndex(where: { ConditionReport.normalise($0.name) == key }) { return i }
        var items: [ReportItem] = []
        if isShortPeriodic {
            items = [ReportItem(name: ConditionReport.periodicRow)]
        } else if usesLayout {
            for row in ReferenceAreas.items(for: type ?? .other) {
                var item = ReportItem(name: row.name)
                item.key = row.key
                items.append(item)
            }
        } else {
            items = RoomMatcher.rows(forNew: type.map { $0.baseName } ?? name).map { ReportItem(name: $0) }
        }
        var room = ReportRoom(name: name, items: items)
        if usesLayout {
            let wanted = ReportRoom.key(forName: name)
            room.areaKey = rooms.contains { $0.stableKey == wanted } ? "other-" + key : wanted
        }
        let tail: Set<String> = ["security", "outside"]
        let before = rooms.firstIndex { tail.contains(RoomMatcher.family(of: $0.name) ?? "") } ?? rooms.count
        rooms.insert(room, at: before)
        return before
    }

    /// See `nameByFootage`: sections of one kind that are one room become one.
    mutating func mergeSameRoom(_ areas: [String], times: [Double], positions: [Point2?]? = nil) -> [String] {
        var out = areas
        var rounds = 0
        var changed = true
        while changed, rounds < 24 {
            changed = false
            rounds += 1
            var order: [String] = []
            for a in out where !order.contains(a) { order.append(a) }
            search: for (x, a) in order.enumerated() {
                guard let kind = ScanSorting.kindKey(a), kind != "security" else { continue }
                for b in order.dropFirst(x + 1) where ScanSorting.kindKey(b) == kind {
                    guard ScanSorting.sameRoom(a, b, areas: out, times: times, positions: positions) else { continue }
                    let keep = ScanSorting.survivor(a, b, areas: out)
                    let gone = keep == a ? b : a
                    moveSectionContent(from: gone, into: keep)
                    out = out.map { $0 == gone ? keep : $0 }
                    // A copy numbered on for the second go, with nothing left on it, goes.
                    if (RoomMatcher.number(in: gone) ?? 1) >= 2 {
                        rooms.removeAll { $0.name == gone && !ConditionReport.hasContent($0) }
                    }
                    changed = true
                    break search
                }
            }
        }
        return out
    }

    /// Everything recorded on section `source` (ticks, comments, photos) goes onto the same rows of
    /// `target`, or among its loose photos where it has no such row; `source` is left empty.
    /// A row already answered on `target` keeps its answer and takes the photos.
    public mutating func moveSectionContent(from source: String, into target: String) {
        guard let s = rooms.firstIndex(where: { $0.name == source }), let t = rooms.firstIndex(where: { $0.name == target }), s != t else { return }
        let from = rooms[s]
        guard ConditionReport.hasContent(from) else { return }
        var loose = from.loosePhotos
        for item in from.items where ConditionReport.hasContent(item) {
            let found = rooms[t].items.firstIndex { $0.stableKey == item.stableKey } ?? itemIndex(named: item.name, inRoom: t)
            guard let j = found else {
                loose += item.photos
                continue
            }
            var dest = rooms[t].items[j]
            if !dest.start.isChecked, dest.start.comment.isEmpty { dest.start = item.start }
            if !dest.end.isChecked, dest.end.comment.isEmpty { dest.end = item.end }
            for p in item.photos where !dest.photos.contains(where: { $0.fileName == p.fileName }) { dest.photos.append(p) }
            rooms[t].items[j] = dest
        }
        for p in loose where !rooms[t].loosePhotos.contains(where: { $0.fileName == p.fileName }) { rooms[t].loosePhotos.append(p) }
        rooms[s].loosePhotos = []
        for i in rooms[s].items.indices {
            rooms[s].items[i].start = ItemState()
            rooms[s].items[i].end = ItemState()
            rooms[s].items[i].photos = []
        }
    }
}

// MARK: - Nothing claimed without a still

extension ConditionReport {
    /// The key of a row for `withdrawUnbackedTicks`: the room and the row's name.
    public static func rowKey(room: String, item: String) -> String {
        normalise(room) + "|" + normalise(item)
    }

    /// A row the video filled in keeps its Y or N only where a still backs it: a photo on the row,
    /// a reading that pointed at a still of the item (`seen`, keys from `rowKey`), or words the
    /// reading wrote about it. Every other row filled in from the video (the room's overall look
    /// copied onto the shed, the letterbox and the clothes line) has its ticks taken off and is
    /// "Not seen in video" (NI): the area was filmed, the item wasn't. Rows answered by hand and N/A
    /// rows are left as they are. Returns how many rows were taken back.
    @discardableResult
    public mutating func withdrawUnbackedTicks(seen: Set<String>) -> Int {
        var n = 0
        for r in rooms.indices {
            guard !isNotApplicable(rooms[r]), !isNotFilmed(rooms[r]) else { continue }
            for i in rooms[r].items.indices {
                let item = rooms[r].items[i]
                guard isAIFilled(item), !isRowNotApplicable(item), !isNotInspected(item) else { continue }
                var s = item.state(phase)
                let ticked = [s.clean, s.undamaged, s.working].contains { $0 == .yes || $0 == .no }
                guard ticked else { continue }
                let words = s.comment.trimmingCharacters(in: .whitespacesAndNewlines)
                let backed = item.photos.contains { $0.phase == phase }
                    || seen.contains(ConditionReport.rowKey(room: rooms[r].name, item: item.name))
                    || (!words.isEmpty && words != ConditionReport.notSeenNote)
                guard !backed else { continue }
                if s.clean != .notApplicable { s.clean = .unset }
                if s.undamaged != .notApplicable { s.undamaged = .unset }
                if s.working != .notApplicable { s.working = .unset }
                if words.isEmpty { s.comment = ConditionReport.notSeenNote }
                rooms[r].items[i].setState(s, phase)
                setNotInspected(true, item: item.id)
                n += 1
            }
        }
        return n
    }

    /// Words that say a thing was seen not to work, as opposed to not being tried.
    static let faultWords = #"\b(not working|doesn't work|does not work|won't (work|turn on|start|light)|will not (work|turn on|start|light)|faulty|fault|broken|inoperable|no power|tripped|blown|fails? to|failed|leak\w*|smok\w*|sparking|missing|damaged|cracked)\b"#
    /// Words that say a thing was not tried.
    static let untriedWords = #"\b(not tested|untested|not turned on|not switched on|not operated|switched off|turned off|is off|was off|not on)\b"#

    /// "Working: N" from the video only where it shows the thing broken or not working (a fault
    /// named in the row's words or among its defects). An oven nobody turned on is "not tested"
    /// (NT), never N; nor is a row whose words say it wasn't tried. Rows answered by hand are left
    /// as they are. Returns how many rows changed to NT.
    @discardableResult
    public mutating func untestedIsNotBroken() -> Int {
        var n = 0
        for r in rooms.indices {
            for i in rooms[r].items.indices {
                let item = rooms[r].items[i]
                guard isAIFilled(item) else { continue }
                var s = item.state(phase)
                guard s.working == .no else { continue }
                let lower = s.comment.lowercased()
                let fault = lower.range(of: ConditionReport.faultWords, options: .regularExpression) != nil
                    || DefectReader.defects(in: s.comment).contains(.notWorking)
                let untried = lower.range(of: ConditionReport.untriedWords, options: .regularExpression) != nil
                guard !fault || untried else { continue }
                s.working = .unset
                rooms[r].items[i].setState(s, phase)
                setNotTested(true, item: item.id)
                n += 1
            }
        }
        return n
    }

    /// A row the video answered Y with a photo of it but no words gets a few plain ones, as the
    /// reference report has words on every row it saw: "Appears clean and undamaged." Rows with a
    /// No have the reading's own words. Rows answered by hand are left alone. Returns how many rows
    /// were given words.
    @discardableResult
    public mutating func fillPlainComments() -> Int {
        var n = 0
        for r in rooms.indices {
            guard !isNotApplicable(rooms[r]), !isNotFilmed(rooms[r]) else { continue }
            for i in rooms[r].items.indices {
                let item = rooms[r].items[i]
                guard isAIFilled(item), !isNotInspected(item), item.photos.contains(where: { $0.phase == phase }) else { continue }
                var s = item.state(phase)
                guard s.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !s.needsAttention else { continue }
                guard let line = ConditionReport.plainComment(clean: s.clean, undamaged: s.undamaged, working: s.working) else { continue }
                s.comment = line
                rooms[r].items[i].setState(s, phase)
                n += 1
            }
        }
        return n
    }

    /// The few words for a row's Y ticks; nil when neither clean nor undamaged was answered Y.
    static func plainComment(clean: Tri, undamaged: Tri, working: Tri) -> String? {
        let works = working == .yes
        switch (clean == .yes, undamaged == .yes) {
        case (true, true): return works ? "Appears clean, undamaged and working." : "Appears clean and undamaged."
        case (true, false): return works ? "Appears clean and working." : "Appears clean."
        case (false, true): return works ? "No visible damage; working." : "No visible damage."
        default: return nil
        }
    }
}

// MARK: - People in the stills

extension FrameQuality {
    /// The measures of each still with the people the sorter saw in it ("person" among its things)
    /// added, so a still with someone in it is used for a row only when no other still will do. The
    /// phone's own face finder misses a swimmer or someone with their back turned.
    public static func withPeople(_ qualities: [Int: FrameQuality], things: [Int: [String]]) -> [Int: FrameQuality] {
        var out = qualities
        for (index, list) in things {
            let people = list.filter { ["person", "people", "man", "woman", "child", "swimmer"].contains($0.lowercased().trimmingCharacters(in: .whitespaces)) }.count
            guard people > 0, var q = out[index] else { continue }
            q.people = max(q.people ?? 0, people)
            out[index] = q
        }
        return out
    }
}
