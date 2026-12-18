import SwiftUI
import UIKit

/// Where a photo for an appliance comes from: the walk-through or the camera.
struct AppliancePhotoTarget: Identifiable {
    var record: UUID
    var plate: Bool
    var source: AddTarget.Source
    var id: String { "\(record.uuidString)-\(plate)-\(source)" }
}

/// The appliance register on the report: one row per appliance, with what its plate, service tag and
/// safety sticker said, and on an outgoing or periodic report the ingoing unit beside it (same unit,
/// replaced, missing, new). Every row can be edited: a serial typed where the video couldn't read it,
/// a photo of the plate taken again from the video, an appliance added by hand.
struct ApplianceRegisterCard: View {
    @ObservedObject var model: ReportModel
    var locked: Bool
    @State private var open: UUID?
    @State private var adding: AppliancePhotoTarget?

    private var report: ConditionReport { model.report }

    var body: some View {
        let lines = report.applianceLines
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Appliance register").font(.system(.body, weight: .bold))
                Spacer()
                if !locked { addMenu }
            }
            Text(subtitle).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if lines.isEmpty {
                Text("No appliances recorded yet. Film each appliance's data plate and any service tag, or add one here.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(lines) { line in
                lineView(line)
            }
        }
        .foregroundStyle(Theme.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .cardStyle()
        .sheet(item: $adding) { target in
            switch target.source {
            case .video:
                VideoFramePicker(reportID: model.id, length: report.videoSeconds) { image, time in attach(image, time: time, to: target) }
            case .camera:
                CameraPicker { image in attach(image, time: nil, to: target) }.ignoresSafeArea()
            }
        }
    }

    private var subtitle: String {
        if report.comparesAppliances {
            guard let base = report.applianceBaseline else {
                return "No ingoing report was found for this address, so there is nothing to compare with."
            }
            if base.records.isEmpty { return "Compared with the ingoing inspection on \(base.dateText), which recorded no appliances." }
            return "Compared with the ingoing inspection on \(base.dateText). Ages are as of today."
        }
        return "Each appliance supplied, with its data plate as read. Blank where nothing was seen; \"Not readable\" where the plate couldn't be read."
    }

    private var addMenu: some View {
        Menu {
            ForEach(ApplianceKind.allCases) { kind in
                Button(kind.title) { add(kind) }
            }
        } label: {
            Label("Add", systemImage: "plus").font(.system(.subheadline, weight: .semibold))
        }
    }

    // MARK: One line

