import ImageIO
import Photos
import PhotosUI
import SwiftUI
import UIKit

// The inspector's own close-ups (see OwnPhotos.swift): saved on the report, sorted to their room and
// row by the AI and by when they were taken, and moved by hand with "Move to…".

enum OwnPhotoAI {
    /// What each photo shows, among the report's rooms and their rows. Empty when there is no AI or no signal.
    static func sort(_ photos: [(id: UUID, url: URL)], rooms: [(name: String, rows: [String])]) async -> [UUID: OwnPhotoGuess] {
        guard let key = InspectionAI.key, Connectivity.isOnline, !photos.isEmpty else { return [:] }
        var out: [UUID: OwnPhotoGuess] = [:]
        var start = 0
        while start < photos.count {
            let slice = Array(photos[start..<min(start + 8, photos.count)])
            start += 8
            var parts: [ClaudeAPI.Part] = []
            var ids: [UUID] = []
            for p in slice {
                guard let jpeg = ServerAnalyzer.smallJPEG(p.url, maxSide: 640, quality: 0.5) else { continue }
                ids.append(p.id)
                parts.append(.text("Photo \(ids.count)"))
                parts.append(.jpeg(jpeg))
            }
            guard !ids.isEmpty else { continue }
            let list = rooms.map { "- \($0.name): " + $0.rows.joined(separator: "; ") }.joined(separator: "\n")
            parts.append(.text("""
            These are close-up photos an inspector took during a rental property inspection. The report's rooms, each with its rows:
            \(list)

            For each photo, say which room it was taken in and which row it shows, using the names exactly as written above. \
            Say "sure": true only when the photo itself clearly shows which room it is (a bath, a stove, a toilet); a wall, a floor \
            or a light that could be in any room is not sure. Leave "row" out when the photo shows no one row. \
            Reply with JSON only: {"photos": [{"n": 1, "room": "...", "row": "...", "sure": true}]}
            """))
            guard let text = try? await ClaudeAPI.send(key: key, model: InspectionAI.model, system: nil, parts: parts,
                                                       maxTokens: 800, timeout: 60) else { continue }
            let guesses = OwnPhotoSorter.parse(text)
            for (k, id) in ids.enumerated() { if let g = guesses[k + 1] { out[id] = g } }
        }
        return out
    }

    /// Saves the photos on the report and puts each where it belongs. Returns how many went to a row.
    @MainActor
    static func add(_ shots: [(image: UIImage, takenAt: Date?)], to model: ReportModel, fallbackRoom: UUID?) async -> (rows: Int, total: Int) {
        let id = model.id, phase = model.phase
        var saved: [(photo: ReportPhoto, takenAt: Date?)] = []
        for shot in shots {
            guard var photo = InspectionStore.addPhoto(shot.image, to: id, time: nil, phase: phase, caption: "Close-up") else { continue }
            if let when = shot.takenAt { photo.takenAt = when }
            saved.append((photo, shot.takenAt))
        }
        guard !saved.isEmpty else { return (0, 0) }
        let rooms = model.report.rooms.map { (name: $0.name, rows: $0.items.map(\.name)) }
        let guesses = await sort(saved.map { (id: $0.photo.id, url: InspectionStore.photoURL(id, $0.photo.fileName)) }, rooms: rooms)
        // The report as it is now: something may have been changed while the AI looked.
        var r = model.report
        let now = r.rooms.map { (name: $0.name, rows: $0.items.map(\.name)) }
        let clips = r.timelineClips, spans = r.roomSpans ?? []
        let fallback = fallbackRoom.flatMap { f in r.rooms.firstIndex { $0.id == f } } ?? 0
        var onRows = 0
        for item in saved {
            let hint = OwnPhotoSorter.timeRoom(takenAt: item.takenAt ?? Date(), clips: clips, spans: spans)
            let spot = OwnPhotoSorter.place(guesses[item.photo.id], timeRoom: hint, rooms: now) ?? (room: fallback, row: nil)
            if spot.row != nil { onRows += 1 }
            r.addOwnPhoto(item.photo, room: spot.room, row: spot.row)
        }
        model.report = r
        return (onRows, saved.count)
    }

    /// When a photo from the library was taken, from its own data.
    static func takenAt(_ data: Data) -> Date? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f.date(from: text)
    }
}

/// Photos in the phone's camera roll taken while the inspection was filmed (and up to 30 minutes after).
enum CameraRoll {
    static func photos(from: Date, to: Date) async -> [PHAsset] {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { return [] }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d AND creationDate >= %@ AND creationDate <= %@",
                                        PHAssetMediaType.image.rawValue, from as NSDate, to as NSDate)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let result = PHAsset.fetchAssets(with: options)
        var out: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in out.append(asset) }
        return out
    }

    static func image(_ asset: PHAsset, side: CGFloat) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast
        return await withCheckedContinuation { done in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFit,
                                                  options: options) { image, _ in
                done.resume(returning: image)
            }
        }
    }
}

// MARK: - Add photos

