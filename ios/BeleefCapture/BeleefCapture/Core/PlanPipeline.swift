import Foundation

// The automatic steps between the scan and the plan the user sees, in one place, each one checked by the
// faithful-to-scan guard (FaithfulGuard). The scan review, a new home and every rebuild run the same steps.
// What each step may and may not change: docs/plan-pipeline.md.

public enum PlanPipeline {
    public struct Output {
        public var floors: [Floor]
        /// What the scan said about each level, by level number, for the steps that come later.
        public var anchors: [Int: FaithfulAnchor]
        /// Lines for the scan's notes: what was done and every step that was put back.
        public var notes: [String]
        /// What the open-plan split named, for the plan's note.
        public var openPlan: [String]
    }

    /// The levels as built and closed into rooms: what every later step is checked against.
    /// `apartment`: the building's common corridor outside the unit's front door is left out (ApartmentRules).
    public static func closed(_ built: PlanBuilder.Result, apartment: Bool = false) -> [Floor] {
        var floors = built.floors
        for i in floors.indices where !floors[i].walls.isEmpty {
            // The face of something standing in a corner, read as a wall, is not closed into a second wall (CornerFaces).
            floors[i].dropCornerFaces()
            _ = floors[i].completePlan()
            // Mirrored robe doors read as a door to nowhere: drawn as robe doors with the robe behind, before
            // anything is checked against the scan (MirrorRobes).
            _ = floors[i].mirrorRobes(flags: built.meshFlags(for: floors[i]))
            if apartment { _ = floors[i].leaveOutCommonCorridor() }
        }
        return floors
    }

    /// Anchors for a build: each level closed into rooms, as it is before any clean-up runs.
    public static func anchors(_ built: PlanBuilder.Result, apartment: Bool = false) -> [Int: FaithfulAnchor] {
        FaithfulAnchor.forLevels(closed(built, apartment: apartment))
    }

    /// Builds the plan from a scan's build, closed into rooms, with every clean-up step guarded.
    public static func finish(_ built: PlanBuilder.Result, commercial: Bool, apartment: Bool = false) -> Output {
        var floors = closed(built, apartment: apartment)
        let anchors = FaithfulAnchor.forLevels(floors)
        var notes: [String] = []
        var openPlan: [String] = []
        for i in floors.indices where !floors[i].walls.isEmpty {
            let mesh: (inout Floor) -> [String] = { (f: inout Floor) -> [String] in
                _ = built.applyMesh(to: &f)
                return []
            }
            finishLevel(&floors[i], anchor: anchors[floors[i].level], commercial: commercial, log: &notes,
                        openPlan: &openPlan, mesh: mesh)
            // Walls kept from a small stretch scanned on its own are drawn where they were scanned and asked about,
            // never dropped unseen.
            let level = floors[i].level
            let offered = built.unsureWalls.filter { $0.level == level && $0.a.distance(to: $0.b) >= 0.3 }.count
            let kept = floors[i].addUnsureWalls(built.unsureWalls)
            if kept > 0 { notes.append("Drew \(kept) wall\(kept == 1 ? "" : "s") from a short stretch scanned on its own, to check") }
            let same = offered - kept
            if same > 0 {
                notes.append("Left out \(same) wall\(same == 1 ? "" : "s") from a short stretch scanned on its own: the same wall seen twice, or inside a room")
            }
        }
        return Output(floors: floors, anchors: anchors, notes: notes, openPlan: openPlan)
    }

