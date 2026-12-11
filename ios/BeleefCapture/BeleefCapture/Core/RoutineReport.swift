import Foundation

// The periodic (routine) inspection report, laid out the way agencies send it to landlords:
// one row per area of the home (not per item) with a short note and three Yes / No columns,
// the tenancy details, recommendations and photos grouped by area. Ingoing and outgoing reports
// keep the full Schedule 2 form. Every periodic report uses this layout, including ones saved
// before it existed: their rooms and rows are grouped into the areas when it is shown or printed.

/// The fixed areas of a routine report, in the order they are printed.
public enum RoutineAreaKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case exterior, living, kitchen, bathroom, bedrooms, pool
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .exterior: return "Exterior and garage"
        case .living: return "Living, hallway and office"
        case .kitchen: return "Kitchen and dining"
        case .bathroom: return "Bathroom and laundry"
        case .bedrooms: return "Bedrooms"
        case .pool: return "Pool"
        }
    }

    private static func has(_ text: String, _ words: [String]) -> Bool {
        words.contains { text.contains($0) }
    }

    /// The area a room (or a row) belongs to, from its name. Nil when the name doesn't say.
    public static func kind(forName name: String) -> RoutineAreaKind? {
        let n = " " + name.lowercased().replacingOccurrences(of: "/", with: " ").replacingOccurrences(of: "-", with: " ") + " "
        if has(n, ["pool", "spa "]) { return .pool }
        if has(n, ["bath", "ensuite", "en suite", "toilet", " wc ", "powder", "laundry", "shower"]) { return .bathroom }
        if has(n, ["kitchen", "dining", "pantry", "scullery", "meals"]) { return .kitchen }
        if has(n, ["bed", "robe", "nursery", "guest room"]) { return .bedrooms }
        if has(n, ["garage", "carport", "outside", "outdoor", "yard", "balcony", "deck", "garden", "exterior", "patio",
                   "porch", "alfresco", "driveway", "lawn", "terrace", "veranda", "verandah", "shed", "grounds",
                   "fence", "gate", "clothesline", "letter box", "letterbox", "gutter", "paving", "bins", "roof", "facade",
                   "façade", "street", "carpark", "car park"]) { return .exterior }
        if has(n, ["lounge", "living", "family", "hall", "entrance", "entry", "foyer", "study", "office", "rumpus",
                   "media", "theatre", "stair", "landing", "sitting", "retreat", "library", "games"]) { return .living }
        return nil
    }
}

/// One row of the routine report. `note`, `changed`, `needsWork` and `notApplicable` are nil (or
/// unset) until the inspector sets them; until then they come from the rooms, the video's
/// findings and the last report for the address.
public struct RoutineArea: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// One of the fixed areas, or nil for an area the inspector added.
    public var kind: RoutineAreaKind?
    public var name: String
    public var note: String?
    public var changed: Tri
    public var needsWork: Tri
    public var bondClaim: Tri
    public var notApplicable: Bool?
    /// Photos taken or chosen for this area by hand.
    public var photos: [ReportPhoto]?
    /// The note the AI wrote for the area from its photos and findings. Empty when it was asked and
    /// had nothing to say. Shown until the inspector types their own.
    public var autoNote: String?

    public init(kind: RoutineAreaKind) {
        self.id = kind.rawValue
        self.kind = kind
        self.name = kind.title
        self.changed = .unset
        self.needsWork = .unset
        self.bondClaim = .unset
    }

    public init(name: String, id: UUID = UUID()) {
        self.id = id.uuidString
        self.kind = nil
        self.name = name
        self.changed = .unset
        self.needsWork = .unset
        self.bondClaim = .unset
    }
}

/// Everything a routine report keeps beyond the rooms. Also holds the landlord's email, which
/// every kind of report uses when it is sent.
public struct RoutineData: Codable, Equatable, Sendable {
    public var areas: [RoutineArea]
    public var tenantNames: String
    public var tenancyStart: String
    public var tenancyEnd: String
    public var rentAmount: String
    public var landlordEmail: String
    /// Nil until typed: then it is made from the areas that need work.
    public var recommendations: String?
    /// Where the walk-through video can be watched, when it has been uploaded somewhere.
    public var videoLink: String
    /// The photo on the cover, chosen from the report's photos. Nil uses `cover`, then a photo the AI
    /// called the front of the property.
    public var coverPhoto: UUID?
    /// Photos taken off the report by hand.
    public var hiddenPhotos: [UUID]?
    /// A front photo taken or picked for the cover (or found in the video), kept apart from the areas.
    public var cover: ReportPhoto?

