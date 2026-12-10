import MessageUI
import SwiftUI

/// What the Ready screen shows: the floor plan, the inspection report, or both from one walk.
struct ReadyTarget: Identifiable, Equatable {
    let id = UUID()
    var planID: UUID?
    var reportID: UUID?
}

/// Where "Fix something" goes.
enum ReadyFix {
    case plan(UUID)
    case report(UUID)
}

/// A small ring and "Plan 96%". Tapping it goes to the next thing still to finish.
struct ProgressRing: View {
    var label: String
    var percent: Int
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                ZStack {
                    Circle().stroke(Theme.line, lineWidth: 3)
                    Circle().trim(from: 0, to: CGFloat(min(max(percent, 0), 100)) / 100)
                        .stroke(Theme.ink, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 16, height: 16)
                Text("\(label) \(percent)%")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 9)
            .frame(height: 32)
            .background(Color.white, in: Capsule())
            .overlay(Capsule().stroke(Theme.line))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label) \(percent) percent done")
        .accessibilityHint(percent < 100 ? "Shows the next thing to finish" : "")
    }
}

/// A message ready for Mail.
struct MailDraft: Identifiable {
    let id = UUID()
    var to: [String]
    var subject: String
    var body: String
    var files: [URL]
}

/// After Finish: everything is built and checked, the documents are made, and this is the one screen
/// left. The preview, one Send row per person, and "Fix something".
struct ReadyScreen: View {
    var target: ReadyTarget
    var fix: (ReadyFix) -> Void
    var close: () -> Void
    /// Starts More › Add building on the plan. Nil hides the "Granny flat or studio?" line.
    var addBuilding: (() -> Void)? = nil
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var inspections: InspectionStore
    @ObservedObject private var properties = PropertyStore.shared
    @ObservedObject private var handoff = ReportHandoff.shared
    @State private var reportID: UUID?
    @State private var files: [SendDocument: URL] = [:]
    /// The plan pack's pictures (a PNG for each page), shared with the PDFs.
    @State private var planImages: [URL] = []
    @State private var shown: SendDocument?
    @State private var working = false
    @State private var mail: MailDraft?
    @State private var sharing: ShareItems?
    @State private var asking: SendRow?
    @State private var typedEmail = ""
    @State private var shareWeb = false
    @State private var problem: String?

