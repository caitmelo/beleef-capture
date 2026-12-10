import Foundation

// The AI naming layer over the live labels: while the phone is held still, one small picture of what the
// camera sees and the list of things RoomPlan has boxed on screen go to the quick model, which names them
// from a fixed list ("Pantry", "Sliding glass door", "Coffee table", "Lounge"). Its names go into the same
// corrections as the user's, with source "ai", below the user's: a user's answer is never overridden.
// Everything here is pure (the request, the reply, the merge rules, the rate limit and the stillness
// check), so it is tested without a phone. The camera, the picture and the network are in the app.

/// One thing on screen sent to the model: what it is now, and where it is in the picture.
public struct LiveLabelAIItem: Equatable, Sendable {
    public var thing: LiveThing
    /// The chip's words now.
    public var current: String
    /// [x, y, w, h] as fractions of the picture, from its top left.
    public var box: [Double]

    public init(thing: LiveThing, current: String, box: [Double]) {
        self.thing = thing
        self.current = current
        self.box = box
    }
}

/// The model's answer, read from its JSON.
public struct LiveLabelAIReply: Equatable, Sendable {
    public struct Name: Equatable, Sendable {
        /// The item's number in the request, from 1.
        public var n: Int
        public var name: String
        public var confidence: Double
    }

    public struct Extra: Equatable, Sendable {
        public var name: String
        public var box: [Double]
        public var confidence: Double
    }

    public var names: [Name] = []
    public var extras: [Extra] = []

    public init(names: [Name] = [], extras: [Extra] = []) {
        self.names = names
        self.extras = extras
    }
}

/// What the merge kept from a reply.
public struct LiveLabelAIMerge: Equatable, Sendable {
    public struct Rename: Equatable, Sendable {
        public var thing: LiveThing
        public var name: String
        public var confidence: Double
    }

    public struct Add: Equatable, Sendable {
        public var name: String
        public var box: [Double]
        public var confidence: Double
    }

    public var renames: [Rename] = []
    public var adds: [Add] = []
    /// Names given but not used, with why ("Window 0.9: not a door or window"), for the scan notes.
    public var dropped: [String] = []
}

public enum LiveLabelAI {
    /// The only names the model may give.
    public static let vocabulary = [
        "Pantry", "Cupboards", "Linen", "Robe", "Walk-in robe", "Mirror wardrobe", "Sliding glass door", "Glass door", "Door",
        "Window", "Oven", "Cooktop", "Rangehood", "Dishwasher", "Fridge", "Sink", "Dining table", "Coffee table", "Desk",
        "Lounge", "Armchair", "Bed", "TV", "Fireplace", "Stairs", "Shower", "Bath", "Toilet", "Vanity", "Washer", "Dryer",
    ]
    /// Names for a door, window or opening. Mirrored robe doors are read by the scanner as glass, so that is one too.
    public static let surfaceNames: Set<String> = ["Sliding glass door", "Glass door", "Door", "Window", "Mirror wardrobe"]
    /// A name is only used when the model is at least this sure.
    public static let threshold = 0.7
    /// At most this many things the scanner has not boxed are added from one picture.
    public static let mostAdded = 2
    /// At most this many boxed things are sent in one request.
    public static let mostItems = 8
    /// The corrections' source for a name from the model.
    public static let source = "ai"
    /// The picture sent: its longest side in pixels, and its JPEG quality.
    public static let pictureSide = 512.0
    public static let jpegQuality = 0.5

