import Foundation

// Comparing inspections of one property. An outgoing report is compared with the ingoing one room by
// room and item by item ("walls undamaged at ingoing, damaged at outgoing"); a periodic report with
// the inspection before it, area by area ("not there at periodic 1, there at periodic 2"). Every
// change keeps both sides as proof: the ticks, the comment, the photos and the date. Across all the
// inspections of a tenancy, a change found at the outgoing is traced back to the periodic visit that
// first saw it ("first seen at periodic 2, 14 Mar 2027"), so the landlord knows between which two
// inspections it happened. Works on rules alone; an AI opinion ("same defect" or "new damage") can be
// laid over the result with `applying(_:)`. Pure Foundation, tested with `swift test`.

/// One inspection as a point on the property's timeline.
public struct InspectionPoint: Codable, Equatable, Hashable, Sendable {
    public var reportID: UUID
    public var kind: InspectionKind
    /// "Ingoing", "Periodic 2", "Outgoing".
    public var label: String
    public var date: Date

    public init(reportID: UUID, kind: InspectionKind, label: String, date: Date) {
        self.reportID = reportID
        self.kind = kind
        self.label = label
        self.date = date
    }

    public init(_ entry: InspectionEntry) {
        self.init(reportID: entry.reportID, kind: entry.kind, label: entry.label, date: entry.date)
    }

    /// "Periodic 1 (12 Jan 2027)"; a label that already has its date ("Ingoing (from PDF, dated …)") as it is.
    public func datedLabel(_ format: (Date) -> String) -> String {
        label.contains(", dated ") ? label : "\(label) (\(format(date)))"
    }

    /// The point for a report with no property entry: labelled by its kind.
    public init(_ report: ConditionReport) {
        self.init(reportID: report.id, kind: report.kind, label: report.kind == .ingoing ? report.ingoingLabel : report.kind.title,
                  date: report.createdAt)
    }
}

public enum ChangeKind: String, Codable, Sendable, CaseIterable {
    /// Damaged now, not before (a tick went from Yes to No, or the comment names new damage).
    case newDamage
    /// Not working now, working before.
    case notWorking
    /// Not clean now, clean before.
    case cleaning
    /// Damaged or dirty before, fine now.
    case repaired
    /// Recorded before, not looked at this time.
    case notInspected
    /// The rules flagged it, and the AI judged both photos show the same defect: not new.
    case preExisting

    public var title: String {
        switch self {
        case .newDamage: return "New damage"
        case .notWorking: return "Not working"
        case .cleaning: return "Cleaning"
        case .repaired: return "Repaired or cleaned"
        case .notInspected: return "Not inspected"
        case .preExisting: return "Already there"
        }
    }

    /// Damage the tenancy may be answerable for.
    public var isDamage: Bool { self == .newDamage || self == .notWorking }
}

/// What the landlord's view shows.
public enum ChangeFilter: String, CaseIterable, Sendable, Identifiable {
    case newDamage, cleaning, all
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .newDamage: return "New damage"
        case .cleaning: return "Cleaning"
        case .all: return "All"
        }
    }
    public func matches(_ kind: ChangeKind) -> Bool {
        switch self {
        case .newDamage: return kind.isDamage
        case .cleaning: return kind == .cleaning
        case .all: return true
        }
    }
}

/// One side of a change: what an inspection recorded for the item or area.
public struct ChangeSide: Codable, Equatable, Sendable {
    public var point: InspectionPoint
    /// The room or area name as that report has it.
    public var area: String
    public var item: String?
    public var clean: Tri
    public var undamaged: Tri
    public var working: Tri
    public var comment: String
    /// Photos in `point.reportID`'s photos folder.
    public var photos: [ReportPhoto]
    /// The photos are of the room, not of the item itself.
    public var roomPhotos: Bool

    public init(point: InspectionPoint, area: String, item: String? = nil, state: ItemState = ItemState(), comment: String? = nil,
                photos: [ReportPhoto] = [], roomPhotos: Bool = false) {
        self.point = point
        self.area = area
        self.item = item
        self.clean = state.clean
        self.undamaged = state.undamaged
        self.working = state.working
        self.comment = comment ?? state.comment
        self.photos = photos
        self.roomPhotos = roomPhotos
    }

    public var state: ItemState { ItemState(clean: clean, undamaged: undamaged, working: working, comment: comment) }

