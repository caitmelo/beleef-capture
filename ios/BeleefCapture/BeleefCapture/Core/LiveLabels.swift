import Foundation

// Live labels over the camera while scanning: what RoomPlan sees, named in plain words, the choices
// offered when the user taps one, the walk-in robe rule, and the few questions asked when the scanner
// can't tell. Everything here is pure, so it is tested without a phone. It reads RoomPlan's own live
// result (objects, doors, windows, openings, room sections); finer names ("Pantry", "Coffee table") come
// from the AI layer in LiveLabelAI, as corrections with source "ai".

/// One thing RoomPlan sees while scanning, in the scan's own axes.
public struct LiveThing: Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case object, door, window, opening, room, wall }
    /// RoomPlan's identifier for it (a room's own identifier for a room).
    public var id: UUID
    public var kind: Kind
    /// RoomPlan's word: "storage", "bed"… for objects; "door", "window", "opening"; a room's section label.
    public var category: String
    public var x: Double
    /// Height of its middle.
    public var y: Double
    public var z: Double
    public var width: Double
    public var height: Double
    public var depth: Double
    /// Which way its width runs, from above (radians, from +x towards +z).
    public var heading: Double
    /// 0 low, 1 medium, 2 high. Nil when unknown.
    public var confidence: Int?
    /// For a door, window or opening: how far its bottom is above the room's floor.
    public var sill: Double?

    public init(id: UUID, kind: Kind, category: String, x: Double, y: Double, z: Double,
                width: Double, height: Double, depth: Double, heading: Double = 0, confidence: Int? = nil, sill: Double? = nil) {
        self.id = id
        self.kind = kind
        self.category = category
        self.x = x
        self.y = y
        self.z = z
        self.width = width
        self.height = height
        self.depth = depth
        self.heading = heading
        self.confidence = confidence
        self.sill = sill
    }

    /// Its middle seen from above.
    public var spot: Point2 { Point2(x, z) }
    /// Which way its width runs, from above.
    public var along: Point2 { Point2(cos(heading), sin(heading)) }
    /// Full-height glass: a window that starts near the floor and reaches door height. (An opening is a
    /// doorway with no door, not glass.)
    public var isTallGlass: Bool {
        kind == .window && height >= 1.8 && (sill ?? 0) <= 0.3 && width >= 0.8
    }
}

/// What is known about the room being scanned, from RoomPlan's live result.
public struct LiveRoomFacts: Equatable, Sendable {
    /// Floor area in square metres (the box round its walls while scanning).
    public var area: Double
    /// Distance round its walls, in metres.
    public var perimeter: Double
    /// Every object category in it.
    public var categories: [String]
    /// Total width of storage (cupboards, robes) along its walls.
    public var storageRun: Double
    /// Total width of full-height glass in it: mirrored robe doors are read as windows.
    public var mirrorRun: Double
    /// It opens off a bedroom (the room scanned next to it is one).
    public var offBedroom: Bool
    /// RoomPlan's own name for the room, if it gave one ("bedroom", "bathroom"…).
    public var section: String?
    /// Mostly edged by low walls (a balustrade): outdoors, so its glass is a door out, not robe doors.
    public var lowWalls: Bool
    /// Its shorter side, in metres: under a metre is a built-in robe you reach into, not one you walk into.
    public var shortSide: Double

    public init(area: Double, perimeter: Double, categories: [String] = [], storageRun: Double = 0, mirrorRun: Double = 0,
                offBedroom: Bool = false, section: String? = nil, lowWalls: Bool = false, shortSide: Double = 9) {
        self.lowWalls = lowWalls
        self.shortSide = shortSide
        self.area = area
        self.perimeter = perimeter
        self.categories = categories
        self.storageRun = storageRun
        self.mirrorRun = mirrorRun
        self.offBedroom = offBedroom
        self.section = section
    }