    /// Other words the model might use for a name on the list.
    static let aliases: [String: String] = [
        "cupboard": "Cupboards", "cabinet": "Cupboards", "cabinets": "Cupboards", "storage": "Cupboards",
        "linen cupboard": "Linen", "linen press": "Linen", "wardrobe": "Robe", "built in robe": "Robe", "bir": "Robe",
        "walk in wardrobe": "Walk-in robe", "wir": "Walk-in robe", "mirror robe": "Mirror wardrobe", "mirrored wardrobe": "Mirror wardrobe",
        "sliding door": "Sliding glass door", "glass sliding door": "Sliding glass door", "slider": "Sliding glass door",
        "french door": "Glass door", "french doors": "Glass door", "doors": "Door",
        "stove": "Cooktop", "hob": "Cooktop", "range hood": "Rangehood", "exhaust hood": "Rangehood",
        "refrigerator": "Fridge", "kitchen sink": "Sink", "basin": "Vanity",
        "dining": "Dining table", "coffee": "Coffee table", "sofa": "Lounge", "couch": "Lounge",
        "television": "TV", "tv": "TV", "staircase": "Stairs", "steps": "Stairs", "bathtub": "Bath",
        "wc": "Toilet", "washing machine": "Washer", "clothes dryer": "Dryer", "fire place": "Fireplace",
    ]

    /// The name on the list a word means, or nil when it isn't one.
    public static func canonical(_ text: String) -> String? {
        let t = MarkCatalog.tidy(text)
        guard !t.isEmpty else { return nil }
        if let hit = vocabulary.first(where: { MarkCatalog.tidy($0) == t }) { return hit }
        return aliases[t]
    }

    /// Whether a name can be given to this thing: door and window names only to doors, windows and openings,
    /// thing names only to things. Rooms are never named by the model.
    public static func fits(_ name: String, _ thing: LiveThing) -> Bool {
        switch thing.kind {
        case .room, .wall: return false
        case .door, .window, .opening: return surfaceNames.contains(name)
        case .object: return !surfaceNames.contains(name) || name == "Mirror wardrobe"
        }
    }

    /// The plan symbol a name draws as (nil: drawn as a labelled mark, like "Rangehood").
    public static func symbol(for name: String) -> String? { LiveLabels.symbol(forLabel: name) }

    /// True when the name says nothing new about the thing: what the scanner or the chip already says.
    static func sameAsNow(_ name: String, _ item: LiveLabelAIItem) -> Bool {
        let t = MarkCatalog.tidy(name)
        var chip = item.current
        while chip.hasSuffix("?") { chip.removeLast() }
        // Only the very same words: "Sofa" on the chip is still worth calling "Lounge".
        if t == MarkCatalog.tidy(chip) { return true }
        switch item.thing.kind {
        case .door: return name == "Door"
        case .window: return name == "Window"
        case .object: return t == MarkCatalog.tidy(LiveLabels.title(item.thing.category))
        default: return false
        }
    }

    /// The question sent with the picture.
    public static func prompt(_ items: [LiveLabelAIItem]) -> String {
        let list = items.enumerated().map { i, item in
            "\(i + 1). \(item.current) [" + item.box.map { String(format: "%.2f", $0) }.joined(separator: ", ") + "]"
        }.joined(separator: "\n")
        return """
        This is one camera frame from a phone scanning a home for a floor plan. The scanner has boxed these things \
        (box = [x, y, w, h] as fractions of the frame from the top left), with its own rough name:
        \(list.isEmpty ? "(none)" : list)
        Name each from this list only: \(vocabulary.joined(separator: ", ")).
        A pantry is a tall kitchen cupboard for food; cupboards are ordinary cabinets; a robe holds clothes; a lounge is a sofa; \
        a coffee table is a low table in front of a lounge; a sliding glass door is a large glass panel that slides open.
        Also name at most \(mostAdded) other things from the list that are plainly in view but not boxed, with their boxes.
        Reply with JSON only: {"items":[{"n":1,"name":"Pantry","confidence":0.9}],"extra":[{"name":"Rangehood","box":[0.4,0.1,0.2,0.1],"confidence":0.8}]}. \
        Confidence is 0 to 1; below 0.5 when unsure. Leave out anything you cannot see clearly.
        """
    }

