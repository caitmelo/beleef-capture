import AVFoundation
import UIKit

extension Notification.Name {
    /// Posted when built-in features have been found in a home's scan video. `object` is the home's id.
    static let featuresSpotted = Notification.Name("beleef.featuresSpotted")
}

/// A built-in feature the AI saw in the scan's video, placed on the plan and waiting for keep or remove.
struct SpottedFeature: Codable, Equatable {
    var what: String
    /// On the plan, in metres.
    var x: Double
    var y: Double
    /// Index into the home's floors.
    var floor: Int
    var applied: Bool
}

extension ProjectStore {
    nonisolated static func spotsURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("spotted.json") }
    nonisolated static func marksFolder(_ id: UUID) -> URL { folder(id).appendingPathComponent("marks", isDirectory: true) }

    /// Moves the stills taken when things were marked during the scan into the home's folder.
    nonisolated static func adoptScanMarks(for id: UUID) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: ScanMarkFiles.pendingFolder.path) else { return }
        try? fm.removeItem(at: marksFolder(id))
        try? fm.moveItem(at: ScanMarkFiles.pendingFolder, to: marksFolder(id))
    }

    nonisolated static func spotted(_ id: UUID) -> [SpottedFeature] {
        guard let data = try? Data(contentsOf: spotsURL(id)) else { return [] }
        return (try? JSONDecoder().decode([SpottedFeature].self, from: data)) ?? []
    }

    nonisolated static func saveSpotted(_ list: [SpottedFeature], for id: UUID) {
        if let data = try? JSONEncoder().encode(list) { try? data.write(to: spotsURL(id), options: .atomic) }
    }
}

/// Puts what the user labelled during the scan onto the plan made from it.
enum ScanMarkImporter {
    /// Adds each labelled mark to its level, and gives levels the names typed during the scan.
    /// Returns how many things were added.
    @discardableResult
    static func apply(scanJSON: Data, to project: inout Project) -> Int {
        let marks = ScanMark.list(fromScanJSON: scanJSON)
        let root = (try? JSONSerialization.jsonObject(with: scanJSON)) as? [String: Any]
        let typedNames = ((root?["beleef"] as? [String: Any])?["levelNames"] as? [[String: Any]]) ?? []
        let mode = project.builtWith
        guard !marks.isEmpty || !typedNames.isEmpty, let scan = ScanPlan.parse(scanJSON, mode: mode) else { return 0 }
        let built = ScanPlan.build(scan, mode: mode)
        var added = 0
        for mark in marks where !mark.label.isEmpty && mark.outside != true {
            let level = MarkCatalog.level(forHeight: mark.y, floorYs: built.floorYs, fallback: mark.level)
            let index = project.floors.firstIndex { $0.level == level && $0.building == nil }
                ?? project.floors.firstIndex { $0.level == level } ?? 0
            guard project.floors.indices.contains(index) else { continue }
            let transform = ScanPlan.transform(built, level: project.floors[index].level)
            guard project.floors[index].addMark(label: mark.label, at: transform.apply(Point2(mark.x, mark.z))) != nil else { continue }
            added += 1
        }
        for item in typedNames {
            guard let height = (item["floorY"] as? NSNumber)?.doubleValue, let typed = item["name"] as? String, !typed.isEmpty else { continue }
            var best: (level: Int, gap: Double)?
            for (level, floorY) in built.floorYs {
                let gap = abs(floorY - height)
                if gap < 0.8, best == nil || gap < best!.gap { best = (level, gap) }
            }
            guard let hit = best, let index = project.floors.firstIndex(where: { $0.level == hit.level && $0.building == nil }) else { continue }
            project.floors[index].name = typed
        }
        return added
    }
}

/// Looks through the scan's video for built-in features the room scanner doesn't report (a
/// fireplace, an indoor garden, a wine wall) and puts each on the plan where it was seen, to be kept
/// or removed with one tap. Runs in the background after a scan, and again when a connection returns.
@MainActor
final class FeatureSpotter {
    static let shared = FeatureSpotter()
    private var running: Set<UUID> = []
    private static let waitingKey = "featureSpotWaiting"

