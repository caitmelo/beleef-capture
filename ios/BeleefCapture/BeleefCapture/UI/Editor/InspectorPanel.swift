import SwiftUI

/// Bottom panel for whatever is selected.
struct InspectorPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.selection {
            case .wall(let id): WallInspector(model: model, id: id)
            case .vertex: VertexInspector(model: model)
            case .opening(let id): OpeningInspector(model: model, id: id)
            case .room(let id): RoomInspector(model: model, id: id)
            case .icon(let id): IconInspector(model: model, id: id)
            case .label(let id): LabelInspector(model: model, id: id)
            case .dimension(let id): DimensionInspector(model: model, id: id)
            case .none: EmptyView()
            }
        }
        .padding(16)
        .frame(maxWidth: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.1), radius: 16, y: 6)
    }
}

private struct PanelHeader: View {
    var title: String
    var detail: String?
    var model: EditorModel

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 17, weight: .semibold))
                if let detail { Text(detail).font(.footnote).foregroundStyle(Theme.muted) }
            }
            Spacer()
            Button(role: .destructive) { model.deleteSelection() } label: {
                Image(systemName: "trash").frame(width: 36, height: 36)
            }
            .accessibilityLabel("Delete")
            Button { model.selection = nil } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold))
                    .frame(width: 30, height: 30)
                    .background(Color.black.opacity(0.06), in: Circle())
            }
            .accessibilityLabel("Close")
        }
        .foregroundStyle(Theme.ink)
    }
}

// MARK: Wall

private struct WallInspector: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    @State private var length = 0.0
    @State private var keep: StretchAnchor = .keepStart
    @State private var showCalibrate = false
    @State private var trueLength = 0.0

    var body: some View {
        if let wall = model.floor.wall(id) {
            let current = model.floor.length(of: wall)
            VStack(alignment: .leading, spacing: 12) {
                PanelHeader(title: "Wall", detail: "Scanned to the wall surface", model: model)
                HStack(spacing: 10) {
                    MetresField(title: "Length", value: $length) {
                        guard abs(length - current) > 0.0005 else { return }
                        let l = length, k = keep
                        model.edit { $0.setLength(ofWall: id, to: l, keep: k) }
                    }
                    Picker("Move", selection: $keep) {
                        Image(systemName: "arrow.right.to.line").tag(StretchAnchor.keepStart)
                        Image(systemName: "arrow.left.to.line").tag(StretchAnchor.keepEnd)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 110)
                }
                Text("Typing a length moves the far end of the wall, and everything beyond it, so corners stay square.")
                    .font(.caption).foregroundStyle(Theme.muted)
                HStack {
                    Stepper(value: Binding(get: { wall.thickness * 1000 }, set: { v in
                        model.edit { f in if let i = f.walls.firstIndex(where: { $0.id == id }) { f.walls[i].thickness = v / 1000 } }
                    }), in: 50...400, step: 10) {
                        Text("Thickness \(Int((wall.thickness * 1000).rounded())) mm").font(.subheadline)
                    }
                }
                HStack(spacing: 10) {
                    Button {
                        trueLength = current
                        showCalibrate = true
                    } label: {
                        Label("Calibrate plan", systemImage: "ruler").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        guard case let (a, b)? = model.floor.ends(of: wall) else { return }
                        var newVertex: UUID?
                        model.edit { newVertex = $0.splitWall(id, at: (a + b) / 2) }
                        if let newVertex { model.selection = .vertex(newVertex) }
                    } label: {
                        Label("Split", systemImage: "scissors").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .onAppear { length = current }
            .onChange(of: current) { _, v in length = v }
            .sheet(isPresented: $showCalibrate) {
                CalibrateSheet(scanned: current, trueLength: $trueLength) {
                    model.calibrate(wall: id, to: trueLength)
                }
            }
        }
    }
}

private struct CalibrateSheet: View {
    var scanned: Double
    @Binding var trueLength: Double
    var apply: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Scanned", value: MeasureFormat.metres(scanned, decimals: 3))
                    MetresField(title: "Measured", value: $trueLength)
                } footer: {
                    Text("Measure this wall with a laser or tape and enter it here. Every wall, room and area in the home is scaled by the same amount, so one good measurement corrects them all.")
                }
                if scanned > 0 {
                    LabeledContent("Change", value: String(format: "%+.2f%%", (trueLength / scanned - 1) * 100))
                }
            }
            .navigationTitle("Calibrate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply") { apply(); dismiss() }.bold() }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: Corner