    /// "clean, damaged, working. Scratch on the door."
    public var text: String {
        [state.words, comment.trimmingCharacters(in: .whitespacesAndNewlines)].filter { !$0.isEmpty }.joined(separator: ". ")
    }
}

/// One thing that changed between two inspections, with both sides as proof.
public struct Change: Codable, Equatable, Identifiable, Sendable {
    /// Stable for the same two reports and the same item: "<before>><after>/<areaKey>/<itemKey>".
    public var id: String
    public var areaKey: String
    public var area: String
    /// Nil for a change to a whole area (periodic reports record areas, not items).
    public var itemKey: String?
    public var item: String?
    public var kind: ChangeKind
    /// Damage or cleaning words in the later comment that the earlier one didn't have.
    public var terms: [String]
    /// The earlier inspection's record. Nil when it had nothing for this item.
    public var before: ChangeSide?
    public var after: ChangeSide
    /// Between which two inspections it happened. Usually `before` and `after`; narrower when a
    /// periodic visit in between saw it first.
    public var from: InspectionPoint?
    public var to: InspectionPoint
    /// The periodic visit that first recorded it, when that was before `after`.
    public var firstSeen: ChangeSide?
    /// "rules", or "ai" once the AI's opinion was applied.
    public var decidedBy: String
    public var aiReason: String?

    /// "Bedroom 2 · Walls"
    public var title: String {
        guard let item, !item.isEmpty else { return area }
        return area + " · " + item.prefix(1).uppercased() + item.dropFirst()
    }

    /// The earlier record had nothing for this item, so the change can't be proven from it.
    public var baselineMissing: Bool {
        guard let b = before else { return true }
        return !b.state.isChecked && b.comment.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// "Between Periodic 1 (12 Jan 2027) and Periodic 2 (14 Mar 2027)"
    public func betweenText(_ format: (Date) -> String) -> String {
        guard let from else { return "Found at \(to.datedLabel(format))" }
        return "Between \(from.datedLabel(format)) and \(to.datedLabel(format))"
    }

    /// One line: "New damage: scratch, dent" or "Not clean (was clean)".
    public var summary: String {
        var s = kind.title
        if !terms.isEmpty { s += ": " + terms.joined(separator: ", ") }
        return s
    }
}

/// Two inspections compared.
public struct ComparisonStep: Codable, Equatable, Sendable {
    public var from: InspectionPoint
    public var to: InspectionPoint
    public var changes: [Change]
}

/// Every inspection of one tenancy compared in turn, and the changes since the ingoing report.
public struct PropertyTimeline: Codable, Equatable, Sendable {
    public var points: [InspectionPoint]
    public var steps: [ComparisonStep]
    /// Changes since the start of the tenancy, each placed between the two inspections it happened
    /// between, in the order of the rooms.
    public var findings: [Change]
}

/// The AI's view of a change, by change id.
public struct ChangeVerdict: Codable, Equatable, Sendable {
    public enum Call: String, Codable, Sendable { case new, same, unclear }
    public var call: Call
    public var reason: String
    public init(call: Call, reason: String) {
        self.call = call
        self.reason = reason
    }
}

public enum Comparison {
    // MARK: Words that name damage or cleaning

