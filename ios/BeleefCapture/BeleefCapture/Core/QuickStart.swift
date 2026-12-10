import Foundation

// The one Start button: an address and what to do there. Everything else is worked out from what
// the phone already knows about the address (its property record and earlier reports), or from
// last time's choices. Pure Foundation, tested with `swift test`.

/// What Start is asked to do at the address.
public enum StartJob: String, Codable, CaseIterable, Identifiable, Sendable {
    case floorPlan, inspection, both
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .floorPlan: return "Floor plan"
        case .inspection: return "Inspection"
        case .both: return "Both"
        }
    }

    /// A LiDAR scan is made.
    public var scans: Bool { self != .inspection }
    /// An inspection report is made.
    public var inspects: Bool { self != .floorPlan }
}

/// The inspection kind Start picks for an address, and the one-tap alternatives worth showing.
public struct KindGuess: Equatable, Sendable {
    public var kind: InspectionKind
    /// Shown beside the guess. Empty when there is nothing to ask.
    public var alternatives: [InspectionKind]
    /// Why, in a few words: "First inspection here".
    public var reason: String

    public init(kind: InspectionKind, alternatives: [InspectionKind] = [], reason: String) {
        self.kind = kind
        self.alternatives = alternatives
        self.reason = reason
    }
}

public enum StartInference {
    /// No inspection at the address yet: ingoing. A tenancy going on: periodic, with outgoing beside
    /// it (outgoing first once the tenancy's end date is two weeks off or past). The last tenancy
    /// ended: ingoing for the next one.
    public static func kind(for property: PropertyRecord?, now: Date = Date()) -> KindGuess {
        guard let p = property, !p.inspections.isEmpty, let tenancy = p.currentTenancy else {
            return KindGuess(kind: .ingoing, reason: "First inspection here")
        }
        guard tenancy.isOpen else {
            return KindGuess(kind: .ingoing, alternatives: [.periodic], reason: "The last tenancy has ended")
        }
        if let end = tenancy.endDate ?? PropertyLinker.readDate(tenancy.end), end.timeIntervalSince(now) < 14 * 86_400 {
            return KindGuess(kind: .outgoing, alternatives: [.periodic], reason: "The tenancy ends soon")
        }
        return KindGuess(kind: .periodic, alternatives: [.outgoing], reason: "Tenancy in progress")
    }

    /// Addresses to offer under the field: the properties on the phone, newest first, matching what
    /// has been typed (every word of it), at most `limit`.
    public static func recentAddresses(_ properties: [PropertyRecord], matching typed: String = "", limit: Int = 5) -> [String] {
        let words = typed.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        var seen = Set<String>()
        var out: [String] = []
        for p in properties where !p.address.trimmingCharacters(in: .whitespaces).isEmpty {
            guard seen.insert(p.addressKey).inserted else { continue }
            let text = p.address.lowercased()
            guard words.allSatisfy({ text.contains($0) }) else { continue }
            out.append(p.address)
            if out.count == limit { break }
        }
        return out
    }
}

// MARK: - Repeat visits

/// What a new report at a known address starts with.
public struct VisitPrefill: Equatable, Sendable {
    public var layout: PropertyLayout?
    public var tenants: [String] = []
    public var tenancyStart = ""
    public var tenancyEnd = ""
    public var rent = ""
    public var landlordName = ""
    public var landlordEmail = ""
    public var tenantEmail = ""
    public var inspectedBy = ""
    /// Where the water meter is: the property's, whatever the tenancy.
    public var waterMeterLocation = ""
    /// The address has been inspected or planned on this phone before.
    public var isRepeat = false

    public init() {}

    /// A remembered layout: the layout sheet is skipped ("Same layout as last time · Change").
    public var skipsLayout: Bool { layout != nil }
}

