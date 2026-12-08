import Foundation

// Choosing the stills from a walk-through that go on the report: never a grey, black or smeared
// frame, never the same view twice, each in the room it was filmed in, and several per room.
// Pure Foundation, tested with `swift test`. The app turns each saved still into a small grey
// picture and hands the pixels to `FrameQuality.measure`.

/// How good a still is, from a small grey copy of it.
public struct FrameQuality: Codable, Equatable, Sendable {
    /// Average brightness, 0 to 1.
    public var mean: Double
    /// Standard deviation of brightness, 0 to 1. Near zero for a plain grey or black frame.
    public var spread: Double
    /// Variance of the Laplacian: low for a smeared or out-of-focus frame.
    public var sharpness: Double
    /// A difference hash: two views of the same thing differ in only a few bits.
    public var hash: UInt64

    public init(mean: Double, spread: Double, sharpness: Double, hash: UInt64) {
        self.mean = mean
        self.spread = spread
        self.sharpness = sharpness
        self.hash = hash
    }

    /// Below this spread a frame is one flat colour (the camera starting up, a hand over the lens).
    public static let uniformBelow = 0.045
    public static let darkBelow = 0.10

    public var isUniform: Bool { spread < FrameQuality.uniformBelow }
    public var isDark: Bool { mean < FrameQuality.darkBelow }
    public var isBlownOut: Bool { mean > 0.96 && spread < 0.08 }
    /// Worth showing at all. Blur is judged against the other frames of the room, by the planner.
    public var isUsable: Bool { !isUniform && !isDark && !isBlownOut }

    /// How many bits two hashes differ by.
    public static func distance(_ a: UInt64, _ b: UInt64) -> Int { (a ^ b).nonzeroBitCount }

    /// Measures a grey picture, one byte a pixel, row by row.
    public static func measure(gray: [UInt8], width: Int, height: Int) -> FrameQuality {
        guard width >= 3, height >= 3, gray.count >= width * height else {
            return FrameQuality(mean: 0, spread: 0, sharpness: 0, hash: 0)
        }
        let n = Double(width * height)
        var sum = 0.0, squares = 0.0
        for v in gray.prefix(width * height) {
            let x = Double(v) / 255
            sum += x
            squares += x * x
        }
        let mean = sum / n
        let spread = max(0, squares / n - mean * mean).squareRoot()

        var lapSum = 0.0, lapSquares = 0.0, count = 0.0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let c = Double(gray[y * width + x]) * 4
                let around = Double(gray[y * width + x - 1]) + Double(gray[y * width + x + 1])
                    + Double(gray[(y - 1) * width + x]) + Double(gray[(y + 1) * width + x])
                let lap = (c - around) / 255
                lapSum += lap
                lapSquares += lap * lap
                count += 1
            }
        }
        let lapMean = lapSum / max(count, 1)
        let sharpness = max(0, lapSquares / max(count, 1) - lapMean * lapMean)
        return FrameQuality(mean: mean, spread: spread, sharpness: sharpness, hash: dHash(gray: gray, width: width, height: height))
    }

    /// 9 × 8 block averages; each bit says whether a block is brighter than the one to its right.
    static func dHash(gray: [UInt8], width: Int, height: Int) -> UInt64 {
        var cells = [Double](repeating: 0, count: 72)
        for cy in 0..<8 {
            for cx in 0..<9 {
                let x0 = cx * width / 9, x1 = max(x0 + 1, (cx + 1) * width / 9)
                let y0 = cy * height / 8, y1 = max(y0 + 1, (cy + 1) * height / 8)
                var s = 0.0, k = 0.0
                for y in y0..<min(y1, height) {
                    for x in x0..<min(x1, width) {
                        s += Double(gray[y * width + x])
                        k += 1
                    }
                }
                cells[cy * 9 + cx] = s / max(k, 1)
            }
        }
        var hash: UInt64 = 0
        var bit: UInt64 = 1
        for cy in 0..<8 {
            for cx in 0..<8 {
                if cells[cy * 9 + cx] < cells[cy * 9 + cx + 1] { hash |= bit }
                bit = bit &<< 1
            }
        }
        return hash
    }
}

/// One still that could go on the report.
public struct PhotoCandidate: Equatable, Sendable {
    public var index: Int
    public var time: Double
    public var room: String
    public var marked: Bool
    /// Nil when the still couldn't be measured; it is then trusted.
    public var quality: FrameQuality?

    public init(index: Int, time: Double, room: String, marked: Bool = false, quality: FrameQuality? = nil) {
        self.index = index
        self.time = time
        self.room = room
        self.marked = marked
        self.quality = quality
    }
}

/// Hands out stills for the report so that each is used once, is a good picture, and belongs to the
/// room it is put in.
public struct PhotoPlanner: Sendable {
    public private(set) var frames: [PhotoCandidate]
    public private(set) var used: [PhotoCandidate] = []
    /// Two stills closer than this in time are the same moment.
    public var window = 1.5
    /// Two stills whose hashes differ by this many bits or fewer are the same view.
    public var sameView = 10
    /// A still this much less sharp than the room's typical still is smeared.
    public var blurRatio = 0.3
    private var typicalSharpness: [String: Double] = [:]