private struct VertexInspector: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeader(title: "Corner", detail: "Drag to move. It lines up with the corners it joins.", model: model)
            Text("Deleting a corner removes the walls that meet at it.").font(.caption).foregroundStyle(Theme.muted)
        }
    }
}

// MARK: Door / window

private struct OpeningInspector: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    @State private var width = 0.0
    @State private var offset = 0.0

    var body: some View {
        if let o = model.floor.openings.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 12) {
                PanelHeader(title: o.kind.title, detail: "Drag along the wall to move", model: model)
                Picker("Type", selection: Binding(get: { o.kind }, set: { k in update { $0.kind = k } })) {
                    ForEach(OpeningKind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Width").font(.caption).foregroundStyle(Theme.muted)
                        MetresField(title: "Width", value: $width) { let w = width; update { $0.width = w } }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("From wall start").font(.caption).foregroundStyle(Theme.muted)
                        MetresField(title: "Offset", value: $offset) {
                            let c = offset + o.width / 2
                            update { $0.offset = c }
                        }
                    }
                }
                if o.kind == .door || o.kind == .doubleDoor {
                    HStack(spacing: 10) {
                        Button { update { $0.flipSide.toggle() } } label: {
                            Label("Swing side", systemImage: "arrow.up.and.down").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        if o.kind == .door {
                            Button { update { $0.hingeAtEnd.toggle() } } label: {
                                Label("Hinge", systemImage: "arrow.left.and.right").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
            .onAppear { sync(o) }
            .onChange(of: o) { _, v in sync(v) }
        }
    }

    private func sync(_ o: Opening) {
        width = o.width
        offset = o.offset - o.width / 2
    }

    private func update(_ change: @escaping (inout Opening) -> Void) {
        model.edit { f in
            guard let i = f.openings.firstIndex(where: { $0.id == id }) else { return }
            change(&f.openings[i])
            // Keep it on its wall.
            if let w = f.wall(f.openings[i].wallID) {
                let len = f.length(of: w)
                f.openings[i].width = min(max(0.2, f.openings[i].width), len)
                let half = f.openings[i].width / 2
                f.openings[i].offset = min(max(f.openings[i].offset, half), len - half)
            }
        }
    }
}

// MARK: Room

private struct RoomInspector: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    @State private var name = ""

    var body: some View {
        if let room = model.floor.rooms.first(where: { $0.id == id }) {
            let area = model.floor.area(of: room)
            let size = model.floor.size(of: room)
            VStack(alignment: .leading, spacing: 12) {
                PanelHeader(title: "Room", detail: detail(area: area, size: size), model: model)
                HStack(spacing: 10) {
                    TextField("Name", text: $name)
                        .font(.system(size: 18, weight: .semibold))
                        .padding(.horizontal, 14).frame(height: 46)
                        .background(Theme.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .onSubmit(commitName)
                    Menu {
                        ForEach(RoomKind.allCases) { kind in
                            Button(kind.title) {
                                model.edit { f in
                                    guard let i = f.rooms.firstIndex(where: { $0.id == id }) else { return }
                                    f.rooms[i].kind = kind
                                    if PlanNames.isAutomatic(f.rooms[i].name) { f.rooms[i].name = "" }
                                    f.rooms[i].showSize = kind.showsSizeByDefault
                                    f.renumberRooms()
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(room.kind.title)
                            Image(systemName: "chevron.up.chevron.down").font(.caption)
                        }
                        .padding(.horizontal, 12).frame(height: 46)
                        .background(Theme.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                Toggle("Show size on plan", isOn: Binding(get: { room.showSize }, set: { v in
                    model.edit { f in if let i = f.rooms.firstIndex(where: { $0.id == id }) { f.rooms[i].showSize = v } }
                }))
                .font(.subheadline)
                Text("Deleting a room removes its name and colour. The walls stay.").font(.caption).foregroundStyle(Theme.muted)
            }
            .onAppear { name = room.name }
            .onChange(of: room.name) { _, v in name = v }
            .onDisappear(perform: commitName)
        }
    }

    private func detail(area: Double, size: (length: Double, width: Double)?) -> String {
        var s = MeasureFormat.area(area)
        if let size { s += String(format: " · %.2f × %.2f m", size.length, size.width) }
        return s
    }

    private func commitName() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard let room = model.floor.rooms.first(where: { $0.id == id }), room.name != n else { return }
        model.edit { f in if let i = f.rooms.firstIndex(where: { $0.id == id }) { f.rooms[i].name = n } }
    }
}

// MARK: Fixture

private struct IconInspector: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    @State private var width = 0.0
    @State private var depth = 0.0

    var body: some View {
        if let icon = model.floor.icons.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 12) {
                PanelHeader(title: FixtureSymbols.item(icon.symbol)?.title ?? "Fixture", detail: "Drag to move", model: model)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Width").font(.caption).foregroundStyle(Theme.muted)
                        MetresField(title: "Width", value: $width) { let w = width; update { $0.width = w } }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Depth").font(.caption).foregroundStyle(Theme.muted)
                        MetresField(title: "Depth", value: $depth) { let d = depth; update { $0.depth = d } }
                    }
                }
                HStack(spacing: 10) {
                    Button { update { $0.rotation -= .pi / 2 } } label: {
                        Label("Rotate left", systemImage: "rotate.left").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button { update { $0.rotation += .pi / 2 } } label: {
                        Label("Rotate right", systemImage: "rotate.right").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        var copy = icon
                        copy.id = UUID()
                        copy.position = icon.position + Point2(0.3, 0.3)
                        model.edit { $0.icons.append(copy) }
                        model.selection = .icon(copy.id)
                    } label: {
                        Image(systemName: "plus.square.on.square").frame(width: 36)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Duplicate")
                }
            }
            .onAppear { width = icon.width; depth = icon.depth }
            .onChange(of: icon) { _, v in width = v.width; depth = v.depth }
        }
    }

    private func update(_ change: @escaping (inout PlacedIcon) -> Void) {
        model.edit { f in if let i = f.icons.firstIndex(where: { $0.id == id }) { change(&f.icons[i]) } }
    }
}

// MARK: Text

private struct LabelInspector: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        if let label = model.floor.labels.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 12) {
                PanelHeader(title: "Text", detail: "Drag to move", model: model)
                TextField("Text", text: $text)
                    .font(.system(size: 18, weight: .semibold))
                    .padding(.horizontal, 14).frame(height: 46)
                    .background(Theme.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .focused($focused)
                    .onSubmit(commit)
                HStack {
                    Text("Size").font(.subheadline)
                    Slider(value: Binding(get: { label.size }, set: { v in
                        model.dragEdit { f in if let i = f.labels.firstIndex(where: { $0.id == id }) { f.labels[i].size = v } }
                    }), in: 0.12...0.8, onEditingChanged: { editing in editing ? model.beginDrag() : model.endDrag() })
                    Button { update { $0.rotation = $0.rotation == 0 ? -.pi / 2 : 0 } } label: {
                        Image(systemName: "rotate.left").frame(width: 36)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Turn sideways")
                }
            }
            .onAppear {
                text = label.text
                if label.text == "Label" { focused = true }
            }
            .onChange(of: focused) { _, f in if !f { commit() } }
            .onDisappear(perform: commit)
        }
    }

    private func commit() {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, model.floor.labels.first(where: { $0.id == id })?.text != t else { return }
        update { $0.text = t }
    }

    private func update(_ change: @escaping (inout TextLabel) -> Void) {
        model.edit { f in if let i = f.labels.firstIndex(where: { $0.id == id }) { change(&f.labels[i]) } }
    }
}

// MARK: Measurement

private struct DimensionInspector: View {
    @ObservedObject var model: EditorModel
    let id: UUID

    var body: some View {
        if let dim = model.floor.dimensions.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 12) {
                PanelHeader(title: "Measurement", detail: MeasureFormat.metres(dim.length, decimals: 3), model: model)
                HStack {
                    Text("Offset").font(.subheadline)
                    Slider(value: Binding(get: { dim.offset }, set: { v in
                        model.dragEdit { f in if let i = f.dimensions.firstIndex(where: { $0.id == id }) { f.dimensions[i].offset = v } }
                    }), in: -1.5...1.5, onEditingChanged: { editing in editing ? model.beginDrag() : model.endDrag() })
                }
                Text("Measured straight between the two points you picked. Delete it and draw again to change the ends.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
        }
    }
}
