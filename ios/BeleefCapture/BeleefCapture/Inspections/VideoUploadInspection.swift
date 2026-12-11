import AVFoundation
import CoreTransferable
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Vision

/// A video chosen from the phone's library, copied into the app as it is picked (MOV or MP4, H.264 or HEVC).
/// A video that can't be used comes back with `problem` set, in one line, and no copy is kept.
struct PickedVideo: Transferable, Sendable {
    var url: URL?
    var seconds: Double = 0
    /// When it was filmed: its own metadata, else the file's date.
    var filmedAt: Date?
    var problem: String?

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            await PickedVideo.take(received.file)
        }
    }

    /// Checks the video the picker handed over and moves (or copies) it somewhere the app keeps.
    static func take(_ file: URL) async -> PickedVideo {
        let asset = AVURLAsset(url: file)
        let duration = (try? await asset.load(.duration))?.seconds ?? 0
        let values = try? file.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
        let bytes = values?.fileSize.map { Int64($0) }
        if let line = VideoUpload.problem(seconds: duration, bytes: nil, freeBytes: nil) { return PickedVideo(problem: line) }
        guard duration.isFinite, duration > 0 else { return PickedVideo(problem: VideoUpload.unreadable) }
        let metadata = await VideoStills.metadataDate(asset)
        // Nil when the video says nothing of when it was filmed: photos then carry the date alone.
        let filmed = VideoUpload.knownFilmedAt(metadata: metadata, file: values?.creationDate)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Uploads", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ext = file.pathExtension.isEmpty ? "mov" : file.pathExtension
        let to = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        if (try? FileManager.default.moveItem(at: file, to: to)) == nil {
            if let line = VideoUpload.problem(seconds: nil, bytes: bytes, freeBytes: DeviceReadiness.freeBytes) { return PickedVideo(problem: line) }
            do {
                try FileManager.default.copyItem(at: file, to: to)
            } catch {
                try? FileManager.default.removeItem(at: to)
                let full = VideoUpload.problem(seconds: nil, bytes: bytes, freeBytes: DeviceReadiness.freeBytes) != nil
                return PickedVideo(problem: full ? VideoUpload.noSpace : VideoUpload.unreadable)
            }
        }
        return PickedVideo(url: to, seconds: duration, filmedAt: filmed)
    }
}

/// Stills from an uploaded video: the same moments and size as filming in the app, the right way up.
enum VideoStills {
    /// The video's own creation date, when it has one.
    static func metadataDate(_ asset: AVURLAsset) async -> Date? {
        guard let item = try? await asset.load(.creationDate) else { return nil }
        if let date = try? await item.load(.dateValue) { return date }
        if let text = try? await item.load(.stringValue) { return VideoUpload.date(fromMetadata: text) }
        return nil
    }

    /// A still every `FrameSampling.keyFrameEvery` seconds. Each still's area is left to the AI to sort
    /// (as on Auto while filming), with the phone's own guess beside it for when there is no AI.
    /// `firstIndex` and `timeOffset`: for another video added to a report, its stills are numbered and
    /// timed after the video already there.
    static func extract(video: URL, into reportID: UUID, roomNames: [String], fallback: String,
                        firstIndex: Int = 0, timeOffset: Double = 0,
                        done: ((Double) -> Void)? = nil) async -> (frames: [KeyFrame], seconds: Double) {
        let asset = AVURLAsset(url: video)
        guard let duration = try? await asset.load(.duration).seconds, duration.isFinite, duration > 0 else { return ([], 0) }
        let generator = AVAssetImageGenerator(asset: asset)
        // The picture as it was filmed: upright for a phone held upright.
        generator.appliesPreferredTrackTransform = true
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let natural = try? await track.load(.naturalSize),
           let turn = try? await track.load(.preferredTransform) {
            let size = VideoUpload.stillSize(width: Double(natural.width), height: Double(natural.height),
                                             a: Double(turn.a), b: Double(turn.b), c: Double(turn.c), d: Double(turn.d))
            generator.maximumSize = CGSize(width: size.width, height: size.height)
        } else {
            generator.maximumSize = CGSize(width: VideoUpload.stillSide, height: VideoUpload.stillSide)
        }
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.3, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.3, preferredTimescale: 600)

