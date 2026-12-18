import PhotosUI
import SwiftUI

/// The app's two halves: floor plans (the default) and inspections.
struct RootTabView: View {
    @EnvironmentObject private var store: ProjectStore
    @StateObject private var inspections = InspectionStore()
    @ObservedObject private var net = Connectivity.shared

    /// A tenant doing their own inspection sees only that.
    @AppStorage("tenantMode") private var tenantMode = false
    @State private var tab = Device.canScan ? 0 : 1
    /// The one Start button, on both tabs.
    @ObservedObject private var starter = StartCenter.shared

    var body: some View {
        Group {
            if tenantMode {
                TenantHome()
            } else {
                // An iPhone that can't scan opens on Inspections, the part it can use.
                TabView(selection: $tab) {
                    HomeView()
                        .tabItem { Label("Floor plans", systemImage: "square.split.bottomrightquarter") }
                        .tag(0)
                    InspectionsHome()
                        .tabItem { Label("Inspections", systemImage: "checklist") }
                        .tag(1)
                }
            }
        }
        .environmentObject(inspections)
        .sheet(isPresented: $starter.asking) {
            StartSheet(name: store.consentName) { choice in
                // The tab that runs the job picks the choice up: scanning on Floor plans, filming on Inspections.
                starter.pending = choice
                tab = choice.job.scans ? 0 : 1
            }
            .environmentObject(store)
        }
        // Reports filmed with no connection read their video once there is one, while the app is open.
        .onAppear {
            inspections.analysePending()
            store.fillMissingAddresses()
        }
        .onChange(of: net.cameBack) { _, _ in
            inspections.analysePending()
            store.fillMissingAddresses()
        }
        // The Start sheet reads the addresses on the phone: link everything first.
        .onChange(of: starter.asking) { _, on in
            if on { PropertyStore.shared.sync(reports: inspections.reports, plans: store.projects) }
        }
    }
}

