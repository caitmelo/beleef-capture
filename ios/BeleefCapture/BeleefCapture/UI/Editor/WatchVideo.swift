import AVFoundation
import SwiftUI

/// A moment of the scan video to play for something tapped on the plan.
struct WatchMoment: Identifiable {
    let id = UUID()
    var time: Double
    var title: String
}

/// When each thing on the plan was filmed, read once per home from the scan's notes and the camera's
/// recorded path. Nothing is known (and Watch is hidden) for a home without a scan video.
@MainActor
final class WatchTimes: ObservableObject {
    static let shared = WatchTimes()

    @Published private var watches: [UUID: ElementWatch] = [:]
    private var loading: Set<UUID> = []
    /// Moments already worked out, by home, level and thing.
    private var found: [String: Double?] = [:]

    /// Reads the scan and camera path for this home in the background.
    func prepare(_ project: Project) {
        let id = project.id
        let levels = project.floors.count
        guard ProjectStore.hasVideo(id), !loading.contains(id) else { return }
        loading.insert(id)
        Task {
            let watch = await Task.detached(priority: .utility) { WatchTimes.read(id, levels: levels) }.value
            self.loading.remove(id)
            self.found = self.found.filter { !$0.key.hasPrefix(id.uuidString) }
            self.watches[id] = watch
        }
    }

    nonisolated private static func read(_ id: UUID, levels: Int) -> ElementWatch {
        var items: [ElementWatch.Item] = []
        var seen: [UUID: [Double]] = [:]
        if let data = try? Data(contentsOf: ProjectStore.scanURL(id)) {
            seen = ElementWatch.seenAt(scanFile: data)
            // Placing RoomPlan's items is only worth it when the notes say when they were seen.
            if !seen.isEmpty, let made = ProjectStore.builtScan(id) {
                items = ElementWatch.items(in: made.scan, transform: made.built.transform, levels: levels)
            }
        }
        var poses: [RoomLocator.Pose] = []
        var heights: [Double]?
        if let data = try? Data(contentsOf: ProjectStore.framesURL(id)),
           let sidecar = try? JSONDecoder().decode(ScanVideoRecorder.Sidecar.self, from: data) {
            poses = sidecar.posesWithHeights
            heights = sidecar.floors?.count == levels ? sidecar.floors : nil
        }
        return ElementWatch(items: items, seenAt: seen, poses: poses, floorHeights: heights)
    }

    /// The moment to play for what the panel shows, or nil when there is none.
    func moment(for panel: EditorPanel, in project: Project, floorIndex: Int) -> Double? {
        guard let watch = watches[project.id], project.floors.indices.contains(floorIndex) else { return nil }
        let key = "\(project.id.uuidString)|\(floorIndex)|\(panel)"
        if let known = found[key] { return known }
        let floor = project.floors[floorIndex]
        var value: Double?
        if let target = Self.target(for: panel, on: floor) {
            let level: Int? = project.floors.count > 1 ? floorIndex : nil
            value = watch.moment(for: target, level: level, scale: project.calibrationScale, floors: project.floors)
        }
        found[key] = value
        return value
    }

    private static func target(for panel: EditorPanel, on floor: Floor) -> ElementWatch.Target? {
        switch panel {
        case .room(let id):
            guard let room = floor.rooms.first(where: { $0.id == id }) else { return nil }
            return .room(id, floor.polygon(of: room))
        case .wall(let id):
            guard let wall = floor.wall(id), let ends = floor.ends(of: wall) else { return nil }
            return .wall(ends.0, ends.1)
        case .opening(let id):
            guard let o = floor.openings.first(where: { $0.id == id }), let c = floor.center(of: o) else { return nil }
            let kind: ElementWatch.Kind
            switch o.kind {
            case .window: kind = .window
            case .opening: kind = .opening
            default: kind = .door
            }
            return .point(c, kind)
        case .icon(let id):
            guard let icon = floor.icons.first(where: { $0.id == id }) else { return nil }
            return .point(icon.position, .object)
        default:
            return nil
        }
    }
}

/// "Watch" beside the title of the selection panel: plays the scan video where this was filmed.
struct WatchButton: View {
    @ObservedObject var model: EditorModel
    let panel: EditorPanel
    let title: String
    @ObservedObject private var times = WatchTimes.shared

    var body: some View {
        if let moment = times.moment(for: panel, in: model.project, floorIndex: model.floorIndex) {
            Button {
                model.saveNow()
                model.watchingMoment = WatchMoment(time: moment, title: title)
            } label: {
                Label("Watch", systemImage: "play.fill")
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Theme.ink, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Watch where this was scanned")
        }
    }
}

/// The scan video from just before the moment something was filmed, with a way back to the plan.
struct ElementVideoSheet: View {
    let projectID: UUID
    let moment: WatchMoment
    @Environment(\.dismiss) private var dismiss
    @StateObject private var walk = WalkPlayer()

    private var start: Double { ElementWatch.start(at: moment.time) }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Button { dismiss() } label: {
                    Label("Back to plan", systemImage: "chevron.left")
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 38)
                        .background(.white.opacity(0.16), in: Capsule())
                }
                Spacer()
            }
            Text(moment.title).font(Theme.title(24)).foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
            playerView
            Text("Scanned at \(WalkPlayer.clock(moment.time)) of the scan video")
                .font(.footnote).foregroundStyle(.white.opacity(0.7))
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Play from here again") {
                walk.seek(start)
                walk.play(rewindAtEnd: false)
            }
            .font(.system(.subheadline, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(.white.opacity(0.16), in: Capsule())
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .onAppear {
            walk.load(ProjectStore.videoURL(projectID))
            walk.seek(start)
            walk.play(rewindAtEnd: false)
        }
        .onDisappear { walk.close() }
    }

    private var playerView: some View {
        Button { walk.toggle() } label: {
            ZStack {
                PlayerSurface(player: walk.player)
                    .aspectRatio(walk.aspect, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                if !walk.playing {
                    Image(systemName: "play.fill").font(.system(.title, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 64, height: 64).background(.black.opacity(0.5), in: Circle())
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(walk.playing ? "Pause" : "Play")
    }
}
