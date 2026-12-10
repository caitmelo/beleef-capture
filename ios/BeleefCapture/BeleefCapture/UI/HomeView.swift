import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @EnvironmentObject private var store: ProjectStore
    @State private var scanning = false
    /// The camera was turned off for this app in Settings: scanning can't start until it is back on.
    @State private var cameraOff = false
    @State private var path: [UUID] = []
    @State private var showSettings = false
    @State private var showNoLidar = false
    @State private var recovering = false
    /// The inspection report chosen before the scan couldn't be made (the scan has no video).
    @State private var reportFailed = false
    @State private var canRecover = ScanViewController.hasUnsavedPartial
    @State private var canUndiscard = ScanViewController.hasDiscardedScan
    @State private var confirmDelete: Project?
    @EnvironmentObject private var inspections: InspectionStore
    /// "" for a floor plan only, or the inspection report to make from the same walk. Asked before filming.
    @AppStorage("scanInspectionKind") private var inspectKindRaw = ""
    /// The home whose inspection report is being made in the background while the plan is finished.
    @ObservedObject private var handoff = ReportHandoff.shared
    /// The floor plan is finished, so the report opens as soon as it is ready.
    @State private var wantsReport = false
    @State private var openReport: ReportHandoff.Ref?
    /// The guide (first time) and the filming-permission tick, shown before the camera opens.
    @State private var beforeFilming = false
    @State private var consent: FilmingConsent?
    @State private var reporting: Project?
    @State private var filesFor: Project?
    @State private var sharingScan: Project?
    @State private var importing = false
    @State private var importNote: String?
    /// Homes made with an older version, offered a rebuild once after each app update.
    @State private var rebuildOffer: [Project] = []
    @State private var showRebuildOffer = false
    @AppStorage("scanGuideSeen") private var guideSeen = false
    /// The "Your plan style" screen, shown once before the first scan while no style has been matched.
    @AppStorage("planStyleAsked") private var styleAsked = false
    @State private var askStyle = false
    /// "Floor plan style: … ›" under Start scanning: upload, see or change the template.
    @State private var showStyle = false
    @AppStorage("tenantMode") private var tenantMode = false
    /// The "I'm a tenant" row goes once either answer is known: it was tapped, or a scan was started.
    @AppStorage("tenantAsked") private var tenantAsked = false
    /// A scan asked for with Start: its address and job, until the scan is made.
    @ObservedObject private var starter = StartCenter.shared
    @State private var quick: StartChoice?
    /// The scan is finished and its files are made: the one screen left before sending.
    @State private var ready: ReadyTarget?
    @State private var practising = false

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    // One obvious thing to do. A phone that can't scan says so; Inspections is its start.
                    if Device.canScan {
                        VStack(alignment: .leading, spacing: 10) {
                            StartButton(title: "Start scanning", icon: "viewfinder")
                            styleLine
                        }
                    } else {
                        scanCardNeedsPro
                    }
                    if wantsReport && handoff.preparing { preparingCard }
                    if reportFailed {
                        HStack(alignment: .top, spacing: 10) {
                            Text("The inspection report couldn't be made from this scan. Film it from the Inspections tab.")
                                .font(.footnote.weight(.medium)).foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button { reportFailed = false } label: {
                                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28)
                            }
                            .foregroundStyle(Theme.muted)
                            .accessibilityLabel("Dismiss")
                        }
                        .padding(14)
                        .cardStyle()
                    }
                    if canRecover { recoverCard }
                    if !canRecover && canUndiscard { undiscardCard }
                    ForEach(store.unopened) { home in
                        VStack(alignment: .leading, spacing: 8) {
                            Text("A home couldn't be opened")
                                .font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
                            Text("It is still on this phone and has not been deleted. Send it to support to recover it.")
                                .font(.footnote).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                            ShareLink(items: home.files) {
                                Text("Send to support").font(.system(size: 15, weight: .semibold))
                            }
                            Text(home.reason).font(.caption2).foregroundStyle(Theme.muted).lineLimit(3)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    // What launch recovery did: one short line per home, tap to open it, X to dismiss.
                    ForEach(store.recoveryNotes) { note in
                        HStack(alignment: .top, spacing: 10) {
                            Button {
                                if store.project(note.home) != nil { path.append(note.home) }
                            } label: {
                                Text(note.text).font(.footnote.weight(.medium)).foregroundStyle(Theme.ink)
                                    .lineLimit(2).multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            Button { store.dismissRecovery(note.id) } label: {
                                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28)
                            }
                            .foregroundStyle(Theme.muted)
                            .accessibilityLabel("Dismiss")
                        }
                        .padding(12)
                        .cardStyle()
                    }
                    if let importNote {
                        Text(importNote).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if store.projects.isEmpty {
                        emptyState
                    } else {
                        Text("Recent")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                            .textCase(.uppercase)
                            .padding(.top, 8)
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 16) {
                            ForEach(store.projects) { project in
                                Button { path.append(project.id) } label: { HomeCard(project: project) }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button("Duplicate", systemImage: "plus.square.on.square") {
                                            if let copy = store.duplicate(project.id) { path.append(copy.id) }
                                        }
                                        Button("Export files", systemImage: "square.and.arrow.up") { filesFor = project }
                                        Button("Rebuild plan", systemImage: "arrow.clockwise") {
                                            if store.hasScan(project.id) {
                                                // Makes the plan again with every current fix; this plan stays exactly as it is.
                                                importNote = store.rebuildAsCopy(project.id) == nil
                                                    ? (store.lastRebuildRefusal ?? "The original scan couldn't be read.")
                                                    : "Rebuilt with the latest fixes. The new plan is at the top; the old one is untouched."
                                            } else {
                                                importNote = EditorModel.noScanMessage
                                            }
                                        }
                                        if store.hasScan(project.id) {
                                            Button("Share scan file", systemImage: "square.and.arrow.up.on.square") { sharingScan = project }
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
            .connectionTag()
            .navigationDestination(for: UUID.self) { id in
                EditorScreen(projectID: id, goHome: { path = [] })
                    .toolbar(.hidden, for: .tabBar)
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        // The report opens only once the scan cover has gone: two covers can't change places in one step.
        .fullScreenCover(isPresented: $scanning, onDismiss: {
            canRecover = ScanViewController.hasUnsavedPartial
            openReportIfReady()
        }) {
            ScanFlowView(consent: consent, quick: quick, closed: { project in
                // Done on the finished plan: back to the list, then on to the inspection report if one was asked for.
                startReport(for: project)
                if handoff.homeID == project.id { wantsReport = true }
                scanning = false
            }, prepared: { project in
                startReport(for: project)
            }) { project in
                scanning = false
                quick = nil
                guard let project else { return }
                startReport(for: project)
                // Always the plan next: check it, turn it if needed, then Done makes the report and the pack.
                path = [project.id]
            }
            .environmentObject(store)
            .environmentObject(inspections)
        }
        .onChange(of: path) { _, now in
            if now.isEmpty, handoff.homeID != nil {
                wantsReport = true
                openReportIfReady()
            }
        }
        .fullScreenCover(item: $ready) { target in
            ReadyScreen(target: target, fix: { what in fixFromReady(what, target: target) }, close: { closeReady(target) })
                .environmentObject(store)
                .environmentObject(inspections)
        }
        .onAppear { runPending() }
        .onChange(of: starter.pending) { _, _ in runPending() }
        .fullScreenCover(item: $openReport) { ref in
            NavigationStack { ConditionReportScreen(reportID: ref.id) }
                .environmentObject(inspections)
                .environmentObject(store)
        }
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(store) }
        .fullScreenCover(isPresented: $practising) {
            PracticeView { practising = false }
                .environmentObject(store)
                .environmentObject(inspections)
        }
        // The camera opens only once this sheet has gone, and only if the box was ticked.
        .sheet(isPresented: $beforeFilming, onDismiss: {
            if consent != nil { scanning = true } else { ScanViewController.resumeSavedScanNext = false }
        }) {
            BeforeFilmingSheet(purpose: "scan", showGuide: !guideSeen, name: store.consentName,
                               inspectionKind: $inspectKindRaw) { record in
                guideSeen = true
                consent = record
            }
        }
        .sheet(item: $reporting) { project in ProblemReportSheet(project: project) }
        .sheet(item: $filesFor) { project in HomeFilesScreen(project: project).environmentObject(store) }
        .sheet(item: $sharingScan) { project in ScanShareSheet(project: project) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.beleefScan, .json]) { result in
            if case .success(let url) = result { importFile(url) }
        }
        // A .beleefscan opened from Files, Mail or AirDrop.
        .onOpenURL { url in importFile(url) }
        // Asked once. Whatever is chosen, the scan carries on afterwards.
        .sheet(isPresented: $askStyle, onDismiss: {
            styleAsked = true
            beforeFilming = true
        }) {
            PlanStyleDoor().environmentObject(store)
        }
        .sheet(isPresented: $showStyle) { PlanStyleDoor().environmentObject(store) }
        // No pop-up offering to rebuild: each plan has its own Rebuild plan button (More, or hold the home).
        .alert("Rebuild with the latest fixes?", isPresented: $showRebuildOffer) {
            Button("Rebuild (keeps the old plan)") {
                var failed = 0
                for project in rebuildOffer where store.rebuildAsCopy(project.id) == nil { failed += 1 }
                importNote = failed == 0 ? "Rebuilt with the latest fixes. The new plans are at the top; the old ones are untouched."
                                         : "Some weren't rebuilt: a scan couldn't be read, or the rebuild would have come out emptier than the original. Those plans are unchanged."
            }
            Button("Not now", role: .cancel) {}
        } message: {
            let names = rebuildOffer.prefix(3).map { $0.addressLine1.isEmpty ? "Untitled" : $0.addressLine1 }.joined(separator: ", ")
            Text("\(names)\(rebuildOffer.count > 3 ? " and \(rebuildOffer.count - 3) more were" : (rebuildOffer.count == 1 ? " was" : " were")) made with an older version. Rebuilding uses the saved scan, not a new one, and keeps the old plan. You can also rebuild any plan from its menu.")
        }
        .alert("The camera is turned off for this app", isPresented: $cameraOff) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("Draw a plan by hand") {
                let p = store.createBlank(addressLine1: "", addressLine2: "")
                path.append(p.id)
            }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("Scanning uses the camera. Turn on Camera for this app in Settings, then come back and tap Start scanning.")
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
                Text("Beleef").font(Theme.title(34)).foregroundStyle(Theme.ink)
                Text("Floor plans from a LiDAR scan").foregroundStyle(Theme.muted)
            }
            Spacer()
            Menu {
                Button("Settings", systemImage: "gearshape") { showSettings = true }
                Button(PracticeRun.title, systemImage: "graduationcap") { practising = true }
                Button("Import a scan…", systemImage: "square.and.arrow.down") { importing = true }
                Button("Draw a plan by hand", systemImage: "pencil.and.ruler") {
                    let p = store.createBlank(addressLine1: "", addressLine2: "")
                    path.append(p.id)
                }
                // A tenant gets the simple inspection-only app.
                Button("I'm a tenant doing my own inspection", systemImage: "person") {
                    tenantAsked = true
                    tenantMode = true
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
                    .background(Color.white, in: Circle())
                    .overlay(Circle().stroke(Theme.line))
            }
            .accessibilityLabel("More")
        }
    }

    /// An iPhone without LiDAR: scanning is shown greyed out, with what this phone can do instead.
    private var scanCardNeedsPro: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "viewfinder")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(Theme.muted)
            HStack(spacing: 4) {
                Text("Scan a home").font(Theme.title(22)).foregroundStyle(Theme.muted)
                HelpDot(text: "Floor plan scanning needs an iPhone Pro or Pro Max (iPhone 12 Pro or newer). Inspections work on this iPhone: tap Inspections below.")
            }
            Text("Needs iPhone Pro")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Theme.muted.opacity(0.15), in: Capsule())
        }
        .padding(20)
        .cardStyle()
    }

    private func beginScan() {
        tenantAsked = true
        let camera = AVCaptureDevice.authorizationStatus(for: .video)
        if Device.canScan, camera == .denied || camera == .restricted {
            cameraOff = true
        } else if Device.canScan {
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

    /// A floor plan (and the inspection from the same walk, for Both) asked for with Start.
    private func runPending() {
        guard let choice = starter.take(scans: true) else { return }
        inspectKindRaw = choice.job.inspects ? choice.kind.rawValue : ""
        quick = choice
        path = []
        tenantAsked = true
        let camera = AVCaptureDevice.authorizationStatus(for: .video)
        if let given = choice.consent, Device.canScan, camera != .denied, camera != .restricted {
            // Everything was asked on the one Start screen: straight to the camera.
            consent = given
            scanning = true
        } else {
            beginScan()
        }
    }

    /// "Fix something" on Ready: the plan's editor, or the report's form.
    private func fixFromReady(_ what: ReadyFix, target: ReadyTarget) {
        ready = nil
        switch what {
        case .plan(let id):
            path = [id]
        case .report(let id):
            let ref = ReportHandoff.Ref(id: id, homeID: target.planID ?? id)
            // One cover can only open once the other has gone.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { openReport = ref }
        }
    }

    /// Closing Ready while the report from the same walk is still being made: it opens when it is ready.
    private func closeReady(_ target: ReadyTarget) {
        ready = nil
        if let id = target.planID, handoff.homeID == id {
            wantsReport = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { openReportIfReady() }
        }
    }

    /// One line saying how the plan will be drawn, and the way to a template of your own.
    private var styleLine: some View {
        let brand = store.defaultBrand
        let own = brand?.hasTemplate == true
        return Button { showStyle = true } label: {
            HStack(spacing: 4) {
                Text("Floor plan style: ").foregroundColor(Theme.muted)
                + Text(own ? "\(brand?.title ?? "Your template") template" : "Standard, no branding").foregroundColor(Theme.ink)
                + Text(own ? "" : " · Upload template").foregroundColor(Theme.muted)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(Theme.muted)
                Spacer(minLength: 0)
            }
            .font(.footnote)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .buttonStyle(.plain)
    }

    private var preparingCard: some View {
        ReportProgressCard()
    }

    /// Starts the inspection report chosen before the scan, once, from the scan's video.
    /// Builds a new home from a scan file with this version of the app.
    private func importFile(_ url: URL) {
        if let p = store.importScan(at: url) {
            importNote = "Imported and rebuilt with this version."
            path.append(p.id)
        } else {
            importNote = "That file isn't a Beleef scan this app can read."
        }
    }

    private func startReport(for project: Project) {
        guard let kind = InspectionKind(rawValue: inspectKindRaw), handoff.homeID != project.id else { return }
        guard ProjectStore.hasVideo(project.id) else {
            // Nothing was filmed with this scan, so there is nothing to make the report from.
            reportFailed = true
            return
        }
        handoff.homeID = project.id
        handoff.ready = nil
        wantsReport = false
        handoff.preparing = true
        handoff.begin()
        reportFailed = false
        let home = project.id
        let progress = handoff
        Task { @MainActor in
            // The plan as it stands now, with any rooms renamed since.
            let latest = store.projects.first { $0.id == home } ?? project
            var report = await ScanInspection.make(from: latest, kind: kind, inspections: inspections) { value, step in
                guard progress.homeID == home else { return }
                progress.advance(value, step: step)
            }
            // A repeat visit: tenancy, landlord and who inspects carry over (the layout came from the scan).
            if var made = report {
                var fill = RepeatVisit.prefill(address: made.address, kind: made.kind,
                                               property: PropertyStore.shared.property(forAddress: made.address),
                                               reports: inspections.reports, rememberedLayout: nil, inspector: InspectorProfile.name)
                fill.layout = nil
                made.applyPrefill(fill)
                if made != report {
                    inspections.save(made)
                    report = made
                }
            }
            guard handoff.homeID == home else { return }
            handoff.preparing = false
            if let report {
                handoff.ready = ReportHandoff.Ref(id: report.id, homeID: home)
                openReportIfReady()
            } else {
                handoff.homeID = nil
                wantsReport = false
                // Said plainly rather than nothing happening.
                reportFailed = true
            }
        }
    }

    /// Opens the report when the floor plan is finished with, the report is made and nothing else is on screen.
    private func openReportIfReady() {
        guard wantsReport, !scanning, ready == nil, path.isEmpty, let ref = handoff.ready else { return }
        handoff.clear()
        wantsReport = false
        openReport = ref
    }

    private var undiscardCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "arrow.uturn.backward.circle.fill").font(.title2).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Discarded a scan by mistake?").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                Text("It's still on this iPhone until you start your next scan.").font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if recovering {
                ProgressView()
            } else {
                Button("Bring back") {
                    ScanViewController.restoreDiscarded()
                    canUndiscard = false
                    recover()
                }.font(.system(size: 15, weight: .semibold))
            }
        }
        .padding(16)
        .cardStyle()
    }

    private var recoverCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: "arrow.counterclockwise.circle.fill").font(.title2).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(canCarryOn ? "Resume scan" : "Recover your last scan")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                    Text(canCarryOn ? "The app closed mid-scan. Every room so far is kept: carry on scanning, or make the plan from what you have."
                                    : "The app closed before it was saved. What was scanned is still on this iPhone.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if recovering {
                    ProgressView()
                } else if !canCarryOn {
                    Button("Open") { recover() }.font(.system(size: 15, weight: .semibold))
                }
            }
            if canCarryOn, !recovering { recoverButtons }
        }
        .padding(16)
        .cardStyle()
    }

    /// The scan was cut short mid-walk (not after Finish): it can be carried on, not only made into a plan.
    private var canCarryOn: Bool { Device.canScan && ScanViewController.canCarryOnSavedScan }

    private var recoverButtons: some View {
        HStack(spacing: 10) {
            Button("Resume scan") { resumeSavedScan() }.buttonStyle(PrimaryButton())
            Button("Make plan") { recover() }.buttonStyle(SecondaryButton())
        }
    }

    /// Opens the scan screen on the saved rooms; the camera finds where it was from its saved map.
    private func resumeSavedScan() {
        let camera = AVCaptureDevice.authorizationStatus(for: .video)
        if camera == .denied || camera == .restricted {
            cameraOff = true
            return
        }
        ScanViewController.resumeSavedScanNext = true
        consent = nil
        beforeFilming = true
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.dashed").font(.largeTitle).foregroundStyle(Theme.muted)
            Text("No homes yet").font(.headline).foregroundStyle(Theme.ink)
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
                canUndiscard = ScanViewController.hasDiscardedScan
                if let result, let p = store.createProject(scanJSON: result.json, usdz: result.usdz, addressLine1: "", addressLine2: "") {
                    // The video filmed up to the moment the app closed comes with it.
                    ProjectStore.adoptScanVideo(for: p.id)
                    ProjectStore.adoptOutdoor(for: p.id)
                    YardBuilder.shared.run(p.id, store: store)
                    PlanAICheck.shared.run(p.id, store: store)
                    path.append(p.id)
                }
            }
        }
    }
}