    public init(frames: [PhotoCandidate]) {
        self.frames = frames.sorted { $0.time < $1.time }
        var byRoom: [String: [Double]] = [:]
        for f in self.frames { if let q = f.quality, q.isUsable { byRoom[f.room, default: []].append(q.sharpness) } }
        for (room, list) in byRoom {
            let sorted = list.sorted()
            typicalSharpness[room] = sorted[sorted.count / 2]
        }
    }

    /// A picture worth putting on the report.
    public func isGood(_ f: PhotoCandidate) -> Bool {
        guard let q = f.quality else { return true }
        guard q.isUsable else { return false }
        let typical = typicalSharpness[f.room] ?? 0
        return q.sharpness >= typical * blurRatio
    }

    /// Already on the report, or the same moment or view as one that is.
    public func isDuplicate(_ f: PhotoCandidate) -> Bool {
        used.contains { u in
            if u.index == f.index || abs(u.time - f.time) <= window { return true }
            if let a = u.quality?.hash, let b = f.quality?.hash, a != 0 || b != 0,
               FrameQuality.distance(a, b) <= sameView { return true }
            return false
        }
    }

    /// Records a still as on the report already.
    public mutating func claim(_ index: Int) {
        guard let f = frames.first(where: { $0.index == index }), !used.contains(where: { $0.index == index }) else { return }
        used.append(f)
    }

    /// The still for something seen in `room` near still `index`: that one if it is good, new and in
    /// the room, otherwise the nearest one in the room that is. Within `reach` seconds when the still
    /// asked for is in the room; anywhere in the room when it isn't (the model pointed at a picture
    /// of another room). Nil when there is none: better no photo than a wrong or repeated one.
    public mutating func pick(near index: Int, room: String, reach: Double = 6) -> Int? {
        let asked = frames.first { $0.index == index }
        let t = asked?.time ?? 0
        let inRoom = asked.map { $0.room == room } ?? false
        let choices = frames.filter { f in
            f.room == room && isGood(f) && !isDuplicate(f) && (!inRoom || abs(f.time - t) <= reach)
        }
        guard let best = choices.min(by: { a, b in
            let da = abs(a.time - t) - (a.index == index ? 0.01 : 0), db = abs(b.time - t) - (b.index == index ? 0.01 : 0)
            return da < db
        }) else { return nil }
        used.append(best)
        return best.index
    }

    /// Up to `want` more stills of a room, spread through the time spent in it, each a good picture
    /// and different from every still already used.
    public mutating func gallery(room: String, want: Int) -> [Int] {
        guard want > 0 else { return [] }
        var out: [Int] = []
        let mine = frames.filter { $0.room == room && isGood($0) }
        guard !mine.isEmpty else { return [] }
        let start = mine.first?.time ?? 0, end = mine.last?.time ?? 0
        for k in 0..<want {
            let target = start + (end - start) * (Double(k) + 0.5) / Double(want)
            let left = mine.filter { !isDuplicate($0) }
            guard let best = left.min(by: { abs($0.time - target) < abs($1.time - target) }) else { break }
            used.append(best)
            out.append(best.index)
        }
        return out.sorted { a, b in
            (frames.first { $0.index == a }?.time ?? 0) < (frames.first { $0.index == b }?.time ?? 0)
        }
    }
}

/// Which room each moment of the video was in, from a reading per still.
public enum RoomSegments {
    /// Stretches shorter than `minRun` stills are folded into the room before them (walking through
    /// a doorway, one odd guess), or the room after when they come first.
    public static func smooth(_ labels: [String], minRun: Int = 2) -> [String] {
        guard labels.count > 1, minRun > 1 else { return labels }
        var out = labels
        for _ in 0..<4 {
            var runs: [(label: String, start: Int, count: Int)] = []
            for (i, l) in out.enumerated() {
                if let last = runs.last, last.label == l { runs[runs.count - 1].count += 1 } else { runs.append((l, i, 1)) }
            }
            guard runs.count > 1 else { break }
            var changed = false
            for (k, run) in runs.enumerated() where run.count < minRun {
                let into: String
                if k > 0 { into = runs[k - 1].label } else { into = runs[k + 1].label }
                // A short stretch between two stretches of the same room was that room all along; otherwise
                // it is kept when it is the only reading of its room (a quick look into a toilet).
                let between = k > 0 && k + 1 < runs.count && runs[k - 1].label == runs[k + 1].label
                let only = runs.filter { $0.label == run.label }.count == 1
                if !between && only && k > 0 { continue }
                for i in run.start..<(run.start + run.count) { out[i] = into }
                changed = true
            }
            if !changed { break }
        }
        return out
    }
}

extension FindingParser {
    /// The room the model gave for each photo, by photo number (1 up): `[{"photo": 1, "room": "Kitchen"}]`
    /// or `{"1": "Kitchen"}`.
    public static func roomLabels(from text: String) -> [Int: String] {
        guard let data = jsonSlice(text), let json = try? JSONSerialization.jsonObject(with: data) else { return [:] }
        var out: [Int: String] = [:]
        if let list = json as? [[String: Any]] {
            for row in list {
                let n = (row["photo"] as? NSNumber)?.intValue ?? (row["photo"] as? String).flatMap { Int($0) }
                    ?? (row["index"] as? NSNumber)?.intValue
                if let n, let room = row["room"] as? String { out[n] = room.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
        } else if let object = json as? [String: Any] {
            let source = (object["photos"] as? [String: Any]) ?? object
            for (k, v) in source {
                if let n = Int(k.filter(\.isNumber)), let room = v as? String { out[n] = room.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
        }
        return out
    }
}
