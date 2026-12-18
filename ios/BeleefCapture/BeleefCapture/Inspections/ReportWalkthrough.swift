import AVFoundation
import PencilKit
import SwiftUI
import UIKit

// MARK: - Video player shared by the walk-through and the room videos

/// Plays one video and publishes where it is up to.
@MainActor
final class WalkPlayer: ObservableObject {
    let player = AVPlayer()
    @Published var time = 0.0
    @Published var duration = 1.0
    @Published var playing = false
    /// Width over height of the picture as shown.
    @Published var aspect: CGFloat = 0.75
    /// False until the video's real length has been read.
    private var lengthKnown = false

    private var observer: Any?
    private var loaded: URL?

    func load(_ url: URL) {
        if observer == nil {
            observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
                let seconds = t.seconds
                Task { @MainActor [weak self] in self?.tick(seconds) }
            }
        }
        guard loaded != url else { return }
        loaded = url
        let asset = AVURLAsset(url: url)
        player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
        player.actionAtItemEnd = .pause
        Task { [weak self] in
            var shape: CGFloat?
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let size = try? await track.load(.naturalSize),
               let turn = try? await track.load(.preferredTransform) {
                let box = CGRect(origin: .zero, size: size).applying(turn)
                if box.height != 0 { shape = abs(box.width / box.height) }
            }
            let length = try? await asset.load(.duration)
            guard let self else { return }
            if let shape, shape > 0 { self.aspect = shape }
            if let length, length.seconds.isFinite, length.seconds > 0 {
                self.duration = length.seconds
                self.lengthKnown = true
            }
        }
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite else { return }
        time = seconds
        let running = player.rate != 0
        if playing != running { playing = running }
    }

    func seek(_ seconds: Double) {
        let t = lengthKnown ? min(max(seconds, 0), duration) : max(seconds, 0)
        time = t
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Starts again from the beginning when the video has run out, unless told not to.
    func play(rewindAtEnd: Bool = true) {
        if rewindAtEnd, lengthKnown, time >= duration - 0.1 { seek(0) }
        player.play()
        playing = true
    }

    func pause() {
        player.pause()
        playing = false
    }

    func toggle() {
        if playing { pause() } else { play() }
    }

    /// Call when the screen goes away.
    func close() {
        player.pause()
        playing = false
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
    }

    static func clock(_ seconds: Double) -> String {
        let s = Int(max(0, seconds).rounded(.down))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer? { layer as? AVPlayerLayer }
}

struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.backgroundColor = .black
        view.playerLayer?.videoGravity = .resizeAspect
        view.playerLayer?.player = player
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        if view.playerLayer?.player !== player { view.playerLayer?.player = player }
    }
}

// MARK: - The walk-through tab

/// A bubble as drawn at this moment.
private struct ShownPin: Identifiable {
    var pin: ReportPin
    var at: Point2
    var id: UUID { pin.id }
}

/// A tap on the video that hasn't been told what it is yet.
private struct PendingTap {
    var screen: Point2
    var time: Double
    var room: String
}

/// The condition report as a video: tap a bubble to edit its line of the form, or tap the video to add one.
struct ReportWalkthrough: View {
    @ObservedObject var model: ReportModel
    @StateObject private var walk = WalkPlayer()
    @State private var track: WalkTrack?
    @State private var selected: UUID?
    @State private var asking: PendingTap?
    @State private var marking: ReportPin?
    /// Drawing a box on the video to note an area.
    @State private var boxing = false
    @State private var dragFrom: Point2?
    @State private var dragTo: Point2?
    @State private var selectedArea: UUID?
    /// The room being renamed from its tab, and the name being typed.
    @State private var renamingRoom: String?
    @State private var newRoomName = ""

    private var locked: Bool { model.report.isLocked }

    private var hasVideo: Bool {
        model.report.hasVideo && FileManager.default.fileExists(atPath: InspectionStore.videoURL(model.id).path)
    }

