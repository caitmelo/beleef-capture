import AVFoundation
import SwiftUI
import UIKit

struct EditorScreen: View {
    let projectID: UUID
    /// Back to the list of homes from any page of the floor-plan flow.
    var goHome: (() -> Void)?
    @EnvironmentObject private var store: ProjectStore

    var body: some View {
        if let project = store.project(projectID) {
            EditorContent(project: project, store: store, goHome: goHome)
        } else {
            ContentUnavailableView("This home was removed", systemImage: "house")
        }
    }
}

private struct EditorContent: View {
    @StateObject var model: EditorModel
    var goHome: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: Sheet?
    /// Questions passed over with Skip.
    @State private var skippedChecks: Set<String> = []
    /// Questions that came up by themselves in this visit (at most `SettledQuestions.most`).
    @State private var autoAsked: Set<String> = []
    /// More › Questions was tapped: every question can be stepped through.
    @State private var askAll = false
    /// The plan pack settings (layout, sizes, formats), pushed from More.
    @State private var showExport = false
    /// Done: the plan pack and the report from the same walk, ready to share.
    @State private var showReady = false
    /// "Fix something" on Ready for the report: its form, pushed.
    @State private var openReport: ReportHandoff.Ref?
    @State private var showScanVideo = false
    @State private var confirmRebuild = false
    @State private var olderSeen = false
    @State private var addingRoom = false
    @State private var addingBuilding = false
    @State private var liningUp: LoosePiece?
    @State private var renamingFloor = false
    @State private var floorName = ""
    @State private var command = ""
    /// "Open the camera to rescan?" is being asked, and what it is for.
    @State private var cameraAsk: CameraAsk?
    /// A level that did not scan well is being rescanned (it replaces the level; the others stay).
    @State private var rescanningLevel = false
    /// A room the app had to guess is being rescanned.
    @State private var rescanningRoom: RoomRescan?
    /// "Bed 1 is only an estimate": asked on Done, in the bar under the plan.
    @State private var askApprox = false
    @FocusState private var commandFocused: Bool
    /// The top of the keyboard and the bottom of the screen, in window points: only the stack under the
    /// plan rises with the keyboard; the plan stays where it is.
    @State private var keyboardTop: CGFloat?
    /// The area line opened up to show every area (internal, balcony, outdoor, garage, total).
    @State private var areasOpen = false
    @State private var screenBottom: CGFloat = 0
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var net = Connectivity.shared
    @ObservedObject private var ai = PlanAICheck.shared

    /// What the camera opens for once the user says Yes.
    enum CameraAsk { case part, level }

    struct RoomRescan: Identifiable {
        var id: UUID
    }

    enum Sheet: String, Identifiable {
        case details, site, siteSatellite, siteLot, sitePhoto, model3D, icons, branding, problem, yard
        case files, shareScan
        var id: String { rawValue }
    }

    init(project: Project, store: ProjectStore, goHome: (() -> Void)? = nil) {
        self.goHome = goHome
        // Built once; later renders keep the same model.
        _model = StateObject(wrappedValue: EditorModel(project: project, store: store))
    }

    /// The questions for the Check step, most useful first. One is shown at a time under the plan.
    private var checkQuestions: [CheckQuestion] {
        var out: [CheckQuestion] = []
        // A level that did not scan well comes first, and alone decides whether the plan is ready.
        if let poor = poorLevelQuestion { out.append(poor) }
        if let waiting = model.project.pendingSite, net.state != .offline {
            out.append(CheckQuestion(id: "site", text: "Your site plan is ready to line up.", answers: [
                CheckAnswer(title: "Line it up", primary: true, action: { sheet = waiting == "lot" ? .siteLot : .siteSatellite }),
            ]))
        }
        if let piece = model.waitingPiece {
            // Part of the scan lost its place. It is never laid over the plan by guesswork.
            out.append(CheckQuestion(id: "piece", text: "Part of this scan needs lining up.",
                                     detail: "It lost its place during the scan. You put it where it belongs.", answers: [
                CheckAnswer(title: "Line it up", primary: true, action: { liningUp = piece }),
            ]))
        }
        out += issueQuestions
        // Never one already answered (on the scan or its review).
        let settled = SettledQuestions.all
        for row in model.meshChecks where row.needsAnswerInEditor && !settled.contains("mesh-\(row.id)") {
            out.append(CheckQuestion.meshRow(row, keep: { model.resolveCheck($0, keep: true) },
                                             remove: { model.resolveCheck($0, keep: false) }))
        }
        if model.project.site.features.contains(where: { $0.check == true }), let found = YardText.found(model.project.site) {
            out.append(CheckQuestion(id: "yard", text: found, detail: "Found on your walk outside.", answers: [
                CheckAnswer(title: "Check it", primary: true, action: { sheet = .yard }),
            ]))
        }
        // No "rebuild?" question: rebuilding is the user's choice, from More › Rebuild plan.
        return out
    }

