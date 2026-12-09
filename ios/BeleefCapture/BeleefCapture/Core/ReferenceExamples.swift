import Foundation

// Example comments for the AI, one or two per kind of item, in the style of the reference ingoing
// report: plain third person, two to four sentences, where the thing is, how many, the kind of
// defect, and an overall judgement. They are shown to the AI for style and length only, never as
// facts. The first three are the reference report's own examples; the rest are written the same
// way. More can be added without a new build of the code: a "ReferenceComments.json" in the app
// bundle or in the app's Documents folder, as [{"item": "walls", "comment": "...", "clean": true,
// "undamaged": false, "working": null}], where "item" is a row key (walls, floor, ceiling, blinds,
// lights, windows, door, cupboards, ...). Pure Foundation, tested with `swift test`.

public struct ReferenceExample: Codable, Equatable, Sendable {
    /// The row key the example is for ("walls"), as ReferenceAreas gives them.
    public var item: String
    public var comment: String
    public var clean: Bool?
    public var undamaged: Bool?
    public var working: Bool?

    public init(item: String, comment: String, clean: Bool? = nil, undamaged: Bool? = nil, working: Bool? = nil) {
        self.item = item
        self.comment = comment
        self.clean = clean
        self.undamaged = undamaged
        self.working = working
    }

    /// "Clean N, Undamaged N, Working Y".
    var ticksText: String {
        func yn(_ b: Bool?) -> String? { b.map { $0 ? "Y" : "N" } }
        var parts: [String] = []
        if let c = yn(clean) { parts.append("Clean \(c)") }
        if let u = yn(undamaged) { parts.append("Undamaged \(u)") }
        if let w = yn(working) { parts.append("Working \(w)") }
        return parts.joined(separator: ", ")
    }
}

public enum ReferenceLibrary {
    private static func ex(_ item: String, _ comment: String, _ clean: Bool?, _ undamaged: Bool?, _ working: Bool? = nil) -> ReferenceExample {
        ReferenceExample(item: item, comment: comment, clean: clean, undamaged: undamaged, working: working)
    }

    /// The built-in examples. The first three are from the reference report.
    public static let builtIn: [ReferenceExample] = [
        ex("walls", "The walls exhibit multiple areas of visible scuff marks, stains, and small holes with chipped paint, particularly near the baseboards and mid-wall sections. The corner trims have minor paint damage. The overall wall surfaces show signs of wear but are structurally intact.", false, false),
        ex("blinds", "The roller blind shows slight surface marks and small spots on the fabric. The blind appears intact and functional with no visible tears or damage.", false, true, true),
        ex("floor", "The floor tiles appear clean and in good condition with no visible cracks, chips, or stains. The grout lines are intact and consistent throughout the visible area.", true, true),
        ex("walls", "The walls are painted in a light neutral colour and appear clean. There are 4 visible picture hooks and one small patched area beside the light switch. The wall surfaces are otherwise free of marks and in good condition.", true, true),
        ex("floor", "The carpet shows a light brown stain approximately 10 cm across near the doorway and general flattening along the walkway. The carpet edges and the metal door trim are intact. The floor covering is otherwise in fair condition.", false, true),
        ex("ceiling", "The ceiling is painted white and appears clean with no visible cracks, water stains, or peeling paint. The cornice is intact along all visible edges. The ceiling is in good condition.", true, true),
        ex("ceiling", "The ceiling shows a small area of dark spotting consistent with mould in the corner above the window. A hairline crack runs along the cornice near the door. The remaining ceiling surface is clean and intact.", false, false),
        ex("lights", "There are 2 ceiling light fittings visible, both fitted with illuminated globes. The light covers are clean and intact with no visible cracks or missing parts.", true, true, true),
        ex("windows", "There are 2 aluminium sliding windows with fly screens fitted. The glass is clean with no visible cracks, and the frames and tracks are intact. One fly screen has a small tear in the lower corner.", true, false),
        ex("door", "The timber door and doorframe are painted white. There are scuff marks along the lower half of the door and a small chip on the frame edge near the latch. The door handle is intact and the door closes properly.", true, false, true),
        ex("powerpoints", "There are 3 double power points and 1 light switch visible, all with white covers. The covers are clean and intact with no visible cracks or scorch marks.", true, true),
        ex("robes", "The built-in robe has 2 mirrored sliding doors, an internal hanging rail and 2 shelves. The mirror glass is clean and intact. The door tracks show light dust but the doors slide freely.", false, true, true),
        ex("cupboards", "The kitchen has 6 overhead and 5 lower cupboards with white laminate doors and chrome handles. The doors and drawer fronts are clean and aligned. One lower door shows a small chip on the bottom edge near the sink.", true, false),
        ex("benchtops", "The stone benchtops are clean with no visible chips, cracks, or stains. The tiled splashback is intact and the grout lines are clean and consistent.", true, true),
        ex("oven", "The stainless steel wall oven appears clean on the outside with an intact glass door and control knobs. The interior shows light grease residue on the base. The oven appears in working order.", false, true),
        ex("stovetop", "The 4-burner gas cooktop is clean with all trivets and burner caps in place. There are no visible chips or scratches on the enamel surface.", true, true),
        ex("rangehood", "The stainless steel rangehood is fitted above the cooktop with the filters in place. The underside shows light grease marks. The rangehood appears intact.", false, true),
        ex("dishwasher", "The built-in dishwasher has a stainless steel front that is clean and free of dents. The door seal and racks visible are intact.", true, true),
        ex("sink", "The double stainless steel sink and mixer tap are clean with no visible water stains or scratches. The tap and plug fittings are intact.", true, true),
        ex("shower", "The shower recess has a framed glass screen and a chrome mixer and rail. The glass is clean and intact. The grout along the base of the recess shows dark mould spotting in the corners.", false, true),
        ex("toilet", "The white ceramic toilet with a dual-flush cistern and a white seat and lid appears clean. The pan, cistern and seat are intact with no visible chips or cracks.", true, true),
        ex("basin", "The ceramic basin and chrome mixer tap are clean and intact. There is light soap residue around the plug.", false, true),
        ex("vanity", "The vanity has 2 doors and 1 drawer with white fronts. The doors are aligned and intact, with slight water marks along the lower edge of the cabinet.", false, true),
        ex("mirror", "The wall-mounted mirror is clean with no visible chips, cracks, or desilvering at the edges.", true, true),
        ex("bath", "The white acrylic bath and chrome spout appear clean. The bath surface is intact with no visible chips or cracks, and the silicone along the wall edge is in good condition.", true, true),
        ex("towelRails", "There are 2 chrome towel rails fixed to the wall. Both are secure and intact with no visible rust or missing parts.", true, true),
        ex("exhaust", "The ceiling exhaust fan has a white grille with a light build-up of dust. The fan cover is intact.", false, true),
        ex("toiletRoll", "The chrome toilet roll holder is securely fixed to the wall and appears clean and intact.", true, true),
        ex("tub", "The stainless steel laundry tub and cabinet are clean. The tub and mixer tap are intact with no visible rust or damage.", true, true),
        ex("washingMachine", "The washing machine taps and outlet are in place on the wall above the tub. The taps are intact with no visible leaks.", true, true),
        ex("garageDoor", "The panel lift garage door is intact with no visible dents. The door opens and closes with the remote.", true, true, true),
        ex("shelving", "There are 2 metal shelving units fixed to the rear wall. The shelves are intact with light dust across the surfaces.", false, true),
        ex("letterbox", "The brick letterbox has a metal door with the street number attached. The letterbox is intact and the door closes properly.", true, true),
        ex("gateFence", "The timber paling fence and side gate are intact. The gate latch works. Several palings near the rear corner show weathering and peeling paint.", true, false, true),
        ex("driveway", "The concrete driveway is clean with no visible oil stains. There are 2 fine hairline cracks near the street edge.", true, false),
        ex("frontLawn", "The front lawn is mowed and the garden edges are tidy. There is no visible rubbish in the front yard.", true, true),
        ex("backLawn", "The back lawn is mowed with some patchy areas near the fence line. The garden beds are weeded and tidy.", true, true),
        ex("porch", "The tiled front porch is clean and intact with no visible cracked tiles. The porch light fitting is in place.", true, true),
        ex("clothesLine", "The fold-down clothesline is fixed to the side wall with all lines in place and taut. The frame is intact.", true, true),
        ex("shed", "The metal garden shed is intact with the doors closing properly. There are no visible holes or rust in the walls.", true, true),
        ex("balustrade", "The glass balustrade panels are clean and intact with no visible chips. The metal top rail is secure.", true, true),
    ]

