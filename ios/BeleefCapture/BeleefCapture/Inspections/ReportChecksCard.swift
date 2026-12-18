import PhotosUI
import SwiftUI

/// Smoke alarms and meter readings, at the top of every report. Needed before the report is finalised.
struct ReportChecksCard: View {
    @ObservedObject var model: ReportModel
    @State private var open = false

    private var missing: [String] { model.report.missingChecks }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.snappy(duration: 0.2)) { open.toggle() } } label: {
                HStack {
                    Text("Checks").font(.system(.body, weight: .semibold))
                    Spacer()
                    Text(missing.isEmpty ? "Done" : "\(missing.count) to do")
                        .font(.system(.footnote, weight: .medium))
                        .foregroundStyle(missing.isEmpty ? Theme.muted : Color.red)
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(.footnote, weight: .semibold))
                }
                .foregroundStyle(Theme.ink)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                alarms
                Divider()
                meter("Water meter", reading: $model.report.waterReading, check: $model.report.checkList.water, unit: "kL")
                meter("Electricity meter", reading: $model.report.checkList.electricity.reading, check: $model.report.checkList.electricity, unit: "kWh")
                meter("Gas meter", reading: $model.report.checkList.gas.reading, check: $model.report.checkList.gas, unit: "MJ or m³")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .cardStyle()
        .onAppear { open = !missing.isEmpty }
    }

    private var alarms: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Smoke alarms").font(.system(.subheadline, weight: .semibold)).foregroundStyle(Theme.ink)
                Spacer()
                Toggle("Not applicable", isOn: $model.report.checkList.alarmsNotApplicable)
                    .font(.system(.footnote)).tint(Theme.ink).fixedSize()
            }
            if !model.report.checkList.alarmsNotApplicable {
                ForEach($model.report.checkList.alarms) { $alarm in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            TextField("Where (e.g. hallway)", text: $alarm.location)
                                .font(.system(.subheadline))
                                .padding(.horizontal, 10).frame(height: 34)
                                .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            Button {
                                let id = alarm.id
                                model.report.checkList.alarms.removeAll { $0.id == id }
                            } label: {
                                Image(systemName: "trash").font(.system(.footnote)).foregroundStyle(Theme.ink).frame(width: 34, height: 34)
                            }
                            .accessibilityLabel("Remove this alarm")
                            CheckPhotoButton(reportID: model.id, fileName: $alarm.photo, prefix: "smoke alarm",
                                             videoSeconds: model.report.videoSeconds,
                                             moments: model.report.moments(alarm: alarm.id))
                        }
                        HStack(spacing: 6) {
                            TriPill(value: $alarm.present, yes: "Present", no: "Missing", unset: "Present?", fills: true)
                            TriPill(value: $alarm.working, yes: "Working", no: "Not working", unset: "Working?", fills: true)
                        }
                        if let file = alarm.photo { AlarmStill(reportID: model.id, fileName: file) }
                        TextField("Date tested, dd/mm/yyyy", text: $alarm.tested)
                            .font(.system(.subheadline))
                            .padding(.horizontal, 10).frame(height: 34)
                            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }
                Button {
                    model.report.checkList.alarms.append(SmokeAlarmCheck())
                } label: {
                    Label("Add another alarm", systemImage: "plus").font(.system(.subheadline, weight: .medium)).foregroundStyle(Theme.ink)
                }
            }
        }
    }

    private func meter(_ title: String, reading: Binding<String>, check: Binding<MeterCheck>, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(.subheadline, weight: .semibold)).foregroundStyle(Theme.ink)
                Spacer()
                Toggle("Not applicable", isOn: check.notApplicable)
                    .font(.system(.footnote)).tint(Theme.ink).fixedSize()
            }
            if !check.wrappedValue.notApplicable {
                HStack(spacing: 8) {
                    TextField("Reading, \(unit)", text: reading)
                        .font(.system(.subheadline))
                        .keyboardType(.numbersAndPunctuation)
                        .padding(.horizontal, 10).frame(height: 34)
                        .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    CheckPhotoButton(reportID: model.id, fileName: check.photo, prefix: title,
                                     videoSeconds: model.report.videoSeconds,
                                     moments: model.report.moments(meter: title.lowercased().components(separatedBy: " ").first ?? ""))
                }
            }
        }
    }
}

/// Adds or shows the photo of a smoke alarm or meter: a still from the walk-through video (scrub to it),
/// a new photo with the camera, or one from the phone's photos.
private struct CheckPhotoButton: View {
    var reportID: UUID
    @Binding var fileName: String?
    var prefix: String
    var videoSeconds: Double
    /// The moments of the video that show it best, best first: "From the video" opens at the first.
    var moments: [Double] = []
    @State private var item: PhotosPickerItem?
    @State private var library = false
    @State private var camera = false
    @State private var fromVideo = false