        let times = VideoUpload.stillTimes(duration: duration)
        var frames: [KeyFrame] = []
        var lastRoom = fallback
        var lastGuess: String?
        for (n, time) in times.enumerated() {
            // About twenty updates over the whole video is plenty for the ring.
            if n % max(1, times.count / 20) == 0 { done?(Double(n) / Double(max(times.count, 1))) }
            guard let cg = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image else { continue }
            let made: Bool = autoreleasepool {
                guard let data = UIImage(cgImage: cg).jpegData(compressionQuality: 0.8) else { return false }
                return (try? data.write(to: InspectionStore.frameURL(reportID, firstIndex + frames.count), options: .atomic)) != nil
            }
            guard made else { continue }
            // The phone's guess of the area every other still (every 2.5 s), as while filming on Auto.
            if n % 2 == 0 { lastGuess = guess(cg, roomNames: roomNames, current: lastRoom) }
            if let g = lastGuess { lastRoom = g }
            frames.append(KeyFrame(index: firstIndex + frames.count, time: timeOffset + time, room: lastRoom, marked: false, chosen: false, guess: lastGuess))
        }
        done?(1)
        return (frames, duration)
    }

    /// The area a still looks like, among the report's areas; nil when the phone can't tell.
    static func guess(_ image: CGImage, roomNames: [String], current: String) -> String? {
        let request = VNClassifyImageRequest()
        guard (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil,
              let results = request.results else { return nil }
        for result in results.prefix(8) where result.confidence > 0.25 {
            guard let kind = InspectionRecorder.roomKind(result.identifier) else { continue }
            let families: [String]
            switch kind {
            case "bath": families = ["bathroom", "ensuite", "toilet"]
            case "bed": families = ["bedroom"]
            case "general": families = ["outside", "garage"]
            default: families = [kind]
            }
            // A commercial form's areas by kind of place: a kitchen is the Kitchenette, a bathroom Amenities,
            // the outside External / signage (never General, a section of the form, not a place).
            if CommercialAreas.looksCommercial(roomNames) {
                let word: String
                switch kind {
                case "bath": word = "toilet"
                case "general": word = "outside"
                case "entrance": word = "entry"
                default: word = kind
                }
                if let i = CommercialAreas.index(of: word, in: roomNames) { return roomNames[i] }
                continue
            }
            let matches = roomNames.filter { families.contains(RoomMatcher.family(of: $0) ?? "") }
            if matches.contains(current) { return current }
            if let first = matches.first { return first }
        }
        return nil
    }
}

