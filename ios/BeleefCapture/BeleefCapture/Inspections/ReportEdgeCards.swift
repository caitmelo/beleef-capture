import SwiftUI
import UIKit

// The parts of a real inspection the printed form has no box for: what to look at before finalising,
// who was there, what was handed over, and the small controls under each row.

private func smallChip(_ title: String, on: Bool) -> some View {
    Text(title).font(.system(size: 12, weight: .semibold))
        .foregroundStyle(on ? Color.white : Theme.ink)
        .padding(.horizontal, 10).frame(height: 28)
        .background(on ? Theme.ink : Theme.paper, in: Capsule())
}

private func edgeField(_ placeholder: String, text: Binding<String>) -> some View {
    TextField(placeholder, text: text, axis: .vertical)
        .font(.system(size: 13))
        .lineLimit(1...3)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
}

/// Under each row: where the answer came from, "not tested", the fair-wear note, the tenant's view,
/// and moving the finding to the row it belongs on.
struct ItemEdgeBar: View {
    @ObservedObject var model: ReportModel
    var roomID: UUID
    var item: ReportItem
    var showTenant: Bool
    var locked: Bool

    private var report: ConditionReport { model.report }
    private var hasFinding: Bool {
        let s = item.state(report.phase)
        return s.isChecked || !s.comment.isEmpty || item.photos.contains { $0.phase == report.phase }
    }

    var body: some View {
        let fromVideo = report.isAIFilled(item)
        let canWork = ConditionReport.asksWorking(item.name)
        let worse = report.kind == .outgoing && item.gotWorse
        let tenantNote = report.tenantNote(item)
        if fromVideo || canWork || worse || hasFinding || showTenant || tenantNote != nil {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if fromVideo {
                        Text("AI").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 6).frame(height: 18).background(Theme.muted, in: Capsule())
                        Text("Filled in from the video").font(.caption).foregroundStyle(Theme.muted)
                        Button { confirm() } label: { smallChip("Confirm", on: false) }.buttonStyle(.plain)
                    }
                    if canWork {
                        Button { model.report.setNotTested(!report.isNotTested(item), item: item.id) } label: {
                            smallChip("Not tested", on: report.isNotTested(item))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                    if hasFinding { moveMenu }
                }
                if worse {
                    edgeField("Fair wear and tear? Add a note", text: Binding(
                        get: { model.report.wearNote(item) },
                        set: { model.report.setWearNote($0, item: item.id) }))
                }
                if showTenant || tenantNote != nil {
                    edgeField("Tenant's comment on this row", text: Binding(
                        get: { model.report.tenantNote(item)?.comment ?? "" },
                        set: { text in
                            var note = model.report.tenantNote(item) ?? TenantRowNote()
                            note.comment = text
                            model.report.setTenantNote(note, item: item.id)
                        }))
                }
            }
            .padding(.leading, 22).padding(.trailing, 4)
            .disabled(locked)
        }
    }

    private func confirm() {
        model.report.setAIFilled(false, item: item.id)
        model.report.setUncertain(false, item: item.id)
    }

    /// "Move to…": the finding was put on the wrong row or in the wrong room.
    private var moveMenu: some View {
        Menu {
            ForEach(report.rooms) { room in
                Menu(room.name) {
                    ForEach(room.items.filter { $0.id != item.id }) { target in
                        Button(target.title) {
                            if model.report.moveFinding(from: item.id, toRoom: room.id, item: target.id) {
                                model.show("Moved to \(room.name): \(target.title)")
                            }
                        }
                    }
                }
            }
        } label: {
            smallChip("Move to…", on: false)
        }
    }
}

/// What to look at before finalising. Reminders only: nothing here stops the report being finished.
struct ReportRemindersCard: View {
    @ObservedObject var model: ReportModel

