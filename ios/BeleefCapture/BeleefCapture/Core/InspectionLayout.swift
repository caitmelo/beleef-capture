import Foundation

// The property's layout, set before filming: how many bedrooms, bathrooms, ensuites and toilets,
// and which other areas the home has. The report's areas and rows are built from it with the
// reference report's names ("Bedroom", "Bedroom 2", "Floor/Tiles") and with a stable key for every
// area ("bedroom-2") and row ("walls"), so an ingoing report and every later periodic or outgoing
// one for the same property line up area by area and row by row. Pure Foundation, tested with
// `swift test`.

/// A kind of area on the report. The order of the cases is the order areas are listed in.
public enum AreaType: String, Codable, CaseIterable, Identifiable, Sendable {
    case entranceHall, lounge, dining, kitchen, bedroom, ensuite, bathroom, toilet, study, laundry, garage, balcony, exterior, other

    public var id: String { rawValue }

    /// The area's name on the report, as the reference report has it. The second one is "Bedroom 2".
    public var baseName: String {
        switch self {
        case .entranceHall: return "Entrance Hall"
        case .lounge: return "Lounge Room"
        case .dining: return "Dining Room"
        case .kitchen: return "Kitchen"
        case .bedroom: return "Bedroom"
        case .ensuite: return "Ensuite"
        case .bathroom: return "Bathroom"
        case .toilet: return "Toilet"
        case .study: return "Study"
        case .laundry: return "Laundry"
        case .garage: return "Garage"
        case .balcony: return "Balcony"
        case .exterior: return "Exterior"
        case .other: return "Other"
        }
    }

    /// What the layout screen calls it, plural where it counts.
    public var setupTitle: String {
        switch self {
        case .entranceHall: return "Entrance hall"
        case .lounge: return "Living / lounge"
        case .dining: return "Dining"
        case .kitchen: return "Kitchen"
        case .bedroom: return "Bedrooms"
        case .ensuite: return "Ensuites"
        case .bathroom: return "Bathrooms"
        case .toilet: return "Separate toilets"
        case .study: return "Study"
        case .laundry: return "Laundry"
        case .garage: return "Garage"
        case .balcony: return "Balcony"
        case .exterior: return "Exterior"
        case .other: return "Other areas"
        }
    }

    /// Bedrooms, bathrooms, ensuites and toilets are counted with plus and minus; the rest are
    /// usually there or not, but can still be counted (two living areas, two garages).
    public var isCounted: Bool { [.bedroom, .bathroom, .ensuite, .toilet].contains(self) }

    /// The rows of an area of this kind, in the reference report's order and words.
    public var items: [LayoutItem] { ReferenceAreas.items(for: self) }

    /// The kind of area a name means ("Bedroom 3", "Formal living", "WC"), or nil.
    public static func of(name: String) -> AreaType? {
        let lower = name.lowercased()
        if lower.contains("balcony") { return .balcony }
        switch RoomMatcher.family(of: name) {
        case "entrance": return .entranceHall
        case "lounge": return .lounge
        case "dining": return .dining
        case "kitchen": return .kitchen
        case "bedroom": return .bedroom
        case "ensuite": return .ensuite
        case "bathroom": return .bathroom
        case "toilet": return .toilet
        case "study": return .study
        case "laundry": return .laundry
        case "garage": return .garage
        case "outside", "security": return .exterior
        default: return nil
        }
    }
}

/// One row of an area: a stable key that never changes ("walls") and the name printed ("Walls/Tiles").
public struct LayoutItem: Codable, Equatable, Hashable, Sendable {
    public var key: String
    public var name: String
    public init(_ key: String, _ name: String) {
        self.key = key
        self.name = name
    }
}

/// The reference report's area and row lists.
public enum ReferenceAreas {
    static let floor = LayoutItem("floor", "Floor")
    static let floorTiles = LayoutItem("floor", "Floor/Tiles")
    static let walls = LayoutItem("walls", "Walls")
    static let wallsTiles = LayoutItem("walls", "Walls/Tiles")
    static let door = LayoutItem("door", "Door/Doorframe")
    static let power = LayoutItem("powerpoints", "Powerpoints/Fixtures")
    static let windowsFull = LayoutItem("windows", "Windows/Screens/Window Safety Devices")
    static let windows = LayoutItem("windows", "Windows")
    static let blinds = LayoutItem("blinds", "Blinds/Curtains")
    static let lights = LayoutItem("lights", "Lights/Fixtures")
    static let ceiling = LayoutItem("ceiling", "Ceiling")
    static let robes = LayoutItem("robes", "Built-in Robes")
    static let toilet = LayoutItem("toilet", "Toilet/Cistern/Seat")
    static let toiletRoll = LayoutItem("toiletRoll", "Toilet Roll Holder")