    private var project: Project? { target.planID.flatMap { projects.project($0) } }
    private var report: ConditionReport? { reportID.flatMap { inspections.report($0) } }
    private var address: String {
        if let report, !report.address.isEmpty { return report.address }
        return project.map { PropertyStore.address(of: $0) } ?? ""
    }
    private var property: PropertyRecord? { properties.property(forAddress: address) }
    private var waitingForReport: Bool { reportID == nil && target.planID != nil && handoff.homeID == target.planID && handoff.preparing }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            preview
            if let addBuilding, let project, !project.hasSeveralBuildings {
                AddBuildingLine(projectID: project.id, add: addBuilding)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color.white)
            }
            sendList
        }
        .background(Theme.paper.ignoresSafeArea())
        .onAppear {
            reportID = target.reportID
            takeReportIfReady()
            make()
        }
        .onChange(of: handoff.ready) { _, _ in
            if takeReportIfReady() { make() }
        }
        .sheet(item: $mail) { draft in
            MailComposer(to: draft.to, subject: draft.subject, body: draft.body, attachment: draft.files[0],
                         extra: Array(draft.files.dropFirst())) { mail = nil }
                .ignoresSafeArea()
        }
        .sheet(item: $sharing) { s in ShareSheet(items: s.items) }
        .reportWebShare(start: $shareWeb, store: inspections) { report ?? ConditionReport(kind: .ingoing, address: address) }
        .alert(asking?.target == .tenant ? "Tenant's email" : "Landlord's email",
               isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            TextField("name@example.com", text: $typedEmail)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Send") {
                if var row = asking {
                    row.email = typedEmail.trimmingCharacters(in: .whitespaces)
                    asking = nil
                    send(row)
                }
            }
            Button("Cancel", role: .cancel) { asking = nil }
        } message: {
            Text("Kept for the next report at this address.")
        }
    }

    // MARK: Pieces

    private var topBar: some View {
        HStack(spacing: 8) {
            Button { close() } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).frame(width: 40, height: 40)
            }
            .accessibilityLabel("Close")
            VStack(alignment: .leading, spacing: 0) {
                Text("Ready").font(.system(size: 17, weight: .semibold))
                Text(address.isEmpty ? "No address" : address).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let project {
                ProgressRing(label: "Plan", percent: Self.planPercent(project)) { fix(.plan(project.id)) }
            }
            if let report {
                ProgressRing(label: "Report", percent: report.progressPercent(previous: report.lastVisit(among: inspections.reports))) {
                    fix(.report(report.id))
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.white)
        .overlay(alignment: .bottom) { Divider() }
        .foregroundStyle(Theme.ink)
    }

    /// The document shown, with a switch when there is more than one.
    private var preview: some View {
        VStack(spacing: 8) {
            if documents.count > 1 {
                Picker("Document", selection: Binding(get: { current ?? .fullReport }, set: { shown = $0 })) {
                    ForEach(documents, id: \.self) { d in Text(Self.label(d)).tag(d) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14)
                .padding(.top, 8)
            }
            ZStack {
                if let d = current, let url = files[d] {
                    PDFPreview(url: url)
                } else if working {
                    ProgressView().tint(Theme.ink)
                } else {
                    Text(problem ?? "Nothing to show yet.").font(.footnote).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center).padding(20)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.93))
            if waitingForReport {
                ReportProgressCard().padding(.horizontal, 14)
            }
        }
    }

    /// One Share: every PDF and the plan pack's pictures. Emailing a person, Beleef and fixing are in More.
    private var sendList: some View {
        HStack(spacing: 10) {
            Button { shareAll() } label: {
                Label(waitingForReport ? "Share plan pack" : "Share", systemImage: "square.and.arrow.up")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Theme.ink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(allFiles.isEmpty || working)
            .opacity(allFiles.isEmpty || working ? 0.4 : 1)
            Menu {
                ForEach(rows.filter { $0.target != .share }) { row in
                    Button(row.title, systemImage: row.target == .beleef ? "icloud.and.arrow.up" : "envelope") { tap(row) }
                        .disabled(!row.enabled || working)
                }
                Button("Fix something", systemImage: "pencil") { fixSomething() }
            } label: {
                Text("More")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 52)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line))
            }
        }
        .padding(14)
        .background(Color.white)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: What is sent

    /// Everything made: the report, the summary, the plan PDF and the plan's pictures.
    private var allFiles: [URL] {
        documents.compactMap { files[$0] } + planImages
    }

    private func shareAll() {
        let urls = allFiles
        if !urls.isEmpty { sharing = ShareItems(items: urls) }
    }

    private var documents: [SendDocument] {
        [SendDocument.fullReport, .landlordSummary, .floorPlan].filter { files[$0] != nil }
    }

    private var current: SendDocument? { shown.flatMap { files[$0] != nil ? $0 : nil } ?? documents.first }

    private var landlordName: String {
        let typed = report?.edgeData.landlordName ?? ""
        return property?.landlordName ?? typed
    }

    private var rows: [SendRow] {
        let tenants = report.map { r in
            r.tenants.map(\.name).filter { !$0.isEmpty }.isEmpty
                ? r.routineData.tenantNames.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                : r.tenants.map(\.name).filter { !$0.isEmpty }
        } ?? []
        let email = property?.landlordEmail ?? report?.routineData.landlordEmail ?? ""
        // A plan with a level that did not scan well is never sent: it goes back to the plan to be rescanned.
        let planReady = project.map { $0.levelsToRescan.isEmpty } ?? false
        return SendPlanner.rows(kind: report?.kind, hasPlan: planReady, landlordName: landlordName, landlordEmail: email,
                                tenants: tenants, tenantEmail: property?.tenantEmail ?? "",
                                uploadReady: report != nil && BeleefReportUpload.endpoint != nil)
    }

    private static func label(_ d: SendDocument) -> String {
        switch d {
        case .fullReport: return "Report"
        case .landlordSummary: return "Summary"
        case .floorPlan: return "Plan"
        }
    }

    /// Never near 100% while a level must be rescanned.
    static func planPercent(_ p: Project) -> Int { p.planPercent }

    // MARK: Actions

    /// The report made from the same walk ("Both") joins this screen when it is ready.
    @discardableResult
    private func takeReportIfReady() -> Bool {
        guard reportID == nil, let ref = handoff.ready, ref.homeID == target.planID else { return false }
        reportID = ref.id
        handoff.clear()
        return true
    }

    private func make() {
        working = true
        problem = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 50_000_000)
            var made: [SendDocument: URL] = [:]
            if let project, let url = ReadyFiles.planPDF(project, store: projects) { made[.floorPlan] = url }
            if let project { planImages = ReadyFiles.planPNGs(project, store: projects) }
            if let report {
                let previous = report.lastVisit(among: inspections.reports)
                if let url = ConditionReportPDF.write(report, previous: previous) { made[.fullReport] = url }
                if report.kind != .ingoing,
                   let url = LandlordSummaryPDF.write(report, previous: previous ?? inspections.previous(for: report)) {
                    made[.landlordSummary] = url
                }
            }
            files = made
            working = false
            if made.isEmpty { problem = "The files couldn't be made. Free up some space on this iPhone, then try again." }
        }
    }

    private func tap(_ row: SendRow) {
        switch row.target {
        case .landlord, .tenant:
            if ReportMail.isEmail(row.email) {
                send(row)
            } else {
                typedEmail = ""
                asking = row
            }
        case .beleef:
            shareWeb = true
        case .share:
            let urls = row.documents.compactMap { files[$0] }
            if !urls.isEmpty { sharing = ShareItems(items: urls) }
        }
    }

    /// Mail with the right files attached, or the share sheet when Mail isn't set up. The address is kept.
    private func send(_ row: SendRow) {
        let urls = row.documents.compactMap { files[$0] }
        guard !urls.isEmpty else { return }
        remember(row)
        guard MFMailComposeViewController.canSendMail() else {
            sharing = ShareItems(items: urls)
            return
        }
        let to = ReportMail.isEmail(row.email) ? [row.email] : []
        mail = MailDraft(to: to, subject: subject, body: body(for: row), files: urls)
    }

    private func remember(_ row: SendRow) {
        guard ReportMail.isEmail(row.email) else { return }
        if row.target == .landlord {
            properties.rememberContacts(address: address, landlordEmail: row.email)
            if var r = report, !r.isLocked, r.routineData.landlordEmail.isEmpty {
                var data = r.routineData
                data.landlordEmail = row.email
                r.routine = data
                inspections.save(r)
            }
        } else if row.target == .tenant {
            properties.rememberContacts(address: address, tenantEmail: row.email)
        }
    }

    private var subject: String {
        if let report { return ReportMail.subject(report, title: report.displayTitle) }
        return address.isEmpty ? "Floor plan" : "Floor plan: \(address)"
    }

    private func body(for row: SendRow) -> String {
        if let report {
            var text = ReportMail.body(report, document: nil)
            if row.documents.contains(.floorPlan) { text = text.replacingOccurrences(of: "Please find attached ", with: "Please find attached the floor plan and ") }
            return text
        }
        let place = address.isEmpty ? "" : " for \(address)"
        return "Hello,\n\nPlease find attached the floor plan\(place).\n\nKind regards"
    }

    private func fixSomething() {
        if let report, (project == nil || report.progressPercent() < 100) {
            fix(.report(report.id))
        } else if let project {
            fix(.plan(project.id))
        }
    }
}

