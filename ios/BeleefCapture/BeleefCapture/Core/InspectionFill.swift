import Foundation

// Filling the report from the walk-through as fully as it can be: the video's clock across pauses,
// how many stills of each room are read, every row of a filmed room answered (or N/A when the home
// doesn't have the thing), a photo for every row and area where a good still exists, and how much
// of the report is filled. Pure Foundation, tested with `swift test`.

// MARK: - Pauses

/// Seconds into the inspection video for each camera frame. Filming can stop and start again (the
/// Pause button, a call, the screen locking); each stretch is a clip joined onto the end of the
/// video, so the clock carries on from the last moment filmed and the gap is never in the video.
public struct FilmingClock: Equatable, Sendable {
    /// Video seconds before the stretch being filmed now.
    public private(set) var offset: Double
    /// The last moment filmed.
    public private(set) var last: Double
    private var start: Double?
    /// One frame at 30 a second: a new stretch starts just after the last frame of the one before.
    public static let frameGap = 1.0 / 30

    public init(offset: Double = 0) {
        self.offset = offset
        self.last = offset
    }

    /// The video moment for a camera time stamp. The first stamp of a stretch is its start.
    public mutating func time(forStamp stamp: Double) -> Double {
        if start == nil { start = stamp }
        let t = offset + max(0, stamp - (start ?? stamp))
        last = max(last, t)
        return t
    }

    /// The stretch has ended. The next one continues from the last moment filmed.
    public mutating func endStretch() {
        guard start != nil else { return }
        offset = last + FilmingClock.frameGap
        last = offset
        start = nil
    }
}

extension ConditionReport {
    /// Each time the camera was in a room: start and end in seconds. A room filmed, left and filmed
    /// again (kitchen, lounge, kitchen) has two visits, both under the same room.
    public func visits(of room: String) -> [(start: Double, end: Double)] {
        let spans = roomSpans ?? []
        var out: [(start: Double, end: Double)] = []
        for (k, span) in spans.enumerated() where span.room == room {
            let end = k + 1 < spans.count ? spans[k + 1].start : max(videoSeconds, span.start)
            out.append((span.start, end))
        }
        return out
    }
}

