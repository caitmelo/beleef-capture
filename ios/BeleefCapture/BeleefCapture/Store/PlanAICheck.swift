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
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await check(id, key: key)
            running.remove(id)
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

    private func check(_ id: UUID, key: String) async {
        guard let store, let project = store.project(id) else { return }
        let plan = AIPlanDescription.make(project)
        guard !plan.rooms.isEmpty else {
            mark(id, AICheck(state: .checked, at: Date()))
            return
        }
        let stills = await Self.stills(for: project, plan: plan)
        var parts: [ClaudeAPI.Part] = []
        for (n, floor) in project.floors.enumerated() where !floor.rooms.isEmpty {
            parts.append(.text("Level \(n + 1), \"\(floor.name)\": the drawn plan. Each room shows its id and its current name."))
            if let jpeg = PlanAIImage.jpeg(floor: floor, plan: plan) { parts.append(.jpeg(jpeg)) }
        }
        for still in stills {
            parts.append(.text("A still from the scan's video, taken in room \(still.room) (\(still.name))."))
            parts.append(.jpeg(still.jpeg))
        }
        parts.append(.text(Self.ask(plan: plan, hasStills: !stills.isEmpty)))
        do {
            let text = try await ClaudeAPI.send(key: key, model: InspectionAI.model, system: Self.system, parts: parts,
                                                maxTokens: 2500, timeout: 120)
            let reply = AIPlanParser.parse(text, plan: plan)
            adopt(reply, into: id)
        } catch is CancellationError {
            return
        } catch let failure as ClaudeAPI.Failure {
            if case .key = failure {
                mark(id, AICheck(state: .noKey, message: "AI check isn't set up in this version of the app, so this plan hasn't been checked."))
            } else if case .paused = failure {
                mark(id, AICheck(state: .failed, message: AIStatus.bannerText + ". This plan will be checked once it works again."))
            } else {
                mark(id, AICheck(state: .failed, message: "The AI check didn't finish. It will try again by itself."))
            }
        } catch {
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
        let done = project.applyAIFixes(reply.fixes)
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

    static func ask(plan: AIPlanDescription, hasStills: Bool) -> String {
        let kinds = RoomKind.allCases.map(\.rawValue).joined(separator: ", ")
        return """
        The plan as data, in metres (x to the right, y down the page, so "top" is up the page): \
        \(plan.json)

        Check the plan\(hasStills ? " against the stills" : " (there are no stills, so judge from the plan alone and be more careful)"). Look for:
        1. A balcony, deck, patio or terrace that exists but is missing from the plan (seen through a glass door or sliding door). \
        Never for a sloped attic ceiling or a window.
        2. Built-in robes or walk-in robes in a bedroom that the plan has no "robe.builtin" for.
        3. Stairs or fixtures (symbol ids such as stairs, toilet.fill, bathtub.fill, shower.fill, stove.fill) that are not really there, \
        or are in a room where they can't be (a toilet in a bedroom, a bath in a kitchen).
        4. A room with the wrong name (a bedroom called Study, an ensuite called Storage, a pantry called Bathroom, a shower cubicle called Storage). \
        Rename only to one of: \(kinds).
        5. One big room that is really a living area, dining area and kitchen with no walls between: split it.

        Reply with JSON only, like this (an empty list is fine and common):
        {"fixes": [
          {"type": "rename", "room": "R3", "kind": "ensuite", "confidence": "high", "why": "short reason"},
          {"type": "removeIcon", "icon": "I4", "confidence": "high", "why": "short reason"},
          {"type": "addBalcony", "room": "R2", "kind": "balcony", "side": "top", "width": 3.0, "depth": 1.5, "confidence": "high", "why": "short reason"},
          {"type": "addRobe", "room": "R5", "side": "left", "width": 2.4, "confidence": "high", "why": "short reason"},
          {"type": "splitOpenPlan", "room": "R1", "parts": [{"kind": "living", "from": 0, "to": 0.45}, {"kind": "kitchen", "from": 0.45, "to": 1}], "confidence": "high", "why": "short reason"}
        ], "doubts": ["one short line for anything you are not sure of"]}
        "side" is which side of that room the thing is on, as drawn on the page: top, bottom, left or right. \
        For splitOpenPlan, "from" and "to" are fractions along the room's longer side, counted from the left (or from the top if the room is taller than wide); the parts cover 0 to 1 in order. \
        Use "confidence": "high" only when you are sure. Anything less will not be applied. At most 5 doubts, each under 15 words, plain words, no jobs for the agent.
        """
    }

    // MARK: Stills

    struct Still { var room: String; var name: String; var jpeg: Data }

    /// One still from the middle of the longest stretch of video spent in each of the largest rooms.
    static func stills(for project: Project, plan: AIPlanDescription) async -> [Still] {
        let id = project.id
        guard ProjectStore.hasVideo(id),
              let data = try? Data(contentsOf: ProjectStore.framesURL(id)),
              let sidecar = try? JSONDecoder().decode(ScanVideoRecorder.Sidecar.self, from: data) else { return [] }
        var wanted: [(short: String, name: String, time: Double, area: Double)] = []
        for floor in project.floors {
            for room in floor.rooms where !room.isSection && !room.isVoid {
                guard let short = plan.rooms.first(where: { $0.value == room.id })?.key else { continue }
                let visits = RoomLocator.visits(to: room.id, poses: sidecar.poses, floors: project.floors, scale: project.calibrationScale)
                guard let best = visits.first, best.length >= 1 else { continue }
                wanted.append((short, room.name.isEmpty ? room.kind.title : room.name, (best.start + best.end) / 2, floor.area(of: room)))
            }
        }
        // The biggest rooms first, so a big home still fits in one request.
        let picked = Array(wanted.sorted { $0.area > $1.area }.prefix(14))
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
                out.append(Still(room: item.short, name: item.name, jpeg: jpeg))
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