    var body: some View {
        let lines = model.report.finaliseReminders + pairingLines
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Before you finalise").font(.system(size: 15, weight: .semibold))
                ForEach(lines, id: \.self) { line in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.circle").font(.system(size: 13)).foregroundStyle(Theme.muted)
                        Text(line).font(.footnote).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("These are reminders. You can still finalise.").font(.caption).foregroundStyle(Theme.muted)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line))
        }
    }

    /// Rooms that are new since the ingoing report, or were on it and are no longer listed.
    private var pairingLines: [String] {
        guard model.report.kind == .outgoing, let id = model.report.comparedWith, let earlier = model.store.report(id) else { return [] }
        let m = model.report.roomMatches(against: earlier)
        var out: [String] = []
        if !m.new.isEmpty { out.append("New since the ingoing report, so nothing to compare with: " + m.new.joined(separator: ", ")) }
        if !m.gone.isEmpty { out.append("On the ingoing report but no longer listed: " + m.gone.joined(separator: ", ")) }
        return out
    }
}

/// Who inspected, every tenant on the lease, and the form's own reminder about returning a copy.
struct ReportPeopleCard: View {
    @ObservedObject var model: ReportModel
    @State private var signingTenant: TenantParty?
    @State private var signingLandlord = false

    private var edge: ReportEdgeData { model.report.edge ?? ReportEdgeData() }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("People")
            LabeledField(title: "Inspected by", text: text(\.inspectedBy), placeholder: "Name")
            LabeledField(title: "Inspected on", text: text(\.inspectedOn), placeholder: "dd/mm/yyyy")

            ForEach(model.report.tenants) { tenant in
                tenantCard(tenant)
            }
            Button {
                model.report.setTenants(model.report.tenants + [TenantParty()])
            } label: {
                Label(model.report.tenants.isEmpty ? "Add a tenant" : "Add another tenant", systemImage: "plus")
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink)
            }

            LabeledField(title: "Landlord's name (if signing)", text: text(\.landlordName), placeholder: "Name")
            Button { signingLandlord = true } label: {
                signatureBox(edge.landlord, id: "landlord", title: "Landlord")
            }
            .buttonStyle(.plain)

            if model.report.kind == .ingoing, !model.report.isCommercial {
                VStack(alignment: .leading, spacing: 4) {
                    if let due = ConditionReport.returnBy(given: model.report.tenantReceivedCopyOn) {
                        Text("Tenant's copy is due back by \(due)").font(.system(size: 14, weight: .semibold))
                        Text("Counted as 7 days from the date the tenant received the report (\(model.report.tenantReceivedCopyOn)). The form counts from the day the tenant takes possession, so check that date.")
                            .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    Text("From the form: \u{201C}\(ConditionReport.returnCopyWording)\u{201D}")
                        .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(.top, 10)
        .sheet(item: $signingTenant) { tenant in
            SignatureSheet(title: tenant.name.isEmpty ? "Tenant" : tenant.name) { image in sign(tenant, image) }
        }
        .sheet(isPresented: $signingLandlord) {
            SignatureSheet(title: "Landlord") { image in
                let saved = save(image, name: "signature-landlord.png")
                model.report.editEdge { $0.landlord = saved }
            }
        }
    }

    private func text(_ path: WritableKeyPath<ReportEdgeData, String?>) -> Binding<String> {
        Binding(get: { (model.report.edge ?? ReportEdgeData())[keyPath: path] ?? "" },
                set: { value in model.report.editEdge { $0[keyPath: path] = value.isEmpty ? nil : value } })
    }

    private func update(_ tenant: TenantParty, _ change: (inout TenantParty) -> Void) {
        var list = model.report.tenants
        guard let i = list.firstIndex(where: { $0.id == tenant.id }) else { return }
        change(&list[i])
        model.report.setTenants(list)
    }

    private func save(_ image: UIImage?, name: String) -> ReportSignature? {
        guard let image, let data = image.pngData() else { return nil }
        try? data.write(to: InspectionStore.signatureURL(model.id, name), options: .atomic)
        return ReportSignature(fileName: name, date: ReportModel.today)
    }

    private func sign(_ tenant: TenantParty, _ image: UIImage?) {
        let saved = save(image, name: "signature-tenant-\(tenant.id.uuidString).png")
        update(tenant) {
            $0.signature = saved ?? ReportSignature()
            if saved != nil {
                $0.notSigned = ""
                $0.notSignedOn = ""
            }
        }
    }

    private func signatureBox(_ signature: ReportSignature?, id: String, title: String) -> some View {
        VStack(spacing: 6) {
            if let name = signature?.fileName, let image = UIImage(contentsOfFile: InspectionStore.signatureURL(model.id, name).path) {
                Image(uiImage: image).resizable().scaledToFit().frame(height: 48)
                Text("\(title) · \(signature?.date ?? "")").font(.caption).foregroundStyle(Theme.muted)
            } else {
                Text("Tap to sign: \(title.lowercased())").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 70)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.muted.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
    }

    private func tenantCard(_ tenant: TenantParty) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("Tenant's name", text: Binding(get: { tenant.name }, set: { name in update(tenant) { $0.name = name } }))
                    .font(.system(size: 15, weight: .medium))
                Button { model.report.setTenants(model.report.tenants.filter { $0.id != tenant.id }) } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted).frame(width: 30, height: 30)
                }
                .accessibilityLabel("Remove tenant")
            }
            Button { signingTenant = tenant } label: {
                signatureBox(tenant.signature, id: tenant.id.uuidString, title: tenant.name.isEmpty ? "Tenant" : tenant.name)
            }
            .buttonStyle(.plain)
            if !tenant.signature.isSigned {
                HStack(spacing: 6) {
                    Text("No signature:").font(.caption).foregroundStyle(Theme.muted)
                    ForEach(TenantParty.reasons, id: \.self) { reason in
                        Button {
                            update(tenant) {
                                let on = $0.notSigned != reason
                                $0.notSigned = on ? reason : ""
                                $0.notSignedOn = on ? ReportModel.today : ""
                            }
                        } label: { smallChip(reason, on: tenant.notSigned == reason) }
                        .buttonStyle(.plain)
                    }
                }
                if !tenant.notSigned.isEmpty {
                    Text("Recorded \(tenant.notSignedOn). The report can still be finalised.").font(.caption).foregroundStyle(Theme.muted)
                }
            }
            edgeField("This tenant's comments", text: Binding(get: { tenant.comment }, set: { text in update(tenant) { $0.comment = text } }))
        }
        .padding(12)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line))
    }
}