struct InspectionsHome: View {
    @EnvironmentObject private var store: InspectionStore
    @ObservedObject private var scanReads = ScanReads.shared
    @State private var kind: InspectionKind = .ingoing
    @State private var address = ""
    @State private var path: [UUID] = []
    @State private var recording: ConditionReport?
    @State private var confirmDelete: ConditionReport?
    @State private var search = ""
    @State private var askCompare = false
    @AppStorage("guidedFilming") private var guided = false
    @State private var showServer = false
    @State private var pickScan = false
    @State private var scanProblem: String?
    /// The scan a report was last being made from, so Retry can use it again.
    @State private var lastScan: Project?
    /// Which preparation the card is showing, so "Stop waiting" can let go of an old one.
    @State private var prepJob: UUID?
    @State private var making = false
    /// The report being made is from an uploaded video, not a scan.
    @State private var fromVideo = false
    @StateObject private var prep = PrepProgress()
    /// The filming-permission tick, asked once for each new inspection before the camera opens.
    @State private var askConsent = false
    @State private var compareWith: ConditionReport?
    @State private var consented: ConditionReport?
    /// The new report waiting for its layout (bedrooms, bathrooms, ...) before filming, and the one laid out.
    @State private var layoutFor: ConditionReport?
    @State private var laidOut: ConditionReport?
    /// The agent being called, while the call screen is up.
    @State private var calling: CallTarget?
    @EnvironmentObject private var projects: ProjectStore
    /// The property whose profile is open.
    @State private var openProperty: PropertyRoute?
    /// An inspection asked for with Start, waiting for this tab.
    @ObservedObject private var starter = StartCenter.shared
    /// Ask the layout even when one is remembered for the address.
    @State private var changeLayout = false
    /// Filming finished: the report made, checked and ready to send.
    @State private var ready: ReadyTarget?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Inspections").font(Theme.title(34))
                        Text(subtitle).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    StartButton()
                    newCard
                    // Hidden until real calling replaces the demo.
                    if !CallAgent.isDemo { CallAgentCard { target in calling = target } }
                    FilmingReadiness()
                    if !store.reports.isEmpty {
                        sectionTitle("Reports").padding(.top, 6)
                        if store.reports.count > 5 {
                            TextField("Search by address", text: $search)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(.horizontal, 14).frame(height: 44)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))
                        }
                        // Newest first; every report for one address sits together.
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(store.grouped(matching: search)) { group in
                                // Every address is a property: its header opens the profile and its timeline.
                                if !group.address.isEmpty {
                                    PropertyHeader(address: group.address, count: group.reports.count) {
                                        openProperty = PropertyRoute(id: PropertyRecord.id(forAddress: group.address))
                                    }
                                }
                                ForEach(group.reports) { report in
                                    Button { path.append(report.id) } label: { row(report) }
                                        .buttonStyle(.plain)
                                        .contextMenu {
                                            Button("Duplicate", systemImage: "plus.square.on.square") { _ = store.duplicate(report) }
                                            Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = report }
                                        }
                                }
                            }
                            if store.grouped(matching: search).isEmpty {
                                Text("No reports match.").font(.footnote).foregroundStyle(Theme.muted)
                            }
                        }
                    }
                    Button { showServer = true } label: {
                        Label(store.analysisOn ? "AI analysis on" : "Reports are filled in by hand in this version", systemImage: "sparkles")
                            .multilineTextAlignment(.center)
                            .font(.system(.subheadline, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                }
                .padding(20)
            }
            .background(Theme.paper.ignoresSafeArea())
            .connectionTag()
            .scrollDismissesKeyboard(.interactively)
            .navigationDestination(for: UUID.self) { id in ConditionReportScreen(reportID: id) }
            .toolbar(.hidden, for: .navigationBar)
        }
        .fullScreenCover(item: $recording) { report in
            InspectionRecordView(report: report, server: store.analysisServer, guided: guided) { saved in
                recording = nil
                // Everything is made at once; the report form is one tap away with Fix something.
                if let saved { ready = ReadyTarget(reportID: saved.id) }
            }
            .environmentObject(store)
        }
        .fullScreenCover(item: $ready) { target in
            ReadyScreen(target: target, fix: { what in
                ready = nil
                if case .report(let id) = what { path = [id] }
            }, close: { ready = nil })
            .environmentObject(store)
            .environmentObject(projects)
        }
        .onAppear { runPending() }
        .onChange(of: starter.pending) { _, _ in runPending() }
        .fullScreenCover(item: $openProperty) { route in
            NavigationStack { PropertyScreen(propertyID: route.id) }
                .environmentObject(store)
                .environmentObject(projects)
        }
        // Every report and floor plan is linked to its property (the first time, this links older reports too).
        .onAppear { PropertyStore.shared.sync(reports: store.reports, plans: projects.projects) }
        .onChange(of: store.reports.count) { _, _ in PropertyStore.shared.sync(reports: store.reports, plans: projects.projects) }
        .fullScreenCover(item: $calling) { target in
            CallAgentScreen(target: target) { calling = nil }
        }
        .confirmationDialog("Compare with the ingoing report?", isPresented: $askCompare, titleVisibility: .visible) {
            Button("Use the ingoing report for \(store.ingoing(for: address, exactOnly: false)?.address ?? "this address")") {
                start(comparing: store.ingoing(for: address, exactOnly: false))
            }
            Button("Start a blank outgoing report") { start(comparing: nil) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The start-of-tenancy answers and photos are kept, and this inspection fills in the end-of-tenancy columns.")
        }
        .confirmationDialog("Delete this report?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let r = confirmDelete { store.delete(r.id) } }
        } message: {
            Text("The report, its video and its photos will be removed from this iPhone.")
        }
        .sheet(isPresented: $showServer) { AnalysisServerSheet().environmentObject(store) }
        // The camera opens only once this sheet has gone, and only if the box was ticked.
        .sheet(isPresented: $askConsent, onDismiss: {
            if let report = consented {
                consented = nil
                // An outgoing report started from the ingoing keeps the ingoing's areas exactly, so
                // the two compare area by area; everything else is laid out first.
                // A remembered layout was applied already ("Same layout as last time").
                if compareWith == nil, !report.isCommercial, !report.usesLayout || changeLayout { layoutFor = report } else { recording = report }
            }
        }) {
            BeforeFilmingSheet(purpose: "inspection", showGuide: false, name: projects.consentName) { record in
                var report = store.newReport(kind: kind, address: address.trimmingCharacters(in: .whitespaces), comparing: compareWith)
                report.consent = record
                // A repeat visit starts with what is known about the address.
                report.applyPrefill(prefill(for: report))
                store.save(report)
                consented = report
            }
        }
        .sheet(item: $layoutFor, onDismiss: {
            if let report = laidOut {
                laidOut = nil
                recording = report
            }
        }) { report in
            let start = LayoutStart.initial(address: report.address, projects: projects.projects)
            LayoutSetupSheet(address: report.address, initial: start.layout, source: start.source) { layout in
                var r = report
                r.applyLayout(layout)
                LayoutMemory.remember(layout, for: r.address)
                store.save(r)
                laidOut = r
                layoutFor = nil
            } cancel: {
                store.delete(report.id)
                layoutFor = nil
            }
            .interactiveDismissDisabled()
        }
        .sheet(isPresented: $pickScan) {
            PreviousScanPicker { home in
                startScanReport(home)
            }
            .environmentObject(projects)
        }
    }

    /// Makes a report from a previous scan's video. The spinner only shows while this runs, and it always
    /// ends: the AI reading has a time limit, and a report that is only partly read opens with Retry on it.
    private func startScanReport(_ home: Project) {
        making = true
        fromVideo = false
        lastScan = home
        scanProblem = nil
        prep.begin()
        let chosen = kind
        let meter = prep
        let job = UUID()
        prepJob = job
        Task { @MainActor in
            // Only takes stills and saves the report; the AI reading happens on the report itself.
            let report = await ScanInspection.make(from: home, kind: chosen, inspections: store) { value, step in
                DispatchQueue.main.async { meter.advance(value, step: step) }
            }
            if let report { ScanReads.shared.start(report.id, inspections: store) }
            // A job the user stopped waiting for no longer touches the card.
            guard prepJob == job else { return }
            making = false
            if let report {
                scanProblem = nil
                path = [report.id]
            } else {
                scanProblem = "No stills could be taken from that scan's video, so there's nothing to fill a report from."
            }
        }
    }

    /// Makes a report from a video chosen in the phone's library: copied in, stills taken as when filming,
    /// then the report opens and fills in the background, as one made from a scan. Problems are one line on the card.
    private func startVideoReport(_ item: PhotosPickerItem, kind chosen: InspectionKind, address place: String, changeLayout fresh: Bool) {
        making = true
        fromVideo = true
        lastScan = nil
        scanProblem = nil
        prep.begin()
        let meter = prep
        let job = UUID()
        prepJob = job
        Task { @MainActor in
            meter.advance(0, step: "Copying the video…")
            let picked = await VideoInspection.load(item) { done in meter.advance(0.05 * done, step: "Copying the video…") }
            let made = await VideoInspection.make(from: picked, kind: chosen, address: place, changeLayout: fresh, inspections: store) { value, step in
                DispatchQueue.main.async { meter.advance(value, step: step) }
            }
            if let report = made.report { ScanReads.shared.start(report.id, inspections: store) }
            guard prepJob == job else { return }
            making = false
            if let report = made.report {
                scanProblem = nil
                path = [report.id]
            } else {
                scanProblem = made.problem ?? VideoUpload.unreadable
            }
        }
    }

    /// "Upload a video" on the card: the Start sheet, set to an inspection, for the address and kind.
    private func askForVideo() {
        scanProblem = nil
        UserDefaults.standard.set(StartJob.inspection.rawValue, forKey: "startJob")
        StartCenter.shared.uploadOnly = true
        StartCenter.shared.asking = true
    }

    private var subtitle: String {
        !store.analysisOn
            ? "Video the home room by room. The condition report is laid out ready to fill in, with your marked photos attached."
            : "Video the home. The condition report fills itself in, ready for you to check."
    }

    /// The other ways in: a report from a scan already on this phone, or from a video in the library.
    /// Filming starts with Start above.
    private var newCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Report from a scan or video").font(Theme.title(20))
            VStack(spacing: 8) {
                kindButton(.ingoing, "Start of a tenancy. Records the home before the tenant moves in.")
                kindButton(.outgoing, "End of a tenancy. Compared with the ingoing report.")
                kindButton(.periodic, "Routine visit during a tenancy. A stand-alone record of the home's condition.")
            }
            if making {
                PrepProgressView(prep: prep, title: fromVideo ? "Filling in the report from the video…" : "Filling in the report from the scan…")
                // The card is never held: the user can stop waiting and choose another scan. If a report was
                // already saved it is in Reports below, and its video keeps being read there.
                Button("Stop waiting") {
                    prepJob = nil
                    making = false
                }
                .font(.system(.subheadline, weight: .semibold)).foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, minHeight: 40)
            } else if let problem = scanProblem, let home = lastScan {
                // The scan's video had no stills to read: say so plainly, with a way to try again or pick another.
                Text(problem).font(.footnote).foregroundStyle(Color(uiColor: PlanRenderer.gapRed))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("Retry") { startScanReport(home) }
                        .buttonStyle(SecondaryButton())
                    Button("Choose another scan") { scanProblem = nil; pickScan = true }
                        .font(.system(.subheadline, weight: .semibold)).foregroundStyle(Theme.ink)
                }
            } else {
                HStack(spacing: 10) {
                    Button("Choose a scan") { pickScan = true }
                        .buttonStyle(SecondaryButton())
                    Button("Upload a video") { askForVideo() }
                        .buttonStyle(SecondaryButton())
                }
                if let scanProblem = scanProblem {
                    Text(scanProblem).font(.footnote).foregroundStyle(Color(uiColor: PlanRenderer.gapRed))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(20)
        .cardStyle()
    }

    private func kindButton(_ k: InspectionKind, _ detail: String) -> some View {
        Button { kind = k } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(k.title).font(.system(.callout, weight: .semibold)).foregroundStyle(Theme.ink)
                Text(detail).font(.system(.caption)).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(kind == k ? Theme.ink : Theme.line, lineWidth: kind == k ? 2 : 1))
        }
        .buttonStyle(.plain)
    }

    private func row(_ report: ConditionReport) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(report.address.isEmpty ? "Untitled" : report.address).font(.system(.body, weight: .semibold)).lineLimit(1)
                Text("\(report.kind.title) · \(report.updatedAt.formatted(date: .abbreviated, time: .omitted)) · \(report.summary)")
                    .font(.footnote).foregroundStyle(Theme.muted)
                // A video filmed with no signal: queued, and read by itself once there is one.
                if scanReads.isRunning(report.id) {
                    Text("Filling in from the video…").font(.footnote.weight(.medium)).foregroundStyle(Theme.ink)
                } else if PendingAnalysis.isOffline(report.analysisPending) {
                    Text(PendingAnalysis.offlineReason).font(.footnote.weight(.medium)).foregroundStyle(Theme.ink)
                }
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
        }
        .padding(14)
        .cardStyle()
    }

    /// "Same layout as last time · Change": the layout sheet is skipped unless Change is tapped.
    private var sameLayoutLine: some View {
        HStack(spacing: 4) {
            Text(changeLayout ? "Layout will be asked" : "Same layout as last time")
            Text("·").foregroundStyle(Theme.muted)
            Button(changeLayout ? "Keep" : "Change") { changeLayout.toggle() }.font(.footnote.weight(.semibold))
            Spacer(minLength: 0)
        }
        .font(.footnote)
        .foregroundStyle(Theme.ink)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    /// What a new report at this address starts with: tenancy, landlord, who inspects, and the
    /// remembered layout (not for an outgoing report made from the ingoing, which keeps its areas).
    private func prefill(for report: ConditionReport) -> VisitPrefill {
        var fill = RepeatVisit.prefill(address: report.address, kind: report.kind,
                                       property: PropertyStore.shared.property(forAddress: report.address),
                                       reports: store.reports, rememberedLayout: LayoutMemory.remembered(for: report.address),
                                       inspector: InspectorProfile.name)
        if compareWith != nil || changeLayout { fill.layout = nil }
        return fill
    }

    /// An inspection asked for with Start: the kind and address are set, then the usual permission
    /// tick, and filming. An outgoing report is made from the ingoing one when there is one.
    private func runPending() {
        guard let choice = starter.take(scans: false) else { return }
        kind = choice.kind
        address = choice.address
        changeLayout = choice.changeLayout
        path = []
        // A video from the library: no camera, no layout sheet; the report is made from the video.
        if let item = choice.video {
            startVideoReport(item, kind: choice.kind, address: choice.address, changeLayout: choice.changeLayout)
            return
        }
        start(comparing: choice.kind == .outgoing ? store.ingoing(for: choice.address, exactOnly: false) : nil)
    }

    /// The report is only made once the user has ticked that they may film here.
    private func start(comparing ingoing: ConditionReport?) {
        compareWith = ingoing
        consented = nil
        askConsent = true
    }
}