    public init() {
        areas = RoutineAreaKind.allCases.map { RoutineArea(kind: $0) }
        tenantNames = ""
        tenancyStart = ""
        tenancyEnd = ""
        rentAmount = ""
        landlordEmail = ""
        videoLink = ""
    }
}

/// An area as it is shown and printed, with everything worked out.
public struct RoutineAreaView: Equatable, Sendable, Identifiable {
    public var id: String
    public var kind: RoutineAreaKind?
    public var name: String
    public var note: String
    /// The note came from the video or the rows, not from the inspector.
    public var noteIsAutomatic: Bool
    public var changed: Tri
    public var needsWork: Tri
    public var bondClaim: Tri
    public var notApplicable: Bool
    /// Names of the rooms on the report that were grouped into this area.
    public var rooms: [String]
    /// Up to six, each photo once across the whole report.
    public var photos: [ReportPhoto]
    /// Something in the rooms needs attention (a No, or damage).
    public var hasProblems: Bool
    /// What needs repairing and what needs cleaning, from the rows, for the recommendations.
    public var repairs: [String] = []
    public var cleaning: [String] = []
    /// What was recorded on the rows, one line each, for the AI to write the note from.
    public var findings: [String] = []
    /// The area's Clean, Undamaged and Working ticks (Cln, Udg, Wkg on the routine report): N when any
    /// row of the area is N, Y when its rows were ticked Y, blank when none was ticked.
    public var clean: Tri = .unset
    public var undamaged: Tri = .unset
    public var working: Tri = .unset

    /// The "Overall" row's word, as the reference prints it.
    public var overall: String {
        if notApplicable { return "Not applicable" }
        return hasProblems || needsWork == .yes || bondClaim == .yes ? "Requires attention" : "Satisfactory"
    }

    /// One tick for the area from its rows' ticks.
    public static func tick(_ values: [Tri]) -> Tri {
        if values.contains(.no) { return .no }
        if values.contains(.yes) { return .yes }
        return .unset
    }

