import AVFoundation
import SwiftUI
import UIKit

/// Holds one report while it is open and saves every change shortly after it is made.
@MainActor
final class ReportModel: ObservableObject {
    @Published var report: ConditionReport {
        didSet { if report != oldValue { scheduleSave() } }
    }
    let store: InspectionStore
    private var saveTask: Task<Void, Never>?

    init(report: ConditionReport, store: InspectionStore) {
        self.report = report
        self.store = store
    }

    var id: UUID { report.id }
    var phase: ReportPhase { report.phase }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, let self else { return }
            self.store.save(self.report)
        }
    }

    func saveNow() {
        saveTask?.cancel()
        store.save(report)
    }

    static var today: String {
        let f = DateFormatter()
        f.dateFormat = "dd/MM/yyyy"
        return f.string(from: Date())
    }
}

struct ConditionReportScreen: View {
    let reportID: UUID
    @EnvironmentObject private var store: InspectionStore

    var body: some View {
        if let report = store.report(reportID) {
            ConditionReportContent(report: report, store: store)
        } else {
            ContentUnavailableView("This report was removed", systemImage: "doc")
        }
    }
}

private struct ConditionReportContent: View {
    @StateObject private var model: ReportModel
    @Environment(\.dismiss) private var dismiss
    @State private var openRoom: UUID?
    @State private var showTenant = false
    @State private var shareFile: ShareFile?
    @State private var signing: SignatureSlot?
    @State private var viewing: PhotoRef?
    @State private var adding: AddTarget?
    @State private var renaming: UUID?
    @State private var newName = ""
    @State private var note: String?
    @State private var tab = ReportTab.form