/// A home on the list: a big picture of the plan, then its name and one quiet line.
struct HomeCard: View {
    var project: Project

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PlanThumbnail(project: project)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line))
                .overlay(alignment: .topLeading) {
                    if project.isSample {
                        Text("Sample")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .frame(height: 18)
                            .background(Theme.paper, in: Capsule())
                            .padding(8)
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(project.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(summary).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
    }

    private var summary: String {
        let rooms = project.floors.reduce(0) { $0 + $1.rooms.count }
        let date = project.updatedAt.formatted(date: .abbreviated, time: .omitted)
        return "\(rooms) rooms · \(date)"
    }
}

/// The inspection report being made: a ring with how far it is, what it's doing, and the time left.
struct ReportProgressCard: View {
    @ObservedObject private var handoff = ReportHandoff.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 16) {
                ReportProgressRing(fraction: handoff.fraction)
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Preparing the inspection report…")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if !handoff.step.isEmpty {
                        Text(handoff.step).font(.footnote).foregroundStyle(Theme.muted).lineLimit(2)
                    }
                    if let left = handoff.timeLeft(now: context.date) {
                        Text(left).font(.footnote.weight(.medium)).foregroundStyle(Theme.ink)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .cardStyle()
        .accessibilityElement(children: .combine)
    }
}

/// A thin black ring filling clockwise, with the percentage inside.
struct ReportProgressRing: View {
    var fraction: Double

    var body: some View {
        ZStack {
            Circle().stroke(Theme.line, lineWidth: 6)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, fraction)))
                .stroke(Theme.ink, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.4), value: fraction)
            Text("\(Int((min(1, max(0, fraction)) * 100).rounded()))%")
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.ink)
        }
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


extension HomeView {
    /// Once per app version: homes with a saved scan that an older version made are offered a rebuild.
    func offerRebuildOncePerUpdate() {
        let key = "beleef.rebuildOffered.\(ScanPackage.appBuild)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        let old = store.projects.filter {
            store.hasScan($0.id) && ScanPackage.isOlder($0.madeWithBuild) && !$0.addressLine1.hasSuffix("(rebuilt)")
        }
        // A fresh install has nothing to offer; the question is not asked again for this version.
        UserDefaults.standard.set(true, forKey: key)
        guard !old.isEmpty else { return }
        rebuildOffer = old
        showRebuildOffer = true
    }
}