    private var issueQuestions: [CheckQuestion] {
        let multi = model.project.floors.count > 1
        return model.issues.filter { $0.kind != .poorScan }.map { issue in
            let floor = model.project.floors.first(where: { $0.id == issue.floorID })
            var q = CheckQuestion.issue(issue, level: multi ? floor?.name : nil, offered: Self.editorFixes, apply: applyIssueFix)
            // Every question comes with a picture of the spot it is about.
            if let floor, issue.location != .zero { q.spot = CheckSpot(floor: floor, at: issue.location) }
            return q
        }
    }

    /// "This floor did not scan well": one plain card, a big Rescan button and a small Use it anyway.
    private var poorLevelQuestion: CheckQuestion? {
        let poor = model.project.levelsToRescan
        guard let floor = poor.first(where: { $0.id == model.floor.id }) ?? poor.first else { return nil }
        let id = floor.id
        let levelName = model.project.floors.count > 1 ? " · \(floor.name)" : ""
        return CheckQuestion(id: "rescan-\(id)", text: RescanText.title + levelName, detail: RescanText.detail(floor.scanScore), answers: [
            CheckAnswer(title: RescanText.button(floor), primary: true, action: {
                if let i = model.project.floors.firstIndex(where: { $0.id == id }) { model.floorIndex = i }
                cameraAsk = .level
            }),
            CheckAnswer(title: RescanText.useAnyway, small: true, action: {
                model.editProject { $0.acceptScan(of: id) }
            }),
        ])
    }

    private static let editorFixes: Set<PlanIssue.Fix> = [.lineUp, .straighten, .closeGap, .remove, .keepScanning, .showMe,
                                                          .setScale, .nameRooms, .addAddress, .setNorth]

    private func applyIssueFix(_ issue: PlanIssue, _ fix: PlanIssue.Fix) {
        // "Rescan this part" asks first: the camera never opens without a Yes.
        model.apply(fix, to: issue, addAddress: { sheet = .details }, keepScanning: { cameraAsk = .part })
    }

    private var idle: Bool { model.tool == .select && model.panel == nil }

    /// More › Questions: shows the question card, then each tap moves it on to the next question, round again at the end.
    private func stepQuestion() {
        let questions = checkQuestions
        guard !questions.isEmpty else { return }
        // Asked for: every question is open to step through now, not only the first few.
        askAll = true
        model.closePanel()
        model.tool = .select
        withAnimation(.easeInOut(duration: 0.15)) {
            if let shown = CheckCard.next(questions, skipped: skippedChecks), questionShown {
                skippedChecks.insert(shown.id)
                if CheckCard.next(questions, skipped: skippedChecks) == nil { skippedChecks = [] }
            } else if CheckCard.next(questions, skipped: skippedChecks) == nil {
                skippedChecks = []
            }
        }
    }

    /// Questions come up by themselves only for the first few (`SettledQuestions.most`); the rest wait under
    /// More › Questions about the plan. A level that must be rescanned is always shown.
    private var questionShown: Bool {
        guard idle && !model.lassoing && model.area == nil && model.help == nil,
              let next = CheckCard.next(checkQuestions, skipped: skippedChecks) else { return false }
        return askAll || next.id.hasPrefix("rescan-") || autoAsked.contains(next.id) || autoAsked.count < SettledQuestions.most
    }

    /// The question on show now, to count it among the few asked by themselves.
    private var shownQuestionID: String? {
        questionShown ? CheckCard.next(checkQuestions, skipped: skippedChecks)?.id : nil
    }

