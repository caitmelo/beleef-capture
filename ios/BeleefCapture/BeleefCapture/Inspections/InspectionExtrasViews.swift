import PhotosUI
import SwiftUI

// Small pieces of the report screen for the less usual inspections: a room renamed since the
// earlier report, more than one video, and the inspector's own close-up photos.

// MARK: - Compare with

/// "Compare with: [Bed 3 ▾]" on a room whose match in the earlier report is a guess (or was picked by
/// hand). One tap picks the earlier room, or says the room is new.
struct CompareWithLine: View {
    @ObservedObject var model: ReportModel
    var room: ReportRoom
    var earlier: ConditionReport
    var locked: Bool
    /// Called after a pick, so the screen can refresh what it compares.
    var picked: () -> Void

    var body: some View {
        let pairing = model.report.pairing(with: earlier)
        let pick = model.report.comparePick(for: room.id)
        if let options = pairing.unsure[room.id] ?? (pick.picked ? earlier.rooms.map(\.id) : nil), !options.isEmpty {
            let current = pairing.pairs[room.id].flatMap { id in earlier.rooms.first { $0.id == id }?.name }
            HStack(spacing: 6) {
                Text("Compare with:").font(.footnote).foregroundStyle(Theme.muted)
                Menu {
                    ForEach(options, id: \.self) { id in
                        if let other = earlier.rooms.first(where: { $0.id == id }) {
                            Button(other.name) { choose(other.id) }
                        }
                    }
                    Divider()
                    Button("New room (nothing to compare)") { choose(nil) }
                    if pick.picked { Button("Let the app choose") { clear() } }
                } label: {
                    HStack(spacing: 3) {
                        Text(current ?? "New room").font(.system(.footnote, weight: .semibold))
                        Image(systemName: "chevron.down").font(.system(.caption, weight: .bold))
                    }
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(Theme.paper, in: Capsule())
                }
                .disabled(locked)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .accessibilityElement(children: .combine)
        }
    }

    private func choose(_ other: UUID?) {
        let id = room.id
        model.change("Compared with \(other.flatMap { o in earlier.rooms.first { $0.id == o }?.name } ?? "nothing")") {
            $0.setComparePick(id, with: other)
        }
        picked()
    }

    private func clear() {
        let id = room.id
        model.report.setComparePick(id, with: nil, clear: true)
        picked()
    }
}

// MARK: - Add another video

/// "Add another video" on an inspection that has one: film more, or upload one from the library. The
/// new video goes on after the one there, and only its stills are read: blanks fill in, problems it
/// shows are added.
struct AddVideoButton: View {
    @ObservedObject var model: ReportModel
    var filmMore: () -> Void
    @State private var picking = false
    @State private var item: PhotosPickerItem?
    @State private var adding = false
    @State private var problem: String?
    @StateObject private var prep = PrepProgress()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if adding {
                PrepProgressView(prep: prep, title: "Adding the video…")
            } else {
                Menu {
                    Button("Film more", systemImage: "video") { filmMore() }
                    Button("Upload from the library", systemImage: "photo.on.rectangle") { picking = true }
                } label: {
                    Label("Add another video", systemImage: "video.badge.plus")
                        .font(.system(.subheadline, weight: .semibold)).foregroundStyle(Theme.ink)
                }
            }
            if let problem {
                Text(problem).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .photosPicker(isPresented: $picking, selection: $item, matching: .videos, photoLibrary: .shared())
        .onChange(of: item) { _, picked in
            guard let picked else { return }
            item = nil
            upload(picked)
        }
    }

    private func upload(_ picked: PhotosPickerItem) {
        let id = model.id
        let store = model.store
        adding = true
        problem = nil
        prep.begin()
        let meter = prep
        // What is on screen is saved first: the new video is added to the report as it is now.
        model.saveNow()
        Task { @MainActor in
            meter.advance(0, step: "Copying the video…")
            let video = await VideoInspection.load(picked) { done in meter.advance(0.05 * done, step: "Copying the video…") }
            let line = await VideoInspection.append(video, to: id, inspections: store) { value, step in
                DispatchQueue.main.async { meter.advance(0.05 + 0.95 * value, step: step) }
            }
            adding = false
            if let line {
                problem = line
                return
            }
            if let saved = store.report(id) { model.setQuietly(saved) }
            model.show("Video added. Reading what it shows…")
            ScanReads.shared.start(id, inspections: store)
        }
    }
}
