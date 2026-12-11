import Foundation

// Outside, the app names the pool, the shed and the clothesline by itself. RoomPlan only knows indoor
// things, so while the phone is outside (OutdoorRecorder says so) one small camera frame every few seconds
// goes to the quick model, which lists the outdoor features in view from a fixed list, each with a rough
// box and how sure it is. Each one is placed in the world (the laser where it can, else the ground along
// the camera ray), the same kind close by is the same feature, and a fixed rule decides: seen twice and
// sure, it is named by itself ("Pool found"); in between, one centred card asks; unsure, it is ignored.
// Everything here is pure, so it is tested without a phone. The camera, the network and the cards are in the app.

/// The fixed list, the words the model may use for it, and the rules that never change.
public enum OutdoorSpotting {
    /// The only names the model may give.
    public static let vocabulary = [
        "Pool", "Spa", "Pool fence", "Pool gate", "Shed", "Garage", "Carport", "Pergola", "Deck", "Patio / alfresco",
        "Balcony", "Clothesline", "Water tank", "Hot water system", "Air conditioner unit", "Gas meter",
        "Electricity meter", "Water meter", "Letterbox", "Gate", "Driveway", "Garden bed", "Lawn", "Retaining wall",
        "BBQ", "Outdoor tap", "Granny flat / studio",
    ]
    /// Named quietly when seen, never asked about: too common to be worth a card.
    public static let silent: Set<String> = ["Lawn", "Driveway", "Garden bed"]
    /// Things lying flat on the ground: placed where the middle of their box meets the ground. Anything
    /// else stands up, so where the bottom of its box meets the ground is where it is.
    public static let flat: Set<String> = ["Pool", "Spa", "Deck", "Patio / alfresco", "Driveway", "Garden bed", "Lawn"]
    /// Sure enough to name by itself once seen in two frames.
    public static let high = 0.8
    /// Below this the model is guessing: ignored.
    public static let low = 0.5
    /// At most this many features are read from one frame.
    public static let mostPerFrame = 4
    /// A feature seen once waits this long for a second frame (and a name by itself) before it is asked about.
    public static let settle = 6.0
    /// Asked about only while it was seen this recently: still in front of the phone.
    public static let fresh = 8.0
    /// Outdoor cards: at least this far apart, and at most this many each time the phone goes outside
    /// (apart from the indoor questions' own limit).
    public static let gap = 10.0
    public static let mostPerVisit = 8
    /// Two different kinds this close that are easily mixed up (a shed and a garage) are never named by
    /// themselves: the card asks which.
    public static let rivalRadius = 2.5
    /// Placed further than this from the camera: not trusted.
    public static let farthest = 30.0
    /// The answers on the card that are not names.
    public static let notThere = "Not there"
    public static let yesHere = "Yes, on this property"
    public static let nextDoor = "No, it's next door"
    /// Scan notes and yard marks: where the name came from.
    public static let autoSource = "ai"
    public static let askedSource = "ai-asked"

    /// The coach line outside. With the AI unavailable (no key, offline, too hot) it is today's line: tap +.
    public static let coachLine = "You're outside. Walk past the pool, shed and clothesline — the app will name them. Tap + for anything it misses."
    public static let fallbackLine = "You're outside. At the pool, shed or clothesline, tap + and name it."

    public static func coachLine(aiWorking: Bool) -> String { aiWorking ? coachLine : fallbackLine }

