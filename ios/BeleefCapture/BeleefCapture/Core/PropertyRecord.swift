import Foundation

// A property's profile: one per home, keyed by its normalised address, holding every inspection made
// there (ingoing, periodic 1..n, outgoing), the tenancies they belong to and the floor plans of the
// home. Built from the reports and plans saved on the phone, so reports made before profiles existed
// are linked the first time the app opens (`PropertyLinker.link`). Designed to move into the Beleef
// app as is: `beleefPropertyID` is where Beleef's own id for the property goes. Pure Foundation,
// tested with `swift test`.

public struct PropertyRecord: Codable, Equatable, Identifiable, Sendable {
    public static let schemaVersion = 1

    /// "addr:" + the normalised address. Stable while the address is.
    public var id: String
    /// The address as first typed.
    public var address: String
    /// `ConditionReport.addressKey(address)`.
    public var addressKey: String
    /// Beleef's id for this property, once it is known (typed, or set when the Beleef app takes it over).
    public var beleefPropertyID: String?
    public var tenancies: [TenancyRecord]
    /// Every inspection, oldest first.
    public var inspections: [InspectionEntry]
    /// Floor plans (ProjectStore homes) of this address.
    public var floorPlanIDs: [UUID]
    /// Who reports are sent to, remembered from the last send. Nil until known.
    public var landlordName: String?
    public var landlordEmail: String?
    public var tenantEmail: String?
    /// Where the water meter is, from the last report that said so: printed on page 1 of every report.
    public var waterMeterLocation: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(address: String, now: Date = Date()) {
        let key = ConditionReport.addressKey(address)
        self.id = PropertyRecord.id(forAddress: address)
        self.address = address
        self.addressKey = key
        self.tenancies = []
        self.inspections = []
        self.floorPlanIDs = []
        self.createdAt = now
        self.updatedAt = now
    }

    public static func id(forAddress address: String) -> String { "addr:" + ConditionReport.addressKey(address) }

    /// The inspections of one tenancy, oldest first.
    public func inspections(in tenancy: UUID) -> [InspectionEntry] {
        inspections.filter { $0.tenancyID == tenancy }
    }

    /// The tenancy a report belongs to.
    public func tenancy(of reportID: UUID) -> TenancyRecord? {
        guard let entry = inspections.first(where: { $0.reportID == reportID }) else { return nil }
        return tenancies.first { $0.id == entry.tenancyID }
    }

    /// The latest tenancy (the one going on, or the last one).
    public var currentTenancy: TenancyRecord? { tenancies.last }
}

public struct TenancyRecord: Codable, Equatable, Identifiable, Sendable {
    /// The ingoing report's id when there is one, otherwise the first report's: stable across relinking.
    public var id: UUID
    public var tenants: [String]
    /// As written on the reports ("01/02/2026"); a date when it could be read.
    public var start: String
    public var end: String
    public var rent: String
    public var startDate: Date?
    public var endDate: Date?
    public var ingoingReportID: UUID?
    public var outgoingReportID: UUID?
    /// Typed on the property screen: kept as typed when the reports are linked again.
    public var editedByHand: Bool?

    public init(id: UUID, tenants: [String] = [], start: String = "", end: String = "", rent: String = "") {
        self.id = id
        self.tenants = tenants
        self.start = start
        self.end = end
        self.rent = rent
    }

    public var isOpen: Bool { outgoingReportID == nil }
}

public struct InspectionEntry: Codable, Equatable, Identifiable, Sendable {
    public var reportID: UUID
    public var kind: InspectionKind
    /// When the inspection was made.
    public var date: Date
    /// 1, 2, … for periodic inspections within their tenancy; nil otherwise.
    public var ordinal: Int?
    public var tenancyID: UUID?
    /// Finalised (locked) reports only can be relied on as evidence.
    public var finalised: Bool
    /// An ingoing report read from a PDF someone else made.
    public var fromPDF: Bool?

    public var id: UUID { reportID }

