import Foundation

// "Tap anything to say what it is" while scanning, and the questions the app asks by itself. Pure, so it
// is tested without a phone: which choices a tapped thing gets (the current guess first), how each answer
// is stored (the same corrections a tapped label or a glass answer makes), which thing a tap lands on, and
// the fixed rule for which things are asked about without a tap.

/// What a tap on the camera landed on: something the room scanner is tracking (an object box, a door,
/// window, opening or wall), or a bare point on the LiDAR mesh.
public enum TapHit: Equatable, Sendable {
    case thing(LiveThing)
    case point(x: Double, y: Double, z: Double)
}

/// The choices a tapped thing gets, best first. `guess` is what it is called now (shown marked), or nil.
public struct TapChoices: Equatable, Sendable {
    public var choices: [String]
    public var guess: String?
}

/// How an answer goes into the plan.
public enum TapStored: Equatable, Sendable {
    /// Stored as the user's own label on the thing (a correction, as tapping a chip does). `LiveLabels.notThere` removes it.
    case label(String)
    /// The plan already has it right: nothing to store (the thing is only settled, so it is not asked about).
    case keep
    /// A named mark at the tapped point, as a hold-and-name mark is: drawn as that fixture where it is.
    case mark(String)
}

public enum TapName {
    public enum Menu: String, Sendable { case surface, door, object, point }

    public static let title = "What's this?"
    public static let somethingElse = "Something else…"
    /// "Not sure" on a question the app asked by itself: nothing changes.
    public static let notSure = "Not sure"
    /// The most names on an object's card (apart from "Not there").
    public static let mostNames = 8

    /// A folding door (164A Belmore Rd, 15 Dec: "a folding door isn't there").
    public static let biFold = "Bi-fold door"
    /// The words for a folding door, as `MarkCatalog.tidy` gives them.
    public static let foldingWords: Set<String> = ["bi fold door", "bi fold doors", "bifold door", "bifold doors", "bi fold",
                                                   "bifold", "folding door", "folding doors", "concertina door", "concertina doors"]
    /// True when a label names a folding door.
    public static func isFolding(_ label: String) -> Bool { foldingWords.contains(MarkCatalog.tidy(label)) }

    public static let surfaceChoices = ["Wall", "Glass wall", "Window", "Sliding door", "Swing door", biFold, "Opening", "Balustrade"]
    /// A door's list has "Window" too: RoomPlan sometimes takes a window with a blind down for a door (164A Belmore Rd).
    public static let doorChoices = ["Swing door", "Sliding door", "Double doors", biFold, "Cavity slider", "Window", "Opening",
                                     "Wardrobe doors", NotAccessed.doorChoice]
    /// A wide door in an outside wall with no outside behind it (upstairs, nothing past it): most likely a mirror.
    public static let mirrorChoices = ["Mirrored robe doors", "Mirror"]

    /// Whether a tapped door may be a mirror: 1.2–3.8 m wide, in an outside wall with no way out past it
    /// (`noWayOut`: upstairs with no balcony seen, or nothing scanned past it). See MirrorRobes.
    public static func mayBeMirror(_ t: LiveThing, noWayOut: Bool) -> Bool {
        noWayOut && (t.kind == .door || t.kind == .opening || t.kind == .window)
            && t.width >= MirrorRobes.narrowest && t.width <= MirrorRobes.widest
    }
    /// For a bare point: the things that decide what a room is.
    public static let pointChoices = ["Toilet", "Shower", "Bath", "Basin", "Oven", "Fridge", "Washer", "Stairs", "Shelves", "Built-in robe"]
    /// For a bare point outside: what goes on the site plan.
    public static let outsideChoices = ["Pool", "Shed", "Clothesline", "Water tank", "Garden bed", "Carport", "Gate", "Tap"]
    public static let joineryChoices = ["Kitchen cupboards", "Cupboard", "Built-in robe", "Walk-in robe", "Pantry", "Shelves"]

    /// Which list a tapped thing gets: walls and glass the surface list, doors and openings the door list.
    public static func menu(for hit: TapHit) -> Menu {
        guard case .thing(let t) = hit else { return .point }
        switch t.kind {
        case .wall, .window: return .surface
        case .door: return LiveGlass.isGlass(t) ? .surface : .door
        case .opening: return .door
        case .object: return t.category == ScanCorrection.added ? .point : .object
        case .room: return .point
        }
    }

    /// Kitchen, bedroom or bathroom, from what the scanner knows of the room.
    static func roomSort(_ room: LiveRoomFacts?) -> String? {
        guard let r = room else { return nil }
        let cats = Set(r.categories)
        if r.section == "kitchen" || !cats.isDisjoint(with: ["stove", "oven", "refrigerator", "dishwasher"]) { return "kitchen" }
        if r.section == "bathroom" || !cats.isDisjoint(with: ["toilet", "bathtub"]) { return "bathroom" }
        if r.section == "bedroom" || cats.contains("bed") { return "bedroom" }
        return nil
    }

