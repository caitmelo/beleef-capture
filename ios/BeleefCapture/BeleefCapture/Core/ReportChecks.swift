import Foundation

// Smoke alarm and meter checks, the tenant's sign-off, what changed since the last report,
// photo pairs for rows that got worse, and the room-by-room prompts for guided filming.
// Pure Foundation, so it is tested with `swift test`.

public struct SmokeAlarmCheck: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var location: String
    public var present: Tri
    public var working: Tri
    /// The date it was last tested, as typed.
    public var tested: String
    /// A still of the alarm from the video, in the report's photos folder.
    public var photo: String?
    /// Found in the video rather than typed in.
    public var fromVideo: Bool?
    /// Seconds into the walk-through where the video shows it best, when the AI saw it.
    public var videoTime: Double?

    public init(id: UUID = UUID(), location: String = "", present: Tri = .unset, working: Tri = .unset, tested: String = "") {
        self.id = id
        self.location = location
        self.present = present
        self.working = working
        self.tested = tested
    }

    public var isDone: Bool { present != .unset && (present == .no || working != .unset) }
}

public struct MeterCheck: Codable, Equatable, Sendable {
    public var reading: String
    /// File name of a photo of the meter, in the report's photos folder.
    public var photo: String?
    public var notApplicable: Bool
    /// Seconds into the walk-through where the video shows the meter best, when the AI saw it.
    public var videoTime: Double?

    public init(reading: String = "", photo: String? = nil, notApplicable: Bool = false) {
        self.reading = reading
        self.photo = photo
        self.notApplicable = notApplicable
    }
}

/// The "Checks" card at the top of every report.
public struct ReportChecks: Codable, Equatable, Sendable {
    public var alarms: [SmokeAlarmCheck]
    public var alarmsNotApplicable: Bool
    /// The water reading itself is the form's own meter field; this holds its photo and "not applicable".
    public var water: MeterCheck
    public var electricity: MeterCheck
    public var gas: MeterCheck

    public init(alarms: [SmokeAlarmCheck] = [SmokeAlarmCheck()], alarmsNotApplicable: Bool = false,
                water: MeterCheck = MeterCheck(), electricity: MeterCheck = MeterCheck(), gas: MeterCheck = MeterCheck()) {
        self.alarms = alarms
        self.alarmsNotApplicable = alarmsNotApplicable
        self.water = water
        self.electricity = electricity
        self.gas = gas
    }
}

public struct TenantRoomAnswer: Codable, Equatable, Sendable {
    public var room: String
    public var agrees: Tri
    public var comment: String

    public init(room: String, agrees: Tri = .unset, comment: String = "") {
        self.room = room
        self.agrees = agrees
        self.comment = comment
    }
}

/// What the tenant said when the phone was handed to them to sign.
public struct TenantSignOffRecord: Codable, Equatable, Sendable {
    public var name: String
    public var signedAt: Date?
    public var rooms: [TenantRoomAnswer]

    public init(name: String = "", signedAt: Date? = nil, rooms: [TenantRoomAnswer] = []) {
        self.name = name
        self.signedAt = signedAt
        self.rooms = rooms
    }

    public func answer(for room: String) -> TenantRoomAnswer? { rooms.first { $0.room == room } }

    public mutating func set(_ answer: TenantRoomAnswer) {
        if let i = rooms.firstIndex(where: { $0.room == answer.room }) { rooms[i] = answer } else { rooms.append(answer) }
    }

    /// Every room has an answer: agreed, or a comment.
    public func isComplete(for names: [String]) -> Bool {
        names.allSatisfy { name in
            guard let a = answer(for: name) else { return false }
            return a.agrees == .yes || !a.comment.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }
}

/// One line of "what changed since last time".
public struct ReportChange: Equatable, Sendable {
    public enum Kind: String, Sendable { case worse, better, newDamage }
    public var kind: Kind
    public var room: String
    public var item: String
    public var before: String
    public var now: String
    /// A photo from this inspection, if the row has one.
    public var photo: ReportPhoto?
}

/// One step of guided filming.
public struct GuidedStep: Equatable, Sendable {
    public var room: String
    public var prompt: String
}

extension ConditionReport {
    // MARK: Checks

    public var checkList: ReportChecks {
        get { checks ?? ReportChecks() }
        set { checks = newValue }
    }

    /// The water meter reading for this inspection: the form's own START or END field.
    public var waterReading: String {
        get { phase == .start ? meterStart : meterEnd }
        set { if phase == .start { meterStart = newValue } else { meterEnd = newValue } }
    }

