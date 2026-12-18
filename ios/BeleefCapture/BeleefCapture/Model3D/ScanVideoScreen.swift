import AVFoundation
import SwiftUI

/// The whole scan video with a scrubber, and a dot on the plan showing where the phone was at that
/// moment, so it is easy to tell which room is the living room, the dining room or the kitchen.
struct ScanVideoScreen: View {
    let project: Project
    let floor: Floor
    @Environment(\.dismiss) private var dismiss
    @StateObject private var walk = WalkPlayer()
    @State private var poses: [RoomLocator.Pose] = []
    @State private var floorHeights: [Double] = []
    @State private var scrubbing = false
    @State private var scrubTime = 0.0

    private var shownTime: Double { scrubbing ? scrubTime : walk.time }

    /// Where the phone was, on the plan as it is drawn now.
    private var pose: RoomLocator.Pose? { RoomLocator.pose(at: shownTime, in: poses) }
    /// This screen's level, and the level the camera was on at this moment (when the scan recorded heights).
    private var thisLevel: Int? { project.floors.firstIndex { $0.id == floor.id } }
    private var cameraLevel: Int? {
        guard floorHeights.count > 1, floorHeights.count == project.floors.count,
              let h = pose?.height else { return nil }
        return RoomLocator.level(ofHeight: h, floorHeights: floorHeights)
    }
    /// True when the video is showing a different level from the plan on screen.
    private var onOtherLevel: Bool {
        guard let cameraLevel, let thisLevel else { return false }
        return cameraLevel != thisLevel
    }
    private var position: Point2? { onOtherLevel ? nil : pose.map { $0.point * project.calibrationScale } }
    private var roomName: String? {
        // A climb is the stairs, whatever room is drawn under it.
        if RoomLocator.onStairs(at: shownTime, in: poses) { return "Stairs" }
        if onOtherLevel, let cameraLevel, project.floors.indices.contains(cameraLevel) { return nil }
        guard let position, let hit = RoomLocator.planRoom(at: position, floors: [floor]) else { return nil }
        return hit.room.name.isEmpty ? hit.room.kind.title : hit.room.name
    }

    var body: some View {
        VStack(spacing: 12) {
            Button { walk.toggle() } label: {
                ZStack {
                    PlayerSurface(player: walk.player)
                        .aspectRatio(walk.aspect, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    if !walk.playing {
                        Image(systemName: "play.fill").font(.system(.title2, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 56, height: 56).background(.black.opacity(0.5), in: Circle())
                    }
                }
            }
            .buttonStyle(.plain)
            .frame(maxHeight: UIScreen.main.bounds.height * 0.42)
            .accessibilityLabel(walk.playing ? "Pause" : "Play")

            HStack(spacing: 10) {
                Text(WalkPlayer.clock(shownTime)).font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
                Slider(value: Binding(get: { shownTime }, set: { t in
                    scrubTime = t
                    walk.seek(t)
                }), in: 0...max(walk.duration, 0.1), onEditingChanged: { editing in
                    if editing {
                        scrubTime = walk.time
                        walk.pause()
                    }
                    scrubbing = editing
                })
                .tint(Theme.ink)
                Text(WalkPlayer.clock(walk.duration)).font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
            }

            HStack {
                Text(roomName.map { "In: \($0)" } ?? (poses.isEmpty ? "This scan has no position track"
                     : (onOtherLevel ? "This part of the video is on \(project.floors[cameraLevel ?? 0].name)" : "Between rooms")))
                    .font(.system(.subheadline, weight: .semibold)).foregroundStyle(Theme.ink)
                Spacer()
            }

            // The plan, with the phone's position and the way it was facing.
            Canvas { context, size in
                guard let b = floor.bounds else { return }
                let vp = PlanViewport.fit(min: b.min, max: b.max, in: CGRect(origin: .zero, size: size), margin: 14)
                let shown: PlanTemplate = project.template == .mono ? .mono : .colour
                let style = PlanStyle.make(shown, accent: UIColor(hex: project.accentHex) ?? .systemTeal,
                                           overrides: project.brandTemplate(for: shown))
                context.withCGContext { cg in
                    UIGraphicsPushContext(cg)
                    var options = PlanDrawOptions.forProject(project)
                    options.minimumFontSize = 8
                    PlanRenderer.draw(floor, in: cg, viewport: vp, style: style, options: options)
                    UIGraphicsPopContext()
                }
                if let position, let pose {
                    let c = vp.screen(position)
                    // A wedge for the way the camera faced, then the dot.
                    let h = pose.heading
                    var wedge = Path()
                    wedge.move(to: c)
                    wedge.addLine(to: CGPoint(x: c.x + 26 * CGFloat(sin(h - 0.4)), y: c.y - 26 * CGFloat(cos(h - 0.4))))
                    wedge.addLine(to: CGPoint(x: c.x + 26 * CGFloat(sin(h + 0.4)), y: c.y - 26 * CGFloat(cos(h + 0.4))))
                    wedge.closeSubpath()
                    context.fill(wedge, with: .color(Color.blue.opacity(0.25)))
                    let dot = CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14)
                    context.fill(Path(ellipseIn: dot.insetBy(dx: -3, dy: -3)), with: .color(.white))
                    context.fill(Path(ellipseIn: dot), with: .color(.blue))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))
        }
        .padding(16)
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle("Scan video")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .onAppear {
            walk.load(ProjectStore.videoURL(project.id))
            if let data = try? Data(contentsOf: ProjectStore.framesURL(project.id)),
               let sidecar = try? JSONDecoder().decode(ScanVideoRecorder.Sidecar.self, from: data) {
                poses = sidecar.posesWithHeights
                floorHeights = sidecar.floors ?? []
                // Open on this level's own footage, never on another level's.
                if let level = thisLevel,
                   let start = RoomLocator.firstTime(onLevel: level, poses: poses, floorHeights: floorHeights) {
                    walk.seek(max(start - 1, 0))
                }
            }
        }
        .onDisappear { walk.close() }
    }
}
