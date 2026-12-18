import SwiftUI

struct PropertyRoute: Identifiable, Hashable {
    var id: String
}

/// A property's profile: its Beleef id, its tenancies, and every inspection in order, Ingoing →
/// Periodic 1 … → Outgoing, each opening its report. "Changes since ingoing" opens the landlord's view.
struct PropertyScreen: View {
    let propertyID: String
    @EnvironmentObject private var store: InspectionStore
    @ObservedObject private var properties = PropertyStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var openReport: UUID?
    @State private var changes: ChangesRoute?
    @State private var editing: TenancyRecord?
    @State private var beleefID = ""
    /// "Use an ingoing report from a PDF" is open.
    @State private var fromPDF = false

    private var property: PropertyRecord? { properties.property(id: propertyID) }

    var body: some View {
        VStack(spacing: 0) {
            PropertyTopBar(address: property?.address ?? "Property") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let p = property {
                        idCard(p)
                        ForEach(p.tenancies.reversed()) { t in
                            TenancyCard(property: p, tenancy: t, open: { openReport = $0 },
                                        showChanges: { changes = ChangesRoute(propertyID: p.id, tenancyID: t.id) },
                                        edit: { editing = t })
                        }
                        plansLine(p)
                        // Someone else did the ingoing: their PDF becomes this property's ingoing report.
                        Button("Use an ingoing report from a PDF") { fromPDF = true }
                            .buttonStyle(SecondaryButton())
                    } else {
                        Text("This property has no inspections on this iPhone.").foregroundStyle(Theme.muted)
                    }
                }
                .padding(14)
                .padding(.bottom, 30)
            }
        }
        .background(Theme.paper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $openReport) { id in ConditionReportScreen(reportID: id) }
        .navigationDestination(item: $changes) { route in ChangesScreen(route: route) }
        .sheet(item: $editing) { t in
            TenancyEditSheet(tenancy: t) { saved in save(tenancy: saved) }
        }
        .sheet(isPresented: $fromPDF) {
            IngoingPDFSheet(address: property?.address ?? "", store: store) { report in
                properties.sync(reports: store.reports)
                openReport = report.id
            }
        }
        .onAppear {
            properties.sync(reports: store.reports)
            beleefID = property?.beleefPropertyID ?? ""
        }
    }

    private func idCard(_ p: PropertyRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Beleef property ID").font(.system(.footnote, weight: .semibold)).foregroundStyle(Theme.muted)
            TextField("Not linked yet", text: $beleefID)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(.horizontal, 12).frame(height: 42)
                .background(Theme.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .onSubmit { saveID(p) }
            Text("Every inspection of this address is kept here. The ID links it to the property in Beleef once it is known.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .cardStyle()
        .onDisappear { saveID(p) }
    }

    private func plansLine(_ p: PropertyRecord) -> some View {
        let n = p.floorPlanIDs.count
        return Label(n == 0 ? "No floor plan of this address yet" : "\(n) floor plan\(n == 1 ? "" : "s") of this address in Floor plans",
                     systemImage: "square.split.bottomrightquarter")
            .font(.footnote).foregroundStyle(Theme.muted)
    }

    private func saveID(_ p: PropertyRecord) {
        let typed = beleefID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed != (p.beleefPropertyID ?? "") else { return }
        var record = p
        record.beleefPropertyID = typed.isEmpty ? nil : typed
        properties.update(record)
    }

    private func save(tenancy: TenancyRecord) {
        guard var p = property, let i = p.tenancies.firstIndex(where: { $0.id == tenancy.id }) else { return }
        var t = tenancy
        t.editedByHand = true
        t.startDate = PropertyLinker.readDate(t.start)
        t.endDate = PropertyLinker.readDate(t.end)
        p.tenancies[i] = t
        properties.update(p)
    }
}

private struct PropertyTopBar: View {
    var address: String
    var back: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: back) {
                Image(systemName: "chevron.left").font(.system(.body, weight: .semibold)).frame(width: 40, height: 40)
            }
            .accessibilityLabel("Inspections")
            VStack(alignment: .leading, spacing: 0) {
                Text(address).font(.system(.callout, weight: .semibold)).lineLimit(1)
                Text("Property").font(.footnote).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Color.white)
        .overlay(alignment: .bottom) { Divider() }
        .foregroundStyle(Theme.ink)
    }
}

