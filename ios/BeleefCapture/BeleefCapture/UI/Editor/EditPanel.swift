import SwiftUI
import UIKit

/// The one edit panel. It sits under the plan, in place of the type bar, so nothing ever opens on
/// top of the drawing. Tap something on the plan and its controls appear here.
struct EditPanel: View {
    @ObservedObject var model: EditorModel
    var panel: EditorPanel
    /// Opens the fixture picker, the site plan, branding or the 3D screen.
    var open: (Destination) -> Void

    enum Destination { case fixtures, site, logo, model3D }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title.uppercased())
                    .font(.system(.footnote, weight: .semibold))
                    .kerning(0.4)
                    .foregroundStyle(Theme.muted)
                // Plays the scan video where this was filmed, when the home has one.
                WatchButton(model: model, panel: panel, title: title)
                Spacer()
                Button("Done") {
                    hideKeyboard()
                    model.closePanel()
                }
                .font(.system(.subheadline, weight: .semibold))
            }
            if model.under.count > 1, model.selection != nil {
                // Several things were under the finger: pick the one meant.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.under) { item in
                            Button {
                                model.openPopover(for: item.selection, at: item.at)
                            } label: {
                                Text(item.title)
                                    .font(.system(.footnote, weight: model.selection == item.selection ? .semibold : .regular))
                                    .foregroundStyle(model.selection == item.selection ? Color.white : Theme.ink)
                                    .padding(.horizontal, 12)
                                    .frame(height: 30)
                                    .background(model.selection == item.selection ? Theme.ink : Color.white, in: Capsule())
                                    .overlay(Capsule().stroke(Color(white: 0.87)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            content
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color(white: 0.88)))
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        .foregroundStyle(Theme.ink)
        .tint(Theme.ink)
        // Tap a field and type over what's there.
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            guard let field = note.object as? UITextField else { return }
            DispatchQueue.main.async { field.selectAll(nil) }
        }
    }

    private var title: String {
        switch panel {
        case .room: return "Room"
        case .wall(let id): return model.floor.wall(id)?.isDivider == true ? "Divider" : "Wall"
        case .opening(let id):
            return model.floor.openings.first { $0.id == id }?.kind.title ?? "Door"
        case .icon(let id):
            let symbol = model.floor.icons.first { $0.id == id }?.symbol ?? ""
            return FixtureSymbols.item(symbol)?.title ?? "Fixture"
        case .label: return "Text"
        case .dimension: return "Measurement"
        case .vertex: return "Corner"
        case .add: return "Add here"
        case .tools: return "Add"
        case .more: return "More"
        }
    }

    @ViewBuilder private var content: some View {
        switch panel {
        case .room(let id): RoomPanel(model: model, id: id).id(id)
        case .wall(let id):
            // A small panel, like a short sheet: its extra rows scroll inside it, so the wall stays in view.
            CappedScroll(maxHeight: 190) { WallPanel(model: model, id: id).id(id) }
        case .opening(let id): openingChips(id)
        case .icon(let id): iconChips(id)
        case .label(let id): LabelPanel(model: model, id: id).id(id)
        case .vertex(let id): vertexChips(id)
        case .dimension:
            FlowLayout(spacing: 8) { PanelChip(title: "Delete", destructive: true) { model.deleteSelection() } }
        case .add: addChips
        case .more: moreChips
        case .tools: toolChips
        }
    }

    // MARK: Corner or loose end

    @ViewBuilder private func vertexChips(_ id: UUID) -> some View {
        let isGap = model.floor.openEnds.contains { $0.vertexID == id }
        VStack(alignment: .leading, spacing: 10) {
            if isGap {
                Text("This wall end doesn't meet another wall. Tap another red dot to join the two.")
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            FlowLayout(spacing: 8) {
                if isGap {
                    PanelChip(title: "Join to nearest end") { model.joinToNearest(id) }
                    PanelChip(title: "Run on to next wall") { model.runOn(id) }
                }
                PanelChip(title: "Delete", destructive: true) { model.deleteSelection() }
            }
        }
    }

    // MARK: Door and window

    @ViewBuilder private func openingChips(_ id: UUID) -> some View {
        if let o = model.floor.openings.first(where: { $0.id == id }) {
            OpeningPanel(model: model, opening: o).id(id)
        }
    }

    // MARK: Fixtures and furniture

    @ViewBuilder private func iconChips(_ id: UUID) -> some View {
        if let icon = model.floor.icons.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    BigChoice(title: "Rotate") { updateIcon(id) { $0.rotation += .pi / 2 } }
                    BigChoice(title: "Move") { model.show("Drag it on the plan to move it. It snaps to the walls.") }
                    BigChoice(title: FixtureSymbols.isBuiltIn(icon.symbol) ? "Remove" : "Delete") { model.deleteSelection() }
                }
                PanelMoreBlock {
                    IconSizeRow(model: model, id: id).id(id)
                    iconMoreChips(icon)
                }
            }
        }
    }

    private func iconMoreChips(_ icon: PlacedIcon) -> some View {
        let id = icon.id
        return FlowLayout(spacing: 8) {
            if FixtureSymbols.isBuiltIn(icon.symbol) {
                // What kind of built-in this is: one tap changes its name on the plan.
                PanelChip(title: "Robe") { updateIcon(id) { $0.symbol = "robe.builtin" } }
                PanelChip(title: "Cupboard") { updateIcon(id) { $0.symbol = "cabinet.fill" } }
                PanelChip(title: "Pantry") { updateIcon(id) { $0.symbol = "pantry.builtin" } }
                PanelChip(title: "Linen") { updateIcon(id) { $0.symbol = "linen.builtin" } }
                PanelChip(title: "Store") { updateIcon(id) { $0.symbol = "store.builtin" } }
            }
            // Stretches it along its long side to the walls or fittings either end.
            PanelChip(title: "Fill the gap") {
                var grew = false
                model.edit { grew = $0.fillGap(withIcon: id) }
                if !grew { model.show("There's no gap to fill either end. Drag a round grip to stretch it.") }
            }
            if FixtureSymbols.isBuiltIn(icon.symbol) {
                // Turns only the printed name, upright or a quarter turn; the item stays where it is. Kept per item.
                PanelChip(title: "Rotate label") { updateIcon(id) { Self.turnLabel(&$0) } }
            }
            PanelChip(title: "Rotate 45°") { updateIcon(id) { $0.rotation += .pi / 4 } }
            if icon.isShape {
                if icon.symbol != "shape.line" {
                    PanelChip(title: "Fill: \(icon.fill ?? "none")") {
                        let order = ["none", "white", "light", "dark"]
                        let now = order.firstIndex(of: icon.fill ?? "none") ?? 0
                        updateIcon(id) { $0.fill = order[(now + 1) % order.count] }
                    }
                }
                PanelChip(title: "Line: \(icon.outline ?? "thin")") {
                    let order = ["thin", "thick", "dashed"]
                    let now = order.firstIndex(of: icon.outline ?? "thin") ?? 0
                    updateIcon(id) { $0.outline = order[(now + 1) % order.count] }
                }
            }
            PanelChip(title: "Bigger") { updateIcon(id) { $0.width *= 1.1; $0.depth *= 1.1 } }
            PanelChip(title: "Smaller") { updateIcon(id) { $0.width *= 0.9; $0.depth *= 0.9 } }
            PanelChip(title: "Duplicate") {
                var copy = icon
                copy.id = UUID()
                copy.position = icon.position + Point2(0.4, 0.4)
                model.edit { $0.icons.append(copy) }
                model.selection = .icon(copy.id)
            }
        }
    }

    /// The printed name of a built-in: upright, or a quarter turn.
    private static func turnLabel(_ item: inout PlacedIcon) {
        var along = item.rotation + (item.width >= item.depth ? 0 : .pi / 2)
        while along >= .pi / 2 - 0.01 { along -= .pi }
        while along < -.pi / 2 - 0.01 { along += .pi }
        let standing = abs(along) >= .pi / 4
        let now = item.nameTurn ?? (standing ? -.pi / 2 : 0)
        item.nameTurn = abs(now) < 0.01 ? -.pi / 2 : 0
    }

    private func updateIcon(_ id: UUID, _ change: @escaping (inout PlacedIcon) -> Void) {
        model.edit { f in if let i = f.icons.firstIndex(where: { $0.id == id }) { change(&f.icons[i]) } }
    }

    // MARK: Press and hold, and More

    private var addChips: some View {
        FlowLayout(spacing: 8) {
            PanelChip(title: "Room name") { add(.roomName) }
            PanelChip(title: "Text") { add(.text) }
            PanelChip(title: "Fixture") { model.showAddMenu = false; open(.fixtures) }
            PanelChip(title: "Door") { add(.door) }
            PanelChip(title: "Window") { add(.window) }
        }
    }

    private func add(_ kind: AddKind) {
        guard let p = model.addPoint else { return }
        model.add(kind, at: p, anchor: model.popoverAnchor ?? .zero)
    }

    /// The "+" row: everything that can be added, each starting its own tool.
    private var toolChips: some View {
        FlowLayout(spacing: 8) {
            PanelChip(title: "Wall") { start(.wall) }
            PanelChip(title: "Split room") { start(.divider) }
            PanelChip(title: "Join walls") {
                let loose = model.floor.openEnds.count
                model.closePanel()
                model.show(loose < 2 ? "There are no loose wall ends to join." : "Tap a red dot, then the red dot to join it to.")
            }
            PanelChip(title: "Label") {
                let at = model.planCentre
                model.closePanel()
                model.add(.text, at: at, anchor: .zero)
            }
            PanelChip(title: "Section") { start(.section) }
            PanelChip(title: "Select area") { model.startLasso() }
            PanelChip(title: "Shape") { addShape("shape.rect") }
            PanelChip(title: "Circle") { addShape("shape.ellipse") }
            PanelChip(title: "Line") { addShape("shape.line") }
            PanelChip(title: "Skylight") { addShape("skylight") }
            PanelChip(title: "Outdoor area") {
                // A balcony, deck or courtyard the scan missed: drag its outline, then name it.
                model.sectionName = "Balcony"
                start(.section)
            }
            PanelChip(title: "Door") { start(.door) }
            PanelChip(title: "Window") { start(.window) }
            PanelChip(title: "Fixture") {
                model.closePanel()
                model.addPoint = model.planCentre
                model.popoverAnchor = .zero
                open(.fixtures)
            }
        }
    }

    private func start(_ tool: EditorTool) {
        model.closePanel()
        model.tool = tool
    }

    /// Puts a shape (or a skylight) in the middle of the plan, selected, ready to drag, stretch and turn.
    private func addShape(_ symbol: String) {
        let at = model.planCentre
        model.closePanel()
        model.add(.fixture(symbol), at: at, anchor: .zero)
    }

    private var moreChips: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Hide every fixture or every piece of furniture at once. Nothing is deleted.
            HStack(spacing: 16) {
                Toggle(PlanItemGroups.fixedShort, isOn: Binding(get: { model.project.showFixtures }, set: { model.setShow(fixtures: $0) }))
                Toggle(PlanItemGroups.movableShort, isOn: Binding(get: { model.project.showFurniture }, set: { model.setShow(furniture: $0) }))
            }
            .font(.system(.subheadline))
            moreButtons
        }
    }

    private var moreButtons: some View {
        FlowLayout(spacing: 8) {
            PanelChip(title: "Straighten all") { model.closePanel(); model.straightenAll() }
            PanelChip(title: "Site plan") { model.closePanel(); open(.site) }
            PanelChip(title: "Yard") { model.closePanel(); model.request = .yard }
            PanelChip(title: "Logo") { model.closePanel(); open(.logo) }
            PanelChip(title: "3D walk-through") { model.closePanel(); open(.model3D) }
            PanelChip(title: "Draw wall") { model.closePanel(); model.tool = .wall }
            PanelChip(title: "Split room") { model.closePanel(); model.outsideSplit = false; model.tool = .divider }
            PanelChip(title: "Measure") { model.closePanel(); model.tool = .measure }
            PanelChip(title: "Reset labels") { model.closePanel(); model.resetLabelPositions() }
        }
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// A rounded button in the edit panel.
struct PanelChip: View {
    var title: String
    var destructive = false
    /// Filled in when this chip is the choice in force.
    var selected = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(.subheadline))
                .foregroundStyle(selected ? Color.white : Theme.ink)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(selected ? Theme.ink : Color.white, in: Capsule())
                .overlay(Capsule().stroke(Color(white: 0.87)))
        }
        .buttonStyle(.plain)
    }
}