/// Where the video is sent to be read. Without it, the agent fills the report in.
struct AnalysisServerSheet: View {
    @EnvironmentObject private var store: InspectionStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                AIKeySection()
            }
            .navigationTitle("AI analysis")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
    }
}


/// How far a report made from a previous scan is: 0...1, never backwards, with the step and the time left.
final class PrepProgress: ObservableObject {
    @Published var fraction: Double = 0
    @Published var step = ""
    var started: Date?

    func begin() {
        fraction = 0
        step = "Getting ready…"
        started = Date()
    }

    func advance(_ value: Double, step text: String) {
        if value < 0 {
            if !text.isEmpty { step = text }
            return
        }
        let clamped = min(1, value)
        guard clamped >= fraction else { return }
        fraction = clamped
        if !text.isEmpty { step = text }
    }

    func timeLeft(now: Date) -> String? {
        guard let begun = started, fraction >= 0.05, fraction < 1 else { return nil }
        let elapsed = now.timeIntervalSince(begun)
        return ReportHandoff.timeLeftText(seconds: elapsed / fraction * (1 - fraction))
    }
}

/// The ring, the step and the time left while a report is made from a previous scan.
struct PrepProgressView: View {
    @ObservedObject var prep: PrepProgress
    var title = "Filling in the report from the scan…"

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 16) {
                ReportProgressRing(fraction: prep.fraction)
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(.subheadline, weight: .semibold)).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if !prep.step.isEmpty {
                        Text(prep.step).font(.footnote).foregroundStyle(Theme.muted).lineLimit(2)
                    }
                    if let left = prep.timeLeft(now: context.date) {
                        Text(left).font(.footnote.weight(.medium)).foregroundStyle(Theme.ink)
                    } else if let begun = prep.started, context.date.timeIntervalSince(begun) >= 20 {
                        Text("Working for \(Int(context.date.timeIntervalSince(begun))) s").font(.footnote.weight(.medium)).foregroundStyle(Theme.ink)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