    static let wet: [LayoutItem] = [
        ceiling, floorTiles, wallsTiles, door, power,
        LayoutItem("mirror", "Mirror/Cabinet"), LayoutItem("basin", "Taps/Basin"), LayoutItem("vanity", "Cupboard/Drawers"),
        LayoutItem("bath", "Bath"), LayoutItem("shower", "Shower/Screen/Taps"), toilet, toiletRoll,
        LayoutItem("towelRails", "Towel Rails"), windows, lights, LayoutItem("exhaust", "Exhaust Fan/Vents"),
    ]

    public static func items(for type: AreaType) -> [LayoutItem] {
        switch type {
        case .dining: return [floor, walls, power, windowsFull, blinds, lights, ceiling]
        case .bedroom: return [robes, floor, walls, door, power, windowsFull, blinds, lights, ceiling]
        case .bathroom, .ensuite: return wet
        case .toilet: return [ceiling, floorTiles, wallsTiles, door, power, toilet, toiletRoll]
        case .kitchen:
            return [ceiling, lights, windows, LayoutItem("rangehood", "Exhaust Fan/Rangehood"), LayoutItem("oven", "Oven"),
                    LayoutItem("stovetop", "Stovetop/Griller"), LayoutItem("dishwasher", "Dishwasher"), LayoutItem("sink", "Sink/Taps"),
                    LayoutItem("benchtops", "Benchtops/Tiling"), LayoutItem("cupboards", "Cupboards"), power, wallsTiles, floorTiles]
        case .lounge: return [ceiling, lights, blinds, windows, power, door, walls, floor]
        case .laundry:
            return [floorTiles, wallsTiles, LayoutItem("washingMachine", "Washing Machine/Taps"), LayoutItem("tub", "Washing Tub"),
                    door, power, windows, lights, ceiling]
        case .entranceHall: return [floor, walls, door, power, lights, ceiling]
        case .garage:
            return [door, LayoutItem("floor", "Floor/Paving"), LayoutItem("walls", "Walls/Hooks"), LayoutItem("shelving", "Shelving/Cupboards"),
                    LayoutItem("garageDoor", "Garage Main Door"), windows, lights, ceiling]
        case .exterior:
            return [LayoutItem("shed", "Shed"), LayoutItem("letterbox", "Letterbox"), LayoutItem("gateFence", "Gate/Fence"),
                    LayoutItem("driveway", "Driveway"), LayoutItem("frontLawn", "Front Lawn"), LayoutItem("backLawn", "Back Lawn"),
                    LayoutItem("porch", "Front Porch/Verandah"), LayoutItem("clothesLine", "Clothes Line")]
        case .balcony:
            return [floorTiles, LayoutItem("balustrade", "Balustrade/Railing"), door, lights, LayoutItem("ceiling", "Ceiling/Awning")]
        case .study, .other: return [floor, walls, door, power, windowsFull, blinds, lights, ceiling]
        }
    }

    /// The rows for a new area named `name` ("Bedroom 4", "Sunroom"): its kind's rows, or a plain room's.
    public static func items(forName name: String) -> [LayoutItem] {
        items(for: AreaType.of(name: name) ?? .other)
    }

    /// The stable key of a row, from its name: the reference rows' own keys, and a sensible key for
    /// rows of older reports ("walls/picture hooks" is "walls", "floor coverings" is "floor").
    public static func itemKey(forName name: String) -> String {
        let n = ConditionReport.normalise(name)
        for type in AreaType.allCases {
            if let hit = items(for: type).first(where: { ConditionReport.normalise($0.name) == n }) { return hit.key }
        }
        let words: [(String, String)] = [
            ("robe", "robes"), ("wardrobe", "robes"), ("toiletroll", "toiletRoll"), ("toilet", "toilet"), ("cistern", "toilet"),
            ("garagedoor", "garageDoor"), ("rangehood", "rangehood"), ("exhaust", "exhaust"), ("oven", "oven"), ("stove", "stovetop"),
            ("hotplate", "stovetop"), ("cooktop", "stovetop"), ("dishwasher", "dishwasher"), ("sink", "sink"), ("benchtop", "benchtops"),
            ("bench", "benchtops"), ("cupboard", "cupboards"), ("shower", "shower"), ("bath", "bath"), ("basin", "basin"),
            ("mirror", "mirror"), ("towel", "towelRails"), ("washingmachine", "washingMachine"), ("tub", "tub"),
            ("blind", "blinds"), ("curtain", "blinds"), ("window", "windows"), ("door", "door"), ("ceiling", "ceiling"),
            ("light", "lights"), ("powerpoint", "powerpoints"), ("wall", "walls"), ("floor", "floor"), ("skirting", "skirting"),
        ]
        for (word, key) in words where n.contains(word) { return key }
        return n.isEmpty ? "other" : n
    }
}