/// What comes with the property: furniture, keys, pets, garden, bins; and whether it is lived in.
struct ReportPropertyCard: View {
    @ObservedObject var model: ReportModel

    private var edge: ReportEdgeData { model.report.edge ?? ReportEdgeData() }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Keys and remotes")
            ForEach(edge.keys ?? []) { key in
                HStack(spacing: 8) {
                    TextField("Front door key", text: Binding(get: { key.kind }, set: { v in editKey(key) { $0.kind = v } }))
                        .font(.system(size: 14))
                    Stepper("\(key.count)", value: Binding(get: { key.count }, set: { v in editKey(key) { $0.count = max(0, v) } }), in: 0...50)
                        .font(.system(size: 14, weight: .semibold)).fixedSize()
                    Button { model.report.editEdge { $0.keys = ($0.keys ?? []).filter { $0.id != key.id } } } label: {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted).frame(width: 30, height: 30)
                    }
                    .accessibilityLabel("Remove")
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(KeyItem.suggestions.filter { s in !(edge.keys ?? []).contains { $0.kind == s } }, id: \.self) { s in
                        Button { model.report.editEdge { $0.keys = ($0.keys ?? []) + [KeyItem(kind: s)] } } label: { smallChip("+ " + s, on: false) }
                            .buttonStyle(.plain)
                    }
                    Button { model.report.editEdge { $0.keys = ($0.keys ?? []) + [KeyItem()] } } label: { smallChip("+ Other", on: false) }
                        .buttonStyle(.plain)
                }
            }

            sectionTitle("Furniture and equipment (if furnished)")
            ForEach(edge.inventory ?? []) { thing in
                VStack(spacing: 6) {
                    HStack(spacing: 8) {
                        TextField("Item", text: Binding(get: { thing.name }, set: { v in editThing(thing) { $0.name = v } }))
                            .font(.system(size: 14, weight: .medium))
                        Stepper("\(thing.count)", value: Binding(get: { thing.count }, set: { v in editThing(thing) { $0.count = max(0, v) } }), in: 0...200)
                            .font(.system(size: 14, weight: .semibold)).fixedSize()
                        Button { model.report.editEdge { $0.inventory = ($0.inventory ?? []).filter { $0.id != thing.id } } } label: {
                            Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted).frame(width: 30, height: 30)
                        }
                        .accessibilityLabel("Remove")
                    }
                    edgeField("Condition", text: Binding(get: { thing.condition }, set: { v in editThing(thing) { $0.condition = v } }))
                }
                .padding(12)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            Button { model.report.editEdge { $0.inventory = ($0.inventory ?? []) + [InventoryItem()] } } label: {
                Label("Add an item", systemImage: "plus").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink)
            }

            sectionTitle("Also note")
            ForEach(ReportEdgeData.siteNoteHeadings, id: \.self) { heading in
                LabeledField(title: heading, text: Binding(
                    get: { (model.report.edge ?? ReportEdgeData()).siteNotes?[heading] ?? "" },
                    set: { value in
                        model.report.editEdge {
                            var notes = $0.siteNotes ?? [:]
                            notes[heading] = value.isEmpty ? nil : value
                            $0.siteNotes = notes.isEmpty ? nil : notes
                        }
                    }), placeholder: heading == "Pets" ? "None, or what and how many" : "Condition")
            }

            Toggle(isOn: Binding(get: { edge.blurFaces ?? false }, set: { on in model.report.editEdge { $0.blurFaces = on ? true : nil } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Blur faces in report photos").font(.system(size: 15))
                    Text("For a home that is lived in. Faces are blurred in the PDF; your own photos are not changed.")
                        .font(.caption).foregroundStyle(Theme.muted)
                }
            }
            .tint(Theme.ink)
            .padding(12)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(.top, 10)
    }

    private func editKey(_ key: KeyItem, _ change: (inout KeyItem) -> Void) {
        model.report.editEdge {
            var list = $0.keys ?? []
            guard let i = list.firstIndex(where: { $0.id == key.id }) else { return }
            change(&list[i])
            $0.keys = list
        }
    }

    private func editThing(_ thing: InventoryItem, _ change: (inout InventoryItem) -> Void) {
        model.report.editEdge {
            var list = $0.inventory ?? []
            guard let i = list.firstIndex(where: { $0.id == thing.id }) else { return }
            change(&list[i])
            $0.inventory = list
        }
    }
}

/// Before filming: is there room and battery for it, and a reminder about a home that is lived in.
struct FilmingReadiness: View {
    @State private var lines: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines, id: \.self) { line in
                Label(line, systemImage: "exclamationmark.triangle").font(.footnote.weight(.medium)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Is someone living here? Avoid filming people and personal papers. Faces can be blurred in the report (Blur faces, on the report).")
                .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { lines = FilmingReadiness.check() }
    }

    /// A ten-minute walk-through is about a gigabyte of video.
    static func check() -> [String] {
        var out: [String] = []
        let home = URL(fileURLWithPath: NSHomeDirectory())
        if let free = (try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage {
            let gb = Double(free) / 1_000_000_000
            if gb < 0.5 {
                out.append("This iPhone is almost full (\(String(format: "%.1f", gb)) GB free). Free up space before filming or the video may stop.")
            } else if gb < 2 {
                out.append("Storage is low (\(String(format: "%.1f", gb)) GB free). A long walk-through may not fit.")
            }
        }
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        if level >= 0, level < 0.2, UIDevice.current.batteryState != .charging, UIDevice.current.batteryState != .full {
            out.append("Battery is at \(Int((level * 100).rounded()))%. Filming uses a lot of power.")
        }
        return out
    }
}