    var body: some View {
        Group {
            if hasVideo {
                VStack(spacing: 0) {
                    video
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            controls
                            roomChips
                            panel
                        }
                        .padding(14)
                        .padding(.bottom, 30)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            } else {
                VStack(spacing: 8) {
                    Text("No video with this report").font(.system(.body, weight: .semibold))
                    Text("Record the inspection as a video, or make the report from a scan, to walk through it here.")
                        .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                }
                .padding(30)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            guard hasVideo else { return }
            walk.load(InspectionStore.videoURL(model.id))
            if track == nil { track = InspectionStore.track(model.id) }
        }
        .onDisappear { walk.close() }
        // A typed note with no room in it is about the open bubble, or the room that is playing.
        .onAppear { focusTypeBar() }
        .onChange(of: selected) { _, _ in focusTypeBar() }
        .onChange(of: currentRoom) { _, _ in focusTypeBar() }
        .alert("Rename room", isPresented: Binding(get: { renamingRoom != nil }, set: { if !$0 { renamingRoom = nil } })) {
            TextField("Room name", text: $newRoomName)
            Button("Save") { renameRoom() }
            Button("Cancel", role: .cancel) { renamingRoom = nil }
        } message: {
            Text("The room is renamed on the report too.")
        }
        .sheet(item: $marking) { pin in
            PinMarkupSheet(reportID: model.id, time: pin.time, label: model.report.label(of: pin)) { image in
                savePhoto(image, for: pin.id)
            }
        }
    }

    // MARK: Video

    private var shown: [ShownPin] {
        model.report.visiblePins(at: walk.time, track: track).map { ShownPin(pin: $0.pin, at: $0.at) }
    }

    private var currentRoom: String? { model.report.room(at: walk.time) }

    private var video: some View {
        // Sized to the footage: as wide as the screen allows, up to a little over half its height, with
        // no black bars either side. The panel scrolls beneath.
        let screen = UIScreen.main.bounds.size
        let aspect = max(walk.aspect, 0.3)
        let height = min(screen.width / aspect, screen.height * 0.55)
        return ZStack {
            Theme.paper
            PlayerSurface(player: walk.player)
                .aspectRatio(aspect, contentMode: .fit)
                .overlay {
                    GeometryReader { geo in
                        pinLayer(geo.size)
                    }
                }
                // Pinch to look closer; the bubbles stay on what they point at.
                .pinchToZoom(max: 4, doubleTap: false, enabled: !boxing)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .overlay(alignment: .topLeading) {
            Text([currentRoom, WalkPlayer.clock(walk.time)].compactMap { $0 }.joined(separator: " · "))
                .font(.system(.caption, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 10).frame(height: 26)
                .background(.black.opacity(0.55), in: Capsule())
                .padding(10)
                .allowsHitTesting(false)
        }
    }

    private func pinLayer(_ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { value in
                    guard size.width > 0, size.height > 0 else { return }
                    tapVideo(Point2(Double(value.location.x / size.width), Double(value.location.y / size.height)))
                })
            ForEach(shown) { entry in
                Button { select(entry.pin.id) } label: {
                    PinBubble(label: model.report.label(of: entry.pin), red: model.report.needsAttention(entry.pin),
                              chosen: selected == entry.pin.id)
                }
                .buttonStyle(.plain)
                // The dot at the foot of the bubble sits on the point.
                .position(x: CGFloat(entry.at.x) * size.width, y: CGFloat(entry.at.y) * size.height - PinBubble.height / 2)
            }
            if let asking {
                Circle().stroke(Color.white, lineWidth: 2).frame(width: 22, height: 22)
                    .position(x: CGFloat(asking.screen.x) * size.width, y: CGFloat(asking.screen.y) * size.height)
                    .allowsHitTesting(false)
            }
            ForEach(model.report.visibleAreas(at: walk.time)) { area in
                areaBox(area, size)
            }
            if boxing {
                // On top of everything while a box is being drawn, so the drag isn't taken for a tap.
                Color.white.opacity(0.001)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard size.width > 0, size.height > 0 else { return }
                            dragFrom = Point2(Double(value.startLocation.x / size.width), Double(value.startLocation.y / size.height))
                            dragTo = Point2(Double(value.location.x / size.width), Double(value.location.y / size.height))
                        }
                        .onEnded { _ in finishBox() })
                if let a = dragFrom, let b = dragTo {
                    let w = CGFloat(abs(b.x - a.x)) * size.width, h = CGFloat(abs(b.y - a.y)) * size.height
                    Rectangle().stroke(Color.red, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .frame(width: max(w, 1), height: max(h, 1))
                        .position(x: CGFloat(min(a.x, b.x)) * size.width + w / 2, y: CGFloat(min(a.y, b.y)) * size.height + h / 2)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    /// A noted area: a red outline with its label in the corner. Tap to edit it.
    private func areaBox(_ area: AreaNote, _ size: CGSize) -> some View {
        let w = CGFloat(area.width) * size.width, h = CGFloat(area.height) * size.height
        let chosen = selectedArea == area.id
        return Button { selectArea(area.id) } label: {
            Rectangle().fill(Color.red.opacity(0.08))
                .overlay(Rectangle().stroke(Color.red, lineWidth: chosen ? 3 : 2))
                .overlay(alignment: .topLeading) {
                    Text(area.label.isEmpty ? "Noted" : area.label)
                        .font(.system(.caption, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        .padding(.horizontal, 6).frame(height: 20).background(Color.red)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: max(w, 1), height: max(h, 1))
        .position(x: CGFloat(area.x) * size.width + w / 2, y: CGFloat(area.y) * size.height + h / 2)
        .accessibilityLabel("Area note: \(area.label)")
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button { walk.toggle() } label: {
                Image(systemName: walk.playing ? "pause.fill" : "play.fill").font(.system(.callout, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 40, height: 40).background(Theme.ink, in: Circle())
            }
            .accessibilityLabel(walk.playing ? "Pause" : "Play")
            Slider(value: Binding(get: { min(walk.time, walk.duration) }, set: { walk.seek($0) }), in: 0...max(walk.duration, 1))
                .tint(Theme.ink)
            Text(WalkPlayer.clock(walk.duration)).font(.footnote).monospacedDigit().foregroundStyle(Theme.muted)
            if !locked {
                Button { toggleBoxing() } label: {
                    Image(systemName: "rectangle.dashed").font(.system(.callout, weight: .semibold))
                        .foregroundStyle(boxing ? Color.white : Theme.ink)
                        .frame(width: 40, height: 40)
                        .background(boxing ? Color.red : Color.white, in: Circle())
                        .overlay(Circle().stroke(Color(white: 0.87)))
                }
                .accessibilityLabel("Note an area")
            }
        }
    }

    private var roomChips: some View {
        let rooms = model.report.filmedRooms
        return FlowLayout(spacing: 6) {
            if !locked, let current = currentRoom {
                // Rename the room playing now; or hold any room's tab.
                Button { startRename(current) } label: {
                    Label("Rename", systemImage: "pencil").font(.system(.caption, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 11).frame(height: 30)
                        .background(Theme.paper, in: Capsule())
                        .overlay(Capsule().stroke(Color(white: 0.87)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Rename \(current)")
            }
            ForEach(rooms, id: \.self) { name in
                let on = currentRoom == name
                Button {
                    selected = nil
                    asking = nil
                    if let t = model.report.firstTime(in: name) { walk.seek(t) }
                } label: {
                    Text(name).font(.system(.caption, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(on ? Color.white : Theme.ink)
                        .padding(.horizontal, 11).frame(height: 30)
                        .background(on ? Theme.ink : Color.white, in: Capsule())
                        .overlay(Capsule().stroke(Color(white: 0.87)))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if !locked { Button("Rename", systemImage: "pencil") { startRename(name) } }
                }
            }
        }
    }

    private func startRename(_ name: String) {
        walk.pause()
        newRoomName = name
        renamingRoom = name
    }

    /// Renames the report room everywhere: the form, the tabs, the bubbles and the notes.
    private func renameRoom() {
        defer { renamingRoom = nil }
        let name = newRoomName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let old = renamingRoom, !name.isEmpty, name != old,
              let r = model.report.roomIndex(named: old) else { return }
        let id = model.report.rooms[r].id
        model.change("Renamed \(old) to \(name)") { $0.renameRoom(id, to: name) }
    }

    // MARK: Panel under the video

    @ViewBuilder
    private var panel: some View {
        if let id = selectedArea, let area = model.report.areaList.first(where: { $0.id == id }) {
            areaPanel(area).disabled(locked)
        } else if boxing {
            Text("Drag a box over the area on the video, then type what it is.")
                .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).padding(.vertical, 6)
        } else if let id = selected, let pin = model.report.pinList.first(where: { $0.id == id }) {
            pinPanel(pin).disabled(locked)
        } else if let asking {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    sectionTitle("What is this?")
                    Spacer()
                    Menu(asking.room) {
                        ForEach(model.report.rooms) { room in
                            Button(room.name) { self.asking?.room = room.name }
                        }
                    }
                    .font(.system(.footnote, weight: .semibold))
                    Button("Cancel") { self.asking = nil }.font(.system(.subheadline, weight: .semibold)).foregroundStyle(Color(red: 0.70, green: 0.15, blue: 0.12))
                }
                itemChips(room: asking.room) { item in
                    let pin = model.report.addPin(room: asking.room, itemKey: item.id.uuidString, time: asking.time,
                                                  screen: asking.screen, track: track)
                    self.asking = nil
                    selected = pin.id
                }
            }
            .padding(14)
            .cardStyle()
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(locked ? "This report is finalised. Tap a bubble or a box to read it."
                     : "Tap a bubble to edit it, or tap anywhere in the video to add one. To note an area, tap the box button and drag over it.")
                    .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.vertical, 6)
                if let room = currentRoom { roomNotes(room) }
            }
        }
    }

    /// What the reading noted in the room on screen that isn't pinned on the picture (the AI didn't
    /// box it in a still): listed here by name, never put on something it may not be. Tap one to go
    /// to its photo's moment.
    @ViewBuilder
    private func roomNotes(_ room: String) -> some View {
        let notes = model.report.unpinnedNotes(room: room)
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                sectionTitle("Also noted in \(room)")
                ForEach(notes) { note in
                    let s = note.item.state(model.phase)
                    Button {
                        if let t = note.time {
                            walk.pause()
                            walk.seek(t)
                        }
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Circle().fill(s.needsAttention ? Color(red: 0.70, green: 0.15, blue: 0.12) : Theme.muted).frame(width: 7, height: 7)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(note.item.title).font(.system(.footnote, weight: .semibold)).foregroundStyle(Theme.ink)
                                if !s.comment.isEmpty {
                                    Text(s.comment).font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            Spacer()
                            if let t = note.time {
                                Text(WalkPlayer.clock(t)).font(.caption).monospacedDigit().foregroundStyle(Theme.muted)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
            .cardStyle()
        }
    }

    private func areaLabel(_ id: UUID) -> Binding<String> {
        Binding(get: { model.report.areaList.first(where: { $0.id == id })?.label ?? "" },
                set: { new in updateArea(id) { $0.label = new } })
    }

    private func areaPanel(_ area: AreaNote) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Area note").font(.system(.subheadline, weight: .semibold))
                    Text("\(area.room) · \(area.timeLabel)").font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button("Done") { selectedArea = nil }.font(.system(.subheadline, weight: .semibold)).foregroundStyle(Theme.ink)
            }
            TextField("Damaged", text: areaLabel(area.id))
                .font(.system(.subheadline))
                .padding(.horizontal, 10).padding(.vertical, 9)
                .background(Theme.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            HStack(spacing: 8) {
                Menu {
                    ForEach(model.report.rooms) { room in
                        Button(room.name) { updateArea(area.id) { $0.room = room.name } }
                    }
                } label: {
                    Text("Room: \(area.room)").font(.system(.footnote, weight: .semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).frame(height: 32)
                        .background(Color.white, in: Capsule())
                        .overlay(Capsule().stroke(Color(white: 0.87)))
                }
                PanelChip(title: "Remove", destructive: true) {
                    model.report.removeArea(area.id)
                    selectedArea = nil
                }
            }
        }
        .padding(14)
        .cardStyle()
    }

    private func itemChips(room: String, pick: @escaping (ReportItem) -> Void) -> some View {
        let items = model.report.roomIndex(named: room).map { model.report.rooms[$0].items } ?? []
        return FlowLayout(spacing: 6) {
            ForEach(items) { item in
                PanelChip(title: item.title.replacingOccurrences(of: "/", with: " / ")) { pick(item) }
            }
        }
    }

    private func state(of pin: ReportPin) -> Binding<ItemState> {
        Binding(get: { model.report.item(of: pin)?.state(model.phase) ?? ItemState() },
                set: { new in
                    guard let path = model.report.itemPath(of: pin) else { return }
                    model.report.rooms[path.room].items[path.item].setState(new, model.phase)
                })
    }

    private func pinPanel(_ pin: ReportPin) -> some View {
        let item = model.report.item(of: pin)
        let state = self.state(of: pin)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item?.title ?? "Marked moment").font(.system(.subheadline, weight: .semibold))
                    Text("\(pin.room) · \(pin.timeLabel)").font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button("Done") { selected = nil }.font(.system(.subheadline, weight: .semibold)).foregroundStyle(Theme.ink)
            }
            if item != nil {
                HStack(spacing: 6) {
                    TriPill(value: state.clean, yes: "Clean", no: "Not clean", unset: "Clean?", fills: true)
                    TriPill(value: state.undamaged, yes: "Undamaged", no: "Damaged", unset: "Damage?", fills: true)
                    if ConditionReport.asksWorking(item?.name ?? "") || state.wrappedValue.working != .unset {
                        TriPill(value: state.working, yes: "Working", no: "Not working", unset: "Working?", fills: true)
                    }
                }
                CommentBox(text: state.comment)
            } else {
                sectionTitle("What is this?")
                itemChips(room: pin.room) { chosen in
                    update(pin.id) { $0.itemKey = chosen.id.uuidString }
                }
            }
            FlowLayout(spacing: 8) {
                PanelChip(title: pin.isMaintenance ? "Maintenance requested" : "Request maintenance") {
                    update(pin.id) { $0.isMaintenance.toggle() }
                }
                PanelChip(title: pin.photoFile == nil ? "Draw on photo" : "Redo photo") {
                    walk.pause()
                    marking = pin
                }
                PanelChip(title: "Remove", destructive: true) {
                    model.report.removePin(pin.id)
                    selected = nil
                }
            }
        }
        .padding(14)
        .cardStyle()
    }

    // MARK: Actions

    private func focusTypeBar() {
        if let id = selected, let pin = model.report.pinList.first(where: { $0.id == id }),
           let path = model.report.itemPath(of: pin) {
            model.focusRoomName = model.report.rooms[path.room].name
            model.focusItemKey = model.report.rooms[path.room].items[path.item].id.uuidString
        } else {
            model.focusRoomName = currentRoom
            model.focusItemKey = nil
        }
    }

    private func select(_ id: UUID) {
        walk.pause()
        asking = nil
        selected = id
    }

    private func selectArea(_ id: UUID) {
        walk.pause()
        asking = nil
        selected = nil
        selectedArea = id
    }

    private func toggleBoxing() {
        walk.pause()
        asking = nil
        selected = nil
        selectedArea = nil
        dragFrom = nil
        dragTo = nil
        boxing.toggle()
    }

    /// Keeps the box just dragged as a note labelled "Damaged", ready to rename.
    private func finishBox() {
        defer {
            dragFrom = nil
            dragTo = nil
        }
        guard let a = dragFrom, let b = dragTo, let box = AreaNote.box(from: a, to: b) else { return }
        let room = currentRoom ?? model.report.rooms.first?.name ?? "General"
        let note = AreaNote(room: room, time: walk.time, x: box.x, y: box.y, width: box.width, height: box.height)
        model.change("Area noted in \(room)") { $0.areaNotes = $0.areaList + [note] }
        boxing = false
        selectedArea = note.id
    }

    private func updateArea(_ id: UUID, _ change: (inout AreaNote) -> Void) {
        var list = model.report.areaList
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        change(&list[i])
        model.report.areaNotes = list
    }

    private func tapVideo(_ screen: Point2) {
        walk.pause()
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        if selectedArea != nil {
            selectedArea = nil
            return
        }
        if locked { selected = nil; return }
        if selected != nil {
            // A tap away from the bubble closes its panel first.
            selected = nil
            return
        }
        let room = currentRoom ?? model.report.rooms.first?.name ?? "General"
        asking = PendingTap(screen: screen, time: walk.time, room: room)
    }

    private func update(_ id: UUID, _ change: (inout ReportPin) -> Void) {
        var list = model.report.pinList
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        change(&list[i])
        model.report.pins = list
    }

    /// Keeps the marked-up frame as the item's photo, replacing the one this pin saved before.
    private func savePhoto(_ image: UIImage, for id: UUID) {
        guard let pin = model.report.pinList.first(where: { $0.id == id }),
              let photo = InspectionStore.addPhoto(image, to: model.id, time: pin.time, phase: model.phase) else { return }
        let old = pin.photoFile
        if let path = model.report.itemPath(of: pin) {
            model.report.rooms[path.room].items[path.item].photos.removeAll { $0.fileName == old }
            model.report.rooms[path.room].items[path.item].photos.append(photo)
        } else if let r = model.report.roomIndex(named: pin.room) {
            model.report.rooms[r].loosePhotos.removeAll { $0.fileName == old }
            model.report.rooms[r].loosePhotos.append(photo)
        }
        update(id) { $0.photoFile = photo.fileName }
    }
}

/// A label with a stem and a dot at its foot, as on the mockup.
struct PinBubble: View {
    var label: String
    var red: Bool
    var chosen: Bool
    static let height: CGFloat = 46

    var body: some View {
        let fill: Color = red ? Color(red: 0.70, green: 0.15, blue: 0.12) : (chosen ? Theme.ink : Color.white)
        let text: Color = red || chosen ? .white : Theme.ink
        return VStack(spacing: 0) {
            Text(label).font(.system(.caption, weight: .semibold)).lineLimit(1).foregroundStyle(text)
                .padding(.horizontal, 10).frame(height: 26)
                .background(fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white, lineWidth: chosen ? 2 : 0))
                .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
            Rectangle().fill(fill).frame(width: 2, height: 10)
            Circle().fill(fill).frame(width: 10, height: 10).overlay(Circle().stroke(Color.white, lineWidth: 2))
        }
        .frame(height: PinBubble.height)
        .fixedSize()
        .accessibilityLabel(label)
    }
}

// MARK: - Draw on the photo

/// The frame at a pin's moment, to draw on with a finger. Saves the picture with the drawing on it.
@MainActor
struct PinMarkupSheet: View {
    var reportID: UUID
    var time: Double
    var label: String
    var save: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var frame: UIImage?
    @State private var failed = false
    @State private var canvas = PKCanvasView()

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Text("Draw on the photo to show what you mean.").font(.footnote).foregroundStyle(Theme.muted)
                ZStack {
                    Color.black
                    if let frame {
                        Image(uiImage: frame).resizable()
                            .aspectRatio(frame.size.width / max(frame.size.height, 1), contentMode: .fit)
                            .overlay { MarkupCanvas(canvas: canvas) }
                    } else if failed {
                        Text("This moment of the video couldn't be read.").font(.footnote).foregroundStyle(.white)
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                HStack(spacing: 10) {
                    Button("Clear") { canvas.drawing = PKDrawing() }.buttonStyle(SecondaryButton())
                    Button("Save photo") {
                        if let frame { save(PinMarkupSheet.flatten(frame, canvas: canvas)) }
                        dismiss()
                    }
                    .buttonStyle(PrimaryButton())
                    .disabled(frame == nil)
                }
            }
            .padding(20)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle(label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task {
                let image = await PinFrames.frame(InspectionStore.videoURL(reportID), at: time)
                frame = image
                failed = image == nil
            }
        }
    }

    /// The photo with the drawing on top, at the photo's own size.
    static func flatten(_ image: UIImage, canvas: PKCanvasView) -> UIImage {
        let bounds = canvas.bounds
        guard bounds.width > 0, bounds.height > 0, !canvas.drawing.strokes.isEmpty else { return image }
        let ink = canvas.drawing.image(from: bounds, scale: max(1, image.size.width / bounds.width))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            let whole = CGRect(origin: .zero, size: image.size)
            image.draw(in: whole)
            ink.draw(in: whole)
        }
    }
}

private struct MarkupCanvas: UIViewRepresentable {
    let canvas: PKCanvasView

    func makeUIView(context: Context) -> PKCanvasView {
        canvas.drawingPolicy = .anyInput
        canvas.tool = PKInkingTool(.pen, color: .red, width: 6)
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.overrideUserInterfaceStyle = .light
        return canvas
    }

    func updateUIView(_ view: PKCanvasView, context: Context) {}
}

/// Stills from the walk-through video.
enum PinFrames {
    /// The upright frame at a moment of the video.
    static func frame(_ url: URL, at time: Double, maxSide: CGFloat = 1600) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxSide, height: maxSide)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
        guard let result = try? await generator.image(at: CMTime(seconds: max(0, time), preferredTimescale: 600)) else { return nil }
        return UIImage(cgImage: result.image)
    }

    /// The same, without waiting: for printing the report.
    static func frameNow(_ generator: AVAssetImageGenerator, at time: Double) -> UIImage? {
        guard let cg = try? generator.copyCGImage(at: CMTime(seconds: max(0, time), preferredTimescale: 600), actualTime: nil) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func generator(_ url: URL, maxSide: CGFloat = 1000) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxSide, height: maxSide)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)
        return generator
    }
}
