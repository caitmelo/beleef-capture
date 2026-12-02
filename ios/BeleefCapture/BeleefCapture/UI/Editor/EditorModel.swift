import SwiftUI

enum EditorTool: String, CaseIterable, Identifiable {
    case select, wall, door, window, room, icon, text, measure

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "Select"
        case .wall: return "Wall"
        case .door: return "Door"
        case .window: return "Window"
        case .room: return "Room"
        case .icon: return "Fixture"
        case .text: return "Text"
        case .measure: return "Measure"
        }
    }

    var symbol: String {
        switch self {
        case .select: return "hand.point.up.left"
        case .wall: return "line.diagonal"
        case .door: return "door.left.hand.open"
        case .window: return "window.casement"
        case .room: return "square.dashed"
        case .icon: return "toilet"
        case .text: return "textformat"
        case .measure: return "ruler"
        }
    }

    var hint: String {
        switch self {
        case .select: return "Tap to select. Drag corners, doors, fixtures and text to move them."
        case .wall: return "Drag to draw a wall. It snaps to corners and keeps square."
        case .door: return "Tap a wall to add a door."
        case .window: return "Tap a wall to add a window."
        case .room: return "Tap inside closed walls to make a room."
        case .icon: return "Tap the plan to place the fixture."
        case .text: return "Tap the plan to add text."
        case .measure: return "Drag between two points to add a measurement."
        }
    }
}

/// Holds one home while it is being edited. Every change goes through `edit`, which records undo
/// and saves to the iPhone shortly after.
@MainActor
final class EditorModel: ObservableObject {
    @Published private(set) var project: Project
    @Published var floorIndex = 0 {
        didSet { selection = nil }
    }
    @Published var selection: PlanSelection?
    @Published var tool: EditorTool = .select {
        didSet { if tool != .select { selection = nil } }
    }
    @Published var pendingIcon = "toilet.fill"
    @Published var toast: String?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var siteImage: UIImage?
    /// Bumped to make the canvas refit the drawing.
    @Published var fitRequest = 0

    let store: ProjectStore
    private var undoStack: [Project] = []
    private var redoStack: [Project] = []
    private var dragSnapshot: Project?
    private var saveTask: Task<Void, Never>?

    init(project: Project, store: ProjectStore) {
        self.project = project
        self.store = store
        self.siteImage = store.siteImage(project)
    }

    var floor: Floor {
        project.floors.indices.contains(floorIndex) ? project.floors[floorIndex] : Floor(name: "")
    }

    var style: PlanStyle {
        PlanStyle.make(project.template == .mono ? .mono : .colour, accent: UIColor(hex: project.accentHex) ?? .systemTeal)
    }

    // MARK: Changes

    func edit(_ change: (inout Floor) -> Void) {
        guard project.floors.indices.contains(floorIndex) else { return }
        record()
        change(&project.floors[floorIndex])
        scheduleSave()
    }

    func editProject(_ change: (inout Project) -> Void) {
        record()
        change(&project)
        scheduleSave()
    }

    /// For drags: one undo step for the whole gesture.
    func beginDrag() {
        dragSnapshot = project
    }

    func dragEdit(_ change: (inout Floor) -> Void) {
        guard project.floors.indices.contains(floorIndex) else { return }
        change(&project.floors[floorIndex])
    }

    func endDrag() {
        if let snap = dragSnapshot, snap != project {
            undoStack.append(snap)
            redoStack.removeAll()
            updateUndoFlags()
            scheduleSave()
        }
        dragSnapshot = nil
    }

    private func record() {
        undoStack.append(project)
        if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack.removeAll()
        updateUndoFlags()
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(project)
        project = previous
        clampFloor()
        selection = nil
        updateUndoFlags()
        scheduleSave()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(project)
        project = next
        clampFloor()
        selection = nil
        updateUndoFlags()
        scheduleSave()
    }

