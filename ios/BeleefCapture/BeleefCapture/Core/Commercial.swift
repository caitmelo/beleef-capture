import Foundation

/// Commercial premises: offices, shops and warehouses. A home is residential unless it says otherwise.
/// Everything here is optional on the saved plan, so homes saved before this existed still load.
public enum PropertyType: String, Codable, CaseIterable, Identifiable, Sendable {
    case residential, apartment, commercial
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .residential: return "House"
        case .apartment: return "Apartment/Unit"
        case .commercial: return "Commercial"
        }
    }
    /// Where the choice made before a scan is remembered for the next one.
    public static let defaultsKey = "defaultPropertyType"
}

/// Which area the sheet prints for a commercial plan.
public enum AreaBasis: String, Codable, CaseIterable, Identifiable, Sendable {
    case nla, gla, internalSize = "internal"
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .nla: return "NLA"
        case .gla: return "GLA"
        case .internalSize: return "Internal Size"
        }
    }
}

/// What a room in a commercial plan is. Each one borrows a residential kind for its colour and for
/// the rules that already exist (passages print no size, a terrace is outdoor).
public enum CommercialKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case office, openPlan, boardroom, meetingRoom, reception, waiting, kitchenette, breakout
    case comms, store, print, amenities, accessibleWC, lift, lobby, fireStairs, plant
    case showroom, warehouse, retail, corridor, terrace, powderRoom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .office: return "Office"
        case .openPlan: return "Open Plan Office"
        case .boardroom: return "Boardroom"
        case .meetingRoom: return "Meeting Room"
        case .reception: return "Reception"
        case .waiting: return "Waiting"
        case .kitchenette: return "Kitchenette"
        case .breakout: return "Breakout"
        case .comms: return "Comms Room"
        case .store: return "Store"
        case .print: return "Print/Utility"
        case .amenities: return "Amenities"
        case .accessibleWC: return "Accessible WC"
        case .lift: return "Lift"
        case .lobby: return "Lobby"
        case .fireStairs: return "Stairs"
        case .plant: return "Plant"
        case .showroom: return "Showroom"
        case .warehouse: return "Warehouse"
        case .retail: return "Retail"
        case .corridor: return "Corridor"
        case .terrace: return "Terrace"
        case .powderRoom: return "Powder Room"
        }
    }

    /// The residential kind this one draws and behaves as.
    public var base: RoomKind {
        switch self {
        case .office: return .study
        case .openPlan, .showroom, .warehouse, .retail: return .living
        case .boardroom, .meetingRoom: return .dining
        case .reception, .lobby: return .entry
        case .waiting, .breakout: return .family
        case .kitchenette: return .kitchen
        case .comms, .store, .plant: return .storage
        case .print: return .laundry
        case .amenities: return .bathroom
        case .accessibleWC: return .wc
        case .lift: return .other
        case .fireStairs: return .stairs
        case .corridor: return .hallway
        case .terrace: return .balcony
        case .powderRoom: return .wc
        }
    }

    /// Common areas and services, left out of the net lettable area unless the user says otherwise.
    public var excludedFromNLAByDefault: Bool {
        switch self {
        case .lift, .fireStairs, .plant, .amenities, .accessibleWC, .powderRoom, .lobby, .corridor: return true
        default: return false
        }
    }

    /// Whether the room prints its size on the plan to begin with.
    public var showsSizeByDefault: Bool {
        switch self {
        case .lift, .fireStairs, .corridor, .store, .comms, .plant: return false
        default: return true
        }
    }

    /// The kind a typed or printed name means ("Meeting Room 2" → meeting room), if it is one of these.
    public static func kind(forName name: String) -> CommercialKind? {
        let n = name.lowercased().trimmingCharacters(in: CharacterSet.decimalDigits.union(.whitespaces))
        if let hit = allCases.first(where: { $0.title.lowercased() == n }) { return hit }
        switch n {
        case "meeting", "meeting rm", "conference", "conference room": return .meetingRoom
        case "board room", "board": return .boardroom
        case "open plan", "open office", "workspace": return .openPlan
        case "kitchen", "tea room", "tea point", "staff kitchen": return .kitchenette
        case "comms", "server room", "server", "data room": return .comms
        case "storage", "storeroom", "store room": return .store
        case "print", "utility", "print room", "copy room": return .print
        case "toilets", "bathroom", "bathrooms", "wc", "male", "female": return .amenities
        case "accessible", "accessible toilet", "disabled wc", "dda": return .accessibleWC
        case "fire stairs", "fire stair", "stair", "staircase": return .fireStairs
        case "powder", "powder rm", "toilet": return .powderRoom
        case "hall", "hallway", "passage": return .corridor
        case "balcony", "balcony/terrace": return .terrace
        case "foyer", "entry": return .lobby
        case "lunch room", "staff room", "break room": return .breakout
        case "shop", "tenancy": return .retail
        default: return nil
        }
    }
}

