import Foundation

// Nothing wrong reaches the landlord: a row's name is put on a photo (in the app, on a bubble on the
// video, or in the PDF) only when the AI boxed that very item in that still, was sure of it, and the
// box is where such a thing can be (lights up high, floors low and wide, blinds at a window, doors
// door-shaped). The best still for each row is the sharp, level one where the item fills a good part
// of the picture. Labels the AI wasn't sure of are kept off until someone taps Keep. Pure Foundation,
// tested with `swift test`.

/// Where one item is in one still, as the AI boxed it: x, y, width, height from 0 to 1, top left.
public struct FrameBox: Codable, Equatable, Sendable {
    public var frame: Int
    public var box: [Double]
    /// The AI was sure the box holds that item and not something that looks like it.
    public var sure: Bool

    public init(frame: Int, box: [Double], sure: Bool = true) {
        self.frame = frame
        self.box = box
        self.sure = sure
    }
}

/// How far a row's name can be trusted on a still.
public enum LabelVerdict: String, Codable, Sendable {
    /// Boxed, sure, and where such a thing can be: shown and printed.
    case verified
    /// No box, or the AI wasn't sure: kept off the PDF until someone keeps it.
    case unsure
    /// The box is somewhere the thing can't be (a light on the floor): never used.
    case rejected
}

/// Where in a picture a kind of thing can be.
public enum LabelSanity {
    public enum Zone: Equatable, Sendable {
        /// Ceiling or high on a wall: lights, smoke alarms, exhaust fans, air conditioners.
        case high
        /// The lower part of the picture, and wide: floors, carpet, floor coverings, skirting.
        case low
        /// At a window: blinds, curtains, windows, screens.
        case window
        /// A door shape: tall, and not small.
        case door
        /// Anything else.
        case anywhere
    }

    private static func has(_ text: String, _ words: [String]) -> Bool { words.contains { text.contains($0) } }

    /// The parts of a row's name: "lights/power points" is "lights" and "power points".
    public static func parts(of name: String) -> [String] {
        name.lowercased().split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The surface a part of a row's name is ("walls", "floor" or "ceiling", as the phone's aim
    /// says them), or nil for a thing that isn't a surface.
    public static func surface(of part: String) -> String? {
        let t = part.lowercased()
        if has(t, ["ceiling", "cornice"]) { return "ceiling" }
        if has(t, ["floor", "carpet"]) { return "floor" }
        if t == "walls" || t == "wall" || t.hasPrefix("walls ") || t.hasPrefix("wall ") { return "walls" }
        return nil
    }

    /// Where one part of a row's name can be.
    public static func zone(of part: String) -> Zone {
        let t = part.lowercased()
        if has(t, ["power point", "powerpoint", "switch", "socket", "outlet"]) { return .anywhere }
        if has(t, ["garage", "cupboard", "oven", "shower", "wardrobe", "robe", "screen door", "cabinet"]) { return .anywhere }
        if has(t, ["floor", "carpet", "skirting", "rug", "slab", "paving"]) { return .low }
        if has(t, ["light", "ceiling", "smoke", "downlight", "exhaust fan", "ceiling fan", "rangehood", "range hood",
                   "cornice", "air condition", "split system"]) { return .high }
        if has(t, ["blind", "curtain", "window", "shutter", "drape", "furnishing", "screens"]) { return .window }
        if has(t, ["door"]) { return .door }
        return .anywhere
    }

    /// Whether a box can hold a thing that belongs in `zone`. `aim` is where the camera pointed
    /// ("floor", "walls", "ceiling", from the phone's tilt); `view` the AI's word for the still
    /// ("wall" is mostly a plain wall).
    public static func fits(_ zone: Zone, box b: [Double], aim: String?, view: String?) -> Bool {
        guard b.count == 4 else { return false }
        let (w, h) = (b[2], b[3])
        let top = b[1], bottom = b[1] + b[3], cy = b[1] + b[3] / 2
        // A speck is never "clearly seen".
        guard w * h >= 0.004 else { return false }
        let v = view.map { PhotoView(label: $0) }
        switch zone {
        case .anywhere:
            return true
        case .high:
            if aim == "floor" || v == .floor { return false }
            if aim == "ceiling" { return true }
            return cy <= 0.55 && top <= 0.45
        case .low:
            if aim == "ceiling" || v == .ceiling { return false }
            if aim == "floor" || v == .floor { return w >= 0.2 }
            return cy >= 0.5 && bottom >= 0.75 && w >= 0.3
        case .window:
            if aim == "floor" || aim == "ceiling" || v == .floor || v == .ceiling { return false }
            // A plain wall has no window on it.
            if v == .wall { return false }
            return h >= 0.15 && w >= 0.1 && top <= 0.6
        case .door:
            if aim == "floor" || aim == "ceiling" || v == .floor || v == .ceiling { return false }
            return h >= 0.35 && h >= 0.8 * w
        }
    }

    /// Whether the box can hold the row's item: any part of its name will do ("lights/power points"
    /// fits a power point low on a wall). With `firstPartOnly`, the part shown on a bubble.
    public static func fits(item: String, box: [Double], aim: String?, view: String?, firstPartOnly: Bool = false) -> Bool {
        var list = parts(of: item)
        if list.isEmpty { list = [item.lowercased()] }
        if firstPartOnly { list = Array(list.prefix(1)) }
        // "Lights/Fixtures" is lights: a word that says nothing about where doesn't widen the row.
        let generic: Set<String> = ["fixtures", "fixture", "fittings", "fitting", "devices", "other"]
        let specific = list.filter { !generic.contains($0) }
        if !specific.isEmpty { list = specific }
        return list.contains { fits(zone(of: $0), box: box, aim: aim, view: view) }
    }

    /// The verdict on putting the row's name on a still.
    public static func verdict(item: String, box: FrameBox?, aim: String?, view: String?, firstPartOnly: Bool = false) -> LabelVerdict {
        guard let box else { return .unsure }
        guard fits(item: item, box: box.box, aim: aim, view: view, firstPartOnly: firstPartOnly) else { return .rejected }
        return box.sure ? .verified : .unsure
    }
}

/// How level a still is, from the phone's gravity reading as it was taken, and how it is levelled.
/// A still turned a little (more than `straightenFrom`, up to `tolerance` degrees) is turned back
/// and cropped to a clean rectangle before it goes on the report; one turned further is left out.
public enum FrameLevel {
    /// Stills tilted more than this many degrees are left out of the report.
    public static let tolerance = 20.0
    /// Turned less than this, a still is used as it is.
    public static let straightenFrom = 2.0
    /// Turned up to this, a still needs no more than a slight levelling: preferred to more tilted ones.
    public static let levelEnough = 5.0

