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
    /// How many people's faces are in the still. Nil when not looked for.
    public var faces: Int? = nil
    /// How many people are in the still, face or not (a swimmer, someone with their back turned).
    /// Nil when not looked for.
    public var people: Int? = nil

    /// The still shows someone (a face, or a person seen another way): used only when no other
    /// still shows the item.
    public var hasFaces: Bool { (faces ?? 0) > 0 || (people ?? 0) > 0 }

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
    /// The room the AI saw in the still, and what it said of it as a photo. Nil when it wasn't asked.
    public var label: String?
    public var view: String?
    /// The room is where the phone stood when the still was taken (inside that room's outline on the
    /// plan), not a guess: the AI's label only vetoes it.
    public var placed: Bool
    /// Where the camera pointed ("floor", "walls", "ceiling"), from the phone's tilt.
    public var aim: String?
    /// Degrees the picture is turned from level (see `FrameLevel`). Nil when unknown.
    public var roll: Double?

    public init(index: Int, time: Double, room: String, marked: Bool = false, quality: FrameQuality? = nil,
                label: String? = nil, view: String? = nil, placed: Bool = false, aim: String? = nil, roll: Double? = nil) {
        self.aim = aim
        self.roll = roll
        self.index = index
        self.time = time
        self.room = room
        self.marked = marked
        self.quality = quality
        self.label = label
        self.view = view
        self.placed = placed
    }

    /// What the AI said of the still as a photo.
    public var photoView: PhotoView? { view.map { PhotoView(label: $0) } }
}

/// What a still shows, as a photo for the report. Only wide views of a room, close views of a thing
/// and the front of the property are worth printing.
public enum PhotoView: String, Codable, Sendable, CaseIterable {
    case wide, detail, front, ceiling, wall, floor, blurry, tilted, dark, unknown

    /// Reads the model's word loosely: "room" and "wide shot" are wide, "facade" is the front.
    public init(label: String) {
        let t = label.lowercased()
        if t.contains("front") || t.contains("facade") || t.contains("façade") || t.contains("street") { self = .front; return }
        if t.contains("blur") || t.contains("smear") || t.contains("motion") { self = .blurry; return }
        if t.contains("tilt") || t.contains("sideways") || t.contains("crooked") { self = .tilted; return }
        if t.contains("ceiling") || t.contains("light") { self = .ceiling; return }
        if t.contains("dark") { self = .dark; return }
        if t.contains("wall") { self = .wall; return }
        if t.contains("floor") || t.contains("feet") { self = .floor; return }
        if t.contains("wide") || t.contains("room") || t.contains("good") || t.contains("overview") { self = .wide; return }
        if t.contains("detail") || t.contains("close") { self = .detail; return }
        self = .unknown
    }

    /// Worth printing.
    public var isGood: Bool { self == .wide || self == .detail || self == .front }
}

/// The AI's reading of one still or photo: the room it is in and what it shows as a photo.
public struct PhotoLabel: Equatable, Sendable {
    public var room: String
    public var view: String?
    /// Things in the photo that say which room it is ("bath", "bed", "stove").
    public var things: [String]
    /// The floor the camera was on, when the sorter could tell ("ground", "first"). Nil when it couldn't.
    public var floor: String?

    public init(room: String, view: String? = nil, things: [String] = [], floor: String? = nil) {
        self.room = room
        self.view = view
        self.things = things
        self.floor = floor
    }

    /// The room as the sorter named it, with its floor when it gave one ("Open plan – first floor"),
    /// so the same kind of area on two floors of commercial premises can be told apart.
    public var roomWithFloor: String {
        guard let f = floor?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !f.isEmpty,
              CommercialAreas.floor(of: room) == nil else { return room }
        let words: String
        switch f {
        case "ground", "ground floor", "0", "downstairs": words = "ground floor"
        case "first", "first floor", "1", "upstairs", "upper": words = "first floor"
        case "second", "second floor", "2": words = "second floor"
        case "third", "third floor", "3": words = "third floor"
        default: return room
        }
        return room + " \u{2013} " + words
    }
}

/// Which photos may go where, from the AI's label of each: a photo is printed only under the area
/// its label names, never under the area it was filmed in when the label says otherwise.
public enum PhotoPlacement {
    /// The routine area a room label names. Nil when the label says nothing ("Unknown", "Doorway").
    public static func area(forLabel label: String) -> RoutineAreaKind? {
        if RoomMatcher.isMeaningless(label) { return nil }
        let t = label.lowercased()
        if t.contains("front") && !t.contains("bed") && !t.contains("living") && !t.contains("lounge") { return .exterior }
        return RoutineAreaKind.kind(forName: label)
    }

