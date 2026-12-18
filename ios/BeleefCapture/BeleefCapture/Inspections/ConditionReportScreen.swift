import AVFoundation
import SwiftUI
import UIKit

/// Holds one report while it is open and saves every change shortly after it is made.
@MainActor
final class ReportModel: ObservableObject {
    @Published var report: ConditionReport {
        didSet {
            guard report != oldValue else { return }
            if !quiet { remember(oldValue) }
            scheduleSave()
        }
    }
    let store: InspectionStore
    private var saveTask: Task<Void, Never>?

    /// Earlier states of the report, newest last, so any change can be taken back.
    @Published private(set) var history: [ConditionReport] = []
    private var lastRemembered = Date.distantPast
    /// Set while the app itself changes the report (reading the video, undo), so that isn't an edit to undo.
    private var quiet = false
    /// The report as it was when hand edits were last looked at.
    private var settled: ConditionReport?

    private func remember(_ old: ConditionReport) {
        // Typing in a field is one step, not one per letter.
        let now = Date()
        if now.timeIntervalSince(lastRemembered) < 1.2, !history.isEmpty { return }
        lastRemembered = now
        history.append(old)
        if history.count > 40 { history.removeFirst(history.count - 40) }
    }

    var canUndo: Bool { !history.isEmpty && !report.isLocked }

    /// The last thing removed, for the Undo toast. Removing happens at once; no "Are you sure?".
    @Published private(set) var removed = UndoShelf<ConditionReport>()

    /// Removes something at once and offers Undo for five seconds.
    func remove(_ label: String, _ change: (inout ConditionReport) -> Void) {
        guard !report.isLocked else { return }
        let before = report
        var after = report
        change(&after)
        guard after != before else { return }
        report = after
        removed.keep(label, before: before)
    }

    /// Undo on the toast: the report as it was before the remove.
    func undoRemove() {
        guard let before = removed.take() else { return }
        report = before
    }

    func expireRemove() { removed.expire() }

    /// Takes back the last change, whatever it was.
    func undoStep() {
        guard let last = history.popLast() else { return }
        quiet = true
        report = last
        settled = last
        quiet = false
        lastRemembered = .distantPast
    }

    /// Changes the report without it counting as a hand edit (the video being read).
    func setQuietly(_ new: ConditionReport) {
        quiet = true
        report = new
        settled = new
        quiet = false
    }

    /// A row changed by hand is no longer "filled in from the video".
    private func settleHandEdits() {
        guard let before = settled else {
            settled = report
            return
        }
        var r = report
        r.noteHandEdits(since: before)
        if r != report {
            quiet = true
            report = r
            quiet = false
        }
        settled = report
    }

    // The type bar: what it last did, what it is asking, and the report as it was before.
    @Published var toast: String?
    @Published var help: ReportHelp?
    @Published var thinking = false
    @Published var undo: ConditionReport?
    var toastTask: Task<Void, Never>?
    /// What is in front of the user, so a typed note with no room in it lands there: the room that is
    /// open or playing, and the row whose bubble is open.
    var focusRoomName: String?
    var focusItemKey: String?
    /// When the report was last written to this phone.
    @Published var savedAt: Date?
    /// The video is being read right now.
    @Published var analysing = false
    /// How far "Analyse now" / "Read the rest" has got.
    let meter = PrepProgress()
    /// A quiet line after the video was read later, e.g. "Filled in from the video".
    @Published var analysedNote: String?

    init(report: ConditionReport, store: InspectionStore) {
        self.report = report
        self.store = store
        self.settled = report
        store.openReports.insert(report.id)
    }

    /// Reads the video now, for a report that is still waiting. Rows already filled in are kept.
    func analyseNow() {
        guard !analysing, !ScanReads.shared.isRunning(report.id), report.analysisPending != nil, !report.isLocked else { return }
        guard let pending = PendingAnalysis.load(id) else {
            report.analysisPending = nil
            return
        }
        analysing = true
        analysedNote = nil
        meter.begin()
        let meter = self.meter
        saveNow()
        let before = report
        let server = store.analysisServer
        Task { @MainActor in
            let (filled, _) = await InspectionAnalysis.run(report: before, frames: pending.frames, server: server,
                                                           positions: pending.positions, homeID: pending.homeID,
                                                           track: InspectionStore.track(before.id), keepFilled: true,
                                                           timeLimit: ScanInspection.reportTimeLimit,
                                                           progress: { message in
                let value = ReportHandoff.fraction(for: message)
                DispatchQueue.main.async { meter.advance(value ?? -1, step: message) }
            })
            // Anything typed while the video was being read stays: only rows still empty take the new answers.
            self.setQuietly(ConditionReport.merging(filled, onto: self.report, since: before))
            self.analysing = false
            if self.report.analysisPending == nil { self.analysedNote = "Filled in from the video" }
            self.saveNow()
        }
    }

    /// Reads the rooms that were left when the still limit was reached. Rows already filled in are kept.
    func analyseRest() {
        let rest = report.unreadRooms
        guard !analysing, !rest.isEmpty, !report.isLocked, let pending = PendingAnalysis.load(id) else { return }
        analysing = true
        analysedNote = nil
        meter.begin()
        let meter = self.meter
        saveNow()
        let before = report
        let server = store.analysisServer
        Task { @MainActor in
            let (filled, _) = await InspectionAnalysis.run(report: before, frames: pending.frames, server: server,
                                                           positions: pending.positions, homeID: pending.homeID,
                                                           track: InspectionStore.track(before.id), keepFilled: true, onlyRooms: rest,
                                                           timeLimit: ScanInspection.reportTimeLimit,
                                                           progress: { message in
                let value = ReportHandoff.fraction(for: message)
                DispatchQueue.main.async { meter.advance(value ?? -1, step: message) }
            })
            let merged = ConditionReport.merging(filled, onto: self.report, since: before)
            self.setQuietly(merged)
            self.analysing = false
            self.analysedNote = merged.unreadRooms.isEmpty ? "The rest of the video has been read" : nil
            self.saveNow()
        }
    }

    /// The AI is sorting a routine report's photos into areas and writing its notes.
    @Published var tidying = false

    /// A routine report whose photos the AI hasn't looked at (made before photos were labelled, or
    /// added from the video by hand): each photo is labelled so it shows only under the area it is
    /// of, and areas with photos but no note get one. Anything typed meanwhile is kept.
    func tidyRoutine() {
        guard report.usesRoutineFormat, !report.isLocked, !analysing, !tidying, report.analysisPending == nil,
              let key = InspectionAI.key, Connectivity.isOnline else { return }
        let unlabelled = report.allRoutinePhotos.filter { $0.seenRoom == nil && $0.time != nil }
        let reportID = id
        let roomNames = report.rooms.map(\.name)
        tidying = true
        Task { @MainActor in
            var labels: [UUID: PhotoLabel] = [:]
            if !unlabelled.isEmpty {
                labels = await ClaudeAnalyzer.labelPhotos(unlabelled, reportID: reportID, roomNames: roomNames, key: key)
            }
            var sorted = self.report
            sorted.applyRoutineAI(labels: labels, notes: [:])
            let stored = sorted.routineData.areas
            let wanting = sorted.routineAreas().filter { a in
                guard !a.notApplicable, !a.photos.isEmpty || !a.findings.isEmpty,
                      let s = stored.first(where: { $0.id == a.id }) else { return false }
                return s.note == nil && s.autoNote == nil
            }
            var notes: [String: String] = [:]
            if !wanting.isEmpty {
                notes = await ClaudeAnalyzer.areaNotes(wanting, reportID: reportID, key: key)
                // Asked and answered: an area the AI said nothing of keeps the note made from its rows.
                if !notes.isEmpty { for a in wanting where notes[a.id] == nil { notes[a.id] = "" } }
            }
            self.tidying = false
            guard !self.report.isLocked, !labels.isEmpty || !notes.isEmpty else { return }
            var now = self.report
            now.applyRoutineAI(labels: labels, notes: notes)
            self.setQuietly(now)
            self.saveNow()
        }
    }