/// "More" on a panel: the less common actions, folded away until asked for. Nothing is removed, only tucked.
struct PanelMore<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelChip(title: open ? "Less" : "More…", selected: open) { open.toggle() }
            if open {
                FlowLayout(spacing: 8) { content() }
            }
        }
    }
}

/// "More" under the big buttons: every other action, stacked, folded away until asked for.
struct PanelMoreBlock<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { open.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Text(open ? "Less" : "More")
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption.weight(.semibold))
                }
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                VStack(alignment: .leading, spacing: 10) { content() }
            }
        }
    }
}

// MARK: Door and window

/// Type, Flip and Delete; the rest under More.
private struct OpeningPanel: View {
    @ObservedObject var model: EditorModel
    let opening: Opening
    @State private var choosingType = false

    private var isDoor: Bool { opening.kind != .window }
    private var hinged: Bool { (opening.leaf == nil || opening.isGlassDoor) && (opening.drawnKind == .door || opening.drawnKind == .doubleDoor) }
    private var canFlip: Bool { hinged || opening.leaf == "bifold" || opening.leaf == "pocket" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if isDoor {
                    BigChoice(title: "Type", primary: choosingType) { choosingType.toggle() }
                }
                if canFlip {
                    BigChoice(title: "Flip") { flip() }
                }
                BigChoice(title: "Delete") { model.deleteSelection() }
            }
            if choosingType && isDoor {
                typeChips
            }
            if hinged {
                PanelMoreBlock {
                    FlowLayout(spacing: 8) {
                        PanelChip(title: "Swap hinge") { update { $0.hingeAtEnd.toggle() } }
                        PanelChip(title: "Flip swing") { update { $0.flipSide.toggle() } }
                    }
                }
            }
        }
    }

    private var typeChips: some View {
        FlowLayout(spacing: 8) {
            if opening.kind != .opening {
                PanelChip(title: "Hinged", selected: hinged) { makeHinged() }
            }
            PanelChip(title: "Sliding", selected: opening.drawnKind == .slidingDoor) {
                update { door in
                    door.leaf = nil
                    door.kind = .slidingDoor
                }
            }
            if opening.kind != .opening {
                PanelChip(title: "Glass door", selected: opening.isGlassDoor && opening.drawnKind != .slidingDoor) {
                    update { door in
                        door.kind = door.width > 1.1 ? .doubleDoor : .door
                        door.width = min(door.width, 1.8)
                        door.isGlassDoor = true
                    }
                }
                PanelChip(title: "Sliding glass door", selected: opening.isGlassDoor && opening.drawnKind == .slidingDoor) {
                    update { door in
                        door.kind = .slidingDoor
                        door.isGlassDoor = true
                    }
                }
                PanelChip(title: "Bifold", selected: opening.leaf == "bifold") {
                    update { $0.leaf = $0.leaf == "bifold" ? nil : "bifold" }
                }
                PanelChip(title: "Pocket", selected: opening.leaf == "pocket") {
                    update { $0.leaf = $0.leaf == "pocket" ? nil : "pocket" }
                }
            }
        }
    }

    private func makeHinged() {
        update { door in
            door.leaf = nil
            if door.drawnKind == .slidingDoor {
                // A hinged door is at most a pair of leaves wide.
                door.kind = door.width > 1.1 ? .doubleDoor : .door
                door.width = min(door.width, 1.8)
            }
        }
    }

    /// Which way it opens: the swing side, the bifold's side, or the pocket's end.
    private func flip() {
        if opening.leaf == "pocket" {
            update { $0.hingeAtEnd.toggle() }
        } else {
            update { $0.flipSide.toggle() }
        }
    }

    private func update(_ change: @escaping (inout Opening) -> Void) {
        let id = opening.id
        model.edit { f in
            guard let i = f.openings.firstIndex(where: { $0.id == id }) else { return }
            change(&f.openings[i])
        }
    }
}