    /// What still has to be filled in on the Checks card before the report can be finalised.
    public var missingChecks: [String] {
        // A routine visit needs only a note (or N/A) for each area: no smoke alarms or meters.
        if kind == .periodic { return [] }
        let c = checkList
        var out: [String] = []
        if !c.alarmsNotApplicable, c.alarms.isEmpty || c.alarms.contains(where: { !$0.isDone }) { out.append("Smoke alarms") }
        func blank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespaces).isEmpty }
        // A meter that could not be reached is dealt with: the report says "no access" and why.
        if !c.water.notApplicable, blank(waterReading), !meterNoAccess("water") { out.append("Water meter") }
        if !c.electricity.notApplicable, blank(c.electricity.reading), !meterNoAccess("electricity") { out.append("Electricity meter") }
        if !c.gas.notApplicable, blank(c.gas.reading), !meterNoAccess("gas") { out.append("Gas meter") }
        return out
    }

    // MARK: Photo pairs

    /// For a row that got worse: the picture from the start of the tenancy and the one from the end.
    /// The row's own photos first; failing that, the nearest start photo taken in the same room.
    public func comparisonPhotos(room: ReportRoom, item: ReportItem) -> (before: ReportPhoto?, after: ReportPhoto?) {
        let after = item.photos.first { $0.phase == .end && $0.labelShown }
        if let before = item.photos.first(where: { $0.phase == .start && $0.labelShown }) { return (before, after) }
        let candidates = room.items.flatMap(\.photos).filter { $0.phase == .start } + room.loosePhotos.filter { $0.phase == .start }
        guard let after, let ax = after.planX, let ay = after.planY else { return (nil, after) }
        let placed = candidates.filter { $0.planX != nil && $0.planY != nil }
        let nearest = placed.min { a, b in
            let da = (a.planX! - ax) * (a.planX! - ax) + (a.planY! - ay) * (a.planY! - ay)
            let db = (b.planX! - ax) * (b.planX! - ax) + (b.planY! - ay) * (b.planY! - ay)
            return da < db
        }
        return (nearest, after)
    }

    // MARK: What changed

    /// Rows that changed. An outgoing report that carries the start answers is compared with itself;
    /// anything else is compared with `previous`, the last report for the same address, row by row.
    public func changes(since previous: ConditionReport?) -> [ReportChange] {
        var out: [ReportChange] = []
        func better(_ before: ItemState, _ now: ItemState) -> Bool {
            func fixed(_ b: Tri, _ n: Tri) -> Bool { b == .no && n == .yes }
            return fixed(before.clean, now.clean) || fixed(before.undamaged, now.undamaged) || fixed(before.working, now.working)
        }
        func text(_ s: ItemState) -> String { [s.words, s.comment].filter { !$0.isEmpty }.joined(separator: ". ") }
        for room in rooms {
            let old = previous?.rooms.first { $0.name.lowercased() == room.name.lowercased() }
            for item in room.items {
                let now = item.state(phase)
                var before: ItemState?
                if hasComparison {
                    before = item.start
                } else if let match = old?.items.first(where: { $0.name.lowercased() == item.name.lowercased() }), let previous {
                    before = match.state(previous.phase)
                }
                // Only a photo whose row name was checked against the picture goes beside the row's name.
                let photo = item.photos.first { $0.phase == phase && $0.labelShown }
                if let before, before.isChecked {
                    if now.isWorse(than: before) {
                        out.append(ReportChange(kind: .worse, room: room.name, item: item.title, before: text(before), now: text(now), photo: photo))
                    } else if better(before, now) {
                        out.append(ReportChange(kind: .better, room: room.name, item: item.title, before: text(before), now: text(now), photo: photo))
                    }
                } else if now.undamaged == .no, previous != nil || hasComparison {
                    out.append(ReportChange(kind: .newDamage, room: room.name, item: item.title, before: "", now: text(now), photo: photo))
                }
            }
        }
        return out
    }

    /// One sentence for the top of the landlord's summary.
    public func landlordHeadline(changes: [ReportChange], hadPrevious: Bool) -> String {
        let bad = attentionCount
        // Each item is named, not only counted.
        let named = applicableRooms.flatMap { room in
            room.items.filter { $0.state(phase).needsAttention }.map { $0.name == ConditionReport.periodicRow ? room.name : "\(room.name) \u{00B7} \($0.title)" }
        }
        let list = named.prefix(8).joined(separator: ", ") + (named.count > 8 ? " and \(named.count - 8) more" : "")
        let state = bad == 0 ? "No problems were recorded." : "\(bad) item\(bad == 1 ? "" : "s") need\(bad == 1 ? "s" : "") attention: \(list)."
        guard hadPrevious || hasComparison else { return state + " This is the first report for this address on this iPhone." }
        let worse = changes.filter { $0.kind != .better }.count, better = changes.filter { $0.kind == .better }.count
        if worse == 0 && better == 0 { return state + " Nothing has changed since the last report." }
        return state + " Since the last report: \(worse) worse or newly damaged, \(better) improved."
    }

    // MARK: Guided filming

    /// One prompt per room, in the order of the form: "Now film the kitchen: benches, oven, sink".
    public var guidedSteps: [GuidedStep] {
        rooms.map { room in
            let things = room.items.map(\.name).filter { $0.lowercased() != "other" }.prefix(4)
                .map { $0.components(separatedBy: "/").first ?? $0 }
            let name = room.name.lowercased()
            let list = things.isEmpty ? "walls, floor and ceiling" : things.joined(separator: ", ")
            return GuidedStep(room: room.name, prompt: "Now film the \(name): \(list)")
        }
    }
}