    /// Word stems that name damage, with the word shown for them.
    static let damageStems: [(stem: String, word: String)] = [
        ("scratch", "scratch"), ("scuff", "scuff"), ("crack", "crack"), ("gouge", "gouge"), ("graffiti", "graffiti"),
        ("broke", "broken"), ("smash", "broken"), ("shatter", "broken"), ("damag", "damage"), ("missing", "missing"),
        ("leak", "leak"), ("mould", "mould"), ("mold", "mould"), ("peel", "peeling"), ("rust", "rust"),
        ("burn", "burn"), ("torn", "tear"), ("ripped", "tear"), ("warp", "warped"), ("rotten", "rot"), ("rotting", "rot"),
        ("loose", "loose"), ("dented", "dent"), ("chipped", "chip"), ("split", "split"), ("bent", "bent"), ("water damage", "damage"),
    ]
    /// Short words that would match too much as stems, matched whole.
    static let damageWords: [String: String] = [
        "chip": "chip", "chips": "chip", "dent": "dent", "dents": "dent", "hole": "hole", "holes": "hole",
        "tear": "tear", "tears": "tear", "rot": "rot", "damp": "damp", "stuck": "stuck", "faulty": "faulty", "cracked": "crack",
    ]
    static let cleaningStems: [(stem: String, word: String)] = [
        ("dirt", "dirty"), ("dust", "dust"), ("grime", "grime"), ("grimy", "grime"), ("grease", "grease"), ("greasy", "grease"),
        ("cobweb", "cobwebs"), ("rubbish", "rubbish"), ("residue", "residue"), ("scum", "soap scum"), ("filth", "dirty"),
        ("debris", "debris"), ("stain", "stain"), ("unclean", "dirty"), ("messy", "mess"), ("smudge", "marks"), ("fingerprint", "marks"),
    ]
    static let cleaningWords: [String: String] = ["mark": "marks", "marks": "marks", "marked": "marks", "mess": "mess", "grubby": "dirty"]
    /// Words that say what follows is not there: "no damage", "without marks", "nothing missing".
    static let negators: Set<String> = ["no", "not", "without", "nothing", "none", "nil", "never", "nor", "free"]
    /// Words that may stand between a negator and what it negates: "no visible signs of damage".
    static let negationFiller: Set<String> = ["visible", "obvious", "apparent", "signs", "sign", "of", "any", "major", "significant",
                                              "new", "further", "evidence", "or", "and", "the", "noticeable", "notable", "real"]

    /// The word shown for a damage or cleaning word, and which it is. Nil for any other word.
    static func classify(_ w: String) -> (word: String, damage: Bool)? {
        if let d = damageWords[w] { return (d, true) }
        if let c = cleaningWords[w] { return (c, false) }
        for s in damageStems where !s.stem.contains(" ") && w.hasPrefix(s.stem) { return (s.word, true) }
        for s in cleaningStems where w.hasPrefix(s.stem) { return (s.word, false) }
        return nil
    }

    /// The damage and cleaning words a comment uses, leaving out what it says is not there ("no
    /// marks, scuffs or holes" names nothing; "clean, small scratch" names a scratch).
    public static func terms(in text: String) -> (damage: [String], cleaning: [String]) {
        var damage: [String] = [], cleaning: [String] = []
        // Words, with clause breaks kept as their own tokens.
        var tokens: [String] = []
        var word = ""
        for ch in text.lowercased() {
            if ch.isLetter || ch.isNumber {
                word.append(ch)
            } else {
                if !word.isEmpty { tokens.append(word); word = "" }
                if ch == "." || ch == ";" || ch == "\n" || ch == "!" || ch == "?" { tokens.append(".") }
                if ch == "," { tokens.append(",") }
            }
        }
        if !word.isEmpty { tokens.append(word) }
        var negated = false
        for (i, t) in tokens.enumerated() {
            if t == "." || t == "but" || t == "however" || t == "except" || t == "although" {
                negated = false
                continue
            }
            if t == "," {
                // "no marks, scuffs or holes": the list goes on. "no damage, dirty floor": it doesn't.
                let following = i + 1 < tokens.count ? tokens[i + 1] : ""
                if classify(following) == nil { negated = false }
                continue
            }
            if negators.contains(t) {
                negated = true
                continue
            }
            if let found = classify(t) {
                if !negated {
                    if found.damage { if !damage.contains(found.word) { damage.append(found.word) } }
                    else if !cleaning.contains(found.word) { cleaning.append(found.word) }
                }
                continue
            }
            if negated, !negationFiller.contains(t) { negated = false }
        }
        return (damage, cleaning)
    }

    // MARK: One item

    /// How an item changed between two records, and the new damage or cleaning words. Nil when it
    /// didn't change in a way that matters. `before` is nil when the earlier report had no such item.
    public static func itemChange(before: ItemState?, after: ItemState, afterNotInspected: Bool = false) -> (kind: ChangeKind, terms: [String])? {
        let b = before ?? ItemState()
        let beforeRecorded = b.isChecked || !b.comment.trimmingCharacters(in: .whitespaces).isEmpty
        if afterNotInspected { return beforeRecorded ? (.notInspected, []) : nil }
        let was = terms(in: b.comment), now = terms(in: after.comment)
        let newDamage = now.damage.filter { !was.damage.contains($0) }
        let newCleaning = now.cleaning.filter { !was.cleaning.contains($0) }
        if b.undamaged != .no && after.undamaged == .no { return (.newDamage, newDamage) }
        if b.working != .no && after.working == .no { return (.notWorking, newDamage) }
        // A comment that names new damage counts even when the ticks didn't move.
        if !newDamage.isEmpty { return (.newDamage, newDamage) }
        if b.clean != .no && after.clean == .no { return (.cleaning, newCleaning) }
        if !newCleaning.isEmpty { return (.cleaning, newCleaning) }
        let fixed = (b.undamaged == .no && after.undamaged == .yes) || (b.working == .no && after.working == .yes)
            || (b.clean == .no && after.clean == .yes)
        if fixed { return (.repaired, []) }
        return nil
    }