    /// Facts read from a list of live things and the room's box.
    public static func from(things: [LiveThing], box: (min: Point2, max: Point2)?, offBedroom: Bool, section: String? = nil) -> LiveRoomFacts {
        let w = box.map { $0.max.x - $0.min.x } ?? 0
        let d = box.map { $0.max.y - $0.min.y } ?? 0
        let objects = things.filter { $0.kind == .object }
        let storage = objects.filter { $0.category == "storage" }.reduce(0.0) { $0 + max($1.width, $1.depth) }
        let mirrors = things.filter(\.isTallGlass).reduce(0.0) { $0 + $1.width }
        return LiveRoomFacts(area: max(0, w * d), perimeter: 2 * max(0, w + d), categories: objects.map(\.category),
                             storageRun: storage, mirrorRun: mirrors, offBedroom: offBedroom, section: section,
                             shortSide: box == nil ? 9 : max(0, min(w, d)))
    }

    /// A toilet, bath, basin, kitchen or laundry fitting, or a bed: not a robe.
    public var hasFittings: Bool {
        !Set(categories).isDisjoint(with: ["toilet", "bathtub", "sink", "washerDryer", "stove", "oven", "refrigerator", "dishwasher", "bed"])
    }
}

/// The walk-in robe rule: a small room whose walls are mostly robe (storage, or mirrored sliding doors
/// the scanner reads as glass), opening off a bedroom, is a walk-in robe. Never a balcony, and never a
/// closet drawn as outdoors. Mirrored sliding doors on a wall are a robe, not a window or a wall of glass.
public enum RobeRules {
    /// A walk-in robe is smaller than this (m²).
    public static let smallRoom = 6.0
    /// Smaller than this is a cupboard, not a room you walk into.
    public static let walkInMinimum = 1.2

    /// How much of the room's walls are lined with robe (storage or mirrored doors), 0 to 1.
    public static func linedShare(_ f: LiveRoomFacts) -> Double {
        guard f.perimeter > 0 else { return 0 }
        return min(1, (f.storageRun + (f.lowWalls ? 0 : f.mirrorRun)) / f.perimeter)
    }

    /// True when the room is a walk-in robe.
    public static func isWalkInRobe(_ f: LiveRoomFacts) -> Bool {
        guard f.area >= walkInMinimum, f.area < smallRoom, f.shortSide >= 0.95, !f.hasFittings else { return false }
        if f.section == "bathroom" || f.section == "kitchen" { return false }
        // Glass alone in a room edged by a balustrade is a balcony's door, not mirrored robe doors.
        let mirrors = f.lowWalls ? 0 : f.mirrorRun
        let lined = f.storageRun + mirrors
        // Glass alone could as well be a door out to a balcony: only when most of the walls are glass,
        // off a bedroom, and not edged by a balustrade. Otherwise the user is asked.
        guard f.storageRun > 0 else { return f.offBedroom && linedShare(f) >= 0.4 }
        // Off a bedroom, a metre of robe is enough; on its own, most of its walls must be robe.
        if f.offBedroom && lined >= 1.0 { return true }
        return linedShare(f) >= 0.4
    }

    /// The kind a small room should have, given the kind it was going to get. A walk-in robe stays one
    /// whatever else would have named it (a balcony, a cupboard, an unnamed room).
    public static func kind(for f: LiveRoomFacts, proposed: RoomKind) -> RoomKind {
        guard [.other, .storage, .balcony, .wir, .hallway, .deck, .patio].contains(proposed) else { return proposed }
        if isWalkInRobe(f) { return .wir }
        // Off a bedroom with any robe in it: never outdoors.
        if proposed.isExternal, f.offBedroom, f.storageRun > 0, f.area < smallRoom, !f.hasFittings { return .wir }
        return proposed
    }