    /// The plan, filling the screen.
    @ViewBuilder private var planView: some View {
        Group {
            if model.project.template == .iso3D {
                // The 3D template is a real model you can turn, not a tilted drawing.
                Editor3DView(floor: model.floor, options: .cutaway(model.project),
                             onRoomTap: { model.watchingRoom = RoomVideoTarget(roomID: $0) })
            } else {
                PlanCanvas(model: model)
                    .overlay { AreaSelectOverlay(model: model) }
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .overlay(alignment: .topTrailing) { SavedTick(savedAt: model.savedAt).padding(.top, 6).padding(.trailing, 10) }
    }

    /// One stack under the plan: what is being edited, or the next question, or nothing at all.
    private var bottomStack: some View {
        VStack(spacing: 8) {
            if model.tool != .select {
                toolHint
            } else if renamingFloor {
                levelNameBar
            } else if askApprox, firstGuessedRoom != nil {
                approxBar
            } else if let panel = model.panel {
                EditPanel(model: model, panel: panel) { destination in
                    switch destination {
                    case .fixtures: sheet = .icons
                    case .site: sheet = .site
                    case .logo: sheet = .branding
                    case .model3D: sheet = .model3D
                    }
                }
            } else {
                idleBottom
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .padding(.top, 8)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topTrailing) { addButton }
        .background {
            if idle {
                Theme.paper
                    .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                    .ignoresSafeArea(edges: .bottom)
            }
        }
    }

    /// The "+" floats just above the stack under the plan, bottom right, while nothing is selected: never over
    /// it, so a question card's Skip, the area line and the talk bar are never covered (164A Belmore Rd, 15 Dec:
    /// the old alignment guide was not honoured by the menu, so the + sat on the card's Skip). A fixed lift
    /// of its own height and a gap does not depend on the card's layout.
    @ViewBuilder private var addButton: some View {
        if idle && !model.lassoing && model.area == nil {
            AddMenuButton(model: model) {
                commandFocused = false
                sheet = .icons
            }
            .offset(y: -(AddMenuButton.size + 10))
            .padding(.trailing, 16)
        }
    }

    /// Drawing a wall, a divider or a measurement.
    private var toolHint: some View {
        HStack(spacing: 10) {
            Text(model.tool.hint).font(.footnote).lineLimit(2)
            Button("Done") { model.tool = .select }.font(.footnote.weight(.semibold))
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
    }

    @ViewBuilder private var idleBottom: some View {
        if questionShown {
            CheckCard(questions: checkQuestions, skipped: $skippedChecks)
        }
        // The talk bar is always there while nothing is selected; a selection's panel takes its place.
        if let help = model.help {
            HelpCard(model: model, help: help)
        } else if commandFocused && command.isEmpty {
            SuggestionChips(text: $command)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if model.project.showInternalSize && model.help == nil {
            areaLine
        }
        if !commandFocused, model.help == nil, !model.project.hasSeveralBuildings {
            AddBuildingLine(projectID: model.project.id) { startScan { addingBuilding = true } }
                .padding(.leading, 6)
                .padding(.trailing, 70)
        }
        CommandBar(model: model, text: $command, focused: $commandFocused)
        if !commandFocused { editorToolbar }
    }

    /// The headline area; a tap opens every area under it (internal, balcony, outdoor, garage, total, or
    /// NLA / GLA for an office) and what was counted once or left out.
    @ViewBuilder private var areaLine: some View {
        let rows = model.project.areaRows
        let notes = model.project.areaNotes
        let units = model.project.planUnits
        VStack(alignment: .leading, spacing: 3) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { areasOpen.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Text(model.project.internalSizeText)
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    if rows.count >= 2 {
                        Image(systemName: areasOpen ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(rows.count < 2)
            .accessibilityHint(rows.count >= 2 ? "Shows every area" : "")
            if areasOpen && rows.count >= 2 {
                ForEach(rows, id: \.self) { row in
                    HStack {
                        Text(row.name)
                        Spacer(minLength: 8)
                        Text(PlanNumbers.area(row.area, units: units))
                    }
                    .font(.system(size: 12, weight: row.isTotal ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: 240)
                }
                ForEach(notes, id: \.self) { note in
                    Text(note).font(.system(size: 11).italic()).foregroundStyle(Theme.muted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 6)
    }

    /// Canva-like: the few things most plans need, then Done. Everything else is in More.
    private var editorToolbar: some View {
        HStack(spacing: 0) {
            toolbarButton("Rotate", icon: "rotate.right") { rotatePage() }
            toolbarButton("Rename room", icon: "character.cursor.ibeam") { renameRoom() }
            moreMenu
                .frame(maxWidth: .infinity)
            Button { finishPlan() } label: {
                Text("Done").font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22).frame(height: 40)
                    .background(Theme.ink, in: Capsule())
            }
            .accessibilityLabel("Done: make the report and plan pack")
            .padding(.leading, 6)
        }
        .foregroundStyle(Theme.ink)
        .padding(.top, 2)
    }

    private func toolbarButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 18, weight: .medium))
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Turns the page of the plan pack: landscape, then portrait, then landscape again.
    private func rotatePage() {
        let now = SheetRenderer.orientation(model.project)
        let turned: SheetOrientation = now == .landscape ? .portrait : .landscape
        model.editProject { p in
            p.orientation = turned
            p.orientationFixed = true
            // A new page shape starts from a clean layout.
            p.sheetPlanOffset = nil
            p.sheetSiteOffset = nil
        }
        model.show("Plan pack page: \(turned.title.lowercased())")
    }

    /// The next room tapped opens with its name ready to type.
    private func renameRoom() {
        commandFocused = false
        model.renameNext = true
        model.show("Tap the room to rename")
    }

    /// Renaming the level, in the bar under the plan rather than over it.
    private var levelNameBar: some View {
        HStack(spacing: 8) {
            TextField("Level name", text: $floorName)
                .font(.system(size: 16, weight: .semibold))
                .submitLabel(.done)
                .onSubmit { saveLevelName() }
                .padding(.horizontal, 12).frame(height: 44)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))
            Button("Save") { saveLevelName() }.font(.system(size: 15, weight: .semibold))
            Button("Cancel") { renamingFloor = false }.font(.system(size: 15)).foregroundStyle(Theme.muted)
        }
        .padding(12)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color(white: 0.88)))
        .foregroundStyle(Theme.ink)
    }

    private func saveLevelName() {
        let name = floorName
        let old = model.floor.name
        // Renaming a separate building's level renames the building too.
        if let building = model.floor.building, building == old {
            model.editProject { $0.renameBuilding(building, to: name) }
        } else {
            model.edit { $0.name = name }
        }
        renamingFloor = false
    }

    /// "Bed 1 is only an estimate": rescan it, or use it as it is. Asked under the plan on Done.
    private var approxBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(approxTitle).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
            VStack(spacing: 8) {
                approxButtons
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color(white: 0.88)))
        .tint(Theme.ink)
    }

    @ViewBuilder private var toastView: some View {
        if let toast = model.toast {
            Text(toast)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(Theme.ink.opacity(0.92), in: Capsule())
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .transition(.opacity)
                .allowsHitTesting(false)
        }
    }

    /// How far the stack under the plan rises so the keyboard doesn't cover it.
    private var keyboardLift: CGFloat {
        guard let top = keyboardTop else { return 0 }
        return max(0, screenBottom - top)
    }

    /// The plan with its top bar and the stack underneath. Sheets and dialogs are added in `body`.
    private var screen: some View {
        ZStack(alignment: .bottom) {
            planView
            bottomStack
                .background(GeometryReader { g in
                    Color.clear.preference(key: BottomStackTopKey.self, value: g.frame(in: .global).minY)
                })
                .padding(.bottom, keyboardLift)
        }
        // The keyboard never pushes the plan up: the whole screen ignores it and only the stack rises.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .background(GeometryReader { g in
            Color.clear.preference(key: ScreenBottomKey.self, value: g.frame(in: .global).maxY)
        })
        .onPreferenceChange(ScreenBottomKey.self) { screenBottom = $0 }
        .onPreferenceChange(BottomStackTopKey.self) { top in
            if abs(model.bottomStackTop - top) > 1 { model.bottomStackTop = top }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            withAnimation(.easeOut(duration: 0.25)) { keyboardTop = frame.minY }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.easeOut(duration: 0.25)) { keyboardTop = nil }
        }
        // Messages sit at the top of the plan, never over the bottom stack.
        .overlay(alignment: .top) { toastView }
        .undoToast(model.undoNote?.label, id: model.undoNote?.id, alignment: .top, undo: model.undoFromToast, expire: model.expireUndoNote)
        .animation(.easeInOut(duration: 0.2), value: model.toast)
        .animation(.easeInOut(duration: 0.15), value: skippedChecks)
        .safeAreaInset(edge: .top) {
            topBar
        }
        .background(Color.white)
        .connectionTag()
    }

    /// A yard that was waiting for a connection is read as soon as there is one.
    private func retryYard() {
        guard model.project.site.yardPending == "offline", Connectivity.isOnline else { return }
        model.saveNow()
        YardBuilder.shared.run(model.project.id, store: model.store)
    }

    var body: some View {
        screenWithRescan
        // Leaving the app saves at once, whatever the timer was doing.
        .onChange(of: scenePhase) { _, phase in if phase != .active { model.saveNow() } }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $sheet) { which in
            switch which {
            case .details: DetailsSheet(model: model)
            case .site: SitePlanScreen(model: model)
            case .siteSatellite: SitePlanScreen(model: model, initial: .satellite)
            case .siteLot: SitePlanScreen(model: model, initial: .lot)
            case .sitePhoto: SitePlanScreen(model: model, initial: .photo)
            case .model3D: ModelScreen(model: model)
            case .branding: SettingsView().environmentObject(model.store)
            case .problem: ProblemReportSheet(project: model.project)
            case .files: HomeFilesScreen(project: model.project).environmentObject(model.store)
            case .shareScan: ScanShareSheet(project: model.project)
            case .yard: YardScreen(model: model)
            case .icons:
                IconPicker { symbol in
                    if let p = model.addPoint, let anchor = model.popoverAnchor {
                        model.add(.fixture(symbol), at: p, anchor: anchor)
                    }
                }
            }
        }
        .navigationDestination(isPresented: $showExport) {
            ExportScreen(model: model, pushed: true, goHome: {
                model.saveNow()
                showExport = false
                if let goHome { goHome() } else { dismiss() }
            })
        }
        .navigationDestination(isPresented: $showReady) {
            ReadyScreen(target: ReadyTarget(planID: model.project.id), fix: { what in
                switch what {
                case .plan: showReady = false
                case .report(let id): openReport = ReportHandoff.Ref(id: id, homeID: model.project.id)
                }
            }, close: {
                model.saveNow()
                showReady = false
                if let goHome { goHome() } else { dismiss() }
            }, addBuilding: {
                // Back to the plan, then the same Add building scan as More › Floors.
                showReady = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { startScan { addingBuilding = true } }
            })
            .toolbar(.hidden, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            .navigationDestination(item: $openReport) { ref in
                ConditionReportScreen(reportID: ref.id).toolbar(.hidden, for: .tabBar)
            }
        }
        .navigationDestination(isPresented: $showScanVideo) {
            ScanVideoScreen(project: model.project, floor: model.floor)
        }
        .fullScreenCover(isPresented: $addingRoom) {
            AddRoomScan(model: model) { addingRoom = false }
        }
        .fullScreenCover(isPresented: $addingBuilding) {
            AddRoomScan(model: model, asBuilding: BuildingNames.automatic(model.project.buildingNames.count - 1)) { addingBuilding = false }
        }
        .fullScreenCover(item: $liningUp) { piece in
            AddRoomScan(model: model, waiting: piece) { liningUp = nil }
        }
        .sheet(item: $model.watchingMoment) { moment in
            ElementVideoSheet(projectID: model.project.id, moment: moment)
        }
        .fullScreenCover(item: $model.watchingRoom) { target in
            RoomVideoScreen(project: model.project, floor: model.floor, roomID: target.roomID)
        }
        .confirmationDialog("Rebuild plan?", isPresented: $confirmRebuild, titleVisibility: .visible) {
            Button("Rebuild and keep my names, text and measurements") { model.rebuildFromScan(keepEdits: true) }
            Button("Rebuild fresh (replace my edits)", role: .destructive) { model.rebuildFromScan(keepEdits: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Makes the plan again from the original scan with all the latest fixes, then the AI check runs when there is signal. Undo takes it back.")
        }
        .task(id: model.project.aiCheck?.state) {
            // A check that is waiting is nudged every few seconds, so it never sits on "starting" for good.
            while !Task.isCancelled, model.project.aiCheck?.state == .pending {
                if !ai.running.contains(model.project.id) { PlanAICheck.shared.start(store: model.store) }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
        .onChange(of: model.request) { _, request in
            guard let request else { return }
            model.request = nil
            switch request {
            case .export: finishPlan()
            case .site: sheet = .site
            case .siteSatellite: sheet = .siteSatellite
            case .sitePhoto: sheet = .sitePhoto
            case .model3D: sheet = .model3D
            case .yard: sheet = .yard
            }
        }
        .onDisappear { model.saveNow() }
        .onAppear {
            retryYard()
            WatchTimes.shared.prepare(model.project)
            // "Add to this scan" from the home's card: straight to the camera.
            if AddToScanLaunch.next == model.project.id {
                AddToScanLaunch.next = nil
                startScan { addToScan() }
            }
        }
        .onChange(of: shownQuestionID, initial: true) { _, id in
            if let id { autoAsked.insert(id) }
        }
        .onChange(of: net.cameBack) { _, _ in retryYard() }
    }

    /// Done: a level that did not scan well is never handed on (its card comes back instead), and a room the
    /// app had to guess is offered a quick rescan first. Then the plan pack and the report, ready to share.
    private func finishPlan() {
        commandFocused = false
        model.renameNext = false
        model.saveNow()
        if let poor = model.project.levelsToRescan.first {
            if let i = model.project.floors.firstIndex(where: { $0.id == poor.id }) { model.floorIndex = i }
            model.closePanel()
            model.tool = .select
            skippedChecks.remove("rescan-\(poor.id)")
            model.show(RescanText.title + ". Rescan it, or tap Use it anyway.")
            return
        }
        if firstGuessedRoom != nil {
            model.closePanel()
            askApprox = true
            return
        }
        showReady = true
    }

    /// The first room on any level the app had to guess a wall for.
    private var firstGuessedRoom: (floor: Int, room: Room)? {
        model.project.approximateRooms.first
    }

    /// Rescan cards and covers, kept out of `body`.
    private var screenWithRescan: some View {
        screen
            // Rescan was tapped on purpose: the camera opens without a pop-up over the plan.
            .onChange(of: cameraAsk) { _, ask in if ask != nil { openCamera() } }
            .fullScreenCover(isPresented: $rescanningLevel) {
                AddRoomScan(model: model, replacingLevel: true) { rescanningLevel = false }
            }
            .fullScreenCover(item: $rescanningRoom) { target in
                AddRoomScan(model: model, rescanRoom: target.id) { rescanningRoom = nil }
            }
    }

    private func openCamera() {
        let ask = cameraAsk
        cameraAsk = nil
        model.saveNow()
        if CameraAccess.isOff {
            model.show("The camera is turned off for this app. Turn on Camera in Settings, then try again.")
            return
        }
        switch ask {
        case .level: rescanningLevel = true
        case .part: addingRoom = true
        case nil: break
        }
    }

    private var approxTitle: String {
        guard let guess = firstGuessedRoom else { return "" }
        return "\(ApproximateText.name(guess.room)) is only an estimate"
    }

    @ViewBuilder private var approxButtons: some View {
        if let guess = firstGuessedRoom {
            if Device.canScan {
                Button(RescanText.room(ApproximateText.name(guess.room))) {
                    askApprox = false
                    model.floorIndex = guess.floor
                    rescanningRoom = RoomRescan(id: guess.room.id)
                }
                .buttonStyle(SecondaryButton())
            }
            Button(RescanText.useAnyway) {
                askApprox = false
                model.editProject { p in
                    for (f, r) in p.approximateRooms where p.floors.indices.contains(f) { p.floors[f].confirmRoom(r.id) }
                }
                showReady = true
            }
            .buttonStyle(PrimaryButton())
            Button("Cancel") { askApprox = false }
                .font(.system(size: 15)).foregroundStyle(Theme.muted)
        }
    }

    private var scanFiles: [URL] {
        [ProjectStore.scanURL(model.project.id), ProjectStore.modelURL(model.project.id)]
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Back, the home and level, Undo and Redo. Everything else is in the bar under the plan.
    private var topBar: some View {
        HStack(spacing: 4) {
            Button { model.saveNow(); dismiss() } label: {
                Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)).frame(width: 40, height: 40)
            }
            .accessibilityLabel("Back")

            VStack(alignment: .leading, spacing: 1) {
                Text(model.project.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                Text(model.floor.name).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 40, height: 40) }
                .disabled(!model.canUndo).accessibilityLabel("Undo")
            Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward").frame(width: 40, height: 40) }
                .disabled(!model.canRedo).accessibilityLabel("Redo")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .foregroundStyle(Theme.ink)
        .tint(Theme.ink)
    }

    /// Everything that isn't the next step, in three groups, one tap away.
    private var moreMenu: some View {
        Menu {
            if model.store.hasScan(model.project.id) {
                Button("Rebuild plan", systemImage: "arrow.clockwise") { askRebuild() }
            }
            Button("Fit plan to screen", systemImage: "arrow.up.left.and.arrow.down.right") { model.fitRequest += 1 }
            if !checkQuestions.isEmpty {
                Button("Questions about the plan (\(checkQuestions.count))", systemImage: "questionmark.circle") { stepQuestion() }
            }
            Button("Plan pack settings", systemImage: "doc.richtext") {
                commandFocused = false
                model.saveNow()
                showExport = true
            }
            floorsMenu
            advancedMenu
            filesMenu
        } label: {
            VStack(spacing: 3) {
                Image(systemName: "ellipsis.circle").font(.system(size: 18, weight: .medium))
                Text("More").font(.system(size: 11, weight: .medium))
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("More")
    }

    private var floorsMenu: some View {
        Menu {
            Section {
                ForEach(Array(model.project.floors.enumerated()), id: \.element.id) { i, f in
                    Button { model.floorIndex = i } label: {
                        // With more than one building, each level says which building it is in.
                        let title = model.project.levelTitle(f)
                        if i == model.floorIndex { Label(title, systemImage: "checkmark") } else { Text(title) }
                    }
                }
            }
            Section {
                Button("Rename this level", systemImage: "pencil") { floorName = model.floor.name; renamingFloor = true }
                if model.project.floors.count > 1 {
                    if model.floorIndex > 0 {
                        Button("Move this level down", systemImage: "arrow.down") { model.moveFloor(by: -1) }
                    }
                    if model.floorIndex < model.project.floors.count - 1 {
                        Button("Move this level up", systemImage: "arrow.up") { model.moveFloor(by: 1) }
                    }
                    combineMenu
                }
                Button("Add a level", systemImage: "plus") { model.addFloor() }
                if model.project.floors.count > 1 {
                    Button("Delete this level", systemImage: "trash", role: .destructive) { model.deleteFloor() }
                }
            }
            if Device.canScan {
                Section {
                    // A missed room is added to this plan; nothing is scanned again.
                    Button("Scan another room", systemImage: "viewfinder") { startScan { addToScan() } }
                    // A granny flat or studio scanned later: placed beside the house, with its own plan.
                    Button("Add building", systemImage: "house.lodge") { startScan { addingBuilding = true } }
                }
            }
        } label: {
            Label("Floors", systemImage: "square.stack.3d.up")
        }
    }

    private var combineMenu: some View {
        Menu("Combine with…") {
            ForEach(Array(model.project.floors.enumerated()), id: \.element.id) { i, f in
                if i != model.floorIndex {
                    Button(model.project.levelTitle(f)) { model.mergeFloor(into: i) }
                }
            }
        }
    }

    /// Scans more of this home: the camera starts with the home's saved map of the place, so what is scanned
    /// now finds its own place on the plan (AddToScan); if it can't, it is placed by its door.
    private func addToScan() {
        ScanViewController.homeMapNext = ScanViewController.homeMap(for: model.project.id)
        addingRoom = true
    }

    private func startScan(_ open: () -> Void) {
        model.saveNow()
        if CameraAccess.isOff {
            model.show("The camera is turned off for this app. Turn on Camera in Settings, then try again.")
        } else {
            open()
        }
    }

    private var advancedMenu: some View {
        Menu {
            Section {
                Button("Split room", systemImage: "square.split.2x1") {
                    model.outsideSplit = false
                    model.closePanel()
                    model.tool = .divider
                }
                Button("Add walls, doors, shapes…", systemImage: "plus") { model.toggleTools() }
                Button("Fixtures and furniture", systemImage: "sofa") {
                    model.closePanel()
                    model.addPoint = model.planCentre
                    model.popoverAnchor = .zero
                    sheet = .icons
                }
                Button("Measure", systemImage: "ruler") { model.closePanel(); model.tool = .measure }
            }
            Section {
                Button("Straighten all walls", systemImage: "square.dashed") { model.straightenAll() }
                Button("Straighten all fixtures", systemImage: "rectangle.3.group") { model.straightenFixtures() }
                Button("Reset label positions", systemImage: "textformat") { model.resetLabelPositions() }
                Toggle(isOn: Binding(get: { model.project.showFixtures }, set: { v in model.setShow(fixtures: v) })) {
                    Label("Show " + PlanItemGroups.fixedShort.lowercased(), systemImage: "toilet")
                }
                Toggle(isOn: Binding(get: { model.project.showFurniture }, set: { v in model.setShow(furniture: v) })) {
                    Label("Show " + PlanItemGroups.movableShort.lowercased(), systemImage: "bed.double")
                }
            }
            planDetailsSection
            buildingSection
        } label: {
            Label("Advanced editing", systemImage: "slider.horizontal.3")
        }
    }

    private func askRebuild() {
        if model.store.hasScan(model.project.id) { confirmRebuild = true } else { model.show(EditorModel.noScanMessage) }
    }

    @ViewBuilder private var planDetailsSection: some View {
        Section {
            Picker(selection: Binding(get: { model.project.template }, set: { t in
                model.closePanel()
                model.editProject { $0.template = t }
            })) {
                ForEach(PlanTemplate.allCases) { Text($0.title).tag($0) }
            } label: {
                Label("Plan style", systemImage: "paintpalette")
            }
            .pickerStyle(.menu)
            Button("Address", systemImage: "mappin") { sheet = .details }
            Button("Site plan", systemImage: "map") { model.closePanel(); sheet = .site }
            Button("Yard", systemImage: "leaf") { model.closePanel(); sheet = .yard }
            Button("Logo and branding", systemImage: "seal") { model.closePanel(); sheet = .branding }
            Button("3D walk-through", systemImage: "cube") { model.closePanel(); sheet = .model3D }
        }
    }

    @ViewBuilder private var buildingSection: some View {
        Section {
            // An apartment's storage cage or car space: its own block, never in the internal size.
            Menu("Car space or storage cage") {
                Button("Car space") { model.addSeparateArea("Car Space", width: 2.5, depth: 5.4) }
                Button("Storage cage") { model.addSeparateArea("Storage", width: 2.0, depth: 1.5) }
            }
            Picker(selection: Binding(get: { model.project.property }, set: { model.setProperty($0) })) {
                ForEach(PropertyType.allCases) { Text($0.title).tag($0) }
            } label: {
                Label("Property type", systemImage: "building.2")
            }
            .pickerStyle(.menu)
            if let building = model.floor.building {
                Menu("This building is a…") {
                    ForEach(BuildingNames.choices.filter { $0 != "Other" }, id: \.self) { name in
                        Button(name) { model.editProject { $0.renameBuilding(building, to: name) } }
                    }
                }
            }
        }
    }

    private var filesMenu: some View {
        Menu {
            if ProjectStore.hasVideo(model.project.id) {
                // The video filmed during the scan, to check which room is which.
                Button("Scan video", systemImage: "video") {
                    commandFocused = false
                    model.saveNow()
                    showScanVideo = true
                }
            }
            if model.store.hasScan(model.project.id) {
                Button("Share scan file", systemImage: "square.and.arrow.up.on.square") { sheet = .shareScan }
            }
            Button("Export files", systemImage: "square.and.arrow.up") {
                model.saveNow()
                sheet = .files
            }
            if model.store.hasScan(model.project.id) {
                Button("Report a problem with this scan", systemImage: "exclamationmark.bubble") {
                    model.saveNow()
                    sheet = .problem
                }
            }
        } label: {
            Label("Files", systemImage: "folder")
        }
    }
}

/// Picks a fixture or piece of furniture to place.
private struct IconPicker: View {
    var pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    private let columns = [GridItem(.adaptive(minimum: 84), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(FixtureSymbols.library) { item in
                        IconTile(item: item) {
                            pick(item.symbol)
                            dismiss()
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("Fixtures and furniture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// One fixture in the picker: its drawn symbol and its name.
private struct IconTile: View {
    let item: FixtureSymbols.Item
    let tap: () -> Void

    var body: some View {
        Button(action: tap) {
            VStack(spacing: 6) {
                Canvas { ctx, size in draw(ctx, size) }
                    .frame(height: 56)
                Text(item.title).font(.footnote).foregroundStyle(Theme.ink)
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let aspect: CGFloat = CGFloat(item.width / item.depth)
        var w: CGFloat = size.width * 0.7
        var h: CGFloat = w / aspect
        if h > size.height * 0.7 {
            h = size.height * 0.7
            w = h * aspect
        }
        let r = CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
        let symbol = item.symbol
        ctx.withCGContext { cg in
            UIGraphicsPushContext(cg)
            FixtureDrawing.draw(symbol, in: r, ctx: cg, color: .black, lineWidth: 1.2)
            UIGraphicsPopContext()
        }
    }
}

/// Address, branding, template and disclaimer for this home.
private struct DetailsSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Project?
    @State private var accent = Color.teal

    var body: some View {
        NavigationStack {
            Form {
                if draft != nil {
                    Section("Address") {
                        TextField("Street address", text: binding(\.addressLine1))
                        TextField("Suburb, state, postcode", text: binding(\.addressLine2))
                    }
                    Section("Branding") {
                        TextField("Agency name", text: binding(\.agencyName))
                        ColorPicker("Accent colour", selection: $accent, supportsOpacity: false)
                    }
                    Section("Disclaimer") {
                        TextField("Disclaimer", text: binding(\.disclaimer), axis: .vertical).lineLimit(3...8)
                    }
                    Section {
                        // Every area on its own line, as the sheet's table prints them.
                        ForEach(model.project.areaRows, id: \.self) { row in
                            LabeledContent(row.name, value: PlanNumbers.area(row.area, units: model.project.planUnits))
                        }
                        ForEach(model.project.areaNotes, id: \.self) { note in
                            Text(note).font(.footnote).foregroundStyle(.secondary)
                        }
                        if abs(model.project.calibrationScale - 1) > 0.0001 {
                            LabeledContent("Calibration", value: String(format: "%+.2f%%", (model.project.calibrationScale - 1) * 100))
                        }
                    }
                }
            }
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if var d = draft {
                            d.accentHex = UIColor(accent).hexString
                            model.editProject { $0 = d }
                        }
                        dismiss()
                    }
                    .bold()
                }
            }
            .onAppear {
                draft = model.project
                accent = Color(uiColor: UIColor(hex: model.project.accentHex) ?? .systemTeal)
            }
        }
    }

    private func binding(_ key: WritableKeyPath<Project, String>) -> Binding<String> {
        Binding(get: { draft?[keyPath: key] ?? "" }, set: { draft?[keyPath: key] = $0 })
    }
}

/// Whether the camera was turned off for this app in Settings. Scanning can't start until it is back on.
enum CameraAccess {
    static var isOff: Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        return status == .denied || status == .restricted
    }
}

/// Where the stack under the plan starts, in window points.
private struct BottomStackTopKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Where the editor's screen ends (above the home indicator), in window points.
private struct ScreenBottomKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