    // MARK: One area of a routine report

    /// How an area of a routine report changed since the earlier one. Nil when it didn't.
    public static func areaChange(before: RoutineAreaView?, after: RoutineAreaView) -> (kind: ChangeKind, terms: [String])? {
        guard !after.notApplicable else { return nil }
        let beforeBad = before.map { !$0.notApplicable && ($0.hasProblems || $0.needsWork == .yes) } ?? false
        let afterBad = after.hasProblems || after.needsWork == .yes
        func text(_ a: RoutineAreaView?) -> String {
            guard let a else { return "" }
            return ([a.note] + a.findings + a.repairs + a.cleaning).joined(separator: ". ")
        }
        let was = terms(in: text(before)), now = terms(in: text(after))
        let newDamage = now.damage.filter { !was.damage.contains($0) }
        let newCleaning = now.cleaning.filter { !was.cleaning.contains($0) }
        if !newDamage.isEmpty || (afterBad && !beforeBad && !after.repairs.isEmpty) { return (.newDamage, newDamage) }
        if !newCleaning.isEmpty || (afterBad && !beforeBad && !after.cleaning.isEmpty) { return (.cleaning, newCleaning) }
        if afterBad && !beforeBad { return (.newDamage, []) }
        if beforeBad && !afterBad { return (.repaired, []) }
        return nil
    }

    // MARK: Two reports

    /// Every change from `before` to `after`. A periodic `after` is compared area by area (its
    /// routine layout); anything else row by row. With no `before`, an outgoing report that carries
    /// the start answers is compared with its own start columns.
    public static func compare(_ before: ConditionReport?, _ after: ConditionReport,
                               beforePoint: InspectionPoint? = nil, afterPoint: InspectionPoint? = nil) -> [Change] {
        let to = afterPoint ?? InspectionPoint(after)
        if after.usesRoutineFormat {
            guard let before else { return [] }
            return compareAreas(before, after, from: beforePoint ?? InspectionPoint(before), to: to)
        }
        if let before {
            return compareRows(before, phase: before.phase, after, from: beforePoint ?? InspectionPoint(before), to: to)
        }
        guard after.kind == .outgoing else { return [] }
        // The outgoing report's own START columns stand for the ingoing report.
        var start = beforePoint ?? InspectionPoint(reportID: after.id, kind: .ingoing, label: after.ingoingLabel, date: after.createdAt)
        start.reportID = after.id
        return compareRows(after, phase: .start, after, from: start, to: to)
    }

    /// The photos of a row for one half of the form, or the room's own when the row has none.
    static func photos(_ item: ReportItem?, room: ReportRoom?, phase: ReportPhase) -> (photos: [ReportPhoto], room: Bool) {
        // A photo whose row name wasn't checked against the picture isn't shown as the row's.
        let list = (item?.photos ?? []).filter { $0.phase == phase && $0.labelShown }
        // A marked-up copy stands in for its original.
        let replaced = Set(list.compactMap(\.markupOf))
        let own = list.filter { !replaced.contains($0.id) }
        if !own.isEmpty { return (Array(own.prefix(4)), false) }
        let loose = (room?.loosePhotos ?? []).filter { $0.phase == phase }
        return (Array(loose.prefix(2)), !loose.isEmpty)
    }