extension ConditionReport {
    /// The report room of each still, in the order filmed. `filmed` is the room each still was filmed
    /// in, `chosen` whether the agent picked it (a chip, guided filming, the scan's plan), `labels` the
    /// AI's reading of each still, `things` what it saw in it that says which room it is (a bath, a
    /// bed, a stove). Names are put into the report's own first, so "Living room" and "Lounge room"
    /// are one room; short stretches (a glance through a doorway) are smoothed away. What the agent
    /// picked stands, unless several stills in a row clearly show another kind of room (a bath under
    /// "Lounge room"). A room left and come back to keeps its one name: the kitchen, the lounge and the
    /// kitchen again are two visits to "Kitchen", never "Kitchen 2"; but separate bedrooms and
    /// bathrooms are told apart (Bedroom, Bedroom 2; Bathroom, Ensuite or Bathroom 2), matched to the
    /// report's rooms.
    /// `byFloor`: commercial premises filmed without a plan, where the same kind of area on two floors is
    /// two areas (a scan's stills keep the plan's rooms, which already say their floor).
    /// `numberOn`: bedrooms and bathrooms beyond the report's are numbered on ("Bedroom 4") even when
    /// the report was built from a layout (a scan whose plan missed the upstairs rooms).
    public mutating func frameRooms(filmed: [String], chosen: [Bool], labels: [String?], things: [[String]]? = nil,
                                    byFloor: Bool = false, numberOn: Bool = false) -> [String] {
        guard !filmed.isEmpty, chosen.count == filmed.count, labels.count == filmed.count else { return filmed }
        let seen = things.flatMap { $0.count == filmed.count ? $0 : nil } ?? Array(repeating: [], count: filmed.count)
        let evidence: [String?] = filmed.indices.map { RoomEvidence.family(of: seen[$0], label: labels[$0]) }
        // What the stills show (a bath, a bed) overrules a pick after a few stills; the AI's own sorting
        // of the stills (the hall, the dining room) after a few more.
        let byThings = RoomSplit.overruled(picked: filmed, chosen: chosen, evidence: evidence)
        let byLabels = RoomSplit.overruled(picked: filmed, chosen: chosen, evidence: RoomSplit.labelFamilies(labels), run: RoomSplit.labelRun)
        let overruled = filmed.indices.map { byThings[$0] || byLabels[$0] }
        let picked = filmed.indices.map { chosen[$0] && !overruled[$0] }
        // When stills were read (by the AI, or the phone's own guess), a still with no reading (its request
        // failed) is unknown, filled from the stills either side, rather than left in the room the phone
        // guessed last, which held six minutes of 164A Belmore Rd in "General".
        let sortedByAI = labels.contains { $0 != nil }
        var raw: [String] = filmed.indices.map { i in
            if picked[i] { return filmed[i] }
            let said = labels[i] ?? (chosen[i] || sortedByAI ? "Unknown" : filmed[i])
            // What is in the still settles the kind of room: a bath is a bathroom whatever it was called.
            if let e = evidence[i], !RoomEvidence.compatible(e, RoomMatcher.family(of: said)) { return RoomEvidence.name(of: e) }
            return said
        }
        // Unknown readings take the room before them; a long stretch of them is shared between the rooms
        // either side (see `RoomGaps`).
        raw = RoomGaps.fill(raw, fallback: filmed, sorted: sortedByAI)
        raw = raw.map { name in matchRoom(named: name).map { rooms[$0].name } ?? name }
        var smoothed = labels.contains { $0 != nil } ? RoomSegments.smooth(raw) : raw
        for i in filmed.indices where picked[i] { smoothed[i] = filmed[i] }
        if labels.contains(where: { $0 != nil }) || evidence.contains(where: { $0 != nil }) {
            smoothed = RoomSplit.instances(smoothed, chosen: picked, report: rooms.map(\.name), fixed: usesLayout && !numberOn)
            // A second bathroom or a fourth bedroom found this way is a room of its own, not more of the first.
            for name in Set(smoothed) where roomIndex(named: name).map({ ConditionReport.normalise(rooms[$0].name) }) != ConditionReport.normalise(name) {
                guard RoomMatcher.number(in: name) != nil, ["bedroom", "bathroom", "ensuite", "toilet"].contains(RoomMatcher.family(of: name) ?? "") else { continue }
                ensureRoom(named: name, like: name)
            }
        }
        let resolved = resolveFrameRooms(smoothed)
        // A commercial area filmed on two floors is two areas, one a floor.
        return isCommercial && byFloor ? splitAreasByFloor(resolved, labels: labels) : resolved
    }
}

// MARK: - Which stills are read

public enum FrameSampling {
    /// A still is kept this often while filming (and taken from a scan's video).
    public static let keyFrameEvery = 1.25
    /// Two stills closer than this are one moment (a marked still beside a timed one): one is read.
    public static let sameMoment = 1.0
    /// Stills in one request to the AI (requests with more than 20 images have stricter rules). An
    /// area is read in one request of at most this many stills, spread through all of its footage.
    public static let perCall = 20
    /// Stills read for one area at most: two requests, for an area filmed for a long time. The
    /// second request only adds what its stills show beyond the first (see `areaRead`).
    public static let maxPerRoom = 40
    public static let budget = 420
    /// Fewer for each room when there are many, so every room filmed is read in one go.
    public static let minPerRoom = 16
    /// An area with more moments than this (40 s of footage) gets the second, adding request.
    public static let longArea = 32

    /// Stills to read for each room when `rooms` rooms were filmed.
    public static func perRoom(filmedRooms rooms: Int) -> Int {
        max(minPerRoom, min(maxPerRoom, budget / max(1, rooms)))
    }

