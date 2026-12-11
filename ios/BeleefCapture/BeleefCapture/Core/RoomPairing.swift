import Foundation

// Matching an outgoing (or later) report's rooms with an earlier report's when names changed: Bed 3
// became a Study. The surest signs go first: the user's own pick, the same room carried over, the same
// room of the same scanned plan, the same area key or name. Rooms still unmatched are paired by how
// alike they are: where they sit on the plan, their size, their place in the property's order, the
// fixtures their rows name and what the AI wrote about them. A pair that is only a best guess is
// listed as unsure, so the report can ask "Compare with: [Bed 3 ▾]" and the user picks in one tap.
// Pure Foundation, tested with `swift test`.

/// What is known about one room for matching it with a room of another report.
public struct RoomTraits: Equatable, Sendable {
    public var id: UUID
    public var name: String
    /// Place on the report (0 is the first room) and how many rooms the report has.
    public var order: Int
    public var count: Int
    public var areaKey: String
    /// The scanned plan's room this report room was made from.
    public var planRoom: String?
    /// Floor area in square metres, when the report came from a scan.
    public var size: Double?
    /// Where it sits on the plan, x and y in metres.
    public var centre: [Double]?
    /// Keys of the rows that name a fixture ("wardrobe", "toilet", "vanity"), not walls and floors.
    public var fixtures: Set<String>
    /// The telling words of what was written about the room ("desk", "built-in", "robe").
    public var words: Set<String>

    public init(id: UUID, name: String, order: Int, count: Int, areaKey: String, planRoom: String? = nil, size: Double? = nil,
                centre: [Double]? = nil, fixtures: Set<String> = [], words: Set<String> = []) {
        self.id = id
        self.name = name
        self.order = order
        self.count = count
        self.areaKey = areaKey
        self.planRoom = planRoom
        self.size = size
        self.centre = centre
        self.fixtures = fixtures
        self.words = words
    }
}

/// How a pair was made, surest first.
public enum PairBasis: String, Codable, Sendable {
    case picked, sameRoom, planRoom, name, likeness
}

/// The rooms of a later report paired with an earlier report's.
public struct RoomPairing: Equatable, Sendable {
    /// Later room id → earlier room id.
    public var pairs: [UUID: UUID] = [:]
    public var basis: [UUID: PairBasis] = [:]
    /// Later rooms whose pair (or lack of one) is a guess: the earlier rooms it could be, best first.
    public var unsure: [UUID: [UUID]] = [:]

    public init() {}
}

public enum RoomPairer {
    /// Rows that every room has: they say nothing about which room it is.
    static let plainRows = ["wall", "floor", "ceiling", "door", "window", "light", "blind", "skirting", "other", "power",
                            "picture", "curtain", "switch"]

    /// True for a row key that names a fixture ("robes", "toilet"), not a part every room has.
    public static func isFixture(_ key: String) -> Bool {
        let k = key.lowercased()
        return !k.isEmpty && !plainRows.contains { k.hasPrefix($0) }
    }
    /// Rooms with plumbing: never the same room as one of another kind.
    static let wet: Set<String> = ["bathroom", "ensuite", "toilet", "laundry", "kitchen"]
    /// Words in a comment that say nothing about which room it is.
    static let commonWords: Set<String> = [
        "the", "and", "with", "are", "was", "were", "has", "have", "for", "from", "that", "this", "there", "their", "its", "into",
        "clean", "intact", "good", "condition", "order", "visible", "damage", "damaged", "marks", "minor", "some", "general",
        "appears", "appear", "seen", "white", "painted", "paint", "wall", "walls", "floor", "floors", "ceiling", "door", "doors",
        "window", "windows", "light", "lights", "room", "area", "side", "near", "left", "right", "front", "back", "fitted", "fittings",
        "working", "dust", "dusty", "stain", "stains", "scuff", "scuffs", "scratch", "scratches", "carpet", "tiles", "frame", "frames",
        "power", "point", "points", "switch", "switches", "skirting", "boards", "blind", "blinds", "not", "all", "one", "two",
    ]

    /// The telling words of some text: four letters or more, not ones every room's comments use.
    public static func tellingWords(_ text: String) -> Set<String> {
        Set(RoomMatcher.words(text).filter { $0.count >= 4 && !commonWords.contains($0) && !$0.allSatisfy(\.isNumber) })
    }