    public init(reportID: UUID, kind: InspectionKind, date: Date, ordinal: Int? = nil, tenancyID: UUID? = nil, finalised: Bool = false,
                fromPDF: Bool = false) {
        self.reportID = reportID
        self.kind = kind
        self.date = date
        self.ordinal = ordinal
        self.tenancyID = tenancyID
        self.finalised = finalised
        self.fromPDF = fromPDF ? true : nil
    }

    /// "Ingoing", "Periodic 2", "Outgoing", "Ingoing (from PDF, dated 3 Feb 2024)".
    public var label: String {
        if kind == .periodic { return ordinal.map { "Periodic \($0)" } ?? "Periodic" }
        if kind == .ingoing, fromPDF == true { return kind.title + " (from PDF, dated " + Comparison.dateText(date) + ")" }
        return kind.title
    }
}

/// What the linker needs from a saved report.
public struct LinkableReport: Sendable {
    public var id: UUID
    public var kind: InspectionKind
    public var address: String
    public var date: Date
    public var finalised: Bool
    public var comparedWith: UUID?
    public var tenants: [String]
    public var tenancyStart: String
    public var tenancyEnd: String
    public var rent: String
    public var waterMeterLocation: String = ""
    /// An ingoing report read from a PDF.
    public var fromPDF = false

    public init(id: UUID, kind: InspectionKind, address: String, date: Date, finalised: Bool = false, comparedWith: UUID? = nil,
                tenants: [String] = [], tenancyStart: String = "", tenancyEnd: String = "", rent: String = "") {
        self.id = id
        self.kind = kind
        self.address = address
        self.date = date
        self.finalised = finalised
        self.comparedWith = comparedWith
        self.tenants = tenants
        self.tenancyStart = tenancyStart
        self.tenancyEnd = tenancyEnd
        self.rent = rent
    }

    public init(_ r: ConditionReport) {
        // Page 1's details, wherever the report keeps them (an ingoing report's lease start, a
        // routine report's tenancy box).
        let front = r.frontDetails()
        self.init(id: r.id, kind: r.kind, address: r.address, date: r.createdAt, finalised: r.isLocked, comparedWith: r.comparedWith,
                  tenants: front.tenants, tenancyStart: front.leaseStart, tenancyEnd: front.leaseEnd, rent: front.rent)
        waterMeterLocation = front.waterMeterLocation
        fromPDF = r.kind == .ingoing && r.startFromPDF != nil
    }
}

/// A floor plan the linker can attach by address.
public struct LinkablePlan: Sendable {
    public var id: UUID
    public var address: String
    public init(id: UUID, address: String) {
        self.id = id
        self.address = address
    }
}

