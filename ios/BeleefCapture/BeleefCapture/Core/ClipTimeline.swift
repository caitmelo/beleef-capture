import Foundation

// One inspection, several videos: filmed in two goes, or a second video added from the library. The
// clips are joined end to end into the one video the report plays; each keeps its own clock, so a
// still's time in the joined video gives the moment it was filmed, and a photo taken with the phone's
// camera during the inspection can be placed on the video's timeline. Pure Foundation, tested with
// `swift test`.

public enum ClipTimeline {
    /// Where a new clip's stills go: after the video so far, numbered after the stills so far.
    public static func offsets(videoSeconds: Double, stillCount: Int) -> (time: Double, index: Int) {
        (max(0, videoSeconds.isFinite ? videoSeconds : 0), max(0, stillCount))
    }

    /// When a stretch began by the clock: its own start when kept, otherwise the end less its length.
    public static func startDate(_ clip: ReportClip) -> Date {
        clip.startedAt ?? clip.filmedAt.addingTimeInterval(-clip.seconds)
    }

    /// The clip a moment of the joined video is in, and how far into that clip. The last clip takes
    /// anything past the end. Nil when there are no clips.
    public static func clip(at time: Double, in clips: [ReportClip]) -> (index: Int, local: Double)? {
        guard !clips.isEmpty else { return nil }
        var found = 0
        for (i, c) in clips.enumerated() where time >= c.start - 0.001 { found = i }
        let c = clips[found]
        return (found, max(0, time - c.start))
    }

    /// The clock time of a moment of the joined video.
    public static func date(at time: Double, in clips: [ReportClip]) -> Date? {
        guard let hit = clip(at: time, in: clips) else { return nil }
        return startDate(clips[hit.index]).addingTimeInterval(hit.local)
    }

    /// The moment of the joined video filmed at a clock time: inside a clip, its moment; between two
    /// clips or after the last, the end of the clip before (where the camera last was); before the
    /// first, nil.
    public static func videoTime(at date: Date, in clips: [ReportClip]) -> Double? {
        var best: Double?
        for c in clips {
            let from = startDate(c)
            let into = date.timeIntervalSince(from)
            if into < 0 { continue }
            best = c.start + min(into, c.seconds)
        }
        return best
    }

    /// The rooms of the video after another clip was read: the rooms already known before the new
    /// stills start stay, the new stills' rooms follow.
    public static func spans(keeping old: [RoomSpan]?, fresh: [RoomSpan]) -> [RoomSpan] {
        guard let from = fresh.map(\.start).min(), let old, !old.isEmpty else { return fresh }
        var out = old.filter { $0.start < from - 0.01 }
        for span in fresh.sorted(by: { $0.start < $1.start }) where out.last?.room != span.room { out.append(span) }
        return out
    }

    /// The span of clock time the inspection was filmed over, and how long after it a photo still
    /// counts as taken during it.
    public static func window(_ clips: [ReportClip], after: TimeInterval = 30 * 60) -> (start: Date, end: Date)? {
        guard let first = clips.map(startDate).min() else { return nil }
        let last = clips.map { startDate($0).addingTimeInterval($0.seconds) }.max() ?? first
        return (first, last.addingTimeInterval(after))
    }
}

extension VideoSource {
    /// The stamp for a still `seconds` into the joined video: by its own clip's clock when the report
    /// has more than one clip, otherwise counted from when the video started.
    public func date(at seconds: Double?) -> Date? {
        let list = clips ?? []
        if list.count > 1, let s = seconds, let d = ClipTimeline.date(at: s, in: list) { return d }
        guard let start = filmedAt else { return nil }
        return VideoUpload.takenAt(start: start, seconds: seconds)
    }
}

extension ConditionReport {
    /// The clips of the video, with a report filmed in one go (or before clips were kept) as one clip
    /// that started when the report was made.
    public var timelineClips: [ReportClip] {
        let list = clips
        if !list.isEmpty { return list }
        guard hasVideo, videoSeconds > 0 else { return [] }
        return [ReportClip(start: 0, seconds: videoSeconds, filmedAt: createdAt.addingTimeInterval(videoSeconds), startedAt: createdAt)]
    }
}