// MARK: - Rooms

extension Room {
    /// The commercial kind, if this room has one.
    public var commercial: CommercialKind? {
        get { commercialKind.flatMap(CommercialKind.init(rawValue:)) }
        set { commercialKind = newValue?.rawValue }
    }

    /// Left out of the net lettable area: the user's choice if they made one, else the kind's usual answer.
    public var isExcludedFromNLA: Bool {
        nlaExcluded ?? (commercial?.excludedFromNLAByDefault ?? false)
    }
}

/// What the scanner saw in one room, counted. Kept apart from the plan so the naming rule can be tested.
public struct RoomContents: Sendable, Equatable {
    public var tables = 0
    public var chairs = 0
    public var desks = 0
    public var sinks = 0
    public var fridges = 0
    public var cooktops = 0
    public var dishwashers = 0
    public var toilets = 0
    public var stairs = 0
    public var sofas = 0
    public var storage = 0
    /// Televisions and screens: a meeting room's wall screen.
    public var screens = 0
    /// The biggest table's longer side, in metres.
    public var largestTable = 0.0

    public init() {}
}

public enum CommercialNaming {
    /// What a room in commercial premises most likely is, from its size and what stands in it.
    /// Never a bedroom, bathroom or living room.
    public static func kind(area: Double, contents c: RoomContents) -> CommercialKind {
        kind(area: area, contents: c, shape: nil, floorShare: 0)
    }

    /// What a room most likely is, scored by what stands in it and by its shape (the way Polycam does it): a
    /// narrow, path-like space is a corridor whatever stands in it; a small room is a powder room only with a
    /// toilet or basin in it; a large space (or most of the level) is never named for one fixture: with desks
    /// or chairs it is an open plan office, and a kitchen corner in it is a kitchenette zone, not its name.
    /// `shape` is the room's long and short side in metres; `floorShare` its share of the level's floor.
    public static func kind(area: Double, contents c: RoomContents, shape: (length: Double, width: Double)?,
                            floorShare: Double) -> CommercialKind {
        if c.stairs > 0 && area < 25 { return .fireStairs }
        let surfaces = c.tables + c.desks
        let large = area >= 25 || (floorShare >= 0.6 && area >= 15)
        if !large {
            if c.toilets > 0 { return c.toilets == 1 && area < 7 ? .powderRoom : .amenities }
            if c.sinks > 0, area < 7, c.fridges == 0, c.cooktops == 0 { return .powderRoom }
        } else if c.toilets > 1 {
            return .amenities
        }
        if let shape, shape.width > 0, shape.width <= 1.8, shape.length >= max(3, shape.width * 2.5), c.toilets == 0 {
            return .corridor
        }
        if !large {
            if c.sinks > 0 && (c.fridges > 0 || c.dishwashers > 0) && c.cooktops == 0 { return .kitchenette }
            if c.cooktops > 0 { return .kitchenette }
        }
        // One big table with seats round it is a room for meeting in.
        // Four seats, or two with a screen or a conference-length table (2.4 m or longer).
        let seated = c.chairs >= 4 || (c.chairs >= 2 && (c.screens > 0 || c.largestTable >= 2.4))
        if surfaces >= 1 && surfaces <= 2 && seated && c.largestTable >= 1.6 && area <= 45 {
            return area > 20 ? .boardroom : .meetingRoom
        }
        if large && (surfaces >= 3 || c.chairs >= 6 || c.cooktops > 0 || c.fridges > 0) { return .openPlan }
        if surfaces >= 3 && area >= 25 { return .openPlan }
        if surfaces >= 1 && area < 25 { return c.chairs >= 4 ? .meetingRoom : .office }
        if c.sofas > 0 && surfaces == 0 { return area < 30 ? .waiting : .breakout }
        if area < 4 { return .store }
        if area >= 40 { return .openPlan }
        return .office
    }

    /// Bigger than this (m²) a space is never named Kitchenette by the app: it is an open plan office.
    public static let largestKitchenette = 25.0