    /// The likely names for an object of RoomPlan's category in this room, most likely first.
    public static func objectNames(_ category: String, room: LiveRoomFacts?) -> [String] {
        let sort = roomSort(room)
        let joinery = ["Cupboard", "Built-in robe", "Walk-in robe", "Shelves", "Pantry"]
        switch category {
        case "storage":
            switch sort {
            case "kitchen": return ["Kitchen cupboards", "Pantry", "Cupboard", "Shelves", "Built-in robe", "Walk-in robe"]
            case "bedroom": return ["Built-in robe", "Walk-in robe", "Cupboard", "Shelves", "Linen", "Pantry"]
            case "bathroom": return ["Cupboard", "Linen", "Shelves", "Built-in robe", "Pantry"]
            default: return ["Cupboard", "Built-in robe", "Walk-in robe", "Pantry", "Shelves", "Linen", "Kitchen cupboards"]
            }
        case "bed": return ["Bed", "Sofa"] + joinery
        case "sofa": return ["Sofa", "Bed"] + joinery
        case "table", "chair": return [LiveLabels.title(category)] + joinery
        case "toilet", "bathtub", "sink":
            return ["Toilet", "Shower", "Bath", "Basin", sort == "kitchen" ? "Kitchen sink" : "Cupboard"]
        case "stove", "oven", "refrigerator", "dishwasher", "washerDryer":
            return ["Cooktop", "Oven", "Fridge", "Dishwasher", "Washer", "Dryer", "Kitchen cupboards"]
        case "stairs": return ["Stairs", "Steps", "Shelves", "Cupboard", "Pantry"]
        case "fireplace", "television": return ["Fireplace", "TV", "Cupboard", "Shelves"]
        default: return pointChoices
        }
    }

    /// The word on the card for what a thing is called now ("Robe" is "Built-in robe", "Sliding glass
    /// door" is "Sliding door"), so the guess lines up with one of the choices.
    public static func choiceWord(_ label: String, menu: Menu) -> String {
        var text = label.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("?") { text.removeLast() }
        let t = MarkCatalog.tidy(text)
        switch menu {
        case .surface:
            if isFolding(text) { return biFold }
            switch t {
            case "sliding glass door", "glass door", "sliding door": return "Sliding door"
            case "glass swing door", "door", "swing door": return "Swing door"
            case "glass wall", "glass": return "Glass wall"
            default: break
            }
        case .door:
            if isFolding(text) { return biFold }
            switch t {
            case "door", "glass door", "glass swing door", "swing door": return "Swing door"
            case "double door", "double doors": return "Double doors"
            case "sliding glass door", "sliding door": return "Sliding door"
            case "mirror robe", "mirror wardrobe", "robe", "wardrobe", "wardrobe doors": return "Wardrobe doors"
            case "cavity slider", "pocket door": return "Cavity slider"
            default: break
            }
        case .object, .point:
            switch t {
            case "robe", "wardrobe", "bir", "built in robe": return "Built-in robe"
            case "cupboards", "cupboard", "cabinet", "cabinets": return "Cupboard"
            case "lounge", "couch": return "Sofa"
            case "vanity", "sink": return "Basin"
            case "walk in robe", "wir": return "Walk-in robe"
            case "joinery", "kitchen joinery": return "Kitchen cupboards"
            default: break
            }
        }
        return text
    }

    /// The guess for a thing nobody has named: what the live chip would say, in the card's words.
    public static func plainGuess(_ thing: LiveThing, room: LiveRoomFacts?) -> String? {
        switch thing.kind {
        case .wall: return "Wall"
        case .window: return thing.isTallGlass ? "Sliding door" : "Window"
        case .door:
            if LiveGlass.isGlass(thing) { return "Sliding door" }
            return thing.width >= 1.4 ? "Double doors" : "Swing door"
        case .opening: return "Opening"
        case .room: return nil
        case .object:
            if thing.category == ScanCorrection.added { return nil }
            return LiveLabels.chipText(thing, room: room, corrected: nil)
        }
    }