/// A small labelled text field in the edit panel.
private struct PanelField: View {
    var label: String
    @Binding var text: String
    var decimal = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(.caption)).foregroundStyle(Theme.muted)
            TextField(label, text: $text)
                .font(.system(.callout, weight: .semibold).monospacedDigit())
                .keyboardType(decimal ? .decimalPad : .default)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .padding(.horizontal, 10)
                .frame(height: 40)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color(white: 0.87)))
        }
    }
}

/// A number box that can open ready to type over, with its text selected by the keyboard's first key.
private struct SizeField: View {
    var label: String
    @Binding var text: String
    var autofocus: Bool
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(.caption)).foregroundStyle(Theme.muted)
            TextField("0.00", text: $text)
                .font(.system(.callout, weight: .semibold).monospacedDigit())
                .keyboardType(.decimalPad)
                .focused($isFocused)
                .padding(.horizontal, 10)
                .frame(height: 40)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color(white: 0.87)))
        }
        .onAppear {
            guard autofocus else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { isFocused = true }
        }
    }
}

private struct SaveButton: View {
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text("Save")
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 20)
                .frame(minHeight: 36)
                .background(Theme.ink, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: Room

/// Rename, Size and Delete; every other room action under More.
private struct RoomPanel: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    @State private var name = ""
    @State private var width = ""
    @State private var depth = ""
    @State private var widthWas = ""
    @State private var depthWas = ""
    @State private var mode = Mode.none

    enum Mode { case none, rename, size }

    var body: some View {
        if let room = model.floor.rooms.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 10) {
                if room.isApproximate {
                    approximateRow
                }
                HStack(spacing: 8) {
                    BigChoice(title: "Rename", primary: mode == .rename) { mode = mode == .rename ? .none : .rename }
                    BigChoice(title: "Size", primary: mode == .size) { mode = mode == .size ? .none : .size }
                    BigChoice(title: "Delete") { model.deleteSelection() }
                }
                if mode == .rename {
                    HStack(alignment: .bottom, spacing: 8) {
                        PanelField(label: "Name", text: $name).frame(maxWidth: .infinity)
                        SaveButton(action: save)
                    }
                }
                if mode == .size {
                    sizeRow
                }
                PanelMoreBlock {
                    RoomMore(model: model, room: room, name: $name)
                }
            }
            .onAppear {
                name = room.name
                if let s = model.floor.size(of: room) {
                    width = String(format: "%.2f", s.length)
                    depth = String(format: "%.2f", s.width)
                }
                widthWas = width
                depthWas = depth
                if model.sizeTapped { mode = .size }
                if model.renameNext {
                    mode = .rename
                    model.renameNext = false
                }
            }
        }
    }

    private var approximateRow: some View {
        HStack(spacing: 8) {
            Text("Approximate – scanner couldn't complete this room")
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color(uiColor: PlanRenderer.gapRed))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            PanelChip(title: "Mark as correct") { model.markRoomCorrect(id) }
        }
    }

    private var sizeRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            // The same two numbers as in the middle of the room, in the same order.
            SizeField(label: "Size m", text: $width, autofocus: true).frame(width: 84)
            Text("×").font(.system(.callout, weight: .semibold)).foregroundStyle(Theme.muted).padding(.bottom, 10)
            SizeField(label: " ", text: $depth, autofocus: false).frame(width: 84)
            Spacer(minLength: 0)
            SaveButton(action: save)
        }
    }

    static let quickKinds: [RoomKind] = [.bedroom, .bathroom, .ensuite, .living, .dining, .kitchen, .family, .laundry, .study,
                                         .hallway, .entry, .wir, .wc, .garage, .storage, .balcony, .deck, .alfresco, .patio, .stairs]

    private func save() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        // Only a size you changed is applied, so an untouched one can't shift the walls by rounding.
        let w = width == widthWas ? nil : MetresField.parse(width)
        let d = depth == depthWas ? nil : MetresField.parse(depth)
        model.saveRoom(id, name: name, length: w, width: d)
    }
}