    /// Other words the model (or a person) might use for a name on the list.
    static let aliases: [String: String] = [
        "swimming pool": "Pool", "plunge pool": "Pool", "in ground pool": "Pool", "above ground pool": "Pool",
        "hot tub": "Spa", "jacuzzi": "Spa", "pool fencing": "Pool fence", "glass pool fence": "Pool fence",
        "garden shed": "Shed", "tool shed": "Shed", "garage door": "Garage",
        "patio": "Patio / alfresco", "alfresco": "Patio / alfresco", "alfresco area": "Patio / alfresco",
        "covered patio": "Patio / alfresco", "outdoor area": "Patio / alfresco", "decking": "Deck",
        "clothes line": "Clothesline", "washing line": "Clothesline", "hills hoist": "Clothesline", "rotary clothesline": "Clothesline",
        "rainwater tank": "Water tank", "rain water tank": "Water tank", "tank": "Water tank",
        "hot water": "Hot water system", "hot water unit": "Hot water system", "water heater": "Hot water system",
        "hot water heater": "Hot water system", "hws": "Hot water system",
        "air conditioner": "Air conditioner unit", "air conditioning unit": "Air conditioner unit", "ac unit": "Air conditioner unit",
        "aircon unit": "Air conditioner unit", "air con unit": "Air conditioner unit", "condenser": "Air conditioner unit",
        "condenser unit": "Air conditioner unit", "outdoor unit": "Air conditioner unit",
        "gas": "Gas meter", "power meter": "Electricity meter", "electric meter": "Electricity meter",
        "meter box": "Electricity meter", "electrical meter": "Electricity meter",
        "letter box": "Letterbox", "mailbox": "Letterbox", "mail box": "Letterbox",
        "drive way": "Driveway", "garden": "Garden bed", "planter": "Garden bed", "planter box": "Garden bed",
        "flower bed": "Garden bed", "veggie patch": "Garden bed", "grass": "Lawn", "turf": "Lawn",
        "retaining": "Retaining wall", "barbecue": "BBQ", "bbq": "BBQ", "barbeque": "BBQ",
        "tap": "Outdoor tap", "garden tap": "Outdoor tap", "hose tap": "Outdoor tap",
        "granny flat": "Granny flat / studio", "studio": "Granny flat / studio", "backyard studio": "Granny flat / studio",
    ]

    /// Lower case, "/" and "-" as spaces, no other marks: how two names are compared.
    static func key(_ text: String) -> String {
        MarkCatalog.tidy(text.replacingOccurrences(of: "/", with: " "))
    }

    /// The name on the list a word means, or nil when it isn't one (the house's walls, windows and doors
    /// never are: they are not outdoor features).
    public static func canonical(_ text: String) -> String? {
        let t = key(text)
        guard !t.isEmpty else { return nil }
        if let hit = vocabulary.first(where: { key($0) == t }) { return hit }
        return aliases[t]
    }

    /// How far apart two sightings of the same kind may be and still be one feature: about 3 m, more for big
    /// things (a pool seen from both ends is one pool), so two water tanks 5 m apart stay two.
    public static func mergeRadius(_ kind: String) -> Double {
        switch kind {
        case "Lawn": return 10
        case "Driveway": return 8
        case "Pool", "Pool fence": return 6
        case "Garage", "Granny flat / studio", "Patio / alfresco", "Deck", "Balcony", "Carport": return 5
        default: return 3
        }
    }

    /// Kinds that are easily taken for one another. Two of one group in the same place are rivals.
    static let groups: [Set<String>] = [
        ["Shed", "Garage", "Granny flat / studio", "Carport"],
        ["Pergola", "Patio / alfresco", "Deck", "Carport", "Balcony"],
        ["Pool", "Spa"],
        ["Pool fence", "Pool gate", "Gate", "Retaining wall"],
        ["Gas meter", "Electricity meter", "Water meter", "Letterbox"],
        ["Hot water system", "Air conditioner unit", "Water tank", "Gas meter"],
        ["Outdoor tap", "Water meter"],
        ["Garden bed", "Lawn"],
        ["Driveway", "Carport", "Patio / alfresco"],
    ]

    public static func confusable(_ a: String, _ b: String) -> Bool {
        a != b && groups.contains { $0.contains(a) && $0.contains(b) }
    }