    /// "Office 1", "Office 2", or just "Boardroom" when there is only one.
    public static func name(for kind: CommercialKind, index: Int, of count: Int) -> String {
        count > 1 ? "\(kind.title) \(index)" : kind.title
    }

    /// True for a name this app gave by itself, which it may change again.
    public static func isAutomatic(_ name: String) -> Bool {
        let base = name.trimmingCharacters(in: CharacterSet.decimalDigits.union(.whitespaces))
        return CommercialKind.allCases.contains { $0.title == base }
    }
}

extension Floor {
    /// What stands inside a room, from the plan's fixtures and furniture.
    public func contents(of room: Room) -> RoomContents {
        let poly = polygon(of: room)
        var c = RoomContents()
        guard poly.count >= 3 else { return c }
        // What stands in a zone of its own (a powder room drawn in a corner) belongs to that zone.
        let zones = room.isSection ? [] : rooms.filter { $0.isSection && $0.id != room.id }.map { polygon(of: $0) }.filter { $0.count >= 3 }
        for icon in icons where Geometry.contains(poly, icon.position) && !zones.contains(where: { Geometry.contains($0, icon.position) }) {
            switch icon.symbol {
            case "table.furniture.fill", "table.meeting":
                c.tables += 1
                c.largestTable = max(c.largestTable, max(icon.width, icon.depth))
            case "desk.office", "desk.reception": c.desks += 1
            case "workstation.four": c.desks += 4
            case "workstation.six": c.desks += 6
            case "chair.fill", "chair.office": c.chairs += 1
            case "sink.fill", "sink.kitchen", "vanity.double": c.sinks += 1
            case "refrigerator.fill": c.fridges += 1
            case "dishwasher.fill": c.dishwashers += 1
            case "stove.fill", "oven.fill": c.cooktops += 1
            case "toilet.fill": c.toilets += 1
            case "stairs", "stairs.down": c.stairs += 1
            case "sofa.fill": c.sofas += 1
            case "tv.fill", "tv.wall": c.screens += 1
            case "cabinet.fill", "store.builtin", "joinery.builtin", "robe.builtin", "pantry.builtin", "linen.builtin": c.storage += 1
            default: break
            }
        }
        return c
    }

    /// Gives every room a commercial kind and name. A room the user already named or set is left alone.
    /// With `leftoversOnly`, only rooms still without a name or kind ("ROOM": a strip a later tidy closed off)
    /// are named, and nothing else changes.
    public mutating func nameCommercialRooms(leftoversOnly: Bool = false) {
        let total = rooms.filter { !$0.isSection && !$0.isVoid && !$0.kind.isExternal }.reduce(0.0) { $0 + area(of: $1) }
        for i in rooms.indices where rooms[i].commercial == nil {
            if rooms[i].isSection || rooms[i].isVoid { continue }
            if leftoversOnly, !(rooms[i].kind == .other && PlanQuality.isPlaceholderName(rooms[i].name, section: false)) { continue }
            let named = CommercialKind.kind(forName: rooms[i].name)
            // Names the scan reading gave (an open-plan or pantry name) are the app's, not the user's.
            let userNamed = !rooms[i].name.isEmpty && !PlanNames.isAutomatic(rooms[i].name) && named == nil
                && !ScanRoomNames.isReadName(rooms[i].name)
            if userNamed { continue }
            var kind: CommercialKind
            // A kitchen name the app gave by itself (a room RoomPlan called "kitchen", named "Kitchen" by the
            // residential steps) is only a hint: the room is named from what stands in it and its size, so a
            // whole office floor with a sink is never "Kitchenette" (166 Belmore Rd, 10 Dec rescan).
            let guessedKitchen = named == .kitchenette && (PlanNames.isAutomatic(rooms[i].name)
                || ScanRoomNames.isReadName(rooms[i].name) || CommercialNaming.isAutomatic(rooms[i].name))
            if let named, !guessedKitchen {
                kind = named
            } else if rooms[i].kind.isExternal && rooms[i].kind != .garage {
                kind = .terrace
            } else if rooms[i].kind == .stairs {
                kind = .fireStairs
            } else {
                let poly = polygon(of: rooms[i])
                let shape = Geometry.orientedExtents(poly).map { (length: $0.length, width: $0.width) }
                let here = area(of: rooms[i])
                kind = CommercialNaming.kind(area: here, contents: contents(of: rooms[i]), shape: shape,
                                             floorShare: total > 0 ? here / total : 0)
            }
            // A strip under a metre wide that nothing opens into is a store (a cupboard run or a void behind
            // the wall), never a corridor or "ROOM", whatever the app first called it ("Hall").
            let keeps: Set<CommercialKind> = [.terrace, .fireStairs, .lift, .amenities, .powderRoom, .accessibleWC]
            if !keeps.contains(kind), !rooms[i].kind.isExternal,
               named == nil || PlanNames.isAutomatic(rooms[i].name) || CommercialNaming.isAutomatic(rooms[i].name),
               let e = Geometry.orientedExtents(polygon(of: rooms[i])), e.width < 1.0, isClosedStrip(rooms[i]) {
                kind = .store
            }
            // Never a kitchenette as a room once it is a big space: its kitchen corner is a zone label.
            if kind == .kitchenette, !(named != nil && !guessedKitchen), area(of: rooms[i]) >= CommercialNaming.largestKitchenette {
                kind = .openPlan
            }
            setCommercial(kind, at: i)
        }
        renumberCommercialRooms()
        if !leftoversOnly { labelKitchenZones() }
    }