    var id: UUID { report.id }
    var phase: ReportPhase { report.phase }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, let self else { return }
            self.settleHandEdits()
            self.store.save(self.report)
            self.savedAt = Date()
        }
    }

    func saveNow() {
        saveTask?.cancel()
        settleHandEdits()
        store.save(report)
        savedAt = Date()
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
    /// The copy made from a finalised report, once the agent asks for one.
    @State private var copyID: UUID?

    var body: some View {
        let id = copyID ?? reportID
        if let report = store.report(id) {
            ConditionReportContent(report: report, store: store, openCopy: { copyID = $0 })
                .id(id)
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
    /// A photo being moved to another row or room.
    @State private var moving: PhotoMove?
    @State private var renaming: UUID?
    @State private var newName = ""
    @State private var note: String?
    @State private var tab = ReportTab.form
    @State private var attentionOnly = false
    @State private var scrollTarget: UUID?
    /// The blank row the fill line last jumped to, so the next tap goes on to the one after.
    @State private var lastBlank: UUID?
    /// Room-by-room review, the easy way through.
    @State private var reviewing = false
    @State private var detailsOpen = false
    /// Why the last export didn't produce a file, shown where the user is looking.
    @State private var exportProblem: String?
    @State private var changesOnly = false
    /// A periodic report: only rows that differ from the last visit.
    @State private var sinceLastOnly = false
    /// The report "last visit" is read from, and how its rooms pair with this one's.
    @State private var lastVisit: ConditionReport?
    @State private var lastPairs: [UUID: UUID] = [:]
    /// The shareable walk-through video is being made.
    @State private var makingVideo = false
    /// Filming more for this report: a second go, added to the same video.
    @State private var filmingMore = false
    /// The photo being drawn on.
    @State private var marking: PhotoRef?
    /// The phone has been handed to the tenant to read and sign.
    @State private var withTenant = false
    /// "Send to tenant for comments": makes the PDF and the interactive page and opens the share sheet (TenantSend.swift).
    @State private var sendingToTenant = false
    /// The tenant's own app: only filling in, signing and sharing.
    @AppStorage(TenantMode.key) private var tenantMode = false
    @State private var shareAfterSign = false
    /// The PDF shown before it is sent, with Email, Share and Edit.
    @State private var preview: ReportPreviewFile?
    /// Share → Interactive page: set to make and share it (ReportWeb.swift).
    @State private var shareWeb = false
    /// "Check these labels" before sending, and what to send after it.
    @State private var labelCheck: LabelCheckNext?
    /// The landlord's view of this report's tenancy (ChangesScreen.swift).
    @State private var changesRoute: ChangesRoute?
    /// A periodic report is a routine report: areas, not rows; never sent to the tenant.
    private var routine: Bool { model.report.usesRoutineFormat }
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var net = Connectivity.shared
    @ObservedObject private var scanReads = ScanReads.shared

    private var tenantSlot: SignatureSlot? { SignatureSlot.slots(for: model.phase).last }
    private var tenantHasSigned: Bool { tenantSlot.map { model.report[keyPath: $0.path].isSigned } ?? false }

    /// The tenant's one button: sign if they haven't, then share the PDF.
    private func signAndShare() {
        if tenantHasSigned {
            export()
        } else if let slot = tenantSlot {
            shareAfterSign = true
            signing = slot
        }
    }
    var openCopy: (UUID) -> Void

    init(report: ConditionReport, store: InspectionStore, openCopy: @escaping (UUID) -> Void) {
        _model = StateObject(wrappedValue: ReportModel(report: report, store: store))
        self.openCopy = openCopy
    }

    private var locked: Bool { model.report.isLocked }
    private var filtering: Bool { attentionOnly || changesOnly || sinceLastOnly }

    private func shows(_ item: ReportItem) -> Bool {
        // Needs attention: damaged, unsure, blank, a No with nothing to back it, or filled in from the video and not yet checked.
        if attentionOnly, !(model.report.wantsAttention(item) || model.report.isAIFilled(item) || !model.report.isComplete(item)) { return false }
        if changesOnly, !item.gotWorse { return false }
        if sinceLastOnly, lastValue(item)?.changed != true { return false }
        return true
    }

    /// What this row said at the last visit, on a periodic report.
    private func lastValue(_ item: ReportItem) -> LastVisitValue? {
        guard let earlier = lastVisit, let room = model.report.rooms.first(where: { $0.items.contains { $0.id == item.id } }) else { return nil }
        return model.report.lastValue(for: item, in: room, from: earlier, pairs: lastPairs)
    }

    /// The earlier report this one's rooms are compared with: the last visit, or the ingoing report.
    private var comparisonPartner: ConditionReport? {
        if let lastVisit { return lastVisit }
        guard let id = model.report.comparedWith, id != model.id else { return nil }
        return model.store.report(id)
    }

    private func findLastVisit() {
        lastVisit = model.report.lastVisit(among: model.store.reports)
        lastPairs = lastVisit.map { model.report.roomPairs(with: $0) } ?? [:]
    }

    private func focusForm() {
        guard tab == .form else { return }
        model.focusRoomName = model.report.rooms.first { $0.id == openRoom }?.name
        model.focusItemKey = nil
    }

    private func makeCopy() {
        model.saveNow()
        var copy = model.store.duplicate(model.report)
        if model.report.isLocked {
            // The copy of a finalised report says which report it amends.
            let source = model.id
            let label = "\(model.report.displayTitle), finalised \(model.report.finalisedAt.map { ReportSeal.dateText($0) } ?? "")"
            copy.editEdge {
                $0.amends = source
                $0.amendsLabel = label
            }
            model.store.save(copy)
        }
        openCopy(copy.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            tabs
            if locked { lockedBanner }
            if tab == .form {
                form
            } else {
                ReportWalkthrough(model: model)
            }
            if !locked, !tenantMode { ReportTypeBar(model: model) }
        }
        .undoToast(model.removed.offer?.label, id: model.removed.offer?.id, undo: model.undoRemove, expire: model.expireRemove)
        // On the form, a typed note with no room in it is about the room that is open.
        .onChange(of: openRoom) { _, _ in focusForm() }
        .onChange(of: tab) { _, _ in focusForm() }
        .background(Theme.paper.ignoresSafeArea())
        .connectionTag()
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
        .onAppear {
            findLastVisit()
            // Tenancy details and the landlord's email carry over from the last report for this address.
            if !locked {
                var r = model.report
                r.prefillRoutine(from: model.store.reports)
                // The ingoing appliance register this report is compared with.
                r.refreshApplianceBaseline(among: model.store.reports)
                // Who inspected: the name given last time, asked once and remembered.
                if r.usesRoutineFormat, (r.edgeData.inspectedBy ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
                    let name = InspectorProfile.name
                    if !name.isEmpty { r.editEdge { $0.inspectedBy = name } }
                }
                if r != model.report { model.setQuietly(r) }
                model.tidyRoutine()
            }
            if model.report.edgeData.addLocation == true { PhotoLocation.shared.turnOn() }
            model.store.openReports.insert(model.id)
            // A report that was waiting for a connection reads its video as soon as there is one.
            if net.state != .offline, PendingAnalysis.isOffline(model.report.analysisPending) { model.analyseNow() }
        }
        .onDisappear {
            model.saveNow()
            model.store.openReports.remove(model.id)
        }
        // Leaving the app saves at once, whatever the timer was doing.
        .onChange(of: scenePhase) { _, phase in if phase != .active { model.saveNow() } }
        .onChange(of: net.cameBack) { _, _ in model.analyseNow() }
        // The scan's video was read in the background: take its answers into this open report (rows typed
        // here in the meantime stay), so a later save from this screen doesn't write over them.
        .onChange(of: scanReads.running) { before, now in
            guard before.contains(model.id), !now.contains(model.id), let stored = model.store.report(model.id) else { return }
            model.setQuietly(ConditionReport.merging(stored, onto: model.report, since: model.report))
        }
        // The tenant's "Sign and share": the PDF is offered once the signature sheet has gone.
        .onChange(of: signing) { _, slot in
            guard slot == nil, shareAfterSign else { return }
            shareAfterSign = false
            if tenantHasSigned { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { export() } }
        }
        .sheet(item: $shareFile) { file in ShareSheet(items: [file.url]) }
        .reportWebShare(start: $shareWeb, store: model.store) { model.report }
        .fullScreenCover(item: $changesRoute) { route in
            NavigationStack { ChangesScreen(route: route) }.environmentObject(model.store)
        }
        .fullScreenCover(item: $preview) { file in
            ReportPreviewSheet(file: file, model: model, make: routine ? documentMaker : nil)
        }
        .fullScreenCover(isPresented: $reviewing) {
            ReportReviewView(model: model, startRoom: openRoom) { landed in
                reviewing = false
                if let landed { openRoom = landed }
            }
        }
        .modifier(TenantSendFlow(start: $sendingToTenant, model: model))
        .fullScreenCover(isPresented: $withTenant) {
            TenantSignOffView(model: model) { withTenant = false }
        }
        .fullScreenCover(isPresented: $filmingMore) {
            InspectionRecordView(report: model.report, server: model.store.analysisServer, continuing: true) { saved in
                filmingMore = false
                if let saved, saved != model.report { model.setQuietly(saved) }
            }
            .environmentObject(model.store)
        }
        .sheet(item: $marking) { ref in
            if let image = InspectionStore.image(model.id, ref.photo) {
                PhotoMarkupView(image: image) { drawn in saveMarkup(drawn, of: ref) }
            }
        }
        .sheet(item: $signing) { slot in
            SignatureSheet(title: slot.title) { image in sign(slot, image) }
        }
        .fullScreenCover(item: $viewing) { ref in
            PhotoViewer(reportID: model.id, photo: ref.photo, draw: locked ? nil : {
                // The drawing screen opens once this one has closed.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { marking = ref }
            }) { remove(ref) }
        }
        .sheet(item: $moving) { move in MovePhotoSheet(model: model, move: move) }
        .sheet(item: $adding) { target in
            switch target.source {
            case .video:
                VideoFramePicker(reportID: model.id, length: model.report.videoSeconds, moments: model.report.moments(item: target.item)) { image, time in
                    attach(image, time: time, to: target)
                }
            case .camera:
                CameraPicker { image in attach(image, time: nil, to: target) }.ignoresSafeArea()
            }
        }
        .alert("Room name", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Bedroom 4, Study…", text: $newName)
            Button("Save") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if let id = renaming, !name.isEmpty {
                    // The room's bubbles, video stretches and notes go with it.
                    model.report.renameRoom(id, to: name)
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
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

    /// Shown instead of the type bar once the report is finalised.
    private var lockedBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.fill").font(.system(.caption))
            Text("Finalised \(ReportSeal.dateText(model.report.finalisedAt ?? Date())). Read-only.")
                .font(.system(.footnote, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Make a copy to edit") { makeCopy() }.font(.system(.footnote, weight: .semibold))
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.white)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var filters: some View {
        VStack(spacing: 8) {
            Toggle("Only show what needs attention", isOn: $attentionOnly)
            if model.report.hasComparison {
                Toggle("Changes only", isOn: $changesOnly)
            }
            if lastVisit != nil {
                Toggle("Changed since last visit", isOn: $sinceLastOnly)
            }
        }
        .font(.system(.subheadline))
        .tint(Theme.ink)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .cardStyle()
    }

    /// Boxes drawn on the video and things said while filming, for one room.
    @ViewBuilder
    private func roomNotes(_ room: ReportRoom) -> some View {
        let areas = model.report.areas(in: room.name)
        let spoken = model.report.spoken(in: room.name)
        if !areas.isEmpty || !spoken.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(areas) { area in
                    HStack(spacing: 8) {
                        Image(systemName: "rectangle.dashed").font(.system(.footnote)).foregroundStyle(Color.red)
                        Text("\(area.label) · noted on the video at \(area.timeLabel)").font(.system(.footnote))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button { model.remove("Area note removed") { $0.removeArea(area.id) } } label: {
                            Image(systemName: "trash").font(.system(.footnote)).frame(width: 30, height: 30)
                        }
                        .accessibilityLabel("Remove area note")
                    }
                }
                ForEach(spoken) { said in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "mic").font(.system(.footnote)).foregroundStyle(Theme.muted).padding(.top, 2)
                        Text("\(said.text) · said at \(said.timeLabel)").font(.system(.footnote))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button { model.remove("Spoken note removed") { $0.removeSpoken(said.id) } } label: {
                            Image(systemName: "trash").font(.system(.footnote)).frame(width: 30, height: 30)
                        }
                        .accessibilityLabel("Remove spoken note")
                    }
                }
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.leading, 10)
            .disabled(locked)
        }
    }

    private func confirm(_ room: ReportRoom) {
        guard let r = model.report.rooms.firstIndex(where: { $0.id == room.id }) else { return }
        model.change("\(room.name) confirmed") { $0.confirmRoom(r) }
    }

    /// One room: its header and, when open, its rows.
    @ViewBuilder
    private func roomSection(_ room: Binding<ReportRoom>) -> some View {
        let value = room.wrappedValue
        if model.report.isNotFilmed(value) {
            // An area of the form the video never went into: one line, added back with a tap or taken off with one.
            if !filtering { notFilmedRow(value) }
        } else if !filtering || (!model.report.isNotApplicable(value) && value.items.contains(where: { shows($0) })) {
            roomHeader(value)
            if model.report.isNotApplicable(value) {
                if openRoom == value.id, !filtering {
                    HStack {
                        Text("Printed as N/A.").font(.footnote).foregroundStyle(Theme.muted)
                        Spacer()
                        Button("This property has this room") { model.report.setNotApplicable(false, room: value.id) }
                            .font(.system(.footnote, weight: .semibold)).foregroundStyle(Theme.ink).disabled(locked)
                    }
                    .padding(.horizontal, 14)
                }
            } else if openRoom == value.id || filtering {
                if !filtering, let earlier = comparisonPartner {
                    CompareWithLine(model: model, room: value, earlier: earlier, locked: locked) { findLastVisit() }
                }
                if !value.loosePhotos.isEmpty, !filtering { looseRow(room).disabled(locked) }
                if !filtering { roomNotes(value) }
                if !filtering, let said = model.report.tenantSign?.answer(for: value.name) { TenantRoomNote(answer: said) }
                ForEach(room.items) { $item in
                    if shows(item) {
                        row($item, in: value)
                    }
                }
                if !locked { roomButtons(room) }
            }
        }
    }

    private func row(_ item: Binding<ReportItem>, in room: ReportRoom) -> some View {
        let value = item.wrappedValue
        return VStack(alignment: .leading, spacing: 6) {
            ItemRow(item: item, phase: model.phase, showTenant: showTenant, reportID: model.id,
                       uncertain: model.report.isUncertain(value),
                       compare: model.report.hasComparison,
                       pair: model.report.hasComparison && value.gotWorse ? model.report.comparisonPhotos(room: room, item: value) : (nil, nil),
                       clearUncertain: { model.report.setUncertain(false, item: value.id) },
                       view: { viewing = PhotoRef(room: room.id, item: value.id, photo: $0) },
                       add: { adding = AddTarget(room: room.id, item: value.id, source: $0) },
                       move: locked ? nil : { moving = PhotoMove(room: room.id, item: value.id, photo: $0) })
                .disabled(locked)
            ItemEdgeBar(model: model, roomID: room.id, item: value, showTenant: showTenant || tenantMode, locked: locked)
            if attentionOnly, let why = model.report.attentionReason(value) {
                Text(why).font(.caption).foregroundStyle(Theme.muted).padding(.leading, 22)
            }
            if let last = lastValue(value) { LastVisitLine(value: last) }
        }
        .id(value.id)
        .contextMenu {
            if !locked {
                Button("Move row up", systemImage: "arrow.up") { model.report.moveItem(value.id, by: -1) }
                Button("Move row down", systemImage: "arrow.down") { model.report.moveItem(value.id, by: 1) }
            }
        }
    }

    private func roomButtons(_ room: Binding<ReportRoom>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let blank = model.report.blankRows(in: room.wrappedValue).count
            if model.report.hasVideo, blank > 0, model.report.wasFilmed(room.wrappedValue) {
                // Rows the video didn't show: answered in one go, not one by one.
                Button {
                    let id = room.wrappedValue.id
                    model.change("\(blank) row\(blank == 1 ? "" : "s") marked Not seen in video") { $0.markRestNotSeen(room: id) }
                } label: {
                    Label("Rest not seen in the video (\(blank))", systemImage: "eye.slash").font(.system(.subheadline, weight: .medium))
                }
                .padding(.horizontal, 12)
            }
            roomButtonRow(room)
        }
    }

    private func roomButtonRow(_ room: Binding<ReportRoom>) -> some View {
        HStack(spacing: 16) {
            Button {
                room.wrappedValue.items.append(ReportItem(name: "other"))
            } label: {
                Label("Add an item", systemImage: "plus").font(.system(.subheadline, weight: .medium))
            }
            Menu {
                let value = room.wrappedValue
                Button("Not applicable to this property", systemImage: "nosign") { model.report.setNotApplicable(true, room: value.id) }
                Button(model.report.isNotVisible(value) ? "Could be seen clearly" : "Could not be seen clearly", systemImage: "eye.slash") {
                    model.report.setNotVisible(!model.report.isNotVisible(value), room: value.id)
                }
                Button("Move up", systemImage: "arrow.up") { model.report.moveRoom(value.id, by: -1) }
                Button("Move down", systemImage: "arrow.down") { model.report.moveRoom(value.id, by: 1) }
                Button("Add another like this", systemImage: "plus.square.on.square") {
                    if let id = model.report.duplicateRoom(value.id) { openRoom = id }
                }
                Button("Rename", systemImage: "pencil") { newName = value.name; renaming = value.id }
                Button("Remove room", systemImage: "trash", role: .destructive) {
                    model.remove(UndoLabels.removed(value.name)) { $0.rooms.removeAll { $0.id == value.id } }
                }
            } label: {
                Label("Room", systemImage: "ellipsis").font(.system(.subheadline, weight: .medium))
            }
            Spacer()
            Button { confirm(room.wrappedValue) } label: {
                Label("Confirm room", systemImage: "checkmark").font(.system(.subheadline, weight: .semibold))
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    private var nothingShown: Bool {
        filtering && !model.report.rooms.contains(where: { $0.items.contains(where: { shows($0) }) })
    }

    private var addRoomButton: some View {
        Button {
            let room = ReportRoom(name: "New room", items: (model.report.isShortPeriodic ? [ConditionReport.periodicRow] : ConditionReport.templateRooms[1].1).map { ReportItem(name: $0) })
            model.report.rooms.append(room)
            openRoom = room.id
            newName = ""
            renaming = room.id
        } label: {
            Label("Add a room", systemImage: "plus").font(.system(.subheadline, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 46)
        }
        .cardStyle()
    }

    /// A report built from a layout: one more area of a kind, numbered and with the reference rows.
    private var addAreaMenu: some View {
        Menu {
            ForEach(AreaType.allCases.filter { $0 != .other }) { type in
                Button(type.baseName) {
                    let name = model.report.addArea(type)
                    openRoom = model.report.rooms.first { $0.name == name }?.id
                }
            }
            Button("Other area…") {
                let name = model.report.addArea(.other, named: "New area")
                if let room = model.report.rooms.first(where: { $0.name == name }) {
                    openRoom = room.id
                    newName = ""
                    renaming = room.id
                }
            }
        } label: {
            Label("Add an area", systemImage: "plus").font(.system(.subheadline, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 46)
        }
        .cardStyle()
    }

    /// The first row still blank: its room opened, "Needs attention" on, and the form scrolled to it.
    private func jumpToBlank() {
        guard let first = model.report.firstIncomplete else { return }
        attentionOnly = true
        openRoom = first.room
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { scrollTarget = first.item }
    }

    /// The next row still blank after the last one jumped to, one at a time round the form.
    private func jumpToNextBlank() {
        guard let next = model.report.nextIncomplete(after: lastBlank) else { return }
        lastBlank = next.item
        attentionOnly = true
        openRoom = next.room
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { scrollTarget = next.item }
    }

    /// The Schedule 2 form: checks, filters, rooms, property details and signatures.
    @ViewBuilder
    private var rowsForm: some View {
                if !filtering { ReportChecksCard(model: model).disabled(locked) }
                filters
                ForEach($model.report.rooms) { $room in
                    roomSection($room)
                }
                if nothingShown {
                    Text(sinceLastOnly ? "Nothing has changed since the last visit." : changesOnly ? "Nothing is worse than at the start." : "Nothing needs attention.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                }
                if !filtering {
                    if !locked { if model.report.usesLayout { addAreaMenu } else { addRoomButton } }
                    // Each appliance's plate as read, and on an outgoing report the ingoing unit beside it.
                    ApplianceRegisterCard(model: model, locked: locked || tenantMode)
                    // Questions, keys, inventory, pets, people: one fold, so the rooms and Finalise stay in reach.
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { detailsOpen.toggle() }
                    } label: {
                        HStack {
                            Text("Property details").font(.system(.body, weight: .bold))
                            Spacer()
                            Image(systemName: detailsOpen ? "chevron.up" : "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                        }
                        .foregroundStyle(Theme.ink)
                        .contentShape(Rectangle())
                        .padding(.top, 8)
                    }
                    .buttonStyle(.plain)
                    if detailsOpen {
                        ReportQuestionsView(model: model).disabled(locked)
                        ReportDetailsView(model: model).disabled(locked)
                        if !tenantMode { ReportPropertyCard(model: model).disabled(locked) }
                        // An outgoing report with nothing from the start: the ingoing report can be attached.
                        if !tenantMode, model.report.kind == .outgoing, !model.report.hasComparison { ReferenceCard(model: model, locked: locked) }
                        if !tenantMode { ReportPeopleCard(model: model).disabled(locked) }
                    }
                    signatures.disabled(locked)
                    // Sign here, send to the tenant (7 days to reply), lock as signed, addenda. Never on a periodic report.
                    if !tenantMode, model.report.kind != .periodic, !(model.report.kind == .ingoing && model.report.startFromPDF != nil) {
                        TenantSignOffCard(model: model, signHere: { model.saveNow(); withTenant = true }, send: { sendingToTenant = true })
                    }
                    if !tenantMode {
                        if !locked { ReportRemindersCard(model: model) }
                        ReportFinishCard(model: model, makeCopy: makeCopy, jumpToBlank: jumpToBlank)
                    }
                }
    }

    private var form: some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                summaryCard
                if routine {
                    RoutineReportForm(model: model, previous: lastVisit, locked: locked)
                    // Evidence, so a routine report keeps it too; never shown to the tenant.
                    if !tenantMode { ApplianceRegisterCard(model: model, locked: locked) }
                    if !tenantMode {
                        if !locked { ReportRemindersCard(model: model) }
                        ReportFinishCard(model: model, makeCopy: makeCopy, jumpToBlank: jumpToBlank)
                    }
                } else {
                    rowsForm
                }
                if tenantMode {
                    Button(tenantHasSigned ? "Share the signed report" : "Sign and share") { signAndShare() }
                        .buttonStyle(PrimaryButton()).padding(.top, 6)
                } else {
                    if let exportProblem {
                        Text(exportProblem).font(.footnote.weight(.medium)).foregroundStyle(Color(uiColor: PlanRenderer.gapRed))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button(routine ? "Preview and send: Full routine report (PDF)" : "Preview and send report (PDF)") { export() }
                        .buttonStyle(PrimaryButton()).padding(.top, 6)
                    Button(routine ? "Preview and send: Landlord summary (PDF)" : "Landlord summary (PDF)") { exportSummary() }
                        .buttonStyle(SecondaryButton())
                }
            }
            .padding(14)
            .padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: scrollTarget) { _, target in
            guard let target else { return }
            withAnimation { proxy.scrollTo(target, anchor: .top) }
            scrollTarget = nil
        }
        }
    }

    private var topBar: some View {
        HStack(spacing: 6) {
            Button { model.saveNow(); dismiss() } label: {
                Image(systemName: "chevron.left").font(.system(.body, weight: .semibold)).frame(width: 40, height: 40)
            }
            .accessibilityLabel("Inspections")
            VStack(alignment: .leading, spacing: 0) {
                Text(model.report.address.isEmpty ? "Condition report" : model.report.address)
                    .font(.system(.callout, weight: .semibold)).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(model.report.displayTitle).font(.footnote).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !tenantMode, !locked, !model.report.rooms.isEmpty || routine {
                ProgressRing(label: "Report", percent: model.report.progressPercent(previous: lastVisit)) {
                    if !routine { jumpToNextBlank() }
                }
            }
            SavedTick(savedAt: model.savedAt)
            Button { model.undoStep() } label: {
                Image(systemName: "arrow.uturn.backward").font(.system(.callout)).frame(width: 34, height: 40)
            }
            .disabled(!model.canUndo)
            .opacity(model.canUndo ? 1 : 0.3)
            .accessibilityLabel("Undo")
            if !tenantMode {
                Menu {
                    // A routine report is never shown to, signed by or sent to the tenant.
                    if !routine { Toggle("Show tenant's answers", isOn: $showTenant) }
                    Button("Landlord summary (PDF)", systemImage: "doc.text") { exportSummary() }
                    Button("Damage summary (text for an email)", systemImage: "text.alignleft") { exportDamages() }
                    Button("Changes since ingoing", systemImage: "arrow.left.arrow.right") {
                        model.saveNow()
                        changesRoute = ChangesRoute.of(model.report, store: model.store)
                    }
                    if model.report.hasVideo {
                        // The walk-through with its room names and bubbles drawn in: plays anywhere, can't be edited.
                        Button(makingVideo ? "Making the video…" : "Share walkthrough video", systemImage: "film") { shareVideo() }
                            .disabled(makingVideo)
                    }
                    if !locked, !routine {
                        Button("Hand to tenant to sign", systemImage: "signature") { model.saveNow(); withTenant = true }
                        if SignOffRules.canSendToTenant(model.report) {
                            Button("Send to tenant for comments", systemImage: "paperplane") { sendingToTenant = true }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(.title3)).frame(width: 40, height: 40)
                }
                .accessibilityLabel("More")
            }
            if tenantMode {
                Button { export() } label: {
                    Text("Share PDF").font(.system(.subheadline, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 34).background(Theme.ink, in: Capsule())
                }
            } else {
                // Share: the PDF and the interactive report together (the report as an .html file that opens
                // in any browser; a hosted link comes later), or the interactive report alone.
                Menu {
                    Button("PDF and interactive report", systemImage: "doc.richtext") { send(.pdf) }
                    Button("Interactive report only", systemImage: "globe") { send(.web) }
                } label: {
                    Text("Share").font(.system(.subheadline, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 34).background(Theme.ink, in: Capsule())
                }
                .sheet(item: $labelCheck) { next in
                    LabelCheckSheet(model: model) {
                        labelCheck = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { sendNow(next) }
                    }
                }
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
            if let exportProblem {
                Text(exportProblem).font(.footnote.weight(.medium)).foregroundStyle(Color(uiColor: PlanRenderer.gapRed))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(routine ? routineSummary : r.summary).font(.system(.title3, weight: .bold))
            Text(summaryDetail).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            // Why the video wasn't read, in the card itself rather than over the form, with a way to read it now.
            if scanReads.isRunning(r.id) {
                // The same ring as everywhere else: how far, which step, and about how long is left.
                PrepProgressView(prep: scanReads.meter(r.id), title: "Filling in the report from the video…")
                    .padding(.top, 6)
            } else if model.analysing {
                PrepProgressView(prep: model.meter, title: "Filling in the report from the video…")
                    .padding(.top, 6)
            } else if let waiting = r.analysisPending ?? note, !locked {
                let offline = PendingAnalysis.isOffline(waiting)
                Text(offline ? (net.state != .offline ? "The video hasn't been read yet." : PendingAnalysis.offlineReason) : waiting)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(offline ? Theme.ink : Color(uiColor: PlanRenderer.gapRed))
                    .fixedSize(horizontal: false, vertical: true)
                // No signal: it fills in by itself once there is one, so there is nothing to tap.
                if r.analysisPending != nil, !(offline && net.state == .offline) {
                    Button(offline ? "Analyse now" : "Retry") { model.analyseNow() }
                        .font(.system(.subheadline, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 32)
                        .background(Theme.ink.opacity(net.state == .offline ? 0.35 : 1), in: Capsule())
                        .disabled(net.state == .offline)
                        .padding(.top, 2)
                    NeedsInternetNote(queued: "It will be read by itself when you're back online.")
                }
            } else if let done = model.analysedNote {
                Text(done).font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
            }
            if !locked, !tenantMode, !routine, !model.report.rooms.isEmpty {
                // The easy way through: one room at a time, the video's answers already in.
                Button("Review room by room") { model.saveNow(); reviewing = true }
                    .buttonStyle(PrimaryButton())
                    .padding(.top, 6)
            }
            ReportSummaryExtras(model: model, locked: locked, continueFilming: { filmingMore = true })
            // "Ingoing (from PDF, dated …)" and the original PDF, when the start of tenancy came from one.
            PDFBaselineLine(report: model.report)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .cardStyle()
    }

    /// "4 of 5 areas noted" on a routine report.
    private var routineSummary: String {
        let areas = model.report.routineAreas(previous: lastVisit)
        return areas.allSatisfy(\.isComplete) ? "Every area has a note" : "A short note for each area"
    }

    private var summaryDetail: String {
        let r = model.report
        if routine {
            return r.analysis == "server" || r.analysis == "claude"
                ? "The notes were written from the video. Check each area, then preview and send to the landlord."
                : "Write a short note for each area, or mark it N/A. Then preview and send to the landlord."
        }
        if model.analysing || scanReads.isRunning(r.id) {
            return "The video is being read now. Rows fill in as each room is done; anything you type is kept."
        }
        if r.analysis == "server" || r.analysis == "claude" {
            return "\(r.checkedCount) of \(r.itemCount) items filled in from the video. Check each one before you sign."
        }
        let left = r.itemCount - r.checkedCount
        return left == 0 ? "Every item is filled in. Check them before you sign."
            : "\(left) of \(r.itemCount) items still to fill in. The video wasn't analysed, so nothing was filled in for you."
    }

    /// "Offices · Not in this property / not filmed — tap to add", with a bin to take it off the form.
    private func notFilmedRow(_ room: ReportRoom) -> some View {
        HStack(spacing: 10) {
            Button {
                model.change("\(room.name) added") { $0.setNotFilmed(false, room: room.id) }
                withAnimation(.snappy(duration: 0.2)) { openRoom = room.id }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(room.name).font(.system(.subheadline, weight: .semibold)).foregroundStyle(Theme.ink)
                    Text("\(ConditionReport.notFilmedWords) \u{2014} tap to add").font(.system(.caption)).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            Button {
                model.remove(UndoLabels.removed(room.name)) { $0.rooms.removeAll { $0.id == room.id } }
            } label: {
                Image(systemName: "trash").font(.system(.subheadline)).foregroundStyle(Theme.muted).frame(width: 36, height: 36)
            }
            .accessibilityLabel("Take \(room.name) off the report")
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
        .cardStyle()
        .disabled(locked)
    }

    private func roomHeader(_ room: ReportRoom) -> some View {
        let bad = room.attentionCount(model.phase)
        let notApplicable = model.report.isNotApplicable(room)
        // A room the video went into says "Filmed", one it never went into "Not filmed".
        let usual = model.report.roomStatus(room)
        let status = notApplicable ? "Not applicable" : model.report.isNotVisible(room) ? "Not clearly visible" : usual
        return Button {
            withAnimation(.snappy(duration: 0.2)) { openRoom = openRoom == room.id ? nil : room.id }
        } label: {
            HStack(spacing: 10) {
                Text(room.name).font(.system(.callout, weight: .semibold)).foregroundStyle(Theme.ink)
                Spacer()
                Text(status).font(.system(.footnote, weight: .semibold)).foregroundStyle(bad > 0 ? Color.red : Theme.muted)
                Image(systemName: "chevron.down").font(.system(.caption, weight: .bold)).foregroundStyle(Theme.muted)
                    .rotationEffect(.degrees(openRoom == room.id ? 180 : 0))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 50)
        }
        .cardStyle()
        .contextMenu {
            if !locked {
                Button("Rename", systemImage: "pencil") { newName = room.name; renaming = room.id }
                Button(notApplicable ? "This property has this room" : "Not applicable to this property", systemImage: "nosign") {
                    model.report.setNotApplicable(!notApplicable, room: room.id)
                }
                Button(model.report.isNotVisible(room) ? "Could be seen clearly" : "Could not be seen clearly", systemImage: "eye.slash") {
                    model.report.setNotVisible(!model.report.isNotVisible(room), room: room.id)
                }
                Button("Move up", systemImage: "arrow.up") { model.report.moveRoom(room.id, by: -1) }
                Button("Move down", systemImage: "arrow.down") { model.report.moveRoom(room.id, by: 1) }
                Button("Add another like this", systemImage: "plus.square.on.square") {
                    if let id = model.report.duplicateRoom(room.id) { openRoom = id }
                }
                Button("Delete room", systemImage: "trash", role: .destructive) {
                    model.remove(UndoLabels.removed(room.name)) { $0.rooms.removeAll { $0.id == room.id } }
                }
            }
        }
    }

    /// Stills the agent marked in this room that aren't on an item yet.
    private func looseRow(_ room: Binding<ReportRoom>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HelpDot(text: "Photos of this room from the video. Hold one to put it on a row.")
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
                            Button("Move to…", systemImage: "arrow.right.square") {
                                moving = PhotoMove(room: room.wrappedValue.id, item: nil, photo: photo)
                            }
                            Button("Remove", systemImage: "trash", role: .destructive) {
                                let roomID = room.wrappedValue.id
                                model.remove(UndoLabels.removed("photo")) { r in
                                    if let i = r.rooms.firstIndex(where: { $0.id == roomID }) { r.rooms[i].loosePhotos.removeAll { $0.id == photo.id } }
                                }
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
            // A tenant sees and signs only their own line.
            ForEach(SignatureSlot.slots(for: model.phase).filter { !tenantMode || $0.id == tenantSlot?.id }) { slot in
                let sig = model.report[keyPath: slot.path]
                Button { signing = slot } label: {
                    VStack(spacing: 6) {
                        if let name = sig.fileName, let image = UIImage(contentsOfFile: InspectionStore.signatureURL(model.id, name).path) {
                            Image(uiImage: image).resizable().scaledToFit().frame(height: 54)
                            Text("\(slot.title) · \(sig.date)").font(.caption).foregroundStyle(Theme.muted)
                        } else {
                            Text("Tap to sign: \(slot.title.lowercased())").font(.system(.subheadline, weight: .medium)).foregroundStyle(Theme.muted)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 84)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.muted.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                }
            }
            if !tenantMode {
                Button("Hand to tenant to sign") { model.saveNow(); withTenant = true }
                    .buttonStyle(SecondaryButton())
            }
            if let signed = model.report.tenantSign, let when = signed.signedAt {
                Text("Signed on this phone by \(signed.name), \(ReportSeal.dateText(when)).")
                    .font(.caption).foregroundStyle(Theme.muted)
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
        guard (try? data.write(to: InspectionStore.signatureURL(model.id, name), options: .atomic)) != nil else {
            // Not marked as signed when the picture wasn't kept.
            exportProblem = "The signature couldn't be saved. Free up some space on this iPhone, then sign again."
            return
        }
        exportProblem = nil
        model.report[keyPath: slot.path] = ReportSignature(fileName: name, date: ReportModel.today)
    }

    /// A copy of a photo with marks drawn on it goes on the same row, straight after the original.
    private func saveMarkup(_ drawn: UIImage, of ref: PhotoRef) {
        guard var copy = InspectionStore.addPhoto(drawn, to: model.id, time: ref.photo.time, phase: ref.photo.phase,
                                                  caption: ref.photo.caption.isEmpty ? "Marked up" : ref.photo.caption + " (marked up)"),
              let r = model.report.rooms.firstIndex(where: { $0.id == ref.room }),
              let i = model.report.rooms[r].items.firstIndex(where: { $0.id == ref.item }) else { return }
        copy.markupOf = ref.photo.id
        copy.planX = ref.photo.planX
        copy.planY = ref.photo.planY
        copy.homeID = ref.photo.homeID
        copy.latitude = ref.photo.latitude
        copy.longitude = ref.photo.longitude
        let at = model.report.rooms[r].items[i].photos.firstIndex { $0.id == ref.photo.id }.map { $0 + 1 } ?? model.report.rooms[r].items[i].photos.count
        model.report.rooms[r].items[i].photos.insert(copy, at: at)
        model.show("Saved as a copy. The original is kept.")
    }

    private func attach(_ image: UIImage, time: Double?, to target: AddTarget) {
        // A photo taken now, at the property, carries where it was taken when that is switched on.
        let place = time == nil && model.report.edgeData.addLocation == true ? PhotoLocation.shared.coordinate : nil
        guard let photo = InspectionStore.addPhoto(image, to: model.id, time: time, phase: model.phase, location: place),
              let r = model.report.rooms.firstIndex(where: { $0.id == target.room }),
              let i = model.report.rooms[r].items.firstIndex(where: { $0.id == target.item }) else { return }
        model.report.rooms[r].items[i].photos.append(photo)
    }

    private func remove(_ ref: PhotoRef) {
        guard let r = model.report.rooms.firstIndex(where: { $0.id == ref.room }),
              let i = model.report.rooms[r].items.firstIndex(where: { $0.id == ref.item }) else { return }
        model.remove(UndoLabels.removed("photo")) { $0.rooms[r].items[i].photos.removeAll { $0.id == ref.photo.id } }
    }

    private var documentMaker: (ReportDocument, Bool) -> ReportPreviewFile? {
        { d, video in makeDocument(d, videoSent: video) }
    }

    /// A routine report's full report or landlord summary, named so the two can't be confused.
    private func makeDocument(_ d: ReportDocument, videoSent: Bool) -> ReportPreviewFile? {
        switch d {
        case .full:
            return ConditionReportPDF.write(model.report, previous: lastVisit, videoSent: videoSent)
                .map { ReportPreviewFile(url: $0, title: d.title, document: .full) }
        case .summary:
            return LandlordSummaryPDF.write(model.report, previous: lastVisit ?? model.store.previous(for: model.report))
                .map { ReportPreviewFile(url: $0, title: d.title, document: .summary) }
        }
    }

    private func exportSummary() {
        model.saveNow()
        if routine {
            preview = makeDocument(.summary, videoSent: false)
        } else {
            preview = LandlordSummaryPDF.write(model.report, previous: model.store.previous(for: model.report)).map { ReportPreviewFile(url: $0, title: "Landlord summary") }
        }
        exportProblem = preview == nil ? "The PDF couldn't be made. Free up some space on this iPhone, then tap Export again." : nil
    }

    /// The walk-through as an MP4 with the room names and bubbles burned in, to share.
    private func shareVideo() {
        guard !makingVideo else { return }
        model.saveNow()
        makingVideo = true
        model.show("Making the walkthrough video…")
        let report = model.report
        Task { @MainActor in
            let url = await WalkthroughShare.export(report)
            makingVideo = false
            if let url = url {
                shareFile = ShareFile(url: url)
            } else {
                model.show("The video couldn't be made. Free up some space on this iPhone, then try again.")
            }
        }
    }

    /// The damage and cleaning points as a plain text file, to paste into an email.
    private func exportDamages() {
        model.saveNow()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(model.report.fileName(suffix: "txt"))
        guard (try? model.report.damagesText().write(to: url, atomically: true, encoding: .utf8)) != nil else { return }
        shareFile = ShareFile(url: url)
    }

    /// Before anything goes out: photos whose row name wasn't checked are listed, one tap each.
    private func send(_ next: LabelCheckNext) {
        if !locked, !model.report.labelsToCheck.isEmpty {
            labelCheck = next
        } else {
            sendNow(next)
        }
    }

    private func sendNow(_ next: LabelCheckNext) {
        switch next {
        case .pdf: export()
        case .web:
            model.saveNow()
            shareWeb = true
        }
    }

    /// The agent sees the PDF first, then emails it to the landlord or shares it. The tenant's own app shares straight away.
    private func export() {
        model.saveNow()
        if routine, !tenantMode {
            preview = makeDocument(.full, videoSent: false)
            exportProblem = preview == nil ? "The PDF couldn't be made. Free up some space on this iPhone, then tap Send again." : nil
            return
        }
        let url = ConditionReportPDF.write(model.report, previous: lastVisit)
        if tenantMode {
            shareFile = url.map { ShareFile(url: $0) }
        } else {
            preview = url.map { ReportPreviewFile(url: $0, title: model.report.displayTitle) }
        }
        exportProblem = url == nil ? "The PDF couldn't be made. Free up some space on this iPhone, then tap Send again." : nil
    }
}

enum ReportTab: String, CaseIterable, Identifiable {
    case form = "Form"
    case walk = "Walk-through"
    var id: String { rawValue }
}

func sectionTitle(_ text: String) -> some View {
    Text(text).font(.system(.footnote, weight: .semibold)).foregroundStyle(Theme.muted).textCase(.uppercase)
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

struct SignatureSlot: Identifiable, Equatable {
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
                .font(.system(.caption, weight: .semibold))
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
    /// The analysis filled this row in but wasn't sure.
    var uncertain = false
    /// This is an outgoing report that carries the ingoing answers.
    var compare = false
    /// For a row that got worse: the photo from the start of the tenancy and the one from now.
    var pair: (before: ReportPhoto?, after: ReportPhoto?) = (nil, nil)
    var clearUncertain: () -> Void = {}
    var view: (ReportPhoto) -> Void
    var add: (AddTarget.Source) -> Void
    /// "Move to…" another row or room.
    var move: ((ReportPhoto) -> Void)? = nil

    private var worse: Bool { compare && phase == .end && item.gotWorse }

    private var state: Binding<ItemState> {
        Binding(get: { item.state(phase) }, set: { item.setState($0, phase) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The name has its own line and wraps; the three answers share the row beneath equally.
            TextField("Item", text: $item.name, axis: .vertical)
                .font(.system(.subheadline, weight: .medium))
                .lineLimit(1...3)
            HStack(spacing: 6) {
                TriPill(value: state.clean, yes: "Clean", no: "Not clean", unset: "Clean?", fills: true)
                TriPill(value: state.undamaged, yes: "Undamaged", no: "Damaged", unset: "Damage?", fills: true)
                if ConditionReport.asksWorking(item.name) || item.state(phase).working != .unset {
                    TriPill(value: state.working, yes: "Working", no: "Not working", unset: "Working?", fills: true)
                }
            }
            if phase == .end, item.start.isChecked || !item.start.comment.isEmpty {
                // The ingoing answer sits beside the outgoing one.
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("INGOING").font(.system(.caption, weight: .semibold)).foregroundStyle(Theme.muted)
                        Text(startSummary).font(.caption).foregroundStyle(Theme.ink)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("OUTGOING").font(.system(.caption, weight: .semibold)).foregroundStyle(Theme.muted)
                        Text(item.end.words.isEmpty ? "Not filled in" : item.end.words).font(.caption)
                            .foregroundStyle(worse ? Color.red : Theme.ink)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(8)
                .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                if worse {
                    Text("Worse than at the start").font(.system(.caption, weight: .semibold)).foregroundStyle(Color.red)
                    if pair.before != nil || pair.after != nil {
                        // The same spot at the start of the tenancy and now.
                        HStack(alignment: .top, spacing: 8) {
                            pairPhoto("Ingoing", pair.before)
                            pairPhoto("Outgoing", pair.after)
                        }
                    }
                }
            }
            if uncertain {
                HStack(spacing: 8) {
                    Text("The video wasn't clear here. Check this one.").font(.caption).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Looks right") { clearUncertain() }
                        .font(.system(.caption, weight: .semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(Theme.paper, in: Capsule())
                        .buttonStyle(.plain)
                }
            }
            // The comment has the full width and grows as it fills; the photos sit on their own line.
            CommentBox(text: state.comment)
            FlowLayout(spacing: 8) {
                ForEach(item.photos.filter { $0.phase == phase }) { photo in
                    Button { view(photo) } label: {
                        // "?" on a photo whose row name the AI wasn't sure of: it is sent unnamed until kept.
                        PhotoThumb(reportID: reportID, photo: photo).overlay(alignment: .topTrailing) {
                            if !photo.labelShown {
                                Image(systemName: "questionmark.circle.fill").font(.system(.subheadline)).foregroundStyle(.white, .orange).padding(2)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(photo.labelShown ? "Photo" : "Photo, label not checked")
                    .contextMenu {
                        if let move { Button("Move to…", systemImage: "arrow.right.square") { move(photo) } }
                    }
                }
                Menu {
                    Button("From the video", systemImage: "film") { add(.video) }
                    Button("Take a photo", systemImage: "camera") { add(.camera) }
                } label: {
                    Image(systemName: "camera").font(.system(.subheadline)).frame(width: 34, height: 34)
                        .background(Theme.paper, in: Circle())
                }
                .accessibilityLabel("Add a photo")
            }
            if showTenant, phase == .start {
                HStack(spacing: 8) {
                    TriPill(value: state.tenantAgrees, yes: "Tenant agrees", no: "Tenant disagrees", unset: "Tenant agrees?", noIsBad: false)
                    TextField("Tenant comments", text: state.tenantComment)
                        .font(.system(.footnote))
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
        }
        .padding(12)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(item.state(phase).needsAttention || worse ? Color.red : Theme.line, lineWidth: worse ? 2 : 1))
        .padding(.leading, 10)
    }

    @ViewBuilder
    private func pairPhoto(_ title: String, _ photo: ReportPhoto?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased()).font(.system(.caption, weight: .semibold)).foregroundStyle(Theme.muted)
            if let photo, let image = UIImage(contentsOfFile: InspectionStore.photoURL(reportID, photo.fileName).path) {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(maxWidth: .infinity).frame(height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            } else {
                Text("No photo").font(.caption).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity).frame(height: 96)
                    .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity)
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
                Text(photo.timeLabel).font(.system(.caption, weight: .semibold)).foregroundStyle(.white)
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
            // A commercial report has none of the residential standards questions.
            ForEach(model.report.isCommercial ? [] : ConditionReport.questionSections(for: model.report.isShortPeriodic ? .periodic : .ingoing), id: \.self) { section in
                sectionTitle(section).padding(.top, 10)
                VStack(spacing: 0) {
                    ForEach($model.report.questions) { $q in
                        if q.section == section {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .top, spacing: 10) {
                                    Text(q.text).font(.system(.footnote)).frame(maxWidth: .infinity, alignment: .leading)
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
                    if section == ConditionReport.questionSections(for: model.report.isShortPeriodic ? .periodic : .ingoing).first {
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
            // A routine visit doesn't record meters, work dates or the landlord's promises.
            if !model.report.isShortPeriodic { tenancyDetails }
            sectionTitle("Furniture and comments").padding(.top, 10)
            VStack(spacing: 10) {
                if !model.report.isShortPeriodic {
                    LabeledField(title: "Furniture", text: $model.report.furniture, placeholder: "If applicable", plain: true, lines: 4)
                }
                LabeledField(title: "Additional comments", text: $model.report.additionalComments, placeholder: "", plain: true, lines: 6)
            }
            .padding(14)
            .cardStyle()
        }
    }

    @ViewBuilder private var tenancyDetails: some View {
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
                .font(.system(.subheadline))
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
    /// Opens the drawing screen. Nil when the report is finalised.
    var draw: (() -> Void)? = nil
    var remove: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image = InspectionStore.image(reportID, photo) {
                Image(uiImage: image).resizable().scaledToFit().pinchToZoom()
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
                    if let draw {
                        FloatingIconButton(system: "pencil.tip", label: "Draw on this photo") { dismiss(); draw() }
                    }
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

/// Scrub through the walk-through and keep a frame. Opens at the moment that shows the thing best
/// (`moments`, best first, from what the AI saw), with a quick jump to each of the top three.
struct VideoFramePicker: View {
    var reportID: UUID
    var length: Double
    var moments: [Double] = []
    var use: (UIImage, Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var time = 0.0
    @State private var frame: UIImage?
    @State private var duration = 1.0
    @State private var started = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                ZStack {
                    Color.black
                    if let frame { Image(uiImage: frame).resizable().scaledToFit() } else { ProgressView().tint(.white) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                if !moments.isEmpty {
                    // The best moments the AI found for it: one tap each.
                    HStack(spacing: 8) {
                        ForEach(Array(moments.prefix(3).enumerated()), id: \.offset) { entry in
                            let at = entry.element
                            let on = abs(time - at) < 0.3
                            Button { time = min(max(0, at), max(duration, 1)) } label: {
                                Text((entry.offset == 0 ? "Best · " : "") + WalkPlayer.clock(at))
                                    .font(.system(.footnote, weight: .semibold)).monospacedDigit()
                                    .foregroundStyle(on ? Color.white : Theme.ink)
                                    .padding(.horizontal, 12).frame(height: 32)
                                    .background(on ? Theme.ink : Color.white, in: Capsule())
                                    .overlay(Capsule().stroke(Color(white: 0.87)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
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
                if !started, let best = moments.first {
                    started = true
                    // Opens already at the best moment; changing `time` loads its frame.
                    let at = min(max(0, best), duration)
                    if abs(at - time) > 0.01 {
                        time = at
                        return
                    }
                }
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