public enum RepeatVisit {
    /// Everything known about the address for a new `kind` report. A new tenancy (an ingoing report)
    /// starts with no tenants, dates or rent; the landlord, the layout and who inspects carry over.
    /// What was typed on the property (tenancy edited by hand, contacts) wins over older reports.
    public static func prefill(address: String, kind: InspectionKind, property: PropertyRecord?, reports: [ConditionReport],
                               rememberedLayout: PropertyLayout?, inspector: String = "") -> VisitPrefill {
        var out = VisitPrefill()
        let key = ConditionReport.addressKey(address)
        let same = key.isEmpty ? [] : reports.filter { ConditionReport.addressKey($0.address) == key }.sorted { $0.createdAt > $1.createdAt }
        out.isRepeat = !same.isEmpty || property != nil
        out.layout = rememberedLayout
        func pick(_ value: (ConditionReport) -> String) -> String {
            for r in same {
                let v = value(r).trimmingCharacters(in: .whitespaces)
                if !v.isEmpty { return v }
            }
            return ""
        }
        out.landlordEmail = property?.landlordEmail ?? ""
        if out.landlordEmail.isEmpty { out.landlordEmail = pick { $0.routineData.landlordEmail } }
        out.landlordName = property?.landlordName ?? ""
        if out.landlordName.isEmpty { out.landlordName = pick { $0.edgeData.landlordName ?? "" } }
        out.inspectedBy = pick { $0.edgeData.inspectedBy ?? "" }
        if out.inspectedBy.isEmpty { out.inspectedBy = inspector.trimmingCharacters(in: .whitespaces) }
        out.waterMeterLocation = (property?.waterMeterLocation ?? "").trimmingCharacters(in: .whitespaces)
        if out.waterMeterLocation.isEmpty { out.waterMeterLocation = pick { $0.edgeData.waterMeterLocation ?? "" } }
        // A new tenancy: nobody from the last one carries over.
        let carriesTenancy = kind != .ingoing && property?.currentTenancy?.isOpen != false
        guard carriesTenancy else { return out }
        out.tenantEmail = property?.tenantEmail ?? ""
        if let t = property?.currentTenancy {
            out.tenants = t.tenants
            out.tenancyStart = t.start
            out.tenancyEnd = t.end
            out.rent = t.rent
        }
        if out.tenants.isEmpty {
            out.tenants = same.first { !$0.tenants.isEmpty }?.tenants.map(\.name).filter { !$0.isEmpty } ?? []
        }
        if out.tenants.isEmpty {
            out.tenants = pick { $0.routineData.tenantNames }.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        if out.tenancyStart.isEmpty { out.tenancyStart = pick { $0.frontDetails().leaseStart } }
        if out.tenancyEnd.isEmpty { out.tenancyEnd = pick { $0.frontDetails().leaseEnd } }
        if out.rent.isEmpty { out.rent = pick { $0.frontDetails().rent } }
        return out
    }
}

extension ConditionReport {
    /// Fills only what is still blank on a new report from a repeat visit's prefill. The layout is
    /// applied when there is one and the report is not commercial.
    public mutating func applyPrefill(_ p: VisitPrefill) {
        if let layout = p.layout, !isCommercial { applyLayout(layout) }
        var data = routineData
        let before = data
        if data.tenantNames.isEmpty { data.tenantNames = p.tenants.joined(separator: ", ") }
        if data.tenancyStart.isEmpty { data.tenancyStart = p.tenancyStart }
        if data.tenancyEnd.isEmpty { data.tenancyEnd = p.tenancyEnd }
        if data.rentAmount.isEmpty { data.rentAmount = p.rent }
        if data.landlordEmail.isEmpty { data.landlordEmail = p.landlordEmail }
        if data != before || (routine == nil && usesRoutineFormat) { routine = data }
        // Page 1 of an ingoing or outgoing report: the lease start and the water meter's place.
        if (capture?.leaseStart ?? "").isEmpty, !p.tenancyStart.isEmpty { captureEdit { $0.leaseStart = p.tenancyStart } }
        editEdge { e in
            if (e.waterMeterLocation ?? "").isEmpty, !p.waterMeterLocation.isEmpty { e.waterMeterLocation = p.waterMeterLocation }
            if (e.leaseEnd ?? "").isEmpty, !p.tenancyEnd.isEmpty { e.leaseEnd = p.tenancyEnd }
            if (e.rent ?? "").isEmpty, !p.rent.isEmpty { e.rent = p.rent }
        }
        editEdge { e in
            if (e.tenants ?? []).isEmpty, !p.tenants.isEmpty { e.tenants = p.tenants.map { TenantParty(name: $0) } }
            if (e.inspectedBy ?? "").isEmpty, !p.inspectedBy.isEmpty { e.inspectedBy = p.inspectedBy }
            if (e.landlordName ?? "").isEmpty, !p.landlordName.isEmpty { e.landlordName = p.landlordName }
        }
    }
}

// MARK: - Sending

/// A file that can be sent.
public enum SendDocument: String, Codable, Sendable {
    case fullReport, landlordSummary, floorPlan
}

public enum SendTarget: String, Sendable {
    case landlord, tenant, beleef, share
}

/// One tap on the Ready screen: who it goes to, what goes, and where.
public struct SendRow: Equatable, Identifiable, Sendable {
    public var target: SendTarget
    public var title: String
    public var documents: [SendDocument]
    /// Put in Mail's To line. Empty when not known yet (Mail then asks).
    public var email: String
    public var enabled: Bool
    /// "Coming soon" on a row that can't be used yet.
    public var note: String
    public var id: String { target.rawValue }
}

public enum SendPlanner {
    /// The documents each person gets. The landlord (and Beleef, and Share): the summary and the full
    /// report of a periodic or outgoing inspection, the full report of an ingoing one, and the floor plan. The tenant: the
    /// ingoing or outgoing report only, never a periodic one and never the floor plan on its own.
    public static func documents(for target: SendTarget, kind: InspectionKind?, hasPlan: Bool) -> [SendDocument] {
        var out: [SendDocument] = []
        switch target {
        case .landlord, .beleef, .share:
            if let kind {
                if kind != .ingoing { out.append(.landlordSummary) }
                out.append(.fullReport)
            }
            if hasPlan { out.append(.floorPlan) }
        case .tenant:
            if let kind, kind != .periodic { out = [.fullReport] }
        }
        return out
    }

