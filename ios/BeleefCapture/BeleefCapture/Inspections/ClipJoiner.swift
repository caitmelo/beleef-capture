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

    /// Where the next clip goes: after every clip file already there.
    static func nextClipURL(_ id: UUID) -> URL {
        var n = 1
        while FileManager.default.fileExists(atPath: InspectionStore.clipURL(id, n).path) { n += 1 }
        return InspectionStore.clipURL(id, n)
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
        // Each part's place, picture size and turn: a video from the library may be filmed another way up.
        var pieces: [(range: CMTimeRange, size: CGSize, turn: CGAffineTransform)] = []
        for url in parts {
            let asset = AVURLAsset(url: url)
            guard let duration = try? await asset.load(.duration), duration.seconds > 0.1,
                  let source = try? await asset.loadTracks(withMediaType: .video).first else { continue }
            let range = CMTimeRange(start: .zero, duration: duration)
            guard (try? videoTrack.insertTimeRange(range, of: source, at: cursor)) != nil else { continue }
            let turn = (try? await source.load(.preferredTransform)) ?? .identity
            let size = (try? await source.load(.naturalSize)) ?? .zero
            if pieces.isEmpty { videoTrack.preferredTransform = turn }
            pieces.append((CMTimeRange(start: cursor, duration: duration), size, turn))
            if let sound = try? await asset.loadTracks(withMediaType: .audio).first {
                if audioTrack == nil { audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) }
                try? audioTrack?.insertTimeRange(range, of: sound, at: cursor)
            }
            cursor = CMTimeAdd(cursor, duration)
        }
        guard cursor.seconds > 0.1, let first = pieces.first else { return nil }

        let joined = InspectionStore.folder(id).appendingPathComponent("joined.mov")
        try? FileManager.default.removeItem(at: joined)
        // All filmed the same way: copied as they are. Otherwise each part is turned upright and fitted.
        let alike = pieces.allSatisfy { $0.size == first.size && $0.turn == first.turn }
        guard let export = AVAssetExportSession(asset: composition, presetName: alike ? AVAssetExportPresetPassthrough : AVAssetExportPresetHighestQuality) else { return nil }
        if !alike {
            videoTrack.preferredTransform = .identity
            let upright = first.size.applying(first.turn)
            let render = CGSize(width: abs(upright.width), height: abs(upright.height))
            let video = AVMutableVideoComposition()
            video.renderSize = render
            video.frameDuration = CMTime(value: 1, timescale: 30)
            video.instructions = pieces.map { piece in
                let instruction = AVMutableVideoCompositionInstruction()
                instruction.timeRange = piece.range
                let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
                layer.setTransform(ClipJoiner.fitting(piece.size, turn: piece.turn, into: render), at: piece.range.start)
                instruction.layerInstructions = [layer]
                return instruction
            }
            export.videoComposition = video
        }
        export.outputURL = joined
        export.outputFileType = .mov
        await export.export()
        var done = export.status == .completed
        if !done, alike, let again = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) {
            // Parts in different formats (a library video in H.264 after HEVC) can't be copied as they are.
            try? FileManager.default.removeItem(at: joined)
            again.outputURL = joined
            again.outputFileType = .mov
            await again.export()
            done = again.status == .completed
        }
        guard done, FileManager.default.fileExists(atPath: joined.path) else {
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

    /// The transform that turns a part upright and fits it, centred, into the joined picture.
    static func fitting(_ size: CGSize, turn: CGAffineTransform, into render: CGSize) -> CGAffineTransform {
        let box = CGRect(origin: .zero, size: size).applying(turn)
        // Upright, with its top left at the origin.
        var t = turn.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
        guard box.width > 0, box.height > 0 else { return t }
        let scale = min(render.width / box.width, render.height / box.height)
        t = t.concatenating(CGAffineTransform(scaleX: scale, y: scale))
        let dx = (render.width - box.width * scale) / 2, dy = (render.height - box.height * scale) / 2
        return t.concatenating(CGAffineTransform(translationX: dx, y: dy))
    }
}