    /// Full-height glass on a wall between two indoor rooms, one a bedroom or robe: mirrored sliding robe
    /// doors, not a window or a wall of glass. `sides` are the rooms either side of its wall.
    public static func isMirroredRobeDoor(sill: Double, height: Double, width: Double, sides: [RoomKind], sideAreas: [Double]) -> Bool {
        guard sill <= 0.3, height >= 1.8, width >= 0.8, width <= 4.5 else { return false }
        guard sides.count == 2, !sides.contains(where: \.isExternal) else { return false }
        if sides.contains(.wir) { return true }
        // A bedroom and a small cupboard space behind the glass: the robe itself.
        guard sides.contains(.bedroom), sides.contains(.storage) else { return false }
        return zip(sides, sideAreas).contains { pair in pair.0 == .storage && pair.1 < smallRoom }
    }
}

/// Names, choices and the plan symbols for live labels.
public enum LiveLabels {
    public static let notThere = "Not there"
    public static let somethingElse = "Something else"
    /// The most labels on screen at once, and how far away a thing may be to get one (metres): 5 m, so
    /// the far side of an ordinary living room is named too.
    public static let most = 8
    public static let reach = 5.0

    public static let storageChoices = ["Robe", "Walk-in robe", "Linen", "Pantry", "Cupboard", "Mirror wardrobe", notThere]
    public static let openingChoices = ["Door", "Glass door", "Sliding door", "Sliding glass door", "Window", "Opening", "Glass wall",
                                        "Mirror wardrobe", notThere]
    public static let roomChoices = ["Bedroom", "Walk-in robe", "Ensuite", "Bathroom", "WC", "Kitchen", "Living", "Dining",
                                     "Laundry", "Study", "Hall", "Balcony", "Sunroom", "Storage"]

    /// RoomPlan's word in plain English.
    public static func title(_ category: String) -> String {
        switch category {
        case "storage": return "Cupboard"
        case "refrigerator": return "Fridge"
        case "stove": return "Cooktop"
        case "bed": return "Bed"
        case "sink": return "Basin"
        case "washerDryer": return "Washer"
        case "toilet": return "Toilet"
        case "bathtub": return "Bath"
        case "oven": return "Oven"
        case "dishwasher": return "Dishwasher"
        case "table": return "Table"
        case "sofa": return "Sofa"
        case "chair": return "Chair"
        case "fireplace": return "Fireplace"
        case "television": return "TV"
        case "stairs": return "Stairs"
        case "door": return "Door"
        case "window": return "Window"
        case "opening": return "Opening"
        case ScanCorrection.added: return "Something"
        case "bedroom": return "Bedroom"
        case "bathroom": return "Bathroom"
        case "kitchen": return "Kitchen"
        case "livingRoom": return "Living"
        case "diningRoom": return "Dining"
        case "laundryRoom": return "Laundry"
        default: return category.isEmpty ? "Something" : category.prefix(1).uppercased() + category.dropFirst()
        }
    }

    /// The menu for a tapped label: the likely kinds for that thing, then "Not there". The UI adds "Type it…".
    public static func choices(for thing: LiveThing) -> [String] {
        switch thing.kind {
        case .room: return roomChoices
        case .door, .window, .opening: return openingChoices
        case .wall: return TapName.surfaceChoices
        case .object:
            if thing.category == "storage" { return storageChoices }
            if thing.category == ScanCorrection.added {
                return LiveLabelAI.vocabulary.filter { !LiveLabelAI.surfaceNames.contains($0) } + [notThere]
            }
            var out = [title(thing.category)]
            switch thing.category {
            case "bed", "sofa", "chair", "table": out += ["Bed", "Lounge", "Dining table", "Coffee table", "Desk", "Armchair"]
            case "sink", "toilet", "bathtub": out += ["Basin", "Toilet", "Bath", "Shower"]
            case "stove", "oven", "refrigerator", "dishwasher", "washerDryer": out += ["Cooktop", "Oven", "Fridge", "Dishwasher", "Washer", "Pantry", "Cupboard"]
            case "stairs": out += ["Shelves", "Steps", "Cupboard"]
            default: out += ["Cupboard", "Robe"]
            }
            var seen = Set<String>()
            return (out + [notThere]).filter { seen.insert($0).inserted }
        }
    }

