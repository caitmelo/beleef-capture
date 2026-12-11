import SwiftUI
import UIKit

extension Notification.Name {
    /// Posted when a home's yard has been read or its picture made. `object` is the home's id.
    static let yardChanged = Notification.Name("beleef.yardChanged")
}

extension ProjectStore {
    /// Where a home keeps what was recorded outside: the stills and the track.
    nonisolated static func outdoorFolder(_ id: UUID) -> URL { folder(id).appendingPathComponent("outdoor", isDirectory: true) }
    nonisolated static func outdoorTrackURL(_ id: UUID) -> URL { outdoorFolder(id).appendingPathComponent("track.json") }
    /// The overhead picture made from the walk.
    nonisolated static func walkURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("walk.png") }

    nonisolated static func hasOutdoor(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: outdoorTrackURL(id).path) }

    /// Moves what the scan recorded outside into the home's folder. Does nothing when nothing was recorded.
    nonisolated static func adoptOutdoor(for id: UUID) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: OutdoorRecorder.trackURL.path) else { return }
        try? fm.removeItem(at: outdoorFolder(id))
        try? fm.moveItem(at: OutdoorRecorder.pendingFolder, to: outdoorFolder(id))
    }

    nonisolated static func outdoorTrack(_ id: UUID) -> OutdoorTrack? {
        guard let data = try? Data(contentsOf: outdoorTrackURL(id)) else { return nil }
        return try? JSONDecoder().decode(OutdoorTrack.self, from: data)
    }

    func walkImage(_ project: Project) -> UIImage? {
        guard project.site.walkImage != nil else { return nil }
        return UIImage(contentsOfFile: Self.walkURL(project.id).path)
    }
}

/// Turns the walk outside into the yard on the site plan: makes the overhead picture, then has the
/// AI read it. Runs in the background after a scan, and again when a connection comes back.
@MainActor
final class YardBuilder: ObservableObject {
    static let shared = YardBuilder()

    /// What is happening for a home right now, as a line to show. Nil when idle.
    @Published private(set) var status: [UUID: String] = [:]
    private var running: Set<UUID> = []

    func isBusy(_ id: UUID) -> Bool { running.contains(id) }

    /// Makes the picture if there isn't one, then reads it. Safe to call again; it does only what is left.
    /// `reread` reads the picture again even if it was read before.
    func run(_ id: UUID, store: ProjectStore, reread: Bool = false) {
        guard !running.contains(id), ProjectStore.hasOutdoor(id) else { return }
        running.insert(id)
        Task {
            await work(id, store: store, reread: reread)
            running.remove(id)
            status[id] = nil
        }
    }

    /// Reads every yard that was waiting for a connection.
    func runWaiting(store: ProjectStore) {
        guard Connectivity.isOnline else { return }
        for p in store.projects where p.site.yardPending == "offline" { run(p.id, store: store) }
    }

