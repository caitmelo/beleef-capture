import Foundation

/// The condition report for commercial premises: the same form and columns as the residential one,
/// with the areas and rows an office, shop or warehouse has. An outgoing report is a make-good report.
extension ConditionReport {
    public var isCommercial: Bool { commercial == true }

    /// Who occupies the premises, as this report calls them.
    public var partyWord: String { isCommercial ? "Lessee" : "Tenant" }
    /// Who owns or lets the premises.
    public var ownerWord: String { isCommercial ? "Lessor" : "Landlord" }

    /// The report's name as shown and printed.
    public var displayTitle: String {
        guard isCommercial else { return kind.reportTitle }
        switch kind {
        case .ingoing: return "Commercial condition report"
        case .outgoing: return "Make-good report"
        case .periodic: return "Periodic inspection report"
        }
    }

    static let commercialBase = ["walls/partitions", "glazing/glass doors", "doors/hardware/locks", "ceiling tiles/grid",
                                 "lighting", "floor coverings/carpet tiles", "air-conditioning outlets", "power/data outlets",
                                 "blinds/window furnishings", "other"]

    /// Areas and their rows on a blank commercial form.
    public static let commercialTemplateRooms: [(String, [String])] = [
        ("Reception", ["entry doors/hardware/locks", "reception desk/joinery"] + commercialBase.filter { $0 != "doors/hardware/locks" }),
        ("Open plan", commercialBase + ["workstations/joinery", "columns/bulkheads"]),
        ("Offices", commercialBase + ["joinery/shelving"]),
        ("Meeting rooms", commercialBase + ["joinery/credenza", "audio-visual fittings"]),
        ("Kitchenette", ["walls/splashback", "ceiling tiles/grid", "lighting", "floor coverings", "cupboards/drawers", "bench tops",
                         "sink/taps", "fridge/dishwasher/appliances", "hot water unit/zip tap", "power/data outlets", "other"]),
        ("Amenities", ["walls/tiling", "doors/hardware/locks", "ceiling", "lighting", "floor coverings", "toilets/cisterns",
                       "basins/taps", "mirrors/dispensers", "partitions/cubicles", "exhaust fans", "other"]),
        ("Comms room", ["walls/partitions", "doors/hardware/locks", "ceiling tiles/grid", "lighting", "floor coverings",
                        "racks/cabinets", "data cabling/patch panels", "air-conditioning/ventilation", "power outlets", "other"]),
        ("Store", ["walls/partitions", "doors/hardware/locks", "ceiling tiles/grid", "lighting", "floor coverings", "shelving", "other"]),
        ("External / signage", ["shopfront/glazing", "entry doors/hardware/locks", "signage", "awning/facade", "car spaces",
                                "bin area/loading", "other"]),
        ("Fire and services", ["fire extinguishers/hose reels", "exit signs/emergency lighting", "smoke detectors/sprinklers",
                               "switchboard/meters", "security system/access control", "other"]),
        ("General", ["keys/access cards", "cleaning throughout", "rubbish removed", "tenant's fit-out removed", "other"]),
    ]

    /// A blank commercial form.
    public static func commercialReport(kind: InspectionKind, address: String, id: UUID = UUID(), now: Date = Date()) -> ConditionReport {
        var r = ConditionReport(kind: kind, address: address, id: id, now: now)
        r.commercial = true
        r.rooms = commercialTemplateRooms.map { area in ReportRoom(name: area.0, items: area.1.map { ReportItem(name: $0) }) }
        // The residential standards questions are not part of a commercial report.
        r.questions = []
        return r
    }

    /// The template area a commercial room's rows come from.
    public static func commercialTemplate(for kind: CommercialKind?) -> String {
        switch kind {
        case .reception?, .waiting?, .lobby?: return "Reception"
        case .openPlan?, .showroom?, .warehouse?, .retail?, .breakout?: return "Open plan"
        case .boardroom?, .meetingRoom?: return "Meeting rooms"
        case .kitchenette?: return "Kitchenette"
        case .amenities?, .accessibleWC?, .powderRoom?: return "Amenities"
        case .comms?, .plant?: return "Comms room"
        case .store?, .print?, .lift?, .fireStairs?, .corridor?: return "Store"
        case .terrace?: return "External / signage"
        case .office?, nil: return "Offices"
        }
    }

    /// Makes sure the report has a section for a room on the plan ("Office 3"), with the right rows.
    /// The matching blank template section is used up first, so a plan with one boardroom has no
    /// empty "Meeting rooms" section left beside "Boardroom".
    public mutating func ensureCommercialRoom(named name: String, kind: CommercialKind?) {
        let key = ConditionReport.normalise(name)
        if rooms.contains(where: { ConditionReport.normalise($0.name) == key }) { return }
        let template = ConditionReport.commercialTemplate(for: kind)
        if let i = rooms.firstIndex(where: { $0.name == template }) {
            rooms[i].name = name
            return
        }
        let rows = ConditionReport.commercialTemplateRooms.first { $0.0 == template }?.1 ?? ConditionReport.commercialBase
        let before = rooms.firstIndex { ["External / signage", "Fire and services", "General"].contains($0.name) } ?? rooms.count
        rooms.insert(ReportRoom(name: name, items: rows.map { ReportItem(name: $0) }), at: before)
    }

    /// Template sections no room on the plan took: left off a report made from a scan.
    public mutating func dropUnusedCommercialSections() {
        let unused: Set<String> = ["Reception", "Open plan", "Offices", "Meeting rooms", "Kitchenette", "Amenities", "Comms room", "Store"]
        rooms.removeAll { unused.contains($0.name) }
    }
}
