import MessageUI
import PDFKit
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
            sectionTitle("Inspection findings").padding(.top, 4)
            Text("A short note for each area. The notes come from the video where it was read: check and change them as needed.")
                .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            ForEach(areas) { area in
                RoutineAreaCard(model: model, area: area, coverID: model.report.routineData.coverPhoto,
                                addPhoto: { addingPhoto = RoutineAreaTarget(id: area.id) })
                    .disabled(locked)
            }
            if !locked {
                Button { newArea = ""; naming = true } label: {
                    Label("Add an area", systemImage: "plus").font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 46)
                }
                .cardStyle()
            }
            RoutineTenancyCard(model: model).disabled(locked)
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
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted)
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
            Text(label).font(.system(size: 12, weight: .semibold))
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
                Text(area.name).font(.system(size: 16, weight: .semibold))
                if !area.rooms.isEmpty {
                    Text(area.rooms.joined(separator: ", ")).font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
                }
            }
            Spacer()
            Button(area.notApplicable ? "Has this" : "N/A") { edit { $0.notApplicable = !area.notApplicable } }
                .font(.system(size: 13, weight: .semibold))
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
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).frame(width: 32, height: 28)
            }
        }
    }

    private var noteField: some View {
        TextField("Condition notes, one or two sentences", text: Binding(get: { area.note }, set: { text in edit { $0.note = text } }), axis: .vertical)
            .font(.system(size: 15))
            .lineLimit(2...6)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func remove() {
        var data = model.report.routineData
        data.areas.removeAll { $0.id == area.id }
        model.report.routine = data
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
                Image(systemName: "camera").font(.system(size: 15)).frame(width: 64, height: 48)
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
                    Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(.white)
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
                    model.report.routine = data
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Tenancy details").padding(.top, 10)
            VStack(spacing: 10) {
                LabeledField(title: "Tenant names", text: field(\.tenantNames), placeholder: "Names on the lease", plain: true, lines: 2)
                HStack(spacing: 10) {
                    LabeledField(title: "Tenancy start", text: field(\.tenancyStart), placeholder: "dd/mm/yyyy", plain: true)
                    LabeledField(title: "Tenancy end", text: field(\.tenancyEnd), placeholder: "dd/mm/yyyy", plain: true)
                }
                LabeledField(title: "Rent / lease amount", text: field(\.rentAmount), placeholder: "$650 per week", plain: true)
                LabeledField(title: "Landlord's email (the report is sent here)", text: field(\.landlordEmail), placeholder: "name@example.com", plain: true)
                HStack(spacing: 10) {
                    LabeledField(title: "Inspected by", text: inspectedBy, placeholder: "Name", plain: true)
                    LabeledField(title: "Inspected on", text: inspectedOn, placeholder: "dd/mm/yyyy", plain: true)
                }
                LabeledField(title: "Walk-through video link (optional)", text: field(\.videoLink), placeholder: "https://…", plain: true)
                Text("Kept for this address: the next report here starts with these filled in.")
                    .font(.caption).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .cardStyle()
        }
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
                    .font(.system(size: 15))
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
                    .font(.system(size: 13, weight: .semibold))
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
                        Text("Tap to sign").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.muted)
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

/// A report ready to send, shown first so it can be checked. Email opens Mail with the landlord's
/// address already in To (without one, Mail's send arrow stays grey); Share offers everything else.
struct ReportPreviewFile: Identifiable {
    var url: URL
    var title: String
    var id: String { url.absoluteString }
}

struct ReportPreviewSheet: View {
    var file: ReportPreviewFile
    @ObservedObject var model: ReportModel
    @Environment(\.dismiss) private var dismiss
    @State private var mailing = false
    @State private var sharing = false
    @State private var noMail = false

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

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                PDFPreview(url: file.url)
                sendBar
            }
            .navigationTitle(file.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Edit") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { sharing = true } label: { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Share")
                }
            }
        }
        .sheet(isPresented: $mailing) {
            MailComposer(to: hasEmail ? [model.report.routineData.landlordEmail] : [], subject: ReportMail.subject(model.report, title: file.title),
                         body: ReportMail.body(model.report), attachment: file.url) { mailing = false }
                .ignoresSafeArea()
        }
        .sheet(isPresented: $sharing) { ShareSheet(items: [file.url]) }
    }

    private var sendBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.report.kind == .periodic {
                Text("Routine reports go to the landlord, not the tenant.").font(.caption).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 8) {
                Image(systemName: "envelope").foregroundStyle(Theme.muted)
                TextField("Landlord's email", text: email)
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .font(.system(size: 15))
            }
            .padding(.horizontal, 12).frame(height: 42)
            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            if !hasEmail {
                Text("Add the landlord's email so Mail can send it. Without a recipient the send arrow in Mail stays grey: type one in To there instead.")
                    .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            if noMail {
                Text("Mail isn't set up on this iPhone. Use Share to send it another way.")
                    .font(.caption.weight(.medium)).foregroundStyle(Color.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button("Email") {
                    if MFMailComposeViewController.canSendMail() { mailing = true } else { noMail = true; sharing = true }
                }
                .buttonStyle(PrimaryButton())
                Button("Share") { sharing = true }.buttonStyle(SecondaryButton())
            }
        }
        .padding(14)
        .background(Color.white)
        .overlay(alignment: .top) { Divider() }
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

    static func body(_ report: ConditionReport) -> String {
        let what = report.kind == .periodic ? "the routine inspection report" : "the \(report.displayTitle.lowercased())"
        let place = report.address.isEmpty ? "" : " for \(report.address)"
        let by = (report.edgeData.inspectedBy ?? "").trimmingCharacters(in: .whitespaces)
        return "Hello,\n\nPlease find attached \(what)\(place).\n\nKind regards,\n\(by)"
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
    var finished: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finished: finished) }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let mail = MFMailComposeViewController()
        mail.mailComposeDelegate = context.coordinator
        mail.setToRecipients(to)
        mail.setSubject(subject)
        mail.setMessageBody(body, isHTML: false)
        if let data = try? Data(contentsOf: attachment) {
            let type = attachment.pathExtension.lowercased() == "pdf" ? "application/pdf" : "text/plain"
            mail.addAttachmentData(data, mimeType: type, fileName: attachment.lastPathComponent)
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