/// One area the layout makes: "Bedroom 2", key "bedroom-2", with its rows.
public struct LayoutArea: Equatable, Sendable {
    public var key: String
    public var type: AreaType
    public var index: Int
    public var name: String
    public var items: [LayoutItem]
}

/// How many of each area the property has. Counts run from 0 to 10.
public struct PropertyLayout: Codable, Equatable, Sendable {
    public static let maxCount = 10
    /// AreaType raw value → how many.
    public var counts: [String: Int]
    /// Areas with a name of their own ("Sunroom", "Rumpus"), each once.
    public var others: [String]

    public init(counts: [AreaType: Int] = [:], others: [String] = []) {
        var c: [String: Int] = [:]
        for (k, v) in counts { c[k.rawValue] = min(max(v, 0), PropertyLayout.maxCount) }
        self.counts = c
        self.others = others
    }

    /// A usual house, used when nothing is known about this property: 3 bedrooms, a bathroom, living,
    /// dining, kitchen, laundry, entrance hall and the outside.
    public static let typical = PropertyLayout(counts: [.entranceHall: 1, .lounge: 1, .dining: 1, .kitchen: 1, .bedroom: 3,
                                                        .bathroom: 1, .laundry: 1, .exterior: 1])

    public func count(_ type: AreaType) -> Int { counts[type.rawValue] ?? 0 }

    public mutating func set(_ type: AreaType, _ n: Int) {
        counts[type.rawValue] = min(max(n, 0), PropertyLayout.maxCount)
    }

    /// Every area, in the order they are listed, numbered like the reference: "Bedroom", "Bedroom 2".
    public var areas: [LayoutArea] {
        var out: [LayoutArea] = []
        for type in AreaType.allCases where type != .other {
            let n = count(type)
            guard n > 0 else { continue }
            for k in 1...n {
                out.append(LayoutArea(key: "\(type.rawValue)-\(k)", type: type, index: k,
                                      name: k == 1 ? type.baseName : "\(type.baseName) \(k)", items: type.items))
            }
        }
        var used = Set(out.map { ConditionReport.normalise($0.name) })
        for (k, raw) in others.enumerated() {
            let name = RoomMatcher.tidyName(raw)
            let key = ConditionReport.normalise(name)
            guard !key.isEmpty, used.insert(key).inserted else { continue }
            let type = AreaType.of(name: name) ?? .other
            out.append(LayoutArea(key: "other-\(key)", type: type, index: k + 1, name: name, items: type.items))
        }
        return out
    }

    public var areaNames: [String] { areas.map(\.name) }

    /// "3 bed · 2 bath · 1 ensuite · 1 toilet".
    public var summary: String {
        var parts: [String] = []
        if count(.bedroom) > 0 { parts.append("\(count(.bedroom)) bed") }
        if count(.bathroom) > 0 { parts.append("\(count(.bathroom)) bath") }
        if count(.ensuite) > 0 { parts.append("\(count(.ensuite)) ensuite") }
        if count(.toilet) > 0 { parts.append("\(count(.toilet)) toilet") }
        parts.append("\(areas.count) areas")
        return parts.joined(separator: " · ")
    }

