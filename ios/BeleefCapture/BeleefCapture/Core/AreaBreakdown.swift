import Foundation

// The areas agents and strata quote, each on its own line: internal living area, balcony / terrace,
// outdoor living (alfresco, patio, deck), garage / carport, and the total. Stairs are counted once (on the
// lowest level that has them) and voids (open to the level below: over the stairs or a double-height room)
// are never counted; both are said in a note under the figures. Offices keep NLA / GLA.

public struct AreaBreakdown: Hashable, Sendable {
    /// Indoor rooms, stairs once, voids left out: the same figure as `Project.internalArea`.
    public var internalArea: Double = 0
    /// Balconies and terraces.
    public var balcony: Double = 0
    /// Alfresco, patio, deck.
    public var outdoor: Double = 0
    /// Garage and carport.
    public var garage: Double = 0
    /// Stair floor on upper levels left out, so the stairs count once.
    public var stairsLeftOut: Double = 0
    /// Floor open to the level below (voids), never counted.
    public var voids: Double = 0
    public var balconyTitle = "Balcony"
    public var outdoorTitle = "Outdoor"
    public var garageTitle = "Garage"

    public var total: Double { internalArea + balcony + outdoor + garage }

    /// One line per area worth printing (under 0.5 m² is left out), then the total.
    public var rows: [Project.AreaRow] {
        var out = [Project.AreaRow(name: "Internal Area", area: internalArea, isTotal: false)]
        if balcony >= 0.5 { out.append(Project.AreaRow(name: balconyTitle, area: balcony, isTotal: false)) }
        if outdoor >= 0.5 { out.append(Project.AreaRow(name: outdoorTitle, area: outdoor, isTotal: false)) }
        if garage >= 0.5 { out.append(Project.AreaRow(name: garageTitle, area: garage, isTotal: false)) }
        out.append(Project.AreaRow(name: "Total Area", area: total, isTotal: true))
        return out
    }

    /// What was counted once or left out, for the line under the figures.
    public func notes(units: PlanNumbers.Units = PlanNumbers.units) -> [String] {
        var out: [String] = []
        if stairsLeftOut >= 0.5 { out.append("Stairs counted once") }
        if voids >= 0.5 { out.append("Void \(PlanNumbers.area(voids, units: units)) not counted") }
        return out
    }

    /// The other areas, for after the headline figure: "plus 8 m² balcony and 36 m² garage". Nil with none.
    public func extras(units: PlanNumbers.Units = PlanNumbers.units) -> String? {
        var parts: [String] = []
        for (area, title) in [(balcony, balconyTitle), (outdoor, outdoorTitle), (garage, garageTitle)] where area >= 0.5 {
            parts.append("\(PlanNumbers.area(area, units: units)) \(title.lowercased())")
        }
        guard !parts.isEmpty else { return nil }
        let list = parts.count == 1 ? parts[0] : parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1]
        return "plus " + list
    }
}

extension Floor {
    /// Rooms counted as outdoor living or garage (the rooms `externalArea` and `garageArea` add up).
    func breakdownRooms() -> (balcony: [Room], outdoor: [Room], garage: [Room]) {
        var balcony: [Room] = [], outdoor: [Room] = [], garage: [Room] = []
        for r in rooms where r.kind.isExternal && !r.isHiddenOnPlan && r.countInInternal != true {
            if r.kind == .garage {
                garage.append(r)
            } else if r.isVoid {
                continue
            } else if r.kind == .balcony || r.name.lowercased().contains("terrace") {
                balcony.append(r)
            } else {
                outdoor.append(r)
            }
        }
        return (balcony, outdoor, garage)
    }

    /// Floor open to the level below: the voids drawn on this level.
    public var voidArea: Double {
        Geometry.unionArea(rooms.filter { $0.isVoid && !$0.isHiddenOnPlan }.map { insidePolygon(of: $0) })
    }
}

extension Project {
    /// The areas of a home, line by line. `internalArea` is the headline figure.
    public var areaBreakdown: AreaBreakdown {
        var b = AreaBreakdown()
        b.internalArea = internalArea
        b.stairsLeftOut = repeatedStairArea
        var balconyNames = Set<String>(), outdoorNames: [String] = [], garageNames = Set<String>()
        for f in floors {
            let parts = f.breakdownRooms()
            b.balcony += parts.balcony.reduce(0) { $0 + f.area(of: $1) }
            b.outdoor += parts.outdoor.reduce(0) { $0 + f.area(of: $1) }
            b.garage += parts.garage.reduce(0) { $0 + f.area(of: $1) }
            for r in parts.balcony { balconyNames.insert(r.name.lowercased().contains("terrace") ? "Terrace" : "Balcony") }
            for r in parts.outdoor where !outdoorNames.contains(r.kind.title) { outdoorNames.append(r.kind.title) }
            for r in parts.garage { garageNames.insert(r.name.lowercased().contains("carport") ? "Carport" : "Garage") }
            b.voids += f.voidArea
        }
        b.balconyTitle = balconyNames.count > 1 ? "Balcony / Terrace" : (balconyNames.first ?? "Balcony")
        b.garageTitle = garageNames.count > 1 ? "Garage / Carport" : (garageNames.first ?? "Garage")
        let order = ["Alfresco", "Patio", "Deck"]
        let named = outdoorNames.sorted { (order.firstIndex(of: $0) ?? 9) < (order.firstIndex(of: $1) ?? 9) }
        b.outdoorTitle = named.count == 1 ? named[0] : (named.isEmpty ? "Outdoor" : "Outdoor (\(named.joined(separator: " / ")))")
        return b
    }

    /// The notes printed under the areas table: stairs counted once, voids not counted. None for an office.
    public var areaNotes: [String] {
        if let fixed = sheetAreaNotes { return fixed }
        guard !isCommercial else { return [] }
        // An Apple-walls plan counts closed rooms only: space its walls don't close is said, never guessed.
        return areaBreakdown.notes(units: planUnits) + (hasOpenAreas ? [AppleWalls.openAreaNote] : [])
    }

    /// The other areas after the headline figure on the scan's check screen, for levels not yet saved:
    /// "plus 8 m² balcony and 36 m² garage". Nil for an office or a home with none.
    public static func areaExtras(_ floors: [Floor], commercial: Bool) -> String? {
        guard !commercial else { return nil }
        return Project(floors: floors).areaBreakdown.extras()
    }
}