    /// Degrees the picture is turned from level, for an upright (portrait) phone. Nil when the
    /// camera points almost straight up or down, where there is no level to keep.
    public static func roll(gravityX x: Double, gravityY y: Double, gravityZ z: Double) -> Double? {
        guard abs(z) < 0.8, x * x + y * y > 0.04 else { return nil }
        return atan2(x, -y) * 180 / .pi
    }

    /// Level, or near enough that it can be levelled: usable on the report.
    public static func isLevel(_ roll: Double?) -> Bool {
        guard let roll else { return true }
        return abs(roll) <= tolerance
    }

    /// Degrees to turn the picture clockwise to level it, or nil when it is used as it is (level
    /// within `straightenFrom`, unknown, or too tilted to use). The phone turned clockwise by the
    /// roll, so what it filmed leans the other way: turning the picture clockwise by the roll puts
    /// it back.
    public static func straighten(_ roll: Double?) -> Double? {
        guard let roll, roll.isFinite, abs(roll) > straightenFrom, abs(roll) <= tolerance else { return nil }
        return roll
    }

    /// The share of the width and height kept when a picture of this size is turned by `degrees`
    /// and cropped to the largest rectangle of the same shape that has picture everywhere.
    public static func keptScale(width w: Double, height h: Double, degrees: Double) -> Double {
        guard w > 0, h > 0 else { return 1 }
        let a = abs(degrees) * .pi / 180
        let c = cos(a), s = sin(a)
        return min(1, w / (w * c + h * s), h / (w * s + h * c))
    }

    /// A crop box (fractions of the picture: x, y, width, height) grown about its middle so that,
    /// once turned by `degrees` and cropped clean, about the same part of the picture is left.
    /// `aspect` is the whole picture's width over its height.
    public static func grownCrop(_ b: [Double], degrees: Double, aspect: Double) -> [Double] {
        guard b.count == 4, b[2] > 0, b[3] > 0, aspect > 0 else { return b }
        let k = keptScale(width: b[2] * aspect, height: b[3], degrees: degrees)
        guard k > 0, k < 1 else { return b }
        let cx = b[0] + b[2] / 2, cy = b[1] + b[3] / 2
        let w = min(1, b[2] / k), h = min(1, b[3] / k)
        let x = min(max(0, cx - w / 2), 1 - w), y = min(max(0, cy - h / 2), 1 - h)
        return [x, y, w, h]
    }
}

/// How good a still is for one row: sharp, level, and the item filling a good part of it.
public enum FrameScore {
    /// 0 to 1, or -1 for a still that must not be used (tilted too far to level).
    /// `sharpness` is the still's sharpness over the room's typical still (1 is typical).
    public static func score(box: [Double]?, sharpness: Double?, roll: Double?) -> Double {
        if !FrameLevel.isLevel(roll) { return -1 }
        var fill = 0.4
        if let b = box, b.count == 4 {
            let area = b[2] * b[3]
            // A quarter of the picture or more is a good view; the whole picture is a little too close.
            fill = area > 0.85 ? 0.8 : min(1, area / 0.25)
        }
        let sharp = min(1, max(0, (sharpness ?? 0.7)))
        // A still that has to be levelled loses its edges: one that is level, or nearly, comes first.
        let level = roll.map { r -> Double in
            let t = abs(r)
            return t <= FrameLevel.levelEnough ? 1 - t / (FrameLevel.levelEnough * 4) : max(0, 0.5 - (t - FrameLevel.levelEnough) / 30)
        } ?? 0.8
        return 0.5 * fill + 0.3 * sharp + 0.2 * level
    }
}

extension PhotoPlanner {
    /// The still's sharpness over the room's typical still, or nil when unknown.
    public func sharpnessRatio(_ f: PhotoCandidate) -> Double? {
        guard let q = f.quality, let typical = roomSharpness(f.room), typical > 0 else { return nil }
        return q.sharpness / typical
    }