    /// The chip's words: the user's own answer, else the best guess from where it is ("Robe" in a bedroom,
    /// "Walk-in robe?" in a small robe-lined room), else RoomPlan's word. A guess the scanner isn't sure of ends in "?".
    public static func chipText(_ thing: LiveThing, room: LiveRoomFacts?, corrected: String?, climbed: Bool? = nil) -> String {
        if let said = corrected, !said.isEmpty { return said }
        // "Stairs" on shelves in a pantry or cupboard, or shallow and tall anywhere, with the phone still on its
        // floor: shelves.
        if thing.kind == .object, thing.category == "stairs", climbed == false,
           StairShelves.isShelving(width: thing.width, depth: thing.depth, roomArea: room?.area, smallKind: false)
            || StairShelves.isTallShelving(width: thing.width, depth: thing.depth, height: thing.height) {
            return "Shelves"
        }
        switch thing.kind {
        case .room:
            return title(thing.category)
        case .wall:
            return "Wall"
        case .door:
            return thing.width >= 1.4 ? "Double door" : "Door"
        case .window, .opening:
            if thing.isTallGlass, let r = room, r.categories.contains("bed") || RobeRules.isWalkInRobe(r) {
                return "Mirror robe?"
            }
            if thing.kind == .opening { return "Opening" }
            return thing.isTallGlass ? "Glass door?" : "Window"
        case .object:
            var word = title(thing.category)
            if thing.category == "storage" {
                if let r = room, RobeRules.isWalkInRobe(r) {
                    word = "Walk-in robe"
                } else if let r = room, r.area > 0, r.area < RobeRules.smallRoom, !r.hasFittings {
                    return "Walk-in robe?"
                } else if thing.height >= 1.8, room?.categories.contains("bed") == true {
                    word = "Robe"
                }
            }
            return thing.confidence == 0 ? word + "?" : word
        }
    }

    /// Which things get a label: in front of the camera, within `reach`, nearest first, at most `most`.
    /// The thing being asked about always keeps its label. `eye` and `forward` are from above.
    public static func pick(_ things: [LiveThing], eye: Point2, forward: Point2, asking: UUID? = nil,
                            reach: Double = LiveLabels.reach, most: Int = LiveLabels.most) -> [LiveThing] {
        let ahead = forward.length > 1e-6 ? forward.normalized : Point2(0, -1)
        let seen = things.compactMap { t -> (LiveThing, Double)? in
            let d = t.spot - eye
            let dist = d.length
            guard dist <= reach else { return nil }
            // Behind the phone (more than a little to the side) is not shown.
            if dist > 0.3, d.dot(ahead) / dist < 0.2 { return nil }
            return (t, dist)
        }
        let sorted = seen.sorted { a, b in
            if (a.0.id == asking) != (b.0.id == asking) { return a.0.id == asking }
            return a.1 < b.1
        }
        return Array(sorted.prefix(max(0, most)).map(\.0))
    }

    /// The plan symbol a label means for an object, or nil when it is to be drawn as a labelled box.
    public static func symbol(forLabel label: String) -> String? {
        switch MarkCatalog.tidy(label) {
        case "robe", "walk in robe", "mirror wardrobe", "mirror robe", "wardrobe", "wir", "bir", "built in robe": return "robe.builtin"
        case "linen", "linen cupboard": return "linen.builtin"
        case "pantry", "shelves", "shelf", "shelving": return "pantry.builtin"
        case "kitchen cupboards", "kitchen joinery", "joinery", "kitchen cabinets": return "joinery.builtin"
        case "cupboard", "cupboards", "storage", "cabinet": return "cabinet.fill"
        case "lounge", "sofa", "couch": return "sofa.fill"
        case "armchair": return "chair.fill"
        case "dining table", "coffee table", "desk": return "table.furniture.fill"
        case "tv", "television": return "tv.fill"
        case "rangehood", "range hood": return nil
        case "store", "storeroom": return "store.builtin"
        default: break
        }
        if case .fixture(let symbol, _, _) = MarkCatalog.item(for: label) { return symbol }
        return nil
    }