    /// No door, opening or divider on any of the room's walls: nothing leads into it.
    func isClosedStrip(_ room: Room) -> Bool {
        let ids = Set(walls(of: room).map(\.id))
        guard !ids.isEmpty else { return false }
        if walls(of: room).contains(where: { $0.isDivider }) { return false }
        return !openings.contains { ids.contains($0.wallID) && $0.kind != .window }
    }

    /// A kitchen corner inside an open plan office: a small "Kitchenette" zone label by the appliances, never
    /// the whole room's name. Added once, and only for a real kitchen: two different kitchen fittings (a sink
    /// and a cooktop, oven, fridge or dishwasher, or a cooktop and a fridge). A sink alone, a fridge alone or
    /// cupboards are no kitchenette.
    mutating func labelKitchenZones() {
        let kitchen: [String: String] = ["stove.fill": "cook", "oven.fill": "cook", "refrigerator.fill": "fridge",
                                         "sink.kitchen": "sink", "sink.fill": "sink", "dishwasher.fill": "dishwasher"]
        for room in rooms where room.commercial == .openPlan {
            let poly = polygon(of: room)
            guard poly.count >= 3 else { continue }
            let found = icons.filter { kitchen[$0.symbol] != nil && Geometry.contains(poly, $0.position) }
            guard Set(found.compactMap { kitchen[$0.symbol] }).count >= 2 else { continue }
            let spots = found.map(\.position)
            let at = spots.reduce(Point2(0, 0), +) / Double(spots.count)
            let title = CommercialKind.kitchenette.title
            if labels.contains(where: { $0.text.caseInsensitiveCompare(title) == .orderedSame && Geometry.contains(poly, $0.position) }) { continue }
            labels.append(TextLabel(text: title, position: at, size: 0.2))
        }
    }

    /// Sets one room's commercial kind. Its name is cleared so the numbering gives it a fresh one.
    public mutating func setCommercial(_ kind: CommercialKind, at i: Int) {
        guard rooms.indices.contains(i) else { return }
        rooms[i].commercial = kind
        rooms[i].kind = kind.base
        rooms[i].name = ""
        rooms[i].showSize = kind.showsSizeByDefault
        rooms[i].nlaExcluded = nil
    }

    /// Names commercial rooms by kind, biggest first: "Office 1", "Office 2", "Boardroom".
    public mutating func renumberCommercialRooms() {
        var counts: [CommercialKind: Int] = [:]
        for r in rooms { if let k = r.commercial { counts[k, default: 0] += 1 } }
        var seen: [CommercialKind: Int] = [:]
        let order = rooms.indices.sorted { area(of: rooms[$0]) > area(of: rooms[$1]) }
        for i in order {
            guard let kind = rooms[i].commercial else { continue }
            seen[kind, default: 0] += 1
            guard rooms[i].name.isEmpty || CommercialNaming.isAutomatic(rooms[i].name) else { continue }
            rooms[i].name = CommercialNaming.name(for: kind, index: seen[kind] ?? 1, of: counts[kind] ?? 1)
        }
    }