    @ViewBuilder
    private func lineView(_ line: ApplianceComparison) -> some View {
        let shown = line.current ?? line.baseline
        VStack(alignment: .leading, spacing: 6) {
            Button {
                guard let c = line.current, !locked else { return }
                withAnimation(.snappy(duration: 0.2)) { open = open == c.id ? nil : c.id }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title(shown)).font(.system(.subheadline, weight: .semibold)).multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    if let status = line.status { statusBadge(status) }
                    if line.current != nil, !locked {
                        Image(systemName: "chevron.down").font(.system(.caption, weight: .bold)).foregroundStyle(Theme.muted)
                            .rotationEffect(.degrees(open == line.current?.id ? 180 : 0))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let c = line.current { facts(c) }
            if line.status != nil {
                Text(report.applianceStatusText(line)).font(.caption).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                evidence(line)
            } else if let c = line.current {
                photoStrip(c)
            }
            if line.current == nil, let b = line.baseline, !locked {
                Button("It's still here: add it") { addBack(b) }
                    .font(.system(.footnote, weight: .semibold)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(Theme.paper, in: Capsule())
                    .buttonStyle(.plain)
            }
            if let c = line.current, open == c.id, !locked {
                ApplianceEditor(record: binding(c.id), hasVideo: report.hasVideo, reportID: model.id,
                                photo: { plate, source in adding = AppliancePhotoTarget(record: c.id, plate: plate, source: source) },
                                remove: { removeRecord(c) })
            }
        }
        .padding(12)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(line.status == .replaced || line.status == .missing ? Theme.ink : Theme.line, lineWidth: line.status == .replaced || line.status == .missing ? 1.5 : 1))
    }

    private func title(_ r: ApplianceRecord?) -> String {
        guard let r else { return "Appliance" }
        return r.location.isEmpty ? r.title : "\(r.title) · \(r.location)"
    }

    private func statusBadge(_ status: ApplianceStatus) -> some View {
        let strong = status == .replaced || status == .missing
        return Text(status.title)
            .font(.system(.caption, weight: .semibold))
            .foregroundStyle(strong ? Color.white : Theme.ink)
            .padding(.horizontal, 9).frame(height: 22)
            .background(strong ? Theme.ink : Color.white, in: Capsule())
            .overlay(Capsule().stroke(Theme.ink, lineWidth: strong ? 0 : 1))
    }

    /// What the plate and tags said, in a few short lines.
    private func facts(_ r: ApplianceRecord) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            let brandModel = r.brandModelText
            if !brandModel.isEmpty || r.fuel != .unknown {
                Text([r.fuel == .unknown ? "" : r.fuel.title, brandModel].filter { !$0.isEmpty }.joined(separator: " · "))
            }
            if !r.serial.text.isEmpty { Text("Serial \(r.serial.text)") }
            let made = r.madeText()
            if !made.isEmpty { Text(made) }
            Text(r.serviceText())
            Text(r.safetyText())
            if !r.condition.isEmpty { Text("Condition: \(r.condition)") }
        }
        .font(.caption)
        .foregroundStyle(Theme.ink)
    }

    private func photoStrip(_ r: ApplianceRecord) -> some View {
        HStack(spacing: 8) {
            if let p = r.platePhoto { PhotoThumb(reportID: model.id, photo: p) }
            if let p = r.photo { PhotoThumb(reportID: model.id, photo: p) }
        }
    }

    /// Now and at the ingoing inspection, side by side: plate photos, with the date each was taken.
    private func evidence(_ line: ApplianceComparison) -> some View {
        HStack(alignment: .top, spacing: 8) {
            side("NOW", Comparison.dateText(report.createdAt), line.current)
            side("INGOING", report.applianceBaseline?.dateText ?? "", line.baseline)
        }
        .padding(8)
        .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func side(_ heading: String, _ date: String, _ r: ApplianceRecord?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(date.isEmpty ? heading : "\(heading) · \(date)").font(.system(.caption, weight: .semibold)).foregroundStyle(Theme.muted)
            if let r = r {
                if let p = r.platePhoto ?? r.photo {
                    PhotoThumb(reportID: model.id, photo: p)
                }
                Text([r.brandModelText, r.serial.text.isEmpty ? "" : "S/N \(r.serial.text)"].filter { !$0.isEmpty }.joined(separator: "\n"))
                    .font(.caption)
                let made = r.madeText()
                if !made.isEmpty { Text(made).font(.caption) }
            } else {
                Text("Not recorded").font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Changes

    private func binding(_ id: UUID) -> Binding<ApplianceRecord> {
        Binding(get: {
            model.report.applianceList.first { $0.id == id } ?? ApplianceRecord(id: id, kind: .other)
        }, set: { changed in
            var list = model.report.applianceList
            guard let i = list.firstIndex(where: { $0.id == id }) else { return }
            list[i] = changed
            model.report.appliances = list
        })
    }

    private func add(_ kind: ApplianceKind) {
        var r = ApplianceRecord(kind: kind)
        r.recordedAt = Date()
        model.report.appliances = model.report.applianceList + [r]
        open = r.id
    }

    /// An appliance on the ingoing register that the video missed: added again to fill in.
    private func addBack(_ b: ApplianceRecord) {
        var r = ApplianceRecord(kind: b.kind, name: b.name, fuel: b.fuel, location: b.location)
        r.recordedAt = Date()
        model.report.appliances = model.report.applianceList + [r]
        open = r.id
    }

    private func removeRecord(_ r: ApplianceRecord) {
        open = nil
        model.remove(UndoLabels.removed(r.title)) { report in
            report.appliances = report.applianceList.filter { $0.id != r.id }
        }
    }

    private func attach(_ image: UIImage, time: Double?, to target: AppliancePhotoTarget) {
        let place = time == nil && report.edgeData.addLocation == true ? PhotoLocation.shared.coordinate : nil
        guard var photo = InspectionStore.addPhoto(image, to: model.id, time: time, phase: model.phase,
                                                   caption: target.plate ? "Data plate" : "", location: place) else { return }
        photo.labelCheck = "kept"
        var list = model.report.applianceList
        guard let i = list.firstIndex(where: { $0.id == target.record }) else { return }
        if target.plate { list[i].platePhoto = photo } else { list[i].photo = photo }
        if list[i].time == nil, let t = time { list[i].time = t }
        model.report.appliances = list
    }
}

/// The fields of one appliance, for typing what the video couldn't read.
private struct ApplianceEditor: View {
    @Binding var record: ApplianceRecord
    var hasVideo: Bool
    var reportID: UUID
    var photo: (_ plate: Bool, _ source: AddTarget.Source) -> Void
    var remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(ApplianceKind.allCases) { k in Button(k.title) { record.kind = k } }
                } label: { chip(record.kind.title) }
                Menu {
                    ForEach(ApplianceFuel.allCases) { f in Button(f.title) { record.fuel = f } }
                } label: { chip(record.fuel == .unknown ? "Type?" : record.fuel.title) }
                Menu {
                    ForEach(ApplianceRecord.conditions, id: \.self) { c in Button(c) { record.condition = c } }
                    Button("Not recorded") { record.condition = "" }
                } label: { chip(record.condition.isEmpty ? "Condition?" : record.condition) }
            }
            plain("Name (optional)", $record.name)
            PlateFieldRow(title: "Brand", field: $record.brand)
            PlateFieldRow(title: "Model", field: $record.model, code: true)
            PlateFieldRow(title: "Serial", field: $record.serial, code: true)
            PlateFieldRow(title: "Made (year or date code)", field: $record.made)
            plain("Location", $record.location)
            sectionTitle("Service and safety").padding(.top, 4)
            PlateFieldRow(title: "Last service date", field: $record.lastService)
            PlateFieldRow(title: "Serviced by", field: $record.serviceBy)
            HStack(spacing: 8) {
                Menu {
                    Button("Gas") { record.safetyCheckType = "Gas" }
                    Button("Electrical") { record.safetyCheckType = "Electrical" }
                    Button("Not stated") { record.safetyCheckType = "" }
                } label: { chip(record.safetyCheckType.isEmpty ? "Safety check type?" : "\(record.safetyCheckType) safety check") }
            }
            PlateFieldRow(title: "Last safety check date", field: $record.safetyCheck)
            PlateFieldRow(title: "Checked by", field: $record.safetyCheckBy)
            plain("Notes", $record.notes)
            HStack(alignment: .top, spacing: 12) {
                photoSlot("Data plate", record.platePhoto, plate: true)
                photoSlot("Appliance", record.photo, plate: false)
            }
            if let t = record.time {
                let s = Int(t.rounded())
                Text(String(format: "Seen at %d:%02d in the video", s / 60, s % 60)).font(.caption).foregroundStyle(Theme.muted)
            }
            Button(role: .destructive) { remove() } label: {
                Label("Remove appliance", systemImage: "trash").font(.system(.footnote, weight: .medium))
            }
            .foregroundStyle(Theme.ink)
        }
        .padding(.top, 4)
    }

    private func chip(_ text: String) -> some View {
        Text(text).font(.system(.caption, weight: .semibold)).lineLimit(1)
            .padding(.horizontal, 10).frame(height: 28)
            .background(Theme.paper, in: Capsule())
    }

    private func plain(_ title: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(Theme.muted)
            TextField("", text: text, axis: .vertical)
                .font(.system(.subheadline))
                .lineLimit(1...3)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
    }

    private func photoSlot(_ title: String, _ p: ReportPhoto?, plate: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased()).font(.system(.caption, weight: .semibold)).foregroundStyle(Theme.muted)
            HStack(spacing: 6) {
                if let p = p { PhotoThumb(reportID: reportID, photo: p) }
                Menu {
                    if hasVideo { Button("From the video", systemImage: "film") { photo(plate, .video) } }
                    Button("Take a photo", systemImage: "camera") { photo(plate, .camera) }
                    if p != nil {
                        Button("Remove photo", systemImage: "trash", role: .destructive) {
                            if plate { record.platePhoto = nil } else { record.photo = nil }
                        }
                    }
                } label: {
                    Image(systemName: p == nil ? "camera" : "arrow.triangle.2.circlepath.camera")
                        .font(.system(.subheadline)).frame(width: 34, height: 34)
                        .background(Theme.paper, in: Circle())
                }
                .accessibilityLabel(p == nil ? "Add \(title.lowercased()) photo" : "Retake \(title.lowercased()) photo")
            }
        }
    }
}