    /// RoomPlan's word for what a label names, so a room is named from what the user said is in it.
    public static func category(forLabel label: String) -> String? {
        let t = MarkCatalog.tidy(label)
        let table: [(String, [String])] = [
            ("storage", ["robe", "walk in robe", "built in robe", "kitchen cupboards", "kitchen joinery", "joinery", "linen", "pantry", "cupboard", "cupboards", "mirror wardrobe", "mirror robe", "wardrobe",
                         "storage", "store", "shelves", "shelf", "shelving"]),
            ("bed", ["bed"]), ("sofa", ["sofa", "couch", "lounge"]), ("table", ["table", "dining table", "coffee table", "desk"]),
            ("chair", ["chair", "armchair"]),
            ("toilet", ["toilet", "wc"]), ("bathtub", ["bath", "bathtub"]), ("sink", ["basin", "sink", "vanity"]),
            ("stove", ["cooktop", "stove"]), ("oven", ["oven"]), ("refrigerator", ["fridge", "refrigerator"]),
            ("dishwasher", ["dishwasher"]), ("washerDryer", ["washer", "dryer", "washing machine"]),
            ("fireplace", ["fireplace"]), ("television", ["tv", "television"]), ("stairs", ["stairs", "steps"]),
        ]
        for (category, words) in table where words.contains(t) { return category }
        return nil
    }

    /// What a typed or picked room name means: a kind the plan knows, and the name to print when it isn't
    /// just that kind's own ("Sunroom" is a room named Sunroom; "Walk-in robe" is the walk-in robe kind).
    public static func roomPick(_ label: String) -> (kind: RoomKind, name: String) {
        let text = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = MarkCatalog.tidy(text)
        let kinds: [(RoomKind, [String])] = [
            (.wir, ["walk in robe", "walk in wardrobe", "wir", "walkin robe", "walk in closet", "dressing room"]),
            (.ensuite, ["ensuite", "en suite"]),
            (.bathroom, ["bathroom", "bath"]),
            (.wc, ["wc", "toilet", "powder room"]),
            (.bedroom, ["bedroom", "bed"]),
            (.kitchen, ["kitchen"]), (.living, ["living", "lounge", "living room"]), (.dining, ["dining", "dining room"]),
            (.family, ["family", "family room"]), (.laundry, ["laundry"]), (.study, ["study", "office"]),
            (.hallway, ["hall", "hallway", "passage"]), (.entry, ["entry", "foyer"]), (.stairs, ["stairs"]),
            (.storage, ["storage", "cupboard"]), (.garage, ["garage"]), (.balcony, ["balcony"]),
            (.deck, ["deck"]), (.patio, ["patio"]), (.alfresco, ["alfresco"]),
        ]
        for (kind, words) in kinds where words.contains(t) { return (kind, "") }
        let named: [(RoomKind, [String])] = [
            (.storage, ["pantry", "linen", "store", "storeroom", "cellar"]),
            (.living, ["sunroom", "rumpus", "media", "theatre", "games room"]),
        ]
        for (kind, words) in named where words.contains(t) { return (kind, text) }
        return (.other, text)
    }

    /// True when a label names a room ("Ensuite", "Walk-in robe", "Sunroom") rather than a thing in one.
    public static func namesRoom(_ label: String) -> Bool {
        let t = MarkCatalog.tidy(label)
        if t == "robe" || t == "cupboard" || t == "storage" || t == "linen" || t == "pantry" { return false }
        if roomPick(label).kind != .other { return true }
        return roomChoices.contains { MarkCatalog.tidy($0) == t }
    }

    /// What a hold-to-label means, so it is applied the same way as tapping a chip: a room name names the
    /// room, a label on top of something the scanner sees corrects that thing, anything else is a mark.
    public enum MarkMeaning: Equatable, Sendable {
        case room(String)
        case thing(LiveThing)
        case mark
    }