/// Makes a condition report from a video in the phone's library: the same stills and the same reading
/// as a video filmed in the app. The report is saved and opened once the stills are taken; the AI reads
/// it in the background (`ScanReads`), with the same progress and Retry as a report from a scan.
enum VideoInspection {
    /// Copies the chosen video out of the library (downloading it from iCloud if needed), telling how far it is, 0...1.
    @MainActor
    static func load(_ item: PhotosPickerItem, copied: @escaping (Double) -> Void) async -> PickedVideo {
        let box = LoadBox()
        let progress = item.loadTransferable(type: PickedVideo.self) { result in
            let got: PickedVideo
            switch result {
            case .success(let video): got = video ?? PickedVideo(problem: VideoUpload.unreadable)
            case .failure: got = PickedVideo(problem: VideoUpload.unreadable)
            }
            Task { @MainActor in box.result = got }
        }
        while true {
            if let done = box.result { return done }
            copied(progress.fractionCompleted)
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
    }

    @MainActor
    private final class LoadBox {
        var result: PickedVideo?
    }

    @MainActor
    static func make(from picked: PickedVideo, kind: InspectionKind, address: String, changeLayout: Bool,
                     inspections: InspectionStore,
                     progress: ((Double, String) -> Void)? = nil) async -> (report: ConditionReport?, problem: String?) {
        guard let source = picked.url else { return (nil, picked.problem ?? VideoUpload.unreadable) }
        progress?(0.05, "Taking stills from the video…")
        // An outgoing report is made from the ingoing one, exactly as when filming; periodic stands alone.
        let ingoing = kind == .outgoing ? inspections.ingoing(for: address, exactOnly: false) : nil
        var report = inspections.newReport(kind: kind, address: address, comparing: ingoing)
        // A repeat visit starts with what is known about the address, as when filming.
        var fill = RepeatVisit.prefill(address: address, kind: kind,
                                       property: PropertyStore.shared.property(forAddress: address),
                                       reports: inspections.reports, rememberedLayout: LayoutMemory.remembered(for: address),
                                       inspector: InspectorProfile.name)
        if ingoing != nil || changeLayout { fill.layout = nil }
        report.applyPrefill(fill)
        let id = report.id

        // The video goes in the report's folder, where a filmed one is kept.
        let to = InspectionStore.videoURL(id)
        try? FileManager.default.removeItem(at: to)
        if (try? FileManager.default.moveItem(at: source, to: to)) == nil {
            do {
                try FileManager.default.copyItem(at: source, to: to)
                try? FileManager.default.removeItem(at: source)
            } catch {
                try? FileManager.default.removeItem(at: source)
                inspections.delete(id)
                let full = (DeviceReadiness.freeBytes ?? Int64.max) < VideoUpload.spareBytes
                return (nil, full ? VideoUpload.noSpace : VideoUpload.unreadable)
            }
        }
        let filmedAt = picked.filmedAt ?? Date()
        InspectionStore.saveVideoSource(VideoSource(uploaded: true, filmedAt: picked.filmedAt), for: id)

        let names = report.rooms.map(\.name)
        let fallback = names.first ?? "General"
        let tell = progress
        let extracted = await Task.detached(priority: .userInitiated) {
            await VideoStills.extract(video: to, into: id, roomNames: names, fallback: fallback) { done in
                guard let tell = tell else { return }
                Task { @MainActor in tell(0.05 + 0.10 * done, "Taking stills from the video…") }
            }
        }.value
        guard !extracted.frames.isEmpty else {
            inspections.delete(id)
            return (nil, VideoUpload.noStills)
        }
        progress?(0.15, "Sorting the video into rooms…")
        report.hasVideo = true
        report.videoSeconds = extracted.seconds
        report.addClip(endingAt: extracted.seconds, now: filmedAt.addingTimeInterval(extracted.seconds), startedAt: filmedAt)
        // Filmed on another day: that is the day inspected, as on the photo stamps.
        if picked.filmedAt != nil, !Calendar.current.isDate(filmedAt, inSameDayAs: Date()) {
            let f = DateFormatter()
            f.dateFormat = "dd/MM/yyyy"
            let day = f.string(from: filmedAt)
            report.editEdge { $0.inspectedOn = day }
        }
        // Saved and opened now; the AI reads it on its own, with a time limit and Retry if it fails.
        report.analysisPending = ScanInspection.readingReason
        inspections.save(report)
        PendingAnalysis.save(PendingAnalysis(frames: extracted.frames, positions: [:], homeID: nil), for: id)
        progress?(1, "Opening the report…")
        return (report, nil)
    }

    /// "Add another video" from the library on an inspection that has one: the video goes on after the
    /// one there (as a clip, joined into the one video the report plays), its stills are numbered and
    /// timed after the ones there and sorted into the same rooms, and the report is read again in the
    /// background: blanks fill in, problems found are added, nothing typed is replaced. Returns a line
    /// saying why it couldn't be added, or nil.
    @MainActor
    static func append(_ picked: PickedVideo, to id: UUID, inspections: InspectionStore,
                       progress: ((Double, String) -> Void)? = nil) async -> String? {
        guard let source = picked.url else { return picked.problem ?? VideoUpload.unreadable }
        guard var report = inspections.report(id), !report.isLocked else {
            try? FileManager.default.removeItem(at: source)
            return VideoUpload.unreadable
        }
        // Clips waiting from before are joined first, so this one is numbered after them.
        if let joined = await ClipJoiner.joinClips(id), joined > report.videoSeconds + 0.5 {
            report.addClip(endingAt: joined)
            report.videoSeconds = joined
        }
        let start = ClipTimeline.offsets(videoSeconds: report.videoSeconds, stillCount: ClipJoiner.stillCount(id))
        progress?(0.05, "Taking stills from the video…")
        let names = report.rooms.map(\.name)
        let fallback = report.rooms.last?.name ?? "General"
        let tell = progress
        let extracted = await Task.detached(priority: .userInitiated) {
            await VideoStills.extract(video: source, into: id, roomNames: names, fallback: fallback,
                                      firstIndex: start.index, timeOffset: start.time) { done in
                guard let tell = tell else { return }
                Task { @MainActor in tell(0.05 + 0.8 * done, "Taking stills from the video…") }
            }
        }.value
        guard !extracted.frames.isEmpty else {
            try? FileManager.default.removeItem(at: source)
            return VideoUpload.noStills
        }
        progress?(0.9, "Adding it to the video…")
        let clip = ClipJoiner.nextClipURL(id)
        if (try? FileManager.default.moveItem(at: source, to: clip)) == nil {
            try? FileManager.default.copyItem(at: source, to: clip)
            try? FileManager.default.removeItem(at: source)
        }
        let joined = await ClipJoiner.joinClips(id)
        // Read the report as it is now: something may have been typed meanwhile.
        report = inspections.report(id) ?? report
        let filmedAt = picked.filmedAt ?? Date()
        let total = joined ?? (start.time + extracted.seconds)
        report.addClip(endingAt: total, now: filmedAt.addingTimeInterval(extracted.seconds), startedAt: filmedAt)
        report.videoSeconds = max(report.videoSeconds, total)
        report.hasVideo = true
        // The new stills join those still waiting to be read; stills already read are not read again.
        let waiting = PendingAnalysis.load(id)
        let frames = (waiting?.frames ?? []) + extracted.frames
        PendingAnalysis.save(PendingAnalysis(frames: frames, positions: waiting?.positions ?? [:], homeID: waiting?.homeID), for: id)
        report.analysisPending = ScanInspection.readingReason
        inspections.save(report)
        InspectionStore.recordClips(of: report)
        progress?(1, "Reading the new video…")
        return nil
    }
}
