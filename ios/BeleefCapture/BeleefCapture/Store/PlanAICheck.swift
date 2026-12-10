import AVFoundation
import Combine
import UIKit

/// The AI plan check. After a scan, once the phone has signal (straight away, or later with no
/// reminder), a few stills from the scan's video and the drawn plan go to the AI. What it is sure
/// about is fixed on the plan by itself: missing balconies and built-in robes added, false stairs
/// and wrong fixtures taken off, rooms named properly, open-plan rooms split. The plan is marked
/// "Checked by AI", Undo takes it all back, and anything the AI isn't sure of is one small note.
/// The scan itself never waits on this: it is all done offline first.
@MainActor
final class PlanAICheck: ObservableObject {
    static let shared = PlanAICheck()

    /// Homes being checked right now.
    @Published private(set) var running: Set<UUID> = []

    /// Where a check is up to, in plain words, for the bar on the plan screen.
    struct Progress: Equatable {
        var step: String
        var fraction: Double
        var secondsLeft: Int
        /// True once a step is taking longer than usual.
        var slow = false
    }
    @Published private(set) var progress: [UUID: Progress] = [:]
    private struct Stage { var step: String; var lo: Double; var hi: Double; var expected: Double; var since: Date }
    private var stages: [UUID: Stage] = [:]
    private var generation: [UUID: Int] = [:]
    private var ticker: Task<Void, Never>?

    /// The longest a whole check may take before it is given up with a plain message and a retry.
    static let giveUpAfter: Double = 150

    private func isCurrent(_ id: UUID, _ token: Int) -> Bool { generation[id] == token }

