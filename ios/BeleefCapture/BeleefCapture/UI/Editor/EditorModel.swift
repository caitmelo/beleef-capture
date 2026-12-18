import SwiftUI

enum EditorTool: String, CaseIterable, Identifiable {
    case select, wall, measure, divider, section, door, window, opening

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "Edit"
        case .wall: return "Draw wall"
        case .measure: return "Measure"
        case .divider: return "Split room"
        case .section: return "Section"
        case .door: return "Door"
        case .window: return "Window"
        case .opening: return "Opening"
        }
    }

    var symbol: String {
        switch self {
        case .select: return "hand.point.up.left"
        case .wall: return "line.diagonal"
        case .measure: return "ruler"
        case .divider: return "square.split.2x1"
        case .section: return "rectangle.dashed"
        case .door: return "door.left.hand.open"
        case .window: return "window.vertical.closed"
        case .opening: return "rectangle.portrait"
        }
    }

    var hint: String {
        switch self {
        case .select: return "Tap anything to change it. Hold an empty spot to add."
        case .wall: return "Drag to draw a wall. It snaps to corners and keeps square."
        case .measure: return "Drag between two points to add a measurement."
        case .divider: return "Drag a line across the room, wall to wall. It splits the room for names and sizes and is never printed."
        case .section: return "Drag a box over the area, such as the garage under the stairs. You can drag its corners afterwards."
        case .door: return "Tap a wall where the door goes."
        case .window: return "Tap a wall where the window goes."
        case .opening: return "Tap a wall where the opening goes."
        }
    }
}

/// Screens the type bar can open.
enum EditorRequest: Equatable {
    case export, site, siteSatellite, sitePhoto, model3D, yard
}

/// What the type bar says when it needs help: a line of text and things to tap.
struct CommandHelp: Equatable {
    struct Option: Equatable, Identifiable {
        var label: String
        var command: String
        var id: String { label + "|" + command }
    }
    var text: String
    var options: [Option]
}

/// What the edit panel under the plan is showing.
enum EditorPanel: Equatable {
    case room(UUID), wall(UUID), opening(UUID), icon(UUID), label(UUID), dimension(UUID), vertex(UUID)
    case add, more, tools
}

/// Things you can add from the press-and-hold menu.
enum AddKind {
    case roomName, text, door, window, opening, fixture(String)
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
    /// The room whose part of the scan video is being watched.
    @Published var watchingRoom: RoomVideoTarget?
    /// The moment of the scan video being watched for the selected thing.
    @Published var watchingMoment: WatchMoment?
    /// True when the room's size (not its name) was the thing tapped: the size is ready to type over.
    var sizeTapped = false
    /// Rename room was tapped in the toolbar: the next room tapped opens with its name ready to type.
    var renameNext = false
    @Published var tool: EditorTool = .select {
        didSet { if tool != .select { selection = nil } }
    }
    /// The small edit menu: what it is for, and where on the canvas it points.
    @Published var popoverAnchor: CGPoint?
    @Published var showPopover = false
    /// The press-and-hold menu: where it points, and the plan point it adds at.
    @Published var addPoint: Point2?
    @Published var showAddMenu = false
    /// The ⋯ panel.
    @Published var showMore = false
    /// The "+" row of things to add, under the plan.
    @Published var showTools = false
    /// The name the next section drawn will carry.
    var sectionName = "Garage"
    /// The next line dragged with the Split room tool cuts off an outdoor part with a real wall.
    var outsideSplit = false
    /// One thing under the last tap, when several overlap.
    struct Under: Identifiable {
        let id = UUID()
        var selection: PlanSelection
        var title: String
        var at: CGPoint
    }
    /// Everything under the last tap when more than one thing was there. Shown as a row in the panel.
    @Published var under: [Under] = []
    /// The type bar's "did you mean" card.
    @Published var help: CommandHelp?
    @Published var toast: String?
    /// What the automatic tidy just did, shown once as "Tidied N things · Undo".
    @Published var tidied: [String] = []
    /// The list of things to fix, opened from the "N to fix" chip.
    @Published var showingFixes = false
    /// What the quality check found, worked out after every change rather than on every redraw.
    @Published private(set) var issues: [PlanIssue] = []
    /// When the plan was last written to this phone.
    @Published var savedAt: Date?
    @Published private(set) var canUndo = false
    /// Set by the first change, so the how-to hint can go away.
    @Published private(set) var hasEdited = false
    @Published private(set) var canRedo = false
    @Published private(set) var siteImage: UIImage?
    /// Bumped to make the canvas refit the drawing.
    @Published var fitRequest = 0
    /// Points per metre the plan is drawn at on screen now, kept by the canvas, so a tap's reach can
    /// follow the zoom. Not published: it changes with every pinch.
    var planScale: CGFloat = 40
    /// Where the top of the bottom stack (edit panel, talk bar) is, in window points, so the canvas can
    /// keep the selected wall in view above it.
    @Published var bottomStackTop: CGFloat = 0
    /// Just after the AI check fixed things: "Undo" is offered next to its note until the next edit.
    @Published var aiOffer = false
    /// The AI note's list of what was fixed is open.
    @Published var showingAI = false
    /// The plan being edited now, so the AI check can hand its fixes to it as one undo step.
    private(set) static weak var current: EditorModel?
    /// A screen the type bar asked for; the editor opens it and clears this.
    @Published var request: EditorRequest?

    /// True while the user is drawing around an area with a finger ("+" → Select area).
    @Published var lassoing = false
    /// The area just drawn, waiting to be told what it is.
    @Published var area: ShapeRecognizer.Result?
    /// How the canvas is showing the plan right now, so a finger position can be turned into a plan position.
    var liveViewport = PlanViewport(scale: 40, offset: .zero)
    private var yardWatch: NSObjectProtocol?
    private var spotWatch: NSObjectProtocol?

    let store: ProjectStore
    private var undoStack: [Project] = []
    private var redoStack: [Project] = []
    private var dragSnapshot: Project?
    private var saveTask: Task<Void, Never>?

    init(project: Project, store: ProjectStore) {
        self.project = project
        self.store = store
        self.siteImage = store.siteImage(project)
        PlanNumbers.units = project.planUnits
        restoreUndoHistory()
        // A home edited before rooms followed their walls: put every room's outline, size and area right.
        var synced = false
        for i in self.project.floors.indices where self.project.floors[i].syncRoomsToWalls() { synced = true }
        if synced { store.save(self.project) }
        // A home saved with open walls (an old scan) is finished quietly, so it always has sizes.
        if self.project.floors.contains(where: { $0.needsClosing }), self.project.completePlans() {
            store.save(self.project)
        }
        // The yard is read in the background after a scan; when it lands, this plan takes it in.
        let id = project.id
        yardWatch = NotificationCenter.default.addObserver(forName: .yardChanged, object: nil, queue: .main) { [weak self] note in
            guard (note.object as? UUID) == id else { return }
            Task { @MainActor in self?.adoptYard() }
        }
        // Built-in features found in the scan's video arrive the same way.
        spotWatch = NotificationCenter.default.addObserver(forName: .featuresSpotted, object: nil, queue: .main) { [weak self] note in
            guard (note.object as? UUID) == id else { return }
            Task { @MainActor in self?.adoptSpotted() }
        }
        adoptSpotted()
        EditorModel.current = self
        openAICheck()
        issues = Self.worthALook(self.project.qualityIssues)
        tidyOnOpen()
    }