    /// Done for Finalise: a note, or not applicable.
    public var isComplete: Bool { notApplicable || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

extension ConditionReport {
    /// Every periodic report (not a commercial one) is printed and shown as a routine report.
    public var usesRoutineFormat: Bool { kind == .periodic && !isCommercial }

    public var routineData: RoutineData {
        get { routine ?? RoutineData() }
        set { routine = newValue }
    }

    public static let routinePhotoLimit = 6

    /// The area a room goes in: an area the inspector added with the same name first, then by name.
    /// Rooms whose name says nothing ("General", "Security / safety") are split row by row.
    func routineAreaID(forRoomNamed name: String, areas: [RoutineArea]) -> String? {
        let key = ConditionReport.normalise(name)
        if let custom = areas.first(where: { $0.kind == nil && !key.isEmpty && ConditionReport.normalise($0.name) == key }) { return custom.id }
        return RoutineAreaKind.kind(forName: name)?.rawValue
    }

    /// Area id for a row of a room whose name says nothing: pool rows to the pool, outside things to
    /// the exterior, the rest (heating, locks, alarms) to the living areas.
    static func routineAreaID(forRowNamed name: String) -> String {
        let k = RoutineAreaKind.kind(forName: name)
        if k == .pool || k == .exterior { return k!.rawValue }
        return RoutineAreaKind.living.rawValue
    }

    /// Which rows (and loose photos) of the report go in each area, by area id.
    func routineGroups(areas: [RoutineArea]) -> [String: (rooms: [String], items: [ReportItem], loose: [ReportPhoto], allNA: Bool)] {
        var out: [String: (rooms: [String], items: [ReportItem], loose: [ReportPhoto], allNA: Bool)] = [:]
        func add(_ id: String, room: ReportRoom, items: [ReportItem], loose: [ReportPhoto], na: Bool) {
            var g = out[id] ?? (rooms: [], items: [], loose: [], allNA: true)
            if !g.rooms.contains(room.name) { g.rooms.append(room.name) }
            g.items += items
            g.loose += loose
            g.allNA = g.allNA && na
            out[id] = g
        }
        for room in rooms {
            let na = isNotApplicable(room)
            if let id = routineAreaID(forRoomNamed: room.name, areas: areas) {
                // A pool row in the outside room ("swimming pool/pool fence/gate") belongs to the pool.
                let pool = RoutineAreaKind.pool.rawValue
                let poolRows = id == pool ? [] : room.items.filter { RoutineAreaKind.kind(forName: $0.name) == .pool }
                let rest = room.items.filter { item in !poolRows.contains { $0.id == item.id } }
                add(id, room: room, items: na ? [] : rest, loose: na ? [] : room.loosePhotos, na: na)
                if !poolRows.isEmpty, !na { add(pool, room: room, items: poolRows, loose: [], na: false) }
            } else {
                // Split a catch-all room row by row; a row with nothing recorded is left out.
                var byArea: [String: [ReportItem]] = [:]
                for item in room.items {
                    let s = item.state(phase)
                    let recorded = s.isChecked || !s.comment.isEmpty || !item.photos.isEmpty
                    guard recorded, !na else { continue }
                    byArea[ConditionReport.routineAreaID(forRowNamed: item.name), default: []].append(item)
                }
                for (id, items) in byArea { add(id, room: room, items: items, loose: [], na: false) }
                if !room.loosePhotos.isEmpty, !na { add(RoutineAreaKind.living.rawValue, room: room, items: [], loose: room.loosePhotos, na: false) }
            }
        }
        return out
    }

    /// The words of a clause that carry meaning, for telling near-duplicates apart.
    static func noteWords(_ s: String) -> Set<String> {
        let small: Set<String> = ["a", "an", "the", "and", "or", "of", "in", "on", "is", "are", "with", "to", "at", "no", "has", "have"]
        let words = s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }
        return Set(String(words).split(separator: " ").map(String.init).filter { !small.contains($0) })
    }

    /// Two clauses that say the same thing: "clean, no damage" and "Clean and no damage.", or one that
    /// is the other with a word or two more.
    public static func similarClauses(_ a: String, _ b: String) -> Bool {
        let wa = noteWords(a), wb = noteWords(b)
        if wa.isEmpty || wb.isEmpty { return wa == wb }
        let common = Double(wa.intersection(wb).count)
        return common / Double(min(wa.count, wb.count)) >= 0.8 || common / Double(wa.union(wb).count) >= 0.6
    }

    /// Clauses with near-duplicates dropped, first kept.
    public static func distinctClauses(_ list: [String]) -> [String] {
        var out: [String] = []
        for c in list where !c.isEmpty && !out.contains(where: { similarClauses($0, c) }) { out.append(c) }
        return out
    }

    /// The thing a clause says is fine ("Floor clean, no damage" → "floor"), "" when it names nothing
    /// ("Clean, no damage"), or nil when the clause says more than that it is fine.
    static func fineSubject(_ clause: String) -> String? {
        var t = " " + String(clause.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }) + " "
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        let fine = ["no visible damage", "no damage seen", "no damage", "no visible marks", "no marks", "no stains", "undamaged",
                    "in good condition", "good condition", "in good order", "good order", "well maintained", "well kept",
                    "clean and tidy", "clean", "tidy", "intact", "satisfactory", "good"]
        var found = false
        for phrase in fine where t.contains(" \(phrase) ") {
            found = true
            t = t.replacingOccurrences(of: " \(phrase) ", with: " ")
        }
        guard found else { return nil }
        let filler: Set<String> = ["and", "with", "is", "are", "looks", "look", "appears", "appear", "seen", "visible", "overall", "very", "all"]
        let left = t.split(separator: " ").map(String.init).filter { !filler.contains($0) }
        let bad: Set<String> = ["not", "dirty", "stain", "stained", "stains", "crack", "cracked", "chip", "chipped", "hole", "mould", "mold",
                                "broken", "scuff", "scuffed", "marks", "marked", "worn", "damaged", "damage", "missing", "loose", "leak",
                                "leaking", "but", "except", "needs", "need", "dust", "dusty", "cobwebs", "grime", "rubbish", "clutter"]
        guard left.count <= 3, !left.contains(where: { bad.contains($0) }) else { return nil }
        return left.joined(separator: " ")
    }

    /// "walls, floor and benchtop"
    static func spokenList(_ list: [String]) -> String {
        guard list.count > 1 else { return list.first ?? "" }
        return list.dropLast().joined(separator: ", ") + " and " + (list.last ?? "")
    }