    /// Examples added later, from "ReferenceComments.json" in the app bundle or the Documents folder.
    public static let added: [ReferenceExample] = {
        var out: [ReferenceExample] = []
        var urls: [URL] = []
        if let url = Bundle.main.url(forResource: "ReferenceComments", withExtension: "json") { urls.append(url) }
        if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            urls.append(docs.appendingPathComponent("ReferenceComments.json"))
        }
        for url in urls {
            if let data = try? Data(contentsOf: url) { out += load(data) }
        }
        return out
    }()

    /// Reads a list of examples: [{...}] or {"examples": [{...}]}. Entries with no item or comment are dropped.
    public static func load(_ data: Data) -> [ReferenceExample] {
        let decoder = JSONDecoder()
        struct Wrapped: Decodable { var examples: [ReferenceExample] }
        let list = (try? decoder.decode([ReferenceExample].self, from: data)) ?? (try? decoder.decode(Wrapped.self, from: data))?.examples ?? []
        return list.filter { !$0.item.trimmingCharacters(in: .whitespaces).isEmpty && !$0.comment.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// Up to `limit` examples for a row key: added ones first, then the built-in ones.
    public static func examples(forKey key: String, limit: Int = 2, extra: [ReferenceExample]? = nil) -> [ReferenceExample] {
        let pool = (extra ?? added) + builtIn
        var out: [ReferenceExample] = []
        for e in pool where ReferenceAreas.itemKey(forName: e.item) == key || e.item == key {
            if !out.contains(e) { out.append(e) }
            if out.count >= limit { break }
        }
        return out
    }

    /// The examples block of the prompt for a room's rows: one or two per kind of row, each with its
    /// ticks, under a plain instruction that they are for style only.
    public static func promptBlock(items: [String], perItem: Int = 2, extra: [ReferenceExample]? = nil) -> String {
        var seen = Set<String>()
        var lines: [String] = []
        for name in items {
            let key = ReferenceAreas.itemKey(forName: name)
            guard seen.insert(key).inserted else { continue }
            // One example a row keeps the request short; walls and floors, the rows most often wrong, get two.
            let n = ["walls", "floor"].contains(key) ? perItem : 1
            for e in examples(forKey: key, limit: n, extra: extra) {
                let ticks = e.ticksText
                lines.append("- \(name): \"\(e.comment)\"" + (ticks.isEmpty ? "" : " (\(ticks))"))
            }
        }
        guard !lines.isEmpty else { return "" }
        return """
        Example comments from a past ingoing report at a DIFFERENT property, for STYLE AND LENGTH ONLY. Never copy their facts \
        (colours, counts, materials, defects or places): describe only what these photos show.
        \(lines.joined(separator: "\n"))
        """
    }
}
