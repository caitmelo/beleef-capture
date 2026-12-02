import SwiftUI

struct EditorScreen: View {
    let projectID: UUID
    @EnvironmentObject private var store: ProjectStore

    var body: some View {
        if let project = store.project(projectID) {
            EditorContent(project: project, store: store)
        } else {
            ContentUnavailableView("This home was removed", systemImage: "house")
        }
    }
}

private struct EditorContent: View {
    @StateObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: Sheet?
    @State private var confirmRebuild = false
    @State private var confirmDeleteFloor = false
    @State private var renamingFloor = false
    @State private var floorName = ""
    @State private var command = ""
    @FocusState private var commandFocused: Bool

    enum Sheet: String, Identifiable {
        case details, site, siteSatellite, sitePhoto, model3D, export, icons
        var id: String { rawValue }
    }

    init(project: Project, store: ProjectStore) {
        // Built once; later renders keep the same model.
        _model = StateObject(wrappedValue: EditorModel(project: project, store: store))
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if model.project.template == .iso3D {
                    // The 3D template is a real model you can turn, not a tilted drawing.
                    Editor3DView(floor: model.floor, options: .cutaway(model.project))
                } else {
                    PlanCanvas(model: model)
                }
            }
            .ignoresSafeArea(edges: .bottom)
            .overlay(alignment: .topLeading) { menuAnchors }

