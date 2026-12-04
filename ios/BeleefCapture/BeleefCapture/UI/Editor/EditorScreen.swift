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
    /// The checks under the plan (AI, worth a look, yard, notes): one slim line until opened, so the plan is fully visible.
    @State private var checksOpen = false
    @State private var aiHidden = false
    @State private var yardHidden = false
    @State private var worthHidden = false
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
        case files, shareScan
        var id: String { rawValue }
    }

    init(project: Project, store: ProjectStore, goHome: (() -> Void)? = nil) {
        self.goHome = goHome
        // Built once; later renders keep the same model.
        _model = StateObject(wrappedValue: EditorModel(project: project, store: store))
    }

    /// The one-line summary of the checks, or empty when there is nothing to show.
    private var checkSummary: String {
        var parts: [String] = []
        if let check = model.project.aiCheck, !aiHidden {
            if ai.running.contains(model.project.id) {
                let pct = ai.progress[model.project.id].map { " \(Int(($0.fraction * 100).rounded()))%" } ?? ""
                parts.append("AI checking" + pct)
            } else if check.state == .checked {
                parts.append(check.fixes.isEmpty ? "Checked by AI" : "AI fixed \(check.fixes.count)")
            } else {
                parts.append("AI check")
            }
        }
        let worth = model.issues.count + model.meshChecks.count
        if worth > 0, !worthHidden { parts.append("\(worth) worth a look") }
        if model.project.openPlanNote != nil { parts.append("1 note") }
        if !model.tidied.isEmpty { parts.append("Tidied \(model.tidied.count)") }
        if yardShown, !yardHidden { parts.append("Yard") }
        if model.project.pendingSite != nil { parts.append("Site plan waiting") }
        if model.waitingPiece != nil { parts.append("A part to line up") }
        if !olderSeen, ScanPackage.isOlder(model.project.madeWithBuild), model.store.hasScan(model.project.id) { parts.append("Rebuild available") }
        return parts.joined(separator: " · ")
    }

    private var yardShown: Bool {
        YardBuilder.shared.status[model.project.id] != nil || YardText.waiting(model.project.site.yardPending) != nil
            || model.project.site.features.contains(where: { $0.check == true })
    }

    private func closeButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.muted)
                .frame(width: 24, height: 24)
                .background(Color.white, in: Circle())
                .overlay(Circle().stroke(Theme.line))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dismiss")
    }

    var body: some View {
        ZStack(alignment: .bottom) {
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
            // A tap on the plan folds the checks away.
            .simultaneousGesture(TapGesture().onEnded { if checksOpen { withAnimation(.easeInOut(duration: 0.2)) { checksOpen = false } } })
            .overlay(alignment: .topTrailing) { SavedTick(savedAt: model.savedAt).padding(.top, 6).padding(.trailing, 10) }

            // One stack under the plan. Whatever is being edited shows here, in place of the type bar,
            // so nothing ever opens on top of the drawing.
            VStack(spacing: 8) {
                if model.tool == .select, model.panel == nil, !checkSummary.isEmpty {
                    if checksOpen {
                        // A grabber: swipe down (or tap it) to fold the checks back to one line.
                        Capsule().fill(Theme.line).frame(width: 40, height: 5)
                            .frame(maxWidth: .infinity, minHeight: 18)
                            .contentShape(Rectangle())
                            .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { checksOpen = false } }
                            .gesture(DragGesture(minimumDistance: 8).onEnded { g in
                                if g.translation.height > 20 { withAnimation(.easeInOut(duration: 0.2)) { checksOpen = false } }
                            })
                            .accessibilityLabel("Hide checks")
                    } else {
                        // One slim line: tap or swipe up to see the checks.
                        Button { withAnimation(.easeInOut(duration: 0.2)) { checksOpen = true } } label: {
                            HStack(spacing: 8) {
                                Capsule().fill(Theme.line).frame(width: 24, height: 4)
                                Text(checkSummary).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.up").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(Color.white, in: Capsule())
                            .overlay(Capsule().stroke(Theme.line))
                        }
                        .buttonStyle(.plain)
                        .simultaneousGesture(DragGesture(minimumDistance: 8).onEnded { g in
                            if g.translation.height < -20 { withAnimation(.easeInOut(duration: 0.2)) { checksOpen = true } }
                        })
                    }
                }
                if checksOpen || model.tool != .select || model.panel != nil {
                    // A site plan chosen with no connection: said here, and one tap to line it up once there is one.
                    if let waiting = model.project.pendingSite {
                        Button {
                            sheet = waiting == "lot" ? .siteLot : .siteSatellite
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: net.state == .offline ? "wifi.slash" : "map")
                                Text(net.state == .offline ? "Site plan is waiting for internet" : "Site plan is ready to line up")
                                if net.state != .offline { Image(systemName: "chevron.right").font(.caption.weight(.semibold)) }
                            }
                            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(Color.white, in: Capsule())
                            .overlay(Capsule().stroke(Theme.line))
                        }
                        .buttonStyle(.plain)
                        .disabled(net.state == .offline)
                    }
                    if !model.tidied.isEmpty, model.tool == .select, model.panel == nil {
                        // Said once after the automatic tidy: one tap takes it all back.
                        TidiedRow(count: model.tidied.count, undo: {
                            model.tidied = []
                            model.undo()
                        }, dismiss: { model.tidied = [] })
                    }
                    if let check = model.project.aiCheck, model.tool == .select, model.panel == nil, !aiHidden {
                        // The AI check: always said, whether it is waiting, done, not set up or didn't finish.
                        AICheckRow(check: check, working: ai.running.contains(model.project.id), offline: net.state == .offline,
                                   offerUndo: model.aiOffer, open: model.showingAI,
                                   toggle: { model.showingAI.toggle() },
                                   undo: { model.aiOffer = false; model.undo() },
                                   again: { model.checkAIAgain() },
                                   progress: ai.progress[model.project.id])
                            .overlay(alignment: .topLeading) { closeButton { aiHidden = true }.offset(x: -10, y: -10) }
                    }
                    if !model.issues.isEmpty || !model.meshChecks.isEmpty, model.tool == .select, model.panel == nil, !worthHidden {
                        // What the quality check and the mesh found, under one small chip. Nothing opens
                        // until it is tapped; what the app worked out is already on the plan.
                        HStack {
                            PlanFixChip(issues: model.issues, open: model.showingFixes, extra: model.meshChecks.count) { model.showingFixes.toggle() }
                            Spacer(minLength: 0)
                            Button("Hide all") { worthHidden = true; model.showingFixes = false }
                                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                        }
                        if model.showingFixes, !model.meshChecks.isEmpty {
                            PlanChecksBox(rows: model.meshChecks, keep: { model.resolveCheck($0, keep: true) },
                                          remove: { model.resolveCheck($0, keep: false) })
                        }
                        if model.showingFixes, !model.issues.isEmpty {
                            PlanFixList(issues: model.issues, levelName: { id in
                                model.project.floors.count > 1 ? model.project.floors.first(where: { $0.id == id })?.name : nil
                            }, apply: { issue, fix in
                                model.apply(fix, to: issue, addAddress: { sheet = .details }, keepScanning: { addingRoom = true })
                            })
                        }
                    }
                    if model.tool == .select, model.panel == nil, !model.lassoing, model.area == nil, !yardHidden {
                        // What the walk outside found, or that it is still waiting to be read.
                        HStack(spacing: 4) {
                            YardRow(model: model) { sheet = .yard }
                            if yardShown { closeButton { yardHidden = true } }
                            Spacer(minLength: 0)
                        }
                    }
                    if let piece = model.waitingPiece, model.tool == .select, model.panel == nil {
                        // Part of the scan lost its place and couldn't be matched to the rest. It is never
                        // laid over the plan by guesswork: the user puts it where it belongs.
                        Button { liningUp = piece } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "square.on.square.dashed")
                                Text("Part of this scan needs lining up").fixedSize(horizontal: false, vertical: true)
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                            }
                            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(Color.white, in: Capsule())
                            .overlay(Capsule().stroke(Theme.line))
                        }
                        .buttonStyle(.plain)
                    }
                    if !olderSeen, model.tool == .select, model.panel == nil,
                       ScanPackage.isOlder(model.project.madeWithBuild), model.store.hasScan(model.project.id) {
                        OlderVersionLine(project: model.project,
                                         rebuild: { confirmRebuild = true },
                                         rebuildCopy: { olderSeen = true; model.rebuildAsCopy() })
                    }
                    if let note = model.project.openPlanNote, model.tool == .select, model.panel == nil {
                        // Said once after a scan split an open-plan space by itself.
                        HStack(alignment: .top, spacing: 8) {
                            Text(note).font(.footnote).foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Button { model.dismissOpenPlanNote() } label: {
                                Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                                    .frame(width: 28, height: 28)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Dismiss")
                        }
                        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line))
                    }
                }
                if model.tool != .select {
                    // Drawing a wall or a measurement.
                    HStack(spacing: 10) {
                        Text(model.tool.hint).font(.footnote).lineLimit(2)
                        Button("Done") { model.tool = .select }.font(.footnote.weight(.semibold))
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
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
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .padding(.top, 8)
            .frame(maxWidth: .infinity)
            // The size line and the type bar get their own strip, so they never sit on the drawing.
            .background {
                if model.tool == .select && model.panel == nil {
                    Theme.paper
                        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                        .ignoresSafeArea(edges: .bottom)
                }
            }
        }
        // Messages sit at the top of the plan, never over the bottom stack.
        .overlay(alignment: .top) {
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
        .animation(.easeInOut(duration: 0.2), value: model.toast)
        .safeAreaInset(edge: .top) {
            VStack(spacing: 0) {
                topBar
                templatePicker
            }
        }
        .background(Color.white)
        .connectionTag()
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

    /// 2D colour, 2D black & white, or the 3D model, right under the top bar.
    private var templatePicker: some View {
        HStack(spacing: 10) {
            Picker("Template", selection: Binding(get: { model.project.template }, set: { t in
                model.closePanel()
                model.editProject { $0.template = t }
            })) {
                ForEach(PlanTemplate.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if ProjectStore.hasVideo(model.project.id) {
                // The video filmed during the scan, to check which room is which.
                Button {
                    commandFocused = false
                    model.saveNow()
                    showScanVideo = true
                } label: {
                    Image(systemName: "video").font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 40, height: 32)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.line))
                }
                .accessibilityLabel("Scan video")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.white)
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button { model.saveNow(); dismiss() } label: {
                Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)).frame(width: 40, height: 40)
            }
            .accessibilityLabel("Homes")

            Menu {
                ForEach(Array(model.project.floors.enumerated()), id: \.element.id) { i, f in
                    Button { model.floorIndex = i } label: {
                        // With more than one building, each level says which building it is in.
                        let title = model.project.levelTitle(f)
                        if i == model.floorIndex { Label(title, systemImage: "checkmark") } else { Text(title) }
                    }
                }
                Section("This level") {
                if let building = model.floor.building {
                    Menu("This building is a…") {
                        ForEach(BuildingNames.choices.filter { $0 != "Other" }, id: \.self) { name in
                            Button(name) { model.editProject { $0.renameBuilding(building, to: name) } }
                        }
                    }
                }
                Button("Rename this level", systemImage: "pencil") { floorName = model.floor.name; renamingFloor = true }
                if model.project.floors.count > 1 {
                    if model.floorIndex > 0 {
                        Button("Move this level down", systemImage: "arrow.down") { model.moveFloor(by: -1) }
                    }
                    if model.floorIndex < model.project.floors.count - 1 {
                        Button("Move this level up", systemImage: "arrow.up") { model.moveFloor(by: 1) }
                    }
                    Menu("Combine with…") {
                        ForEach(Array(model.project.floors.enumerated()), id: \.element.id) { i, f in
                            if i != model.floorIndex {
                                Button(model.project.levelTitle(f)) { model.mergeFloor(into: i) }
                            }
                        }
                    }
                }
                Button("Add a level", systemImage: "plus") { model.addFloor() }
                // An apartment's storage cage or car space: its own block, never in the internal size.
                Menu("Add area on another level") {
                    Button("Storage cage") { model.addSeparateArea("Storage", width: 2.0, depth: 1.5) }
                    Button("Car space") { model.addSeparateArea("Car Space", width: 2.5, depth: 5.4) }
                }
                if model.project.floors.count > 1 {
                    Button("Delete this level", systemImage: "trash", role: .destructive) { confirmDeleteFloor = true }
                }
                }
                Section("Plan") {
                Button("Address", systemImage: "textformat") { sheet = .details }
                Toggle(isOn: Binding(get: { model.project.showFixtures }, set: { v in model.setShow(fixtures: v) })) {
                    Label("Fixtures", systemImage: "toilet")
                }
                Toggle(isOn: Binding(get: { model.project.showFurniture }, set: { v in model.setShow(furniture: v) })) {
                    Label("Furniture", systemImage: "bed.double")
                }
                Button("Fit plan to screen", systemImage: "arrow.up.left.and.arrow.down.right") { model.fitRequest += 1 }
                Button("Straighten all walls", systemImage: "square.dashed") { model.straightenAll() }
                Button("Straighten all fixtures", systemImage: "rectangle.3.group") { model.straightenFixtures() }
                Picker(selection: Binding(get: { model.project.property }, set: { model.setProperty($0) })) {
                    ForEach(PropertyType.allCases) { Text($0.title).tag($0) }
                } label: {
                    Label("Property type", systemImage: "building.2")
                }
                .pickerStyle(.menu)
                }
                Section("Scan") {
                if Device.canScan {
                    // A missed room is added to this plan; nothing is scanned again.
                    Button("Scan another room", systemImage: "viewfinder") {
                        model.saveNow()
                        if CameraAccess.isOff {
                            model.show("The camera is turned off for this app. Turn on Camera in Settings, then try again.")
                        } else {
                            addingRoom = true
                        }
                    }
                    // A granny flat or studio scanned later: placed beside the house, with its own plan.
                    Button("Add building", systemImage: "house.lodge") {
                        model.saveNow()
                        if CameraAccess.isOff {
                            model.show("The camera is turned off for this app. Turn on Camera in Settings, then try again.")
                        } else {
                            addingBuilding = true
                        }
                    }
                }
                Button("Rebuild plan", systemImage: "arrow.clockwise") {
                    if model.store.hasScan(model.project.id) { confirmRebuild = true } else { noScanAlert = true }
                }
                }
                Section("Files") {
                Button("Export files", systemImage: "square.and.arrow.up") {
                    model.saveNow()
                    sheet = .files
                }
                if model.store.hasScan(model.project.id) {
                    Button("Share scan file", systemImage: "square.and.arrow.up.on.square") { sheet = .shareScan }
                    Button("Report a problem with this scan", systemImage: "exclamationmark.bubble") {
                        model.saveNow()
                        sheet = .problem
                    }
                }
                }
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.project.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 3) {
                        Text(model.floor.name)
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                    }
                    .font(.footnote).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(Theme.ink)

            Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 36, height: 40) }
                .disabled(!model.canUndo).accessibilityLabel("Undo")
            Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward").frame(width: 36, height: 40) }
                .disabled(!model.canRedo).accessibilityLabel("Redo")

            Button {
                commandFocused = false
                model.toggleMore()
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 20)).frame(width: 40, height: 40)
            }
            .accessibilityLabel("More")

            Button { openExport() } label: {
                Text("Next").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).frame(height: 34)
                    .background(Theme.ink, in: Capsule())
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .foregroundStyle(Theme.ink)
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