/// A value from the plate, with where it came from: tap the tag to mark it "Not readable".
private struct PlateFieldRow: View {
    var title: String
    @Binding var field: PlateField
    /// A model or serial number: capitals, no autocorrect.
    var code = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.caption).foregroundStyle(Theme.muted)
                Spacer()
                Button {
                    if field.isNotReadable {
                        field = PlateField()
                    } else {
                        field = .notReadable
                    }
                } label: {
                    Text(tag).font(.system(.caption, weight: .semibold))
                        .foregroundStyle(field.isNotReadable ? Color.white : Theme.muted)
                        .padding(.horizontal, 7).frame(height: 20)
                        .background(field.isNotReadable ? Theme.ink : Theme.paper, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(field.isNotReadable ? "Not readable. Tap to clear" : "Mark not readable")
            }
            TextField(field.isNotReadable ? "Not readable" : "", text: Binding(get: { field.value }, set: { field.edit($0) }))
                .font(.system(.subheadline))
                .textInputAutocapitalization(code ? TextInputAutocapitalization.characters : TextInputAutocapitalization.sentences)
                .autocorrectionDisabled(code)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
    }

    private var tag: String {
        if field.isNotReadable { return "Not readable" }
        if field.isBlank { return "Can't read it?" }
        return field.source?.title ?? "Typed"
    }
}