    static func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
        let union = a.union(b).count
        return union == 0 ? 0 : Double(a.intersection(b).count) / Double(union)
    }

    /// Metres between two plan centres, when both are known.
    static func distance(_ a: RoomTraits, _ b: RoomTraits) -> Double? {
        guard let p = a.centre, let q = b.centre, p.count == 2, q.count == 2 else { return nil }
        return ((p[0] - q[0]) * (p[0] - q[0]) + (p[1] - q[1]) * (p[1] - q[1])).squareRoot()
    }

    /// Farther apart than this on the plan, two rooms are never the same room.
    public static let tooFar = 3.0

    /// How alike two rooms are, about 0 (nothing alike) to 1. Nil when they can't be the same room:
    /// far apart on the plan, or one has plumbing and the other is another kind of room.
    public static func likeness(_ a: RoomTraits, _ b: RoomTraits) -> Double? {
        let fa = RoomMatcher.family(of: a.name), fb = RoomMatcher.family(of: b.name)
        if fa != fb, wet.contains(fa ?? "") || wet.contains(fb ?? "") { return nil }
        var score = 0.0
        if let d = distance(a, b) {
            if d > tooFar { return nil }
            score += 0.45 * max(0, 1 - d / 1.5)
        }
        if let sa = a.size, let sb = b.size, sa > 0, sb > 0 {
            let ratio = min(sa, sb) / max(sa, sb)
            score += ratio >= 0.75 ? 0.2 * ratio : (ratio < 0.5 ? -0.15 : 0)
        }
        if a.count > 1, b.count > 1 {
            let pa = Double(a.order) / Double(a.count - 1), pb = Double(b.order) / Double(b.count - 1)
            score += 0.15 * max(0, 1 - 4 * abs(pa - pb))
        }
        score += 0.2 * jaccard(a.fixtures, b.fixtures)
        score += 0.15 * jaccard(a.words, b.words)
        if let fa, fa == fb { score += 0.15 }
        return score
    }

    /// A guess at or above this is a pair; below it, the rooms are left unpaired.
    public static let pairAt = 0.25
    /// A guess is sure when it is at least this good and clearly better than the next best.
    public static let sureAt = 0.45
    public static let sureMargin = 0.15

    /// Pairs `later`'s rooms with `earlier`'s. `samePlan`: both reports were made from the same scanned
    /// plan, so its room ids can be trusted. `picks`: what the user chose (later id → earlier id), and
    /// `noPair`: later rooms the user said are new.
    public static func pair(_ later: [RoomTraits], with earlier: [RoomTraits], samePlan: Bool,
                            picks: [UUID: UUID] = [:], noPair: Set<UUID> = []) -> RoomPairing {
        var out = RoomPairing()
        var taken = Set<UUID>()
        func link(_ a: UUID, _ b: UUID, _ how: PairBasis) {
            out.pairs[a] = b
            out.basis[a] = how
            taken.insert(b)
        }
        let earlierIDs = Set(earlier.map(\.id))
        for room in later where !noPair.contains(room.id) {
            if let pick = picks[room.id], earlierIDs.contains(pick), !taken.contains(pick) { link(room.id, pick, .picked) }
        }
        func open(_ r: RoomTraits) -> Bool { out.pairs[r.id] == nil && !noPair.contains(r.id) }
        func free(_ r: RoomTraits) -> Bool { !taken.contains(r.id) }
        // Two plan rooms that are known to differ are never paired by name.
        func planDiffers(_ a: RoomTraits, _ b: RoomTraits) -> Bool {
            guard samePlan, let p = a.planRoom, let q = b.planRoom else { return false }
            return p != q
        }
        func farApart(_ a: RoomTraits, _ b: RoomTraits) -> Bool { (distance(a, b) ?? 0) > tooFar }
        // The same room carried over from the earlier report (an outgoing report made from the ingoing one).
        for room in later where open(room) {
            if let same = earlier.first(where: { $0.id == room.id && free($0) }), !farApart(room, same), !planDiffers(room, same) {
                link(room.id, same.id, .sameRoom)
            }
        }
        if samePlan {
            for room in later where open(room) {
                guard let p = room.planRoom, let same = earlier.first(where: { $0.planRoom == p && free($0) }) else { continue }
                link(room.id, same.id, .planRoom)
            }
        }
        for room in later where open(room) {
            if let same = earlier.first(where: { free($0) && $0.areaKey == room.areaKey && !planDiffers(room, $0) && !farApart(room, $0) }) {
                link(room.id, same.id, .name)
            }
        }
        for room in later where open(room) {
            let key = ConditionReport.normalise(room.name)
            if let same = earlier.first(where: { free($0) && ConditionReport.normalise($0.name) == key && !planDiffers(room, $0) && !farApart(room, $0) }) {
                link(room.id, same.id, .name)
            }
        }
        // What is left is paired by likeness, best first.
        var scores: [(a: UUID, b: UUID, s: Double)] = []
        var byLater: [UUID: [(UUID, Double)]] = [:]
        var byEarlier: [UUID: [Double]] = [:]
        for room in later where open(room) {
            for other in earlier where free(other) && !planDiffers(room, other) {
                guard let s = likeness(room, other) else { continue }
                scores.append((room.id, other.id, s))
                byLater[room.id, default: []].append((other.id, s))
                byEarlier[other.id, default: []].append(s)
            }
        }
        for c in scores.sorted(by: { $0.s > $1.s }) where c.s >= pairAt && out.pairs[c.a] == nil && !taken.contains(c.b) {
            link(c.a, c.b, .likeness)
            let rivals = (byLater[c.a] ?? []).filter { $0.0 != c.b }.map(\.1) + (byEarlier[c.b] ?? []).filter { $0 != c.s }
            let sure = c.s >= sureAt && (rivals.max() ?? 0) <= c.s - sureMargin
            if !sure { out.unsure[c.a] = ranked(byLater[c.a] ?? []) }
        }
        // A room left without a pair while earlier rooms are also left: the user may know which it was.
        let leftEarlier = earlier.filter { !taken.contains($0.id) }
        for room in later where open(room) && !leftEarlier.isEmpty {
            let mine = ranked(byLater[room.id] ?? [])
            out.unsure[room.id] = mine + leftEarlier.map(\.id).filter { !mine.contains($0) }
        }
        // A guess the user would want to check also lists the rooms still unpaired.
        for (id, list) in out.unsure {
            let extra = leftEarlier.map(\.id).filter { !list.contains($0) }
            out.unsure[id] = list + extra
        }
        return out
    }

    static func ranked(_ list: [(UUID, Double)]) -> [UUID] {
        list.sorted { $0.1 > $1.1 }.map(\.0)
    }
}

