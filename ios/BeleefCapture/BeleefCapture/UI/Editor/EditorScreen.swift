import AVFoundation
import SwiftUI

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
    /// Questions passed over with Skip. More › Show skipped questions brings them back.
    @State private var skippedChecks: Set<String> = []
    /// The type bar is for people who want it: turned on under More › Advanced editing.
    @AppStorage("editorShowsTypeBar") private var showTypeBar = false
    /// Export is the next page, pushed, with a back button to the plan.
    @State private var showExport = false
    @State private var showScanVideo = false
    @State private var confirmRebuild = false
    @State private var noScanAlert = false
    @State private var olderSeen = false
    @State private var addingRoom = false
    @State private var addingBuilding = false
    @State private var liningUp: LoosePiece?
    @State private var confirmDeleteFloor = false
    @State private var renamingFloor = false
    @State private var floorName = ""
    @State private var command = ""
    @FocusState private var commandFocused: Bool
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var net = Connectivity.shared
    @ObservedObject private var ai = PlanAICheck.shared

    enum Sheet: String, Identifiable {
        case details, site, siteSatellite, siteLot, sitePhoto, model3D, icons, branding, problem, yard
        case files, shareScan, fixed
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
        for row in model.meshChecks where row.needsAnswer {
            out.append(CheckQuestion.meshRow(row, keep: { model.resolveCheck($0, keep: true) },
                                             remove: { model.resolveCheck($0, keep: false) }))
        }
        if model.project.site.features.contains(where: { $0.check == true }), let found = YardText.found(model.project.site) {
            out.append(CheckQuestion(id: "yard", text: found, detail: "Found on your walk outside.", answers: [
                CheckAnswer(title: "Check it", primary: true, action: { sheet = .yard }),
            ]))
        }
        if !olderSeen, ScanPackage.isOlder(model.project.madeWithBuild), model.store.hasScan(model.project.id) {
            out.append(CheckQuestion(id: "older", text: "Made with an older version of the app. Rebuild it?",
                                     detail: "Rebuild makes the plan again from the scan. As a copy keeps this one as it is.", answers: [
                CheckAnswer(title: "As a copy", action: { olderSeen = true; model.rebuildAsCopy() }),
                CheckAnswer(title: "Rebuild", primary: true, action: { confirmRebuild = true }),
            ]))
        }
        return out
    }

    private var issueQuestions: [CheckQuestion] {
        let multi = model.project.floors.count > 1
        return model.issues.map { issue in
            let level = multi ? model.project.floors.first(where: { $0.id == issue.floorID })?.name : nil
            return CheckQuestion.issue(issue, level: level, offered: Self.editorFixes, apply: applyIssueFix)
        }
    }

    private static let editorFixes: Set<PlanIssue.Fix> = [.lineUp, .straighten, .closeGap, .remove, .keepScanning, .showMe,
                                                          .setScale, .nameRooms, .addAddress, .setNorth]

    private func applyIssueFix(_ issue: PlanIssue, _ fix: PlanIssue.Fix) {
        model.apply(fix, to: issue, addAddress: { sheet = .details }, keepScanning: { addingRoom = true })
    }

    /// The type bar shows when it was turned on under Advanced editing, or when it is asking something.
    private var typeBarShown: Bool { showTypeBar || model.area != nil || model.help != nil }

    private var idle: Bool { model.tool == .select && model.panel == nil }

    private var questionShown: Bool {
        idle && !model.lassoing && model.area == nil && model.help == nil
            && CheckCard.next(checkQuestions, skipped: skippedChecks) != nil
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
        .background {
            if idle && (typeBarShown || questionShown) {
                Theme.paper
                    .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                    .ignoresSafeArea(edges: .bottom)
            }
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
        if typeBarShown {
            if let help = model.help {
                HelpCard(model: model, help: help)
            } else if commandFocused && command.isEmpty {
                SuggestionChips(text: $command)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if model.project.showInternalSize && model.help == nil {
                Text(model.project.internalSizeText)
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 6)
            }
            CommandBar(model: model, text: $command, focused: $commandFocused)
        }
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

    /// The plan with its top bar and the stack underneath. Sheets and dialogs are added in `body`.
    private var screen: some View {
        ZStack(alignment: .bottom) {
            planView
            bottomStack
        }
        // Messages sit at the top of the plan, never over the bottom stack.
        .overlay(alignment: .top) { toastView }
        .animation(.easeInOut(duration: 0.2), value: model.toast)
        .animation(.easeInOut(duration: 0.15), value: skippedChecks)
        .safeAreaInset(edge: .top) {
            VStack(spacing: 0) {
                topBar
                levelStrip
            }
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
        screen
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
            case .fixed: FixedSheet(model: model, openYard: { sheet = .yard }, openSite: { which in sheet = which == "lot" ? .siteLot : .siteSatellite })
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
        .alert("Can't rebuild this plan", isPresented: $noScanAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(EditorModel.noScanMessage)
        }
        .confirmationDialog("Delete \(model.floor.name)?", isPresented: $confirmDeleteFloor, titleVisibility: .visible) {
            Button("Delete level", role: .destructive) { model.deleteFloor() }
        }
        .alert("Rename level", isPresented: $renamingFloor) {
            TextField("Name", text: $floorName)
            Button("Save") {
                let name = floorName
                let old = model.floor.name
                // Renaming a separate building's level renames the building too.
                if let building = model.floor.building, building == old {
                    model.editProject { $0.renameBuilding(building, to: name) }
                } else {
                    model.edit { $0.name = name }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: model.request) { _, request in
            guard let request else { return }
            model.request = nil
            switch request {
            case .export: openExport()
            case .site: sheet = .site
            case .siteSatellite: sheet = .siteSatellite
            case .sitePhoto: sheet = .sitePhoto
            case .model3D: sheet = .model3D
            case .yard: sheet = .yard
            }
        }
        .onDisappear { model.saveNow() }
        .onAppear { retryYard() }
        .onChange(of: net.cameBack) { _, _ in retryYard() }
    }

    /// Export always opens. PDF, PNG and Share stay closed there while the quality check finds a
    /// blocker; rooms the app had to estimate are listed there too (a warning, never a block).
    private func openExport() {
        commandFocused = false
        model.saveNow()
        showExport = true
    }

    private var scanFiles: [URL] {
        [ProjectStore.scanURL(model.project.id), ProjectStore.modelURL(model.project.id)]
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Back, where you are in the three steps, Undo, More and Next.
    private var topBar: some View {
        HStack(spacing: 4) {
            Button { model.saveNow(); dismiss() } label: {
                Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)).frame(width: 40, height: 40)
            }
            .accessibilityLabel("Back")

            VStack(alignment: .leading, spacing: 1) {
                StepIndicator(current: 2)
                Text(model.project.title)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 36, height: 40) }
                .disabled(!model.canUndo).accessibilityLabel("Undo")

            moreMenu

            Button { openExport() } label: {
                Text("Next").font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16).frame(height: 34)
                    .background(Theme.ink, in: Capsule())
            }
            .accessibilityLabel("Next: export")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .foregroundStyle(Theme.ink)
        .tint(Theme.ink)
    }

    /// With more than one level, the level names in a row: tap to show one, tap it again to rename it.
    @ViewBuilder private var levelStrip: some View {
        if model.project.floors.count > 1 {
            LevelSwitcher(names: model.project.floors.map { model.project.levelTitle($0) },
                          index: Binding(get: { model.floorIndex }, set: { model.floorIndex = $0 }),
                          allTitle: nil, rename: { floorName = model.floor.name; renamingFloor = true })
                .background(Color.white)
                .overlay(alignment: .bottom) { Divider() }
        }
    }

    /// Everything that isn't the next step, in three groups, one tap away.
    private var moreMenu: some View {
        Menu {
            Button("Redo", systemImage: "arrow.uturn.forward") { model.redo() }
                .disabled(!model.canRedo)
            Button("What the app fixed", systemImage: "wand.and.stars") { sheet = .fixed }
            if !skippedChecks.isEmpty {
                Button("Show skipped questions", systemImage: "questionmark.circle") { skippedChecks = [] }
            }
            Button("Fit plan to screen", systemImage: "arrow.up.left.and.arrow.down.right") { model.fitRequest += 1 }
            floorsMenu
            advancedMenu
            filesMenu
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 20)).frame(width: 40, height: 40)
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
                    Button("Delete this level", systemImage: "trash", role: .destructive) { confirmDeleteFloor = true }
                }
            }
            if Device.canScan {
                Section {
                    // A missed room is added to this plan; nothing is scanned again.
                    Button("Scan another room", systemImage: "viewfinder") { startScan { addingRoom = true } }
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
                Toggle(isOn: $showTypeBar) { Label("Type bar", systemImage: "keyboard") }
            }
            Section {
                Button("Straighten all walls", systemImage: "square.dashed") { model.straightenAll() }
                Button("Straighten all fixtures", systemImage: "rectangle.3.group") { model.straightenFixtures() }
                Button("Reset label positions", systemImage: "textformat") { model.resetLabelPositions() }
                Toggle(isOn: Binding(get: { model.project.showFixtures }, set: { v in model.setShow(fixtures: v) })) {
                    Label("Show fixtures", systemImage: "toilet")
                }
                Toggle(isOn: Binding(get: { model.project.showFurniture }, set: { v in model.setShow(furniture: v) })) {
                    Label("Show furniture", systemImage: "bed.double")
                }
            }
            planDetailsSection
            buildingSection
            Section {
                Button("Rebuild plan", systemImage: "arrow.clockwise") { askRebuild() }
                Button("Rebuild fresh", systemImage: "arrow.counterclockwise") { askRebuild() }
            }
        } label: {
            Label("Advanced editing", systemImage: "slider.horizontal.3")
        }
    }

    private func askRebuild() {
        if model.store.hasScan(model.project.id) { confirmRebuild = true } else { noScanAlert = true }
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

/// More › What the app fixed: what the app did by itself (the AI check, the tidy, open-plan splits,
/// what the mesh added, the yard). Nothing here needs an answer; each can be taken back.
private struct FixedSheet: View {
    @ObservedObject var model: EditorModel
    var openYard: () -> Void
    var openSite: (String) -> Void
    @ObservedObject private var ai = PlanAICheck.shared
    @ObservedObject private var net = Connectivity.shared
    @Environment(\.dismiss) private var dismiss

    private var meshRows: [PlanChecksBox.Row] { model.meshChecks.filter { !$0.needsAnswer } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    aiRow
                    tidiedRow
                    noteRow
                    YardRow(model: model, open: openYard)
                    siteRow
                    if !meshRows.isEmpty {
                        PlanChecksBox(rows: meshRows, keep: { model.resolveCheck($0, keep: true) },
                                      remove: { model.resolveCheck($0, keep: false) })
                    }
                    Text("What the app worked out is already on the plan. Undo takes any change back.")
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(20)
            }
            .background(Theme.paper)
            .navigationTitle("What the app fixed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .tint(Theme.ink)
    }

    @ViewBuilder private var aiRow: some View {
        if let check = model.project.aiCheck {
            AICheckRow(check: check, working: ai.running.contains(model.project.id), offline: net.state == .offline,
                       offerUndo: model.aiOffer, open: model.showingAI,
                       toggle: { model.showingAI.toggle() },
                       undo: { model.aiOffer = false; model.undo() },
                       again: { model.checkAIAgain() },
                       progress: ai.progress[model.project.id])
        }
    }

    @ViewBuilder private var tidiedRow: some View {
        if !model.tidied.isEmpty {
            TidiedRow(count: model.tidied.count, undo: {
                model.tidied = []
                model.undo()
            }, dismiss: { model.tidied = [] })
        }
    }

    @ViewBuilder private var noteRow: some View {
        if let note = model.project.openPlanNote {
            // Said after a scan split an open-plan space by itself.
            HStack(alignment: .top, spacing: 8) {
                Text(note).font(.footnote).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("OK") { model.dismissOpenPlanNote() }
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                    .buttonStyle(.plain)
            }
            .padding(14)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line))
        }
    }

    @ViewBuilder private var siteRow: some View {
        if let waiting = model.project.pendingSite {
            Button { openSite(waiting) } label: {
                Text(net.state == .offline ? "Site plan is waiting for internet" : "Site plan is ready to line up")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            .buttonStyle(.plain)
            .disabled(net.state == .offline)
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
                        LabeledContent("Internal area", value: PlanNumbers.area(model.project.internalArea, units: model.project.planUnits))
                        LabeledContent("External area", value: PlanNumbers.area(model.project.externalArea, units: model.project.planUnits))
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