    /// Residential names again: commercial kinds are dropped and automatic names are redone.
    public mutating func clearCommercialRooms() {
        for i in rooms.indices where rooms[i].commercial != nil {
            if CommercialNaming.isAutomatic(rooms[i].name) { rooms[i].name = "" }
            rooms[i].commercial = nil
            rooms[i].nlaExcluded = nil
        }
        renumberRooms()
    }

    /// Rooms that count as enclosed floor: not outdoor, not a void, not an unnamed drawn section.
    var enclosedRooms: [Room] {
        rooms.filter { !$0.kind.isExternal && !($0.isSection && $0.kind == .other && $0.commercial == nil) && !$0.isVoid }
    }

    /// Gross lettable area: every enclosed room.
    public var grossLettableArea: Double { enclosedRooms.reduce(0) { $0 + area(of: $1) } }

    /// Net lettable area: enclosed rooms, less the common areas and services marked as excluded.
    public var netLettableArea: Double {
        enclosedRooms.filter { !$0.isExcludedFromNLA }.reduce(0) { $0 + area(of: $1) }
    }
}

// MARK: - The plan

extension Project {
    public var property: PropertyType {
        get { propertyType.flatMap(PropertyType.init(rawValue:)) ?? .residential }
        set { propertyType = newValue == .residential ? nil : newValue.rawValue }
    }

    public var isCommercial: Bool { property == .commercial }

    /// Which area a commercial sheet prints. NLA unless the user picked another.
    public var basis: AreaBasis {
        get { areaBasis.flatMap(AreaBasis.init(rawValue:)) ?? .nla }
        set { areaBasis = newValue == .nla ? nil : newValue.rawValue }
    }

    public var netLettableArea: Double { floors.reduce(0) { $0 + $1.netLettableArea } }
    public var grossLettableArea: Double { floors.reduce(0) { $0 + $1.grossLettableArea } }

    /// Switches the plan between residential and commercial, renaming the rooms the app named itself
    /// and swapping the standard disclaimer. Text the user wrote is kept.
    public mutating func setProperty(_ type: PropertyType) {
        guard type != property else {
            // A new scan arrives residential-shaped even when the type is already set: name it.
            if type == .commercial { for i in floors.indices { floors[i].nameCommercialRooms() } }
            return
        }
        property = type
        for i in floors.indices {
            if type == .commercial { floors[i].nameCommercialRooms() } else { floors[i].clearCommercialRooms() }
        }
        if type == .commercial, disclaimer == Project.defaultDisclaimer {
            disclaimer = Project.commercialDisclaimer
        } else if type != .commercial, disclaimer == Project.commercialDisclaimer {
            disclaimer = Project.defaultDisclaimer
        }
    }

    public static let commercialDisclaimer = Project.defaultDisclaimer
        + " Lettable areas are approximate and should be confirmed by a surveyor before being relied on for a lease."

    /// The line in the bottom right of a commercial sheet, e.g. "NLA : 412 m² (approx.)".
    public var commercialSizeText: String {
        switch basis {
        case .nla: return "NLA : \(PlanNumbers.area(netLettableArea, units: planUnits)) (approx.)"
        case .gla: return "GLA : \(PlanNumbers.area(grossLettableArea, units: planUnits)) (approx.)"
        case .internalSize: return "Internal Size : \(PlanNumbers.area(internalArea, units: planUnits)) (approx.)"
        }
    }

    /// The area schedule for a commercial sheet: each room (or each kind of room when there are many),
    /// with the ones left out of the NLA marked, then the totals.
    public var commercialAreaRows: [AreaRow] {
        struct Line { var name: String; var area: Double; var excluded: Bool }
        var lines: [Line] = []
        for floor in floors {
            for room in floor.enclosedRooms {
                let a = floor.area(of: room)
                guard a >= 0.5 else { continue }
                let name = room.name.isEmpty ? (room.commercial?.title ?? room.kind.title) : room.name
                lines.append(Line(name: name, area: a, excluded: room.isExcludedFromNLA))
            }
        }
        guard !lines.isEmpty else { return [] }
        if lines.count > 14 {
            // Too many to list: one line per kind of room ("Office ×6").
            var grouped: [String: (area: Double, count: Int, excluded: Bool)] = [:]
            var order: [String] = []
            for l in lines {
                let base = l.name.trimmingCharacters(in: CharacterSet.decimalDigits.union(.whitespaces))
                let key = base + (l.excluded ? "|x" : "")
                if grouped[key] == nil { order.append(key) }
                let was = grouped[key] ?? (area: 0, count: 0, excluded: l.excluded)
                grouped[key] = (area: was.area + l.area, count: was.count + 1, excluded: l.excluded)
            }
            lines = order.map { key in
                let g = grouped[key] ?? (area: 0, count: 1, excluded: false)
                let base = key.replacingOccurrences(of: "|x", with: "")
                return Line(name: g.count > 1 ? "\(base) ×\(g.count)" : base, area: g.area, excluded: g.excluded)
            }
        }
        var rows = lines.map { AreaRow(name: $0.excluded ? "\($0.name) (excl.)" : $0.name, area: $0.area, isTotal: false) }
        rows.append(AreaRow(name: "NLA", area: netLettableArea, isTotal: true))
        rows.append(AreaRow(name: "GLA", area: grossLettableArea, isTotal: true))
        return rows
    }
}