    static func compareRows(_ before: ConditionReport, phase beforePhase: ReportPhase, _ after: ConditionReport,
                            from: InspectionPoint, to: InspectionPoint) -> [Change] {
        var out: [Change] = []
        let beforeKeys = before.areaKeysByRoom, afterKeys = after.areaKeysByRoom
        let beforeRooms = before.rooms.filter { !before.isNotApplicable($0) }
        var matchedBefore = Set<UUID>()
        // Two reports: rooms renamed since (Bed 3 is now a Study) are matched by more than their name.
        let pairs: [UUID: UUID]? = before.id == after.id ? nil : after.roomPairs(with: before)
        for room in after.rooms where !after.isNotApplicable(room) {
            let areaKey = afterKeys[room.id] ?? ComparisonKeys.areaKey(room.name)
            let old: ReportRoom?
            if let pairs {
                old = pairs[room.id].flatMap { id in beforeRooms.first { $0.id == id } }
            } else {
                old = beforeRooms.first { beforeKeys[$0.id] == areaKey }
                    ?? beforeRooms.first { ConditionReport.normalise($0.name) == ConditionReport.normalise(room.name) }
            }
            if let old { matchedBefore.insert(old.id) }
            let afterItemKeys = after.itemKeysByItem(in: room)
            let beforeItemKeys = old.map { before.itemKeysByItem(in: $0) } ?? [:]
            var usedBefore = Set<UUID>()
            for item in room.items where !after.isRowNotApplicable(item) {
                let itemKey = afterItemKeys[item.id] ?? ComparisonKeys.itemKey(item.name)
                let candidates = (old?.items ?? []).filter { !usedBefore.contains($0.id) }
                let match = candidates.first { beforeItemKeys[$0.id] == itemKey }
                    ?? candidates.first { ComparisonKeys.itemsMatch(beforeItemKeys[$0.id] ?? "", itemKey) }
                if let match { usedBefore.insert(match.id) }
                let was = match.map { $0.state(beforePhase) }
                let now = item.state(after.phase)
                guard let found = itemChange(before: was, after: now, afterNotInspected: after.isNotInspected(item)) else { continue }
                let bp = photos(match, room: old, phase: beforePhase), ap = photos(item, room: room, phase: after.phase)
                let beforeSide = old.map { ChangeSide(point: from, area: $0.name, item: match?.name, state: was ?? ItemState(),
                                                      photos: bp.photos, roomPhotos: bp.room) }
                let afterSide = ChangeSide(point: to, area: room.name, item: item.name, state: now, photos: ap.photos, roomPhotos: ap.room)
                out.append(Change(id: "\(from.reportID.uuidString)>\(to.reportID.uuidString)/\(areaKey)/\(itemKey)", areaKey: areaKey,
                                  area: room.name, itemKey: itemKey, item: item.name, kind: found.kind, terms: found.terms,
                                  before: beforeSide, after: afterSide, from: from, to: to, firstSeen: nil, decidedBy: "rules", aiReason: nil))
            }
            // Rows recorded before that are no longer on the form.
            for gone in (old?.items ?? []) where !usedBefore.contains(gone.id) {
                let s = gone.state(beforePhase)
                guard s.isChecked || !s.comment.isEmpty, before.id != after.id else { continue }
                let key = beforeItemKeys[gone.id] ?? ComparisonKeys.itemKey(gone.name)
                let bp = photos(gone, room: old, phase: beforePhase)
                out.append(Change(id: "\(from.reportID.uuidString)>\(to.reportID.uuidString)/\(areaKey)/\(key)", areaKey: areaKey,
                                  area: room.name, itemKey: key, item: gone.name, kind: .notInspected, terms: [],
                                  before: ChangeSide(point: from, area: old?.name ?? room.name, item: gone.name, state: s, photos: bp.photos, roomPhotos: bp.room),
                                  after: ChangeSide(point: to, area: room.name, item: gone.name, comment: "Not on this report"),
                                  from: from, to: to, firstSeen: nil, decidedBy: "rules", aiReason: nil))
            }
        }
        // Rooms recorded before that this report doesn't have at all.
        if before.id != after.id {
            for old in beforeRooms where !matchedBefore.contains(old.id) && before.hasStartRecord(old) {
                let key = beforeKeys[old.id] ?? ComparisonKeys.areaKey(old.name)
                // A room marked N/A this time was looked at and isn't there to inspect: not a gap.
                if after.rooms.contains(where: { afterKeys[$0.id] == key }) { continue }
                out.append(Change(id: "\(from.reportID.uuidString)>\(to.reportID.uuidString)/\(key)/_", areaKey: key, area: old.name,
                                  itemKey: nil, item: nil, kind: .notInspected, terms: [],
                                  before: ChangeSide(point: from, area: old.name, comment: "Recorded"),
                                  after: ChangeSide(point: to, area: old.name, comment: "Not on this report"),
                                  from: from, to: to, firstSeen: nil, decidedBy: "rules", aiReason: nil))
            }
        }
        return out
    }