/// A room's less common actions: Split room, what kind of room it is, and how it shows on the plan.
private struct RoomMore: View {
    @ObservedObject var model: EditorModel
    let room: Room
    @Binding var name: String

    private var id: UUID { room.id }

    var body: some View {
        if !room.isSection {
            // Open plan: an unprinted line gives each part its own name and size.
            PanelChip(title: "Split room") { model.outsideSplit = false; model.closePanel(); model.tool = .divider }
        }
        if room.isSection {
            sectionNames
        }
        if model.project.isCommercial && !room.isSection {
            CommercialRoomChips(model: model, id: id, name: $name)
        }
        if !room.isSection && !model.project.isCommercial {
            kindChips
        }
        // A sunken lounge or raised platform: say so here. The steps are drawn on the plan.
        if let offset = room.floorOffset, !room.isSection {
            Text(LevelSteps.note(forOffset: offset))
                .font(.footnote)
                .foregroundStyle(Theme.muted)
        }
        if room.isSection {
            sectionToggles
        }
        otherChips
    }

    private func chip(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(.footnote, weight: on ? .semibold : .regular))
                .lineLimit(1)
                .foregroundStyle(on ? Color.white : Theme.ink)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(on ? Theme.ink : Color.white, in: Capsule())
                .overlay(Capsule().stroke(Color(white: 0.87)))
        }
        .buttonStyle(.plain)
    }

    /// A hand-drawn section: what it is, in one tap.
    private var sectionNames: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Floor.sectionNames.map(\.name), id: \.self) { title in
                    chip(title, on: room.name == title) {
                        model.nameSection(id, title)
                        name = title
                    }
                }
            }
        }
    }

    /// One tap sets what kind of room this is, and names and numbers it.
    private var kindChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(RoomPanel.quickKinds) { kind in
                    chip(kind.planLabel, on: room.kind == kind) {
                        model.setRoomKind(id, kind)
                        name = model.floor.rooms.first(where: { $0.id == id })?.name ?? name
                    }
                }
                // Rooms a larger home has: a sauna, a sun room, a cellar. Same row, after the everyday ones.
                ForEach(HomeRooms.extras) { extra in
                    chip(extra.name, on: room.name.lowercased().hasPrefix(extra.name.lowercased())) {
                        model.edit { $0.setHomeRoom(id, extra) }
                        name = model.floor.rooms.first(where: { $0.id == id })?.name ?? name
                    }
                }
            }
        }
    }

    @ViewBuilder private var sectionToggles: some View {
        Toggle("Show on plan", isOn: Binding(get: { !room.isHiddenOnPlan }, set: { on in
            model.edit { f in if let i = f.rooms.firstIndex(where: { $0.id == id }) { f.rooms[i].hidden = on ? nil : true } }
        }))
        .font(.system(.subheadline))
        if room.isHiddenOnPlan {
            Text("Hidden: a dashed outline here, and left off the finished plan.")
                .font(.caption).foregroundStyle(Theme.muted)
        }
        // A room added by hand (locked, too dark to scan): the user says whether it is living space.
        Toggle("Count in Internal Size", isOn: Binding(get: { model.floor.countsTowardInternal(room) }, set: { on in
            model.edit { f in if let i = f.rooms.firstIndex(where: { $0.id == id }) { f.rooms[i].countInInternal = on } }
        }))
        .font(.system(.subheadline))
        .disabled(room.isHiddenOnPlan || room.isVoid)
    }

    private var otherChips: some View {
        FlowLayout(spacing: 8) {
            PanelChip(title: room.showSize ? "Hide size" : "Show size") {
                model.edit { f in if let i = f.rooms.firstIndex(where: { $0.id == id }) { f.rooms[i].showSize.toggle() } }
            }
            // Level, on its side one way, on its side the other, level again. Or drag the round handle.
            PanelChip(title: "Turn name") { turnName() }
            if !room.isSection {
                // A built-in the scan missed, in one tap: a robe in a bedroom, a pantry in a kitchen, linen in a hall.
                let quick = FixtureSymbols.quickBuiltIn(for: room.kind)
                PanelChip(title: quick.title) { model.addBuiltIn(quick.symbol, inRoom: id) }
                // The room ran out through a glass door onto the balcony: cut it at the door.
                PanelChip(title: "Part of this is outside") {
                    model.outsideSplit = true
                    model.closePanel()
                    model.tool = .divider
                    model.show("Drag a line along the door, from wall to wall. The smaller side becomes the balcony.")
                }
                PanelChip(title: room.isVoid ? "Not a void" : "Void") {
                    let void = room.isVoid
                    model.edit { $0.setVoid(id, !void) }
                }
            }
            if ProjectStore.hasVideo(model.project.id) {
                // The part of the scan video filmed in this room.
                PanelChip(title: "Watch video") { model.watchingRoom = RoomVideoTarget(roomID: id) }
            }
        }
    }

    private func turnName() {
        let id = self.id
        model.edit { f in
            guard let i = f.rooms.firstIndex(where: { $0.id == id }) else { return }
            switch f.rooms[i].nameTurn {
            case nil: f.rooms[i].nameTurn = -Double.pi / 2
            case .some(let t) where t < 0: f.rooms[i].nameTurn = Double.pi / 2
            default: f.rooms[i].nameTurn = nil
            }
        }
    }
}