    /// The stills of one room to read: all of them (a still every `keyFrameEvery` seconds, so the
    /// whole of the room's footage), one per moment, thinned evenly to `cap` when there are more;
    /// marked ones always. `frames` is (index, time, marked) in any order; the result is in the order
    /// filmed. Visits to the room at different times are all read.
    /// `prefer` are stills worth reading beyond an even spread (the phone's own guess of the area
    /// differed from the area picked, so something unusual is in view): after the marked ones, up to
    /// a quarter of `cap` of them are kept before the rest is spread out.
    public static func sample(_ frames: [(index: Int, time: Double, marked: Bool)], minGap: Double = sameMoment, cap: Int,
                              prefer: Set<Int> = []) -> [Int] {
        guard cap > 0 else { return [] }
        let sorted = frames.sorted { $0.time < $1.time }
        var chosen: [(index: Int, time: Double, marked: Bool)] = []
        for f in sorted {
            if f.marked { chosen.append(f); continue }
            if let last = chosen.last, f.time - last.time < minGap - 0.01 { continue }
            chosen.append(f)
        }
        if chosen.count > cap {
            let marked = chosen.filter(\.marked).prefix(cap)
            var keep = Array(marked)
            // A few stills the phone thought looked unusual, spread through the footage too.
            let unusual = chosen.filter { !$0.marked && prefer.contains($0.index) }
            let extra = min(unusual.count, max(0, min(cap / 4, cap - keep.count)))
            if extra > 0 {
                for k in 0..<extra { keep.append(unusual[k * unusual.count / extra]) }
            }
            let kept = Set(keep.map(\.index))
            let rest = chosen.filter { !$0.marked && !kept.contains($0.index) }
            let room = cap - keep.count
            if room > 0, !rest.isEmpty {
                for k in 0..<room {
                    // Spread through the whole of the room's footage, first and last visits included.
                    let i = room == 1 ? rest.count / 2 : Int((Double(k) * Double(rest.count - 1) / Double(room - 1)).rounded())
                    keep.append(rest[min(rest.count - 1, i)])
                }
            }
            var seen = Set<Int>()
            chosen = keep.filter { seen.insert($0.index).inserted }.sorted { $0.time < $1.time }
        }
        return chosen.map(\.index)
    }

    /// The stills of one area to send, and how: `full` goes in one request that answers the whole
    /// form (at most `perCall`, spread through all of the area's footage, marked stills always);
    /// `extra` is empty unless the area was filmed for a long time (more than `longArea` moments),
    /// when up to `cap - perCall` more stills, between those of the first request, go in a second
    /// request that is asked only for what they add (defects and things the first may have missed).
    /// Both are in the order filmed.
    public static func areaRead(_ frames: [(index: Int, time: Double, marked: Bool)], cap: Int, prefer: Set<Int> = [],
                                perCall: Int = perCall, longArea: Int = longArea) -> (full: [Int], extra: [Int]) {
        let one = min(cap, perCall)
        guard one > 0 else { return ([], []) }
        let moments = sample(frames, cap: Int.max / 2)
        if moments.count <= one { return (moments, []) }
        guard moments.count > longArea, cap > one else { return (sample(frames, cap: one, prefer: prefer), []) }
        let both = Set(sample(frames, cap: min(cap, 2 * one), prefer: prefer))
        let picked = frames.filter { both.contains($0.index) }
        // The first request takes every marked still and an even spread of the rest; the second the stills between.
        let full = sample(picked, cap: one, prefer: prefer)
        let inFull = Set(full)
        let order = picked.sorted { $0.time < $1.time }.map(\.index)
        let extra = order.filter { !inFull.contains($0) }
        return (full, Array(extra.prefix(one)))
    }

    /// The list in requests of at most `size`, as even as possible (40 is 14, 13, 13; not 16, 16, 8).
    public static func batches<T>(_ list: [T], size: Int = perCall) -> [[T]] {
        guard !list.isEmpty, size > 0 else { return [] }
        let count = (list.count + size - 1) / size
        var out: [[T]] = []
        var start = 0
        for k in 0..<count {
            let n = list.count / count + (k < list.count % count ? 1 : 0)
            out.append(Array(list[start..<(start + n)]))
            start += n
        }
        return out
    }
}

// MARK: - Every row answered

/// What the AI thought of a room as a whole, and the things on its form the home doesn't have.
public struct RoomImpression: Equatable, Sendable {
    public var clean: Bool?
    public var undamaged: Bool?
    public var comment: String?
    /// Row names (as on the form) for things this room clearly doesn't have: no dishwasher, no pool.
    public var absent: [String]

    public init(clean: Bool? = nil, undamaged: Bool? = nil, comment: String? = nil, absent: [String] = []) {
        self.clean = clean
        self.undamaged = undamaged
        self.comment = comment
        self.absent = absent
    }

    /// Several readings of one room (one per batch of stills) as one. A "No" anywhere stands; a thing
    /// is absent only when no reading saw it.
    public static func merge(_ list: [RoomImpression], seen: Set<String>) -> RoomImpression {
        func combine(_ values: [Bool?]) -> Bool? {
            let given = values.compactMap { $0 }
            if given.contains(false) { return false }
            return given.isEmpty ? nil : true
        }
        let comment = list.compactMap(\.comment).first { !$0.isEmpty }
        var absent: [String] = []
        for a in list.flatMap(\.absent) where !seen.contains(ConditionReport.normalise(a)) && !absent.contains(a) { absent.append(a) }
        return RoomImpression(clean: combine(list.map(\.clean)), undamaged: combine(list.map(\.undamaged)), comment: comment, absent: absent)
    }
}

