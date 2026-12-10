import Foundation

// Reading the walk-through quickly without a worse report: the short reply the AI writes for each
// area (compact keys, comments only where there is something to note) turned back into the long
// form the parsers know; close-ups from stills next to the ones read, where the camera barely moved;
// how long to wait before asking again when the service is busy; and the progress words the ring
// reads. Pure Foundation, tested with `swift test`.

// MARK: - The short reply

extension FindingParser {
    /// A reply written with the short keys (`{"f": [{"i": "Walls", "c": 1, "u": 0, "d": ["scuff"],
    /// "n": "...", "p": [3, 5], "b": {"3": [10, 20, 30, 40]}}], "a": [...], "o": {...}, "sa": [...],
    /// "me": [...], "ap": [...]}`, boxes in whole percent) as the long form every parser reads. Any
    /// other reply, the long form included, comes back as it was.
    public static func expandCompact(_ text: String) -> String {
        guard let data = jsonSlice(text), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              CompactReply.isCompact(object),
              let out = try? JSONSerialization.data(withJSONObject: CompactReply.expand(object)),
              let string = String(data: out, encoding: .utf8) else { return text }
        return string
    }
}

public enum CompactReply {
    static let topKeys: Set<String> = ["f", "ns", "a", "o", "sa", "me", "ap"]

    /// The reply uses the short keys: it has some of them and none of the long ones.
    public static func isCompact(_ object: [String: Any]) -> Bool {
        guard object["findings"] == nil, object["appliances"] == nil, object["overall"] == nil, object["safety"] == nil else { return false }
        return object.keys.contains { topKeys.contains($0) }
    }

    /// A box in whole percent of the photo ([10, 20, 30, 40]) as fractions ([0.1, 0.2, 0.3, 0.4]).
    public static func box(_ v: Any?) -> [Double]? {
        guard let list = v as? [Any], list.count == 4 else { return nil }
        let nums = list.compactMap { ($0 as? NSNumber)?.doubleValue }
        guard nums.count == 4 else { return nil }
        return nums.map { min(1, max(0, $0 / 100)) }
    }

    static func boxes(_ v: Any?) -> [String: Any]? {
        guard let dict = v as? [String: Any] else { return nil }
        var out: [String: Any] = [:]
        for (k, raw) in dict { if let b = box(raw) { out[k] = b } }
        return out
    }

    static func copy(_ from: [String: Any], _ key: String, to out: inout [String: Any], as long: String) {
        if let v = from[key], !(v is NSNull) { out[long] = v }
    }