// MARK: Wall

private struct WallPanel: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    @State private var length = ""
    @State private var calibrating = false
    @State private var trueLength = 0.0
    /// The "Move" row: how far to shift the wall sideways, in metres.
    @State private var moving = false
    @State private var moveBy = ""

    private var wallEnds: (Point2, Point2)? {
        guard let wall = model.floor.wall(id) else { return nil }
        return model.floor.ends(of: wall)
    }

    @State private var mode = Mode.none

    enum Mode { case none, length, type }

    private var isAssumed: Bool { model.floor.wall(id)?.isAssumed == true }

    var body: some View {
        if model.floor.wall(id)?.isDivider == true {
            dividerBody
        } else if let ends = wallEnds {
            let current = ends.0.distance(to: ends.1)
            VStack(alignment: .leading, spacing: 10) {
                if isAssumed {
                    assumedRow
                }
                HStack(spacing: 8) {
                    BigChoice(title: "Length", primary: mode == .length) { mode = mode == .length ? .none : .length }
                    BigChoice(title: "Type", primary: mode == .type) { mode = mode == .type ? .none : .type }
                    BigChoice(title: "Delete") { model.deleteSelection() }
                }
                if mode == .length {
                    lengthRow(current)
                }
                if mode == .type {
                    typeChips
                }
                PanelMoreBlock {
                    moreContent(current, a: ends.0, b: ends.1)
                }
            }
            .onAppear { length = String(format: "%.2f", current) }
            .sheet(isPresented: $calibrating) {
                CalibrateSheet(scanned: current, trueLength: $trueLength) {
                    model.calibrate(wall: id, to: trueLength)
                    model.closePanel()
                }
            }
        }
    }

    /// An open-plan divider: remove it, or make it a real wall. Nothing to measure.
    private var dividerBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HelpDot(text: "A dashed line that splits an open space so each part has its own name and size. It is never printed.")
            HStack(spacing: 8) {
                // Remove takes the line away and the two parts become one room again.
                BigChoice(title: "Remove divider") { model.deleteSelection() }
                BigChoice(title: "Make it a wall", primary: true) {
                    let wallID = id
                    model.edit { f in
                        if let i = f.walls.firstIndex(where: { $0.id == wallID }) { f.walls[i].isDivider = false }
                    }
                    model.closePanel()
                }
            }
            PanelMoreBlock {
                FlowLayout(spacing: 8) {
                    PanelChip(title: "Split again") { model.outsideSplit = false; model.closePanel(); model.tool = .divider }
                }
                Text("Drag its ends on the plan to move it.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
        }
    }

    private var assumedRow: some View {
        HStack(spacing: 8) {
            Text("The app filled this wall in. Check it against the house.")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            PanelChip(title: "Confirm") {
                model.edit { $0.confirmWall(id) }
                model.closePanel()
            }
        }
    }

    private func lengthRow(_ current: Double) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            PanelField(label: "Length m", text: $length, decimal: true).frame(width: 110)
            Spacer(minLength: 0)
            SaveButton {
                guard let l = MetresField.parse(length) else { model.closePanel(); return }
                if abs(l - current) > 0.0005 {
                    model.edit { _ = $0.setLength(ofWall: id, to: l, keep: .keepStart) }
                } else if isAssumed {
                    // Saving the length as it stands confirms a filled-in wall.
                    model.edit { $0.confirmWall(id) }
                }
                model.closePanel()
            }
        }
    }

    /// What this wall is. The whole straight run changes unless "This part only" is on; a slider or
    /// opening on it is replaced, so the choice always shows on the plan.
    private var typeChips: some View {
        FlowLayout(spacing: 8) {
            ForEach(WallType.allCases, id: \.self) { type in
                PanelChip(title: type.title, selected: model.floor.wallType(of: model.partOnly ? [id] : model.floor.run(of: id)) == type) {
                    let part = model.partOnly
                    let wallID = id
                    model.edit { f in f.setWallType(type, walls: part ? [wallID] : f.run(of: wallID)) }
                }
            }
        }
    }

    @ViewBuilder private func moreContent(_ current: Double, a: Point2, b: Point2) -> some View {
        if moving {
            HStack(alignment: .bottom, spacing: 8) {
                PanelField(label: "Move by m", text: $moveBy, decimal: true).frame(width: 110)
                PanelChip(title: moveLabels.0) { applyMove(-1) }
                PanelChip(title: moveLabels.1) { applyMove(1) }
                Spacer(minLength: 0)
            }
        } else {
            HelpDot(text: "Drag the wall to move it. It stays straight and snaps level with other walls.")
        }
        FlowLayout(spacing: 8) {
            PanelChip(title: "Move") { moving.toggle() }
            PanelChip(title: "\(moveLabels.0) 5 cm") { model.moveWall(id, by: -0.05) }
            PanelChip(title: "\(moveLabels.1) 5 cm") { model.moveWall(id, by: 0.05) }
            PanelChip(title: "Line up with…") {
                model.liningUp = id
                model.show("Tap the wall to line this one up with.")
            }
            PanelChip(title: "Straighten") { model.straighten(wall: id) }
            if model.floor.run(of: id).count > 1 {
                // A straight wall is usually several pieces; the whole run moves unless this is on.
                PanelChip(title: model.partOnly ? "Whole wall" : "This part only") { model.partOnly.toggle() }
            }
            PanelChip(title: "This is exact") { trueLength = MetresField.parse(length) ?? current; calibrating = true }
            PanelChip(title: "Split") {
                let wallID = id
                model.edit { _ = $0.splitWall(wallID, at: (a + b) / 2) }
                model.closePanel()
            }
        }
        HelpDot(text: "Measured this wall with a laser or tape? Tap This is exact and the whole plan is scaled to match it.")
    }
}