    private var waiting: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.waitingKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: Self.waitingKey) }
    }

    func run(_ id: UUID, store: ProjectStore) {
        guard !running.contains(id), ProjectStore.hasVideo(id), let key = InspectionAI.key else { return }
        guard Connectivity.isOnline else {
            waiting.insert(id.uuidString)
            return
        }
        running.insert(id)
        Task {
            let finished = await work(id, key: key, store: store)
            running.remove(id)
            if finished { waiting.remove(id.uuidString) } else { waiting.insert(id.uuidString) }
        }
    }

    /// Looks at every home that was waiting for a connection.
    func runWaiting(store: ProjectStore) {
        guard Connectivity.isOnline else { return }
        for text in waiting {
            guard let id = UUID(uuidString: text), store.project(id) != nil else {
                waiting.remove(text)
                continue
            }
            run(id, store: store)
        }
    }

    /// Returns false when it should be tried again later (no answer from the network).
    private func work(_ id: UUID, key: String, store: ProjectStore) async -> Bool {
        guard let home = store.project(id), let track = ScanInspection.walkTrack(for: home),
              let data = try? Data(contentsOf: ProjectStore.framesURL(id)),
              let sidecar = try? JSONDecoder().decode(ScanVideoRecorder.Sidecar.self, from: data) else { return true }
        var wanted = FeatureSpotParser.sampleTimes(sidecar.poses, limit: 24)
        // Moments the phone was pointed up at the ceiling (a skylight), which spacing by distance can miss.
        for up in CeilingPlacement.lookingUpTimes(track.cameras) where !wanted.contains(where: { abs($0 - up) < 0.5 }) {
            wanted.append(up)
        }
        let times = wanted.sorted()
        guard !times.isEmpty else { return true }
        let url = ProjectStore.videoURL(id)
        let stills: [(time: Double, jpeg: Data)] = await Task.detached(priority: .utility) {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 768, height: 768)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.3, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.3, preferredTimescale: 600)
            var out: [(time: Double, jpeg: Data)] = []
            for time in times {
                guard let cg = try? generator.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil),
                      let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.6) else { continue }
                out.append((time, jpeg))
            }
            return out
        }.value
        guard !stills.isEmpty else { return true }

        let ask = """
        These are numbered stills from a walk through a home. List built-in features of the building that a room scanner \
        would not report: fireplace, indoor garden or zen garden, wine wall, bar, built-in bench, water feature, skylight, \
        sauna heater, lift, column. Do not list furniture, appliances, doors, windows, cupboards, stairs or anything loose. \
        Only list what you can clearly see. Reply with JSON only, a list (empty if none): \
        [{"frame": the still's number, "what": "one or two words", "x": 0 to 1 across, "y": 0 to 1 down}], \
        x and y being the middle of the feature in that still.
        """
        var spots: [FeatureSpotParser.Spot] = []
        var answered = false
        var start = 0
        while start < stills.count {
            let end = min(stills.count, start + 8)
            var parts: [ClaudeAPI.Part] = []
            for n in start..<end {
                parts.append(.text("Still \(n)"))
                parts.append(.jpeg(stills[n].jpeg))
            }
            parts.append(.text(ask))
            if let text = try? await ClaudeAPI.send(key: key, model: InspectionAI.model, system: nil, parts: parts, maxTokens: 500, timeout: 45) {
                answered = true
                spots += FeatureSpotParser.spots(from: text, frames: stills.count).filter { $0.frame >= start && $0.frame < end }
            }
            start = end
        }
        guard answered else { return false }

        // Each one goes where its line of sight meets a wall or the floor on the plan; a skylight (or
        // anything else on the ceiling) where it meets the ceiling, and onto the room it is over.
        // The camera was recorded as scanned; the plan may have been scaled since by a laser measurement.
        let scale = home.calibrationScale > 0 ? home.calibrationScale : 1
        let levelHeights = track.floors
        var placed: [(what: String, at: Point2)] = []
        var found: [SpottedFeature] = ProjectStore.spotted(id)
        for spot in spots {
            let tap = Point2(spot.x, spot.y)
            let time = stills[spot.frame].time
            let overhead = CeilingPlacement.isOverhead(spot.what)
            var seen: Vec3?
            if overhead {
                seen = CeilingPlacement.place(tap: tap, at: time, in: track) { q, low, high in
                    CeilingPlacement.hasFloor(at: q * scale, from: low, to: high, floors: home.floors, heights: levelHeights)
                }
            }
            if seen == nil { seen = PinGeometry.place(tap: tap, at: time, in: track) }
            guard let world = seen else { continue }
            let p = Point2(world.x, world.z) * scale
            if FeatureSpotParser.isRepeat(spot.what, at: p, among: placed, within: 1.5) { continue }
            let room = overhead
                ? CeilingPlacement.planRoom(at: p, height: world.y, floors: home.floors, heights: levelHeights)
                : RoomLocator.planRoom(at: p, floors: home.floors)
            guard let hit = room,
                  let floorIndex = home.floors.firstIndex(where: { $0.id == hit.floor.id }) else { continue }
            // Already on the plan from the user's own mark, or from the scanner: leave it.
            if case .fixture(let symbol, _, _) = MarkCatalog.item(for: spot.what),
               home.floors[floorIndex].icons.contains(where: { $0.symbol == symbol && $0.position.distance(to: p) < 1.5 }) { continue }
            if home.floors[floorIndex].labels.contains(where: { MarkCatalog.same($0.text, spot.what) && $0.position.distance(to: p) < 1.5 }) { continue }
            if found.contains(where: { MarkCatalog.same($0.what, spot.what) && Point2($0.x, $0.y).distance(to: p) < 1.5 }) { continue }
            placed.append((spot.what, p))
            found.append(SpottedFeature(what: spot.what, x: p.x, y: p.y, floor: floorIndex, applied: false))
        }
        ProjectStore.saveSpotted(found, for: id)
        if !placed.isEmpty { NotificationCenter.default.post(name: .featuresSpotted, object: id) }
        return true
    }
}

extension EditorModel {
    /// Takes in features found in the scan's video since this plan was last open: each is added to
    /// the plan with a keep-or-remove row ("Fireplace in Living").
    func adoptSpotted() {
        var list = ProjectStore.spotted(project.id)
        guard list.contains(where: { !$0.applied }) else { return }
        setQuietly { project in
            for i in list.indices where !list[i].applied {
                list[i].applied = true
                let item = list[i]
                guard project.floors.indices.contains(item.floor) else { continue }
                let p = Point2(item.x, item.y)
                let roomName = project.floors[item.floor].room(containing: p).map { ApproximateText.name($0) }
                guard let iconID = project.floors[item.floor].addMark(label: item.what, at: p) else { continue }
                var checks = project.floors[item.floor].checks ?? []
                checks.append(PlanCheck(kind: "feature", text: roomName.map { "\(item.what) in \($0)" } ?? item.what, roomID: iconID))
                project.floors[item.floor].checks = checks
            }
        }
        ProjectStore.saveSpotted(list, for: project.id)
    }
}
