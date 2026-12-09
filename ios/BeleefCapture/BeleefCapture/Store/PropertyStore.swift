import Foundation

/// Every property's profile, kept on this iPhone at Documents/Properties/properties.json.
///
/// Profiles are rebuilt from the saved reports and floor plans whenever the Inspections tab opens
/// (`sync`), linked by normalised address. The first time, that links every report saved before
/// profiles existed: that is the migration, and it changes nothing in the reports themselves. What
/// was typed on a profile (Beleef's property id, tenancy details) and the AI's opinions on changes
/// are kept in the file. When the Beleef app takes inspections over, this file and the reports'
/// JSON exports are what it imports.
@MainActor
final class PropertyStore: ObservableObject {
    static let shared = PropertyStore()

    @Published private(set) var properties: [PropertyRecord] = []
    /// The AI's view of changes it was asked about, by change id.
    @Published private(set) var verdicts: [String: ChangeVerdict] = [:]

    private struct File: Codable {
        var schemaVersion: Int
        var properties: [PropertyRecord]
        var verdicts: [String: ChangeVerdict]?
    }

    nonisolated static var url: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Properties", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("properties.json")
    }

    init() { load() }

    private func load() {
        guard let data = try? Data(contentsOf: Self.url),
              let file = try? InspectionExport.decoder.decode(File.self, from: data) else { return }
        properties = file.properties
        verdicts = file.verdicts ?? [:]
    }

    private func save() {
        let file = File(schemaVersion: PropertyRecord.schemaVersion, properties: properties, verdicts: verdicts.isEmpty ? nil : verdicts)
        guard let data = try? InspectionExport.encoder.encode(file) else { return }
        try? data.write(to: Self.url, options: .atomic)
    }

    /// Links every report and floor plan to its property. Cheap enough to call whenever the list changes.
    func sync(reports: [ConditionReport], plans: [Project]) {
        let linked = PropertyLinker.link(existing: properties, reports: reports.map(LinkableReport.init),
                                         plans: PracticeRun.linkable(plans).map { LinkablePlan(id: $0.id, address: Self.address(of: $0)) })
        guard linked != properties else { return }
        properties = linked
        save()
    }

    /// Links the reports again, keeping the floor plans already linked (for screens without the plans to hand).
    func sync(reports: [ConditionReport]) {
        let linked = PropertyLinker.link(existing: properties, reports: reports.map(LinkableReport.init),
                                         plans: properties.flatMap { p in p.floorPlanIDs.map { LinkablePlan(id: $0, address: p.address) } })
        guard linked != properties else { return }
        properties = linked
        save()
    }

    /// A floor plan's address on one line.
    static func address(of plan: Project) -> String {
        [plan.addressLine1, plan.addressLine2].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    func property(id: String) -> PropertyRecord? { properties.first { $0.id == id } }

    func property(for report: ConditionReport) -> PropertyRecord? {
        let key = ConditionReport.addressKey(report.address)
        guard !key.isEmpty else { return nil }
        return properties.first { $0.addressKey == key }
    }

    /// Saves what was typed on a property's screen.
    func update(_ p: PropertyRecord) {
        guard let i = properties.firstIndex(where: { $0.id == p.id }) else { return }
        var record = p
        record.updatedAt = Date()
        properties[i] = record
        save()
    }

    func property(forAddress address: String) -> PropertyRecord? {
        let key = ConditionReport.addressKey(address)
        guard !key.isEmpty else { return nil }
        return properties.first { $0.addressKey == key }
    }

    /// Who the reports for this address were last sent to, kept for the next send. Blank values are ignored.
    func rememberContacts(address: String, landlordName: String? = nil, landlordEmail: String? = nil, tenantEmail: String? = nil) {
        let key = ConditionReport.addressKey(address)
        guard !key.isEmpty else { return }
        var p = properties.first { $0.addressKey == key } ?? PropertyRecord(address: address)
        func keep(_ v: String?) -> String? {
            let t = (v ?? "").trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? nil : t
        }
        if let v = keep(landlordName) { p.landlordName = v }
        if let v = keep(landlordEmail) { p.landlordEmail = v }
        if let v = keep(tenantEmail) { p.tenantEmail = v }
        p.updatedAt = Date()
        if let i = properties.firstIndex(where: { $0.id == p.id }) { properties[i] = p } else { properties.append(p) }
        save()
    }

    func setVerdicts(_ found: [String: ChangeVerdict]) {
        guard !found.isEmpty else { return }
        verdicts.merge(found) { _, new in new }
        save()
    }

    // MARK: Comparing

    /// The tenancy's inspections compared in turn. `upTo` leaves out inspections after that report
    /// (an outgoing report's own changes); nil takes the whole tenancy, as the landlord's view does.
    func timeline(for p: PropertyRecord, tenancy: UUID?, upTo report: UUID? = nil, reports: InspectionStore) -> PropertyTimeline {
        let tenancyID = tenancy ?? p.currentTenancy?.id
        var entries = p.inspections.filter { $0.tenancyID == tenancyID }
        if let report, let last = entries.first(where: { $0.reportID == report }) {
            entries = entries.filter { $0.date <= last.date }
        }
        let pairs = entries.compactMap { e in reports.report(e.reportID).map { (point: InspectionPoint(e), report: $0) } }
        var t = Comparison.timeline(pairs)
        t.findings = Comparison.applying(verdicts, to: t.findings)
        return t
    }

    /// The changes to show with a report: since the ingoing report, across its tenancy. An ingoing
    /// report shows everything that came after it; any other report what came up to it. An outgoing
    /// report with no property (no address) is compared with its own start columns.
    func changes(for report: ConditionReport, reports: InspectionStore) -> [Change] {
        guard let p = property(for: report), let entry = p.inspections.first(where: { $0.reportID == report.id }) else {
            return Comparison.applying(verdicts, to: Comparison.compare(nil, report))
        }
        let t = timeline(for: p, tenancy: entry.tenancyID, upTo: report.kind == .ingoing ? nil : report.id, reports: reports)
        if t.findings.isEmpty, report.kind == .outgoing {
            return Comparison.applying(verdicts, to: Comparison.compare(nil, report, afterPoint: InspectionPoint(entry)))
        }
        return t.findings
    }
}