    public static func expand(_ object: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        var rows: [[String: Any]] = []
        for row in object["f"] as? [[String: Any]] ?? [] {
            var r: [String: Any] = ["seen": true, "present": true]
            copy(row, "i", to: &r, as: "item")
            copy(row, "c", to: &r, as: "clean")
            copy(row, "u", to: &r, as: "undamaged")
            copy(row, "w", to: &r, as: "working")
            copy(row, "n", to: &r, as: "comment")
            copy(row, "q", to: &r, as: "uncertain")
            r["defects"] = (row["d"] as? [Any]).flatMap { $0.isEmpty ? nil : $0 } ?? ["none visible"]
            let photos = (row["p"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue ?? ($0 as? String).flatMap { Int($0) } }
            if !photos.isEmpty { r["photos"] = photos }
            let first = (row["fi"] as? NSNumber)?.intValue ?? photos.first
            if let one = first { r["frameIndex"] = one }
            if let b = boxes(row["b"]), !b.isEmpty {
                r["boxes"] = b
                if let n = first, let one = b[String(n)] { r["box"] = one }
            }
            r["confidence"] = FindingParser.bool(row["lo"]) == true ? "low" : "high"
            rows.append(r)
        }
        // Rows not seen in any photo, as the long form says them.
        for name in (object["ns"] as? [Any] ?? []).compactMap({ $0 as? String }) {
            rows.append(["item": name, "seen": false, "present": true])
        }
        out["findings"] = rows
        if let a = object["a"] as? [Any] { out["absent"] = a }
        if let o = object["o"] as? [String: Any] {
            var overall: [String: Any] = [:]
            copy(o, "c", to: &overall, as: "clean")
            copy(o, "u", to: &overall, as: "undamaged")
            copy(o, "n", to: &overall, as: "comment")
            out["overall"] = overall
        }
        var alarms: [[String: Any]] = []
        for a in object["sa"] as? [[String: Any]] ?? [] {
            var s: [String: Any] = [:]
            copy(a, "p", to: &s, as: "photo")
            copy(a, "l", to: &s, as: "location")
            copy(a, "su", to: &s, as: "sure")
            copy(a, "on", to: &s, as: "lightOn")
            if let b = box(a["b"]) { s["box"] = b }
            alarms.append(s)
        }
        var meters: [[String: Any]] = []
        for m in object["me"] as? [[String: Any]] ?? [] {
            var s: [String: Any] = [:]
            copy(m, "t", to: &s, as: "type")
            copy(m, "p", to: &s, as: "photo")
            copy(m, "r", to: &s, as: "reading")
            copy(m, "l", to: &s, as: "location")
            copy(m, "su", to: &s, as: "sure")
            if let b = box(m["b"]) { s["box"] = b }
            meters.append(s)
        }
        if object["sa"] != nil || object["me"] != nil { out["safety"] = ["smokeAlarms": alarms, "meters": meters] }
        var appliances: [[String: Any]] = []
        for a in object["ap"] as? [[String: Any]] ?? [] {
            var s: [String: Any] = [:]
            copy(a, "t", to: &s, as: "type")
            copy(a, "fu", to: &s, as: "fuel")
            copy(a, "pl", to: &s, as: "place")
            copy(a, "p", to: &s, as: "photo")
            copy(a, "br", to: &s, as: "brand")
            copy(a, "mo", to: &s, as: "model")
            copy(a, "se", to: &s, as: "serial")
            copy(a, "ma", to: &s, as: "made")
            copy(a, "ur", to: &s, as: "unreadable")
            copy(a, "co", to: &s, as: "condition")
            if let b = box(a["b"]) { s["box"] = b }
            let platePhotos = a["pp"] as? [Any] ?? []
            if !platePhotos.isEmpty {
                var plate: [String: Any] = ["photos": platePhotos]
                if let b = boxes(a["pb"]) { plate["boxes"] = b }
                s["plate"] = plate
            }
            if let seen = a["ps"], !(seen is NSNull) { s["plateSeen"] = seen }
            if let v = a["sv"] as? [String: Any] {
                var service: [String: Any] = [:]
                copy(v, "d", to: &service, as: "date")
                copy(v, "by", to: &service, as: "by")
                s["service"] = service
            }
            if let v = a["sc"] as? [String: Any] {
                var check: [String: Any] = [:]
                copy(v, "t", to: &check, as: "type")
                copy(v, "d", to: &check, as: "date")
                copy(v, "by", to: &check, as: "by")
                s["safetyCheck"] = check
            }
            appliances.append(s)
        }
        if object["ap"] != nil { out["appliances"] = appliances }
        return out
    }
}

// MARK: - Close-ups from the stills next to the ones read

/// An area is read from about 20 of its stills, but a still is kept every 1.25 s. A still next to one
/// the AI boxed an item in, filmed a moment before or after from where the camera barely moved, shows
/// the item in the same place: it can give the item another close-up with the same box.
public enum NeighbourShots {
    /// A still this close in time to a read one is the same camera view.
    public static let reach = 1.6
    /// Further than this between the two camera positions (metres), the box isn't trusted.
    public static let moved = 0.3
    /// Turned further than this (degrees), the box isn't trusted.
    public static let turned = 8.0
    /// Pictures further apart than this (bits of 64 in the still's look) moved too much.
    public static let lookChange = 20
    /// The box is grown by this share of its size on each side, for a camera that moved a little.
    public static let grow = 0.08

