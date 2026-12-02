import SwiftUI

/// The small menu that opens where you tap, like Apple's own editors.
struct EditPopover: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        Group {
            switch model.selection {
            case .room(let id): RoomMenu(model: model, id: id)
            case .wall(let id): WallMenu(model: model, id: id)
            case .opening(let id): OpeningMenu(model: model, id: id)
            case .icon(let id): IconMenu(model: model, id: id)
            case .label(let id): LabelMenu(model: model, id: id)
            case .dimension(let id): DimensionMenu(model: model, id: id)
            case .vertex: VertexMenu(model: model)
            case .none: EmptyView()
            }
        }
        .frame(width: 300)
        .foregroundStyle(Theme.ink)
        .tint(Theme.ink)
    }
}

// MARK: Pieces

private struct MenuHeader: View {
    var title: String
    var detail: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 17, weight: .semibold))
            if let detail { Text(detail).font(.footnote).foregroundStyle(Theme.muted) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A row of square icon buttons, like the iOS edit menu.
private struct ActionRow: View {
    var actions: [(String, String, Bool, () -> Void)]   // symbol, title, destructive, action
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(actions.enumerated()), id: \.offset) { _, a in
                Button(action: a.3) {
                    VStack(spacing: 4) {
                        Image(systemName: a.0).font(.system(size: 17, weight: .medium)).frame(height: 20)
                        Text(a.1).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .foregroundStyle(a.2 ? Color.red : Theme.ink)
                    .background(Theme.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: Room

private struct RoomMenu: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    @State private var text = ""
    /// The name when the menu opened. The list filters only once you type something else.
    @State private var original = ""
    @State private var width = 0.0
    @State private var depth = 0.0
    @FocusState private var typing: Bool

    var body: some View {
        if let room = model.floor.rooms.first(where: { $0.id == id }) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                    TextField("Name or type your own", text: $text)
                        .focused($typing)
                        .submitLabel(.done)
                        .onSubmit { use(text) }
                        // Starts with the current name, all selected, so typing replaces it.
                        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
                            guard let field = note.object as? UITextField else { return }
                            DispatchQueue.main.async { field.selectAll(nil) }
                        }
                    if !text.isEmpty {
                        Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted) }
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(Theme.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 12)
                .padding(.top, 12)

                // Width and depth, measured inside the room.
                HStack(alignment: .bottom, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Width (m)").font(.caption).foregroundStyle(Theme.muted)
                        MetresField(title: "Width", value: $width, live: true, compact: true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Depth (m)").font(.caption).foregroundStyle(Theme.muted)
                        MetresField(title: "Depth", value: $depth, live: true, compact: true)
                    }
                    Button("Set") {
                        hideKeyboard()
                        model.setRoomSize(id, width: width, depth: depth)
                        if let e = model.roomExtent(id) { width = e.width; depth = e.depth }
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 42)
                    .background(Theme.ink, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .padding(12)

                Divider()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        let custom = text.trimmingCharacters(in: .whitespaces)
                        if !custom.isEmpty, text != original, !matches.contains(where: { $0.name.lowercased() == custom.lowercased() }) {
                            row("Use “\(custom)”", checked: false) { use(custom) }
                        }
                        ForEach(matches.map { $0.name }, id: \.self) { name in
                            row(name, checked: room.name == name) { use(name) }
                        }
                    }
                }
                .frame(height: 200)

                Divider()
                VStack(spacing: 10) {
                    Toggle("Show size", isOn: Binding(get: { room.showSize }, set: { v in
                        model.edit { f in if let i = f.rooms.firstIndex(where: { $0.id == id }) { f.rooms[i].showSize = v } }
                    }))
                    .font(.subheadline)
                    HStack {
                        Text(sizeText(room)).font(.footnote).foregroundStyle(Theme.muted)
                        Spacer()
                        Button("Remove name", role: .destructive) { model.deleteSelection() }.font(.subheadline)
                    }
                }
                .padding(12)
            }
            .onAppear {
                text = room.name
                original = room.name
                if let e = model.roomExtent(id) { width = e.width; depth = e.depth }
            }
        }
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private var matches: [(name: String, kind: RoomKind)] {
        let q = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty, text != original else { return PlanNames.common }
        return PlanNames.common.filter { $0.name.lowercased().contains(q) }
    }

    private func row(_ title: String, checked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(.system(size: 16))
                Spacer()
                if checked { Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)) }
            }
            .padding(.horizontal, 16)
            .frame(height: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sizeText(_ room: Room) -> String {
        var s = MeasureFormat.area(model.floor.area(of: room))
        if let size = model.floor.size(of: room) { s = PlanText.size(size.length, size.width) + " · " + s }
        return s
    }

    private func use(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        model.edit { f in
            guard let i = f.rooms.firstIndex(where: { $0.id == id }) else { return }
            f.rooms[i].name = n
            if let kind = PlanNames.kind(forName: n) {
                f.rooms[i].kind = kind
                f.rooms[i].showSize = kind.showsSizeByDefault
            }
        }
        model.closePopover()
    }
}

