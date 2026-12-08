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
                   "fence", "gate", "clothesline", "letter box", "letterbox", "gutter", "paving", "bins", "roof"]) { return .exterior }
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
    /// The photo on the cover. Nil picks the first outside or entrance photo.
    public var coverPhoto: UUID?
    /// Photos taken off the report by hand.
    public var hiddenPhotos: [UUID]?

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

    /// A one or two sentence note made from what was recorded on the rows: what needs attention
    /// first, otherwise what the video said, otherwise "Satisfactory" when everything was checked.
    static func routineNote(items: [ReportItem], phase: ReportPhase) -> String {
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
            let parts = s.comment.components(separatedBy: "; ").map(clean).filter { !$0.isEmpty }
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
        func unique(_ list: [String]) -> [String] {
            var seen = Set<String>()
            return list.filter { seen.insert(normalise($0)).inserted }
        }
        func sentence(_ list: [String]) -> String {
            let first = list.joined(separator: "; ")
            return first.prefix(1).uppercased() + first.dropFirst() + "."
        }
        let bad = unique(problems)
        if !bad.isEmpty { return sentence(Array(bad.prefix(2))) + (bad.count > 2 ? " \(bad.count - 2) more noted." : "") }
        let good = unique(said)
        if !good.isEmpty { return sentence(Array(good.prefix(2))) }
        return anyChecked ? "Satisfactory. Clean, undamaged and working." : ""
    }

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
        var used = Set<String>()
        var out: [RoutineAreaView] = []
        for area in data.areas {
            let g = groups[area.id]
            // Rows marked N/A or not inspected say nothing about the area.
            let items = (g?.items ?? []).filter { !isRowNotApplicable($0) && !isNotInspected($0) }
            let auto = ConditionReport.routineNote(items: items, phase: phase)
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
            let note = area.note ?? auto
            var changed = area.changed
            if changed == .unset {
                if let then = before[area.id], !then.notApplicable {
                    changed = then.hasProblems != problems ? .yes : .no
                } else {
                    changed = .no
                }
            }
            let needs = area.needsWork == .unset ? (problems ? .yes : .no) : area.needsWork
            // Photos: by hand first, then the rows that need attention, then the rest. Each picture once,
            // and not two frames from the same moment of the video.
            var candidates = area.photos ?? []
            let ordered = items.filter { $0.state(phase).needsAttention } + items.filter { !$0.state(phase).needsAttention }
            for item in ordered { candidates += item.photos.filter { $0.phase == phase } }
            candidates += g?.loose ?? []
            let replaced = Set(candidates.compactMap(\.markupOf))
            var chosen: [ReportPhoto] = []
            for p in candidates where chosen.count < ConditionReport.routinePhotoLimit {
                if hidden.contains(p.id) || replaced.contains(p.id) || used.contains(p.fileName) { continue }
                if let t = p.time, chosen.contains(where: { q in q.time.map { abs($0 - t) < 1.5 } ?? false }) { continue }
                used.insert(p.fileName)
                chosen.append(p)
            }
            out.append(RoutineAreaView(id: area.id, kind: area.kind, name: area.name, note: note,
                                       noteIsAutomatic: area.note == nil, changed: changed, needsWork: needs,
                                       bondClaim: area.bondClaim == .unset ? .no : area.bondClaim,
                                       notApplicable: area.notApplicable ?? autoNA, rooms: g?.rooms ?? [],
                                       photos: chosen, hasProblems: problems))
        }
        return out
    }

    /// Areas still without a note (and not N/A). Finalise waits for none.
    public var routineMissing: [String] {
        routineAreas().filter { !$0.isComplete }.map(\.name)
    }

    /// The recommendations as printed: what was typed, or one line per area that needs work or may
    /// be claimed against the bond.
    public func routineRecommendations(_ areas: [RoutineAreaView]) -> String {
        if let typed = routineData.recommendations { return typed }
        var lines: [String] = []
        for a in areas where !a.notApplicable && (a.needsWork == .yes || a.bondClaim == .yes) {
            let what = a.note.trimmingCharacters(in: .whitespacesAndNewlines)
            let tag = a.bondClaim == .yes ? (a.needsWork == .yes ? "Needs work, potential bond claim" : "Potential bond claim") : "Needs work"
            lines.append("\(a.name) (\(tag)): \(what.isEmpty ? "see photos" : what)")
        }
        return lines.isEmpty ? "No work is needed at this time. The property is being well maintained." : lines.joined(separator: "\n")
    }

    /// The photo on the cover: the one chosen, else the first outside photo, else the first from the
    /// living areas (usually the entrance), else any photo.
    public func routineCoverPhoto(_ areas: [RoutineAreaView]) -> ReportPhoto? {
        if let chosen = routineData.coverPhoto {
            let all = rooms.flatMap { $0.items.flatMap(\.photos) + $0.loosePhotos } + routineData.areas.flatMap { $0.photos ?? [] }
            if let p = all.first(where: { $0.id == chosen }) { return p }
        }
        for kind in [RoutineAreaKind.exterior, .living] {
            if let p = areas.first(where: { $0.kind == kind })?.photos.first { return p }
        }
        return areas.first { !$0.photos.isEmpty }?.photos.first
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