public enum PropertyLinker {
    /// Every property, rebuilt from the reports and plans on the phone. What was typed on a property
    /// (Beleef's id, tenancy details edited by hand) is kept from `existing`. Reports without an
    /// address are left out. Properties are ordered by their latest inspection, newest first.
    public static func link(existing: [PropertyRecord], reports: [LinkableReport], plans: [LinkablePlan] = [],
                            now: Date = Date()) -> [PropertyRecord] {
        var byKey: [String: [LinkableReport]] = [:]
        var firstAddress: [String: String] = [:]
        for r in reports.sorted(by: { $0.date < $1.date }) {
            let key = ConditionReport.addressKey(r.address)
            guard !key.isEmpty else { continue }
            byKey[key, default: []].append(r)
            if firstAddress[key] == nil { firstAddress[key] = r.address }
        }
        let old = Dictionary(existing.map { ($0.addressKey, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [PropertyRecord] = []
        for (key, list) in byKey {
            var p = old[key] ?? PropertyRecord(address: firstAddress[key] ?? "", now: now)
            if p.address.isEmpty { p.address = firstAddress[key] ?? "" }
            let (entries, tenancies) = timeline(list, keeping: p.tenancies)
            p.inspections = entries
            p.tenancies = tenancies
            // The meter stays where it is between tenancies: the latest report that says where wins.
            if let meter = list.last(where: { !$0.waterMeterLocation.trimmingCharacters(in: .whitespaces).isEmpty })?.waterMeterLocation {
                p.waterMeterLocation = meter.trimmingCharacters(in: .whitespaces)
            }
            p.floorPlanIDs = plans.filter { ConditionReport.addressKey($0.address) == key }.map(\.id)
            if p != old[key] { p.updatedAt = now }
            out.append(p)
        }
        // A plan with no inspection yet still gets its property, so the home is one place.
        for plan in plans {
            let key = ConditionReport.addressKey(plan.address)
            guard !key.isEmpty, byKey[key] == nil, !out.contains(where: { $0.addressKey == key }) else { continue }
            var p = old[key] ?? PropertyRecord(address: plan.address, now: now)
            p.floorPlanIDs = plans.filter { ConditionReport.addressKey($0.address) == key }.map(\.id)
            p.inspections = []
            out.append(p)
        }
        return out.sorted { ($0.inspections.last?.date ?? $0.createdAt) > ($1.inspections.last?.date ?? $1.createdAt) }
    }

    /// The inspections of one address in date order, split into tenancies: an ingoing report starts a
    /// tenancy and an outgoing one ends it. A periodic or outgoing report with no ingoing before it
    /// starts a tenancy whose beginning is not on the phone. An outgoing report made from an ingoing
    /// one (`comparedWith`) joins that ingoing report's tenancy.
    static func timeline(_ reports: [LinkableReport], keeping old: [TenancyRecord]) -> ([InspectionEntry], [TenancyRecord]) {
        var entries: [InspectionEntry] = []
        var tenancies: [TenancyRecord] = []
        var openIndex: Int?
        var periodicCount: [UUID: Int] = [:]
        for r in reports {
            var index: Int?
            switch r.kind {
            case .ingoing:
                tenancies.append(TenancyRecord(id: r.id))
                tenancies[tenancies.count - 1].ingoingReportID = r.id
                index = tenancies.count - 1
                openIndex = index
            case .periodic, .outgoing:
                if r.kind == .outgoing, let base = r.comparedWith, let i = tenancies.firstIndex(where: { $0.ingoingReportID == base }) {
                    index = i
                } else if let o = openIndex {
                    index = o
                } else {
                    tenancies.append(TenancyRecord(id: r.id))
                    index = tenancies.count - 1
                    openIndex = index
                }
            }
            guard let i = index else { continue }
            if r.kind == .outgoing {
                tenancies[i].outgoingReportID = r.id
                if openIndex == i { openIndex = nil }
            }
            var t = tenancies[i]
            if t.tenants.isEmpty { t.tenants = r.tenants }
            if t.start.isEmpty { t.start = r.tenancyStart }
            if t.end.isEmpty { t.end = r.tenancyEnd }
            if t.rent.isEmpty { t.rent = r.rent }
            tenancies[i] = t
            var ordinal: Int?
            if r.kind == .periodic {
                let n = (periodicCount[t.id] ?? 0) + 1
                periodicCount[t.id] = n
                ordinal = n
            }
            entries.append(InspectionEntry(reportID: r.id, kind: r.kind, date: r.date, ordinal: ordinal, tenancyID: t.id, finalised: r.finalised,
                                           fromPDF: r.fromPDF))
        }
        for i in tenancies.indices {
            if let kept = old.first(where: { $0.id == tenancies[i].id }), kept.editedByHand == true {
                var t = kept
                t.ingoingReportID = tenancies[i].ingoingReportID
                t.outgoingReportID = tenancies[i].outgoingReportID
                tenancies[i] = t
            }
            tenancies[i].startDate = readDate(tenancies[i].start)
            tenancies[i].endDate = readDate(tenancies[i].end)
        }
        return (entries, tenancies)
    }

    /// "01/02/2026", "1/2/26", "2026-02-01" or "1 Feb 2026" as a date. Nil when it can't be read.
    public static func readDate(_ text: String) -> Date? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_AU_POSIX")
        f.timeZone = TimeZone(identifier: "Australia/Sydney")
        for format in ["dd/MM/yyyy", "d/M/yyyy", "d/M/yy", "yyyy-MM-dd", "d MMM yyyy", "d MMMM yyyy"] {
            f.dateFormat = format
            if let d = f.date(from: t) { return d }
        }
        return nil
    }
}