    /// The card's list for what was tapped: the current guess first (the user's or the AI's name if there is
    /// one, else the live chip's), then the likely names, and "Not there" last for an object.
    public static func choices(for hit: TapHit, room: LiveRoomFacts?, current: String? = nil, noWayOut: Bool = false) -> TapChoices {
        let m = menu(for: hit)
        var names: [String]
        var guessWord: String?
        switch hit {
        case .point:
            // From the + on the camera: a room nobody can get into is said here too.
            names = pointChoices + [NotAccessed.label]
            guessWord = current
        case .thing(let t):
            switch m {
            case .surface: names = surfaceChoices
            case .door: names = doorChoices
            case .object: names = objectNames(t.category, room: room)
            case .point: names = pointChoices
            }
            let said = current.flatMap { $0.isEmpty ? nil : $0 }
            guessWord = said ?? plainGuess(t, room: room)
        }
        var guess = guessWord.map { choiceWord($0, menu: m) }
        if let g = guess, g.isEmpty || MarkCatalog.tidy(g) == MarkCatalog.tidy(LiveLabels.notThere) { guess = nil }
        // A wide door in an outside wall with nothing past it: the mirror choices first.
        if case .thing(let t) = hit, mayBeMirror(t, noWayOut: noWayOut), current == nil || current?.isEmpty == true {
            names = mirrorChoices + names
            guess = nil
        }
        var seen = Set<String>()
        var out: [String] = []
        for word in (guess.map { [$0] } ?? []) + names where seen.insert(MarkCatalog.tidy(word)).inserted {
            out.append(word)
        }
        if m == .object {
            out = Array(out.prefix(mostNames))
            out.append(LiveLabels.notThere)
        }
        return TapChoices(choices: out, guess: guess)
    }

    /// Whether a thing is glass to the tapper: a window, or a door wide enough to be glass.
    static func isGlassy(_ t: LiveThing) -> Bool {
        t.kind == .window || (t.kind == .door && LiveGlass.isGlass(t))
    }

    /// How an answer is stored: the plan's own word for it ("Sliding door" on glass is a sliding glass
    /// door), "Not there" removes, "Wall" on a wall changes nothing, and a point becomes a named mark.
    public static func stored(_ answer: String, for hit: TapHit) -> TapStored {
        let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = MarkCatalog.tidy(text)
        guard !t.isEmpty, t != MarkCatalog.tidy(notSure) else { return .keep }
        guard case .thing(let thing) = hit else { return .mark(text) }
        if t == MarkCatalog.tidy(LiveLabels.notThere) || t == "remove" { return .label(LiveLabels.notThere) }
        // A folding door, chosen or typed ("Folding door"): the plan's one word for it.
        if isFolding(text), menu(for: hit) != .object { return .label(biFold) }
        switch menu(for: hit) {
        case .surface:
            let glassy = isGlassy(thing)
            switch t {
            case "wall": return thing.kind == .wall ? .keep : .label(LiveLabels.notThere)
            case "glass wall": return .label("Glass wall")
            case "window": return .label("Window")
            case "sliding door": return .label(glassy ? "Sliding glass door" : "Sliding door")
            case "swing door": return .label(glassy ? "Glass swing door" : "Door")
            case "opening": return .label("Opening")
            case "balustrade": return .label("Balustrade")
            case "mirrored robe doors", "mirror robe doors": return .label("Mirror wardrobe")
            case "mirror": return .label("Mirror")
            default: return .label(text)
            }
        case .door:
            switch t {
            case "swing door": return .label("Door")
            case "sliding door": return .label("Sliding door")
            case "double doors": return .label("Double door")
            case "cavity slider": return .label("Cavity slider")
            case "opening": return .label("Opening")
            case "wardrobe doors": return .label("Wardrobe doors")
            case "window": return .label("Window")
            case MarkCatalog.tidy(NotAccessed.doorChoice): return .label(NotAccessed.label)
            case "mirrored robe doors", "mirror robe doors": return .label("Mirror wardrobe")
            case "mirror": return .label("Mirror")
            default: return .label(text)
            }
        case .object, .point:
            return .label(text)
        }
    }

    /// The correction an answer makes on a thing, or nil when nothing is stored on it.
    public static func correction(_ answer: String, for thing: LiveThing, axes: Int, level: Int, source: String = "tap",
                                  beyond: Point2? = nil) -> ScanCorrection? {
        guard case .label(let label) = stored(answer, for: .thing(thing)) else { return nil }
        return ScanCorrection.of(thing, label: label, axes: axes, level: level, source: source, beyond: beyond)
    }
}

/// Which tracked thing a tap lands on: the nearest box the ray from the camera through the finger passes
/// through. A door, window or opening wins over the wall it sits in. Rooms are never hit.
public enum TapHitTest {
    /// The furthest a tap reaches, in metres.
    public static let reach = 8.0
    /// Thin things (doors, windows, walls) are given this much depth, so a tap on them is not missed.
    public static let thin = 0.2