    /// The likely other answers for a guess, most likely first (the card shows three or four).
    static let likely: [String: [String]] = [
        "Pool": ["Spa", "Pond", "Patio / alfresco"],
        "Spa": ["Pool", "Pond", "Hot water system"],
        "Pool fence": ["Gate", "Pool gate", "Retaining wall"],
        "Pool gate": ["Gate", "Pool fence"],
        "Shed": ["Garage", "Granny flat / studio", "Carport", "Water tank"],
        "Garage": ["Shed", "Carport", "Granny flat / studio"],
        "Carport": ["Garage", "Pergola", "Driveway"],
        "Pergola": ["Patio / alfresco", "Deck", "Carport"],
        "Deck": ["Patio / alfresco", "Balcony", "Pergola"],
        "Patio / alfresco": ["Deck", "Pergola", "Balcony"],
        "Balcony": ["Deck", "Patio / alfresco", "Pergola"],
        "Clothesline": ["BBQ", "Letterbox", "Outdoor tap"],
        "Water tank": ["Hot water system", "Air conditioner unit", "Shed"],
        "Hot water system": ["Air conditioner unit", "Water tank", "Gas meter"],
        "Air conditioner unit": ["Hot water system", "Water tank", "Gas meter"],
        "Gas meter": ["Electricity meter", "Water meter", "Hot water system"],
        "Electricity meter": ["Gas meter", "Water meter", "Letterbox"],
        "Water meter": ["Gas meter", "Outdoor tap", "Electricity meter"],
        "Letterbox": ["Gate", "Electricity meter", "Gas meter"],
        "Gate": ["Pool gate", "Pool fence", "Letterbox"],
        "Retaining wall": ["Garden bed", "Pool fence", "Deck"],
        "BBQ": ["Outdoor tap", "Clothesline", "Hot water system"],
        "Outdoor tap": ["Water meter", "BBQ", "Gas meter"],
        "Granny flat / studio": ["Shed", "Garage", "Pergola"],
        "Garden bed": ["Lawn", "Retaining wall"],
        "Lawn": ["Garden bed"],
        "Driveway": ["Carport", "Patio / alfresco"],
    ]

    /// The card's answers for a guess: the guess first, then the likely others (a rival seen in the same
    /// place before them), four in all at most. "Something else…" and "Not there" are the card's own.
    public static func choices(for kind: String, rival: String? = nil) -> [String] {
        var out = [kind]
        var rest = likely[kind] ?? ["Shed", "Water tank", "Clothesline"]
        if let r = rival { rest.insert(r, at: 0) }
        for word in rest where !out.contains(word) && out.count < 4 { out.append(word) }
        return out
    }

    /// How the card says a kind: "a pool", "an outdoor tap", "a patio or alfresco".
    public static func spoken(_ kind: String) -> String {
        let words: String
        switch kind {
        case "BBQ": words = "BBQ"
        case "Patio / alfresco": words = "patio or alfresco"
        case "Granny flat / studio": words = "granny flat or studio"
        default: words = kind.lowercased()
        }
        let vowel = words.first.map { "aeiou".contains($0) } ?? false
        return (vowel ? "an " : "a ") + words
    }

    public static func question(for kind: String) -> String { "Is this \(spoken(kind))?" }

    /// "Pool found", on the pill after one is named by itself.
    public static func foundLine(_ kind: String) -> String { kind + " found" }

    // MARK: Asking the model

    /// The question sent with the picture.
    public static func prompt() -> String {
        """
        This is one camera frame from a phone carried by someone walking around the outside of a home \
        (the yard, garden, driveway or a balcony) to draw a site plan.
        List the outdoor features plainly in view, using names from this list only: \(vocabulary.joined(separator: ", ")).
        Do not list the house itself, its walls, windows, doors, roof or gutters, nor people, cars, pets, pot plants or trees.
        For each give a box [x, y, w, h] as fractions of the frame from its top left, and how sure you are from 0 to 1 \
        (below 0.5 when unsure). At most \(mostPerFrame), the clearest first.
        Reply with JSON only: {"features":[{"name":"Pool","box":[0.2,0.5,0.6,0.3],"confidence":0.9}]}. \
        Reply {"features":[]} when there are none.
        """
    }

    /// One feature in the model's reply, on the list and sure enough to use.
    public struct Seen: Equatable, Sendable {
        public var kind: String
        /// [x, y, w, h] as fractions of the picture, from its top left.
        public var box: [Double]
        public var confidence: Double

        public init(kind: String, box: [Double], confidence: Double) {
            self.kind = kind
            self.box = box
            self.confidence = confidence
        }
    }