    // MARK: AI check

    /// The first time a plan is opened after the AI fixed it: Undo is offered, and takes the fixes back
    /// even if the app was closed since.
    private func openAICheck() {
        guard let check = project.aiCheck, check.state == .checked, check.fresh else { return }
        if !check.fixes.isEmpty {
            if undoStack.isEmpty, let before = PlanAICheck.beforeSnapshot(project.id) {
                undoStack = [before]
                updateUndoFlags()
            }
            aiOffer = true
        }
        project.aiCheck?.fresh = false
        store.save(project)
    }

    /// The AI's answer, put on the plan as it is now. One undo step takes every fix back.
    func adoptAIResult(_ reply: AIPlanReply) {
        var after = project
        // Checked against the scan like every automatic step: the AI never undoes what the scanner saw.
        var kept: [String] = []
        let done = after.faithfulStep("the AI check", anchors: ProjectStore.faithfulAnchors(project.id), log: &kept) {
            (p: inout Project) -> [String] in p.applyAIFixes(reply.fixes)
        }
        after.aiCheck = AICheck(state: .checked, at: Date(), fixes: done, doubts: reply.doubts, fresh: false)
        if !done.isEmpty {
            var before = project
            before.aiCheck = AICheck(state: .undone, at: Date())
            hasEdited = true
            undoStack.append(before)
            if undoStack.count > 100 { undoStack.removeFirst() }
            redoStack.removeAll()
            updateUndoFlags()
            aiOffer = true
        }
        project = after
        clampFloor()
        scheduleSave()
    }

    /// What the plan says about its AI check (waiting, no key, failed), as no undo step.
    func setAICheck(_ check: AICheck) {
        project.aiCheck = check
        scheduleSave()
    }

    func checkAIAgain() {
        PlanAICheck.shared.checkAgain(project.id, store: store)
    }

    // MARK: Quality

    /// The first time a home is opened it is tidied, as one step Undo takes back. After that the
    /// user's own changes are left as they made them; the "to fix" list still shows what is wrong.
    private func tidyOnOpen() {
        let key = "tidied.\(project.id.uuidString)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        ProjectStore.writeBackup(project, reason: "before-tidy")
        tidyForQuality(atBuild: true)
    }

    /// Fixes whatever can safely be fixed. One undo step; says how many things were done.
    @discardableResult
    func tidyForQuality(atBuild: Bool) -> Int {
        // An Apple-walls plan is the scanner's own lines: nothing is tidied, squared or joined by itself.
        guard project.builtWith != .appleWalls else { return 0 }
        var tidiedProject = project
        // Checked against the scan: a tidy may square walls and set items flush, never undo what the scanner saw.
        var kept: [String] = []
        let done = tidiedProject.faithfulStep("the tidy", anchors: ProjectStore.faithfulAnchors(project.id), log: &kept) {
            (p: inout Project) -> [String] in p.tidyForQuality(atBuild: atBuild)
        }
        guard !done.isEmpty, tidiedProject != project else { return 0 }
        record()
        project = tidiedProject
        scheduleSave()
        tidied = done
        return done.count
    }


    /// Rooms whose size is an estimate, across every level.
    var approximateRooms: [(floor: Int, room: Room)] { project.approximateRooms }

    /// The user says this room is right as drawn.
    func markRoomCorrect(_ id: UUID) {
        edit { $0.confirmRoom(id) }
        closePanel()
        show("Marked as correct.")
    }

    /// Opens the level a room is on and selects it.
    func showRoom(_ id: UUID, onFloor index: Int) {
        guard project.floors.indices.contains(index) else { return }
        if floorIndex != index { floorIndex = index }
        tool = .select
        selection = .room(id)
    }

    var floor: Floor {
        project.floors.indices.contains(floorIndex) ? project.floors[floorIndex] : Floor(name: "")
    }

    var style: PlanStyle {
        PlanStyle.make(project.template == .mono ? .mono : .colour, accent: UIColor(white: 0.55, alpha: 1),
                       overrides: project.brandTemplate(for: project.template == .mono ? .mono : .colour))
    }

    // MARK: Gaps


    /// Joins two red dots.
    func joinGap(_ a: UUID, _ b: UUID) {
        var ok = false
        edit { f in ok = f.joinEnds(a, b); f.refreshApproximate() }
        closePanel()
        if ok {
            show(floor.isMeasured ? "Gap closed. Check the dashed wall against the house." : "Joined. Close the other red gaps too.")
        }
    }

    /// Joins a red dot to the closest other red dot.
    func joinToNearest(_ id: UUID) {
        let ends = floor.openEnds
        guard let me = ends.first(where: { $0.vertexID == id }),
              let other = ends.filter({ $0.vertexID != id })
                .min(by: { $0.position.distance(to: me.position) < $1.position.distance(to: me.position) }) else {
            show("There's no other loose end to join to. Run it on to the next wall, or draw the missing wall.")
            return
        }
        joinGap(id, other.vertexID)
    }

    /// Runs a loose wall end on until it meets the wall in front of it.
    func runOn(_ id: UUID) {
        var ok = false
        edit { f in
            ok = f.extendEnd(id, maxGap: 8)
            if ok { f.adoptNewRooms(); f.refreshApproximate() }
        }
        closePanel()
        if !ok { discardNoOp(); show("There's no wall in front of that end.") }
    }

    /// Closes every gap it can on this level. What it adds is a guess, drawn dashed.
    func closeGaps() {
        var closed = 0
        edit { f in
            closed = f.autoClose(maxGap: 6)
            f.completePlan()
        }
        closePanel()
        if closed == 0 {
            discardNoOp()
            show(floor.needsClosing ? "Couldn't close the gaps. Tap two red dots to join them, or draw the missing wall."
                                    : "There are no gaps to close.")
        } else if floor.isMeasured {
            show("Gaps closed. Dashed walls are the app's guess: check them against the house.")
        } else {
            show("Closed \(closed). Some gaps are left: tap two red dots to join them.")
        }
    }

