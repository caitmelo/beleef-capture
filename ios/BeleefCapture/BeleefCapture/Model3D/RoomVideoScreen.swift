import AVFoundation
import SwiftUI

/// Which room's part of the scan video to show.
struct RoomVideoTarget: Identifiable {
    var roomID: UUID
    var id: UUID { roomID }
}

/// The part of the scan video filmed inside one room, opened by tapping the room on the 3D model.
/// The longest visit plays first, then any others.
struct RoomVideoScreen: View {
    let project: Project
    let floor: Floor
    @State var roomID: UUID
    @Environment(\.dismiss) private var dismiss
    @StateObject private var walk = WalkPlayer()
    @State private var poses: [RoomLocator.Pose] = []
    @State private var floorHeights: [Double]?
    @State private var visits: [RoomVisit] = []
    @State private var part = 0
    @State private var ready = false

    private var hasVideo: Bool { ProjectStore.hasVideo(project.id) }
    private var room: Room? { floor.rooms.first { $0.id == roomID } }
    private var visit: RoomVisit? { visits.indices.contains(part) ? visits[part] : nil }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 14) {
                HStack {
                    Button { dismiss() } label: {
                        Label("Back to plan", systemImage: "chevron.left").font(.system(.subheadline, weight: .semibold))
                            .foregroundStyle(.white).padding(.horizontal, 14).frame(height: 38)
                            .background(.white.opacity(0.16), in: Capsule())
                    }
                    Spacer()
                }
                Text(room?.name ?? "Room").font(Theme.title(24)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                content
                Spacer(minLength: 0)
                if floor.rooms.count > 1 {
                    HStack(spacing: 10) {
                        Button("Previous room") { step(-1) }.buttonStyle(RoomVideoButton())
                        Button("Next room") { step(1) }.buttonStyle(RoomVideoButton())
                    }
                }
            }
            .padding(18)
        }
        .environment(\.colorScheme, .dark)
        .onAppear { open() }
        .onDisappear { walk.close() }
        .onChange(of: roomID) { _, _ in show() }
        .onChange(of: walk.time) { _, now in
            // Stop at the end of this visit and carry on with the next.
            if let visit, walk.playing, now >= visit.end { finishPart() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if !hasVideo {
            note("Scan this home again to get room videos")
        } else if let visit {
            Button { toggle() } label: {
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
            ProgressView(value: progress(visit)).tint(.white)
            Text("\(WalkPlayer.clock(visit.start)) to \(WalkPlayer.clock(visit.end)) of the scan video"
                 + (visits.count > 1 ? " · part \(part + 1) of \(visits.count)" : ""))
                .font(.footnote).foregroundStyle(.white.opacity(0.7))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if ready {
            note("The camera didn't go into this room during the scan")
        } else {
            ProgressView().tint(.white).frame(maxWidth: .infinity, minHeight: 200)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(.callout, weight: .medium)).foregroundStyle(.white.opacity(0.8))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 220)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func progress(_ visit: RoomVisit) -> Double {
        guard visit.length > 0 else { return 0 }
        return min(max((walk.time - visit.start) / visit.length, 0), 1)
    }

    // MARK: Playing

    private func open() {
        guard hasVideo else {
            ready = true
            return
        }
        walk.load(ProjectStore.videoURL(project.id))
        if let data = try? Data(contentsOf: ProjectStore.framesURL(project.id)),
           let sidecar = try? JSONDecoder().decode(ScanVideoRecorder.Sidecar.self, from: data) {
            poses = sidecar.posesWithHeights
            floorHeights = sidecar.floors
        }
        show()
    }

    private func show() {
        walk.pause()
        visits = RoomLocator.visits(to: roomID, poses: poses, floors: project.floors, scale: project.calibrationScale, floorHeights: floorHeights)
        part = 0
        ready = true
        startPart()
    }

    private func startPart() {
        guard let visit else { return }
        walk.seek(visit.start)
        walk.play(rewindAtEnd: false)
    }

    private func finishPart() {
        walk.pause()
        if part + 1 < visits.count {
            part += 1
            startPart()
        }
    }

    private func toggle() {
        guard let visit else { return }
        if walk.playing {
            walk.pause()
        } else if walk.time >= visit.end - 0.05 || walk.time < visit.start - 0.05 {
            // Finished: play this room again from its first visit.
            part = 0
            startPart()
        } else {
            walk.play(rewindAtEnd: false)
        }
    }

    private func step(_ by: Int) {
        let rooms = floor.rooms
        guard let i = rooms.firstIndex(where: { $0.id == roomID }), !rooms.isEmpty else { return }
        roomID = rooms[(i + by + rooms.count) % rooms.count].id
    }
}

private struct RoomVideoButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.subheadline, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(.white.opacity(configuration.isPressed ? 0.28 : 0.16), in: Capsule())
    }
}
