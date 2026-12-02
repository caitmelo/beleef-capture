import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: ProjectStore
    @State private var scanning = false
    @State private var path: [UUID] = []
    @State private var showSettings = false
    @State private var showNoLidar = false
    @State private var recovering = false
    @State private var canRecover = ScanViewController.hasUnsavedPartial
    @State private var confirmDelete: Project?
    @EnvironmentObject private var inspections: InspectionStore
    @AppStorage("scanAlsoInspect") private var alsoInspect = false
    /// The home just scanned, while asking whether it needs an inspection report.
    @State private var offer: Project?
    @State private var makingReport = false
    @State private var openReport: ReportRef?
    @State private var afterReport: UUID?
    @State private var madeReport: ReportRef?
    /// The guide (first time) and the filming-permission tick, shown before the camera opens.
    @State private var beforeFilming = false
    @State private var consent: FilmingConsent?
    @State private var reporting: Project?
    @AppStorage("scanGuideSeen") private var guideSeen = false
    /// The "Your plan style" screen, shown once before the first scan while no style has been matched.
    @AppStorage("planStyleAsked") private var styleAsked = false
    @State private var askStyle = false

    struct ReportRef: Identifiable {
        var id: UUID
        var homeID: UUID
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    scanCard
                    if canRecover { recoverCard }
                    if store.projects.isEmpty {
                        emptyState
                    } else {
                        Text("Homes")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                            .textCase(.uppercase)
                            .padding(.top, 8)
                        LazyVStack(spacing: 12) {
                            ForEach(store.projects) { project in
                                Button { path.append(project.id) } label: { ProjectRow(project: project) }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button("Duplicate", systemImage: "plus.square.on.square") {
                                            if let copy = store.duplicate(project.id) { path.append(copy.id) }
                                        }
                                        if store.hasScan(project.id) {
                                            Button("Report a problem with this scan", systemImage: "exclamationmark.bubble") { reporting = project }
                                        }
                                        Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = project }
                                    }
                            }
                        }
                    }
                }
                .padding(20)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationDestination(for: UUID.self) { id in
                EditorScreen(projectID: id)
                    .toolbar(.hidden, for: .tabBar)
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .fullScreenCover(isPresented: $scanning) {
            ScanFlowView(consent: consent, closed: { project in
                // Shared from the finished plan: back to the list, without opening the editor.
                scanning = false
                afterReport = nil
                madeReport = nil
                if ProjectStore.hasVideo(project.id) { offer = project }
            }) { project in
                scanning = false
                guard let project else { return }
                // The same walk can fill in a condition report, if its video was saved.
                afterReport = project.id
                madeReport = nil
                if ProjectStore.hasVideo(project.id) { offer = project } else { path = [project.id] }
            }
            .environmentObject(store)
            .environmentObject(inspections)
        }
        // The report opens only once this sheet has gone: two covers can't change places in one step.
        .sheet(item: $offer, onDismiss: {
            if let ref = madeReport {
                madeReport = nil
                openReport = ref
            } else if let id = afterReport {
                path = [id]
            }
        }) { project in
            InspectionOfferSheet(project: project, busy: makingReport) { kind in
                afterReport = project.id
                guard let kind else {
                    offer = nil
                    return
                }
                makingReport = true
                Task { @MainActor in
                    let report = await ScanInspection.make(from: project, kind: kind, inspections: inspections)
                    makingReport = false
                    madeReport = report.map { ReportRef(id: $0.id, homeID: project.id) }
                    offer = nil
                }
            }
            .interactiveDismissDisabled(makingReport)
        }
        .fullScreenCover(item: $openReport, onDismiss: { if let id = afterReport { path = [id] } }) { ref in
            NavigationStack { ConditionReportScreen(reportID: ref.id) }
                .environmentObject(inspections)
                .environmentObject(store)
        }
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(store) }
        // The camera opens only once this sheet has gone, and only if the box was ticked.
        .sheet(isPresented: $beforeFilming, onDismiss: { if consent != nil { scanning = true } }) {
            BeforeFilmingSheet(purpose: "scan", showGuide: !guideSeen, name: store.consentName) { record in
                guideSeen = true
                consent = record
            }
        }
        .sheet(item: $reporting) { project in ProblemReportSheet(project: project) }
        // Asked once. Whatever is chosen, the scan carries on afterwards.
        .sheet(isPresented: $askStyle, onDismiss: {
            styleAsked = true
            beforeFilming = true
        }) {
            PlanStyleDoor().environmentObject(store)
        }
        .alert("This device can't scan", isPresented: $showNoLidar) {
            Button("Start a blank plan") {
                let p = store.createBlank(addressLine1: "", addressLine2: "")
                path.append(p.id)
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text("Scanning needs the LiDAR sensor on an iPhone 12 Pro or newer, or an iPad Pro. You can still open, edit and export homes here, or draw a plan by hand.")
        }
        .confirmationDialog("Delete this home?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let p = confirmDelete { store.delete(p.id) }
            }
        } message: {
            Text("The scan, plan and exports for \(confirmDelete?.title ?? "this home") will be removed from this iPhone.")
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Beleef").font(Theme.title(34))
                Text("Floor plans from a LiDAR scan").foregroundStyle(Theme.muted)
            }
            Spacer()
            Button { showSettings = true } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(Color.white, in: Circle())
                    .overlay(Circle().stroke(Theme.line))
            }
            .accessibilityLabel("Settings")
        }
    }

    private var scanCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "viewfinder")
                .font(.system(size: 28, weight: .medium))
            Text("Scan a home").font(Theme.title(22))
            Text("Walk the whole home in one go, room to room and up the stairs. The plan is ready to edit when you finish.")
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Also make an inspection report", isOn: $alsoInspect)
                .font(.system(size: 15, weight: .medium))
                .tint(Theme.ink)
            Button("Start scanning") {
                if Device.canScan {
                    consent = nil
                    if !styleAsked && !store.hasAnyTemplate {
                        askStyle = true
                    } else {
                        beforeFilming = true
                    }
                } else {
                    showNoLidar = true
                }
            }
            .buttonStyle(PrimaryButton())
            Button("Draw a plan by hand") {
                let p = store.createBlank(addressLine1: "", addressLine2: "")
                path.append(p.id)
            }
            .font(.system(size: 15, weight: .medium))
            .frame(maxWidth: .infinity)
        }
        .padding(20)
        .cardStyle()
    }

    private var recoverCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "arrow.counterclockwise.circle.fill").font(.title2).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("An unsaved scan is on this iPhone").font(.system(size: 15, weight: .semibold))
                Text("The app closed before it was saved.").font(.footnote).foregroundStyle(Theme.muted)
            }
            Spacer()
            if recovering {
                ProgressView()
            } else {
                Button("Open") { recover() }.font(.system(size: 15, weight: .semibold))
            }
        }
        .padding(16)
        .cardStyle()
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.dashed").font(.largeTitle).foregroundStyle(Theme.muted)
            Text("No homes yet").font(.headline)
            Text("Your scanned homes will appear here.").foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private func recover() {
        recovering = true
        Task {
            let result = await ScanViewController.recoverPartial()
            await MainActor.run {
                recovering = false
                canRecover = ScanViewController.hasUnsavedPartial
                if let result, let p = store.createProject(scanJSON: result.json, usdz: result.usdz, addressLine1: "", addressLine2: "") {
                    path.append(p.id)
                }
            }
        }
    }
}