    public static func meaning(ofMark label: String, at p: Point2, things: [LiveThing]) -> MarkMeaning {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return .mark }
        // "Not accessed" from the + menu: the room behind the nearest door (NotAccessed), never a thing.
        if NotAccessed.means(name) { return .room(NotAccessed.label) }
        // A thing the scanner sees right there, and a word that is one of that thing's kinds.
        let near = things.filter { $0.kind != .room }.compactMap { t -> (LiveThing, Double)? in
            let d = t.spot.distance(to: p)
            let reach = max(0.6, max(t.width, t.depth) / 2 + 0.2)
            return d <= reach ? (t, d) : nil
        }.sorted { $0.1 < $1.1 }
        if let hit = near.first {
            let fits = choices(for: hit.0).contains { MarkCatalog.tidy($0) == MarkCatalog.tidy(name) }
            if fits || category(forLabel: name) != nil { return .thing(hit.0) }
        }
        if namesRoom(name) { return .room(name) }
        return .mark
    }
}

/// One question asked during the scan: "What's this? Walk-in robe · Cupboard · Something else".
public struct LiveQuestion: Equatable, Sendable, Identifiable {
    public var id: String
    public var thing: LiveThing
    public var text: String
    /// The answers, best first. The card adds "Not sure".
    public var choices: [String]
    /// For glass: a spot just past it, named by the answer (a balcony, a sunroom).
    public var beyond: Point2?

    public init(id: String, thing: LiveThing, text: String, choices: [String], beyond: Point2? = nil) {
        self.id = id
        self.thing = thing
        self.text = text
        self.choices = choices
        self.beyond = beyond
    }

    /// A question about glass: a card in the middle of the screen that must be answered.
    public var isGlass: Bool { id.hasPrefix(LiveGlass.idPrefix) }
    /// A question about joinery (a cupboard, robe, pantry or shelves).
    public var isJoinery: Bool { !isGlass && thing.kind == .object && thing.category == "storage" }

    /// "Something else…" on the card, with a name typed ("Folding door"): the label it gives the thing, the same
    /// as tapping the thing and typing that name. Nil when it changes nothing (empty, "Not sure", or "Wall" on a wall).
    public func typedLabel(_ words: String) -> String? {
        guard case .label(let label) = TapName.stored(words, for: .thing(thing)) else { return nil }
        return label
    }
}

/// Glass the scanner sees (a window that reaches the floor, a very wide window, a very wide door) can
/// be a glass wall, a sliding or swing glass door, a window or a balustrade, and the plan is drawn very
/// differently for each. The user is asked, once for each piece of glass, with big choices; the answer
/// goes into the plan as the user's own label, as "Mark glass" and a tapped label do.
public enum LiveGlass {
    public static let idPrefix = "glass-"
    public static let notSure = "Not sure"
    /// The choices on the card, in order. "Not sure" is shown apart.
    public static let choices = ["Glass wall", "Sliding door", "Swing door", TapName.biFold, "Window", "Balustrade"]
    /// A window at least this wide is asked about even when it doesn't reach the floor.
    public static let wideWindow = 2.0
    /// A door at least this wide is asked about (a sliding glass door, or glass beside a door).
    public static let wideDoor = 1.6

    /// Whether the scanner sees glass that needs naming: full-height glass, a very wide window or door.
    public static func isGlass(_ thing: LiveThing) -> Bool {
        switch thing.kind {
        case .window: return thing.isTallGlass || thing.width >= wideWindow
        case .door: return thing.width >= wideDoor
        default: return false
        }
    }

    /// The question about a piece of glass. Nil when it isn't glass that needs naming.
    public static func question(for thing: LiveThing, eye: Point2?) -> LiveQuestion? {
        guard isGlass(thing) else { return nil }
        return LiveQuestion(id: idPrefix + thing.id.uuidString, thing: thing, text: "What is this glass?",
                            choices: choices, beyond: LiveAmbiguity.past(thing, eye: eye))
    }