    /// A report's routine areas. An ingoing or outgoing report is grouped into the same areas.
    static func routineViews(_ r: ConditionReport) -> [RoutineAreaView] {
        if r.kind == .periodic { return r.routineAreas(previous: nil) }
        // Only the half of the form this report filled in: an outgoing report's END columns become the start.
        var p = r
        if r.kind == .outgoing {
            for i in p.rooms.indices {
                for j in p.rooms[i].items.indices {
                    p.rooms[i].items[j].start = p.rooms[i].items[j].end
                    p.rooms[i].items[j].photos = p.rooms[i].items[j].photos.filter { $0.phase == .end }.map { q in
                        var x = q
                        x.phase = .start
                        return x
                    }
                }
                p.rooms[i].loosePhotos = p.rooms[i].loosePhotos.filter { $0.phase == .end }.map { q in
                    var x = q
                    x.phase = .start
                    return x
                }
            }
        }
        p.kind = .periodic
        p.routine = nil
        return p.routineAreas(previous: nil)
    }

    static func compareAreas(_ before: ConditionReport, _ after: ConditionReport, from: InspectionPoint, to: InspectionPoint) -> [Change] {
        let was = routineViews(before)
        var out: [Change] = []
        for area in routineViews(after) {
            let old = was.first { $0.id == area.id }
            guard let found = areaChange(before: old, after: area) else { continue }
            let key = "area-" + (area.kind?.rawValue ?? ComparisonKeys.slug(area.name))
            func side(_ a: RoutineAreaView, _ p: InspectionPoint) -> ChangeSide {
                var s = ItemState()
                s.undamaged = a.notApplicable ? .unset : (a.repairs.isEmpty && !a.hasProblems ? .yes : (a.repairs.isEmpty ? .unset : .no))
                s.clean = a.notApplicable ? .unset : (a.cleaning.isEmpty ? .yes : .no)
                return ChangeSide(point: p, area: a.name, state: s, comment: a.note, photos: Array(a.photos.prefix(4)), roomPhotos: true)
            }
            out.append(Change(id: "\(from.reportID.uuidString)>\(to.reportID.uuidString)/\(key)/_", areaKey: key, area: area.name,
                              itemKey: nil, item: nil, kind: found.kind, terms: found.terms,
                              before: old.map { side($0, from) }, after: side(area, to), from: from, to: to,
                              firstSeen: nil, decidedBy: "rules", aiReason: nil))
        }
        return out
    }

    // MARK: The whole tenancy

    /// The routine area a change belongs to, so an item found at the outgoing can be matched with
    /// what a periodic visit saw in the same part of the home.
    static func routineArea(of change: Change) -> String? {
        if change.areaKey.hasPrefix("area-") { return String(change.areaKey.dropFirst(5)) }
        if let k = RoutineAreaKind.kind(forName: change.area) { return k.rawValue }
        if let item = change.item { return ConditionReport.routineAreaID(forRowNamed: item) }
        return nil
    }

    /// Whether a periodic visit's area change is the same problem as a row change found later: the
    /// same part of the home, the same sort of problem, and the same words or the item named.
    static func sameIssue(_ area: Change, _ row: Change) -> Bool {
        guard routineArea(of: area) == routineArea(of: row) else { return false }
        guard area.kind.isDamage == row.kind.isDamage, area.kind == .cleaning || area.kind.isDamage else { return false }
        if !area.terms.isEmpty, !row.terms.isEmpty, !Set(area.terms).isDisjoint(with: row.terms) { return true }
        let note = (area.after.comment).lowercased()
        // "walls" is found in "scratch on the wall": the first four letters are enough.
        let head = String(((row.itemKey ?? "").split(separator: "-").first.map(String.init) ?? "").lowercased().prefix(4))
        if head.count >= 3, note.contains(head) { return true }
        if let item = row.item, let word = RoomMatcher.words(item).first, word.count >= 3, note.contains(String(word.prefix(4))) { return true }
        // Nothing written either side: the same area flagged the same way.
        return area.terms.isEmpty && row.terms.isEmpty && note.isEmpty
    }