    private func clampFloor() {
        if !project.floors.indices.contains(floorIndex) { floorIndex = max(0, project.floors.count - 1) }
    }

    private func updateUndoFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, let self else { return }
            self.store.save(self.project)
        }
    }

    func saveNow() {
        saveTask?.cancel()
        store.save(project)
    }

    func show(_ message: String) {
        toast = message
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if self?.toast == message { self?.toast = nil }
        }
    }

    // MARK: Whole-home actions

    func rebuildFromScan() {
        record()
        if let rebuilt = store.rebuildFromScan(project.id) {
            project = rebuilt
            clampFloor()
            selection = nil
            fitRequest += 1
            show("Plan rebuilt from the original scan.")
        } else {
            _ = undoStack.popLast()
            updateUndoFlags()
            show("The original scan couldn't be read.")
        }
    }

    func calibrate(wall id: UUID, to length: Double) {
        let floorID = floor.id
        var copy = project
        guard let s = copy.calibrate(wall: id, on: floorID, trueLength: length) else {
            show("That's more than 20% off the scan. Check the number, or edit the wall length instead.")
            return
        }
        record()
        project = copy
        scheduleSave()
        show(String(format: "Whole plan scaled by %.2f%%.", (s - 1) * 100))
    }

    func addFloor() {
        editProject { p in
            let level = (p.floors.map(\.level).max() ?? -1) + 1
            p.floors.append(Floor(name: Floor.defaultName(level: level), level: level))
        }
        floorIndex = project.floors.count - 1
    }

    func deleteFloor() {
        guard project.floors.count > 1 else { return }
        let i = floorIndex
        editProject { $0.floors.remove(at: i) }
        floorIndex = max(0, i - 1)
    }

    func setSiteImage(_ image: UIImage?) {
        if let image { store.saveSiteImage(image, for: project.id) }
        siteImage = image
    }

    // MARK: Placing things

    func place(at p: Point2) {
        switch tool {
        case .door, .window:
            var newID: UUID?
            edit { newID = $0.addOpening(tool == .door ? .door : .window, near: p) }
            if let newID {
                selection = .opening(newID)
            } else {
                undoDiscard()
                show("Tap closer to a wall.")
            }
        case .room:
            var newID: UUID?
            edit { f in
                newID = f.addRoom(at: p)
                f.renumberRooms()
            }
            if let newID {
                tool = .select
                selection = .room(newID)
            } else {
                undoDiscard()
                show("The walls don't close around that spot, or it's already a room.")
            }
        case .icon:
            let item = FixtureSymbols.item(pendingIcon)
            let icon = PlacedIcon(symbol: pendingIcon, position: p, width: item?.width ?? 0.8, depth: item?.depth ?? 0.8)
            edit { $0.icons.append(icon) }
            tool = .select
            selection = .icon(icon.id)
        case .text:
            let label = TextLabel(text: "Label", position: p)
            edit { $0.labels.append(label) }
            tool = .select
            selection = .label(label.id)
        default:
            break
        }
    }

    /// Drops the undo step recorded for an edit that turned out to change nothing.
    private func undoDiscard() {
        if undoStack.last == project {
            undoStack.removeLast()
            updateUndoFlags()
        }
    }

    func deleteSelection() {
        guard let sel = selection else { return }
        edit { f in
            switch sel {
            case .wall(let id): f.deleteWall(id)
            case .vertex(let id):
                for w in f.walls(touching: id) { f.deleteWall(w.id) }
                f.rooms.removeAll { $0.vertexIDs.contains(id) }
                f.pruneVertices()
            case .opening(let id): f.openings.removeAll { $0.id == id }
            case .room(let id): f.rooms.removeAll { $0.id == id }
            case .icon(let id): f.icons.removeAll { $0.id == id }
            case .label(let id): f.labels.removeAll { $0.id == id }
            case .dimension(let id): f.dimensions.removeAll { $0.id == id }
            }
        }
        selection = nil
    }
}