    /// Reads the model's reply: only names on the list, at least `low` sure, with a sensible box; at most
    /// `mostPerFrame`. Nil when there is no JSON in it (a failed answer, not an empty yard).
    public static func read(_ text: String) -> [Seen]? {
        guard let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close,
              let data = String(text[open...close]).data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap(Double.init) }
        var out: [Seen] = []
        for raw in root["features"] as? [[String: Any]] ?? [] {
            guard out.count < mostPerFrame, let name = raw["name"] as? String, let kind = canonical(name) else { continue }
            let confidence = number(raw["confidence"]) ?? 0
            let box = (raw["box"] as? [Any] ?? []).compactMap(number)
            guard confidence >= low, LiveLabelAI.validBox(box) else { continue }
            out.append(Seen(kind: kind, box: box, confidence: min(1, confidence)))
        }
        return out
    }

    // MARK: Placing

    /// The point of the box (fractions of the picture) to place by: its middle for things lying flat,
    /// the middle of its bottom edge for things standing up (where they meet the ground).
    public static func anchor(_ kind: String, box: [Double]) -> (x: Double, y: Double) {
        guard box.count == 4 else { return (0.5, 0.5) }
        let x = box[0] + box[2] / 2
        if flat.contains(kind) { return (x, box[1] + box[3] / 2) }
        return (x, min(1, box[1] + box[3] * 0.92))
    }

    /// Where a ray from the camera meets level ground at `groundY` (the laser's own floor outside, or about
    /// 1.4 m under the phone). Nil when the ray points level or up, or meets the ground too far away to trust.
    public static func groundPoint(origin: Vec3, direction: Vec3, groundY: Double) -> Vec3? {
        let len = (direction.x * direction.x + direction.y * direction.y + direction.z * direction.z).squareRoot()
        guard len > 1e-9 else { return nil }
        let d = Vec3(direction.x / len, direction.y / len, direction.z / len)
        guard d.y < -0.02, groundY < origin.y else { return nil }
        let t = (groundY - origin.y) / d.y
        guard t > 0, t <= farthest else { return nil }
        return Vec3(origin.x + d.x * t, groundY, origin.z + d.z * t)
    }

    /// A laser hit is used when it is in front of the camera and not too far away; otherwise the ground.
    public static func usable(hit: Vec3, from origin: Vec3) -> Bool {
        let dx = hit.x - origin.x, dy = hit.y - origin.y, dz = hit.z - origin.z
        let d = (dx * dx + dy * dy + dz * dz).squareRoot()
        return d > 0.2 && d <= farthest
    }

    /// Whether a point (in the same axes as the boundary) is on the property: nil when there is no lot
    /// boundary to say. On the line, or within half a metre outside it, counts as on it.
    public static func onProperty(_ p: Point2, boundary: [Point2]?) -> Bool? {
        guard let b = boundary, b.count >= 3 else { return nil }
        if Geometry.contains(b, p) { return true }
        return Geometry.distance(from: p, toPolygon: b) <= 0.5
    }

    // MARK: Inspections

    /// The appliance an outdoor sighting is, for the appliance register's prompts ("Film the sticker on the
    /// hot water system"). Nil for anything else (meters, sheds…).
    public static func appliance(_ kind: String) -> ApplianceKind? {
        guard kind == "Hot water system" || kind == "Air conditioner unit" else { return nil }
        return ApplianceKind(word: kind)
    }

    /// Kinds an inspection filmed outside may want to see: appliances and meters.
    public static let forInspection: Set<String> = ["Hot water system", "Air conditioner unit", "Gas meter", "Electricity meter",
                                                     "Water meter", "Pool", "Spa", "Pool fence", "Pool gate", "Outdoor tap"]

    /// The words for the appliance prompts from what was seen outside.
    public static func applianceWords(_ kinds: [String]) -> Set<String> {
        Set(kinds.filter { appliance($0) != nil })
    }

    /// The label a yard mark gets on the site plan: nil for its own kind's name. Unsure ones end in "?";
    /// one named by the app that lies outside the lot boundary says it may be next door.
    public static func siteLabel(kind: String, unsure: Bool, auto: Bool, onProperty: Bool?) -> String? {
        if auto, onProperty == false { return kind + " (next door?)" }
        if unsure { return kind + "?" }
        return nil
    }
}

