import MessageUI
import PDFKit
import PhotosUI
import SwiftUI
import UIKit

// MARK: - The periodic (routine) report on screen

/// A periodic report as the agent fills it in: one card per area (a short note and three Yes / No
/// answers), the tenancy details, recommendations and the photos. No rows, meters or tenant columns.
struct RoutineReportForm: View {
    @ObservedObject var model: ReportModel
    var previous: ConditionReport?
    var locked: Bool
    @State private var addingPhoto: RoutineAreaTarget?
    @State private var naming = false
    @State private var newArea = ""

    private var areas: [RoutineAreaView] { model.report.routineAreas(previous: previous) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Asked first: the front photo for the cover and the tenancy details for page 2.
            RoutineCoverCard(model: model).disabled(locked)
            RoutineTenancyCard(model: model).disabled(locked)
            sectionTitle("Inspection findings").padding(.top, 10)
            HelpDot(text: "A short note for each area. The notes come from the video where it was read: check and change them as needed.")
            ForEach(areas) { area in
                RoutineAreaCard(model: model, area: area, coverID: model.report.routineData.coverPhoto,
                                addPhoto: { addingPhoto = RoutineAreaTarget(id: area.id) })
                    .disabled(locked)
            }
            if !locked {
                Button { newArea = ""; naming = true } label: {
                    Label("Add an area", systemImage: "plus").font(.system(.subheadline, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 46)
                }
                .cardStyle()
            }
            RoutineRecommendationsCard(model: model, areas: areas).disabled(locked)
            RoutineSignCard(model: model).disabled(locked)
        }
        .foregroundStyle(Theme.ink)
        .sheet(item: $addingPhoto) { target in
            CameraPicker { image in attach(image, to: target.id) }.ignoresSafeArea()
        }
        .alert("Area name", isPresented: $naming) {
            TextField("Granny flat, Studio…", text: $newArea)
            Button("Add") { model.change("Area added") { _ = $0.addRoutineArea(named: newArea) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func attach(_ image: UIImage, to id: String) {
        guard let photo = InspectionStore.addPhoto(image, to: model.id, time: nil, phase: model.phase) else { return }
        model.report.editRoutineArea(id) { $0.photos = ($0.photos ?? []) + [photo] }
    }
}

/// The inspector's name, asked once and put on every routine report after.
enum InspectorProfile {
    static let key = "inspectorName"

    static var name: String {
        get { (UserDefaults.standard.string(forKey: key) ?? "").trimmingCharacters(in: .whitespaces) }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespaces), forKey: key) }
    }
}

struct RoutineAreaTarget: Identifiable {
    var id: String
}

/// Yes or No, side by side. "Yes" is shown in red where it means something to deal with.
private struct YesNoPicker: View {
    var title: String
    var value: Tri
    var pick: (Tri) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(.caption, weight: .medium)).foregroundStyle(Theme.muted)
                .lineLimit(2).minimumScaleFactor(0.8).frame(minHeight: 26, alignment: .bottomLeading)
            HStack(spacing: 4) {
                choice("Yes", .yes)
                choice("No", .no)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func choice(_ label: String, _ t: Tri) -> some View {
        let on = value == t
        let colour: Color = t == .yes ? .red : Theme.ink
        return Button { pick(t) } label: {
            Text(label).font(.system(.caption, weight: .semibold))
                .foregroundStyle(on ? Color.white : Theme.muted)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(on ? colour : Theme.paper, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// One area: its name, which rooms went into it, the note, the three answers and its photos.
private struct RoutineAreaCard: View {
    @ObservedObject var model: ReportModel
    var area: RoutineAreaView
    var coverID: UUID?
    var addPhoto: () -> Void
    @State private var renaming = false
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if area.notApplicable {
                Text(area.kind == .pool ? "No pool. Left off the report." : "Printed as not applicable.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            } else {
                noteField
                HStack(alignment: .top, spacing: 8) {
                    YesNoPicker(title: "Changed since last inspection?", value: area.changed) { t in edit { $0.changed = t } }
                    YesNoPicker(title: "Needs work?", value: area.needsWork) { t in edit { $0.needsWork = t } }
                    YesNoPicker(title: "Potential bond claim?", value: area.bondClaim) { t in edit { $0.bondClaim = t } }
                }
                RoutinePhotoStrip(model: model, area: area, coverID: coverID, addPhoto: addPhoto)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(area.isComplete ? Theme.line : Color.orange.opacity(0.6), lineWidth: 1))
        .alert("Area name", isPresented: $renaming) {
            TextField("Area", text: $name)
            Button("Save") { edit { $0.name = name.isEmpty ? $0.name : name } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func edit(_ change: @escaping (inout RoutineArea) -> Void) {
        model.report.editRoutineArea(area.id, change)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(area.name).font(.system(.callout, weight: .semibold))
                if !area.rooms.isEmpty {
                    Text(area.rooms.joined(separator: ", ")).font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
                }
            }
            Spacer()
            Button(area.notApplicable ? "Has this" : "N/A") { edit { $0.notApplicable = !area.notApplicable } }
                .font(.system(.footnote, weight: .semibold))
                .padding(.horizontal, 10).frame(height: 28)
                .background(area.notApplicable ? Theme.ink : Theme.paper, in: Capsule())
                .foregroundStyle(area.notApplicable ? Color.white : Theme.ink)
                .buttonStyle(.plain)
            Menu {
                Button("Rename", systemImage: "pencil") { name = area.name; renaming = true }
                if !area.noteIsAutomatic {
                    Button("Use the note from the video", systemImage: "film") { edit { $0.note = nil } }
                }
                if area.kind == nil {
                    Button("Remove area", systemImage: "trash", role: .destructive) { remove() }
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(.subheadline, weight: .semibold)).frame(width: 32, height: 28)
            }
        }
    }

    private var noteField: some View {
        TextField("Condition notes, one or two sentences", text: Binding(get: { area.note }, set: { text in edit { $0.note = text } }), axis: .vertical)
            .font(.system(.subheadline))
            .lineLimit(2...6)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func remove() {
        var data = model.report.routineData
        data.areas.removeAll { $0.id == area.id }
        model.remove(UndoLabels.removed(area.name)) { $0.routine = data }
    }
}

/// The area's photos, several to an area. Hold one to put it on the cover or take it off the report.
private struct RoutinePhotoStrip: View {
    @ObservedObject var model: ReportModel
    var area: RoutineAreaView
    var coverID: UUID?
    var addPhoto: () -> Void

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(area.photos) { photo in
                thumb(photo)
            }
            Button(action: addPhoto) {
                Image(systemName: "camera").font(.system(.subheadline)).frame(width: 64, height: 48)
                    .background(Theme.paper, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add a photo")
        }
    }

    private func thumb(_ photo: ReportPhoto) -> some View {
        PhotoThumb(reportID: model.id, photo: photo)
            .overlay(alignment: .topTrailing) {
                if photo.id == coverID {
                    Image(systemName: "star.fill").font(.system(.caption)).foregroundStyle(.white)
                        .padding(3).background(Theme.ink, in: Circle()).padding(2)
                }
            }
            .contextMenu {
                Button("Use on the cover", systemImage: "photo") {
                    var data = model.report.routineData
                    data.coverPhoto = photo.id
                    model.report.routine = data
                }
                Button("Take off the report", systemImage: "eye.slash", role: .destructive) {
                    var data = model.report.routineData
                    data.hiddenPhotos = (data.hiddenPhotos ?? []) + [photo.id]
                    model.remove(UndoLabels.removed("photo")) { $0.routine = data }
                }
            }
    }
}

/// Tenant names, the tenancy dates and rent, who inspected, the landlord's email and the video link.
private struct RoutineTenancyCard: View {
    @ObservedObject var model: ReportModel

    private func field(_ path: WritableKeyPath<RoutineData, String>) -> Binding<String> {
        Binding(get: { model.report.routineData[keyPath: path] },
                set: { value in
                    var data = model.report.routineData
                    data[keyPath: path] = value
                    model.report.routine = data
                })
    }

    private var inspectedBy: Binding<String> {
        Binding(get: { model.report.edgeData.inspectedBy ?? "" },
                set: { value in
                    model.report.editEdge { $0.inspectedBy = value.isEmpty ? nil : value }
                    InspectorProfile.name = value
                })
    }

    private var inspectedOn: Binding<String> {
        Binding(get: { model.report.edgeData.inspectedOn ?? "" },
                set: { value in model.report.editEdge { $0.inspectedOn = value.isEmpty ? nil : value } })
    }

    private var missing: [String] { model.report.routineTenancyMissing }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Tenancy details").padding(.top, 10)
            VStack(spacing: 10) {
                if !missing.isEmpty {
                    Text("Printed on page 2. Fill these in, or tap Not known.")
                        .font(.caption.weight(.medium)).foregroundStyle(Color.orange).frame(maxWidth: .infinity, alignment: .leading)
                }
                KnownField(title: "Tenant/s", text: field(\.tenantNames), placeholder: "Names on the lease")
                KnownField(title: "Tenancy start", text: field(\.tenancyStart), placeholder: "dd/mm/yyyy")
                KnownField(title: "Tenancy end", text: field(\.tenancyEnd), placeholder: "dd/mm/yyyy")
                KnownField(title: "Lease amount (rent per week)", text: field(\.rentAmount), placeholder: "$650 per week")
                HStack(spacing: 10) {
                    LabeledField(title: "Inspected by", text: inspectedBy, placeholder: "Your name", plain: true)
                    LabeledField(title: "Inspected on", text: inspectedOn, placeholder: "dd/mm/yyyy", plain: true)
                }
                LabeledField(title: "Landlord's email (the report is sent here)", text: field(\.landlordEmail), placeholder: "name@example.com", plain: true)
                LabeledField(title: "Video link (optional: paste a Google Drive or Dropbox link)", text: field(\.videoLink), placeholder: "https://…", plain: true)
                HelpDot(text: "Kept for this address: the next report here starts with these filled in.")
            }
            .padding(14)
            .cardStyle()
        }
    }
}

/// A tenancy field that can be answered "Not known", so nothing has to be made up.
private struct KnownField: View {
    var title: String
    @Binding var text: String
    var placeholder: String

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            LabeledField(title: title, text: $text, placeholder: placeholder, plain: true)
            if text.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Not known") { text = ConditionReport.notKnown }
                    .font(.system(.caption, weight: .semibold))
                    .padding(.horizontal, 10).frame(height: 38)
                    .background(Theme.paper, in: Capsule())
                    .buttonStyle(.plain)
            }
        }
    }
}

/// The photo on the cover: the front of the property, found in the video or taken now. Never a
/// room inside.
private struct RoutineCoverCard: View {
    @ObservedObject var model: ReportModel
    @State private var taking = false
    @State private var picked: PhotosPickerItem?

    private var cover: ReportPhoto? { model.report.routineCoverPhoto() }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Cover photo").padding(.top, 4)
            HStack(alignment: .top, spacing: 12) {
                thumb
                VStack(alignment: .leading, spacing: 8) {
                    Text(cover == nil ? "No front photo yet. Take one of the front of the property for the cover."
                                      : "The front of the property, on the cover.")
                        .font(.footnote).foregroundStyle(cover == nil ? Color.orange : Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    buttons
                }
            }
            .padding(14)
            .cardStyle()
        }
        .sheet(isPresented: $taking) {
            CameraPicker { image in use(image) }.ignoresSafeArea()
        }
        .onChange(of: picked) { _, item in load(item) }
    }

    @ViewBuilder
    private var thumb: some View {
        if let cover, let image = InspectionStore.image(model.id, cover) {
            Image(uiImage: image).resizable().scaledToFill().frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            Image(systemName: "house").font(.system(.title)).foregroundStyle(Theme.muted)
                .frame(width: 84, height: 84)
                .background(Theme.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            Button(cover == nil ? "Take a front photo" : "Retake") { taking = true }
                .font(.system(.footnote, weight: .semibold))
                .padding(.horizontal, 12).frame(height: 32)
                .background(Theme.ink, in: Capsule()).foregroundStyle(.white)
                .buttonStyle(.plain)
            PhotosPicker(selection: $picked, matching: .images) {
                Text("Choose a photo").font(.system(.footnote, weight: .semibold))
                    .padding(.horizontal, 12).frame(height: 32)
                    .background(Theme.paper, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private func load(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task { @MainActor in
            if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { use(image) }
            picked = nil
        }
    }

    private func use(_ image: UIImage) {
        guard var photo = InspectionStore.addPhoto(image, to: model.id, time: nil, phase: model.phase) else { return }
        photo.seenView = PhotoView.front.rawValue
        var data = model.report.routineData
        data.cover = photo
        data.coverPhoto = nil
        model.report.routine = data
    }
}

/// Free text for the recommendations page. Until it is typed, it lists the areas that need work.
private struct RoutineRecommendationsCard: View {
    @ObservedObject var model: ReportModel
    var areas: [RoutineAreaView]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Recommendations").padding(.top, 10)
            VStack(alignment: .leading, spacing: 8) {
                TextField("Recommendations", text: text, axis: .vertical)
                    .font(.system(.subheadline))
                    .lineLimit(3...12)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background(Theme.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                if model.report.routineData.recommendations != nil {
                    Button("Make from the areas again") {
                        var data = model.report.routineData
                        data.recommendations = nil
                        model.report.routine = data
                    }
                    .font(.system(.footnote, weight: .semibold))
                }
            }
            .padding(14)
            .cardStyle()
        }
    }

    private var text: Binding<String> {
        Binding(get: { model.report.routineRecommendations(areas) },
                set: { value in
                    var data = model.report.routineData
                    data.recommendations = value
                    model.report.routine = data
                })
    }
}

/// The inspector's own signature, printed beside "Inspected by". Optional.
private struct RoutineSignCard: View {
    @ObservedObject var model: ReportModel
    @State private var signing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Inspected by (signature, optional)").padding(.top, 10)
            Button { signing = true } label: {
                VStack(spacing: 6) {
                    if let name = model.report.startAgent.fileName,
                       let image = UIImage(contentsOfFile: InspectionStore.signatureURL(model.id, name).path) {
                        Image(uiImage: image).resizable().scaledToFit().frame(height: 54)
                        Text(model.report.startAgent.date).font(.caption).foregroundStyle(Theme.muted)
                    } else {
                        Text("Tap to sign").font(.system(.subheadline, weight: .medium)).foregroundStyle(Theme.muted)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 76)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.muted.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            }
            .buttonStyle(.plain)
        }
        .sheet(isPresented: $signing) {
            SignatureSheet(title: "Inspected by") { image in sign(image) }
        }
    }

    private func sign(_ image: UIImage?) {
        guard let image, let data = image.pngData() else {
            model.report.startAgent = ReportSignature()
            return
        }
        let name = "signature-start-agent.png"
        guard (try? data.write(to: InspectionStore.signatureURL(model.id, name), options: .atomic)) != nil else { return }
        model.report.startAgent = ReportSignature(fileName: name, date: ReportModel.today)
    }
}

// MARK: - Preview before sending

/// Which file goes to the landlord from a routine report. Named plainly so the wrong one isn't sent.
enum ReportDocument: String, CaseIterable, Identifiable {
    case full, summary
    var id: String { rawValue }

    var label: String { self == .full ? "Full routine report (PDF)" : "Landlord summary (PDF)" }
    var title: String { self == .full ? "Routine inspection report" : "Landlord summary" }
}

/// A report ready to send, shown first so it can be checked. Email opens Mail with the landlord's
/// address already in To (without one, Mail's send arrow stays grey); Share offers everything else.
struct ReportPreviewFile: Identifiable {
    var url: URL
    var title: String
    /// Set on a routine report's files, which can be swapped for each other before sending.
    var document: ReportDocument? = nil
    var id: String { url.absoluteString }
}

struct ReportPreviewSheet: View {
    var file: ReportPreviewFile
    @ObservedObject var model: ReportModel
    /// Makes a routine report's full report or landlord summary; `true` when the video goes with it.
    /// Nil for other reports.
    var make: ((ReportDocument, Bool) -> ReportPreviewFile?)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var mailing = false
    @State private var sharing = false
    @State private var noMail = false
    @State private var shown: ReportPreviewFile?
    @State private var withVideo = false
    @State private var video: URL?
    @State private var makingVideo = false
    /// The interactive report goes with the PDF as an HTML file (a hosted link comes later).
    @State private var withPage = true
    @State private var page: URL?
    @State private var makingPage = false

    private var current: ReportPreviewFile { shown ?? file }

    private var email: Binding<String> {
        Binding(get: { model.report.routineData.landlordEmail },
                set: { value in
                    guard !model.report.isLocked else { return }
                    var data = model.report.routineData
                    data.landlordEmail = value.trimmingCharacters(in: .whitespaces)
                    model.report.routine = data
                })
    }

    private var hasEmail: Bool { ReportMail.isEmail(model.report.routineData.landlordEmail) }

    /// The PDF, the interactive report beside it, and the video when it goes too.
    private var attachments: [URL] {
        var out = [current.url]
        if withPage, let page { out.append(page) }
        if withVideo, let video { out.append(video) }
        return out
    }

    /// What the share sheet carries: a line saying what the two files are, then the files.
    private var shareItems: [Any] {
        var out: [Any] = []
        if withPage, page != nil { out.append(ReportMail.pageNote) }
        return out + attachments.map { $0 as Any }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                PDFPreview(url: current.url)
                sendBar
            }
            .navigationTitle(current.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Edit") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { sharing = true } label: { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Share")
                        .disabled(makingVideo || makingPage)
                }
            }
        }
        .sheet(isPresented: $mailing) {
            MailComposer(to: hasEmail ? [model.report.routineData.landlordEmail] : [], subject: ReportMail.subject(model.report, title: current.title),
                         body: ReportMail.body(model.report, document: current.document, video: withVideo && video != nil,
                                               page: withPage && page != nil),
                         attachment: current.url, extra: Array(attachments.dropFirst())) { mailing = false }
                .ignoresSafeArea()
        }
        .sheet(isPresented: $sharing) { ShareSheet(items: shareItems) }
        .task { makePage() }
    }

