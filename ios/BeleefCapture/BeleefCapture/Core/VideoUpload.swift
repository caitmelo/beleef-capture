import Foundation

// A report from a video in the phone's library, rather than filmed in the app: when the stills are
// taken, which way up the picture is, when it was filmed, and what to say when a video can't be used.
// Pure, so it is tested without a phone; the picker, the copy and the stills are in the app.

/// Kept beside an inspection's video (video-source.json in the report's folder): where the video came from.
public struct VideoSource: Codable, Equatable, Sendable {
    /// Chosen from the phone's library, not filmed in the app.
    public var uploaded: Bool
    /// When the video started, from its own metadata or the file's date. Photo stamps count from here.
    public var filmedAt: Date?
    /// Each stretch of the joined video with its own clock, when there is more than one.
    public var clips: [ReportClip]?

    public init(uploaded: Bool, filmedAt: Date?, clips: [ReportClip]? = nil) {
        self.uploaded = uploaded
        self.filmedAt = filmedAt
        self.clips = clips
    }
}

public enum VideoUpload {
    /// Longest video a report is made from.
    public static let maxSeconds: Double = 30 * 60
    /// Room kept free beside the video for its stills and the report.
    public static let spareBytes: Int64 = 300_000_000
    /// Longest side of a still, the same as a still filmed in the app (1080 × 1920).
    public static let stillSide: Double = 1920

    public static let tooLong = "That video is longer than 30 minutes. Trim it in Photos, or choose a shorter one."
    public static let noSpace = "There isn't enough space on this iPhone for that video. Free some space and try again."
    public static let unreadable = "That video couldn't be opened. Choose another one."
    public static let noStills = "No stills could be taken from that video, so there's nothing to fill a report from."

    /// When a still is taken: half a second in, then every `every` seconds, as while filming in the app.
    public static func stillTimes(duration: Double, every: Double = FrameSampling.keyFrameEvery) -> [Double] {
        guard duration.isFinite, duration > 0, every > 0 else { return [] }
        var out: [Double] = []
        var t = 0.5
        while t < duration {
            out.append(t)
            t += every
        }
        return out
    }

    /// Quarter turns clockwise the picture is shown at, from the video track's preferred transform
    /// (a, b, c, d of the affine transform). An iPhone held upright records 1 (90°).
    public static func quarterTurns(a: Double, b: Double, c: Double, d: Double) -> Int {
        let degrees = atan2(b, a) * 180 / .pi
        let turns = Int((degrees / 90).rounded())
        return ((turns % 4) + 4) % 4
    }

    /// The size of the picture as it is shown, from the track's stored size and its transform.
    public static func shownSize(width: Double, height: Double, a: Double, b: Double, c: Double, d: Double) -> (width: Double, height: Double) {
        quarterTurns(a: a, b: b, c: c, d: d) % 2 == 1 ? (height, width) : (width, height)
    }

    /// The largest size a still is taken at, the way the picture is shown, never bigger than the video.
    public static func stillSize(width: Double, height: Double, a: Double, b: Double, c: Double, d: Double,
                                 longest: Double = stillSide) -> (width: Double, height: Double) {
        let shown = shownSize(width: width, height: height, a: a, b: b, c: c, d: d)
        let side = max(shown.width, shown.height)
        guard side > 0 else { return (longest, longest) }
        let scale = min(1, longest / side)
        return ((shown.width * scale).rounded(), (shown.height * scale).rounded())
    }

    /// When the video was filmed: its own metadata when that is believable, else the file's date, else now.
    /// A date in the future or before 2005 (a camera with no clock set) is not believed.
    public static func filmedAt(metadata: Date?, file: Date?, now: Date = Date()) -> Date {
        let earliest = Date(timeIntervalSince1970: 1_104_537_600) // 1 January 2005
        func believable(_ d: Date?) -> Date? {
            guard let day = d, day >= earliest, day <= now.addingTimeInterval(86_400) else { return nil }
            return day
        }
        return believable(metadata) ?? believable(file) ?? now
    }

    /// When the video was filmed, only when that is really known: its own metadata, or a file date
    /// from before it was picked (a copy made as it is picked is dated now, which is not when it was
    /// filmed). Nil otherwise: photos then carry the date alone, never the time it was uploaded.
    public static func knownFilmedAt(metadata: Date?, file: Date?, now: Date = Date()) -> Date? {
        let earliest = Date(timeIntervalSince1970: 1_104_537_600) // 1 January 2005
        if let d = metadata, d >= earliest, d <= now.addingTimeInterval(86_400) { return d }
        if let d = file, d >= earliest, d <= now.addingTimeInterval(-copyMargin) { return d }
        return nil
    }

    /// A file dated within this many seconds of picking it is the copy, not the film.
    public static let copyMargin: Double = 15 * 60

    /// Whether a photo from this video is stamped with the day alone: uploaded, with no known start.
    public static func dayOnly(_ source: VideoSource?) -> Bool {
        guard let s = source, s.uploaded, s.filmedAt == nil else { return false }
        return (s.clips ?? []).count < 2
    }

    /// A creation date written as text in a video's metadata: "2026-11-03T10:15:42+1100" and the like.
    public static func date(fromMetadata text: String) -> Date? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        if let d = iso.date(from: t) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for pattern in ["yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ss.SSSZ", "yyyy-MM-dd HH:mm:ss Z", "yyyy-MM-dd'T'HH:mm:ss"] {
            f.dateFormat = pattern
            if let d = f.date(from: t) { return d }
        }
        return nil
    }

    /// The date and time stamped on a photo taken `seconds` into a video filmed at `start`.
    public static func takenAt(start: Date, seconds: Double?) -> Date {
        guard let s = seconds, s.isFinite, s > 0 else { return start }
        return start.addingTimeInterval(s)
    }

    /// Why a video can't be used, in one line; nil when it can. Unknown values are not held against it.
    public static func problem(seconds: Double?, bytes: Int64?, freeBytes: Int64?) -> String? {
        if let s = seconds, s > maxSeconds + 1 { return tooLong }
        if let b = bytes, let free = freeBytes, b + spareBytes > free { return noSpace }
        return nil
    }
}