/// One tenancy: who, when and the rent, then its inspections in order.
private struct TenancyCard: View {
    var property: PropertyRecord
    var tenancy: TenancyRecord
    var open: (UUID) -> Void
    var showChanges: () -> Void
    var edit: () -> Void
    @EnvironmentObject private var store: InspectionStore

    private var entries: [InspectionEntry] { property.inspections(in: tenancy.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(tenancy.isOpen ? "Current tenancy" : "Tenancy").font(Theme.title(20))
                Spacer()
                Button("Edit", action: edit).font(.system(.subheadline, weight: .medium))
            }
            details
            ForEach(Array(entries.enumerated()), id: \.element.id) { n, e in
                InspectionRow(entry: e, report: store.report(e.reportID), first: n == 0) { open(e.reportID) }
            }
            if entries.count > 1 || entries.contains(where: { $0.kind == .outgoing }) {
                Button("Changes since ingoing", action: showChanges).buttonStyle(PrimaryButton())
            }
        }
        .padding(14)
        .cardStyle()
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(tenancy.tenants.isEmpty ? "Tenants not recorded" : tenancy.tenants.joined(separator: ", "))
                .font(.system(.subheadline, weight: .medium))
            let dates = [tenancy.start, tenancy.end].map { $0.isEmpty ? "…" : $0 }.joined(separator: " to ")
            Text("\(dates)\(tenancy.rent.isEmpty ? "" : " · " + tenancy.rent)").font(.footnote).foregroundStyle(Theme.muted)
        }
    }
}

/// "Periodic 2 · 14 Mar 2027 · Finalised", opening the report.
private struct InspectionRow: View {
    var entry: InspectionEntry
    var report: ConditionReport?
    var first: Bool
    var open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(.subheadline, weight: .semibold)).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.label).font(.system(.callout, weight: .semibold))
                    Text(detail).font(.footnote).foregroundStyle(Theme.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(report == nil)
    }

    private var icon: String {
        switch entry.kind {
        case .ingoing: return "arrow.down.to.line"
        case .periodic: return "calendar"
        case .outgoing: return "arrow.up.to.line"
        }
    }

    private var detail: String {
        var parts = [Comparison.dateText(entry.date)]
        if entry.finalised { parts.append("Finalised") }
        if let r = report { parts.append(r.usesRoutineFormat ? r.routineHeadline() : r.summary) } else { parts.append("Report not on this iPhone") }
        return parts.joined(separator: " · ")
    }
}

/// Tenants, dates and rent, typed by hand. Kept as typed when the reports are linked again.
private struct TenancyEditSheet: View {
    @State var tenancy: TenancyRecord
    var save: (TenancyRecord) -> Void
    @State private var tenants = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Tenants") { TextField("Names, separated by commas", text: $tenants) }
                Section("Tenancy") {
                    TextField("Start (dd/mm/yyyy)", text: $tenancy.start)
                    TextField("End (dd/mm/yyyy)", text: $tenancy.end)
                    TextField("Rent", text: $tenancy.rent)
                }
            }
            .navigationTitle("Tenancy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { done() } }
            }
            .onAppear { tenants = tenancy.tenants.joined(separator: ", ") }
        }
    }

    private func done() {
        tenancy.tenants = tenants.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        save(tenancy)
        dismiss()
    }
}

/// The heading over an address's reports on the Inspections list: opens the property.
struct PropertyHeader: View {
    var address: String
    var count: Int
    var open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 6) {
                Image(systemName: "house").font(.footnote.weight(.semibold))
                Text("\(address) · \(count) report\(count == 1 ? "" : "s")").font(.footnote.weight(.semibold)).lineLimit(1)
                Spacer()
                Text("Property").font(.footnote.weight(.semibold))
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            }
            .foregroundStyle(Theme.muted)
            .padding(.top, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