/// One outdoor feature, from one or more frames, placed in the scan's axes.
public struct OutdoorSighting: Equatable, Sendable, Identifiable {
    public enum State: String, Equatable, Sendable {
        /// Seen; nothing decided yet.
        case watching
        /// A card asked and nothing was answered: never asked again while scanning; the review may ask.
        case asked
        /// Named: a yard mark is on the plan.
        case named
        /// "Not there", next door, or the same place as something already named: forgotten.
        case dismissed
    }

    public var id: UUID
    public var kind: String
    public var x: Double
    public var y: Double
    public var z: Double
    /// How many frames it was seen in.
    public var frames: Int
    /// The model's highest confidence for it.
    public var confidence: Double
    public var firstSeen: Double
    public var lastSeen: Double
    /// Which time outside it was seen on.
    public var visit: Int
    public var state: State = .watching
    /// What it was named (the kind, or the user's answer).
    public var name: String?
    /// Named by the app with no card.
    public var auto = false
    /// Weight of the averaged position so far.
    var weight: Double

    public init(id: UUID = UUID(), kind: String, at p: Vec3, confidence: Double, now: Double, visit: Int) {
        self.id = id
        self.kind = kind
        x = p.x
        y = p.y
        z = p.z
        frames = 1
        self.confidence = confidence
        firstSeen = now
        lastSeen = now
        self.visit = visit
        weight = confidence
    }

    public var spot: Point2 { Point2(x, z) }
    public var position: Vec3 { Vec3(x, y, z) }
}

/// The card's question about one sighting.
public struct OutdoorQuestion: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var kind: String
    public var text: String
    /// The guess first; then the likely others. The card adds "Something else…" and "Not there".
    public var choices: [String]
    /// "Is this on this property?": it lies outside the lot boundary.
    public var property: Bool

    public init(id: UUID, kind: String, text: String, choices: [String], property: Bool = false) {
        self.id = id
        self.kind = kind
        self.text = text
        self.choices = choices
        self.property = property
    }
}

/// What the scan does next with the sightings.
public enum OutdoorStep: Equatable, Sendable {
    /// Name it now. `quiet`: no pill, no haptic (lawn, driveway, garden bed).
    case name(OutdoorSighting, quiet: Bool)
    case ask(OutdoorQuestion)
}

/// What an answer on the card means.
public enum OutdoorAnswer: Equatable, Sendable {
    /// A yard mark with this name, where the feature was placed.
    case mark(String)
    /// Not there (or next door): forgotten, and that kind is not seen there again this scan.
    case notThere
    /// Nothing: an empty answer.
    case none
}

/// Every outdoor feature seen this scan, and the fixed rule that names or asks about them.
public struct OutdoorSpotter: Equatable, Sendable {
    public private(set) var sightings: [OutdoorSighting] = []
    /// Kinds the user said are not at a place ("Not there", next door): not seen there again.
    public struct Zone: Equatable, Sendable {
        public var kind: String
        public var spot: Point2
    }
    public private(set) var suppressed: [Zone] = []
    /// The time outside now (from 1), or 0 while inside.
    public private(set) var visit = 0
    public private(set) var outside = false
    public private(set) var askedThisVisit = 0
    public private(set) var lastAskedAt: Double?
    /// At most this many sightings are kept.
    public static let most = 200

    public init() {}

    /// The phone went outside.
    public mutating func beginVisit() {
        guard !outside else { return }
        outside = true
        visit += 1
        askedThisVisit = 0
    }

    /// The phone came back in. A card left open closes without an answer: that feature stays unnamed and
    /// is never asked about again while scanning (the review may ask).
    public mutating func endVisit(open question: UUID?) {
        outside = false
        if let id = question, let i = sightings.firstIndex(where: { $0.id == id }), sightings[i].state == .watching {
            sightings[i].state = .asked
        }
    }