    /// The verdict on naming `item` on still `index`, from the AI's box for it there.
    public func verdict(item: String, frame index: Int, boxes: [FrameBox]) -> LabelVerdict {
        let f = frames.first { $0.index == index }
        return LabelSanity.verdict(item: item, box: boxes.first { $0.frame == index }, aim: f?.aim, view: f?.view)
    }

    /// The best still for a row out of the ones the AI boxed the item in: verified before unsure,
    /// then the sharpest, most level one where the item fills the most. Tilted, poor, repeated and
    /// rejected stills are never chosen. Nil when none will do.
    public func bestFrame(item: String, room: String, boxes: [FrameBox]) -> (index: Int, verdict: LabelVerdict)? {
        var best: (index: Int, verdict: LabelVerdict, score: Double)?
        for b in boxes {
            guard let f = frames.first(where: { $0.index == b.frame }), belongs(f, room), isGood(f), fits(f, room), !isDuplicate(f) else { continue }
            let v = LabelSanity.verdict(item: item, box: b, aim: f.aim, view: f.view)
            guard v != .rejected else { continue }
            let s = FrameScore.score(box: b.box, sharpness: sharpnessRatio(f), roll: f.roll)
            guard s >= 0 else { continue }
            // Verified first; among those, a still without people's faces before one with them.
            let rank = s + (v == .verified ? 10 : 0) - (f.quality?.hasFaces == true ? 5 : 0)
            if best == nil || rank > best!.score { best = (f.index, v, rank) }
        }
        return best.map { ($0.index, $0.verdict) }
    }
}

// MARK: - Labels to check before sending

/// A photo on a row whose name wasn't checked against the picture.
public struct LabelToCheck: Equatable, Sendable {
    public var room: String
    public var itemID: UUID
    public var item: String
    public var photo: ReportPhoto
}

extension ReportPhoto {
    /// Shown with its row's name: checked against the picture, kept by hand, or put there by hand.
    public var labelShown: Bool { labelCheck != LabelVerdict.unsure.rawValue }
}

extension ConditionReport {
    /// Photos on rows whose name wasn't checked: listed in "Check these labels" before sending.
    public var labelsToCheck: [LabelToCheck] {
        var out: [LabelToCheck] = []
        for room in rooms where !isNotApplicable(room) {
            for item in room.items {
                for p in item.photos where !p.labelShown {
                    out.append(LabelToCheck(room: room.name, itemID: item.id, item: item.title, photo: p))
                }
            }
        }
        return out
    }

    /// Keep: the row's name is right for this photo.
    public mutating func keepLabel(photo id: UUID) {
        for r in rooms.indices {
            for i in rooms[r].items.indices {
                if let k = rooms[r].items[i].photos.firstIndex(where: { $0.id == id }) { rooms[r].items[i].photos[k].labelCheck = "kept" }
            }
        }
    }

    /// Remove: the photo comes off the row (its file stays, in case it is wanted again).
    public mutating func removeLabel(photo id: UUID) {
        for r in rooms.indices {
            for i in rooms[r].items.indices { rooms[r].items[i].photos.removeAll { $0.id == id } }
        }
    }

    /// What someone still has to do by hand before the report can go: rows left blank, rows the AI
    /// wasn't sure of, and the smoke alarm and meter checks. A room's rows the video didn't show
    /// ("Not seen in video") are one thing to look at for the room, not one each.
    public var rowsToFinish: Int {
        var n = missingChecks.count
        for room in rooms where !roomIsSettled(room) {
            n += room.items.filter { !isComplete($0) || (isUncertain($0) && isNotInspected($0) && !isNotSeenPlaceholder($0)) }.count
            if room.items.contains(where: { isNotSeenPlaceholder($0) }) { n += 1 }
        }
        return n
    }
}

/// The boxes of a finding's item, one per still: its own list, or the one box on its photo.
public enum FrameBoxes {
    public static func of(_ f: InspectionFinding) -> [FrameBox] {
        if let list = f.itemBoxes, !list.isEmpty { return list }
        if let frame = f.frameIndex, let box = f.box, box.count == 4 { return [FrameBox(frame: frame, box: box, sure: f.lowConfidence != true)] }
        return []
    }
}
