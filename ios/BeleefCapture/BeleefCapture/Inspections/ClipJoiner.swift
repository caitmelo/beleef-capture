import AVFoundation
import Foundation

/// A report's video can be filmed in more than one go: a second visit to a room, or a call that cut
/// filming short. Each later stretch is a clip file beside the video; this joins them into the one
/// video the rest of the app plays, in the order they were filmed.
enum ClipJoiner {
    /// Clip files waiting to be joined, in order.
    static func clips(_ id: UUID) -> [URL] {
        let folder = InspectionStore.folder(id)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let numbered: [(Int, URL)] = names.compactMap { name in
            guard name.hasPrefix("clip-"), name.hasSuffix(".mov"),
                  let n = Int(name.dropFirst(5).dropLast(4)) else { return nil }
            return (n, folder.appendingPathComponent(name))
        }
        return numbered.sorted { $0.0 < $1.0 }.map { $0.1 }
    }

    static func discardClips(_ id: UUID) {
        for url in clips(id) { try? FileManager.default.removeItem(at: url) }
    }

    /// How many stills the report already has, so a second go numbers its own after them.
    static func stillCount(_ id: UUID) -> Int {
        let folder = InspectionStore.subfolder(id, "frames")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let numbers = names.compactMap { name -> Int? in
            guard name.hasPrefix("frame-"), name.hasSuffix(".jpg") else { return nil }
            return Int(name.dropFirst(6).dropLast(4))
        }
        return (numbers.max() ?? -1) + 1
    }

    /// Joins every waiting clip onto the end of the video. Does nothing when there are none.
    /// Returns the length of the joined video in seconds, or nil when nothing was joined.
    @discardableResult
    static func joinClips(_ id: UUID) async -> Double? {
        let waiting = clips(id)
        guard !waiting.isEmpty else { return nil }
        let video = InspectionStore.videoURL(id)
        var parts: [URL] = []
        if FileManager.default.fileExists(atPath: video.path) { parts.append(video) }
        parts.append(contentsOf: waiting)

        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        var audioTrack: AVMutableCompositionTrack?
        var cursor = CMTime.zero
        var orientationSet = false
        for url in parts {
            let asset = AVURLAsset(url: url)
            guard let duration = try? await asset.load(.duration), duration.seconds > 0.1,
                  let source = try? await asset.loadTracks(withMediaType: .video).first else { continue }
            let range = CMTimeRange(start: .zero, duration: duration)
            guard (try? videoTrack.insertTimeRange(range, of: source, at: cursor)) != nil else { continue }
            if !orientationSet, let transform = try? await source.load(.preferredTransform) {
                videoTrack.preferredTransform = transform
                orientationSet = true
            }
            if let sound = try? await asset.loadTracks(withMediaType: .audio).first {
                if audioTrack == nil { audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) }
                try? audioTrack?.insertTimeRange(range, of: sound, at: cursor)
            }
            cursor = CMTimeAdd(cursor, duration)
        }
        guard cursor.seconds > 0.1 else { return nil }

        let joined = InspectionStore.folder(id).appendingPathComponent("joined.mov")
        try? FileManager.default.removeItem(at: joined)
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else { return nil }
        export.outputURL = joined
        export.outputFileType = .mov
        await export.export()
        guard export.status == .completed, FileManager.default.fileExists(atPath: joined.path) else {
            // The clips are left where they are, so nothing filmed is lost and joining can be tried again.
            try? FileManager.default.removeItem(at: joined)
            return nil
        }
        // Swap the joined file in only once it exists whole; the old video is put back if the swap fails.
        let kept = InspectionStore.folder(id).appendingPathComponent("video-before-join.mov")
        try? FileManager.default.removeItem(at: kept)
        let hadVideo = FileManager.default.fileExists(atPath: video.path)
        if hadVideo, (try? FileManager.default.moveItem(at: video, to: kept)) == nil { return nil }
        guard (try? FileManager.default.moveItem(at: joined, to: video)) != nil else {
            if hadVideo { try? FileManager.default.moveItem(at: kept, to: video) }
            return nil
        }
        try? FileManager.default.removeItem(at: kept)
        for url in waiting { try? FileManager.default.removeItem(at: url) }
        return cursor.seconds
    }
}
