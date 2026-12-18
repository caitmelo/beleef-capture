import SwiftUI
import UIKit

// The parts of a real inspection the printed form has no box for: what to look at before finalising,
// who was there, what was handed over, and the small controls under each row.

private func smallChip(_ title: String, on: Bool) -> some View {
    Text(title).font(.system(.caption, weight: .semibold))
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(on ? Color.white : Theme.ink)
        .padding(.horizontal, 10).frame(height: 28)
        .background(on ? Theme.ink : Theme.paper, in: Capsule())
}

private func edgeField(_ placeholder: String, text: Binding<String>) -> some View {
    TextField(placeholder, text: text, axis: .vertical)
        .font(.system(.footnote))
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

    private var fromVideo: Bool { report.isAIFilled(item) }
    private var canWork: Bool { ConditionReport.asksWorking(item.name) }
    private var worse: Bool { report.kind == .outgoing && item.gotWorse }
    private var tenantNote: TenantRowNote? { report.tenantNote(item) }
    private var marked: Bool { report.isNotInspected(item) || report.isRowNotApplicable(item) }
    private var hasAnything: Bool {
        fromVideo || canWork || worse || hasFinding || showTenant || tenantNote != nil || marked || !report.isComplete(item)
            || report.isCheck(item) || ConditionReport.asksKeys(item)
    }
    @State private var takingTenantPhoto = false

    /// The Keys column (doors, windows, gates, the letterbox), and "check" on a row the AI wasn't sure about.
    @ViewBuilder
    private var keysAndCheck: some View {
        if ConditionReport.asksKeys(item) {
            let keys = report.keysAnswer(item)
            Button { model.report.cycleKeys(item.id) } label: {
                smallChip(keys == .unset ? "Keys" : "Keys \(keys.letter)", on: keys != .unset)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Keys: \(keys == .unset ? "not set" : keys.letter)")
        }
        if report.isCheck(item) {
            Button { model.report.setCheck(false, item: item.id) } label: {
                Label("check", systemImage: "eye").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain)
            .accessibilityHint("The AI wasn't sure about this row. Tap once you have checked it.")
        }
    }

    var body: some View {
        if hasAnything {
            VStack(alignment: .leading, spacing: 6) {
                // The chips wrap onto a second line on a narrow screen, never cut off.
                FlowLayout(spacing: 6) {
                    if fromVideo {
                        HStack(spacing: 6) {
                            Text("AI").font(.system(.caption, weight: .bold)).foregroundStyle(.white)
                                .padding(.horizontal, 6).frame(height: 18).background(Theme.muted, in: Capsule())
                            Text("Filled in from the video").font(.caption).foregroundStyle(Theme.muted)
                                .lineLimit(1).fixedSize()
                        }
                        .frame(height: 28)
                        Button { confirm() } label: { smallChip("Confirm", on: false) }.buttonStyle(.plain)
                    }
                    if canWork {
                        Button { model.report.setNotTested(!report.isNotTested(item), item: item.id) } label: {
                            smallChip("Not tested", on: report.isNotTested(item))
                        }
                        .buttonStyle(.plain)
                    }
                    keysAndCheck
                    if hasFinding { moveMenu }
                }
                if marked || !report.isComplete(item) {
                    // Answers for a row that can't be Yes or No: never a blank on the finished report.
                    HStack(spacing: 6) {
                        if !report.isNotInspected(item) {
                            Button { model.report.setRowNotApplicable(!report.isRowNotApplicable(item), item: item.id) } label: {
                                smallChip("N/A", on: report.isRowNotApplicable(item))
                            }
                            .buttonStyle(.plain)
                        }
                        Button { model.report.setNotInspected(!report.isNotInspected(item), item: item.id) } label: {
                            smallChip("Not inspected", on: report.isNotInspected(item))
                        }
                        .buttonStyle(.plain)
                        Spacer(minLength: 0)
                    }
                }
                if worse {
                    edgeField("Fair wear and tear? Add a note", text: Binding(
                        get: { model.report.wearNote(item) },
                        set: { model.report.setWearNote($0, item: item.id) }))
                }
                if showTenant || tenantNote != nil {
                    HStack(alignment: .top, spacing: 8) {
                        edgeField("\(report.partyWord)'s comment on this row", text: Binding(
                            get: { model.report.tenantNote(item)?.comment ?? "" },
                            set: { text in
                                var note = model.report.tenantNote(item) ?? TenantRowNote()
                                note.comment = text
                                model.report.setTenantNote(note, item: item.id)
                            }))
                        if let photo = tenantNote?.photo {
                            PhotoThumb(reportID: model.id, photo: photo)
                                .contextMenu {
                                    Button("Remove", systemImage: "trash", role: .destructive) {
                                        var note = model.report.tenantNote(item) ?? TenantRowNote()
                                        note.photo = nil
                                        model.remove(UndoLabels.removed("photo")) { $0.setTenantNote(note, item: item.id) }
                                    }
                                }
                        } else {
                            Button { takingTenantPhoto = true } label: {
                                Image(systemName: "camera").font(.system(.subheadline)).foregroundStyle(Theme.ink).frame(width: 34, height: 34)
                                    .background(Theme.paper, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Add the \(report.partyWord.lowercased())'s photo")
                        }
                    }
                }
            }
            .padding(.leading, 22).padding(.trailing, 4)
            .disabled(locked)
            .sheet(isPresented: $takingTenantPhoto) {
                CameraPicker { image in
                    guard let photo = InspectionStore.addPhoto(image, to: model.id, time: nil, phase: report.phase,
                                                               caption: "\(report.partyWord)'s photo") else { return }
                    var note = model.report.tenantNote(item) ?? TenantRowNote()
                    note.photo = photo
                    model.report.setTenantNote(note, item: item.id)
                }
                .ignoresSafeArea()
            }
        }
    }

    private func confirm() {
        model.report.setAIFilled(false, item: item.id)
        model.report.setUncertain(false, item: item.id)
    }

    /// "Move to…": the finding was put on the wrong row or in the wrong room.
    private var moveMenu: some View {
        Menu {
            Button("Move row up", systemImage: "arrow.up") { model.report.moveItem(item.id, by: -1) }
            Button("Move row down", systemImage: "arrow.down") { model.report.moveItem(item.id, by: 1) }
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
                Text("Before you finalise").font(.system(.subheadline, weight: .semibold))
                ForEach(lines, id: \.self) { line in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.circle").font(.system(.footnote)).foregroundStyle(Theme.muted)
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
        // Rooms are paired by name and then by where they sit on the plan, so a renamed room is not "new".
        let m = model.report.roomDifferences(against: earlier)
        var out: [String] = []
        if !m.renamed.isEmpty { out.append("Renamed since the ingoing report: " + m.renamed.joined(separator: "; ")) }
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
            LabeledField(title: "Inspected by", text: inspectedBy, placeholder: "Name")
            LabeledField(title: "Inspected on", text: inspectedOn, placeholder: "dd/mm/yyyy")
            if model.report.kind != .periodic {
                // Page 1 prints the lease dates for commercial premises too; a water meter only for a home.
                LabeledField(title: "Lease start", text: leaseStart, placeholder: "dd/mm/yyyy")
                if model.report.kind == .outgoing || model.report.isCommercial {
                    LabeledField(title: "Lease end", text: front(.leaseEnd), placeholder: "dd/mm/yyyy")
                }
                if !model.report.isCommercial {
                    LabeledField(title: "Water meter location", text: front(.waterMeterLocation), placeholder: "Front garden, left of the driveway")
                }
            }
            // Page 1 of the report prints these; only what is still blank is asked for. What is typed
            // is kept on the property, so the next report at this address starts with it.
            let missing = model.report.frontDetails(inspector: InspectorProfile.name)
                .missing(kind: model.report.kind, commercial: model.report.isCommercial)
            if !missing.isEmpty {
                Text("Still needed for page 1: " + missing.map(\.title).joined(separator: ", ") + ".")
                    .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }

            ForEach(model.report.tenants) { tenant in
                tenantCard(tenant)
            }
            Button {
                model.report.setTenants(model.report.tenants + [TenantParty()])
            } label: {
                Label(model.report.tenants.isEmpty ? "Add a \(party.lowercased())" : "Add another \(party.lowercased())", systemImage: "plus")
                    .font(.system(.subheadline, weight: .medium)).foregroundStyle(Theme.ink)
            }

            LabeledField(title: "\(owner)'s name (if signing)", text: landlordName, placeholder: "Name")
            Button { signingLandlord = true } label: {
                signatureBox(edge.landlord, id: "landlord", title: owner)
            }
            .buttonStyle(.plain)

            if model.report.kind == .ingoing, !model.report.isCommercial {
                VStack(alignment: .leading, spacing: 4) {
                    if let due = ConditionReport.returnBy(given: model.report.tenantReceivedCopyOn) {
                        Text("Tenant's copy is due back by \(due)").font(.system(.subheadline, weight: .semibold))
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
            SignatureSheet(title: tenant.name.isEmpty ? party : tenant.name) { image in sign(tenant, image) }
        }
        .sheet(isPresented: $signingLandlord) {
            SignatureSheet(title: owner) { image in
                let saved = save(image, name: "signature-landlord.png")
                model.report.editEdge { $0.landlord = saved }
            }
        }
    }

    /// "Tenant" on a residential report, "Lessee" on a commercial one; and "Landlord" or "Lessor".
    private var party: String { model.report.partyWord }
    private var owner: String { model.report.ownerWord }

    private var inspectedBy: Binding<String> {
        Binding(get: { model.report.edgeData.inspectedBy ?? "" },
                set: { value in model.report.editEdge { $0.inspectedBy = value.isEmpty ? nil : value } })
    }

    /// One of page 1's details, read and written where the report keeps it.
    private func front(_ field: FrontDetails.Field) -> Binding<String> {
        Binding(get: { model.report.frontDetails().value(field) },
                set: { value in model.report.setFront(field, value) })
    }

    private var leaseStart: Binding<String> {
        Binding(get: { model.report.capture?.leaseStart ?? "" },
                set: { value in model.report.captureEdit { $0.leaseStart = value.isEmpty ? nil : value } })
    }

    private var inspectedOn: Binding<String> {
        Binding(get: { model.report.edgeData.inspectedOn ?? "" },
                set: { value in model.report.editEdge { $0.inspectedOn = value.isEmpty ? nil : value } })
    }

    private var landlordName: Binding<String> {
        Binding(get: { model.report.edgeData.landlordName ?? "" },
                set: { value in model.report.editEdge { $0.landlordName = value.isEmpty ? nil : value } })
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
                Text("Tap to sign: \(title.lowercased())").font(.system(.subheadline, weight: .medium)).foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 70)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.muted.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
    }

    private func tenantCard(_ tenant: TenantParty) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("\(party)'s name", text: Binding(get: { tenant.name }, set: { name in update(tenant) { $0.name = name } }))
                    .font(.system(.subheadline, weight: .medium))
                Button { model.report.setTenants(model.report.tenants.filter { $0.id != tenant.id }) } label: {
                    Image(systemName: "xmark").font(.system(.caption, weight: .semibold)).foregroundStyle(Theme.muted).frame(width: 30, height: 30)
                }
                .accessibilityLabel("Remove \(party.lowercased())")
            }
            Button { signingTenant = tenant } label: {
                signatureBox(tenant.signature, id: tenant.id.uuidString, title: tenant.name.isEmpty ? party : tenant.name)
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
            edgeField("This \(party.lowercased())'s comments", text: Binding(get: { tenant.comment }, set: { text in update(tenant) { $0.comment = text } }))
        }
        .padding(12)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line))
    }
}

/// What comes with the property: furniture, keys, pets, garden, bins; and whether it is lived in.
struct ReportPropertyCard: View {
    @ObservedObject var model: ReportModel
    /// Which key, item or note a photo is being taken for.
    @State private var photoFor: SitePhotoTarget?

    private var edge: ReportEdgeData { model.report.edge ?? ReportEdgeData() }

    private var addLocation: Binding<Bool> {
        Binding(get: { model.report.edgeData.addLocation ?? false },
                set: { on in
                    model.report.editEdge { $0.addLocation = on ? true : nil }
                    if on { PhotoLocation.shared.turnOn() } else { PhotoLocation.shared.turnOff() }
                })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Keys and remotes")
            ForEach(edge.keys ?? []) { key in
                HStack(spacing: 8) {
                    TextField("Front door key", text: Binding(get: { key.kind }, set: { v in editKey(key) { $0.kind = v } }))
                        .font(.system(.subheadline))
                    Stepper("\(key.count)", value: Binding(get: { key.count }, set: { v in editKey(key) { $0.count = max(0, v) } }), in: 0...50)
                        .font(.system(.subheadline, weight: .semibold)).fixedSize()
                    Button { model.report.editEdge { $0.keys = ($0.keys ?? []).filter { $0.id != key.id } } } label: {
                        Image(systemName: "xmark").font(.system(.caption, weight: .semibold)).foregroundStyle(Theme.muted).frame(width: 30, height: 30)
                    }
                    .accessibilityLabel("Remove")
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                SitePhotoStrip(model: model, key: key.id.uuidString) { photoFor = SitePhotoTarget(key: key.id.uuidString) }
                    .padding(.leading, 12)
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
                            .font(.system(.subheadline, weight: .medium))
                        Stepper("\(thing.count)", value: Binding(get: { thing.count }, set: { v in editThing(thing) { $0.count = max(0, v) } }), in: 0...200)
                            .font(.system(.subheadline, weight: .semibold)).fixedSize()
                        Button { model.report.editEdge { $0.inventory = ($0.inventory ?? []).filter { $0.id != thing.id } } } label: {
                            Image(systemName: "xmark").font(.system(.caption, weight: .semibold)).foregroundStyle(Theme.muted).frame(width: 30, height: 30)
                        }
                        .accessibilityLabel("Remove")
                    }
                    edgeField("Condition", text: Binding(get: { thing.condition }, set: { v in editThing(thing) { $0.condition = v } }))
                    SitePhotoStrip(model: model, key: thing.id.uuidString) { photoFor = SitePhotoTarget(key: thing.id.uuidString) }
                }
                .padding(12)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            Button { model.report.editEdge { $0.inventory = ($0.inventory ?? []) + [InventoryItem()] } } label: {
                Label("Add an item", systemImage: "plus").font(.system(.subheadline, weight: .medium)).foregroundStyle(Theme.ink)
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
                SitePhotoStrip(model: model, key: heading) { photoFor = SitePhotoTarget(key: heading) }
                    .padding(.leading, 4)
            }

            sectionTitle("Meters that could not be reached")
            ForEach(ConditionReport.meterNames, id: \.self) { meter in
                VStack(alignment: .leading, spacing: 6) {
                    Text(meter.prefix(1).uppercased() + meter.dropFirst() + " meter").font(.system(.subheadline, weight: .medium))
                    MeterAccessRow(model: model, meter: meter)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            Toggle(isOn: addLocation) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add location to photos").font(.system(.subheadline))
                    Text("Photos you take from now on carry where they were taken, in the caption and in the file. Stills from the video do not.")
                        .font(.caption).foregroundStyle(Theme.muted)
                }
            }
            .tint(Theme.ink)
            .padding(12)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Toggle(isOn: Binding(get: { edge.blurFaces ?? false }, set: { on in model.report.editEdge { $0.blurFaces = on ? true : nil } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Blur faces in report photos").font(.system(.subheadline))
                    Text("For a home that is lived in. Faces are blurred in the PDF; your own photos are not changed.")
                        .font(.caption).foregroundStyle(Theme.muted)
                }
            }
            .tint(Theme.ink)
            .padding(12)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(.top, 10)
        .sheet(item: $photoFor) { target in
            CameraPicker { image in
                let place = model.report.edgeData.addLocation == true ? PhotoLocation.shared.coordinate : nil
                guard let photo = InspectionStore.addPhoto(image, to: model.id, time: nil, phase: model.report.phase, location: place) else { return }
                model.report.addSitePhoto(photo, key: target.key)
            }
            .ignoresSafeArea()
        }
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