/// "Add photos" on the report: take one, choose from the library, or the photos taken with the phone's
/// camera during the inspection. Each is sorted to its room and row and shown there as a close-up.
struct AddPhotosButton: View {
    @ObservedObject var model: ReportModel
    @State private var camera = false
    @State private var library = false
    @State private var items: [PhotosPickerItem] = []
    @State private var during = false
    @State private var working = false

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                Button("Take a photo", systemImage: "camera") { camera = true }
                Button("Choose from the library", systemImage: "photo.on.rectangle") { library = true }
                if model.report.hasVideo {
                    Button("Add photos taken during the inspection", systemImage: "clock") { during = true }
                }
            } label: {
                Label("Add photos", systemImage: "camera.on.rectangle")
                    .font(.system(.subheadline, weight: .semibold)).foregroundStyle(Theme.ink)
            }
            if working {
                ProgressView().controlSize(.small)
                Text("Sorting into rooms…").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .sheet(isPresented: $camera) {
            CameraPicker { image in add([(image, Date())]) }.ignoresSafeArea()
        }
        .photosPicker(isPresented: $library, selection: $items, maxSelectionCount: 30, matching: .images, photoLibrary: .shared())
        .onChange(of: items) { _, picked in
            guard !picked.isEmpty else { return }
            items = []
            Task { @MainActor in
                var shots: [(image: UIImage, takenAt: Date?)] = []
                for item in picked {
                    guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { continue }
                    shots.append((image, OwnPhotoAI.takenAt(data)))
                }
                add(shots)
            }
        }
        .sheet(isPresented: $during) {
            DuringInspectionPhotos(model: model) { shots in add(shots) }
        }
    }

    private func add(_ shots: [(image: UIImage, takenAt: Date?)]) {
        guard !shots.isEmpty else { return }
        working = true
        Task { @MainActor in
            let done = await OwnPhotoAI.add(shots, to: model, fallbackRoom: model.report.rooms.first?.id)
            working = false
            let n = done.total
            model.show(n == 1 ? "Photo added to its room. Hold it to move it." : "\(n) photos sorted into rooms. Hold one to move it.")
        }
    }
}

/// The camera-roll photos taken between the start of filming and 30 minutes after it ended, to tick and add.
struct DuringInspectionPhotos: View {
    @ObservedObject var model: ReportModel
    var add: ([(image: UIImage, takenAt: Date?)]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var assets: [PHAsset] = []
    @State private var chosen = Set<String>()
    @State private var loaded = false
    @State private var loading = false

    var body: some View {
        NavigationStack {
            ScrollView {
                if loaded, assets.isEmpty {
                    Text("No photos in your library were taken during this inspection.")
                        .font(.footnote).foregroundStyle(Theme.muted).padding(24)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6)], spacing: 6) {
                    ForEach(assets, id: \.localIdentifier) { asset in
                        Button { toggle(asset) } label: { AssetThumb(asset: asset, on: chosen.contains(asset.localIdentifier)) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(12)
            }
            .navigationTitle("Taken during the inspection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(chosen.isEmpty ? "Add" : "Add \(chosen.count)") { take() }.disabled(chosen.isEmpty || loading)
                }
            }
        }
        .task {
            guard let window = ClipTimeline.window(model.report.timelineClips, after: OwnPhotoSorter.after) else {
                loaded = true
                return
            }
            assets = await CameraRoll.photos(from: window.start, to: window.end)
            chosen = Set(assets.map(\.localIdentifier))
            loaded = true
        }
    }

    private func toggle(_ asset: PHAsset) {
        if chosen.contains(asset.localIdentifier) { chosen.remove(asset.localIdentifier) } else { chosen.insert(asset.localIdentifier) }
    }

    private func take() {
        loading = true
        let picked = assets.filter { chosen.contains($0.localIdentifier) }
        Task { @MainActor in
            var shots: [(image: UIImage, takenAt: Date?)] = []
            for asset in picked {
                if let image = await CameraRoll.image(asset, side: 1800) { shots.append((image, asset.creationDate)) }
            }
            loading = false
            dismiss()
            add(shots)
        }
    }
}

private struct AssetThumb: View {
    var asset: PHAsset
    var on: Bool
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let image { Image(uiImage: image).resizable().scaledToFill() } else { Theme.paper }
            }
            .frame(minWidth: 96, minHeight: 96)
            .frame(height: 96)
            .clipped()
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .font(.system(.title3)).foregroundStyle(on ? Theme.ink : .white, .white).padding(4)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task { image = await CameraRoll.image(asset, side: 240) }
    }
}

// MARK: - Move to…

/// A photo to move, from a row or from a room's own photos.
struct PhotoMove: Identifiable {
    var room: UUID
    var item: UUID?
    var photo: ReportPhoto
    var id: UUID { photo.id }
}

/// "Move to…": every room with its rows, one tap to move the photo there.
struct MovePhotoSheet: View {
    @ObservedObject var model: ReportModel
    var move: PhotoMove
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.report.rooms) { room in
                    Section(room.name) {
                        ForEach(room.items) { item in
                            row(item.title, here: room.id == move.room && item.id == move.item) { go(room, item.id) }
                        }
                        row("With the room's photos", here: room.id == move.room && move.item == nil) { go(room, nil) }
                    }
                }
            }
            .navigationTitle("Move to…")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func row(_ title: String, here: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(Theme.ink)
                Spacer()
                if here { Image(systemName: "checkmark").foregroundStyle(Theme.muted) }
            }
        }
        .disabled(here)
    }

    private func go(_ room: ReportRoom, _ item: UUID?) {
        let photo = move.photo.id
        let title = item.flatMap { id in room.items.first { $0.id == id }?.title }
        model.change("Photo moved to \(room.name)\(title.map { ": " + $0 } ?? "")") { _ = $0.movePhoto(photo, toRoom: room.id, item: item) }
        dismiss()
    }
}