/// "Granny flat or studio? Add building": one calm line, never a pop-up. × hides it for this home.
struct AddBuildingLine: View {
    var projectID: UUID
    var add: () -> Void
    @AppStorage("addBuildingHidden") private var hiddenRaw = ""

    private var hidden: Bool { hiddenRaw.contains(projectID.uuidString) }

    var body: some View {
        if !hidden && Device.canScan {
            HStack(spacing: 8) {
                Button(action: add) {
                    HStack(spacing: 4) {
                        Text("Granny flat or studio?").foregroundColor(Theme.muted)
                        Text("Add building").fontWeight(.semibold).foregroundColor(Theme.ink).underline()
                        Spacer(minLength: 0)
                    }
                    .font(.footnote)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button { hiddenRaw += projectID.uuidString + "," } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide")
            }
        }
    }
}

/// The floor plan PDF made the way Export makes it: the plan's own style, logo and brand.
enum ReadyFiles {
    @MainActor
    static func planPDF(_ project: Project, store: ProjectStore) -> URL? {
        let input = planInput(project, store: store)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(baseName(project)).pdf")
        do {
            try SheetRenderer.pdf(input).write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// The plan pack's pictures: one PNG for each page of the PDF, 2000 px on the long side.
    @MainActor
    static func planPNGs(_ project: Project, store: ProjectStore) -> [URL] {
        let input = planInput(project, store: store)
        let base = baseName(project)
        let scale = ExportImageSize.web.scale(for: SheetRenderer.page(project))
        let pages = SheetRenderer.pageCount(input)
        var out: [URL] = []
        for n in 0..<pages {
            let image = SheetRenderer.image(input, scale: scale, page: n)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(pages > 1 ? "\(base) page \(n + 1).png" : "\(base).png")
            if let data = image.pngData(), (try? data.write(to: url, options: .atomic)) != nil { out.append(url) }
        }
        return out
    }

    private static func baseName(_ project: Project) -> String {
        PlanNumbers.fileName(from: "\(project.addressLine1.isEmpty ? "Floor plan" : project.addressLine1) - Floor plan")
    }

    @MainActor
    private static func planInput(_ project: Project, store: ProjectStore) -> SheetRenderer.Input {
        var input = SheetRenderer.Input(project: project, template: project.template, includeSite: project.hasSitePanel, siteImage: nil)
        if project.template == .iso3D {
            input.isoImages = project.floors.filter { !$0.walls.isEmpty }.compactMap {
                PlanScene.snapshot($0, options: .cutaway(project), size: CGSize(width: 2400, height: 1800))
            }
        }
        let brand = store.brand(for: project)
        let branded = (brand?.template(for: project.template) != nil && project.templateOff != true)
            || UserDefaults.standard.bool(forKey: "standardBranding")
        if branded {
            input.logo = store.homeLogo(project.id) ?? store.logo(for: project)
            input.logoPlacement = project.logo ?? store.logoPlacement
        } else {
            input.project.agencyName = ""
        }
        return input
    }
}