    public struct Still: Equatable, Sendable {
        public var index: Int
        public var time: Double
        public var room: String
        public var level: Int?
        /// The still's look (`FrameQuality.hash`), when measured.
        public var hash: UInt64?
        /// Where the camera stood and which way it looked, when the walk was tracked.
        public var position: Vec3?
        public var facing: Vec3?

        public init(index: Int, time: Double, room: String, level: Int? = nil, hash: UInt64? = nil,
                    position: Vec3? = nil, facing: Vec3? = nil) {
            self.index = index
            self.time = time
            self.room = room
            self.level = level
            self.hash = hash
            self.position = position
            self.facing = facing
        }
    }

    /// Whether the camera barely moved between two stills: by the tracked position and direction
    /// when both have them, else by how alike the pictures look, else by time alone.
    public static func sameView(_ a: Still, _ b: Still) -> Bool {
        guard abs(a.time - b.time) <= reach, a.room == b.room else { return false }
        if let la = a.level, let lb = b.level, la != lb { return false }
        if let pa = a.position, let pb = b.position {
            if (pa - pb).length > moved { return false }
            if let fa = a.facing, let fb = b.facing, fa.length > 0, fb.length > 0 {
                let cosine = max(-1, min(1, fa.dot(fb) / (fa.length * fb.length)))
                if acos(cosine) * 180 / .pi > turned { return false }
            }
            return true
        }
        if let ha = a.hash, let hb = b.hash { return FrameQuality.distance(ha, hb) <= lookChange }
        return true
    }

    /// The box a little larger, inside the picture.
    public static func grown(_ b: [Double]) -> [Double] {
        guard b.count == 4 else { return b }
        let dx = b[2] * grow, dy = b[3] * grow
        let x = max(0, b[0] - dx), y = max(0, b[1] - dy)
        let w = min(1 - x, b[2] + 2 * dx), h = min(1 - y, b[3] + 2 * dy)
        return [x, y, w, h].map { ($0 * 10_000).rounded() / 10_000 }
    }

    /// The item's boxes, then the same boxes on stills that weren't read (not in `read`), each
    /// beside a boxed still of the same view. Each still at most once; the nearest in time wins.
    public static func extend(_ boxes: [FrameBox], stills: [Still], read: Set<Int>) -> [FrameBox] {
        guard !boxes.isEmpty else { return boxes }
        var byIndex: [Int: Still] = [:]
        for s in stills { byIndex[s.index] = s }
        let boxed = Set(boxes.map(\.frame))
        var best: [Int: (box: FrameBox, gap: Double)] = [:]
        for b in boxes {
            guard let source = byIndex[b.frame] else { continue }
            for s in stills where !read.contains(s.index) && !boxed.contains(s.index) && s.index != source.index {
                guard sameView(source, s) else { continue }
                let gap = abs(s.time - source.time)
                if let had = best[s.index], had.gap <= gap { continue }
                best[s.index] = (FrameBox(frame: s.index, box: grown(b.box), sure: b.sure), gap)
            }
        }
        let added = best.keys.sorted { (byIndex[$0]?.time ?? 0) < (byIndex[$1]?.time ?? 0) }.compactMap { best[$0]?.box }
        return boxes + added
    }
}

// MARK: - Asking again when the service is busy

public enum BusyRetry {
    /// Tries in all for a request the service said it was too busy for (429, 529).
    public static let attempts = 4