    /// A layout read off a floor plan's rooms: each bedroom, bathroom, ensuite and WC counted; living
    /// and family rooms are lounges; a hall or entry is the entrance hall; the outside is always there.
    public static func from(roomKinds kinds: [RoomKind]) -> PropertyLayout {
        var layout = PropertyLayout()
        func n(_ list: [RoomKind]) -> Int { kinds.filter { list.contains($0) }.count }
        layout.set(.bedroom, n([.bedroom]))
        layout.set(.bathroom, n([.bathroom]))
        layout.set(.ensuite, n([.ensuite]))
        layout.set(.toilet, n([.wc]))
        layout.set(.lounge, n([.living, .family]))
        layout.set(.dining, n([.dining]))
        layout.set(.kitchen, n([.kitchen]))
        layout.set(.laundry, n([.laundry]))
        layout.set(.study, n([.study]))
        layout.set(.garage, n([.garage]))
        layout.set(.balcony, n([.balcony]))
        layout.set(.entranceHall, n([.hallway, .entry]) > 0 ? 1 : 0)
        layout.set(.exterior, 1)
        return layout
    }
}

// MARK: - Remembered per property

/// The layout last used at each address, so the next inspection there starts the same way.
public enum LayoutMemory {
    static let defaultsKey = "inspectionLayoutsByAddress"

    public static func remembered(for address: String, defaults: UserDefaults = .standard) -> PropertyLayout? {
        let key = ConditionReport.addressKey(address)
        guard !key.isEmpty, let data = defaults.data(forKey: defaultsKey),
              let all = try? JSONDecoder().decode([String: PropertyLayout].self, from: data) else { return nil }
        return all[key]
    }

    public static func remember(_ layout: PropertyLayout, for address: String, defaults: UserDefaults = .standard) {
        let key = ConditionReport.addressKey(address)
        guard !key.isEmpty else { return }
        var all: [String: PropertyLayout] = [:]
        if let data = defaults.data(forKey: defaultsKey),
           let old = try? JSONDecoder().decode([String: PropertyLayout].self, from: data) { all = old }
        all[key] = layout
        if let data = try? JSONEncoder().encode(all) { defaults.set(data, forKey: defaultsKey) }
    }
}

// MARK: - The report built from the layout

extension ReportRoom {
    /// The area's stable key: set by the layout, or worked out from the name ("Bedroom 2" is
    /// "bedroom-2", "Bedroom" and "Bedroom 1" are both "bedroom-1").
    public var stableKey: String {
        if let k = areaKey, !k.isEmpty { return k }
        return ReportRoom.key(forName: name)
    }

    public static func key(forName name: String) -> String {
        guard let type = AreaType.of(name: name) else { return "other-" + ConditionReport.normalise(name) }
        let n = RoomMatcher.number(in: name) ?? 1
        return "\(type.rawValue)-\(n)"
    }
}

extension ReportItem {
    /// The row's stable key: set by the layout, or worked out from the name.
    public var stableKey: String {
        if let k = key, !k.isEmpty { return k }
        return ReferenceAreas.itemKey(forName: name)
    }
}

extension ConditionReport {
    /// True once the areas were set from a layout: new areas then get the reference rows.
    public var usesLayout: Bool { capture?.layout != nil }

    mutating func captureEdit(_ change: (inout CaptureRecord) -> Void) {
        var c = capture ?? CaptureRecord()
        change(&c)
        capture = c
    }

    /// The report's areas as the layout says, with the reference rows and stable keys. An area that
    /// is already on the report under the same name keeps what was recorded on it; an area the
    /// layout leaves out goes, unless something was recorded on it. Setting a count to 0 removes it.
    public mutating func applyLayout(_ layout: PropertyLayout) {
        var kept: [ReportRoom] = []
        var used = Set<UUID>()
        for area in layout.areas {
            let rows = isShortPeriodic ? [LayoutItem("overall", ConditionReport.periodicRow)] : area.items
            if let old = rooms.first(where: { !used.contains($0.id) && ($0.areaKey == area.key || ConditionReport.normalise($0.name) == ConditionReport.normalise(area.name)) }) {
                used.insert(old.id)
                var room = old
                room.name = area.name
                room.areaKey = area.key
                var items: [ReportItem] = []
                var taken = Set<UUID>()
                for row in rows {
                    if let match = old.items.first(where: { !taken.contains($0.id) && $0.stableKey == row.key }) {
                        taken.insert(match.id)
                        var item = match
                        item.key = row.key
                        item.name = row.name
                        items.append(item)
                    } else {
                        var item = ReportItem(name: row.name)
                        item.key = row.key
                        items.append(item)
                    }
                }
                // Rows recorded on that the reference list doesn't have stay, at the end.
                items += old.items.filter { !taken.contains($0.id) && ConditionReport.hasContent($0) }
                room.items = items
                kept.append(room)
            } else {
                var room = ReportRoom(name: area.name, items: rows.map { row in
                    var item = ReportItem(name: row.name)
                    item.key = row.key
                    return item
                })
                room.areaKey = area.key
                kept.append(room)
            }
        }
        for old in rooms where !used.contains(old.id) && ConditionReport.hasContent(old) { kept.append(old) }
        rooms = kept
        captureEdit { $0.layout = layout }
    }