    /// The rows, in order: landlord, tenant (ingoing and outgoing only), Save to Beleef, Share.
    public static func rows(kind: InspectionKind?, hasPlan: Bool, landlordName: String, landlordEmail: String,
                            tenants: [String], tenantEmail: String, uploadReady: Bool) -> [SendRow] {
        var out: [SendRow] = []
        let landlord = landlordName.trimmingCharacters(in: .whitespaces)
        out.append(SendRow(target: .landlord, title: landlord.isEmpty ? "Send to landlord" : "Send to landlord (\(landlord))",
                           documents: documents(for: .landlord, kind: kind, hasPlan: hasPlan),
                           email: landlordEmail.trimmingCharacters(in: .whitespaces), enabled: true, note: ""))
        if let kind, kind != .periodic {
            let names = tenants.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let who = names.isEmpty ? "" : " (\(names.joined(separator: ", ")))"
            out.append(SendRow(target: .tenant, title: "Send to tenant" + who, documents: documents(for: .tenant, kind: kind, hasPlan: hasPlan),
                               email: tenantEmail.trimmingCharacters(in: .whitespaces), enabled: true, note: ""))
        }
        out.append(SendRow(target: .beleef, title: "Save to Beleef", documents: documents(for: .beleef, kind: kind, hasPlan: hasPlan),
                           email: "", enabled: uploadReady, note: uploadReady ? "" : "Coming soon"))
        out.append(SendRow(target: .share, title: "Share…", documents: documents(for: .share, kind: kind, hasPlan: hasPlan),
                           email: "", enabled: true, note: ""))
        return out
    }
}

// MARK: - Progress

public enum ProgressPercent {
    /// Share done, 0 to 100, rounded down so 100 only when nothing is left.
    public static func of(done: Int, left: Int) -> Int {
        let total = done + left
        guard total > 0, left > 0 else { return 100 }
        return min(99, Int((Double(max(done, 0)) / Double(total) * 100).rounded(.down)))
    }

    /// A plan: each room counts as done, each question still open as left.
    public static func plan(rooms: Int, openQuestions: Int) -> Int { of(done: rooms, left: openQuestions) }
}

extension ConditionReport {
    /// How complete the report is: rows answered, or areas noted on a routine report.
    public func progressPercent(previous: ConditionReport? = nil) -> Int {
        if usesRoutineFormat {
            let areas = routineAreas(previous: previous)
            let done = areas.filter(\.isComplete).count
            return ProgressPercent.of(done: done, left: areas.count - done)
        }
        return fillPercent
    }
}