    /// Every inspection of one tenancy, oldest first, compared in turn: each periodic with the one
    /// before it, the outgoing with the ingoing. The findings are the changes since the ingoing
    /// report, each placed between the two inspections it happened between.
    public static func timeline(_ inspections: [(point: InspectionPoint, report: ConditionReport)]) -> PropertyTimeline {
        let list = inspections.sorted { $0.point.date < $1.point.date }
        let baseline = list.first { $0.report.kind == .ingoing }
        var steps: [ComparisonStep] = []
        for k in list.indices.dropFirst() {
            let cur = list[k]
            let prev: (point: InspectionPoint, report: ConditionReport)
            if cur.report.kind == .outgoing, let b = baseline, b.point.reportID != cur.point.reportID {
                prev = b
            } else {
                prev = list[k - 1]
            }
            if cur.report.kind == .ingoing { continue }
            steps.append(ComparisonStep(from: prev.point, to: cur.point, changes: compare(prev.report, cur.report, beforePoint: prev.point, afterPoint: cur.point)))
        }
        // An outgoing report on its own (no ingoing on the phone) is compared with its START columns.
        if let first = list.first, list.count == 1, first.report.kind == .outgoing {
            steps.append(ComparisonStep(from: first.point, to: first.point, changes: compare(nil, first.report, afterPoint: first.point)))
        }
        // Periodic area changes, oldest first; the outgoing rows are traced back through them.
        let periodicSteps = steps.filter { $0.to.kind == .periodic }
        var used = Set<String>()
        var findings: [Change] = []
        for step in steps where step.to.kind == .outgoing {
            let periodicsBefore = list.filter { $0.report.kind == .periodic && $0.point.date < step.to.date }
            for var change in step.changes {
                if change.kind.isDamage || change.kind == .cleaning {
                    var traced = false
                    for p in periodicSteps where p.to.date < step.to.date {
                        if let seen = p.changes.first(where: { !used.contains($0.id) && sameIssue($0, change) }) {
                            used.insert(seen.id)
                            change.from = p.from
                            change.to = p.to
                            change.firstSeen = seen.after
                            traced = true
                            break
                        }
                    }
                    // Not seen at any visit: it happened after the last one.
                    if !traced, let last = periodicsBefore.last { change.from = last.point }
                }
                findings.append(change)
            }
        }
        for step in periodicSteps {
            for change in step.changes where !used.contains(change.id) { findings.append(change) }
        }
        // In the order of the rooms of the first report, then by date.
        let order: [String] = (baseline ?? list.first).map { first in
            let keys = first.report.areaKeysByRoom
            return first.report.rooms.compactMap { keys[$0.id] }
        } ?? []
        func rank(_ c: Change) -> Int {
            if let i = order.firstIndex(of: c.areaKey) { return i }
            if let area = routineArea(of: c), let i = RoutineAreaKind.allCases.firstIndex(where: { $0.rawValue == area }) { return 1000 + i }
            return 2000
        }
        let sorted = findings.enumerated().sorted { a, b in
            let ra = rank(a.element), rb = rank(b.element)
            if ra != rb { return ra < rb }
            if a.element.to.date != b.element.to.date { return a.element.to.date < b.element.to.date }
            return a.offset < b.offset
        }.map(\.element)
        return PropertyTimeline(points: list.map(\.point), steps: steps, findings: sorted)
    }

    // MARK: The AI's opinion

    /// Changes worth asking the AI about: damage or cleaning with a photo on both sides.
    public static func needsJudging(_ changes: [Change]) -> [Change] {
        changes.filter { ($0.kind.isDamage || $0.kind == .cleaning) && !($0.before?.photos.isEmpty ?? true) && !$0.after.photos.isEmpty }
    }

    /// The changes with the AI's verdicts laid over: "same" turns a change into `preExisting`; "new"
    /// confirms it. Changes it wasn't asked about, or was unsure of, stay as the rules found them.
    public static func applying(_ verdicts: [String: ChangeVerdict], to changes: [Change]) -> [Change] {
        changes.map { c in
            guard let v = verdicts[c.id], v.call != .unclear else { return c }
            var out = c
            out.decidedBy = "ai"
            out.aiReason = v.reason
            if v.call == .same, c.kind.isDamage || c.kind == .cleaning { out.kind = .preExisting }
            return out
        }
    }

    /// Short date for the reports: "14 Mar 2027".
    public static func dateText(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_AU_POSIX")
        f.dateFormat = "d MMM yyyy"
        return f.string(from: d)
    }
}