    private var hasVideo: Bool { FileManager.default.fileExists(atPath: InspectionStore.videoURL(reportID).path) }

    var body: some View {
        Menu {
            if hasVideo {
                Button("From the video", systemImage: "film") { fromVideo = true }
            }
            Button("Take a photo", systemImage: "camera") { camera = true }
            Button("Choose from photos", systemImage: "photo") { library = true }
            if fileName != nil {
                Button("Remove photo", systemImage: "trash", role: .destructive) { fileName = nil }
            }
        } label: {
            if let fileName, let image = UIImage(contentsOfFile: InspectionStore.photoURL(reportID, fileName).path) {
                Image(uiImage: image).resizable().scaledToFill().frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                Image(systemName: "camera").font(.system(.subheadline)).foregroundStyle(Theme.ink).frame(width: 34, height: 34)
                    .background(Theme.paper, in: Circle())
            }
        }
        .accessibilityLabel("Photo of the \(prefix.lowercased())")
        .photosPicker(isPresented: $library, selection: $item, matching: .images)
        .onChange(of: item) { _, picked in
            guard let picked else { return }
            Task {
                guard let data = try? await picked.loadTransferable(type: Data.self), let image = UIImage(data: data) else { return }
                await MainActor.run { save(image) }
            }
        }
        .sheet(isPresented: $fromVideo) {
            VideoFramePicker(reportID: reportID, length: videoSeconds, moments: moments) { image, _ in save(image) }
        }
        .fullScreenCover(isPresented: $camera) {
            CameraPicker { image in save(image) }.ignoresSafeArea()
        }
    }

    private func save(_ image: UIImage) {
        guard let jpeg = image.jpegData(compressionQuality: 0.8) else { return }
        let name = "check-\(prefix.lowercased().replacingOccurrences(of: " ", with: "-"))-\(Int(Date().timeIntervalSince1970)).jpg"
        let url = InspectionStore.photoURL(reportID, name)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? jpeg.write(to: url, options: .atomic)) != nil else { return }
        fileName = name
    }
}

/// What happens after "Check these labels": the PDF or the interactive page.
enum LabelCheckNext: String, Identifiable {
    case pdf, web
    var id: String { rawValue }
}

/// "Check these labels": photos whose row name the AI wasn't sure of, before anything is sent. One
/// tap each: Keep the name, or Remove the photo from that row. Shown only when there are any.
struct LabelCheckSheet: View {
    @ObservedObject var model: ReportModel
    var done: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("The AI wasn't sure these photos show what the row names. Until you keep one, it is sent without the name.")
                        .font(.system(.subheadline)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(model.report.labelsToCheck, id: \.photo.id) { entry in
                        LabelCheckRow(reportID: model.id, entry: entry,
                                      keep: { model.report.keepLabel(photo: entry.photo.id) },
                                      remove: { model.report.removeLabel(photo: entry.photo.id) })
                    }
                }
                .padding(16)
            }
            .background(Theme.paper)
            .navigationTitle("Check these labels")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { done() } }
            }
        }
    }
}

/// One photo with the row it is under, Keep and Remove.
private struct LabelCheckRow: View {
    var reportID: UUID
    var entry: LabelToCheck
    var keep: () -> Void
    var remove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            thumbnail
            VStack(alignment: .leading, spacing: 6) {
                Text("\(entry.room) · \(entry.item)").font(.system(.subheadline, weight: .semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(2)
                HStack(spacing: 8) {
                    Button("Keep", action: keep).buttonStyle(.borderedProminent).tint(Theme.ink)
                    Button("Remove", role: .destructive, action: remove).buttonStyle(.bordered)
                }
                .font(.system(.subheadline, weight: .semibold))
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .cardStyle()
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let image = InspectionStore.image(reportID, entry.photo) {
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 10).fill(Theme.paper).frame(width: 96, height: 96)
        }
    }
}

/// The still of a smoke alarm found in the video.
private struct AlarmStill: View {
    var reportID: UUID
    var fileName: String

    var body: some View {
        if let image = UIImage(contentsOfFile: InspectionStore.photoURL(reportID, fileName).path) {
            HStack(spacing: 8) {
                Image(uiImage: image).resizable().scaledToFill().frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text("Found in the video").font(.system(.caption)).foregroundStyle(Theme.muted)
            }
        }
    }
}