    /// The steps for one level, in order. `mesh` is the inside/outside pass from the LiDAR mesh, when there is one.
    public static func finishLevel(_ floor: inout Floor, anchor: FaithfulAnchor?, commercial: Bool, log: inout [String],
                                   openPlan: inout [String], mesh: ((inout Floor) -> [String])? = nil) {
        /// Runs one guarded step. Returns false when it was put back.
        func step(_ name: String, _ body: (inout Floor) -> [String]) -> Bool {
            var putBack: [String] = []
            let lines = floor.faithfulStep(name, anchor: anchor, log: &putBack, body)
            log.append(contentsOf: putBack)
            log.append(contentsOf: lines)
            return putBack.isEmpty
        }
        if let mesh { _ = step("the inside/outside pass", mesh) }
        // Square walls, stairs joined, a missing ensuite looked for. Put back whole if it broke a rule; then
        // only the squaring is tried, the way Polycam does it: nearly square walls snapped, angled ones left.
        let repaired = step("the scan repair") { (f: inout Floor) -> [String] in f.repairScan() }
        if !repaired {
            _ = step("squaring the walls") { (f: inout Floor) -> [String] in
                let n = f.squareToMainDirections(within: FloorRepair.squareWithin)
                return n == 0 ? [] : [n == 1 ? "Squared 1 wall" : "Squared \(n) walls"]
            }
            _ = step("squaring the items") { (f: inout Floor) -> [String] in
                let n = f.squareItemsToMainDirections(within: FloorRepair.squareWithin)
                return n == 0 ? [] : [n == 1 ? "Squared 1 item to the walls" : "Squared \(n) items to the walls"]
            }
            _ = step("joining the stairs") { (f: inout Floor) -> [String] in f.attachStairs() }
            _ = step("looking for an ensuite") { (f: inout Floor) -> [String] in f.findMissingEnsuite() }
        }
        // A toilet and basin at one end of a big room become their own powder room.
        _ = step("the powder room split") { (f: inout Floor) -> [String] in
            let n = f.separatePowderRooms()
            return n == 0 ? [] : ["Made \(n) powder room\(n == 1 ? "" : "s") around a toilet"]
        }
        // A big kitchen, dining and living space gets its own names and sizes, with no wall drawn.
        var split: [String] = []
        let splitKept = step("the open-plan split") { (f: inout Floor) -> [String] in
            split = f.tidyOpenPlan(commercial: commercial)
            return split
        }
        if splitKept { openPlan.append(contentsOf: split) }
        // The review's tidy: walls a few degrees off squared, doubles, overshoots.
        let tidied = step("the review tidy") { (f: inout Floor) -> [String] in f.tidyForQuality(atBuild: true) }
        if !tidied {
            _ = step("straightening") { (f: inout Floor) -> [String] in
                let n = f.straighten(within: 5)
                return n == 0 ? [] : [n == 1 ? "Squared 1 wall" : "Squared \(n) walls"]
            }
        }
        // What the review settled without asking: doubles, overlaps, lines out past the plan.
        let settled = step("the review settle") { (f: inout Floor) -> [String] in f.settleForReview() }
        if !settled {
            _ = step("items scanned twice") { (f: inout Floor) -> [String] in
                let n = f.removeDoubleItems()
                return n == 0 ? [] : [n == 1 ? "Removed 1 item scanned twice" : "Removed \(n) items scanned twice"]
            }
            _ = step("items drawn over each other") { (f: inout Floor) -> [String] in f.resolveItemOverlaps() }
        }
        // Names only: nothing drawn changes.
        if commercial { floor.nameCommercialRooms() }
    }

    /// The finishing steps that work on the whole home, each guarded level by level.
    public static func finishProject(_ project: inout Project, anchors: [Int: FaithfulAnchor], log: inout [String]) {
        _ = project.markVoidsOverStairs()
        // Garages, ensuites, robes, shower cubicles and made-up fixtures: offline, no taps.
        var putBack: [String] = []
        let rules = project.faithfulStep("the room rules", anchors: anchors, log: &putBack) { (p: inout Project) -> [String] in
            p.applyScanAutoRules()
        }
        log.append(contentsOf: putBack + rules)
        // A granny flat or studio that stands apart from the house becomes its own building.
        _ = project.separateBuildings()
        if project.isCommercial { project.applyCommercialIfNeeded() }
        for i in project.floors.indices {
            // A room nothing leads into may be a reflection: offered as keep or remove, never removed here.
            _ = project.floors[i].flagDoorlessRooms()
            // Wall ends that nearly meet are joined, loose bits cleared and fixtures squared to the walls.
            var back: [String] = []
            let lines = project.floors[i].faithfulStep("the leftover clean-up", anchor: anchors[project.floors[i].level], log: &back) {
                (f: inout Floor) -> [String] in f.tidyScanLeftovers()
            }
            log.append(contentsOf: back + lines)
        }
        // A room whose walls stand at clearly different heights has a raked ceiling: labelled low to high.
        project.markRakedCeilings()
        // A small top floor is the loft, a floor below with no garage or window the basement (names only).
        if !project.isCommercial { log.append(contentsOf: project.nameLoftsAndBasements()) }
    }
}