    /// How far along the ray it enters the thing's box, or nil when it misses. `origin` and `direction` are x, y, z.
    public static func distance(origin: [Double], direction: [Double], to t: LiveThing) -> Double? {
        guard origin.count == 3, direction.count == 3 else { return nil }
        let along = [cos(t.heading), 0, sin(t.heading)]
        let across = [-sin(t.heading), 0, cos(t.heading)]
        let up = [0.0, 1, 0]
        let rel = [origin[0] - t.x, origin[1] - t.y, origin[2] - t.z]
        func dot(_ a: [Double], _ b: [Double]) -> Double { a[0] * b[0] + a[1] * b[1] + a[2] * b[2] }
        let pad = t.kind == .object ? 0.05 : 0
        let half = [t.width / 2 + pad, t.height / 2 + pad, max(t.depth, thin) / 2 + pad]
        let axes = [along, up, across]
        var enter = 0.0
        var leave = reach
        for i in 0..<3 {
            let o = dot(rel, axes[i])
            let d = dot(direction, axes[i])
            if abs(d) < 1e-9 {
                if abs(o) > half[i] { return nil }
                continue
            }
            var t0 = (-half[i] - o) / d
            var t1 = (half[i] - o) / d
            if t0 > t1 { swap(&t0, &t1) }
            enter = max(enter, t0)
            leave = min(leave, t1)
            if enter > leave { return nil }
        }
        return enter
    }

    /// The thing the tap is on, or nil (then the LiDAR mesh is asked for a point instead).
    public static func pick(origin: [Double], direction: [Double], things: [LiveThing]) -> LiveThing? {
        let len = direction.count == 3 ? sqrt(direction.reduce(0) { $0 + $1 * $1 }) : 0
        guard len > 1e-9 else { return nil }
        let dir = direction.map { $0 / len }
        let hits = things.filter { $0.kind != .room }.compactMap { t -> (LiveThing, Double)? in
            distance(origin: origin, direction: dir, to: t).map { (t, $0) }
        }.sorted { a, b in a.1 != b.1 ? a.1 < b.1 : a.0.id.uuidString < b.0.id.uuidString }
        guard let first = hits.first else { return nil }
        if first.0.kind == .wall,
           let inWall = hits.first(where: { [LiveThing.Kind.door, .window, .opening].contains($0.0.kind) && $0.1 <= first.1 + 0.3 }) {
            return inWall.0
        }
        return first.0
    }
}

/// The fixed rule for the questions the app asks by itself. The same things seen in the same order always
/// give the same questions. A thing is asked about if and only if:
/// - it is glass (full-height or very wide glass, a very wide door): always, once; or
/// - it is not on the list that never needs asking (TV, fireplace, table, chair, sofa, oven, cooktop), and
///   RoomPlan's own confidence in it is not high, once it has been seen for a second.
/// The AI's or the live chip's name only decides which choice is listed first, never whether to ask.
public enum LiveAutoAsk {
    public static let excluded: Set<String> = ["television", "fireplace", "table", "chair", "sofa", "oven", "stove"]
    /// Seconds a thing must have been seen before it is asked about.
    public static let settleTime = 1.0

    /// Whether a thing is ever asked about by itself.
    public static func shouldAsk(_ t: LiveThing) -> Bool {
        if t.kind == .room || t.kind == .wall { return false }
        if t.kind == .object, t.category == ScanCorrection.added { return false }
        if LiveGlass.isGlass(t) { return true }
        if t.kind == .object, excluded.contains(t.category) { return false }
        guard let sure = t.confidence else { return false }
        return sure < 2
    }

    /// The question about one thing: the glass card for glass, otherwise "What's this?" with the tap list
    /// (`guess` first when given). Nil when it is not asked about.
    public static func question(for t: LiveThing, room: LiveRoomFacts?, eye: Point2?, guess: String? = nil) -> LiveQuestion? {
        guard shouldAsk(t) else { return nil }
        if let glass = LiveGlass.question(for: t, eye: eye) { return glass }
        let list = TapName.choices(for: .thing(t), room: room, current: guess)
        let isJoinery = t.kind == .object && t.category == "storage"
        return LiveQuestion(id: "live-" + t.id.uuidString, thing: t, text: isJoinery ? "What is this joinery?" : TapName.title,
                            choices: list.choices, beyond: t.kind == .object ? nil : LiveAmbiguity.past(t, eye: eye))
    }

    /// Every question due now, in the order the things were first seen (then by identifier). `firstSeen`
    /// is when each thing was first seen; `guesses` the AI's or chip's names, for the order of the choices.
    public static func candidates(_ things: [LiveThing], firstSeen: [UUID: Double], now: Double, room: LiveRoomFacts?,
                                  eye: Point2?, guesses: [UUID: String] = [:]) -> [LiveQuestion] {
        let due = things.filter { t in
            guard let seen = firstSeen[t.id] else { return false }
            return now - seen >= settleTime
        }
        let ordered = due.sorted { a, b in
            let sa = firstSeen[a.id] ?? 0, sb = firstSeen[b.id] ?? 0
            return sa != sb ? sa < sb : a.id.uuidString < b.id.uuidString
        }
        return ordered.compactMap { question(for: $0, room: room, eye: eye, guess: guesses[$0.id]) }
    }
}