// MARK: - Office fixtures

public enum CommercialFixtures {
    /// Office furniture and fittings, added to the fixture list.
    public static let items: [FixtureSymbols.Item] = [
        FixtureSymbols.Item(symbol: "desk.office", title: "Desk", width: 1.5, depth: 0.75),
        FixtureSymbols.Item(symbol: "workstation.four", title: "Workstations (4)", width: 3.0, depth: 1.5),
        FixtureSymbols.Item(symbol: "workstation.six", title: "Workstations (6)", width: 4.5, depth: 1.5),
        FixtureSymbols.Item(symbol: "table.meeting", title: "Meeting table", width: 2.4, depth: 1.1),
        FixtureSymbols.Item(symbol: "chair.office", title: "Office chair", width: 0.55, depth: 0.55),
        FixtureSymbols.Item(symbol: "desk.reception", title: "Reception desk", width: 2.2, depth: 0.8),
        FixtureSymbols.Item(symbol: "column.square", title: "Column", width: 0.4, depth: 0.4),
        FixtureSymbols.Item(symbol: "column.round", title: "Round column", width: 0.4, depth: 0.4),
        FixtureSymbols.Item(symbol: "printer.office", title: "Printer", width: 0.6, depth: 0.6),
        FixtureSymbols.Item(symbol: "rack.server", title: "Server rack", width: 0.6, depth: 1.0),
    ]

    public static let symbols: Set<String> = Set(items.map(\.symbol))

    /// Part of the building or fixed in place, so they follow the Fixtures switch, not Furniture.
    public static let fixed: Set<String> = ["column.square", "column.round", "desk.reception", "rack.server"]
}

extension Floor {
    /// Tables and chairs the scanner saw become office furniture: a long table is a meeting table,
    /// a short one a desk. Going back to residential turns them back.
    public mutating func useOfficeFurniture(_ office: Bool) {
        for i in icons.indices {
            switch (icons[i].symbol, office) {
            case ("table.furniture.fill", true):
                icons[i].symbol = max(icons[i].width, icons[i].depth) >= 1.6 ? "table.meeting" : "desk.office"
            case ("chair.fill", true):
                icons[i].symbol = "chair.office"
            case ("table.meeting", false), ("desk.office", false):
                icons[i].symbol = "table.furniture.fill"
            case ("chair.office", false):
                icons[i].symbol = "chair.fill"
            default:
                break
            }
        }
    }
}

extension Project {
    /// After a scan is built or rebuilt: a commercial plan gets its office names and furniture again.
    public mutating func applyCommercialIfNeeded() {
        guard isCommercial else { return }
        for i in floors.indices {
            floors[i].nameCommercialRooms()
            floors[i].useOfficeFurniture(true)
        }
    }
}

// MARK: - One headline area

extension Project {
    /// The one area to quote for the whole plan, the same figure the sheet prints: the internal size
    /// (indoor rooms, stairs once) for a home; NLA, GLA or internal size (the chosen basis) for an office.
    /// The scan's check screen and the editor both use this, so they never disagree.
    public var headlineArea: (label: String, area: Double) {
        guard isCommercial else { return ("Internal", internalArea) }
        switch basis {
        case .nla: return ("NLA", netLettableArea)
        case .gla: return ("GLA", grossLettableArea)
        case .internalSize: return ("Internal", internalArea)
        }
    }

    /// The headline area for levels not yet saved as a plan (the scan's check screen).
    public static func headlineArea(_ floors: [Floor], commercial: Bool) -> (label: String, area: Double) {
        var p = Project(floors: floors)
        if commercial { p.property = .commercial }
        return p.headlineArea
    }
}