    private func setStage(_ id: UUID, _ token: Int, _ step: String, lo: Double, hi: Double, expected: Double) {
        guard isCurrent(id, token) else { return }
        stages[id] = Stage(step: step, lo: lo, hi: hi, expected: expected, since: Date())
        refreshProgress()
        if ticker == nil {
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    guard let self, !self.stages.isEmpty else { break }
                    self.refreshProgress()
                }
                self?.ticker = nil
            }
        }
    }

    private func clearProgress(_ id: UUID) {
        stages[id] = nil
        progress[id] = nil
        if stages.isEmpty { ticker?.cancel(); ticker = nil }
    }

    /// Rough time left: what remains of this step plus the steps after it.
    private func refreshProgress() {
        for (id, s) in stages {
            let elapsed = Date().timeIntervalSince(s.since)
            let within = min(0.95, elapsed / max(s.expected, 1))
            let fraction = s.lo + (s.hi - s.lo) * within
            let after = max(0, (1 - s.hi)) * Self.giveUpAfter * 0.12
            let left = max(3, s.expected - elapsed) + after
            progress[id] = Progress(step: s.step, fraction: fraction, secondsLeft: Int(left.rounded()), slow: elapsed > s.expected)
        }
    }

    /// Runs `op`, but gives up after `seconds` and returns `fallback`, even if `op` never comes back.
    static func race<T: Sendable>(_ seconds: Double, fallback: T, _ op: @escaping @Sendable () async -> T) async -> T {
        await withCheckedContinuation { (cont: CheckedContinuation<T, Never>) in
            let once = Once()
            Task { let value = await op(); if once.take() { cont.resume(returning: value) } }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if once.take() { cont.resume(returning: fallback) }
            }
        }
    }

    final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var used = false
        func take() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if used { return false }
            used = true
            return true
        }
    }
    private var cancellables: Set<AnyCancellable> = []
    private weak var store: ProjectStore?
    private var started = false

    nonisolated static func beforeURL(_ id: UUID) -> URL { ProjectStore.folder(id).appendingPathComponent("ai-before.json") }

    /// The plan as it was just before the AI's fixes, for Undo after the app was closed.
    nonisolated static func beforeSnapshot(_ id: UUID) -> Project? {
        guard let data = try? Data(contentsOf: beforeURL(id)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Project.self, from: data)
    }

    private func keepBefore(_ plan: Project) {
        // A dated copy as well, so the next check never replaces the only good one.
        ProjectStore.writeBackup(plan, reason: "before-ai")
        var project = plan
        project.aiCheck = AICheck(state: .undone, at: Date())
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(project) { try? data.write(to: Self.beforeURL(project.id), options: .atomic) }
    }

    /// Called once when the app opens: from then on, every home waiting for the AI is checked as soon
    /// as there is signal, and again each time the connection comes back or the app is opened.
    func start(store: ProjectStore) {
        self.store = store
        guard !started else { runWaiting(); return }
        started = true
        Connectivity.shared.$cameBack.dropFirst()
            .sink { [weak self] _ in self?.runWaiting() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.runWaiting() }
            .store(in: &cancellables)
        runWaiting()
    }

    func runWaiting() {
        guard let store else { return }
        for project in store.projects {
            switch project.aiCheck?.state {
            case .pending?, .failed?: run(project.id, store: store)
            case .noKey?: if InspectionAI.hasKey { run(project.id, store: store) }
            default: break
            }
        }
    }

    /// A short wait lets the scan's video finish moving into the home's folder.
    func run(_ id: UUID, store: ProjectStore) {
        self.store = store
        guard !running.contains(id), let project = store.project(id), project.aiCheck != nil,
              project.aiCheck?.state != .checked, project.aiCheck?.state != .undone else { return }
        // Never skipped quietly: with no key the plan says so.
        guard let key = InspectionAI.key else {
            mark(id, AICheck(state: .noKey, message: "AI check isn't set up in this version of the app, so this plan hasn't been checked. Everything else works as normal."))
            return
        }
        guard Connectivity.isOnline else { return }
        running.insert(id)
        generation[id, default: 0] += 1
        let token = generation[id] ?? 1
        setStage(id, token, "Getting ready", lo: 0, hi: 0.05, expected: 2)
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            // A check that hangs is given up after two and a half minutes, with a plain message and a retry.
            let finished = await Self.race(Self.giveUpAfter, fallback: false) { [weak self] in
                guard let self else { return false }
                await self.check(id, key: key, token: token)
                return true
            }
            if !finished, self.isCurrent(id, token) {
                self.generation[id, default: 0] += 1
                self.mark(id, AICheck(state: .failed, message: "The AI check took too long and was stopped. Tap Try now to run it again."))
            }
            if self.isCurrent(id, token) || !finished {
                self.running.remove(id)
                self.clearProgress(id)
            }
        }
    }

    /// Sets what the plan says about its check, without touching anything else on the plan.
    private func mark(_ id: UUID, _ check: AICheck) {
        if let editor = EditorModel.current, editor.project.id == id {
            editor.setAICheck(check)
        } else if var project = store?.project(id) {
            project.aiCheck = check
            store?.save(project)
        }
    }

    private func check(_ id: UUID, key: String, token: Int) async {
        guard let store, let project = store.project(id) else { return }
        setStage(id, token, "Reading the plan", lo: 0.05, hi: 0.1, expected: 2)
        let plan = AIPlanDescription.make(project)
        guard !plan.rooms.isEmpty else {
            mark(id, AICheck(state: .checked, at: Date()))
            return
        }
        // The video frames are cut out with a time limit of their own, so a stuck video never stalls the check.
        setStage(id, token, "Looking at the video", lo: 0.1, hi: 0.35, expected: 10)
        let stills = await Self.race(30, fallback: [Still]()) { await Self.stills(for: project, plan: plan) }
        guard isCurrent(id, token) else { return }
        var parts: [ClaudeAPI.Part] = []
        for (n, floor) in project.floors.enumerated() where !floor.rooms.isEmpty {
            parts.append(.text("Level \(n + 1), \"\(floor.name)\": the drawn plan. Each room shows its id and its current name."))
            if let jpeg = PlanAIImage.jpeg(floor: floor, plan: plan) { parts.append(.jpeg(jpeg)) }
        }
        for still in stills {
            parts.append(.text(still.caption))
            parts.append(.jpeg(still.jpeg))
        }
        parts.append(.text(Self.ask(plan: plan, hasStills: !stills.isEmpty, commercial: project.isCommercial)))
        // What is being asked about, in words: real counts of what is under review.
        var asking: [String] = []
        if !plan.ends.isEmpty { asking.append("\(plan.ends.count) open wall end\(plan.ends.count == 1 ? "" : "s")") }
        if !plan.glass.isEmpty { asking.append("\(plan.glass.count) glass wall\(plan.glass.count == 1 ? "" : "s")") }
        asking.append("\(plan.rooms.count) room\(plan.rooms.count == 1 ? "" : "s")")
        setStage(id, token, "Checking " + asking.joined(separator: ", ") + " with the AI", lo: 0.35, hi: 0.9, expected: 35)
        do {
            let text = try await ClaudeAPI.send(key: key, model: InspectionAI.model, system: Self.system, parts: parts,
                                                maxTokens: 2500, timeout: 120)
            guard isCurrent(id, token) else { return }
            setStage(id, token, "Fixing what it found", lo: 0.9, hi: 1.0, expected: 2)
            // A robe or cupboard is only added from what a still shows: without stills, never.
            let reply = AIPlanParser.parse(text, plan: plan, hasStills: !stills.isEmpty)
            adopt(reply, into: id)
        } catch is CancellationError {
            return
        } catch let failure as ClaudeAPI.Failure {
            guard isCurrent(id, token) else { return }
            if case .key = failure {
                mark(id, AICheck(state: .noKey, message: "AI check isn't set up in this version of the app, so this plan hasn't been checked."))
            } else if case .paused = failure {
                mark(id, AICheck(state: .failed, message: AIStatus.bannerText + ". This plan will be checked once it works again."))
            } else {
                mark(id, AICheck(state: .failed, message: "The AI check didn't finish. It will try again by itself."))
            }
        } catch {
            guard isCurrent(id, token) else { return }
            mark(id, AICheck(state: .failed, message: "The AI check didn't finish. It will try again by itself."))
        }
    }

    /// Puts the AI's confident fixes on the plan as it is now (it may have been edited since the AI
    /// was asked), keeping the plan as it was for Undo.
    private func adopt(_ reply: AIPlanReply, into id: UUID) {
        if let editor = EditorModel.current, editor.project.id == id {
            keepBefore(editor.project)
            editor.adoptAIResult(reply)
            return
        }
        guard let store, var project = store.project(id) else { return }
        var before = project
        before.aiCheck = AICheck(state: .undone, at: Date())
        // The AI's fixes are checked against the scan like every automatic step: never undo what the scanner saw.
        var kept: [String] = []
        let done = project.faithfulStep("the AI check", anchors: ProjectStore.faithfulAnchors(id), log: &kept) {
            (p: inout Project) -> [String] in p.applyAIFixes(reply.fixes)
        }
        if !kept.isEmpty { project.scanDiagnostic?.notes = (project.scanDiagnostic?.notes ?? []) + kept }
        project.aiCheck = AICheck(state: .checked, at: Date(), fixes: done, doubts: reply.doubts, fresh: true)
        if !done.isEmpty { keepBefore(before) }
        store.save(project)
    }

    /// The plan is checked again, by hand: the button after Undo.
    func checkAgain(_ id: UUID, store: ProjectStore) {
        mark(id, .pending)
        run(id, store: store)
    }

    // MARK: What the AI is told

    static let system = """
    You check floor plans that an iPhone LiDAR scanner and an app drew for an Australian real estate agent. \
    The app is usually right. You fix only what you can see is wrong, from the stills and the plan. \
    You never invent rooms, never guess, and say "high" confidence only when a still or the plan's own numbers clearly show it. \
    Reply with one JSON object and nothing else.
    """

    static func ask(plan: AIPlanDescription, hasStills: Bool, commercial: Bool = false) -> String {
        let kinds = RoomKind.allCases.map(\.rawValue).joined(separator: ", ")
        return """
        The plan as data, in metres (x to the right, y down the page, so "top" is up the page): \
        \(plan.json)

        Check the plan\(hasStills ? " against the stills" : " (there are no stills, so judge from the plan alone and be more careful)"). Look for:
        1. A balcony, deck, patio or terrace that exists but is missing from the plan (seen through a glass door or sliding door). \
        Never for a sloped attic ceiling or a window.
        2. A built-in robe that a still clearly shows (its doors set into a bedroom wall) and that the plan has no built-in for. \
        Never add one because the room is a bedroom: many bedrooms have none. A free-standing wardrobe, chest of drawers or bedside table is not a built-in. \
        If no still shows that room, do not add one.
        3. Stairs or fixtures (symbol ids such as stairs, toilet.fill, bathtub.fill, shower.fill, stove.fill) that are not really there, \
        or are in a room where they can't be (a toilet in a bedroom, a bath in a kitchen).
        4. A room with the wrong name (a bedroom called Study, an ensuite called Storage, a pantry called Bathroom, a shower cubicle called Storage). \
        Rename only to one of: \(kinds).
        5. One big room that is really a living area, dining area and kitchen with no walls between: split it.

        6. Red dots on the plan are loose wall ends the app could not settle ("looseWallEnds", ids E1, E2…), and rooms marked "approximate" may be leftovers. \
        For each loose end decide from its still: a real opening or doorway ("opening"), a real wall that should meet the next one ("join"), \
        a real wall that carries on in line ("extend"), or scan junk such as a reflection, a fence or the edge of a doorway ("delete"). \
        A leftover approximate sliver or fragment that is not a real room is removed with "removeRoom". Decide every one you can; only leave one out if the stills really don't show it.\(commercial ? " This is an office or commercial property: never name rooms Living, Dining or Kitchen, and do not split rooms." : "")

        7. "glassWalls" are glass walls or partitions the app drew from the LiDAR mesh. Glass fools LiDAR: a reflection or a real glass door can leave a glass wall sticking into the middle of a room. \
        From the still near each (labelled G1, G2…), if there is no glass wall or partition there, remove it with "removeGlass". Keep real glass doors, windows and partitions.

        8. A cupboard a still clearly shows, opened or with its doors set into the wall (a linen cupboard, pantry, built-in robe or storage cupboard), and that the plan has no built-in for: \
        add it with "addCupboard" and its "name" (linen, pantry, robe or store) on the side of the room it is on. \
        A shallow cupboard behind a small door is a cupboard, not a room and never stairs. Stairs are only real where the camera climbs them.

        Reply with JSON only, like this (an empty list is fine and common):
        {"fixes": [
          {"type": "rename", "room": "R3", "kind": "ensuite", "confidence": "high", "why": "short reason"},
          {"type": "removeIcon", "icon": "I4", "confidence": "high", "why": "short reason"},
          {"type": "addBalcony", "room": "R2", "kind": "balcony", "side": "top", "width": 3.0, "depth": 1.5, "confidence": "high", "why": "short reason"},
          {"type": "addRobe", "room": "R5", "side": "left", "width": 2.4, "confidence": "high", "why": "short reason"},
          {"type": "addCupboard", "room": "R7", "name": "linen", "side": "right", "width": 0.9, "confidence": "high", "why": "short reason"},
          {"type": "resolveEnd", "end": "E2", "action": "opening", "confidence": "high", "why": "short reason"},
          {"type": "removeGlass", "wall": "G1", "confidence": "high", "why": "short reason"},
          {"type": "removeRoom", "room": "R6", "confidence": "high", "why": "short reason"},
          {"type": "splitOpenPlan", "room": "R1", "parts": [{"kind": "living", "from": 0, "to": 0.45}, {"kind": "kitchen", "from": 0.45, "to": 1}], "confidence": "high", "why": "short reason"}
        ], "doubts": ["one short line for anything you are not sure of"]}
        "side" is which side of that room the thing is on, as drawn on the page: top, bottom, left or right. \
        For splitOpenPlan, "from" and "to" are fractions along the room's longer side, counted from the left (or from the top if the room is taller than wide); the parts cover 0 to 1 in order. \
        Use "confidence": "high" only when you are sure. Anything less will not be applied. At most 5 doubts, each under 15 words, plain words, no jobs for the agent.
        """
    }

    // MARK: Stills

    struct Still { var caption: String; var jpeg: Data }

    /// One still from the middle of the longest stretch of video spent in each of the largest rooms.
    static func stills(for project: Project, plan: AIPlanDescription) async -> [Still] {
        let id = project.id
        guard ProjectStore.hasVideo(id),
              let data = try? Data(contentsOf: ProjectStore.framesURL(id)),
              let sidecar = try? JSONDecoder().decode(ScanVideoRecorder.Sidecar.self, from: data) else { return [] }
        var wanted: [(caption: String, time: Double, area: Double)] = []
        for floor in project.floors {
            for room in floor.rooms where !room.isSection && !room.isVoid {
                guard let short = plan.rooms.first(where: { $0.value == room.id })?.key else { continue }
                let visits = RoomLocator.visits(to: room.id, poses: sidecar.posesWithHeights, floors: project.floors, scale: project.calibrationScale, floorHeights: sidecar.floors)
                guard let best = visits.first, best.length >= 1 else { continue }
                let name = room.name.isEmpty ? room.kind.title : room.name
                wanted.append(("A still from the scan's video, taken in room \(short) (\(name)).", (best.start + best.end) / 2, floor.area(of: room)))
            }
        }
        // Each loose wall end gets the frame where the camera was nearest to it, looking its way.
        let poses = sidecar.posesWithHeights.sorted { $0.time < $1.time }
        let heights = sidecar.floors ?? []
        // Footage for a wall end or glass wall comes only from the level it is on.
        func posesOn(_ level: Int) -> [RoomLocator.Pose] {
            guard heights.count == project.floors.count, heights.count > 1 else { return poses }
            let on = poses.filter { p in p.height.flatMap { RoomLocator.level(ofHeight: $0, floorHeights: heights) } == level }
            return on.isEmpty ? poses : on
        }
        var endStills: [(caption: String, time: Double, area: Double)] = []
        for (level, floor) in project.floors.enumerated() {
            let levelPoses = posesOn(level)
            for end in floor.openEnds {
                guard let short = plan.ends.first(where: { $0.value == end.vertexID })?.key else { continue }
                let scale = project.calibrationScale
                func gap(_ pose: RoomLocator.Pose) -> Double { Point2(pose.x * scale, pose.y * scale).distance(to: end.position) }
                guard let pose = levelPoses.min(by: { gap($0) < gap($1) }), gap(pose) <= 5 else { continue }
                endStills.append(("A still from the scan's video, taken near the loose wall end \(short) (the red dot marked \(short) on the plan).", pose.time, 1000))
            }
        }
        for (level, floor) in project.floors.enumerated() {
            let levelPoses = posesOn(level)
            for (short, wallID) in plan.glass {
                guard let wall = floor.walls.first(where: { $0.id == wallID }), let ab = floor.ends(of: wall) else { continue }
                let mid = (ab.0 + ab.1) / 2
                let scale = project.calibrationScale
                func gap(_ pose: RoomLocator.Pose) -> Double { Point2(pose.x * scale, pose.y * scale).distance(to: mid) }
                guard let pose = levelPoses.min(by: { gap($0) < gap($1) }), gap(pose) <= 5 else { continue }
                endStills.append(("A still from the scan's video, taken near the glass wall \(short) (drawn in blue on the plan).", pose.time, 1000))
            }
        }
        // The biggest rooms first, so a big home still fits in one request.
        let picked = Array(endStills.prefix(10)) + Array(wanted.sorted { $0.area > $1.area }.prefix(14))
        guard !picked.isEmpty else { return [] }
        let url = ProjectStore.videoURL(id)
        return await Task.detached(priority: .utility) {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 640, height: 640)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
            var out: [Still] = []
            for item in picked {
                guard let cg = try? generator.copyCGImage(at: CMTime(seconds: item.time, preferredTimescale: 600), actualTime: nil),
                      let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.55) else { continue }
                out.append(Still(caption: item.caption, jpeg: jpeg))
            }
            return out
        }.value
    }
}