    /// The label the plan takes for an answer ("Sliding door" is a sliding glass door). Nil for "Not
    /// sure" or anything else: then nothing on the plan changes.
    public static func label(forAnswer answer: String) -> String? {
        switch MarkCatalog.tidy(answer) {
        case "glass wall": return "Glass wall"
        case "sliding door": return "Sliding glass door"
        case "swing door": return "Glass swing door"
        case "window": return "Window"
        case "balustrade": return "Balustrade"
        default: return TapName.isFolding(answer) ? TapName.biFold : nil
        }
    }
}

/// Helpers for the questions asked while scanning. Which things are asked about is `LiveAutoAsk`'s fixed rule.
public enum LiveAmbiguity {
    /// True when a name means a different thing from RoomPlan's word ("Lounge" for a bed; not "Vanity" for a basin).
    public static func disagrees(_ name: String, with category: String) -> Bool {
        if MarkCatalog.tidy(name) == MarkCatalog.tidy(LiveLabels.title(category)) { return false }
        if MarkCatalog.tidy(name) == MarkCatalog.tidy(LiveLabelAI.canonical(LiveLabels.title(category)) ?? "") { return false }
        return LiveLabels.category(forLabel: name) != category
    }

    /// A spot a metre past a surface, on the side away from the phone.
    public static func past(_ thing: LiveThing, eye: Point2?, by distance: Double = 1.0) -> Point2? {
        guard let eye else { return nil }
        let normal = thing.along.perpendicular
        let side = (thing.spot - eye).dot(normal) >= 0 ? 1.0 : -1.0
        return thing.spot + normal * (side * distance)
    }
}

/// Keeps the live questions few and far between: one at a time, 15 s apart, ten in a whole scan (glass apart),
/// never the same thing twice, never about something already answered or corrected.
public struct LiveQuestionPlanner: Equatable, Sendable {
    public static let gap = 15.0
    public static let most = 10
    public private(set) var asked: [LiveQuestion] = []
    public private(set) var lastAskedAt: Double?
    /// Things answered or corrected: never asked about.
    public var settled: Set<UUID> = []

    public init() {}

    /// The next question (not glass) to ask now, if any: the first in the list not asked, answered or
    /// corrected yet. Marks it asked.
    public mutating func next(_ candidates: [LiveQuestion], now: Double) -> LiveQuestion? {
        guard asked.count < Self.most else { return nil }
        if let last = lastAskedAt, now - last < Self.gap { return nil }
        let done = Set(asked.map(\.thing.id))
        guard let pick = candidates.first(where: { !$0.isGlass && !settled.contains($0.thing.id) && !done.contains($0.thing.id) }) else { return nil }
        asked.append(pick)
        lastAskedAt = now
        return pick
    }

    /// Questions asked and never answered: shown once more in the review.
    public var unanswered: [LiveQuestion] { (asked + glassAsked).filter { !settled.contains($0.thing.id) } }

    // Glass: a question for every piece of glass, apart from the ten above,
    // but at most one every 10 s.
    public static let glassGap = 10.0
    public private(set) var glassAsked: [LiveQuestion] = []
    public private(set) var lastGlassAt: Double?

    /// The next glass question to ask now, if any: the first glass not asked about, answered or
    /// corrected yet. Marks it asked.
    public mutating func nextGlass(_ candidates: [LiveQuestion], now: Double) -> LiveQuestion? {
        if let last = lastGlassAt, now - last < Self.glassGap { return nil }
        let done = Set(glassAsked.map(\.thing.id))
        guard let pick = candidates.first(where: { $0.isGlass && !settled.contains($0.thing.id) && !done.contains($0.thing.id) }) else { return nil }
        glassAsked.append(pick)
        lastGlassAt = now
        return pick
    }
}