    private func work(_ id: UUID, store: ProjectStore, reread: Bool) async {
        guard let track = ProjectStore.outdoorTrack(id), !track.isEmpty,
              let scanData = try? Data(contentsOf: ProjectStore.scanURL(id)), let scan = ScanParser.parse(scanData) else { return }
        let transform = PlanBuilder.build(scan).transform
        // 1. The overhead picture.
        var grid: MosaicGrid?
        if let p = store.project(id), p.site.walkImage != nil, let s = p.site.walkScale, let o = p.site.walkOrigin,
           let img = UIImage(contentsOfFile: ProjectStore.walkURL(id).path)?.cgImage {
            grid = MosaicGrid(origin: o, scale: s, width: img.width, height: img.height)
        } else if !track.keys.isEmpty {
            status[id] = "Making the picture of the yard…"
            let folder = ProjectStore.outdoorFolder(id)
            let made: MosaicGrid? = await Task.detached(priority: .utility) { () -> MosaicGrid? in
                guard let result = GroundMosaic.build(folder: folder, track: track, transform: transform),
                      let data = UIImage(cgImage: result.image).pngData() else { return nil }
                do { try data.write(to: ProjectStore.walkURL(id), options: .atomic) } catch { return nil }
                return result.grid
            }.value
            grid = made
            if let made, var p = store.project(id) {
                p.site.walkImage = "walk.png"
                p.site.walkScale = made.scale
                p.site.walkOrigin = made.origin
                if p.site.source == .none {
                    p.site.source = .walk
                    p.site.showOnPlan = true
                }
                store.save(p)
                NotificationCenter.default.post(name: .yardChanged, object: id)
            }
        }

        // 2. What the person named as they walked, so the yard is never empty even with no picture.
        if var p = store.project(id) {
            let before = p.site.features
            for mark in track.marks {
                let at = transform.apply(Point2(mark.x, mark.z))
                if p.site.features.contains(where: { $0.hit(at, slop: 1.0) }) { continue }
                let match = YardWords.match(mark.kind)
                let kind = match?.kind ?? .other
                let size: (Double, Double) = kind == .pool ? (6, 3) : (kind == .driveway ? (3, 6) : (2.5, 2.5))
                // Named by the app: one never confirmed ends in "?", and one beyond the lot boundary may be next door.
                let lot = p.site.boundary.count >= 3 ? p.site.boundary : nil
                let said = OutdoorSpotting.siteLabel(kind: mark.kind, unsure: mark.unsure == true, auto: mark.source == OutdoorSpotting.autoSource,
                                                     onProperty: OutdoorSpotting.onProperty(at, boundary: lot))
                var f = SiteFeature.make(kind: kind, form: .rect, center: at, width: size.0, height: size.1,
                                         label: said ?? (match == nil ? mark.kind : match?.label))
                f.check = true
                f.isManual = false
                p.site.features.append(f)
            }
            if p.site.features != before {
                if p.site.source == .none { p.site.source = .walk; p.site.showOnPlan = true }
                store.save(p)
                NotificationCenter.default.post(name: .yardChanged, object: id)
            }
        }

        // 3. The AI reads the picture.
        guard let grid, let image = UIImage(contentsOfFile: ProjectStore.walkURL(id).path)?.cgImage,
              var p = store.project(id) else { return }
        let alreadyRead = p.site.features.contains { !$0.isManual && $0.check != true } && p.site.yardPending == nil
        guard reread || !alreadyRead else { return }
        status[id] = "Reading the yard…"
        let house = SiteRenderer.house(p)?.bounds.map { [$0.min, $0.max] } ?? []
        do {
            let found = try await YardTracer.trace(image: image, grid: grid, track: track, transform: transform, house: house)
            guard var now = store.project(id) else { return }
            // Keep what the person made or changed, and anything they named on the walk that the
            // reading didn't cover; replace earlier readings.
            let named = now.site.features.filter { !$0.isManual && $0.check == true && $0.frame != nil }
            var next = YardParser.merge(found, into: now.site.features)
            for m in named where !next.contains(where: { $0.hit(m.middle, slop: 0.5) }) { next.append(m) }
            now.site.features = next
            now.site.yardPending = found.isEmpty ? YardTracer.Failure.nothing.localizedDescription : nil
            if now.site.source == .none, !found.isEmpty { now.site.source = .walk; now.site.showOnPlan = true }
            p = now
        } catch YardTracer.Failure.offline {
            p.site.yardPending = "offline"
        } catch {
            p.site.yardPending = (error as? LocalizedError)?.errorDescription ?? "The yard couldn't be read. Try again."
        }
        store.save(p)
        NotificationCenter.default.post(name: .yardChanged, object: id)
    }
}

/// The line shown for a yard that hasn't been read.
enum YardText {
    static func waiting(_ pending: String?) -> String? {
        guard let pending else { return nil }
        return pending == "offline" ? "Yard is waiting for internet" : pending
    }

    /// "Yard: 7 things found", or nil when there is nothing to say.
    static func found(_ site: SitePlan) -> String? {
        let n = site.features.count
        guard n > 0 else { return nil }
        let check = site.features.filter { $0.check == true }.count
        return "Yard: \(n) thing\(n == 1 ? "" : "s") found" + (check > 0 ? ", \(check) to check" : "")
    }
}