// MARK: Wall

private struct WallMenu: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    @State private var length = 0.0
    @State private var keep: StretchAnchor = .keepStart
    @State private var calibrating = false
    @State private var trueLength = 0.0

    var body: some View {
        if let wall = model.floor.wall(id), case let (a, b)? = model.floor.ends(of: wall) {
            let current = a.distance(to: b)
            VStack(alignment: .leading, spacing: 12) {
                MenuHeader(title: "Wall", detail: "Measured to the wall surface")
                MetresField(title: "Length", value: $length, autofocus: true) { apply(current) }
                Picker("Moves", selection: $keep) {
                    Text(direction(from: a, to: b)).tag(StretchAnchor.keepStart)
                    Text(direction(from: b, to: a)).tag(StretchAnchor.keepEnd)
                }
                .pickerStyle(.segmented)
                Text("The end that moves takes everything past it along, so corners stay square.")
                    .font(.caption).foregroundStyle(Theme.muted)
                ActionRow(actions: [
                    ("ruler", "Calibrate", false, { trueLength = current; calibrating = true }),
                    ("scissors", "Split", false, {
                        var v: UUID?
                        model.edit { v = $0.splitWall(id, at: (a + b) / 2) }
                        if v != nil { model.closePopover() }
                    }),
                    ("trash", "Delete", true, { model.deleteSelection() }),
                ])
            }
            .padding(14)
            .onAppear { length = current }
            .sheet(isPresented: $calibrating) {
                CalibrateSheet(scanned: current, trueLength: $trueLength) {
                    model.calibrate(wall: id, to: trueLength)
                }
            }
        }
    }

    /// Which way the moving end goes, in words that match the screen.
    private func direction(from fixed: Point2, to moving: Point2) -> String {
        let d = moving - fixed
        if abs(d.x) >= abs(d.y) { return d.x >= 0 ? "Grow right →" : "← Grow left" }
        return d.y >= 0 ? "Grow down ↓" : "↑ Grow up"
    }

    private func apply(_ current: Double) {
        guard abs(length - current) > 0.0005 else { return }
        let l = length, k = keep
        model.edit { $0.setLength(ofWall: id, to: l, keep: k) }
    }
}

struct CalibrateSheet: View {
    var scanned: Double
    @Binding var trueLength: Double
    var apply: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Scanned", value: MeasureFormat.metres(scanned, decimals: 3))
                    MetresField(title: "Measured", value: $trueLength, autofocus: true)
                } footer: {
                    Text("Measure this wall with a laser or tape. Every wall, room and area in the home is scaled by the same amount, so one good measurement corrects them all.")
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

// MARK: Door / window

private struct OpeningMenu: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    @State private var width = 0.0

    var body: some View {
        if let o = model.floor.openings.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 12) {
                MenuHeader(title: o.kind.title, detail: "Drag along the wall to move it")
                Picker("Type", selection: Binding(get: { o.kind }, set: { k in update { $0.kind = k } })) {
                    Text("Door").tag(OpeningKind.door)
                    Text("Double").tag(OpeningKind.doubleDoor)
                    Text("Sliding").tag(OpeningKind.slidingDoor)
                    Text("Window").tag(OpeningKind.window)
                    Text("Gap").tag(OpeningKind.opening)
                }
                .pickerStyle(.segmented)
                HStack {
                    Text("Width").font(.subheadline)
                    MetresField(title: "Width", value: $width) { let w = width; update { $0.width = w } }
                }
                ActionRow(actions: [
                    ("arrow.up.and.down.righttriangle.up.righttriangle.down", "Flip", false, { update { $0.flipSide.toggle() } }),
                    ("arrow.left.and.right.righttriangle.left.righttriangle.right", "Hinge", false, { update { $0.hingeAtEnd.toggle() } }),
                    ("trash", "Delete", true, { model.deleteSelection() }),
                ])
            }
            .padding(14)
            .onAppear { width = o.width }
            .onChange(of: o.width) { _, w in width = w }
        }
    }

    private func update(_ change: @escaping (inout Opening) -> Void) {
        model.edit { f in
            guard let i = f.openings.firstIndex(where: { $0.id == id }) else { return }
            change(&f.openings[i])
            if let w = f.wall(f.openings[i].wallID) {
                let len = f.length(of: w)
                f.openings[i].width = min(max(0.2, f.openings[i].width), len)
                let half = f.openings[i].width / 2
                f.openings[i].offset = min(max(f.openings[i].offset, half), len - half)
            }
        }
    }
}

// MARK: Fixture

private struct IconMenu: View {
    @ObservedObject var model: EditorModel
    let id: UUID