struct ProjectRow: View {
    var project: Project

    var body: some View {
        HStack(spacing: 14) {
            PlanThumbnail(project: project)
                .frame(width: 84, height: 84)
                .background(Theme.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(project.title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    if project.isSample {
                        Text("Sample")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .frame(height: 18)
                            .background(Theme.paper, in: Capsule())
                            .overlay(Capsule().stroke(Theme.line))
                    }
                }
                if !project.addressLine2.isEmpty {
                    Text(project.addressLine2).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Text(summary).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                // Only homes that came from a scan say how much of the plan the scanner read.
                if FileManager.default.fileExists(atPath: ProjectStore.scanURL(project.id).path) {
                    Text(project.accuracy.title).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                }
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
        }
        .padding(12)
        .cardStyle()
    }

    private var summary: String {
        let rooms = project.floors.reduce(0) { $0 + $1.rooms.count }
        let area = MeasureFormat.area(project.internalArea)
        let date = project.updatedAt.formatted(date: .abbreviated, time: .omitted)
        return "\(rooms) rooms · \(area) · \(date)"
    }
}

/// Small static drawing of the first floor.
struct PlanThumbnail: View {
    var project: Project

    var body: some View {
        Canvas { context, size in
            guard let floor = project.floors.first, let b = floor.bounds else { return }
            let vp = PlanViewport.fit(min: b.min, max: b.max, in: CGRect(origin: .zero, size: size), margin: 8)
            let shown: PlanTemplate = project.template == .mono ? .mono : .colour
            let style = PlanStyle.make(shown, accent: UIColor(hex: project.accentHex) ?? .systemTeal,
                                       overrides: project.brandTemplate(for: shown))
            context.withCGContext { cg in
                var options = PlanDrawOptions()
                options.showText = false
                PlanRenderer.draw(floor, in: cg, viewport: vp, style: style, options: options)
            }
        }
    }
}