    static func hasContent(_ item: ReportItem) -> Bool {
        item.start.isChecked || item.end.isChecked || !item.start.comment.isEmpty || !item.end.comment.isEmpty || !item.photos.isEmpty
    }

    static func hasContent(_ room: ReportRoom) -> Bool {
        !room.loosePhotos.isEmpty || room.items.contains { hasContent($0) }
    }

    /// Adds one more area of a kind while filming ("Bedroom 4"), with its rows, after the last of its
    /// kind. Returns its name. The layout is updated so the property remembers it.
    @discardableResult
    public mutating func addArea(_ type: AreaType, named custom: String? = nil) -> String {
        var layout = capture?.layout ?? PropertyLayout()
        let name: String
        let key: String
        if type == .other || custom != nil {
            let wanted = RoomMatcher.tidyName(custom ?? "Other area")
            name = ConditionReport.nextFreeName(wanted, taken: rooms.map(\.name))
            key = "other-" + ConditionReport.normalise(name)
            layout.others.append(name)
        } else {
            let existing = rooms.filter { AreaType.of(name: $0.name) == type && !$0.stableKey.hasPrefix("other-") }
            let n = max(existing.count, layout.count(type)) + 1
            name = n == 1 ? type.baseName : "\(type.baseName) \(n)"
            key = "\(type.rawValue)-\(n)"
            layout.set(type, n)
        }
        let rows = isShortPeriodic ? [LayoutItem("overall", ConditionReport.periodicRow)] : (AreaType.of(name: name) ?? type).items
        var room = ReportRoom(name: name, items: rows.map { row in
            var item = ReportItem(name: row.name)
            item.key = row.key
            return item
        })
        room.areaKey = key
        let after = rooms.lastIndex { AreaType.of(name: $0.name) == type }
        if let a = after { rooms.insert(room, at: a + 1) } else { rooms.append(room) }
        captureEdit { $0.layout = layout }
        return name
    }

    /// Takes an area off while filming. Only an area nothing was recorded on can go. The layout's
    /// count goes down with it when it was the last of its kind.
    @discardableResult
    public mutating func removeArea(named name: String) -> Bool {
        guard let i = rooms.firstIndex(where: { $0.name == name }), !ConditionReport.hasContent(rooms[i]) else { return false }
        let room = rooms.remove(at: i)
        if var layout = capture?.layout {
            if room.stableKey.hasPrefix("other-") {
                layout.others.removeAll { ConditionReport.normalise($0) == ConditionReport.normalise(room.name) }
            } else if let type = AreaType.of(name: room.name), let n = Int(room.stableKey.split(separator: "-").last ?? ""), n == layout.count(type) {
                layout.set(type, n - 1)
            }
            captureEdit { $0.layout = layout }
        }
        return true
    }

    static func nextFreeName(_ name: String, taken: [String]) -> String {
        let used = Set(taken.map { ConditionReport.normalise($0) })
        if !used.contains(ConditionReport.normalise(name)) { return name }
        var n = 2
        while used.contains(ConditionReport.normalise("\(name) \(n)")) { n += 1 }
        return "\(name) \(n)"
    }

    /// The area after `name` in the list, for the one-tap "Next area". Nil at the end.
    public func areaAfter(_ name: String) -> String? {
        ConditionReport.name(after: name, in: rooms.map(\.name))
    }

    public static func name(after name: String, in names: [String]) -> String? {
        guard let i = names.firstIndex(of: name) else { return names.first }
        return i + 1 < names.count ? names[i + 1] : nil
    }
}

extension ConditionReport {
    /// One normalised name starts the other, and what is left is not just a number: "entrance" is
    /// "entrancehall", but "bedroom4" is not "bedroom".
    public static func prefixMatch(_ a: String, _ b: String) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        guard long.hasPrefix(short) else { return false }
        let rest = long.dropFirst(short.count)
        return rest.isEmpty || !rest.allSatisfy(\.isNumber)
    }
}
