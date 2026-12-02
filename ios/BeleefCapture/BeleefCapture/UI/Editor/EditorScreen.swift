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

    enum Sheet: String, Identifiable {
        case details, site, model3D, export, icons
        var id: String { rawValue }
    }

    init(project: Project, store: ProjectStore) {
        // Built once; later renders keep the same model.
        _model = StateObject(wrappedValue: EditorModel(project: project, store: store))
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            PlanCanvas(model: model)
                .ignoresSafeArea(edges: .bottom)

            VStack(spacing: 10) {
                if let toast = model.toast {
                    Text(toast)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Theme.ink.opacity(0.9), in: Capsule())
                        .transition(.opacity)
                } else if model.tool != .select {
                    Text(model.tool.hint)
                        .font(.footnote)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(.regularMaterial, in: Capsule())
                }
                if model.selection != nil {
                    InspectorPanel(model: model)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                ToolBar(model: model, open: { sheet = $0 })
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .animation(.snappy(duration: 0.25), value: model.selection)
            .animation(.easeInOut(duration: 0.2), value: model.toast)
        }
        .safeAreaInset(edge: .top) { topBar }
        .background(Color.white)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $sheet) { which in
            switch which {
            case .details: DetailsSheet(model: model)
            case .site: SitePlanScreen(model: model)
            case .model3D: ModelScreen(model: model)
            case .export: ExportScreen(model: model)
            case .icons: IconPicker(model: model)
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
        .onDisappear { model.saveNow() }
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
                Button("Site plan", systemImage: "map") { sheet = .site }
                Button("3D and walk-through", systemImage: "cube") { sheet = .model3D }
                Button("Export", systemImage: "square.and.arrow.up") { sheet = .export }
                Divider()
                Button("Address and branding", systemImage: "textformat") { sheet = .details }
                Button("Fit plan to screen", systemImage: "arrow.up.left.and.arrow.down.right") { model.fitRequest += 1 }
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

private struct ToolBar: View {
    @ObservedObject var model: EditorModel
    var open: (EditorContent.Sheet) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(EditorTool.allCases) { tool in
                        Button {
                            if tool == .icon { open(.icons) } else { model.tool = tool }
                        } label: {
                            VStack(spacing: 3) {
                                Image(systemName: tool.symbol).font(.system(size: 18, weight: .medium)).frame(height: 22)
                                Text(tool.title).font(.system(size: 11, weight: .medium))
                            }
                            .frame(width: 62, height: 54)
                            .foregroundStyle(model.tool == tool ? Color.white : Theme.ink)
                            .background(model.tool == tool ? Theme.ink : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .accessibilityLabel(tool.title)
                    }
                }
                .padding(5)
            }
            HStack(spacing: 4) {
                quick("map", "Site") { open(.site) }
                quick("cube", "3D") { open(.model3D) }
            }
            .padding(.trailing, 6)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
    }

    private func quick(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 18, weight: .medium)).frame(height: 22)
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .frame(width: 50, height: 54)
            .foregroundStyle(Theme.accent)
        }
    }
}

/// Fixture picker for the Fixture tool.
private struct IconPicker: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    private let columns = [GridItem(.adaptive(minimum: 84), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(FixtureSymbols.library) { item in
                        Button {
                            model.pendingIcon = item.symbol
                            model.tool = .icon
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
            .navigationTitle("Add a fixture")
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