/// 8 Asimus Cct (single storey): RoomPlan called the pantry's shelves STAIRS, and the floor tracker logged
/// "stairs" for 4 s before it was back on the same floor. Shelves read as stairs are shallow (under 0.7 m deep)
/// or shorter than a flight (under 1.8 m), stand in or across the doorway of a small room (under 4 m², or a
/// cupboard, pantry, robe or laundry), and the walk never changed floor. All three, and they are shelves.
/// 1178 Forest Rd: shelving in a butler's pantry, kitchen and garage came out as six sets of stairs. A box under
/// 0.7 m deep and 1 m or more tall is shelves in any room, unless the walk went up or down there.
public enum StairShelves {
    public static let shallow = 0.7
    public static let shortRun = 1.8
    public static let smallRoom = 4.0
    /// A stair event that comes back to the same floor within this many seconds is not a change of floor.
    public static let returnWithin = 10.0

    /// Shelving is tall: a box this high (metres) or more that is also shallow is shelves, not a step or two.
    public static let tallBox = 1.0
    /// The scan category a "stairs" box gets once it is known to be shelving (PlanBuilder.markTallShelves).
    public static let shelvesCategory = "stairShelves"

    /// Shallow and tall: under 0.7 m deep (no flight is that narrow) and 1 m or more high (one to three steps
    /// between split levels are low). Shelves in any room, a butler's pantry, a kitchen, a garage or a study.
    /// `height` nil or 0: not known, so never (the small-room rule still applies).
    public static func isTallShelving(width: Double, depth: Double, height: Double?) -> Bool {
        guard let h = height, h > 0, width > 0, depth > 0 else { return false }
        return min(width, depth) < shallow && h >= tallBox
    }

    /// Shallow or short: a footprint no whole flight has.
    public static func shelfFootprint(width: Double, depth: Double) -> Bool {
        min(width, depth) < shallow || max(width, depth) < shortRun
    }

    /// True when "stairs" of this size in this room are shelves (the caller knows the floor never changed).
    /// `roomArea` nil: the room is not known, so never shelves. `smallKind`: a cupboard, pantry, robe or laundry.
    public static func isShelving(width: Double, depth: Double, roomArea: Double?, smallKind: Bool) -> Bool {
        guard shelfFootprint(width: width, depth: depth), let area = roomArea, area > 0 else { return false }
        return area < smallRoom || smallKind
    }

    /// Genuinely unsure, so worth one question: a shelf's footprint in a room a little over the small-room size
    /// (4 to 8 m²). A whole flight's footprint, or a big room, is stairs; a small room is shelves (no question).
    public static func mightBeShelving(width: Double, depth: Double, roomArea: Double?) -> Bool {
        guard shelfFootprint(width: width, depth: depth), let area = roomArea else { return false }
        return area >= smallRoom && area < smallRoom * 2
    }

    /// Whether the walk really went to another floor, from the floor tracker's events ("202s stairs from
    /// Ground floor", "206s on Ground floor", "310s new level First floor at 2.9 m"). A stair event back on the
    /// floor it left within 10 s does not count; a new level, another floor, or stairs never come back from do.
    public static func changedLevel(_ events: [String]) -> Bool {
        var start: String?
        var left: (at: Double, from: String)?
        for e in events {
            let parts = e.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2, parts[0].hasSuffix("s"), let t = Double(parts[0].dropLast()) else { continue }
            let text = parts[1]
            if text.hasPrefix("new level ") { return true }
            if text.hasPrefix("stairs from ") {
                let floor = String(text.dropFirst("stairs from ".count))
                if start == nil { start = floor }
                if floor != start { return true }
                if left == nil { left = (t, floor) }
            } else if text.hasPrefix("on ") {
                let floor = String(text.dropFirst("on ".count))
                if start == nil { start = floor }
                if floor != start { return true }
                if let l = left {
                    if t < l.at || t - l.at > returnWithin { return true }
                    left = nil
                }
            }
        }
        return left != nil
    }
}