    /// "I'm inside": this visit was never outside (maybe the view through a window). Its sightings are
    /// forgotten; returns those the app had already named, so their marks come off too.
    public mutating func forgetVisit() -> [OutdoorSighting] {
        let v = visit
        let named = sightings.filter { $0.visit == v && $0.state == .named }
        sightings.removeAll { $0.visit == v }
        outside = false
        return named
    }

    /// Takes in one feature from one frame, placed at `at`. Returns its sighting's id, or nil when it is
    /// ignored (not on the list, unsure, inside, or somewhere the user said it is not).
    @discardableResult
    public mutating func see(_ kind: String, at p: Vec3, confidence: Double, now: Double) -> UUID? {
        guard outside, OutdoorSpotting.vocabulary.contains(kind), confidence >= OutdoorSpotting.low else { return nil }
        let spot = Point2(p.x, p.z)
        let radius = OutdoorSpotting.mergeRadius(kind)
        if suppressed.contains(where: { $0.kind == kind && $0.spot.distance(to: spot) <= radius }) { return nil }
        // The same kind close by is the same feature: the nearest one.
        let near = sightings.indices.filter { sightings[$0].kind == kind && sightings[$0].spot.distance(to: spot) <= radius }
        if let i = near.min(by: { sightings[$0].spot.distance(to: spot) < sightings[$1].spot.distance(to: spot) }) {
            var s = sightings[i]
            guard s.state != .dismissed else { return nil }
            // Another box of the same thing in the same frame is not another frame.
            if now > s.lastSeen { s.frames += 1 }
            s.lastSeen = max(s.lastSeen, now)
            s.confidence = max(s.confidence, confidence)
            if s.state != .named {
                // The place is the average of every frame's, weighted by how sure each was.
                let w = s.weight + confidence
                s.x = (s.x * s.weight + p.x * confidence) / w
                s.y = (s.y * s.weight + p.y * confidence) / w
                s.z = (s.z * s.weight + p.z * confidence) / w
                s.weight = w
            }
            sightings[i] = s
            return s.id
        }
        let s = OutdoorSighting(kind: kind, at: p, confidence: confidence, now: now, visit: visit)
        sightings.append(s)
        if sightings.count > Self.most {
            // The oldest that came to nothing go first.
            if let old = sightings.firstIndex(where: { $0.state == .dismissed || $0.state == .watching }) { sightings.remove(at: old) }
        }
        return s.id
    }

    /// Another kind easily taken for this one, in the same place, not forgotten.
    public func rival(of s: OutdoorSighting) -> OutdoorSighting? {
        sightings.filter { o in
            o.id != s.id && o.state != .dismissed && OutdoorSpotting.confusable(o.kind, s.kind)
                && o.spot.distance(to: s.spot) <= OutdoorSpotting.rivalRadius
        }.max { a, b in a.confidence < b.confidence }
    }

    /// Something easily mixed up with this one is already named in the same place.
    public func namedRival(of s: OutdoorSighting) -> Bool {
        sightings.contains { o in
            o.id != s.id && o.state == .named && OutdoorSpotting.confusable(o.kind, s.kind)
                && o.spot.distance(to: s.spot) <= OutdoorSpotting.rivalRadius
        }
    }

    /// Seen in two frames or more and sure: named with no card.
    public static func sure(_ s: OutdoorSighting) -> Bool {
        s.frames >= 2 && s.confidence >= OutdoorSpotting.high
    }