    /// Reads the model's reply. Text round the JSON is ignored; nil when there is no JSON in it.
    public static func parse(_ text: String) -> LiveLabelAIReply? {
        guard let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close,
              let data = String(text[open...close]).data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap(Double.init) }
        var reply = LiveLabelAIReply()
        for raw in root["items"] as? [[String: Any]] ?? [] {
            guard let n = number(raw["n"]), let name = raw["name"] as? String else { continue }
            reply.names.append(.init(n: Int(n), name: name, confidence: number(raw["confidence"]) ?? 0))
        }
        for raw in root["extra"] as? [[String: Any]] ?? [] {
            guard let name = raw["name"] as? String else { continue }
            let box = (raw["box"] as? [Any] ?? []).compactMap(number)
            reply.extras.append(.init(name: name, box: box, confidence: number(raw["confidence"]) ?? 0))
        }
        return reply
    }

    /// The merge rules. A name is used only when it is on the list, fits the thing, the model is at least
    /// `threshold` sure, it says something new, and the user has not named the thing. At most `mostAdded`
    /// new things, each with a sensible box that is not on top of a boxed thing.
    public static func merge(_ reply: LiveLabelAIReply, items: [LiveLabelAIItem], corrections: [ScanCorrection], axes: Int) -> LiveLabelAIMerge {
        var out = LiveLabelAIMerge()
        var done = Set<Int>()
        for given in reply.names {
            let note = given.name + String(format: " %.2f", given.confidence)
            guard given.n >= 1, given.n <= items.count, !done.contains(given.n) else { continue }
            let item = items[given.n - 1]
            guard let name = canonical(given.name) else { out.dropped.append(note + ": not on the list"); continue }
            guard given.confidence >= threshold else { out.dropped.append(note + ": not sure enough"); continue }
            guard fits(name, item.thing) else { out.dropped.append(note + ": does not fit a \(item.thing.kind.rawValue)"); continue }
            if ScanCorrections.userCorrection(for: item.thing, in: corrections, axes: axes) != nil {
                out.dropped.append(note + ": the user named it")
                continue
            }
            if sameAsNow(name, item) { continue }
            done.insert(given.n)
            out.renames.append(.init(thing: item.thing, name: name, confidence: given.confidence))
        }
        for extra in reply.extras {
            guard out.adds.count < mostAdded else { break }
            let note = extra.name + String(format: " %.2f", extra.confidence)
            guard let name = canonical(extra.name), !surfaceNames.contains(name) else { out.dropped.append(note + ": not a thing on the list"); continue }
            guard extra.confidence >= threshold else { out.dropped.append(note + ": not sure enough"); continue }
            guard validBox(extra.box) else { out.dropped.append(note + ": no box"); continue }
            let mid = (extra.box[0] + extra.box[2] / 2, extra.box[1] + extra.box[3] / 2)
            let onTop = items.contains { i in
                i.box.count == 4 && mid.0 >= i.box[0] && mid.0 <= i.box[0] + i.box[2] && mid.1 >= i.box[1] && mid.1 <= i.box[1] + i.box[3]
            }
            if onTop { out.dropped.append(note + ": on a boxed thing"); continue }
            out.adds.append(.init(name: name, box: extra.box, confidence: extra.confidence))
        }
        return out
    }

    static func validBox(_ b: [Double]) -> Bool {
        guard b.count == 4, b[2] >= 0.02, b[3] >= 0.02, b[2] <= 1, b[3] <= 1 else { return false }
        return b[0] >= -0.05 && b[1] >= -0.05 && b[0] + b[2] <= 1.05 && b[1] + b[3] <= 1.05
    }

    /// The correction for a thing the model named.
    public static func correction(_ r: LiveLabelAIMerge.Rename, axes: Int, level: Int) -> ScanCorrection {
        ScanCorrection.of(r.thing, label: r.name, axes: axes, level: level, source: source)
    }

    /// The correction for a thing the model added where the scanner had nothing: drawn on the plan at `at`.
    public static func correction(added name: String, id: UUID, at x: Double, y: Double, z: Double, axes: Int, level: Int) -> ScanCorrection {
        ScanCorrection(target: .object, id: id, original: ScanCorrection.added, label: name, x: x, y: y, z: z,
                       axes: axes, level: level, source: source)
    }
}

/// When a request may be sent: only while cool (nominal or fair), online, with the phone held still for a
/// second, one at a time, at least `gap` seconds apart, and only when something on screen has not already
/// been asked about twice. After a failure it waits longer; a scan sends at most `mostPerScan`.
public struct LiveLabelAIGate: Equatable, Sendable {
    public enum Wait: String, Equatable, Sendable {
        case hot, used, noKey, offline, busy, tooSoon, failed, moving, nothingNew
    }