    init(report: ConditionReport, store: InspectionStore) {
        _model = StateObject(wrappedValue: ReportModel(report: report, store: store))
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            tabs
            if tab == .form {
                form
            } else {
                ReportWalkthrough(model: model)
            }
        }
        .background(Theme.paper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .onAppear {
            if openRoom == nil { openRoom = model.report.rooms.first { $0.attentionCount(model.phase) > 0 }?.id ?? model.report.rooms.first?.id }
            let key = "inspectionNote-\(model.id.uuidString)"
            if let saved = UserDefaults.standard.string(forKey: key) {
                note = saved
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        .onDisappear { model.saveNow() }
        .sheet(item: $shareFile) { file in ShareSheet(items: [file.url]) }
        .sheet(item: $signing) { slot in
            SignatureSheet(title: slot.title) { image in sign(slot, image) }
        }
        .fullScreenCover(item: $viewing) { ref in
            PhotoViewer(reportID: model.id, photo: ref.photo) { remove(ref) }
        }
        .sheet(item: $adding) { target in
            switch target.source {
            case .video:
                VideoFramePicker(reportID: model.id, length: model.report.videoSeconds) { image, time in attach(image, time: time, to: target) }
            case .camera:
                CameraPicker { image in attach(image, time: nil, to: target) }.ignoresSafeArea()
            }
        }
        .alert("Room name", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Bedroom 4, Study…", text: $newName)
            Button("Save") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if let id = renaming, !name.isEmpty, let i = model.report.rooms.firstIndex(where: { $0.id == id }) {
                    model.report.renamePins(from: model.report.rooms[i].name, to: name)
                    model.report.rooms[i].name = name
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .alert("The video wasn't analysed", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text((note ?? "") + " Fill the report in by hand, using the video and your marked photos.")
        }
    }

    // MARK: Pieces

    /// The form and the video are two views of the same report.
    private var tabs: some View {
        Picker("View", selection: $tab) {
            ForEach(ReportTab.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.white)
    }

    private var form: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                summaryCard
                ForEach($model.report.rooms) { $room in
                    roomHeader(room)
                    if openRoom == room.id {
                        if !room.loosePhotos.isEmpty { looseRow($room) }
                        ForEach($room.items) { $item in
                            ItemRow(item: $item, phase: model.phase, showTenant: showTenant, reportID: model.id,
                                    view: { viewing = PhotoRef(room: room.id, item: item.id, photo: $0) },
                                    add: { adding = AddTarget(room: room.id, item: item.id, source: $0) })
                        }
                        Button {
                            room.items.append(ReportItem(name: "other"))
                        } label: {
                            Label("Add an item", systemImage: "plus").font(.system(size: 14, weight: .medium))
                        }
                        .padding(.leading, 12)
                        .padding(.vertical, 4)
                    }
                }
                Button {
                    let room = ReportRoom(name: "New room", items: ConditionReport.templateRooms[1].1.map { ReportItem(name: $0) })
                    model.report.rooms.append(room)
                    openRoom = room.id
                    newName = ""
                    renaming = room.id
                } label: {
                    Label("Add a room", systemImage: "plus").font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 46)
                }
                .cardStyle()

                ReportQuestionsView(model: model)
                ReportDetailsView(model: model)
                signatures
                Button("Export report (PDF)") { export() }.buttonStyle(PrimaryButton()).padding(.top, 6)
            }
            .padding(14)
            .padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var topBar: some View {
        HStack(spacing: 6) {
            Button { model.saveNow(); dismiss() } label: {
                Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)).frame(width: 40, height: 40)
            }
            .accessibilityLabel("Inspections")
            VStack(alignment: .leading, spacing: 0) {
                Text(model.report.address.isEmpty ? "Condition report" : model.report.address)
                    .font(.system(size: 16, weight: .semibold)).lineLimit(1)
                Text("\(model.report.kind.title) condition report").font(.footnote).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                Toggle("Show tenant's answers", isOn: $showTenant)
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 20)).frame(width: 40, height: 40)
            }
            .accessibilityLabel("More")
            Button { export() } label: {
                Text("Export").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 14).frame(height: 34).background(Theme.ink, in: Capsule())
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.white)
        .overlay(alignment: .bottom) { Divider() }
        .foregroundStyle(Theme.ink)
    }

    private var summaryCard: some View {
        let r = model.report
        return VStack(alignment: .leading, spacing: 4) {
            Text(r.summary).font(.system(size: 20, weight: .bold))
            Text(summaryDetail).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .cardStyle()
    }

    private var summaryDetail: String {
        let r = model.report
        if r.analysis == "server" || r.analysis == "claude" {
            return "\(r.checkedCount) of \(r.itemCount) items filled in from the video. Check each one before you sign."
        }
        let left = r.itemCount - r.checkedCount
        return left == 0 ? "Every item is filled in. Check them before you sign."
            : "\(left) of \(r.itemCount) items still to fill in. The video wasn't analysed, so nothing was filled in for you."
    }

    private func roomHeader(_ room: ReportRoom) -> some View {
        let bad = room.attentionCount(model.phase)
        let unchecked = room.items.filter { !$0.state(model.phase).isChecked }.count
        let status = bad > 0 ? "\(bad) to check" : unchecked == room.items.count ? "Not checked" : unchecked > 0 ? "\(unchecked) left" : "All good"
        return Button {
            withAnimation(.snappy(duration: 0.2)) { openRoom = openRoom == room.id ? nil : room.id }
        } label: {
            HStack(spacing: 10) {
                Text(room.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
                Spacer()
                Text(status).font(.system(size: 13, weight: .semibold)).foregroundStyle(bad > 0 ? Color.red : Theme.muted)
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.muted)
                    .rotationEffect(.degrees(openRoom == room.id ? 180 : 0))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 50)
        }
        .cardStyle()
        .contextMenu {
            Button("Rename", systemImage: "pencil") { newName = room.name; renaming = room.id }
            Button("Delete room", systemImage: "trash", role: .destructive) { model.report.rooms.removeAll { $0.id == room.id } }
        }
    }

    /// Stills the agent marked in this room that aren't on an item yet.
    private func looseRow(_ room: Binding<ReportRoom>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Marked in this room. Hold one to put it on an item.").font(.caption).foregroundStyle(Theme.muted)
            // Wraps onto new lines: nothing on this screen scrolls sideways.
            FlowLayout(spacing: 8) {
                ForEach(room.wrappedValue.loosePhotos) { photo in
                    PhotoThumb(reportID: model.id, photo: photo)
                        .contextMenu {
                            ForEach(room.wrappedValue.items) { item in
                                Button(item.title) {
                                    guard let i = room.wrappedValue.items.firstIndex(where: { $0.id == item.id }) else { return }
                                    room.wrappedValue.items[i].photos.append(photo)
                                    room.wrappedValue.loosePhotos.removeAll { $0.id == photo.id }
                                }
                            }
                            Button("Remove", systemImage: "trash", role: .destructive) {
                                room.wrappedValue.loosePhotos.removeAll { $0.id == photo.id }
                            }
                        }
                }
            }
        }
        .padding(.leading, 12)
    }

    private var signatures: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Sign")
            ForEach(SignatureSlot.slots(for: model.phase)) { slot in
                let sig = model.report[keyPath: slot.path]
                Button { signing = slot } label: {
                    VStack(spacing: 6) {
                        if let name = sig.fileName, let image = UIImage(contentsOfFile: InspectionStore.signatureURL(model.id, name).path) {
                            Image(uiImage: image).resizable().scaledToFit().frame(height: 54)
                            Text("\(slot.title) · \(sig.date)").font(.caption).foregroundStyle(Theme.muted)
                        } else {
                            Text("Tap to sign: \(slot.title.lowercased())").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.muted)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 84)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.muted.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                }
            }
            LabeledField(title: "Tenant received a copy of this report on", text: $model.report.tenantReceivedCopyOn, placeholder: "dd/mm/yyyy")
        }
        .padding(.top, 10)
    }

    // MARK: Actions

    private func sign(_ slot: SignatureSlot, _ image: UIImage?) {
        guard let image, let data = image.pngData() else {
            model.report[keyPath: slot.path] = ReportSignature()
            return
        }
        let name = "signature-\(slot.id).png"
        try? data.write(to: InspectionStore.signatureURL(model.id, name), options: .atomic)
        model.report[keyPath: slot.path] = ReportSignature(fileName: name, date: ReportModel.today)
    }

    private func attach(_ image: UIImage, time: Double?, to target: AddTarget) {
        guard let photo = InspectionStore.addPhoto(image, to: model.id, time: time, phase: model.phase),
              let r = model.report.rooms.firstIndex(where: { $0.id == target.room }),
              let i = model.report.rooms[r].items.firstIndex(where: { $0.id == target.item }) else { return }
        model.report.rooms[r].items[i].photos.append(photo)
    }

    private func remove(_ ref: PhotoRef) {
        guard let r = model.report.rooms.firstIndex(where: { $0.id == ref.room }),
              let i = model.report.rooms[r].items.firstIndex(where: { $0.id == ref.item }) else { return }
        model.report.rooms[r].items[i].photos.removeAll { $0.id == ref.photo.id }
    }

    private func export() {
        model.saveNow()
        shareFile = ConditionReportPDF.write(model.report).map { ShareFile(url: $0) }
    }
}