private extension WallPanel {
    /// Which way each Move button goes on the page, from how the wall lies.
    var moveLabels: (String, String) {
        guard let ends = wallEnds else { return ("Back", "Forward") }
        let n = (ends.1 - ends.0).normalized.perpendicular
        if abs(n.y) >= abs(n.x) { return n.y > 0 ? ("Up", "Down") : ("Down", "Up") }
        return n.x > 0 ? ("Left", "Right") : ("Right", "Left")
    }

    func applyMove(_ sign: Double) {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        guard let d = MetresField.parse(moveBy), d > 0 else { model.show("Type how far to move it, in metres."); return }
        model.moveWall(id, by: d * sign)
    }
}

/// Length and depth of a fixture or built-in, typed.
private struct IconSizeRow: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    @State private var length = ""
    @State private var depth = ""
    @State private var angle = ""

    private var icon: PlacedIcon? { model.floor.icons.first { $0.id == id } }
    private func degrees(_ radians: Double) -> String {
        var d = (radians * 180 / Double.pi).rounded().truncatingRemainder(dividingBy: 360)
        if d < 0 { d += 360 }
        return String(Int(d))
    }
    private func text(_ v: Double) -> String { String(format: "%.2f", v) }

    var body: some View {
        if let icon {
            let long = max(icon.width, icon.depth), short = min(icon.width, icon.depth)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .bottom, spacing: 8) {
                    PanelField(label: "Length m", text: $length, decimal: true).frame(width: 96)
                    PanelField(label: "Depth m", text: $depth, decimal: true).frame(width: 96)
                    PanelField(label: "Angle °", text: $angle, decimal: true).frame(width: 70)
                    Spacer(minLength: 0)
                    SaveButton {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        let l = MetresField.parse(length), d = MetresField.parse(depth)
                        let turn = Double(angle.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
                        model.edit { f in
                            f.setIconSize(id, length: l, depth: d)
                            if let turn, turn.isFinite, let i = f.icons.firstIndex(where: { $0.id == id }) {
                                f.icons[i].rotation = turn * Double.pi / 180
                            }
                        }
                    }
                }
                HelpDot(text: "Or drag a round grip on the plan to stretch it. It snaps to walls and to what's beside it.")
            }
            .onAppear { length = text(long); depth = text(short); angle = degrees(icon.rotation) }
            .onChange(of: icon.rotation) { _, v in angle = degrees(v) }
            // Dragging a grip changes the size: keep the boxes in step.
            .onChange(of: long) { _, v in length = text(v) }
            .onChange(of: short) { _, v in depth = text(v) }
        }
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
            }
            .navigationTitle("Scale whole plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply") { apply(); dismiss() }.bold() }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: Text