    /// Makes the interactive report (one HTML file with every photo in it) to go with the PDF.
    private func makePage() {
        guard withPage, page == nil, !makingPage else { return }
        makingPage = true
        let report = model.report
        let store = model.store
        let properties = PropertyStore.shared
        properties.sync(reports: store.reports)
        let property = properties.property(for: report)
        let changes = properties.changes(for: report, reports: store)
        Task { @MainActor in
            let files = await ReportWeb.make(report: report, property: property, changes: changes)
            makingPage = false
            page = files?.html
            if files == nil { withPage = false }
        }
    }

    private var pageToggle: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Send the interactive report too", isOn: Binding(get: { withPage }, set: { on in
                withPage = on
                if on { makePage() }
            }))
            .font(.system(.subheadline, weight: .medium)).tint(Theme.ink)
            if makingPage {
                HStack(spacing: 6) {
                    ProgressView()
                    Text("Making the interactive report…").font(.caption)
                }
            } else if withPage {
                Text("PDF and interactive report together: the interactive report is an .html file that opens in any browser, with search and every photo.")
                    .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var sendBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if make != nil { documentChoice }
            Text(current.url.lastPathComponent).font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
            if model.report.kind == .periodic {
                Text("Routine reports go to the landlord, not the tenant.").font(.caption).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 8) {
                Image(systemName: "envelope").foregroundStyle(Theme.muted)
                TextField("Landlord's email", text: email)
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .font(.system(.subheadline))
            }
            .padding(.horizontal, 12).frame(height: 42)
            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            if !hasEmail {
                Text("Add the landlord's email so Mail can send it. Without a recipient the send arrow in Mail stays grey: type one in To there instead.")
                    .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            pageToggle
            if model.report.hasVideo { videoToggle }
            if noMail {
                Text("Mail isn't set up on this iPhone. Use Share to send it another way.")
                    .font(.caption.weight(.medium)).foregroundStyle(Color.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button(current.document == .summary ? "Email summary" : "Email") {
                    if MFMailComposeViewController.canSendMail() { mailing = true } else { noMail = true; sharing = true }
                }
                .buttonStyle(PrimaryButton())
                .disabled(makingVideo || makingPage)
                Button("Share") { sharing = true }.buttonStyle(SecondaryButton()).disabled(makingVideo || makingPage)
            }
        }
        .padding(14)
        .background(Color.white)
        .overlay(alignment: .top) { Divider() }
    }

    /// The two files a routine report can send, side by side, the one shown marked.
    private var documentChoice: some View {
        HStack(spacing: 8) {
            ForEach(ReportDocument.allCases) { d in
                let on = (current.document ?? .full) == d
                Button { pick(d) } label: {
                    Text(d.label).font(.system(.footnote, weight: .semibold)).multilineTextAlignment(.center)
                        .lineLimit(2).minimumScaleFactor(0.8)
                        .foregroundStyle(on ? Color.white : Theme.ink)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(on ? Theme.ink : Theme.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var videoToggle: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Send the walkthrough video too", isOn: Binding(get: { withVideo }, set: { on in setVideo(on) }))
                .font(.system(.subheadline, weight: .medium)).tint(Theme.ink)
            if makingVideo {
                HStack(spacing: 6) {
                    ProgressView()
                    Text("Making the video…").font(.caption)
                }
            } else if withVideo {
                Text("The video is attached with the PDF. Large videos go by Mail Drop.").font(.caption).foregroundStyle(Theme.muted)
            }
        }
    }

    private func pick(_ d: ReportDocument) {
        guard d != (current.document ?? .full), let made = make?(d, withVideo && video != nil) else { return }
        shown = made
    }

    private func setVideo(_ on: Bool) {
        withVideo = on
        guard on else {
            if current.document == .full, let made = make?(.full, false) { shown = made }
            return
        }
        guard video == nil else {
            if current.document == .full, let made = make?(.full, true) { shown = made }
            return
        }
        makingVideo = true
        let report = model.report
        Task { @MainActor in
            let url = await WalkthroughShare.export(report)
            makingVideo = false
            video = url
            if url == nil {
                withVideo = false
                model.show("The video couldn't be made. Free up some space on this iPhone, then try again.")
            } else if current.document == .full, let made = make?(.full, true) {
                shown = made
            }
        }
    }
}

/// The subject, message and address checks for sending a report.
enum ReportMail {
    static func isEmail(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard let at = t.firstIndex(of: "@"), !t.contains(" ") else { return false }
        return at > t.startIndex && t[t.index(after: at)...].contains(".")
    }

    static func subject(_ report: ConditionReport, title: String) -> String {
        report.address.isEmpty ? title : "\(title): \(report.address)"
    }

    /// Said with the files when the interactive report goes with the PDF.
    static let pageNote = "Attached: the PDF report and the interactive report. Open the .html file in any browser to search the report and see every photo."

    static func body(_ report: ConditionReport, document: ReportDocument? = nil, video: Bool = false, page: Bool = false) -> String {
        let what: String
        if document == .summary {
            what = "a summary of the routine inspection"
        } else {
            what = report.kind == .periodic ? "the routine inspection report" : "the \(report.displayTitle.lowercased())"
        }
        let place = report.address.isEmpty ? "" : " for \(report.address)"
        let link = report.routineData.videoLink.trimmingCharacters(in: .whitespacesAndNewlines)
        var extra = ""
        if video {
            extra = " The walkthrough video is attached too."
        } else if !link.isEmpty, report.kind == .periodic {
            extra = "\n\nWalkthrough video: \(link)"
        }
        if page { extra += " The interactive report is attached as well: open the .html file in any browser to search it and see every photo." }
        let by = RoutineReportPDF.inspector(report)
        return "Hello,\n\nPlease find attached \(what)\(place).\(extra)\n\nKind regards,\n\(by)"
    }
}

struct PDFPreview: UIViewRepresentable {
    var url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = UIColor(white: 0.93, alpha: 1)
        view.document = PDFDocument(url: url)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url { view.document = PDFDocument(url: url) }
    }
}

struct MailComposer: UIViewControllerRepresentable {
    var to: [String]
    var subject: String
    var body: String
    var attachment: URL
    /// More files after the PDF, such as the walkthrough video.
    var extra: [URL] = []
    var finished: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finished: finished) }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let mail = MFMailComposeViewController()
        mail.mailComposeDelegate = context.coordinator
        mail.setToRecipients(to)
        mail.setSubject(subject)
        mail.setMessageBody(body, isHTML: false)
        for file in [attachment] + extra {
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { continue }
            let types = ["pdf": "application/pdf", "mp4": "video/mp4", "mov": "video/quicktime", "txt": "text/plain"]
            mail.addAttachmentData(data, mimeType: types[file.pathExtension.lowercased()] ?? "application/octet-stream", fileName: file.lastPathComponent)
        }
        return mail
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let finished: () -> Void
        init(finished: @escaping () -> Void) { self.finished = finished }

        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            controller.dismiss(animated: true)
            finished()
        }
    }
}