enum ReportTab: String, CaseIterable, Identifiable {
    case form = "Form"
    case walk = "Walk-through"
    var id: String { rawValue }
}

func sectionTitle(_ text: String) -> some View {
    Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted).textCase(.uppercase)
}

struct ShareFile: Identifiable {
    var url: URL
    var id: String { url.absoluteString }
}

struct PhotoRef: Identifiable {
    var room: UUID
    var item: UUID
    var photo: ReportPhoto
    var id: UUID { photo.id }
}

struct AddTarget: Identifiable {
    enum Source { case video, camera }
    var room: UUID
    var item: UUID
    var source: Source
    var id: String { "\(item.uuidString)-\(source)" }
}

struct SignatureSlot: Identifiable {
    var id: String
    var title: String
    var path: WritableKeyPath<ConditionReport, ReportSignature>

    static func slots(for phase: ReportPhase) -> [SignatureSlot] {
        phase == .start
            ? [SignatureSlot(id: "start-agent", title: "Landlord / agent", path: \.startAgent),
               SignatureSlot(id: "start-tenant", title: "Tenant", path: \.startTenant)]
            : [SignatureSlot(id: "end-agent", title: "Landlord / agent", path: \.endAgent),
               SignatureSlot(id: "end-tenant", title: "Tenant", path: \.endTenant)]
    }
}