public enum RowAnswers {
    /// The comment for a row read more than once (see `merge`).
    public static func oneComment(problems: [String], all said: [String]) -> String? {
        guard let first = problems.first else { return said.max { $0.count < $1.count } }
        var parts = [first]
        var kinds = DefectReader.defects(in: first)
        for c in problems.dropFirst() {
            let k = DefectReader.defects(in: c)
            guard !k.isSubset(of: kinds), !parts.contains(where: { ConditionReport.similarClauses($0, c) }) else { continue }
            parts.append(c)
            kinds.formUnion(k)
            if parts.count == 2 { break }
        }
        if parts.count == 1 { return first }
        return parts.map { CommentCleaner.clean($0) }.joined(separator: " ")
    }

    /// Findings from several requests about the same rooms, one per row: a "No" beats a "Yes", a
    /// "Yes" beats no answer, the photo comes from the reading that found the problem, and comments
    /// that say different things are both kept.
    public static func merge(_ findings: [InspectionFinding]) -> [InspectionFinding] {
        var order: [String] = []
        var groups: [String: [InspectionFinding]] = [:]
        for f in findings {
            let key = ConditionReport.normalise(f.room) + "|" + ConditionReport.normalise(f.item)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(f)
        }
        return order.compactMap { key in
            guard let list = groups[key], var out = list.first else { return nil }
            guard list.count > 1 else { return out }
            func combine(_ values: [Bool?]) -> Bool? {
                let given = values.compactMap { $0 }
                if given.contains(false) { return false }
                return given.isEmpty ? nil : true
            }
            out.clean = combine(list.map(\.clean))
            out.undamaged = combine(list.map(\.undamaged))
            out.working = combine(list.map(\.working))
            func flagged(_ f: InspectionFinding) -> Bool { f.clean == false || f.undamaged == false || f.working == false }
            let bad = list.filter(flagged)
            let sure = list.first(where: { $0.frameIndex != nil && $0.uncertain != true })
            let source = bad.first(where: { $0.frameIndex != nil }) ?? sure ?? list.first(where: { $0.frameIndex != nil })
            out.frameIndex = source?.frameIndex
            out.box = source?.box
            // One coherent comment: the reading that names a problem wins, and what another reading
            // said against it ("clean, no cracks") is dropped; a second problem reading is added only
            // when it names a different kind of defect. With no problem, the fullest comment.
            let said = (bad + list.filter { !flagged($0) }).compactMap(\.comment).filter { !$0.isEmpty }
            out.comment = Self.oneComment(problems: bad.compactMap(\.comment).filter { !$0.isEmpty }, all: said)
            // Every defect named and every still that shows the item, from every reading.
            let named = list.compactMap(\.defects)
            if !named.isEmpty { out.defects = Array(Set(named.flatMap { $0 })).sorted() }
            var frames: [Int] = out.frameIndex.map { [$0] } ?? []
            for f in list.flatMap({ $0.frames ?? [] }) where !frames.contains(f) { frames.append(f) }
            out.frames = frames.isEmpty ? nil : frames
            out.lowConfidence = list.allSatisfy { $0.lowConfidence == true } ? true : nil
            out = TickConsistency.settle(out)
            out.uncertain = list.allSatisfy { $0.uncertain == true } ? true : nil
            if out.clean != nil || out.undamaged != nil || out.working != nil { out.uncertain = nil }
            return out
        }
    }
}

extension ConditionReport {
    /// Written on a row of a filmed room that the video didn't show and nothing else could answer.
    public static let notSeenNote = "Not seen in video"

    /// A row the video couldn't answer: "Not seen in video", not inspected, nothing ticked. Footage
    /// filmed later (a second go) may still answer it.
    public func isNotSeenPlaceholder(_ item: ReportItem) -> Bool {
        let s = item.state(phase)
        return !s.isChecked && s.comment == ConditionReport.notSeenNote && isNotInspected(item)
    }