    var body: some View {
        if let icon = model.floor.icons.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 12) {
                MenuHeader(title: FixtureSymbols.item(icon.symbol)?.title ?? "Fixture",
                           detail: String(format: "%.2f × %.2f m · drag to move", icon.width, icon.depth))
                ActionRow(actions: [
                    ("rotate.left", "Rotate", false, { update { $0.rotation -= .pi / 2 } }),
                    ("rotate.right", "Rotate", false, { update { $0.rotation += .pi / 2 } }),
                    ("minus.magnifyingglass", "Smaller", false, { update { $0.width *= 0.9; $0.depth *= 0.9 } }),
                    ("plus.magnifyingglass", "Bigger", false, { update { $0.width *= 1.1; $0.depth *= 1.1 } }),
                ])
                ActionRow(actions: [
                    ("plus.square.on.square", "Duplicate", false, {
                        var copy = icon
                        copy.id = UUID()
                        copy.position = icon.position + Point2(0.4, 0.4)
                        model.edit { $0.icons.append(copy) }
                        model.closePopover()
                    }),
                    ("trash", "Delete", true, { model.deleteSelection() }),
                ])
            }
            .padding(14)
        }
    }

    private func update(_ change: @escaping (inout PlacedIcon) -> Void) {
        model.edit { f in if let i = f.icons.firstIndex(where: { $0.id == id }) { change(&f.icons[i]) } }
    }
}

// MARK: Text

private struct LabelMenu: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        if let label = model.floor.labels.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Text", text: $text)
                    .font(.system(size: 17, weight: .semibold))
                    .padding(.horizontal, 12).frame(height: 44)
                    .background(Theme.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(commit)
                HStack {
                    Image(systemName: "textformat.size.smaller")
                    Slider(value: Binding(get: { label.size }, set: { v in
                        model.dragEdit { f in if let i = f.labels.firstIndex(where: { $0.id == id }) { f.labels[i].size = v } }
                    }), in: 0.12...0.8, onEditingChanged: { editing in editing ? model.beginDrag() : model.endDrag() })
                    Image(systemName: "textformat.size.larger")
                }
                ActionRow(actions: [
                    ("rotate.left", "Turn", false, { update { $0.rotation = $0.rotation == 0 ? -.pi / 2 : 0 } }),
                    ("trash", "Delete", true, { model.deleteSelection() }),
                ])
            }
            .padding(14)
            .onAppear {
                // Tap text to type a new one: the field opens filled in and ready.
                text = label.text
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { focused = true }
            }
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

// MARK: Measurement and corner

private struct DimensionMenu: View {
    @ObservedObject var model: EditorModel
    let id: UUID

    var body: some View {
        if let dim = model.floor.dimensions.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 12) {
                MenuHeader(title: MeasureFormat.metres(dim.length, decimals: 3), detail: "Measured between the points you picked")
                HStack {
                    Text("Offset").font(.subheadline)
                    Slider(value: Binding(get: { dim.offset }, set: { v in
                        model.dragEdit { f in if let i = f.dimensions.firstIndex(where: { $0.id == id }) { f.dimensions[i].offset = v } }
                    }), in: -1.5...1.5, onEditingChanged: { editing in editing ? model.beginDrag() : model.endDrag() })
                }
                ActionRow(actions: [("trash", "Delete", true, { model.deleteSelection() })])
            }
            .padding(14)
        }
    }
}

private struct VertexMenu: View {
    @ObservedObject var model: EditorModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MenuHeader(title: "Corner", detail: "Drag to move. It lines up with the corners it joins.")
            ActionRow(actions: [("trash", "Delete corner", true, { model.deleteSelection() })])
        }
        .padding(14)
    }
}

// MARK: Press and hold

struct AddMenu: View {
    @ObservedObject var model: EditorModel
    var anchor: CGPoint
    var pickFixture: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Add here").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6)
            item("tag", "Room name") { add(.roomName) }
            item("textformat", "Text") { add(.text) }
            item("door.left.hand.open", "Door") { add(.door) }
            item("window.casement", "Window") { add(.window) }
            item("toilet", "Fixture or furniture…") { pickFixture() }
            item("line.diagonal", "Draw a wall") {
                model.showAddMenu = false
                model.tool = .wall
            }
        }
        .padding(.bottom, 8)
        .frame(width: 260)
        .foregroundStyle(Theme.ink)
    }

    private func add(_ kind: AddKind) {
        guard let p = model.addPoint else { return }
        model.add(kind, at: p, anchor: anchor)
    }

    private func item(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 24)
                Text(title).font(.system(size: 16))
                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Room sizes as listing plans write them: "3.9 x 3m".
enum PlanText {
    static func size(_ a: Double, _ b: Double) -> String {
        "\(trim(a)) x \(trim(b))m"
    }

    static func trim(_ v: Double) -> String {
        let s = String(format: "%.1f", v)
        return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
    }
}