// MARK: - One item

/// A Yes / No / not-answered pill. Tap to step through.
struct TriPill: View {
    @Binding var value: Tri
    var yes: String
    var no: String
    var unset: String
    var allowsNA = false
    /// "No" is the answer that needs attention (true for Clean, false for "any pests?").
    var noIsBad = true
    /// Stretch to share a row equally with its neighbours.
    var fills = false

    var body: some View {
        Button { value = value.next(allowsNA: allowsNA) } label: {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(foreground)
                .padding(.horizontal, fills ? 4 : 9)
                .frame(minWidth: fills ? 0 : 52, maxWidth: fills ? .infinity : nil, minHeight: 30)
                .background(background, in: Capsule())
                .overlay(Capsule().stroke(Theme.muted.opacity(value == .unset ? 0.5 : 0), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
        }
        .buttonStyle(.plain)
    }

    private var label: String {
        switch value {
        case .unset: return unset
        case .yes: return yes
        case .no: return no
        case .notApplicable: return "N/A"
        }
    }

    private var flagged: Bool { noIsBad && value == .no }
    private var foreground: Color { flagged ? .white : value == .unset ? Theme.muted : Theme.ink }
    private var background: Color { flagged ? .red : value == .unset ? .white : Theme.paper }
}

private struct ItemRow: View {
    @Binding var item: ReportItem
    var phase: ReportPhase
    var showTenant: Bool
    var reportID: UUID
    var view: (ReportPhoto) -> Void
    var add: (AddTarget.Source) -> Void

    private var state: Binding<ItemState> {
        Binding(get: { item.state(phase) }, set: { item.setState($0, phase) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The name has its own line and wraps; the three answers share the row beneath equally.
            TextField("Item", text: $item.name, axis: .vertical)
                .font(.system(size: 14, weight: .medium))
                .lineLimit(1...3)
            HStack(spacing: 6) {
                TriPill(value: state.clean, yes: "Clean", no: "Not clean", unset: "Clean?", fills: true)
                TriPill(value: state.undamaged, yes: "Undamaged", no: "Damaged", unset: "Damage?", fills: true)
                TriPill(value: state.working, yes: "Working", no: "Not working", unset: "Working?", fills: true)
            }
            if phase == .end, item.start.isChecked || !item.start.comment.isEmpty {
                Text("At start: \(startSummary)").font(.caption).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 8) {
                ForEach(item.photos.filter { $0.phase == phase }) { photo in
                    Button { view(photo) } label: { PhotoThumb(reportID: reportID, photo: photo) }.buttonStyle(.plain)
                }
                TextField("Add a comment", text: state.comment, axis: .vertical)
                    .font(.system(size: 13))
                    .lineLimit(1...4)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Menu {
                    Button("From the video", systemImage: "film") { add(.video) }
                    Button("Take a photo", systemImage: "camera") { add(.camera) }
                } label: {
                    Image(systemName: "camera").font(.system(size: 15)).frame(width: 34, height: 34)
                        .background(Theme.paper, in: Circle())
                }
                .accessibilityLabel("Add a photo")
            }
            if showTenant, phase == .start {
                HStack(spacing: 8) {
                    TriPill(value: state.tenantAgrees, yes: "Tenant agrees", no: "Tenant disagrees", unset: "Tenant agrees?", noIsBad: false)
                    TextField("Tenant comments", text: state.tenantComment)
                        .font(.system(size: 13))
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
        }
        .padding(12)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(item.state(phase).needsAttention ? Color.red : Theme.line, lineWidth: 1))
        .padding(.leading, 10)
    }

    private var startSummary: String {
        let s = item.start
        var parts: [String] = []
        if s.clean != .unset { parts.append(s.clean == .yes ? "clean" : "not clean") }
        if s.undamaged != .unset { parts.append(s.undamaged == .yes ? "undamaged" : "damaged") }
        if s.working != .unset { parts.append(s.working == .yes ? "working" : "not working") }
        if !s.comment.isEmpty { parts.append(s.comment) }
        return parts.joined(separator: ", ")
    }
}

struct PhotoThumb: View {
    var reportID: UUID
    var photo: ReportPhoto

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let image = InspectionStore.image(reportID, photo) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Theme.paper
            }
            if !photo.timeLabel.isEmpty {
                Text(photo.timeLabel).font(.system(size: 9, weight: .semibold)).foregroundStyle(.white)
                    .padding(3).background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 3))
                    .padding(2)
            }
        }
        .frame(width: 64, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - Questions and details

private struct ReportQuestionsView: View {
    @ObservedObject var model: ReportModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(ConditionReport.questionSections, id: \.self) { section in
                sectionTitle(section).padding(.top, 10)
                VStack(spacing: 0) {
                    ForEach($model.report.questions) { $q in
                        if q.section == section {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .top, spacing: 10) {
                                    Text(q.text).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                                    TriPill(value: $q.answer, yes: "Yes", no: "No", unset: "–", allowsNA: q.allowsNA, noIsBad: false)
                                }
                                if let label = q.dateLabel {
                                    LabeledField(title: label, text: $q.date, placeholder: "dd/mm/yyyy", plain: true)
                                }
                                if let label = q.noteLabel, q.answer == .no {
                                    LabeledField(title: label, text: $q.note, placeholder: "", plain: true)
                                }
                            }
                            .padding(.vertical, 10)
                            Divider()
                        }
                    }
                    if section == ConditionReport.questionSections.first {
                        Text("Answer these yourself. The video can't confirm them.")
                            .font(.caption).foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                    }
                }
                .padding(.horizontal, 14)
                .cardStyle()
            }
        }
    }
}