    /// The next thing to do, if any, at `now`. `cardOpen`: a card (any) is on screen, so nothing is asked.
    /// `onProperty`: whether a place is on the lot (nil when there is no lot boundary). Names may come
    /// one after another; questions are one at a time, `gap` apart, `mostPerVisit` a visit, never twice.
    public mutating func next(now: Double, cardOpen: Bool, onProperty: (Point2) -> Bool? = { _ in nil }) -> OutdoorStep? {
        guard outside else { return nil }
        // Sure ones first, oldest first; a sure one never waits for a card.
        for i in sightings.indices where sightings[i].state == .watching {
            let s = sightings[i]
            if namedRival(of: s) {
                // The same place already has a name it is easily mixed up with: that name stands.
                sightings[i].state = .dismissed
                continue
            }
            if OutdoorSpotting.silent.contains(s.kind) {
                // Seen twice, or once and sure: named with nothing said.
                guard s.frames >= 2 || s.confidence >= OutdoorSpotting.high else { continue }
                if onProperty(s.spot) == false { continue }
                sightings[i].state = .named
                sightings[i].name = s.kind
                sightings[i].auto = true
                return .name(sightings[i], quiet: true)
            }
            if Self.sure(s), rival(of: s) == nil, onProperty(s.spot) != false {
                sightings[i].state = .named
                sightings[i].name = s.kind
                sightings[i].auto = true
                return .name(sightings[i], quiet: false)
            }
        }
        guard !cardOpen, askedThisVisit < OutdoorSpotting.mostPerVisit else { return nil }
        if let last = lastAskedAt, now - last < OutdoorSpotting.gap { return nil }
        for i in sightings.indices where sightings[i].state == .watching && sightings[i].visit == visit {
            let s = sightings[i]
            guard !OutdoorSpotting.silent.contains(s.kind), now - s.lastSeen <= OutdoorSpotting.fresh else { continue }
            let offLot = onProperty(s.spot) == false
            let other = rival(of: s)
            // Seen once: a moment for a second frame first (and a name with no card). Not when it is off the
            // lot or has a rival: it is asked either way.
            if !offLot, other == nil, s.frames < 2, now - s.firstSeen < OutdoorSpotting.settle { continue }
            sightings[i].state = .asked
            askedThisVisit += 1
            lastAskedAt = now
            if offLot {
                return .ask(OutdoorQuestion(id: s.id, kind: s.kind, text: "Is this \(OutdoorSpotting.spoken(s.kind)) on this property?",
                                            choices: [OutdoorSpotting.yesHere, OutdoorSpotting.nextDoor], property: true))
            }
            return .ask(OutdoorQuestion(id: s.id, kind: s.kind, text: OutdoorSpotting.question(for: s.kind),
                                        choices: OutdoorSpotting.choices(for: s.kind, rival: other?.kind)))
        }
        return nil
    }

    /// What an answer means, and the sighting updated for it. Rivals in the same place are forgotten once
    /// one is named; "Not there" keeps that kind away from that place for the rest of the scan.
    public mutating func answer(_ id: UUID, _ text: String) -> OutdoorAnswer {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, let i = sightings.firstIndex(where: { $0.id == id }) else { return .none }
        let s = sightings[i]
        let key = OutdoorSpotting.key(words)
        if key == OutdoorSpotting.key(OutdoorSpotting.notThere) || key == OutdoorSpotting.key(OutdoorSpotting.nextDoor) {
            sightings[i].state = .dismissed
            suppressed.append(Zone(kind: s.kind, spot: s.spot))
            return .notThere
        }
        let name = key == OutdoorSpotting.key(OutdoorSpotting.yesHere) ? s.kind : (OutdoorSpotting.canonical(words) ?? words)
        sightings[i].state = .named
        sightings[i].name = name
        sightings[i].auto = false
        for j in sightings.indices where j != i && sightings[j].state != .named && sightings[j].state != .dismissed {
            let o = sightings[j]
            let same = o.kind == name || OutdoorSpotting.confusable(o.kind, s.kind)
            if same, o.spot.distance(to: s.spot) <= OutdoorSpotting.rivalRadius { sightings[j].state = .dismissed }
        }
        return .mark(name)
    }

    /// Left unnamed at the end of the scan and worth one tap on the review: asked and not answered, or seen
    /// and never asked (the card limit was reached, or the phone went in first). Not lawn, driveway or
    /// garden beds. Surest first.
    public var leftovers: [OutdoorSighting] {
        sightings.filter { s in
            (s.state == .asked || s.state == .watching) && !OutdoorSpotting.silent.contains(s.kind) && s.confidence >= OutdoorSpotting.low
        }.sorted { a, b in
            if a.frames != b.frames { return a.frames > b.frames }
            return a.confidence > b.confidence
        }
    }