/// A simple picture of one level for the AI: each room outlined with its short id and name, doors
/// as gaps, and each fixture as a small dot with its id. Plain on purpose, so the ids are easy to read.
enum PlanAIImage {
    static func jpeg(floor: Floor, plan: AIPlanDescription) -> Data? {
        var points: [Point2] = []
        for room in floor.rooms { points += floor.polygon(of: room) }
        points += floor.vertices.map(\.position)
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
              let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else { return nil }
        let side: CGFloat = 1100, pad: CGFloat = 40
        let spanX = max(maxX - minX, 1), spanY = max(maxY - minY, 1)
        let scale = min((side - 2 * pad) / CGFloat(spanX), (side - 2 * pad) / CGFloat(spanY))
        let size = CGSize(width: CGFloat(spanX) * scale + 2 * pad, height: CGFloat(spanY) * scale + 2 * pad)
        func at(_ p: Point2) -> CGPoint { CGPoint(x: pad + CGFloat(p.x - minX) * scale, y: pad + CGFloat(p.y - minY) * scale) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { c in
            UIColor.white.setFill()
            c.fill(CGRect(origin: .zero, size: size))
            let ctx = c.cgContext
            let font = UIFont.systemFont(ofSize: 15, weight: .semibold)
            let small = UIFont.systemFont(ofSize: 11)
            for room in floor.rooms {
                let poly = floor.polygon(of: room).map(at)
                guard poly.count >= 3 else { continue }
                let path = UIBezierPath()
                path.move(to: poly[0])
                for p in poly.dropFirst() { path.addLine(to: p) }
                path.close()
                (room.kind.isExternal ? UIColor(white: 0.86, alpha: 1) : UIColor(white: 0.96, alpha: 1)).setFill()
                path.fill()
                UIColor.black.setStroke()
                path.lineWidth = 2
                path.stroke()
                let short = plan.rooms.first { $0.value == room.id }?.key ?? "?"
                let name = room.name.isEmpty ? room.kind.title : room.name
                let centre = at(Geometry.centroid(floor.polygon(of: room)))
                let text = NSAttributedString(string: "\(short) \(name)", attributes: [.font: font, .foregroundColor: UIColor.black])
                let box = text.size()
                text.draw(at: CGPoint(x: centre.x - box.width / 2, y: centre.y - box.height / 2))
            }
            // Walls that belong to no room (the loose bits) show too, so the loose ends can be seen.
            ctx.setStrokeColor(UIColor.darkGray.cgColor)
            ctx.setLineWidth(3)
            for wall in floor.walls where !wall.isDivider {
                guard let a = floor.point(wall.start), let b = floor.point(wall.end) else { continue }
                ctx.setStrokeColor((wall.isGlass ? UIColor.systemBlue : UIColor.darkGray).cgColor)
                ctx.setLineWidth(wall.isGlass ? 5 : 3)
                ctx.move(to: at(a))
                ctx.addLine(to: at(b))
                ctx.strokePath()
                if wall.isGlass, let short = plan.glass.first(where: { $0.value == wall.id })?.key {
                    NSAttributedString(string: short, attributes: [.font: font, .foregroundColor: UIColor.systemBlue])
                        .draw(at: CGPoint(x: (at(a).x + at(b).x) / 2 + 6, y: (at(a).y + at(b).y) / 2 - 8))
                }
            }
            for opening in floor.openings {
                guard let wall = floor.wall(opening.wallID), let a = floor.point(wall.start), let b = floor.point(wall.end),
                      let centre = floor.center(of: opening) else { continue }
                let dir = (b - a).normalized
                let h = opening.width / 2
                ctx.setStrokeColor((opening.kind == .window ? UIColor.systemBlue : UIColor.systemOrange).cgColor)
                ctx.setLineWidth(5)
                ctx.move(to: at(centre - dir * h))
                ctx.addLine(to: at(centre + dir * h))
                ctx.strokePath()
            }
            for (short, vertexID) in plan.ends {
                guard let position = floor.point(vertexID) else { continue }
                let p = at(position)
                ctx.setFillColor(UIColor.systemRed.cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14))
                NSAttributedString(string: short, attributes: [.font: font, .foregroundColor: UIColor.systemRed])
                    .draw(at: CGPoint(x: p.x + 9, y: p.y - 9))
            }
            for (short, iconID) in plan.icons {
                guard let icon = floor.icons.first(where: { $0.id == iconID }) else { continue }
                let p = at(icon.position)
                ctx.setFillColor(UIColor.systemRed.withAlphaComponent(0.8).cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
                let label = NSAttributedString(string: "\(short) \(icon.symbol.replacingOccurrences(of: ".fill", with: ""))",
                                               attributes: [.font: small, .foregroundColor: UIColor.systemRed])
                label.draw(at: CGPoint(x: p.x + 6, y: p.y - 7))
            }
        }
        return image.jpegData(compressionQuality: 0.7)
    }
}