private struct ReportDetailsView: View {
    @ObservedObject var model: ReportModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Water meter").padding(.top, 10)
            VStack(spacing: 10) {
                LabeledField(title: "Last checked for water efficiency", text: $model.report.waterLastChecked, placeholder: "dd/mm/yyyy", plain: true)
                HStack(spacing: 10) {
                    LabeledField(title: "Reading at START", text: $model.report.meterStart, placeholder: "kL", plain: true)
                    LabeledField(title: "Date", text: $model.report.meterStartDate, placeholder: "dd/mm/yyyy", plain: true)
                }
                HStack(spacing: 10) {
                    LabeledField(title: "Reading at END", text: $model.report.meterEnd, placeholder: "kL", plain: true)
                    LabeledField(title: "Date", text: $model.report.meterEndDate, placeholder: "dd/mm/yyyy", plain: true)
                }
            }
            .padding(14)
            .cardStyle()

            sectionTitle("Work last done").padding(.top, 10)
            VStack(spacing: 10) {
                ForEach(ConditionReport.workDateKeys, id: \.self) { key in
                    LabeledField(title: key, text: Binding(get: { model.report.workDates[key] ?? "" },
                                                           set: { model.report.workDates[key] = $0 }),
                                 placeholder: "dd/mm/yyyy", plain: true)
                }
            }
            .padding(14)
            .cardStyle()