            // One stack at the bottom, so its pieces can never sit on top of each other:
            // hint or suggestions, then the internal size, then the type bar.
            VStack(spacing: 8) {
                if model.tool != .select {
                    // Drawing a wall or a measurement, from the More menu.
                    HStack(spacing: 10) {
                        Text(model.tool.hint).font(.footnote).lineLimit(2)
                        Button("Done") { model.tool = .select }.font(.footnote.weight(.semibold))
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                } else if commandFocused && command.isEmpty {
                    SuggestionChips(text: $command)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity)
                } else if !model.hasEdited && !commandFocused {
                    // How-to, until the first change.
                    Text("Tap anything to edit it, or type below")
                        .font(.footnote)
                        .lineLimit(1)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Theme.paper, in: Capsule())
                        .overlay(Capsule().stroke(Theme.line))
                }
                if model.project.showInternalSize {
                    Text(model.project.internalSizeText)
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.trailing, 6)
                        .accessibilityLabel(model.project.internalSizeText)
                }
                CommandBar(model: model, text: $command, focused: $commandFocused)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .animation(.easeInOut(duration: 0.15), value: commandFocused && command.isEmpty)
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
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $sheet) { which in
            switch which {
            case .details: DetailsSheet(model: model)
            case .site: SitePlanScreen(model: model)
            case .siteSatellite: SitePlanScreen(model: model, initial: .satellite)
            case .sitePhoto: SitePlanScreen(model: model, initial: .photo)
            case .model3D: ModelScreen(model: model)
            case .export: ExportScreen(model: model)
            case .icons:
                IconPicker { symbol in
                    if let p = model.addPoint, let anchor = model.popoverAnchor {
                        model.add(.fixture(symbol), at: p, anchor: anchor)
                    }
                }
            }
        }
        .confirmationDialog("Rebuild from the scan?", isPresented: $confirmRebuild, titleVisibility: .visible) {
            Button("Rebuild plan", role: .destructive) { model.rebuildFromScan() }
        } message: {
            Text("Your edits to walls, rooms, fixtures and text are replaced with a fresh plan from the original scan. You can undo this.")
        }
        .confirmationDialog("Delete \(model.floor.name)?", isPresented: $confirmDeleteFloor, titleVisibility: .visible) {
            Button("Delete level", role: .destructive) { model.deleteFloor() }
        }
        .alert("Rename level", isPresented: $renamingFloor) {
            TextField("Name", text: $floorName)
            Button("Save") {
                let name = floorName
                model.edit { $0.name = name }
            }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: model.request) { _, request in
            guard let request else { return }
            model.request = nil
            switch request {
            case .export: sheet = .export
            case .site: sheet = .site
            case .siteSatellite: sheet = .siteSatellite
            case .sitePhoto: sheet = .sitePhoto
            case .model3D: sheet = .model3D
            }
        }
        .onDisappear { model.saveNow() }
    }

    /// Invisible points the edit menus hang from, placed where you tapped.
    @ViewBuilder private var menuAnchors: some View {
        let at = model.popoverAnchor ?? .zero
        Color.clear
            .frame(width: 2, height: 2)
            .popover(isPresented: Binding(get: { model.showPopover }, set: { if !$0 { model.closePopover() } }),
                     attachmentAnchor: .point(.center), arrowEdge: .top) {
                EditPopover(model: model)
                    .presentationCompactAdaptation(.popover)
            }
            .position(x: at.x, y: at.y)
        Color.clear
            .frame(width: 2, height: 2)
            .popover(isPresented: $model.showAddMenu, attachmentAnchor: .point(.center), arrowEdge: .top) {
                AddMenu(model: model, anchor: at) {
                    model.showAddMenu = false
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        sheet = .icons
                    }
                }
                .presentationCompactAdaptation(.popover)
            }
            .position(x: at.x, y: at.y)
    }

    private var scanFiles: [URL] {
        [ProjectStore.scanURL(model.project.id), ProjectStore.modelURL(model.project.id)]
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// 2D colour, 2D black & white, or the 3D model, right under the top bar.
    private var templatePicker: some View {
        Picker("Template", selection: Binding(get: { model.project.template }, set: { t in
            model.closePopover()
            model.editProject { $0.template = t }
        })) {
            ForEach(PlanTemplate.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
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
                        if i == model.floorIndex { Label(f.name, systemImage: "checkmark") } else { Text(f.name) }
                    }
                }
                Divider()
                Button("Rename this level", systemImage: "pencil") { floorName = model.floor.name; renamingFloor = true }
                Button("Add a level", systemImage: "plus") { model.addFloor() }
                if model.project.floors.count > 1 {
                    Button("Delete this level", systemImage: "trash", role: .destructive) { confirmDeleteFloor = true }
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

            Menu {
                Button("Draw a wall", systemImage: "line.diagonal") { model.closePopover(); model.tool = .wall }
                Button("Measure", systemImage: "ruler") { model.closePopover(); model.tool = .measure }
                Button("Site plan", systemImage: "map") { sheet = .site }
                Button("3D and walk-through", systemImage: "cube") { sheet = .model3D }
                Button("Export", systemImage: "square.and.arrow.up") { sheet = .export }
                Divider()
                Button(model.project.showInternalSize ? "Hide internal size" : "Show internal size", systemImage: "square.dashed") {
                    model.editProject { $0.showInternalSize.toggle() }
                }
                Button("Reset label positions", systemImage: "arrow.uturn.backward.square") { model.resetLabelPositions() }
                Divider()
                Button("Address and branding", systemImage: "textformat") { sheet = .details }
                Toggle(isOn: Binding(get: { model.project.showFixtures }, set: { v in model.editProject { $0.showFixtures = v } })) {
                    Label("Fixtures", systemImage: "toilet")
                }
                Toggle(isOn: Binding(get: { model.project.showFurniture }, set: { v in model.editProject { $0.showFurniture = v } })) {
                    Label("Furniture", systemImage: "bed.double")
                }
                Divider()
                Button("Fit plan to screen", systemImage: "arrow.up.left.and.arrow.down.right") { model.fitRequest += 1 }
                if model.store.hasScan(model.project.id) {
                    ShareLink(items: scanFiles) { Label("Share scan file", systemImage: "square.and.arrow.up.on.square") }
                }
                if model.store.hasScan(model.project.id) {
                    Button("Rebuild from scan", systemImage: "arrow.clockwise") { confirmRebuild = true }
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 20)).frame(width: 40, height: 40)
            }
            .accessibilityLabel("More")

            Button { sheet = .export } label: {
                Text("Export").font(.system(size: 15, weight: .semibold))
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
                        Button {
                            pick(item.symbol)
                            dismiss()
                        } label: {
                            VStack(spacing: 6) {
                                Canvas { ctx, size in
                                    ctx.withCGContext { cg in
                                        let aspect = item.width / item.depth
                                        var w = size.width * 0.7, h = w / aspect
                                        if h > size.height * 0.7 { h = size.height * 0.7; w = h * aspect }
                                        let r = CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
                                        UIGraphicsPushContext(cg)
                                        FixtureDrawing.draw(item.symbol, in: r, ctx: cg, color: .black, lineWidth: 1.2)
                                        UIGraphicsPopContext()
                                    }
                                }
                                .frame(height: 56)
                                Text(item.title).font(.footnote).foregroundStyle(Theme.ink)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity)
                            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
                        LabeledContent("Internal area", value: MeasureFormat.area(model.project.internalArea))
                        LabeledContent("External area", value: MeasureFormat.area(model.project.externalArea))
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