private struct LabelPanel: View {
    @ObservedObject var model: EditorModel
    let id: UUID
    @State private var text = ""
    @State private var angle = ""

    var body: some View {
        if model.floor.labels.contains(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .bottom, spacing: 8) {
                    PanelField(label: "Text", text: $text)
                    PanelField(label: "Angle °", text: $angle, decimal: true).frame(width: 70)
                }
                FlowLayout(spacing: 8) {
                    PanelChip(title: "Turn 45°") { update { $0.rotation += .pi / 4; if $0.rotation >= 2 * .pi - 0.01 { $0.rotation = 0 } } }
                    PanelChip(title: "S") { update { $0.size = 0.2 } }
                    PanelChip(title: "M") { update { $0.size = 0.28 } }
                    PanelChip(title: "L") { update { $0.size = 0.42 } }
                    PanelChip(title: "Delete", destructive: true) { model.deleteSelection() }
                    SaveButton {
                        let t = text.trimmingCharacters(in: .whitespaces)
                        let turn = Double(angle.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
                        update { label in
                            if !t.isEmpty { label.text = t }
                            if let turn, turn.isFinite { label.rotation = turn * Double.pi / 180 }
                        }
                        model.closePanel()
                    }
                }
            }
            .onAppear {
                let label = model.floor.labels.first { $0.id == id }
                text = label?.text ?? ""
                var d = ((label?.rotation ?? 0) * 180 / Double.pi).rounded().truncatingRemainder(dividingBy: 360)
                if d < 0 { d += 360 }
                angle = String(Int(d))
            }
        }
    }

    private func update(_ change: @escaping (inout TextLabel) -> Void) {
        model.edit { f in if let i = f.labels.firstIndex(where: { $0.id == id }) { change(&f.labels[i]) } }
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

    /// Up to two decimals, with trailing zeros dropped: 5.2, 4.25, 3.
    static func trim2(_ v: Double) -> String {
        var s = String(format: "%.2f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }
}

/// Its content at its own height, up to `maxHeight`; past that the content scrolls inside it.
struct CappedScroll<Content: View>: View {
    var maxHeight: CGFloat
    @ViewBuilder var content: () -> Content
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView(.vertical, showsIndicators: height > maxHeight) {
            content()
                .background(GeometryReader { g in
                    Color.clear.preference(key: CappedScrollHeight.self, value: g.size.height)
                })
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(max(height, 1), maxHeight))
        .onPreferenceChange(CappedScrollHeight.self) { height = $0 }
    }
}

private struct CappedScrollHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