    /// Seconds to wait before try `attempt + 1` (attempt counts from 1): 2, 4, 8 s, or what the
    /// service asked for (its retry-after), never more than 20 s, with a little spread so requests
    /// sent together don't all come back at the same moment.
    public static func delay(afterAttempt attempt: Int, retryAfter: Double? = nil, spread: Double = 0) -> Double {
        let base = min(8, 2 * pow(2, Double(max(0, attempt - 1))))
        let asked = retryAfter.map { max(0, $0) } ?? 0
        return min(20, max(base, asked) + max(0, min(1, spread)))
    }
}

// MARK: - Progress words

/// The reading's own words mapped onto the progress ring: stills 0–15%, sorting into rooms 15–25%,
/// reading the areas 25–95%, finishing 95–100%.
public enum ProgressWords {
    public static func fraction(for message: String) -> Double? {
        let lower = message.lowercased()
        if lower.contains("sorting") {
            // "Sorting the video into rooms: 5 of 22 parts…"
            if let (n, m) = count(in: message, before: ["part"]), m > 0 { return 0.15 + 0.10 * min(1, Double(n) / Double(m)) }
            return 0.15
        }
        if let p = percent(in: message) {
            // "Reading 11 areas at once: 3 done (45%)…"
            return 0.25 + 0.70 * min(1, Double(p) / 100)
        }
        if let (n, m) = readCount(in: message), m > 0 {
            // "Read 3 of 12 areas": areas finish in any order when they are read together.
            return 0.25 + 0.70 * min(1, Double(n) / Double(m))
        }
        if let (n, m) = roomCount(in: message), m > 0 {
            // Room N of M has started: the rooms before it are done.
            return 0.25 + 0.70 * Double(max(0, n - 1)) / Double(m)
        }
        if lower.contains("choosing") || lower.contains("finishing") { return 0.95 }
        return nil
    }

    static func words(_ message: String) -> [String] {
        message.lowercased()
            .replacingOccurrences(of: "…", with: " ")
            .replacingOccurrences(of: ":", with: " ")
            .replacingOccurrences(of: ",", with: " ")
            .split(separator: " ").map(String.init)
    }

    /// "5 of 22 parts" → (5, 22), for a word after the count starting with one of `before`.
    static func count(in message: String, before: [String]) -> (Int, Int)? {
        let w = words(message)
        for i in w.indices where i + 3 < w.count && w[i + 1] == "of" && before.contains(where: { w[i + 3].hasPrefix($0) }) {
            if let n = Int(w[i]), let m = Int(w[i + 2]) { return (n, m) }
        }
        return nil
    }

    /// "(45%)" → 45.
    public static func percent(in message: String) -> Int? {
        guard let r = message.range(of: #"\((\d{1,3})%\)"#, options: .regularExpression) else { return nil }
        return Int(message[r].filter(\.isNumber))
    }

    /// "Read 3 of 12 batches across 6 rooms…" or "Read 3 of 11 areas…" → (3, 12).
    public static func readCount(in message: String) -> (Int, Int)? {
        let w = words(message)
        for i in w.indices where w[i] == "read" && i + 4 < w.count && w[i + 2] == "of"
            && (w[i + 4].hasPrefix("batch") || w[i + 4].hasPrefix("area") || w[i + 4].hasPrefix("request")) {
            if let n = Int(w[i + 1]), let m = Int(w[i + 3]) { return (n, m) }
        }
        return nil
    }

    /// "room 2 of 6" → (2, 6).
    public static func roomCount(in message: String) -> (Int, Int)? {
        let w = words(message)
        for i in w.indices where w[i] == "room" && i + 3 < w.count && w[i + 2] == "of" {
            if let n = Int(w[i + 1]), let m = Int(w[i + 3].trimmingCharacters(in: .punctuationCharacters)) { return (n, m) }
        }
        return nil
    }

    /// How far through reading the areas, 0–1: the share of requests done, or while they are all
    /// still being read, a curve on the time spent (about 60% after `typical` seconds, never 100%),
    /// whichever is further. Requests answer only once complete, so without the curve the ring
    /// would stand still for a minute and then jump.
    public static func readingShare(done: Int, total: Int, elapsed: Double, typical: Double = 50) -> Double {
        guard total > 0 else { return 1 }
        let counted = Double(min(done, total)) / Double(total)
        let waited = 0.9 * (1 - exp(-max(0, elapsed) / max(1, typical)))
        // The time curve covers what is still out, on top of what is done.
        let blended = counted + (1 - counted) * waited
        return min(1, max(counted, blended))
    }

    /// "Reading 11 areas at once: 3 done (45%)…"
    public static func readingLine(areas: Int, done: Int, share: Double) -> String {
        let p = Int((min(1, max(0, share)) * 100).rounded(.down))
        return "Reading \(areas) area\(areas == 1 ? "" : "s") at once: \(done) done (\(p)%)…"
    }
}