    /// After the video's findings are in: every row of a filmed room that is still blank gets an
    /// answer. A thing the home doesn't have is N/A. A row not seen takes the room's overall
    /// impression when that was clean and undamaged; otherwise it is "Not seen in video" (not
    /// inspected). Working that wasn't seen is left for the inspector ("Not tested" stays off). Rows
    /// someone answered are never changed.
    /// Returns how many rows were filled.
    @discardableResult
    public mutating func completeRows(room name: String, impression: RoomImpression?) -> Int {
        guard let r = roomIndex(named: name), !isNotApplicable(rooms[r]), !isNotVisible(rooms[r]) else { return 0 }
        let absent = Set((impression?.absent ?? []).map(ConditionReport.normalise))
        var filled = 0
        for i in rooms[r].items.indices {
            let item = rooms[r].items[i]
            if isComplete(item) || isRowNotApplicable(item) { continue }
            var s = item.state(phase)
            let blank = s.clean == .unset && s.undamaged == .unset && s.working == .unset
            if blank, absent.contains(ConditionReport.normalise(item.name)) {
                setRowNotApplicable(true, item: item.id)
                filled += 1
                continue
            }
            // Seen but too dark or hidden to judge: it stays a question for the inspector, not "fine".
            if isUncertain(item) {
                if s.comment.isEmpty { s.comment = ConditionReport.notSeenNote }
                rooms[r].items[i].setState(s, phase)
                setNotInspected(true, item: item.id)
                filled += 1
                continue
            }
            let before = s
            // Only a room that looked clean and undamaged throughout speaks for what wasn't seen.
            if impression?.clean == true, impression?.undamaged == true {
                if s.clean == .unset { s.clean = .yes }
                if s.undamaged == .unset { s.undamaged = .yes }
            }
            // Working that wasn't seen is left blank for the inspector: "Not tested" is never switched on by the app.
            if s != before { rooms[r].items[i].setState(s, phase) }
            if s.clean == .unset || s.undamaged == .unset {
                // Nothing to go on: said plainly, so the row isn't read as "fine".
                if s.comment.isEmpty { s.comment = ConditionReport.notSeenNote }
                rooms[r].items[i].setState(s, phase)
                setNotInspected(true, item: item.id)
            }
            filled += 1
        }
        return filled
    }