            sectionTitle("Landlord's promise to undertake work").padding(.top, 10)
            VStack(spacing: 10) {
                LabeledField(title: "Cleaning, repairs, additions or other work", text: $model.report.landlordPromise, placeholder: "If applicable", plain: true, lines: 4)
                LabeledField(title: "To be completed by", text: $model.report.landlordPromiseBy, placeholder: "dd/mm/yyyy", plain: true)
            }
            .padding(14)
            .cardStyle()

            sectionTitle("Furniture and comments").padding(.top, 10)
            VStack(spacing: 10) {
                LabeledField(title: "Furniture", text: $model.report.furniture, placeholder: "If applicable", plain: true, lines: 4)
                LabeledField(title: "Additional comments", text: $model.report.additionalComments, placeholder: "", plain: true, lines: 6)
            }
            .padding(14)
            .cardStyle()
        }
    }
}

struct LabeledField: View {
    var title: String
    @Binding var text: String
    var placeholder: String
    /// No card of its own, for use inside another card.
    var plain = false
    var lines = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Theme.muted)
            TextField(placeholder, text: $text, axis: .vertical)
                .font(.system(size: 15))
                .lineLimit(1...max(lines, 1))
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(plain ? Theme.paper : Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Photos

private struct PhotoViewer: View {
    var reportID: UUID
    var photo: ReportPhoto
    var remove: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image = InspectionStore.image(reportID, photo) {
                Image(uiImage: image).resizable().scaledToFit()
            }
            VStack {
                HStack {
                    FloatingIconButton(system: "xmark", label: "Close") { dismiss() }
                    Spacer()
                    if !photo.timeLabel.isEmpty {
                        Text("From the video at \(photo.timeLabel)").font(.footnote.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 12).frame(height: 36).background(.black.opacity(0.55), in: Capsule())
                    }
                    Spacer()
                    FloatingIconButton(system: "trash", label: "Remove photo") { remove(); dismiss() }
                }
                .padding(20)
                Spacer()
                if let home = photo.homeID, let x = photo.planX, let y = photo.planY {
                    HStack {
                        PlanDot(homeID: home, x: x, y: y)
                        Spacer()
                    }
                    .padding(20)
                }
            }
        }
    }
}

/// Scrub through the walk-through and keep a frame.
private struct VideoFramePicker: View {
    var reportID: UUID
    var length: Double
    var use: (UIImage, Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var time = 0.0
    @State private var frame: UIImage?
    @State private var duration = 1.0

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                ZStack {
                    Color.black
                    if let frame { Image(uiImage: frame).resizable().scaledToFit() } else { ProgressView().tint(.white) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                Slider(value: $time, in: 0...max(duration, 1))
                Text(String(format: "%d:%02d", Int(time) / 60, Int(time) % 60)).monospacedDigit().foregroundStyle(Theme.muted)
                Button("Use this frame") {
                    if let frame { use(frame, time) }
                    dismiss()
                }
                .buttonStyle(PrimaryButton())
                .disabled(frame == nil)
            }
            .padding(20)
            .navigationTitle("From the video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task {
                let asset = AVURLAsset(url: InspectionStore.videoURL(reportID))
                if let d = try? await asset.load(.duration), d.seconds.isFinite, d.seconds > 0 { duration = d.seconds } else { duration = max(length, 1) }
                await load()
            }
            .onChange(of: time) { _, _ in Task { await load() } }
        }
    }

    private func load() async {
        let wanted = time
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: InspectionStore.videoURL(reportID)))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1600, height: 1600)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)
        guard let result = try? await generator.image(at: CMTime(seconds: wanted, preferredTimescale: 600)) else { return }
        if wanted == time { frame = UIImage(cgImage: result.image) }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    var picked: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.picked(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