    private func discardNoOp() {
        if undoStack.last == project {
            undoStack.removeLast()
            canUndo = !undoStack.isEmpty
        }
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
            hasEdited = true
            aiOffer = false
            undoStack.append(snap)
            redoStack.removeAll()
            updateUndoFlags()
            scheduleSave()
        }
        dragSnapshot = nil
    }

    private func record() {
        hasEdited = true
        aiOffer = false
        undoStack.append(project)
        if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack.removeAll()
        updateUndoFlags()
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        aiOffer = false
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

    /// After every change: the model is checked and put right if an edit left it broken, and rooms
    /// are numbered across the whole home (one Bed 1, not one per floor).
    private func settleAfterEdit() {
        var checked = project
        let mended = checked.repairIntegrity()
        // Said once, quietly: Undo takes the whole edit back if the repair is not what was wanted.
        if mended > 0 { show("Tidied the plan after that change. Undo to go back.") }
        checked.renumberRoomsAcrossLevels()
        if checked != project { project = checked }
        PlanNumbers.units = project.planUnits
        keepUndoHistory()
        issues = Self.worthALook(project.qualityIssues)
    }

    /// Undo steps kept while the app is open, by home, so leaving the plan and coming back does not
    /// throw them away. The last 25 steps are kept.
    private static var keptUndo: [UUID: [Project]] = [:]
    private static var keptRedo: [UUID: [Project]] = [:]

    private func keepUndoHistory() {
        EditorModel.keptUndo[project.id] = Array(undoStack.suffix(25))
        EditorModel.keptRedo[project.id] = Array(redoStack.suffix(25))
    }

    private func restoreUndoHistory() {
        guard undoStack.isEmpty, redoStack.isEmpty else { return }
        undoStack = EditorModel.keptUndo[project.id] ?? []
        redoStack = EditorModel.keptRedo[project.id] ?? []
        updateUndoFlags()
    }

    private func scheduleSave() {
        settleAfterEdit()
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, let self else { return }
            self.store.save(self.project)
            self.savedAt = Date()
        }
    }

    func saveNow() {
        saveTask?.cancel()
        store.save(project)
        savedAt = Date()
    }

    func show(_ message: String) {
        toast = message
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if self?.toast == message { self?.toast = nil }
        }
    }

    // MARK: Whole-home actions

    /// Rebuilds the scan into a new home and leaves this one as it is.
    func rebuildAsCopy() {
        saveNow()
        if store.rebuildAsCopy(project.id) != nil {
            show("A rebuilt copy is on the home screen.")
        } else {
            show(store.lastRebuildRefusal ?? "The original scan couldn't be read.")
        }
    }

    /// Makes the plan again from the stored scan with every current rule: straighten walls and fixtures,
    /// join near ends, clear slivers, open-plan rules, stairs, then the AI check (by itself, when online).
    /// The plan as it was is one Undo step. With `keepEdits`, the names, text, measurements and hand-drawn
    /// sections you made are carried onto the new plan; the walls and fixtures are made fresh.
    func rebuildFromScan(keepEdits: Bool = false) {
        guard store.hasScan(project.id) else {
            show(Self.noScanMessage)
            return
        }
        saveNow()
        let old = project
        record()
        if var rebuilt = store.rebuildFromScan(project.id) {
            if keepEdits { Self.carryEdits(from: old, onto: &rebuilt) }
            // Already finished by the store: gaps closed, estimated rooms marked.
            project = rebuilt
            clampFloor()
            selection = nil
            fitRequest += 1
            show(keepEdits ? "Plan rebuilt. Your names, text and measurements are kept. Undo takes it back." : "Plan rebuilt from the original scan. Undo takes it back.")
            scheduleSave()
            // A rebuilt plan is tidied like a new one, as its own undo step.
            tidyForQuality(atBuild: true)
            // Then the AI check looks again, when there is signal, at the plan as it is now.
            saveNow()
            PlanAICheck.shared.checkAgain(project.id, store: store)
        } else {
            _ = undoStack.popLast()
            updateUndoFlags()
            show(store.lastRebuildRefusal ?? "The original scan couldn't be read.")
        }
    }

    /// Everything that blocks export stays; of the rest, only the few that matter most are kept as a small
    /// "worth a look" list. The app fixes the others itself.
    /// What the editor asks about: never the same kind of thing twice (one at a time; the next comes once it is
    /// settled), and at most two questions that don't block export. The rest the app has settled or lets be.
    static func worthALook(_ found: [PlanIssue]) -> [PlanIssue] {
        // Anything already answered or settled on the scan's review is never asked again here.
        let settled = SettledQuestions.all
        let all = found.filter { !settled.contains($0.id) }
        var kinds = Set<PlanIssue.Kind>()
        let blockers = all.filter(\.isBlocker).filter { kinds.insert($0.kind).inserted }
        let rank: [PlanIssue.Kind: Int] = [.oversizedRoom: 0, .areaMismatch: 1, .scaleOff: 2, .badRoomShape: 3, .overlappingRooms: 4,
                                           .openEnd: 5, .crossingWalls: 6]
        let rest = all.filter { !$0.isBlocker }
            .sorted { (rank[$0.kind] ?? 9) < (rank[$1.kind] ?? 9) }
            .filter { kinds.insert($0.kind).inserted }
        return blockers + Array(rest.prefix(2))
    }

    static let noScanMessage = "This plan has no stored scan data (it was made by hand, or before scans were saved), so it can't be rebuilt. Scan the property again to get the latest fixes."

    /// Names, kinds, text, measurements and hand-drawn sections from `old`, matched by position.
    static func carryEdits(from old: Project, onto new: inout Project) {
        for fi in new.floors.indices where old.floors.indices.contains(fi) {
            let was = old.floors[fi]
            for r in new.floors[fi].rooms where !r.isSection {
                let poly = new.floors[fi].polygon(of: r)
                guard poly.count >= 3 else { continue }
                let centre = Geometry.centroid(poly)
                guard let match = was.rooms.first(where: { !$0.isSection && Geometry.contains(was.polygon(of: $0), centre) }) else { continue }
                if match.kind != r.kind { new.floors[fi].setKind(match.kind, of: r.id) }
                if !match.name.isEmpty, !PlanNames.isAutomatic(match.name),
                   let i = new.floors[fi].rooms.firstIndex(where: { $0.id == r.id }) {
                    new.floors[fi].rooms[i].name = match.name
                }
            }
            new.floors[fi].labels = was.labels
            new.floors[fi].dimensions = was.dimensions
            for s in was.rooms where s.isSection { new.floors[fi].rooms.append(s) }
            for v in was.vertices where !new.floors[fi].vertices.contains(where: { $0.id == v.id }) {
                let used = was.rooms.contains { $0.isSection && $0.vertexIDs.contains(v.id) }
                if used { new.floors[fi].vertices.append(v) }
            }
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

    /// A storage cage or car space on another level: its own labelled block with a size to type.
    func addSeparateArea(_ title: String, width: Double, depth: Double) {
        var added = project.floors.count
        editProject { p in added = p.addSeparateArea(named: title, width: width, depth: depth) }
        floorIndex = min(added, project.floors.count - 1)
        show("\(title) added. Tap it to type its size.")
    }

    /// Moves this level up or down the list (Ground, First…). Undoable.
    func moveFloor(by step: Int) {
        let i = floorIndex
        var landed = i
        editProject { landed = $0.moveLevel(at: i, by: step) }
        floorIndex = landed
    }

    /// Folds this level into another, for a floor the scan split in two. Undoable.
    func mergeFloor(into target: Int) {
        let i = floorIndex
        var landed = target
        editProject { landed = $0.mergeLevel(at: i, into: target) }
        floorIndex = landed
        show("Levels combined. Undo to separate them again.")
    }

    func deleteFloor() {
        guard project.floors.count > 1 else { return }
        let i = floorIndex
        let name = project.floors[i].name
        editProject { $0.floors.remove(at: i) }
        floorIndex = max(0, i - 1)
        offerUndo(UndoLabels.removed(name))
    }

    func setSiteImage(_ image: UIImage?) {
        if let image { store.saveSiteImage(image, for: project.id) }
        siteImage = image
    }

    // MARK: Menus

    /// The one edit panel, under the plan. Nothing ever opens over the plan itself.
    var panel: EditorPanel? {
        if showTools { return .tools }
        if showMore { return .more }
        if showAddMenu { return .add }
        guard showPopover, let selection else { return nil }
        switch selection {
        case .room(let id): return .room(id)
        case .wall(let id): return .wall(id)
        case .opening(let id): return .opening(id)
        case .icon(let id): return .icon(id)
        case .label(let id): return .label(id)
        case .dimension(let id): return .dimension(id)
        case .vertex(let id): return .vertex(id)
        }
    }

    func toggleTools() {
        let open = !showTools
        closePanel()
        help = nil
        tool = .select
        showTools = open
    }

    /// A spot to add things at when nothing was pressed: the middle of the plan.
    var planCentre: Point2 {
        guard let b = floor.bounds else { return .zero }
        return (b.min + b.max) / 2
    }

    /// Draws a section the user dragged out, then opens it to be named.
    func addSection(from start: Point2, to end: Point2) -> UUID? {
        var newID: UUID?
        let name = sectionName
        edit { newID = $0.addSection(from: start, to: end, name: name) }
        if newID == nil { undoDiscard(); show("Drag a bigger box for the section.") }
        sectionName = "Garage"
        return newID
    }

    /// Names a section from its chips: Garage, Carport, Store, Void…
    func nameSection(_ id: UUID, _ name: String) {
        edit { f in
            guard let i = f.rooms.firstIndex(where: { $0.id == id }) else { return }
            f.rooms[i].name = name
            f.rooms[i].kind = Floor.sectionKind(forName: name)
            // Outdoor names draw in the outdoor style with a size; the rest stay shaded sections.
            let outdoor = Floor.isOutdoorKind(f.rooms[i].kind)
            if outdoor != (f.rooms[i].outdoorArea == true) {
                f.rooms[i].outdoorArea = outdoor ? true : nil
                f.rooms[i].showSize = outdoor
            }
        }
    }

    // MARK: Walls: move, line up, straighten

    /// A wall waiting for "Line up with…": the next wall tapped is the one it lines up with.
    @Published var liningUp: UUID?

    /// Move only the tapped piece of a wall, not the whole straight run it belongs to.
    @Published var partOnly = false

    /// Moves a wall sideways by a typed distance, keeping it parallel. The whole straight run moves
    /// unless "This part only" is on.
    func moveWall(_ id: UUID, by distance: Double) {
        var ok = false
        let part = partOnly
        edit { ok = part ? $0.moveWall(id, by: distance) : $0.moveRun(id, by: distance) }
        if !ok { undoDiscard() }
    }

    /// Moves `id` sideways until it sits on the same line as `other`.
    func lineUp(_ id: UUID, with other: UUID) {
        liningUp = nil
        guard id != other, let w = floor.wall(id), let o = floor.wall(other),
              case let (a, b)? = floor.ends(of: w), case let (p, q)? = floor.ends(of: o) else { return }
        let dir = (b - a).normalized
        guard abs((q - p).normalized.dot(dir)) > 0.94 else {
            show("Those walls run different ways. Pick a wall that runs the same way.")
            return
        }
        let distance = (((p + q) / 2) - a).dot(dir.perpendicular)
        guard abs(distance) > 0.001 else { show("Those walls are already lined up."); return }
        moveWall(id, by: distance)
        show("Lined up.")
    }

    func straighten(wall id: UUID) {
        var n = 0
        edit { n = $0.straighten(only: id) }
        if n == 0 { undoDiscard(); show("That wall is already straight.") }
    }

    /// Straightens the walls, then clears what the straightening can't mean: loose bits of wall that
    /// join nothing, ends that nearly meet, tiny leftover pieces. Says plainly what is left.
    func straightenAll() {
        var n = 0, tidied = 0
        edit { f in
            n = f.straighten(within: 5)
            tidied = f.cleanLeftovers() + f.autoJoinNearEnds()
        }
        let left = floor.openEnds.count
        var line: String
        if n == 0 && tidied == 0 {
            undoDiscard()
            line = "The walls are already straight."
        } else {
            var parts: [String] = []
            if n > 0 { parts.append("straightened \(n) \(n == 1 ? "wall" : "walls")") }
            if tidied > 0 { parts.append("cleared \(tidied) leftover \(tidied == 1 ? "piece" : "pieces")") }
            line = parts.joined(separator: " and ").capitalizedFirst + "."
        }
        if left > 0 { line += " \(left) loose \(left == 1 ? "end is" : "ends are") still open; the AI check settles those when there is signal." }
        show(line)
    }

    /// Squares every fixture, joinery piece, cupboard, appliance and sanitary fitting to its wall.
    /// `rooms` limits it to those rooms; nil does the whole level.
    func straightenFixtures(in rooms: Set<UUID>? = nil) {
        var n = 0
        edit { n = $0.straightenFixtures(in: rooms) }
        if n == 0 { undoDiscard(); show("The fixtures are already straight.") } else { show("Straightened \(n) \(n == 1 ? "fixture" : "fixtures"). Undo if one was meant to be crooked.") }
    }

    /// The Fixtures and Furniture switches. They hide without deleting.
    func setShow(fixtures: Bool? = nil, furniture: Bool? = nil) {
        editProject { $0.setShow(fixtures: fixtures, furniture: furniture) }
        store.rememberChoices(from: project)
    }

    func closePanel() {
        if !under.isEmpty { under = [] }
        liningUp = nil
        showTools = false
        showMore = false
        showAddMenu = false
        showPopover = false
        selection = nil
    }

    func toggleMore() {
        let open = !showMore
        closePanel()
        help = nil
        showMore = open
    }

    func openPopover(for selection: PlanSelection, at point: CGPoint) {
        self.selection = selection
        popoverAnchor = point
        showAddMenu = false
        showMore = false
        showTools = false
        help = nil
        showPopover = true
    }

    func closePopover() {
        showPopover = false
        selection = nil
    }

    func openAddMenu(at plan: Point2, screen: CGPoint) {
        selection = nil
        showPopover = false
        showMore = false
        help = nil
        addPoint = plan
        popoverAnchor = screen
        showAddMenu = true
    }

    /// Adds something at a point from the press-and-hold menu, then opens its edit menu.
    func add(_ kind: AddKind, at p: Point2, anchor: CGPoint) {
        showAddMenu = false
        switch kind {
        case .door, .window, .opening:
            var newID: UUID?
            let k: OpeningKind
            switch kind {
            case .door: k = .door
            case .window: k = .window
            default: k = .opening
            }
            // A tap on or near a wall finds it: about 40 points on screen at any zoom, and never less than 1.2 m.
            let reach = max(1.2, Double(40 / max(planScale, 1)))
            edit { newID = $0.addOpening(k, near: p, within: reach) }
            if let newID {
                openSoon(.opening(newID), anchor)
            } else {
                undoDiscard()
                let nearWall = floor.walls.contains { w in
                    guard !w.isDivider, case let (a, b)? = floor.ends(of: w) else { return false }
                    return Geometry.distance(from: p, toSegment: a, b) <= reach
                }
                show(nearWall
                     ? "There's already a door or window there. Tap another part of the wall."
                     : "Tap on a wall to add a door or window.")
            }
        case .roomName:
            var newID: UUID?
            edit { newID = $0.addRoom(at: p) }
            if let newID {
                openSoon(.room(newID), anchor)
            } else if let existing = floor.room(containing: p) {
                undoDiscard()
                openSoon(.room(existing.id), anchor)
            } else {
                undoDiscard()
                show("The walls don't close around that spot. Draw the missing wall first.")
            }
        case .text:
            let label = TextLabel(text: "Label", position: p)
            edit { $0.labels.append(label) }
            openSoon(.label(label.id), anchor)
        case .fixture(let symbol):
            let item = FixtureSymbols.item(symbol)
            var icon = PlacedIcon(symbol: symbol, position: p, width: item?.width ?? 0.8, depth: item?.depth ?? 0.8)
            // Exactly one thing is added. If its kind is switched off, this one is shown anyway;
            // switching the whole kind back on (which used to happen here) brought every hidden one back.
            if !icon.isShown(fixtures: project.showFixtures, furniture: project.showFurniture) { icon.pinned = true }
            edit { $0.icons.append(icon) }
            openSoon(.icon(icon.id), anchor)
        }
    }

    /// Opens the next menu after the current one has finished closing.
    private func openSoon(_ sel: PlanSelection, _ anchor: CGPoint) {
        selection = sel
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            self.openPopover(for: sel, at: anchor)
        }
    }

    /// Puts the plan back after an edit that failed halfway, and drops its undo step.
    private func undoDiscardTo(_ before: Project) {
        project = before
        if undoStack.last == before {
            undoStack.removeLast()
            updateUndoFlags()
        }
    }

    /// Drops the undo step recorded for an edit that turned out to change nothing.
    func undoDiscard() {
        if undoStack.last == project {
            undoStack.removeLast()
            updateUndoFlags()
        }
    }

    // MARK: Type bar

    /// Carries out what was typed. Returns true when it was understood, so the field can clear.
    /// Several changes in one message ("remove cupboards, remove stairs, add swinging doors") are run
    /// one by one, and the card under the plan says what each did.
    @discardableResult
    func run(_ text: String) -> Bool {
        help = nil
        // An area was just selected: the words say what goes there.
        if let done = runArea(text) { return done }
        let parts = CommandParser.pieces(text)
        if parts.count > 1 {
            runSeveral(parts)
            return true
        }
        return runOne(parts.first ?? text)
    }

    /// One command, as the type bar has always run it.
    @discardableResult
    private func runOne(_ text: String) -> Bool {
        help = nil
        closePanel()
        let command = CommandParser.parse(text)
        // A room that isn't there: ask which one, and re-run the same sentence with the answer.
        var remake: (String) -> String = { _ in text }
        let noRoom: (String) -> Bool = { name in
            let rooms = self.floor.rooms.filter { !$0.name.isEmpty }.prefix(10)
            self.help = CommandHelp(text: "There's no room called \"\(name)\". Which room?",
                                    options: rooms.map { CommandHelp.Option(label: $0.name, command: remake($0.name)) })
            return true
        }
        let number: (Double) -> String = { PlanText.trim2($0) }
        switch command {
        case .rename(_, let newName): remake = { "rename \($0) to \(newName)" }
        case .setWidth(_, let m): remake = { "make \($0) \(number(m)) m wide" }
        case .setDepth(_, let m): remake = { "make \($0) \(number(m)) m deep" }
        case .setSize(_, let w, let d): remake = { "make \($0) \(number(w)) x \(number(d))" }
        case .addItems(let count, let key, _): remake = { "add \(count) \(key) in \($0)" }
        case .removeItems(let key, _): remake = { "remove \(key) from \($0)" }
        case .deleteDoor: remake = { "delete \($0) door" }
        case .straightenFixtures: remake = { "straighten all \($0) fixtures" }
        case .split(_, let parts, let names):
            remake = { names.isEmpty ? "split \($0) in \(parts == 3 ? "three" : "two")" : "split \($0) into \(names.joined(separator: " and "))" }
        default: break
        }
        switch command {
        case .rename(let name, let newName):
            guard let room = CommandParser.findRoom(name, in: floor) else { return noRoom(name) }
            let old = room.name
            guard !newName.trimmingCharacters(in: .whitespaces).isEmpty else { show("A room needs a name."); return false }
            edit { f in if let i = f.rooms.firstIndex(where: { $0.id == room.id }) { f.rooms[i].name = newName } }
            show("\(old) is now \(newName).")
        case .setWidth(let name, let m), .setDepth(let name, let m):
            guard let room = CommandParser.findRoom(name, in: floor) else { return noRoom(name) }
            let horizontal: Bool = { if case .setWidth = command { return true } else { return false } }()
            var ok = false
            edit { ok = $0.setRoomExtent(room.id, horizontal: horizontal, to: m) }
            if !ok { undoDiscard(); show("Couldn't resize \(room.name). Tap one of its walls and type the length instead."); return false }
            show(String(format: "%@ is now %.2f m %@. Internal size updated.", room.name, m, horizontal ? "wide" : "deep"))
        case .setSize(let name, let w, let d):
            guard let room = CommandParser.findRoom(name, in: floor) else { return noRoom(name) }
            var ok = false
            edit { f in ok = f.setRoomExtent(room.id, horizontal: true, to: w) && f.setRoomExtent(room.id, horizontal: false, to: d) }
            if !ok { undo(); show("Couldn't resize \(room.name). Tap one of its walls and type the length instead."); return false }
            show(String(format: "%@ set to %.2f x %.2f m. Rooms beyond it moved.", room.name, w, d))
        case .toggle(let what, let on):
            editProject { p in
                switch what {
                case .furniture: p.setShow(furniture: on)
                case .fixtures: p.setShow(fixtures: on)
                case .internalSize: p.showInternalSize = on
                case .roomSizes:
                    for f in p.floors.indices { for r in p.floors[f].rooms.indices { p.floors[f].rooms[r].showSize = on } }
                }
            }
            let names: [PlanToggle: String] = [.furniture: "furniture", .fixtures: "fixtures", .internalSize: "internal size", .roomSizes: "room sizes"]
            show((on ? "Showing " : "Hiding ") + (names[what] ?? ""))
        case .template(let t):
            editProject { $0.template = t }
            show(t.title)
        case .closeGaps:
            closeGaps()
        case .undo:
            guard canUndo else { show("Nothing to undo."); return true }
            undo()
            show("Undone.")
        case .export: request = .export
        case .site: request = .site
        case .siteOn:
            if project.site.source == .none {
                // No site yet: open the site plan straight into satellite.
                request = .siteSatellite
            } else {
                editProject { $0.site.showOnPlan = true }
                show("Site plan on.")
            }
        case .siteOff:
            editProject { $0.site.showOnPlan = false }
            show("Site plan off.")
        case .addItems(let count, let key, let name):
            guard let room = CommandParser.findRoom(name, in: floor), let item = CommandParser.catalogue[key] else { return noRoom(name) }
            let index = floorIndex
            var placed = 0
            editProject { p in
                let had = Set(p.floors[index].icons.map(\.id))
                placed = p.floors[index].addItems(key, count: count, in: room.id)
                // What was asked for shows even if its kind is switched off; nothing else comes back with it.
                let fixtures = p.showFixtures, furniture = p.showFurniture
                for i in p.floors[index].icons.indices where !had.contains(p.floors[index].icons[i].id) {
                    if !p.floors[index].icons[i].isShown(fixtures: fixtures, furniture: furniture) {
                        p.floors[index].icons[i].pinned = true
                    }
                }
            }
            guard placed > 0 else { undoDiscard(); show("Couldn't fit that in \(room.name)."); return false }
            show("Added \(placed) \(placed == 1 ? item.singular : item.plural) to \(room.name). Drag to place \(placed == 1 ? "it" : "them").")
        case .removeItems(let key, let name):
            guard let item = CommandParser.catalogue[key] else { help = genericHelp; return true }
            var roomID: UUID?
            if let name {
                guard let room = CommandParser.findRoom(name, in: floor) else { return noRoom(name) }
                roomID = room.id
            }
            var removed = 0
            edit { removed = $0.removeItems(key, in: roomID) }
            if removed == 0 { undoDiscard(); show("No \(item.plural) to remove."); return false }
            show("Removed \(removed) \(removed == 1 ? item.singular : item.plural).")
        case .walkthrough: request = .model3D
        case .straightenWalls: straightenAll()
        case .straightenFixtures(let name):
            if name.isEmpty {
                straightenFixtures()
            } else {
                let found = CommandParser.findRooms(name, in: floor)
                guard !found.isEmpty else { return noRoom(name) }
                straightenFixtures(in: Set(found.map(\.id)))
            }
        case .addOpening(let kind, let front):
            closePanel()
            tool = kind == .window ? .window : .door
            show(front ? "Tap the outside wall where the front door goes." : tool.hint)
        case .addMenu:
            help = CommandHelp(text: "Add what?", options: ["add door", "add front door", "add window", "add shape", "add text"].map { CommandHelp.Option(label: $0, command: $0) })
        case .deleteDoor(let name):
            guard let room = CommandParser.findRoom(name, in: floor) else { return noRoom(name) }
            var ok = false
            edit { ok = $0.deleteDoor(in: room.id) }
            if !ok { undoDiscard(); show("\(room.name) has no door on its walls."); return false }
            show("\(room.name) door deleted.")
        case .section(let name):
            closePanel()
            sectionName = name
            tool = .section
        case .shape(let symbol):
            closePanel()
            add(.fixture(symbol), at: planCentre, anchor: .zero)
            show("Added in the middle of the plan. Drag it into place; drag the round handle to turn it.")
        case .text(let words):
            closePanel()
            let label = TextLabel(text: words, position: planCentre)
            edit { $0.labels.append(label) }
            selection = .label(label.id)
            showPopover = true
            show("Text added in the middle of the plan. Drag it into place.")
        case .split(let name, let parts, let names):
            guard let room = CommandParser.findRoom(name, in: floor) else { return noRoom(name) }
            var made: [UUID] = []
            edit { made = $0.splitRoom(room.id, into: parts, names: names) }
            if made.count < 2 { undoDiscard(); show("Couldn't split \(room.name). Tap it, then Split room, and drag the line yourself."); return false }
            let labels = made.compactMap { id in floor.rooms.first { $0.id == id }?.name }
            show("Split into \(labels.joined(separator: ", ")). The dashed lines aren't printed.")
        case .unknownItem(let count, let word, let room):
            let near = CommandParser.nearestItems(word)
            help = CommandHelp(text: "I don't know \"\(word)\". Did you mean:", options: near.compactMap { key in
                guard let item = CommandParser.catalogue[key] else { return nil }
                return CommandHelp.Option(label: item.singular.prefix(1).uppercased() + item.singular.dropFirst(),
                                          command: "add \(count) \(key) in \(room)")
            })
        case .unknown:
            askForHelp(text)
        }
        return true
    }

    /// Runs each part the type bar understands, in order (a door or window, which waits for a tap on a
    /// wall, goes last), then says per part what was done and what wasn't understood. Parts it doesn't
    /// understand go to the AI, when the app has it, to be put as the type bar's own commands.
    private func runSeveral(_ parts: [String], readByAI: Bool = false) {
        closePanel()
        let waits: (String) -> Bool = { part in
            if case .addOpening = CommandParser.parse(part) { return true }
            return false
        }
        var lines: [String] = []
        var unknown: [String] = []
        for part in parts.filter({ !waits($0) }) + parts.filter(waits) {
            switch CommandParser.parse(part) {
            case .unknown, .unknownItem:
                unknown.append(part)
            default:
                lines.append(runQuietly(part))
            }
        }
        if !unknown.isEmpty, !readByAI, CommandAI.canAskClaude {
            let quoted = unknown.map { "\"" + $0 + "\"" }.joined(separator: ", ")
            report(lines, unknown: [], footer: "Working out: " + quoted + "…")
            let rooms = floor.rooms.map(\.name).filter { !$0.isEmpty }
            Task { @MainActor in
                let commands = await CommandAI.commands(for: unknown.joined(separator: "\n"), rooms: rooms)
                var more: [String] = []
                for command in commands { more.append(self.runQuietly(command)) }
                self.report(lines + more, unknown: commands.isEmpty ? unknown : [],
                            footer: commands.isEmpty ? nil : "Read as: " + commands.joined(separator: "; "))
            }
            return
        }
        report(lines, unknown: unknown, footer: readByAI ? "Read as: " + parts.joined(separator: "; ") : nil)
    }

    /// Runs one understood command and returns what it did, in a line.
    private func runQuietly(_ part: String) -> String {
        toast = nil
        help = nil
        _ = runOne(part)
        var said = help?.text ?? toast ?? "Done."
        if said.hasSuffix(" Which room?") { said = String(said.dropLast(" Which room?".count)) }
        help = nil
        return "\(part): \(said)"
    }

    /// The card under the plan: one line per part, then what wasn't understood.
    private func report(_ lines: [String], unknown: [String], footer: String?) {
        var text = lines
        if !unknown.isEmpty {
            let quoted = unknown.map { "\"" + $0 + "\"" }.joined(separator: ", ")
            text.append("Didn't understand: " + quoted + ". You can type things like:")
        }
        if let footer { text.append(footer) }
        toast = nil
        help = CommandHelp(text: text.joined(separator: "\n"),
                           options: unknown.isEmpty ? [] : CommandParser.examples.map { CommandHelp.Option(label: $0, command: $0) })
    }

    private var genericHelp: CommandHelp {
        CommandHelp(text: "I didn't understand that. You can type things like:",
                    options: CommandParser.examples.map { CommandHelp.Option(label: $0, command: $0) })
    }

    /// Nothing matched. On iPhones with Apple's on-device model, ask it to reword the sentence into
    /// something the type bar knows, and offer that to tap. It is never run without the tap.
    private func askForHelp(_ text: String) {
        let rooms = floor.rooms.map(\.name).filter { !$0.isEmpty }
        // With the app's AI: the sentence is put as the type bar's own commands, which are then run. The
        // AI never changes the plan itself; only those commands do.
        if CommandAI.canAskClaude {
            show("Working it out…")
            Task { @MainActor in
                let commands = await CommandAI.commands(for: text, rooms: rooms)
                if self.toast == "Working it out…" { self.toast = nil }
                if commands.isEmpty {
                    self.help = self.genericHelp
                } else {
                    self.runSeveral(commands, readByAI: true)
                }
            }
            return
        }
        guard CommandAI.isAvailable else { help = genericHelp; return }
        show("Thinking…")
        Task { @MainActor in
            if let suggestion = await CommandAI.rewrite(text, rooms: rooms) {
                self.help = CommandHelp(text: "Did you mean:", options: [CommandHelp.Option(label: suggestion, command: suggestion)])
            } else {
                self.help = self.genericHelp
            }
            if self.toast == "Thinking…" { self.toast = nil }
        }
    }

    /// Sets a room's width (across the page) and depth (down it) in one undo step. The far walls move
    /// out or in, taking everything beyond with them, like "make Living 5.2 x 4.5" in the type bar.
    @discardableResult
    func setRoomSize(_ id: UUID, width: Double, depth: Double) -> Bool {
        guard let room = floor.rooms.first(where: { $0.id == id }) else { return false }
        guard width >= 0.3, depth >= 0.3 else { show("Enter both sizes in metres."); return false }
        let before = project
        var ok = false
        edit { f in
            ok = f.setRoomExtent(id, horizontal: true, to: width) && f.setRoomExtent(id, horizontal: false, to: depth)
            if ok { f.confirmRoom(id) }
        }
        if !ok {
            undoDiscardTo(before)
            show("Couldn't resize \(room.name). Tap one of its walls and type the length instead.")
            return false
        }
        if project == before { undoDiscard(); return true }
        show("\(room.name) is now \(PlanText.size(width, depth)). Rooms beyond it moved.")
        return true
    }

    /// Current width (across the page) and depth (down it) of a room, as the size fields show them.
    func roomExtent(_ id: UUID) -> (width: Double, depth: Double)? {
        guard let room = floor.rooms.first(where: { $0.id == id }) else { return nil }
        let poly = floor.polygon(of: room)
        guard poly.count >= 3 else { return nil }
        let xs = poly.map(\.x), ys = poly.map(\.y)
        return (xs.max()! - xs.min()!, ys.max()! - ys.min()!)
    }

    /// Puts every dragged room name back in its automatic spot.
    func resetLabelPositions() {
        editProject { p in for i in p.floors.indices { p.floors[i].resetLabelPositions() } }
        show("Room names back in their best spots.")
    }

    /// Makes a room a Bed, Bath, Kitchen and so on in one step. Its name follows, numbered with the others.
    func setRoomKind(_ id: UUID, _ kind: RoomKind) {
        edit { f in
            guard let i = f.rooms.firstIndex(where: { $0.id == id }) else { return }
            f.rooms[i].kind = kind
            f.rooms[i].name = ""
            f.rooms[i].showSize = kind.showsSizeByDefault
            f.renumberRooms()
        }
    }

    /// Splits a room along a line the user dragged. The line is a divider: it never prints.
    @discardableResult
    func splitRoom(from start: Point2, to end: Point2) -> UUID? {
        let mid = (start + end) / 2
        guard let room = floor.room(containing: mid) ?? floor.room(containing: start) ?? floor.room(containing: end) else {
            show("Drag the line across a room, from one wall to the other.")
            return nil
        }
        if outsideSplit {
            // "Part of this is outside": a real wall along the line, and the smaller part becomes a balcony.
            outsideSplit = false
            var outer: UUID?
            edit { f in outer = f.splitOffOutdoor(room.id, from: start, to: end) }
            guard let outer else {
                undoDiscard()
                show("Couldn't cut the room there. Drag the line from one wall right across to the other.")
                return nil
            }
            show("The outside part is now a balcony and is left out of the internal size. Use + to put the door on the new wall.")
            selection = .room(outer)
            showPopover = true
            return outer
        }
        var made: (divider: UUID, rooms: [UUID])?
        edit { f in made = f.splitRoom(room.id, from: start, to: end) }
        guard let made else {
            undoDiscard()
            show("Couldn't split \(room.name) there. Drag from one wall right across to another.")
            return nil
        }
        let names = made.rooms.compactMap { id in floor.rooms.first { $0.id == id }?.name }
        show("Split into \(names.joined(separator: " and ")). The dashed line isn't printed.")
        return made.rooms.last
    }

    /// Splits a room straight across its middle, from the room panel.
    func splitRoomAcross(_ id: UUID) {
        var made: (divider: UUID, rooms: [UUID])?
        edit { f in made = f.splitRoomAcross(id) }
        guard let made else { undoDiscard(); show("Couldn't split that room. Use Split room and drag the line yourself."); return }
        let names = made.rooms.compactMap { id in floor.rooms.first { $0.id == id }?.name }
        show("Split into \(names.joined(separator: " and ")). Drag the dashed line's ends to move it.")
        if let new = made.rooms.last { selection = .room(new); showPopover = true }
    }

    /// What the scan's mesh added to the plan and still wants a yes or no on.
    var meshChecks: [PlanChecksBox.Row] { PlanChecksBox.rows(in: project.floors, level: floorIndex) }

    func resolveCheck(_ row: PlanChecksBox.Row, keep: Bool) {
        guard project.floors.indices.contains(row.floor) else { return }
        if !keep, let target = row.target, let t = project.floors.firstIndex(where: { $0.id == target }) {
            var landed = t
            editProject { project in
                project.floors[row.floor].removeCheck(row.id)
                landed = project.mergeLevel(at: row.floor, into: t)
            }
            floorIndex = landed
            selection = nil
            show("Levels combined. Undo to separate them again.")
            return
        }
        // "Type size" for a balcony the app couldn't measure: its panel opens with the size ready to type.
        let sizing = keep && row.typesSize ? project.floors[row.floor].checks?.first(where: { $0.id == row.id })?.roomID : nil
        editProject { project in
            if keep {
                project.floors[row.floor].keepCheck(row.id)
            } else {
                project.floors[row.floor].removeCheck(row.id)
            }
        }
        selection = nil
        if let room = sizing {
            showRoom(room, onFloor: row.floor)
            sizeTapped = true
            show("Type its length and width.")
        }
    }

    /// A robe, pantry, linen or cupboard put in by hand along the room's longest free wall, selected
    /// so it can be dragged or stretched. Shown even when fixed items are switched off.
    func addBuiltIn(_ symbol: String, inRoom id: UUID) {
        var made: UUID?
        let fixtures = project.showFixtures, furniture = project.showFurniture
        edit { f in
            made = f.addBuiltIn(symbol, inRoom: id)
            if let m = made, let i = f.icons.firstIndex(where: { $0.id == m }), !f.icons[i].isShown(fixtures: fixtures, furniture: furniture) {
                f.icons[i].pinned = true
            }
        }
        guard let added = made else {
            undoDiscard()
            show("There's no free stretch of wall for it. Add it from the Edit menu and drag it into place.")
            return
        }
        selection = .icon(added)
        show("Added. Drag it along the wall, or pull a round grip to size it.")
    }

    func dismissOpenPlanNote() {
        setQuietly { $0.openPlanNote = nil }
    }

    /// A part of the scan the app couldn't place by itself, waiting for this level.
    var waitingPiece: LoosePiece? {
        let pieces = project.loosePieces ?? []
        return pieces.first { $0.level == floor.level } ?? pieces.first
    }

    func placedLoosePiece(_ id: UUID) {
        setQuietly { p in
            p.loosePieces?.removeAll { $0.id == id }
            if p.loosePieces?.isEmpty == true { p.loosePieces = nil }
        }
    }

    /// Saves a room's name and size together, as one undo step.
    func saveRoom(_ id: UUID, name: String, length: Double?, width: Double?) {
        guard let room = floor.rooms.first(where: { $0.id == id }) else { return }
        let before = project
        let n = name.trimmingCharacters(in: .whitespaces)
        var ok = true
        edit { f in
            if !n.isEmpty, let i = f.rooms.firstIndex(where: { $0.id == id }), f.rooms[i].name != n {
                f.rooms[i].name = n
                if let kind = PlanNames.kind(forName: n) { f.rooms[i].kind = kind }
            }
            if length != nil || width != nil { ok = f.setRoomSize(id, length: length, width: width) }
            // A size the user typed is a measurement, not a guess.
            if ok, length != nil || width != nil { f.confirmRoom(id) }
        }
        if !ok {
            undoDiscardTo(before)
            show("Couldn't make \(room.name) that size. Try a size nearer to the one it has.")
            return
        }
        if project == before { undoDiscard() } else { show("Saved.") }
        closePanel()
    }

    /// Changes the project without an undo step, for text typed a letter at a time.
    func setQuietly(_ change: (inout Project) -> Void) {
        change(&project)
        scheduleSave()
    }

    func deleteSelection() {
        guard let sel = selection else { return }
        showPopover = false
        let label = UndoLabels.removed(deletedName(sel))
        edit { f in
            switch sel {
            case .wall(let id): f.deleteWall(id)
            case .vertex(let id):
                for w in f.walls(touching: id) { f.deleteWall(w.id) }
                f.rooms.removeAll { $0.vertexIDs.contains(id) }
                f.pruneVertices()
            case .opening(let id): f.openings.removeAll { $0.id == id }
            case .room(let id):
                if let r = f.rooms.first(where: { $0.id == id }), r.isApproximate, !r.isSection {
                    // A made-up leftover (HALL approx, CORE approx): its walls and fixtures go with it.
                    f.removeLeftoverRoom(id)
                } else {
                    f.rooms.removeAll { $0.id == id }
                    f.pruneVertices()   // a section's corners belong to nothing else
                }
            case .icon(let id): f.icons.removeAll { $0.id == id }
            case .label(let id): f.labels.removeAll { $0.id == id }
            case .dimension(let id): f.dimensions.removeAll { $0.id == id }
            }
        }
        selection = nil
        offerUndo(label)
    }

    /// "Wall", "Door", "Kitchen": what the Undo toast says was removed.
    private func deletedName(_ sel: PlanSelection) -> String {
        switch sel {
        case .wall(let id): return floor.walls.first { $0.id == id }?.isDivider == true ? "divider" : "wall"
        case .vertex: return "corner"
        case .opening(let id): return floor.openings.first { $0.id == id }?.kind.title.lowercased() ?? "door"
        case .room(let id): return floor.rooms.first { $0.id == id }?.name ?? "room"
        case .icon: return "item"
        case .label: return "text"
        case .dimension: return "measurement"
        }
    }

    // MARK: Undo toast

    /// "Wall removed · Undo", for five seconds after a delete. No "Are you sure?" for what can be undone.
    @Published private(set) var undoNote: UndoOffer<Project>?

    /// Called straight after a delete that went through `edit`, so the undo stack's top is the delete.
    func offerUndo(_ label: String) {
        undoNote = UndoOffer(label: label, before: project)
    }

    /// Undo on the toast. Only while nothing else has changed since, so it never takes back a later edit.
    func undoFromToast() {
        guard let note = undoNote else { return }
        undoNote = nil
        if note.isLive(), project == note.before { undo() }
    }

    func expireUndoNote() {
        if let note = undoNote, !note.isLive() { undoNote = nil }
    }
}

private extension String {
    var capitalizedFirst: String { String(prefix(1)).uppercased() + String(dropFirst()) }
}