    /// The review's question for a leftover: one tap on the guess confirms it.
    public static func reviewQuestion(_ s: OutdoorSighting) -> OutdoorQuestion {
        OutdoorQuestion(id: s.id, kind: s.kind, text: "Outside: " + OutdoorSpotting.question(for: s.kind).lowercasedFirst,
                        choices: OutdoorSpotting.choices(for: s.kind))
    }

    /// The sighting for an id.
    public func sighting(_ id: UUID) -> OutdoorSighting? { sightings.first { $0.id == id } }
}

extension String {
    /// "Is this a pool?" → "is this a pool?".
    var lowercasedFirst: String {
        guard let c = first else { return self }
        return String(c).lowercased() + dropFirst()
    }
}

/// When a frame may go to the model outside: only while outside, every 3 s while cool, every 8 s while
/// hot (serious), never at critical; with a key, online, one at a time; longer after a failure. A scan
/// sends at most `mostPerScan`. Separate from the indoor labels' own limit.
public struct OutdoorAIGate: Equatable, Sendable {
    public enum Wait: String, Equatable, Sendable {
        case inside, hot, noKey, offline, busy, tooSoon, failed, used
    }

    public static let coolEvery = 3.0
    public static let hotEvery = 8.0
    public static let afterFailure = 15.0
    /// After this many failures in a row the AI counts as not working: the coach says to tap +.
    public static let failuresToGiveUp = 3
    public static let mostPerScan = 300

    public private(set) var lastSentAt: Double?
    public private(set) var sent = 0
    public private(set) var failedAt: Double?
    public private(set) var failures = 0

    public init() {}

    /// Seconds between frames at a heat level; nil is off.
    public static func every(_ heat: HeatLevel) -> Double? {
        ThermalPolicy.settings(heat, inspection: false).outdoorAIEvery
    }

    /// Nil when a frame may go now; otherwise why not.
    public func wait(now: Double, outside: Bool, heat: HeatLevel, online: Bool, hasKey: Bool, busy: Bool) -> Wait? {
        if !outside { return .inside }
        guard let every = Self.every(heat) else { return .hot }
        if !hasKey { return .noKey }
        if !online { return .offline }
        if sent >= Self.mostPerScan { return .used }
        if busy { return .busy }
        if let last = lastSentAt, now - last < every { return .tooSoon }
        if let failed = failedAt, now - failed < Self.afterFailure { return .failed }
        return nil
    }

    /// Whether the app can name things by itself now; when not, the coach line asks for +.
    public func working(heat: HeatLevel, online: Bool, hasKey: Bool) -> Bool {
        hasKey && online && Self.every(heat) != nil && failures < Self.failuresToGiveUp && sent < Self.mostPerScan
    }

    public mutating func sending(now: Double) {
        lastSentAt = now
        sent += 1
    }

    public mutating func failed(now: Double) {
        failedAt = now
        failures += 1
    }

    public mutating func worked() {
        failedAt = nil
        failures = 0
    }
}

/// One outdoor sighting as kept in the scan's notes and beside the video: for the site plan, and for an
/// inspection filmed on the same walk (meters, hot water and air conditioners for the appliance register).
public struct OutdoorSightingNote: Codable, Equatable, Sendable {
    public var kind: String
    /// Seconds into the scan video when it was last seen.
    public var time: Double
    public var x: Double
    public var y: Double
    public var z: Double
    public var confidence: Double
    public var frames: Int
    /// "named", "asked", "watching" or "dismissed".
    public var state: String
    public var name: String?

    public init(_ s: OutdoorSighting, time: Double) {
        kind = s.kind
        self.time = time
        x = s.x
        y = s.y
        z = s.z
        confidence = s.confidence
        frames = s.frames
        state = s.state.rawValue
        name = s.name
    }

    public var json: [String: Any] {
        var out: [String: Any] = ["kind": kind, "time": time, "x": x, "y": y, "z": z, "confidence": confidence,
                                  "frames": frames, "state": state]
        if let n = name { out["name"] = n }
        return out
    }
}