extension ConditionReport {
    // MARK: What is kept for matching rooms

    /// The scanned plan this report's rooms were made from.
    public var planHome: String? { edgeData.planHome }

    /// The plan room a report room was made from.
    public func planRoom(of room: ReportRoom) -> String? { edgeData.planRooms?[room.id.uuidString] }

    public func roomSize(_ room: ReportRoom) -> Double? { edgeData.roomSizes?[room.id.uuidString] }

    /// Records which plan room, and how big, a report room was made from.
    public mutating func setPlanRoom(_ room: UUID, plan: UUID, home: UUID, size: Double?) {
        editEdge {
            var rooms = $0.planRooms ?? [:]
            rooms[room.uuidString] = plan.uuidString
            $0.planRooms = rooms
            $0.planHome = home.uuidString
            if let size, size > 0 {
                var sizes = $0.roomSizes ?? [:]
                sizes[room.uuidString] = (size * 10).rounded() / 10
                $0.roomSizes = sizes
            }
        }
    }

    /// "Compare with": the earlier report's room the user picked for this one, or nil for "new room".
    /// Gives the pick, and whether there is one at all.
    public func comparePick(for room: UUID) -> (picked: Bool, with: UUID?) {
        guard let value = edgeData.comparePicks?[room.uuidString] else { return (false, nil) }
        return (true, UUID(uuidString: value))
    }

    /// Records the user's pick. `with` nil: this room is new, compare it with nothing. `clear`: forget the pick.
    public mutating func setComparePick(_ room: UUID, with other: UUID?, clear: Bool = false) {
        editEdge {
            var picks = $0.comparePicks ?? [:]
            if clear { picks[room.uuidString] = nil } else { picks[room.uuidString] = other?.uuidString ?? "" }
            $0.comparePicks = picks.isEmpty ? nil : picks
        }
    }

    /// Every room's traits, for matching with another report's rooms.
    public var roomTraits: [RoomTraits] {
        let keys = areaKeysByRoom
        let list = rooms.filter { !isNotApplicable($0) }
        return list.enumerated().map { n, room in
            let itemKeys = itemKeysByItem(in: room)
            var fixtures = Set<String>()
            for item in room.items {
                let key = itemKeys[item.id] ?? ComparisonKeys.itemKey(item.name)
                if RoomPairer.isFixture(key) { fixtures.insert(key) }
            }
            let said = room.items.flatMap { [$0.start.comment, $0.end.comment] }.joined(separator: " ")
            return RoomTraits(id: room.id, name: room.name, order: n, count: list.count,
                              areaKey: keys[room.id] ?? ComparisonKeys.areaKey(room.name),
                              planRoom: planRoom(of: room), size: roomSize(room),
                              centre: roomCentre(room).map { [$0.x, $0.y] },
                              fixtures: fixtures, words: RoomPairer.tellingWords(said))
        }
    }

    /// This report's rooms paired with an earlier report's: the user's picks first, then the same room,
    /// the same plan room, the same name, and how alike they are.
    public func pairing(with earlier: ConditionReport) -> RoomPairing {
        var picks: [UUID: UUID] = [:]
        var none = Set<UUID>()
        for (key, value) in edgeData.comparePicks ?? [:] {
            guard let id = UUID(uuidString: key) else { continue }
            if let other = UUID(uuidString: value) { picks[id] = other } else { none.insert(id) }
        }
        let same = planHome != nil && planHome == earlier.planHome
        return RoomPairer.pair(roomTraits, with: earlier.roomTraits, samePlan: same, picks: picks, noPair: none)
    }
}
