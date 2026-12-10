import Foundation

// Page 1 of the reference reports: who the tenants are, when the lease started (and ends), the rent
// (routine report), when the inspection was and who made it, and where the water meter is and what
// it read. Read from wherever the report keeps each one, asked for once when missing, and kept on
// the property's profile so every later report for the address starts with them.
// Pure Foundation, tested with `swift test`.

public struct FrontDetails: Equatable, Sendable {
    public enum Field: String, CaseIterable, Sendable {
        case tenants, leaseStart, leaseEnd, rent, inspector, waterMeterLocation, waterMeterReading

        /// As the field is labelled where it is asked for.
        public var title: String {
            switch self {
            case .tenants: return "Tenant's name(s)"
            case .leaseStart: return "Lease start date"
            case .leaseEnd: return "Lease end date"
            case .rent: return "Lease amount"
            case .inspector: return "Inspector"
            case .waterMeterLocation: return "Water meter location"
            case .waterMeterReading: return "Water meter reading"
            }
        }
    }

    public var tenants: [String] = []
    public var leaseStart = ""
    public var leaseEnd = ""
    public var rent = ""
    public var inspectionDate = ""
    public var inspector = ""
    public var waterMeterLocation = ""
    public var waterMeterReading = ""

    public init() {}

    /// The fields page 1 of this kind of report prints: the NSW condition report (ingoing and
    /// outgoing) has tenants, lease start, inspection date, inspector and the water meter; the
    /// routine report has tenants, the tenancy's dates and the lease amount; a commercial report
    /// has the lessee, the lease dates and who inspected.
    public static func fields(kind: InspectionKind, commercial: Bool) -> [Field] {
        if commercial { return [.tenants, .leaseStart, .leaseEnd, .inspector] }
        switch kind {
        case .ingoing: return [.tenants, .leaseStart, .inspector, .waterMeterLocation, .waterMeterReading]
        case .outgoing: return [.tenants, .leaseStart, .leaseEnd, .inspector, .waterMeterLocation, .waterMeterReading]
        case .periodic: return [.tenants, .leaseStart, .leaseEnd, .rent, .inspector]
        }
    }

    public func value(_ f: Field) -> String {
        switch f {
        case .tenants: return tenants.joined(separator: ", ")
        case .leaseStart: return leaseStart
        case .leaseEnd: return leaseEnd
        case .rent: return rent
        case .inspector: return inspector
        case .waterMeterLocation: return waterMeterLocation
        case .waterMeterReading: return waterMeterReading
        }
    }

    /// The fields this kind of report prints that are still blank: the only ones asked for.
    public func missing(kind: InspectionKind, commercial: Bool) -> [Field] {
        FrontDetails.fields(kind: kind, commercial: commercial).filter { value($0).trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// "10/07/2026" (or "10/07/26") as the routine report prints it: "Friday 10/07/2026". Text that
    /// isn't a date ("Not known") is printed as it is.
    public static func longDate(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespaces)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_AU_POSIX")
        f.timeZone = TimeZone(identifier: "Australia/Sydney")
        var date: Date?
        if t.range(of: #"^\d{1,2}/\d{1,2}/\d{2}$"#, options: .regularExpression) != nil {
            f.dateFormat = "d/M/yy"
            date = f.date(from: t)
        } else {
            date = PropertyLinker.readDate(t)
        }
        guard let d = date, Calendar(identifier: .gregorian).component(.year, from: d) >= 1900 else { return t }
        f.dateFormat = "EEEE dd/MM/yyyy"
        return f.string(from: d)
    }

    /// "Hanna Margetson; Salim El Saouda" read as two names (commas, semicolons, "and" or "&").
    public static func names(_ text: String) -> [String] {
        var t = text
        for sep in [";", " & ", " and "] { t = t.replacingOccurrences(of: sep, with: ",") }
        return t.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

extension ConditionReport {
    private static func trimmed(_ s: String?) -> String { (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Page 1's details as the report holds them. `inspector` is the name in the app's settings,
    /// used when nobody typed one on the report.
    public func frontDetails(inspector fallback: String = "") -> FrontDetails {
        var f = FrontDetails()
        let e = edgeData
        let r = routine
        f.tenants = tenants.map { $0.name.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if f.tenants.isEmpty { f.tenants = FrontDetails.names(r?.tenantNames ?? "") }
        f.leaseStart = Self.trimmed(capture?.leaseStart)
        if f.leaseStart.isEmpty { f.leaseStart = Self.trimmed(r?.tenancyStart) }
        f.leaseEnd = Self.trimmed(e.leaseEnd)
        if f.leaseEnd.isEmpty { f.leaseEnd = Self.trimmed(r?.tenancyEnd) }
        f.rent = Self.trimmed(e.rent)
        if f.rent.isEmpty { f.rent = Self.trimmed(r?.rentAmount) }
        f.inspectionDate = Self.trimmed(e.inspectedOn)
        if f.inspectionDate.isEmpty {
            let d = DateFormatter()
            d.locale = Locale(identifier: "en_AU_POSIX")
            d.dateFormat = "dd/MM/yyyy"
            f.inspectionDate = d.string(from: createdAt)
        }
        f.inspector = Self.trimmed(e.inspectedBy)
        if f.inspector.isEmpty { f.inspector = Self.trimmed(fallback) }
        f.waterMeterLocation = Self.trimmed(e.waterMeterLocation)
        f.waterMeterReading = Self.trimmed(waterReading)
        return f
    }

    /// Writes one of page 1's details where the report keeps it (and, on a routine report, in its
    /// tenancy box too).
    /// The text is kept as typed (so it can be typed into a field letter by letter); blank clears it.
    public mutating func setFront(_ field: FrontDetails.Field, _ text: String) {
        let v = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : text
        let routineToo = routine != nil || usesRoutineFormat
        switch field {
        case .tenants:
            let names = FrontDetails.names(text)
            var list = tenants
            // Parties already on the report keep their signatures; new names are added, gone ones removed.
            list = list.filter { p in names.contains(p.name.trimmingCharacters(in: .whitespaces)) || p.name.isEmpty && p.signature.isSigned }
            for n in names where !list.contains(where: { $0.name.trimmingCharacters(in: .whitespaces) == n }) { list.append(TenantParty(name: n)) }
            setTenants(list)
            if routineToo { routineData.tenantNames = names.joined(separator: ", ") }
        case .leaseStart:
            captureEdit { $0.leaseStart = v.isEmpty ? nil : v }
            if routineToo { routineData.tenancyStart = v }
        case .leaseEnd:
            editEdge { $0.leaseEnd = v.isEmpty ? nil : v }
            if routineToo { routineData.tenancyEnd = v }
        case .rent:
            editEdge { $0.rent = v.isEmpty ? nil : v }
            if routineToo { routineData.rentAmount = v }
        case .inspector:
            editEdge { $0.inspectedBy = v.isEmpty ? nil : v }
        case .waterMeterLocation:
            editEdge { $0.waterMeterLocation = v.isEmpty ? nil : v }
        case .waterMeterReading:
            waterReading = v
        }
    }
}