    /// Whether a photo with this label may be shown in the room or area named `place`. A photo the AI
    /// wasn't asked about may; one it called poor (ceiling, wall, blurry, tilted), unsure, or of
    /// another kind of room may not.
    ///
    /// With `placed` (the room is where the phone stood), the position decides and the label is a
    /// cross-check: an unsure label keeps the photo, and only a label naming another kind of area
    /// (or a poor photo) leaves it out.
    public static func agrees(label: String?, view: String?, with place: String, placed: Bool = false) -> Bool {
        if placed {
            if let view, !PhotoView(label: view).isGood { return false }
            guard let label, let seen = area(forLabel: label), let mine = RoutineAreaKind.kind(forName: place) else { return true }
            return mine == seen
        }
        guard let label else { return true }
        if let view, !PhotoView(label: view).isGood { return false }
        guard let seen = area(forLabel: label) else { return false }
        if let mine = RoutineAreaKind.kind(forName: place) { return mine == seen }
        if area(forLabel: place) == seen { return true }
        // A room whose name says nothing about the kind of room ("General"): only the same name.
        return ConditionReport.normalise(label) == ConditionReport.normalise(place)
    }

    /// One photo that could be printed under a routine area.
    public struct Candidate: Equatable, Sendable {
        public var area: String
        public var photo: ReportPhoto
        /// Put there by hand: it stays whatever the label says.
        public var pinned: Bool

        public init(area: String, photo: ReportPhoto, pinned: Bool = false) {
            self.area = area
            self.photo = photo
            self.pinned = pinned
        }
    }

    /// One routine area, as far as placing photos goes.
    public struct Slot: Equatable, Sendable {
        public var id: String
        public var kind: RoutineAreaKind?
        /// Marked N/A by hand: takes no photos.
        public var closed: Bool

        public init(id: String, kind: RoutineAreaKind?, closed: Bool = false) {
            self.id = id
            self.kind = kind
            self.closed = closed
        }
    }