    /// Rows of a room with no answer at all yet (nothing ticked, nothing written, not N/A or not inspected).
    public func blankRows(in room: ReportRoom) -> [ReportItem] {
        guard !roomIsSettled(room) else { return [] }
        return room.items.filter { item in
            let s = item.state(phase)
            return !isComplete(item) && !isRowNotApplicable(item) && !s.isChecked
                && s.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// One tap for a room the video was in: every row still blank becomes "Not seen in video" (not
    /// inspected), as the reading does for rows it couldn't see. Rows with any answer are left alone.
    /// Returns how many rows changed.
    @discardableResult
    public mutating func markRestNotSeen(room id: UUID) -> Int {
        guard let r = rooms.firstIndex(where: { $0.id == id }) else { return 0 }
        let blank = Set(blankRows(in: rooms[r]).map(\.id))
        var n = 0
        for i in rooms[r].items.indices where blank.contains(rooms[r].items[i].id) {
            var s = rooms[r].items[i].state(phase)
            s.comment = ConditionReport.notSeenNote
            rooms[r].items[i].setState(s, phase)
            setNotInspected(true, item: rooms[r].items[i].id)
            n += 1
        }
        return n
    }

    // MARK: How full the report is

    /// Rows in rooms the property has (N/A rooms are left out of the count).
    private var countedRooms: [ReportRoom] { rooms.filter { !isNotApplicable($0) && !isNotFilmed($0) } }

    /// Share of rows answered, 0 to 100, rounded down so it only says 100 when nothing is left.
    public var fillPercent: Int {
        let total = countedRooms.reduce(0) { $0 + $1.items.count }
        guard total > 0 else { return 100 }
        let left = leftCount
        return Int((Double(total - left) / Double(total) * 100).rounded(.down))
    }

    /// "Filled 96% · 3 rows to check", or "Filled 100%".
    public var fillLine: String {
        let left = leftCount
        if left == 0 { return "Filled 100%" }
        return "Filled \(fillPercent)% · \(left) row\(left == 1 ? "" : "s") to check"
    }

    /// The next blank row after `item` in the order of the form, going round to the start. The first
    /// one when `item` is nil or no longer blank.
    public func nextIncomplete(after item: UUID?) -> (room: UUID, item: UUID)? {
        var list: [(room: UUID, item: UUID)] = []
        for room in rooms where !roomIsSettled(room) {
            for it in room.items where !isComplete(it) { list.append((room.id, it.id)) }
        }
        guard !list.isEmpty else { return nil }
        let order = rooms.flatMap { r in r.items.map(\.id) }
        guard let item, let at = order.firstIndex(of: item) else { return list[0] }
        return list.first { (order.firstIndex(of: $0.item) ?? 0) > at } ?? list[0]
    }
}

// MARK: - Photos for every row and area

/// How many overview photos a room gets beside the photos on its rows.
public enum PhotoQuota {
    /// A routine report prints up to six photos an area: the room's rows and overviews together.
    public static let periodicPerRoom = 6
    /// Ingoing and outgoing: the rows with findings carry their own photo, and a few views of the room.
    public static let overviewPerRoom = 3

    public static func galleryWant(periodic: Bool, rowPhotos: Int, loosePhotos: Int) -> Int {
        periodic ? max(0, periodicPerRoom - rowPhotos - loosePhotos) : max(0, overviewPerRoom - loosePhotos)
    }
}

extension PhotoPlanner {
    /// One photo for each finding that points at a still: problems first, so they get the still the
    /// model pointed at; then the rest. Each still once, each in its own room, never a poor picture.
    /// Returns finding position → still index; findings with no good still are left out.
    public mutating func assignRows(_ findings: [InspectionFinding], reach: Double = 6) -> [Int: Int] {
        func flagged(_ f: InspectionFinding) -> Bool {
            f.clean == false || f.undamaged == false || f.working == false
        }
        let order = findings.indices.sorted { a, b in
            let fa = flagged(findings[a]) ? 0 : (findings[a].comment ?? "").isEmpty ? 2 : 1
            let fb = flagged(findings[b]) ? 0 : (findings[b].comment ?? "").isEmpty ? 2 : 1
            return fa != fb ? fa < fb : a < b
        }
        var out: [Int: Int] = [:]
        for k in order {
            let f = findings[k]
            guard f.uncertain != true else { continue }
            // The AI's boxes of the item: the best of them (sharp, level, the item filling the picture),
            // never one whose box is somewhere the item can't be.
            let boxes = FrameBoxes.of(f)
            if !boxes.isEmpty {
                if let best = bestFrame(item: f.item, room: f.room, boxes: boxes) {
                    claim(best.index)
                    labelVerdicts[best.index] = best.verdict
                    out[k] = best.index
                }
                continue
            }
            guard let asked = f.frameIndex else { continue }
            // No box: the photo may go on the row, but its name isn't shown until someone keeps it.
            if let chosen = pick(near: asked, room: f.room, reach: reach) {
                labelVerdicts[chosen] = .unsure
                out[k] = chosen
            }
        }
        return out
    }
}

extension FindingParser {
    /// The room-wide part of a reply: `{"findings": [...], "overall": {"clean": true, "undamaged":
    /// true, "comment": "..."}, "absent": ["dishwasher"]}`. Rows with `"present": false` are absent
    /// too. Absent names are matched to the form's rows; others are dropped.
    public static func impression(from text: String, items: [String]) -> RoomImpression? {
        guard let data = jsonSlice(expandCompact(text)), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var out = RoomImpression()
        if let overall = object["overall"] as? [String: Any] {
            out.clean = bool(overall["clean"])
            out.undamaged = bool(overall["undamaged"])
            let c = (overall["comment"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            out.comment = (c ?? "").isEmpty ? nil : c
        }
        func formRow(_ raw: String) -> String? {
            let key = ConditionReport.normalise(raw)
            guard !key.isEmpty else { return nil }
            return items.first { ConditionReport.normalise($0) == key }
                ?? items.first { ConditionReport.normalise($0).contains(key) || key.contains(ConditionReport.normalise($0)) }
        }
        var absent: [String] = []
        for raw in (object["absent"] as? [Any] ?? []).compactMap({ $0 as? String }) {
            if let row = formRow(raw), !absent.contains(row) { absent.append(row) }
        }
        for row in (object["findings"] as? [[String: Any]] ?? []) where bool(row["present"]) == false {
            if let raw = row["item"] as? String, let name = formRow(raw), !absent.contains(name) { absent.append(name) }
        }
        out.absent = absent
        return out
    }
}