    public static let gap = 4.0
    public static let still = 1.0
    public static let afterFailure = 20.0
    public static let mostPerScan = 150
    /// A thing is asked about at most this many times.
    public static let askEach = 2

    public private(set) var lastSentAt: Double?
    public private(set) var sent = 0
    public private(set) var failedAt: Double?
    var asked: [UUID: Int] = [:]

    public init() {}

    /// Whether heat allows the AI at all.
    public static func allowed(_ heat: HeatLevel) -> Bool { heat <= .fair }

    /// Nil when a request may go now; otherwise why not.
    public func wait(now: Double, heat: HeatLevel, online: Bool, hasKey: Bool, stillFor: Double, busy: Bool, items: [UUID]) -> Wait? {
        if !Self.allowed(heat) { return .hot }
        if sent >= Self.mostPerScan { return .used }
        if !hasKey { return .noKey }
        if !online { return .offline }
        if busy { return .busy }
        if let last = lastSentAt, now - last < Self.gap { return .tooSoon }
        if let failed = failedAt, now - failed < Self.afterFailure { return .failed }
        if stillFor < Self.still { return .moving }
        if fresh(items).isEmpty { return .nothingNew }
        return nil
    }

    /// The things not yet asked about `askEach` times.
    public func fresh(_ items: [UUID]) -> [UUID] { items.filter { (asked[$0] ?? 0) < Self.askEach } }

    public mutating func sending(now: Double, items: [UUID]) {
        lastSentAt = now
        sent += 1
        for id in items { asked[id, default: 0] += 1 }
    }

    public mutating func failed(now: Double) { failedAt = now }
    public mutating func worked() { failedAt = nil }
}

/// How long the phone has been held fairly still: it may drift a few centimetres and turn a few degrees.
public struct StillnessWatch: Equatable, Sendable {
    public static let drift = 0.08
    /// Radians (about 8°).
    public static let turn = 0.14

    private var since: Double?
    private var at: [Double] = []
    private var facing: [Double] = []

    public init() {}

    /// The phone's place and the way it faces (any length), at `time`.
    public mutating func feed(time: Double, position: [Double], forward: [Double]) {
        let len = max(1e-9, sqrt(forward.reduce(0) { $0 + $1 * $1 }))
        let f = forward.map { $0 / len }
        if since == nil || at.count != 3 || f.count != 3 || moved(position, f) {
            since = time
            at = position
            facing = f
        }
    }

    private func moved(_ p: [Double], _ f: [Double]) -> Bool {
        guard p.count == 3 else { return true }
        let d = sqrt(zip(p, at).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) })
        let dot = min(1, max(-1, zip(f, facing).reduce(0) { $0 + $1.0 * $1.1 }))
        return d > Self.drift || acos(dot) > Self.turn
    }

    /// Seconds it has been still at `now`.
    public func stillFor(_ now: Double) -> Double { since.map { max(0, now - $0) } ?? 0 }
}

/// One line of the label-AI log kept in the scan notes: when, how hot, how long it took, what it cost and what was used.
public struct LiveLabelAILog: Equatable, Sendable {
    /// Seconds since the scan started.
    public var t: Int
    public var heat: String
    /// Round trip, in milliseconds.
    public var ms: Int
    public var items: Int
    /// The picture's size, in kilobytes.
    public var kb: Int
    public var accepted: [String]
    public var note: String?

    public init(t: Int, heat: String, ms: Int, items: Int, kb: Int, accepted: [String], note: String? = nil) {
        self.t = t
        self.heat = heat
        self.ms = ms
        self.items = items
        self.kb = kb
        self.accepted = accepted
        self.note = note
    }

    public var json: [String: Any] {
        var out: [String: Any] = ["t": t, "heat": heat, "ms": ms, "items": items, "kb": kb, "accepted": accepted]
        if let note { out["note"] = note }
        return out
    }
}