    /// The photos for each area, by area id. Photos put there by hand, photos without a label and
    /// photos in an area the inspector added stay where they are (unless called poor); a labelled
    /// photo goes to the area its label names, after that area's own photos, or is left out when the
    /// label is unsure, poor, or names an area that isn't on the report.
    public static func assign(_ candidates: [Candidate], slots: [Slot]) -> [String: [ReportPhoto]] {
        var stay: [String: [ReportPhoto]] = [:]
        var moved: [String: [ReportPhoto]] = [:]
        let kinds = Dictionary(slots.map { ($0.id, $0.kind) }, uniquingKeysWith: { a, _ in a })
        for c in candidates {
            let p = c.photo
            if c.pinned || p.seenRoom == nil {
                stay[c.area, default: []].append(p)
                continue
            }
            if let v = p.seenView, !PhotoView(label: v).isGood { continue }
            // Taken standing in this area's room: it stays, unless the AI saw a different kind of area
            // in it (then it is left out, never moved somewhere the phone wasn't).
            if p.placedRoom != nil {
                if let kind = kinds[c.area], let mine = kind, let seen = area(forLabel: p.seenRoom ?? ""), seen != mine { continue }
                stay[c.area, default: []].append(p)
                continue
            }
            // An area the inspector added (a granny flat) keeps what was filmed in it.
            if kinds[c.area] == .some(nil) {
                stay[c.area, default: []].append(p)
                continue
            }
            guard let seen = area(forLabel: p.seenRoom ?? ""),
                  let target = slots.first(where: { $0.kind == seen && !$0.closed }) else { continue }
            if target.id == c.area { stay[c.area, default: []].append(p) } else { moved[target.id, default: []].append(p) }
        }
        var out: [String: [ReportPhoto]] = [:]
        for slot in slots {
            let list = (stay[slot.id] ?? []) + (moved[slot.id] ?? [])
            if !list.isEmpty { out[slot.id] = list }
        }
        return out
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
    /// Still index → how sure the row it was given to is of it (see `LabelVerdict`).
    public var labelVerdicts: [Int: LabelVerdict] = [:]
    /// Areas of the whole building (Fire and services) with no stills of their own: their rows may
    /// take a still from any room.
    public var buildingWide: Set<String> = []

    /// The still may go on a row of `room`: it was taken there, or the area is the whole building.
    public func belongs(_ f: PhotoCandidate, _ room: String) -> Bool {
        f.room == room || buildingWide.contains(room)
    }

    public init(frames: [PhotoCandidate]) {
        self.frames = frames.sorted { $0.time < $1.time }
        var byRoom: [String: [Double]] = [:]
        for f in self.frames { if let q = f.quality, q.isUsable { byRoom[f.room, default: []].append(q.sharpness) } }
        for (room, list) in byRoom {
            let sorted = list.sorted()
            typicalSharpness[room] = sorted[sorted.count / 2]
        }
    }

    /// The sharpness of the room's typical still, when its stills were measured.
    public func roomSharpness(_ room: String) -> Double? { typicalSharpness[room] }

    /// A picture worth putting on the report: not grey, dark or smeared, level within a few degrees,
    /// and not a still the AI called mostly ceiling, a plain wall, blurry or tilted.
    public func isGood(_ f: PhotoCandidate) -> Bool {
        if !FrameLevel.isLevel(f.roll) { return false }
        if let v = f.photoView, !v.isGood { return false }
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

    /// The AI's label for the still, when there is one, agrees with the room it would go in.
    public func fits(_ f: PhotoCandidate, _ room: String) -> Bool {
        if buildingWide.contains(room) { return f.photoView.map { $0.isGood || $0 == .ceiling || $0 == .wall } ?? true }
        return PhotoPlacement.agrees(label: f.label, view: f.view, with: room, placed: f.placed)
    }

    /// The best still of the front of the property: one the AI called the front, a good picture and
    /// the sharpest of them. Nil when there is none.
    public func frontFrame() -> Int? {
        let fronts = frames.filter { f in
            f.photoView == .front && (f.quality?.isUsable ?? true) && f.label.map { PhotoPlacement.area(forLabel: $0) == .exterior } ?? true
        }
        return fronts.max { ($0.quality?.sharpness ?? 0) < ($1.quality?.sharpness ?? 0) }?.index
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
        let inRoom = asked.map { belongs($0, room) } ?? false
        let choices = frames.filter { f in
            belongs(f, room) && isGood(f) && fits(f, room) && !isDuplicate(f) && (!inRoom || abs(f.time - t) <= reach)
        }
        // A still without people first, when one shows the moment; then the nearest in time.
        guard let best = choices.min(by: { a, b in
            let fa = a.quality?.hasFaces == true ? 1 : 0, fb = b.quality?.hasFaces == true ? 1 : 0
            if fa != fb { return fa < fb }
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
        let mine = frames.filter { $0.room == room && isGood($0) && fits($0, room) }
        guard !mine.isEmpty else { return [] }
        let start = mine.first?.time ?? 0, end = mine.last?.time ?? 0
        for k in 0..<want {
            let target = start + (end - start) * (Double(k) + 0.5) / Double(want)
            let fresh = mine.filter { !isDuplicate($0) }
            // A still with nobody in it, when there is one; then a wide view of the room before a close-up.
            let empty = fresh.filter { $0.quality?.hasFaces != true }
            let left = empty.isEmpty ? fresh : empty
            let wide = left.filter { $0.photoView == nil || $0.photoView == .wide }
            let pool = wide.isEmpty ? left : wide
            guard let best = pool.min(by: { abs($0.time - target) < abs($1.time - target) }) else { break }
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
    /// The room and the kind of view the model gave for each photo, by photo number (1 up):
    /// `[{"photo": 1, "room": "Kitchen", "view": "wide"}]`. Photos without a room are left out.
    public static func photoLabels(from text: String) -> [Int: PhotoLabel] {
        guard let data = jsonSlice(text), let json = try? JSONSerialization.jsonObject(with: data) else { return [:] }
        var out: [Int: PhotoLabel] = [:]
        let rows: [[String: Any]] = (json as? [[String: Any]]) ?? ((json as? [String: Any])?["photos"] as? [[String: Any]]) ?? []
        for row in rows {
            let n = (row["photo"] as? NSNumber)?.intValue ?? (row["photo"] as? String).flatMap { Int($0) }
                ?? (row["index"] as? NSNumber)?.intValue
            guard let n, let room = row["room"] as? String else { continue }
            let view = (row["view"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let things = (row["things"] as? [Any] ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            let floor = (row["floor"] as? String) ?? (row["floor"] as? NSNumber).map { "\($0.intValue)" }
            out[n] = PhotoLabel(room: room.trimmingCharacters(in: .whitespacesAndNewlines), view: view, things: things.filter { !$0.isEmpty },
                                floor: floor)
        }
        if out.isEmpty {
            for (n, room) in roomLabels(from: text) { out[n] = PhotoLabel(room: room) }
        }
        return out
    }

    /// A note per area, by area id: `{"kitchen": "Clean and tidy."}`.
    public static func areaNotes(from text: String) -> [String: String] {
        guard let data = jsonSlice(text), let json = try? JSONSerialization.jsonObject(with: data) else { return [:] }
        var out: [String: String] = [:]
        if let object = json as? [String: Any] {
            let source = (object["areas"] as? [String: Any]) ?? object
            for (k, v) in source {
                if let note = v as? String { out[k] = note.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
        } else if let list = json as? [[String: Any]] {
            for row in list {
                if let id = (row["id"] as? String) ?? (row["area"] as? String), let note = row["note"] as? String {
                    out[id] = note.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        return out.filter { !$0.value.isEmpty }
    }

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