    static func asSentence(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "" }
        return t.prefix(1).uppercased() + t.dropFirst() + (t.hasSuffix(".") ? "" : ".")
    }

    /// A one or two sentence note made from what was recorded on the rows: what needs attention
    /// first, otherwise what the video said, otherwise "Satisfactory" when everything was checked.
    /// Clauses that say the same thing are said once, and the things that are simply clean and
    /// undamaged are named together in one sentence.
    /// The tenant's things are left out; where they kept something from view, one neutral line says so.
    static func routineNote(items: [ReportItem], phase: ReportPhase) -> String {
        let base = plainRoutineNote(items: items, phase: phase)
        guard items.contains(where: { TenantBelongings.obscures($0.state(phase).comment) }) else { return base }
        return base.isEmpty ? TenantBelongings.obscuredNote : base + " " + TenantBelongings.obscuredNote
    }

    static func plainRoutineNote(items: [ReportItem], phase: ReportPhase) -> String {
        func clean(_ s: String) -> String {
            var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            while t.hasSuffix(".") || t.hasSuffix(";") { t.removeLast() }
            return t
        }
        var problems: [String] = []
        var said: [String] = []
        var anyChecked = false
        for item in items {
            let s = item.state(phase)
            if s.isChecked { anyChecked = true }
            // A row's comment may hold several things joined with "; ".
            let parts = s.comment.components(separatedBy: ";").map(clean)
                .map { TenantBelongings.neutralNote($0, line: false) }.map(clean).filter { !$0.isEmpty }
            if s.needsAttention {
                if parts.isEmpty {
                    let what = item.name == periodicRow ? "" : item.title + " "
                    let words = [s.clean == .no ? "not clean" : "", s.undamaged == .no ? "damaged" : "", s.working == .no ? "not working" : ""]
                        .filter { !$0.isEmpty }.joined(separator: ", ")
                    problems.append((what + words).trimmingCharacters(in: .whitespaces))
                } else {
                    problems += parts
                }
            } else {
                said += parts
            }
        }
        let bad = distinctClauses(problems)
        if !bad.isEmpty {
            let shown = bad.prefix(2).map(asSentence).joined(separator: " ")
            return shown + (bad.count > 2 ? " \(bad.count - 2) more noted." : "")
        }
        var subjects: [String] = []
        var anyFine = false
        var other: [String] = []
        for clause in said {
            if let subject = fineSubject(clause) {
                anyFine = true
                if !subject.isEmpty, !subjects.contains(where: { similarClauses($0, subject) }) { subjects.append(subject) }
            } else {
                other.append(clause)
            }
        }
        var sentences: [String] = []
        if !subjects.isEmpty {
            sentences.append(asSentence(spokenList(Array(subjects.prefix(4))) + " clean with no damage"))
        } else if anyFine {
            sentences.append("Clean with no damage seen.")
        }
        sentences += distinctClauses(other).prefix(2).map(asSentence)
        if !sentences.isEmpty { return sentences.prefix(3).joined(separator: " ") }
        return anyChecked ? "Satisfactory. Clean, undamaged and working." : ""
    }

    /// Lines for the recommendations and the AI: what needs repairing, what needs cleaning, and every
    /// comment, from the rows.
    static func routineFindings(items: [ReportItem], phase: ReportPhase) -> (repairs: [String], cleaning: [String], lines: [String]) {
        var repairs: [String] = [], cleaning: [String] = [], lines: [String] = []
        for item in items {
            let s = item.state(phase)
            let comment = s.comment.trimmingCharacters(in: CharacterSet(charactersIn: " .;\n"))
            let what = comment.isEmpty ? (item.name == periodicRow ? "General" : item.title) : comment
            if s.undamaged == .no || s.working == .no {
                repairs.append(what)
            } else if s.clean == .no {
                cleaning.append(what)
            }
            var flags: [String] = []
            if s.clean == .no { flags.append("not clean") }
            if s.undamaged == .no { flags.append("damaged") }
            if s.working == .no { flags.append("not working") }
            if !comment.isEmpty || !flags.isEmpty {
                let name = item.name == periodicRow ? "" : item.title + ": "
                lines.append(name + ([comment] + flags).filter { !$0.isEmpty }.joined(separator: ", "))
            }
        }
        return (distinctClauses(repairs), distinctClauses(cleaning), lines)
    }

    /// The note printed for an area with photos but nothing written about it.
    public static let photosOnlyNote = "Viewed at this inspection. No issues were noted."

    /// The areas as shown and printed. `previous` is the last periodic or ingoing report for this
    /// address: an area whose state differs from then is marked "Changed".
    public func routineAreas(previous: ConditionReport? = nil) -> [RoutineAreaView] {
        let data = routineData
        let groups = routineGroups(areas: data.areas)
        let hidden = Set(data.hiddenPhotos ?? [])
        let before: [String: RoutineAreaView] = {
            guard let previous, previous.id != id else { return [:] }
            var p = previous
            if p.kind != .periodic { p.kind = .periodic }
            var map: [String: RoutineAreaView] = [:]
            for a in p.routineAreas(previous: nil) { map[a.id] = a }
            return map
        }()
        var out: [RoutineAreaView] = []
        var candidates: [PhotoPlacement.Candidate] = []
        for area in data.areas {
            let g = groups[area.id]
            // Rows marked N/A or not inspected say nothing about the area.
            let items = (g?.items ?? []).filter { !isRowNotApplicable($0) && !isNotInspected($0) }
            let auto = ConditionReport.routineNote(items: items, phase: phase)
            let found = ConditionReport.routineFindings(items: items, phase: phase)
            let problems = items.contains { $0.state(phase).needsAttention }
            let recorded = items.contains { $0.state(phase).isChecked || !$0.state(phase).comment.isEmpty } || !(area.photos ?? []).isEmpty
            // The pool is N/A unless something was recorded about it; other areas when the home has none.
            let autoNA: Bool
            if area.kind == .pool {
                autoNA = !recorded
            } else if area.kind == nil {
                autoNA = false
            } else {
                autoNA = g == nil || (g?.allNA == true)
            }
            let written = (area.autoNote ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let note = area.note ?? (written.isEmpty ? auto : written)
            var changed = area.changed
            if changed == .unset {
                if let then = before[area.id], !then.notApplicable {
                    changed = then.hasProblems != problems ? .yes : .no
                } else {
                    changed = .no
                }
            }
            let needs = area.needsWork == .unset ? (problems ? .yes : .no) : area.needsWork
            // Photos: by hand first, then the rows that need attention, then the rest.
            for p in area.photos ?? [] { candidates.append(PhotoPlacement.Candidate(area: area.id, photo: p, pinned: true)) }
            let ordered = items.filter { $0.state(phase).needsAttention } + items.filter { !$0.state(phase).needsAttention }
            for item in ordered {
                for p in item.photos where p.phase == phase { candidates.append(PhotoPlacement.Candidate(area: area.id, photo: p)) }
            }
            for p in g?.loose ?? [] { candidates.append(PhotoPlacement.Candidate(area: area.id, photo: p)) }
            var view = RoutineAreaView(id: area.id, kind: area.kind, name: area.name, note: note,
                                       noteIsAutomatic: area.note == nil, changed: changed, needsWork: needs,
                                       bondClaim: area.bondClaim == .unset ? .no : area.bondClaim,
                                       notApplicable: area.notApplicable ?? autoNA, rooms: g?.rooms ?? [],
                                       photos: [], hasProblems: problems)
            view.repairs = found.repairs
            view.cleaning = found.cleaning
            view.findings = found.lines
            let states = items.map { $0.state(phase) }
            view.clean = RoutineAreaView.tick(states.map(\.clean))
            view.undamaged = RoutineAreaView.tick(states.map(\.undamaged))
            view.working = RoutineAreaView.tick(states.map(\.working))
            out.append(view)
        }
        // Each photo goes under the area the AI saw in it, never just where it was filmed.
        let slots = data.areas.map { PhotoPlacement.Slot(id: $0.id, kind: $0.kind, closed: $0.notApplicable == true) }
        let placed = PhotoPlacement.assign(candidates.filter { !hidden.contains($0.photo.id) }, slots: slots)
        // Each picture once across the report, and not two frames from the same moment of the video.
        let replaced = Set(candidates.compactMap(\.photo.markupOf))
        var used = Set<String>()
        for i in out.indices {
            var chosen: [ReportPhoto] = []
            for p in placed[out[i].id] ?? [] where chosen.count < ConditionReport.routinePhotoLimit {
                if replaced.contains(p.id) || used.contains(p.fileName) { continue }
                if let t = p.time, chosen.contains(where: { q in q.time.map { abs($0 - t) < 1.5 } ?? false }) { continue }
                used.insert(p.fileName)
                chosen.append(p)
            }
            out[i].photos = chosen
            let stored = data.areas.first { $0.id == out[i].id }
            // An area the report had no room for, that photos were found for, is on the report after all.
            if !chosen.isEmpty, stored?.notApplicable == nil { out[i].notApplicable = false }
            // Photos but nothing written: say it was seen, rather than leave the note blank.
            if !chosen.isEmpty, stored?.note == nil, out[i].note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out[i].note = ConditionReport.photosOnlyNote
            }
        }
        return out
    }

    /// Areas still without a note (and not N/A). Finalise waits for none.
    public var routineMissing: [String] {
        routineAreas().filter { !$0.isComplete }.map(\.name)
    }

    /// Printed when nothing needs doing.
    public static let nothingToRecommend = "No action needed at this time."

    /// The recommendations as printed: what was typed, or one line per area that needs work, may be
    /// claimed against the bond, or has repairs or cleaning recorded on its rows.
    public func routineRecommendations(_ areas: [RoutineAreaView]) -> String {
        if let typed = routineData.recommendations { return typed }
        var lines: [String] = []
        for a in areas where !a.notApplicable {
            let flagged = a.needsWork == .yes || a.bondClaim == .yes
            guard flagged || !a.repairs.isEmpty || !a.cleaning.isEmpty else { continue }
            var parts: [String] = []
            if !a.repairs.isEmpty { parts.append("Arrange repairs: " + ConditionReport.spokenList(a.repairs.prefix(4).map { $0.lowercased() }) + ".") }
            if !a.cleaning.isEmpty { parts.append("Ask the tenant to clean: " + ConditionReport.spokenList(a.cleaning.prefix(4).map { $0.lowercased() }) + ".") }
            if parts.isEmpty {
                let what = a.note.trimmingCharacters(in: .whitespacesAndNewlines)
                parts.append(what.isEmpty || what == ConditionReport.photosOnlyNote ? "Attend to the work noted in the photos." : "Attend to: " + what)
            }
            if a.bondClaim == .yes { parts.append("Potential bond claim.") }
            lines.append("\(a.name): " + parts.joined(separator: " "))
        }
        return lines.isEmpty ? ConditionReport.nothingToRecommend : lines.joined(separator: "\n")
    }

    /// Every photo on the report, in the rooms and the areas.
    public var allRoutinePhotos: [ReportPhoto] {
        rooms.flatMap { $0.items.flatMap(\.photos) + $0.loosePhotos } + routineData.areas.flatMap { $0.photos ?? [] }
    }

    /// The photo on the cover: the one chosen or taken for it, else a photo the AI called the front of
    /// the property. Never a room inside: nil when there is no front photo, so the inspector is asked.
    public func routineCoverPhoto(_ areas: [RoutineAreaView] = []) -> ReportPhoto? {
        let data = routineData
        if let chosen = data.coverPhoto, let p = allRoutinePhotos.first(where: { $0.id == chosen }) { return p }
        if let cover = data.cover { return cover }
        let hidden = Set(data.hiddenPhotos ?? [])
        return allRoutinePhotos.first { p in
            !hidden.contains(p.id) && p.seenView.map { PhotoView(label: $0) == .front } == true
                && p.seenRoom.map { PhotoPlacement.area(forLabel: $0) == .exterior } ?? true
        }
    }

    /// Written in a tenancy field when the inspector doesn't know it, so it isn't asked for again.
    public static let notKnown = "Not known"

    /// The tenancy details (and who inspected) still blank. Finalise lists them; "Not known" counts.
    public var routineTenancyMissing: [String] {
        let data = routineData
        var out: [String] = []
        func blank(_ s: String?) -> Bool { (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if blank(data.tenantNames) { out.append("Tenant/s") }
        if blank(data.tenancyStart) { out.append("Tenancy start") }
        if blank(data.tenancyEnd) { out.append("Tenancy end") }
        if blank(data.rentAmount) { out.append("Lease amount") }
        if blank(edgeData.inspectedBy) { out.append("Inspected by") }
        return out
    }

    /// Puts what the AI said into the report: the room and view of each photo, by photo id, and a note
    /// per area, by area id. Photos and areas changed since are left alone.
    public mutating func applyRoutineAI(labels: [UUID: PhotoLabel], notes: [String: String]) {
        func label(_ p: inout ReportPhoto) {
            guard let l = labels[p.id] else { return }
            p.seenRoom = l.room
            p.seenView = l.view
        }
        if !labels.isEmpty {
            for r in rooms.indices {
                for k in rooms[r].loosePhotos.indices { label(&rooms[r].loosePhotos[k]) }
                for i in rooms[r].items.indices {
                    for k in rooms[r].items[i].photos.indices { label(&rooms[r].items[i].photos[k]) }
                }
            }
        }
        guard !notes.isEmpty || !labels.isEmpty else { return }
        var data = routineData
        for a in data.areas.indices {
            // The tenant's things only in a neutral line, and only where they kept something from view.
            if let note = notes[data.areas[a].id] { data.areas[a].autoNote = TenantBelongings.neutralNote(note) }
            if var list = data.areas[a].photos {
                for k in list.indices { label(&list[k]) }
                data.areas[a].photos = list
            }
        }
        if !notes.isEmpty || routine != nil { routine = data }
    }

    /// Changes one area's stored values.
    public mutating func editRoutineArea(_ id: String, _ change: (inout RoutineArea) -> Void) {
        var data = routineData
        guard let i = data.areas.firstIndex(where: { $0.id == id }) else { return }
        change(&data.areas[i])
        routine = data
    }

    /// Adds an area the inspector named. Returns its id.
    @discardableResult
    public mutating func addRoutineArea(named name: String) -> String {
        var data = routineData
        let area = RoutineArea(name: name.trimmingCharacters(in: .whitespaces).isEmpty ? "New area" : name)
        // Before the pool, which is printed last.
        let at = data.areas.firstIndex { $0.kind == .pool } ?? data.areas.count
        data.areas.insert(area, at: at)
        routine = data
        return area.id
    }

    /// Tenancy details and the landlord's email from the last report for the same address, where this
    /// one has none yet. `all` is every report on the phone.
    public mutating func prefillRoutine(from all: [ConditionReport]) {
        let same = all.filter { $0.id != id && ConditionReport.addressLikeness($0.address, address) >= 1 }
            .sorted { $0.createdAt > $1.createdAt }
        var data = routineData
        let before = data
        func pick(_ value: (RoutineData) -> String) -> String {
            for r in same { if let d = r.routine, !value(d).isEmpty { return value(d) } }
            return ""
        }
        if data.tenantNames.isEmpty {
            data.tenantNames = pick { $0.tenantNames }
            if data.tenantNames.isEmpty {
                data.tenantNames = (tenants.isEmpty ? (same.first { !$0.tenants.isEmpty }?.tenants ?? []) : tenants)
                    .map(\.name).filter { !$0.isEmpty }.joined(separator: ", ")
            }
        }
        if data.tenancyStart.isEmpty { data.tenancyStart = pick { $0.tenancyStart } }
        if data.tenancyEnd.isEmpty { data.tenancyEnd = pick { $0.tenancyEnd } }
        if data.rentAmount.isEmpty { data.rentAmount = pick { $0.rentAmount } }
        if data.landlordEmail.isEmpty { data.landlordEmail = pick { $0.landlordEmail } }
        if data != before || (routine == nil && usesRoutineFormat) { routine = data }
    }

    /// The previous report the "Changed since last inspection?" column is worked out from.
    public func routinePrevious(among all: [ConditionReport]) -> ConditionReport? {
        lastVisit(among: all)
    }

    /// Lines for the landlord summary: each area that needs attention, by name.
    public func routineAttentionLines(previous: ConditionReport? = nil) -> [String] {
        routineAreas(previous: previous).filter { !$0.notApplicable && ($0.needsWork == .yes || $0.bondClaim == .yes) }.map { a in
            let note = a.note.trimmingCharacters(in: .whitespacesAndNewlines)
            return note.isEmpty ? a.name : "\(a.name): \(note)"
        }
    }

    /// "2 areas need attention: Kitchen and dining, Bedrooms." or "No problems were recorded."
    public func routineHeadline(previous: ConditionReport? = nil) -> String {
        let names = routineAreas(previous: previous).filter { !$0.notApplicable && ($0.needsWork == .yes || $0.bondClaim == .yes) }.map(\.name)
        if names.isEmpty { return "No problems were recorded." }
        return "\(names.count) area\(names.count == 1 ? " needs" : "s need") attention: \(names.joined(separator: ", "))."
    }
}
