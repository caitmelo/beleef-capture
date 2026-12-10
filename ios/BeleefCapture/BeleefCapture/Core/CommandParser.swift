import Foundation

/// Something to show or hide from the type bar.
public enum PlanToggle: String, Sendable {
    case furniture, fixtures, internalSize, roomSizes
}

/// A plain-English change typed into the editor's type bar.
public enum PlanCommand: Equatable, Sendable {
    case rename(room: String, to: String)
    /// Width runs across the page, depth down it.
    case setWidth(room: String, metres: Double)
    case setDepth(room: String, metres: Double)
    case setSize(room: String, width: Double, depth: Double)
    case toggle(PlanToggle, on: Bool)
    case template(PlanTemplate)
    case undo
    case export
    case site
    /// Put the site plan on the sheet (opens the site plan screen if there isn't one yet).
    case siteOn
    case siteOff
    /// "add two cars in the garage": `item` is a key of `CommandParser.catalogue`.
    case addItems(count: Int, item: String, room: String)
    /// "remove the cars", "take out the beds from Bed 2".
    case removeItems(item: String, room: String?)
    case walkthrough
    /// "close gaps", "join walls": close the gaps the scan left in the walls.
    case closeGaps
    case deleteDoor(room: String)
    /// "straighten all fixtures", "straighten all the kitchenette amenities": fixtures square to their
    /// walls. An empty room means every fixture on this level.
    case straightenFixtures(room: String)
    /// "straighten walls".
    case straightenWalls
    /// "add front door", "add door", "add window": the next tap on a wall places it.
    case addOpening(kind: OpeningKind, front: Bool)
    /// A bare "add": what can be added.
    case addMenu
    /// "split living into kitchen and dining", "divide the living room in two": an open-plan space
    /// gets dividers that are never printed. `names` may be empty.
    case split(room: String, parts: Int, names: [String])
    /// "add a garage section under the stairs": start drawing a section with that name.
    case section(name: String)
    /// A drawn shape or a skylight, by its symbol.
    case shape(symbol: String)
    /// Free text placed on the plan.
    case text(String)
    /// "put a jacuzzi in the bathroom": an add command whose item isn't in the catalogue.
    case unknownItem(count: Int, word: String, room: String)
    case unknown
}

/// Reads what the user typed. Pure and on-device, so it is quick, private and testable.
public enum CommandParser {
    public static let suggestions = [
        "add two cars in the garage",
        "rename Bed 3 to Study",
        "make Living 5.2 m wide",
        "add site plan",
    ]

    public static let help = "Try: add two cars in the garage · rename Bed 3 to Study · make Living 5.2 m wide"

    /// Shown as tappable examples when a sentence isn't understood.
    public static let examples = ["add two cars in the garage", "rename Bed 3 to Study", "make Living 5.2 m wide", "hide furniture"]

    /// The sentence shapes the type bar understands, for the on-device rewrite.
    public static let forms = [
        "rename <room> to <new name>",
        "make <room> <number> m wide",
        "make <room> <number> m deep",
        "make <room> <number> x <number>",
        "add <number> <item> in <room>",
        "remove <item>",
        "remove <item> from <room>",
        "delete <room> door",
        "straighten all fixtures", "straighten all <room> fixtures", "straighten walls",
        "add door", "add front door", "add window",
        "split <room> into <name> and <name>", "split <room> in two", "add a <name> section",
        "show furniture", "hide furniture", "show fixtures", "hide fixtures",
        "show internal size", "hide internal size", "show room sizes", "hide room sizes",
        "add site plan", "remove site plan",
        "black and white", "colour", "3d", "undo", "export", "video", "close gaps",
    ]

    /// Things that can be added by typing. `symbol` is the plan symbol; sizes are in metres.
    public struct CatalogueItem: Sendable, Equatable {
        public var symbol: String
        public var singular: String
        public var plural: String
        public var width: Double
        public var depth: Double
    }

    public static let catalogue: [String: CatalogueItem] = [
        "car": CatalogueItem(symbol: "car.fill", singular: "car", plural: "cars", width: 1.9, depth: 4.3),
        "bed": CatalogueItem(symbol: "bed.double.fill", singular: "bed", plural: "beds", width: 1.53, depth: 2.03),
        "sofa": CatalogueItem(symbol: "sofa.fill", singular: "sofa", plural: "sofas", width: 2.2, depth: 0.9),
        "table": CatalogueItem(symbol: "table.furniture.fill", singular: "table", plural: "tables", width: 1.8, depth: 0.9),
        "desk": CatalogueItem(symbol: "table.furniture.fill", singular: "desk", plural: "desks", width: 1.2, depth: 0.6),
        "chair": CatalogueItem(symbol: "chair.fill", singular: "chair", plural: "chairs", width: 0.5, depth: 0.5),
        "toilet": CatalogueItem(symbol: "toilet.fill", singular: "toilet", plural: "toilets", width: 0.4, depth: 0.7),
        "basin": CatalogueItem(symbol: "sink.fill", singular: "basin", plural: "basins", width: 0.6, depth: 0.45),
        "bath": CatalogueItem(symbol: "bathtub.fill", singular: "bath", plural: "baths", width: 1.7, depth: 0.75),
        "shower": CatalogueItem(symbol: "shower.fill", singular: "shower", plural: "showers", width: 0.9, depth: 0.9),
        "fridge": CatalogueItem(symbol: "refrigerator.fill", singular: "fridge", plural: "fridges", width: 0.9, depth: 0.7),
        "tv": CatalogueItem(symbol: "tv.fill", singular: "TV", plural: "TVs", width: 1.4, depth: 0.3),
        "plant": CatalogueItem(symbol: "tree.fill", singular: "plant", plural: "plants", width: 0.5, depth: 0.5),
        "oven": CatalogueItem(symbol: "oven.fill", singular: "oven", plural: "ovens", width: 0.6, depth: 0.6),
        "dishwasher": CatalogueItem(symbol: "dishwasher.fill", singular: "dishwasher", plural: "dishwashers", width: 0.6, depth: 0.6),
        "cooktop": CatalogueItem(symbol: "stove.fill", singular: "cooktop", plural: "cooktops", width: 0.6, depth: 0.6),
        "washer": CatalogueItem(symbol: "washer.fill", singular: "washer", plural: "washers", width: 0.6, depth: 0.6),
        "dryer": CatalogueItem(symbol: "dryer.fill", singular: "dryer", plural: "dryers", width: 0.6, depth: 0.6),
        "cupboard": CatalogueItem(symbol: "cabinet.fill", singular: "cupboard", plural: "cupboards", width: 1.2, depth: 0.6),
        "robe": CatalogueItem(symbol: "robe.builtin", singular: "robe", plural: "robes", width: 1.8, depth: 0.6),
        "workstation": CatalogueItem(symbol: "workstation.four", singular: "workstation cluster", plural: "workstation clusters", width: 3.0, depth: 1.5),
        "meeting table": CatalogueItem(symbol: "table.meeting", singular: "meeting table", plural: "meeting tables", width: 2.4, depth: 1.1),
        "office chair": CatalogueItem(symbol: "chair.office", singular: "office chair", plural: "office chairs", width: 0.55, depth: 0.55),
        "reception desk": CatalogueItem(symbol: "desk.reception", singular: "reception desk", plural: "reception desks", width: 2.2, depth: 0.8),
        "column": CatalogueItem(symbol: "column.square", singular: "column", plural: "columns", width: 0.4, depth: 0.4),
        "printer": CatalogueItem(symbol: "printer.office", singular: "printer", plural: "printers", width: 0.6, depth: 0.6),
        "server rack": CatalogueItem(symbol: "rack.server", singular: "server rack", plural: "server racks", width: 0.6, depth: 1.0),
        "fireplace": CatalogueItem(symbol: "fireplace.fill", singular: "fireplace", plural: "fireplaces", width: 1.2, depth: 0.5),
        "steps": CatalogueItem(symbol: "steps.level", singular: "set of steps", plural: "steps", width: 1.2, depth: 0.84),
        "zen garden": CatalogueItem(symbol: "garden.zen", singular: "zen garden", plural: "zen gardens", width: 2.0, depth: 1.2),
        "indoor garden": CatalogueItem(symbol: "garden.indoor", singular: "indoor garden", plural: "indoor gardens", width: 2.0, depth: 1.2),
        "wine wall": CatalogueItem(symbol: "wine.wall", singular: "wine wall", plural: "wine walls", width: 2.0, depth: 0.4),
        "water feature": CatalogueItem(symbol: "water.feature", singular: "water feature", plural: "water features", width: 1.5, depth: 0.8),
        "bench": CatalogueItem(symbol: "bench.builtin", singular: "built-in bench", plural: "built-in benches", width: 1.8, depth: 0.5),
        "bar": CatalogueItem(symbol: "bar.builtin", singular: "bar", plural: "bars", width: 2.0, depth: 0.6),
        "island": CatalogueItem(symbol: "bench.island", singular: "island bench", plural: "island benches", width: 2.4, depth: 1.0),
        "kitchen sink": CatalogueItem(symbol: "sink.kitchen", singular: "kitchen sink", plural: "kitchen sinks", width: 0.9, depth: 0.5),
        "double vanity": CatalogueItem(symbol: "vanity.double", singular: "double vanity", plural: "double vanities", width: 1.5, depth: 0.5),
    ]

    /// Words people type for each catalogue item, singular and plural.
    static let itemWords: [String: String] = [
        "car": "car", "cars": "car",
        "bed": "bed", "beds": "bed",
        "sofa": "sofa", "sofas": "sofa", "couch": "sofa", "couches": "sofa", "lounge": "sofa", "lounges": "sofa",
        "table": "table", "tables": "table", "dining table": "table", "dining tables": "table",
        "desk": "desk", "desks": "desk",
        "chair": "chair", "chairs": "chair",
        "toilet": "toilet", "toilets": "toilet", "loo": "toilet", "wc": "toilet",
        "basin": "basin", "basins": "basin", "sink": "basin", "sinks": "basin", "vanity": "basin", "vanities": "basin",
        "bath": "bath", "baths": "bath", "bathtub": "bath", "bathtubs": "bath",
        "shower": "shower", "showers": "shower",
        "fridge": "fridge", "fridges": "fridge",
        "island": "island", "islands": "island", "island bench": "island", "island benches": "island", "kitchen island": "island",
        "kitchen sink": "kitchen sink", "kitchen sinks": "kitchen sink", "double sink": "kitchen sink",
        "double vanity": "double vanity", "double vanities": "double vanity", "twin vanity": "double vanity", "twin basins": "double vanity", "his and hers vanity": "double vanity",
        "tv": "tv", "tvs": "tv", "television": "tv", "televisions": "tv",
        "plant": "plant", "plants": "plant",
        "oven": "oven", "ovens": "oven",
        "dishwasher": "dishwasher", "dishwashers": "dishwasher",
        "cooktop": "cooktop", "cooktops": "cooktop", "stove": "cooktop", "stoves": "cooktop", "hob": "cooktop", "hotplate": "cooktop",
        "washer": "washer", "washers": "washer", "washing machine": "washer", "washing machines": "washer",
        "dryer": "dryer", "dryers": "dryer",
        "cupboard": "cupboard", "cupboards": "cupboard", "cabinet": "cupboard", "cabinets": "cupboard",
        "robe": "robe", "robes": "robe", "wardrobe": "robe", "wardrobes": "robe",
        "workstation": "workstation", "workstations": "workstation", "pod": "workstation", "pods": "workstation",
        "meeting table": "meeting table", "meeting tables": "meeting table", "boardroom table": "meeting table",
        "conference table": "meeting table",
        "office chair": "office chair", "office chairs": "office chair",
        "reception desk": "reception desk", "reception desks": "reception desk", "reception counter": "reception desk",
        "column": "column", "columns": "column", "pillar": "column", "pillars": "column", "post": "column", "posts": "column",
        "printer": "printer", "printers": "printer", "copier": "printer", "copiers": "printer", "photocopier": "printer",
        "server rack": "server rack", "server racks": "server rack", "rack": "server rack", "racks": "server rack",
        "fireplace": "fireplace", "fireplaces": "fireplace", "fire place": "fireplace", "hearth": "fireplace",
        "steps": "steps", "step": "steps", "stairs": "steps",
        "zen garden": "zen garden", "stone garden": "zen garden", "rock garden": "zen garden", "pebble garden": "zen garden",
        "indoor garden": "indoor garden", "garden bed": "indoor garden", "planter": "indoor garden", "planters": "indoor garden",
        "wine wall": "wine wall", "wine rack": "wine wall", "wine racks": "wine wall",
        "water feature": "water feature", "fountain": "water feature", "pond": "water feature",
        "bench": "bench", "benches": "bench", "built-in bench": "bench", "window seat": "bench",
        "bar": "bar", "bars": "bar", "wet bar": "bar",
    ]

    static let numberWords: [String: Int] = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6]

    /// The catalogue key for what was typed ("couches" → "sofa", "chiars" → "chair"), if it's something
    /// that can be added. Small typos are forgiven.
    public static func item(_ word: String) -> String? {
        var w = word.trimmingCharacters(in: .whitespaces).lowercased()
        if w.hasPrefix("the ") { w = String(w.dropFirst(4)) }
        if let exact = itemWords[w] { return exact }
        guard w.count >= 3 else { return nil }
        var best: (key: String, d: Int)?
        for (k, v) in itemWords {
            let d = distance(w, k)
            if best == nil || d < best!.d || (d == best!.d && v < best!.key) { best = (v, d) }
        }
        guard let hit = best, hit.d <= allowance(w) else { return nil }
        return hit.key
    }

    /// The three catalogue items closest to a word the app doesn't know, for "Did you mean…".
    public static func nearestItems(_ word: String, count: Int = 3) -> [String] {
        var w = word.trimmingCharacters(in: .whitespaces).lowercased()
        if w.hasSuffix("s") { w = String(w.dropLast()) }
        return catalogue.keys.sorted { a, b in
            let da = distance(w, a), db = distance(w, b)
            return da == db ? a < b : da < db
        }.prefix(count).map { $0 }
    }

    /// How many slips a word may have: one, or two for words of five letters or more.
    static func allowance(_ word: String) -> Int { word.count >= 5 ? 2 : 1 }

    /// Edit distance where swapping two neighbouring letters counts as one slip.
    public static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var d = [[Int]](repeating: [Int](repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in 0...x.count { d[i][0] = i }
        for j in 0...y.count { d[0][j] = j }
        for i in 1...x.count {
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                d[i][j] = Swift.min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1, j > 1, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] {
                    d[i][j] = Swift.min(d[i][j], d[i - 2][j - 2] + 1)
                }
            }
        }
        return d[x.count][y.count]
    }

    /// Everyday words swapped for the ones the plan uses.
    static let swaps: [(String, String)] = [
        (#"\b(?:a\s+)?couple(?:\s+of)?\b"#, "two"), (#"\b(?:a\s+)?pair\s+of\b"#, "two"), (#"\ba\s+few\b"#, "three"),
        (#"\bvehicles\b"#, "cars"), (#"\bvehicle\b"#, "car"),
        (#"\blounge\s+room\b"#, "living"), (#"\bliving\s+room\b"#, "living"),
        (#"\bmaster\s+bedroom\b"#, "master bed"), (#"\bbedroom\s+(\d)\b"#, "bed $1"),
        (#"\bbathroom\b"#, "bath"), (#"\bensuite\b"#, "ens"), (#"\blaundry\b"#, "l'dry"),
        (#"\bcouches\b"#, "sofas"), (#"\bcouch\b"#, "sofa"),
    ]

    /// "a couple of vehicles in the lounge room" → "two cars in the living".
    public static func normalise(_ text: String) -> String {
        var out = text.lowercased()
        for (pattern, replacement) in swaps {
            out = out.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return out
    }

    private static let unit = #"(?:m|mm|metres?|meters?)?"#

    public static func parse(_ raw: String) -> PlanCommand {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .unknown }
        let low = normalise(text)

        if let command = straightenCommand(low) { return command }
        if let g = match(#"^(?:add|put|place|insert|new)\s+(?:a\s+|an\s+|the\s+|some\s+)?(front\s+|entry\s+|back\s+|main\s+|side\s+)?(?:new\s+|swinging\s+|swing\s+|hinged\s+|normal\s+)?(doors?|dor|windows?|windo)$"#, low) {
            return .addOpening(kind: g[1].hasPrefix("win") ? .window : .door, front: !g[0].isEmpty)
        }
        if match(#"^(?:add|new|insert)$"#, low) != nil { return .addMenu }

        if let g = match(#"^(?:add|draw|make)\s+(?:a\s+|an\s+)?(rectangle|box|square|shape|circle|ellipse|oval|line|skylight)$"#, low) {
            switch g[0] {
            case "circle", "ellipse", "oval": return .shape(symbol: "shape.ellipse")
            case "line": return .shape(symbol: "shape.line")
            case "skylight": return .shape(symbol: "skylight")
            default: return .shape(symbol: "shape.rect")
            }
        }
        if let g = match(#"^(?:add|write|put)\s+(?:the\s+)?(?:text|label|words?)\s+(.+)$"#, text) {
            let words = g[0].trimmingCharacters(in: CharacterSet(charactersIn: " \"'“”"))
            if !words.isEmpty { return .text(words) }
        }
        if let g = match(#"^(?:add|draw|make|mark)\s+(?:a\s+|an\s+|the\s+)?(?:(\w+)\s+)?section\b.*$"#, low) {
            let word = g[0].isEmpty || ["new", "a", "an"].contains(g[0]) ? "Garage" : splitName(g[0])
            return .section(name: Floor.sectionNames.first { $0.name.lowercased() == word.lowercased() }?.name ?? word)
        }
        if let g = match(#"^(?:split|divide|separate)\s+(?:up\s+)?(?:the\s+)?(.+?)\s+(?:in|into)\s+(.+)$"#, low) {
            let counts = ["two": 2, "2": 2, "half": 2, "halves": 2, "three": 3, "3": 3, "thirds": 3, "four": 4, "4": 4]
            let what = g[1].trimmingCharacters(in: .whitespaces)
            if let n = counts[what] ?? counts[what.replacingOccurrences(of: " parts", with: "").replacingOccurrences(of: " rooms", with: "")] {
                return .split(room: g[0], parts: n, names: [])
            }
            let names = what.replacingOccurrences(of: " and ", with: ",").replacingOccurrences(of: "&", with: ",")
                .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                .map { $0.hasPrefix("a ") ? String($0.dropFirst(2)) : $0 }
                .filter { !$0.isEmpty }.map { splitName($0) }
            if names.count >= 2, names.count <= 4 { return .split(room: g[0], parts: names.count, names: names) }
        }
        if let g = match(#"^(?:split|divide)\s+(?:up\s+)?(?:the\s+)?(.+)$"#, low) {
            return .split(room: g[0], parts: 2, names: [])
        }
        if let g = match(#"^(?:rename|call|change|name)\s+(.+?)\s+(?:to|as)\s+(.+)$"#, text) {
            return .rename(room: g[0], to: g[1].trimmingCharacters(in: .whitespaces))
        }
        if let g = match(#"^(?:make|set)\s+(.+?)\s+(?:to\s+)?([\d.,]+)\s*\#(unit)\s*(?:x|by|×)\s*([\d.,]+)\s*\#(unit)$"#, low),
           let w = metres(g[1]), let d = metres(g[2]) {
            return .setSize(room: g[0], width: w, depth: d)
        }
        if let g = match(#"^(?:make|set)\s+(.+?)\s+(?:to\s+)?([\d.,]+)\s*\#(unit)\s+(wide|width|long|length|deep|depth)$"#, low),
           let v = metres(g[1]) {
            return g[2].hasPrefix("wid") ? .setWidth(room: g[0], metres: v) : .setDepth(room: g[0], metres: v)
        }
        if match(#"^(?:add|show|turn on)\s+(?:a\s+|the\s+)?site(?:\s+plan)?$"#, low) != nil { return .siteOn }
        if match(#"^(?:remove|hide|turn off)\s+(?:the\s+)?site(?:\s+plan)?$"#, low) != nil { return .siteOff }
        if let g = match(#"^(hide|show|turn off|turn on|remove|add)\s+(?:the\s+)?(furniture|fixtures|internal size|area|sizes|room sizes)$"#, low) {
            let on = ["show", "turn on", "add"].contains(g[0])
            let what: PlanToggle
            switch g[1] {
            case "furniture": what = .furniture
            case "fixtures": what = .fixtures
            case "internal size", "area": what = .internalSize
            default: what = .roomSizes
            }
            return .toggle(what, on: on)
        }
        if let g = match(#"^(?:add|put|place)\s+(?:(a|an|one|two|three|four|five|six|\d+)\s+)?(.+?)\s+(?:in|into|to)\s+(?:the\s+)?(.+)$"#, low),
           !g[1].contains("site") {
            let count = min(max(g[0].isEmpty ? 1 : (numberWords[g[0]] ?? Int(g[0]) ?? 1), 1), 20)
            if let key = item(g[1]) { return .addItems(count: count, item: key, room: g[2]) }
            return .unknownItem(count: count, word: g[1], room: g[2])
        }
        if let g = match(#"^(?:delete|remove)\s+(?:the\s+)?(.+?)\s+door$"#, low) { return .deleteDoor(room: g[0]) }
        if let g = match(#"^(?:remove|delete|take out)\s+(?:all\s+)?(?:the\s+)?(.+?)(?:\s+(?:from|in)\s+(?:the\s+)?(.+))?$"#, low),
           let key = item(g[0]) {
            return .removeItems(item: key, room: g[1].isEmpty ? nil : g[1])
        }
        if match(#"^(black and white|b&w|bw|mono|monochrome)"#, low) != nil { return .template(.mono) }
        if match(#"^colou?r"#, low) != nil { return .template(.colour) }
        if low.hasPrefix("3d") { return .template(.iso3D) }
        if low.hasPrefix("undo") { return .undo }
        if match(#"^(?:close|join|fix|fill)\s+(?:up\s+)?(?:the\s+|all\s+)?(?:red\s+)?(?:gaps?|walls?|rooms?)$"#, low) != nil { return .closeGaps }
        if match(#"^(export|pdf|png|share)"#, low) != nil { return .export }
        if low.contains("site") { return .site }
        if match(#"(walk|video|tour)"#, low) != nil { return .walkthrough }
        return .unknown
    }

    /// "straighten all fixtures", "straighten all the kitchenette amenities", "straighten walls", "square up
    /// the cupboards in the bath". Nil when it isn't one of those.
    static func straightenCommand(_ low: String) -> PlanCommand? {
        guard let g = match(#"^(?:straighten|straigten|straighen|strighten|straigthen|square\s+up|line\s+up|align)(?:\s+(.*))?$"#, low) else { return nil }
        var rest = g[0].trimmingCharacters(in: .whitespaces)
        for prefix in ["up ", "all of ", "all ", "of ", "everything in ", "everything "] where rest.hasPrefix(prefix) {
            rest = String(rest.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        if rest.hasPrefix("the ") { rest = String(rest.dropFirst(4)) }
        if rest.hasPrefix("all ") { rest = String(rest.dropFirst(4)) }
        let nouns = #"(?:amenities|amenity|fixtures?|fittings?|joinery|cupboards?|appliances?|sanitaryware|things|items|furniture)"#
        if rest.isEmpty || rest == "wall" || rest == "walls" { return .straightenWalls }
        // "fixtures in the kitchenette"
        if let h = match("^" + nouns + #"\s+(?:in|of|on|from)\s+(?:the\s+)?(.+)$"#, rest) { return .straightenFixtures(room: h[0]) }
        // "kitchenette amenities", "the amenities"
        let stripped = rest.replacingOccurrences(of: #"\s*"# + nouns + "$", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        if stripped != rest { return .straightenFixtures(room: stripped) }
        // "kitchenette": a room, not a noun
        return .straightenFixtures(room: rest)
    }

    /// Every room a typed name could mean: "kitchenette" finds Kitchenette 1 and Kitchenette 2.
    public static func findRooms(_ query: String, in floor: Floor) -> [Room] {
        var q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if q.hasPrefix("the ") { q = String(q.dropFirst(4)) }
        if q.hasSuffix(" room") { q = String(q.dropLast(5)) }
        guard !q.isEmpty else { return [] }
        let named = floor.rooms.filter { r in
            let n = r.name.lowercased()
            return q.count >= 3 && (n == q || n.hasPrefix(q) || n.contains(q))
        }
        if !named.isEmpty { return named }
        if let one = findRoom(query, in: floor) { return [one] }
        return []
    }

    /// Several changes typed in one message ("remove cupboards, remove stairs, add swinging doors"), as
    /// one command each. Split at new lines, semicolons, commas (not "5,2") and full stops (not "5.2");
    /// a part that isn't understood is split again at "and" or "then" when that gives commands that are.
    /// A comma inside a command that takes a list ("split living into kitchen, dining and lounge", text
    /// to add) stays with it. One command comes back as one part.
    public static func pieces(_ raw: String) -> [String] {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let marked = text
            .replacingOccurrences(of: #"\.(?=\s|$)"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #";|(?<!\d),|,(?!\d)"#, with: "\n", options: .regularExpression)
        func clean(_ s: Substring) -> String {
            s.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: #"^(?:and\s+then|and|then|also|plus)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespaces)
        }
        func known(_ s: String) -> Bool {
            switch parse(s) {
            case .unknown, .unknownItem: return false
            default: return true
            }
        }
        var parts: [String] = []
        for chunk in marked.split(separator: "\n") {
            let piece = clean(chunk)
            guard !piece.isEmpty else { continue }
            if let last = parts.last, !known(piece) {
                switch parse(last + ", " + piece) {
                case .split, .text:
                    parts[parts.count - 1] = last + ", " + piece
                    continue
                default: break
                }
            }
            parts.append(piece)
        }
        var out: [String] = []
        for part in parts {
            if known(part) {
                out.append(part)
                continue
            }
            let subs = part.replacingOccurrences(of: #"\s+(?:and\s+then|and|then|&)\s+"#, with: "\n",
                                                 options: [.regularExpression, .caseInsensitive])
                .split(separator: "\n").map { clean($0) }.filter { !$0.isEmpty }
            if subs.count > 1, subs.contains(where: known) { out += subs } else { out.append(part) }
        }
        return out
    }

    /// "5.2" → 5.2 m; "5200" → 5.2 m (whole numbers of 100 or more are millimetres); "5,2" works too.
    public static func metres(_ s: String) -> Double? {
        let cleaned = s.replacingOccurrences(of: ",", with: ".")
        guard let v = Double(cleaned), v > 0 else { return nil }
        return v >= 100 ? v / 1000 : v
    }

    /// Finds a room by what the user called it: exact name, the start of a name, anywhere in one, its
    /// type, and finally a near miss ("garge" → Garage). Tries the words as typed, then everyday
    /// words swapped for plan ones ("lounge room" → Living).
    public static func findRoom(_ query: String, in floor: Floor) -> Room? {
        let raw = query.trimmingCharacters(in: .whitespaces).lowercased()
        var tried: [String] = []
        for candidate in [raw, normalise(raw)] {
            var q = candidate
            if q.hasPrefix("the ") { q = String(q.dropFirst(4)) }
            if q.hasSuffix(" room") { q = String(q.dropLast(5)) }
            q = q.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty, !tried.contains(q) else { continue }
            tried.append(q)
            let rooms = floor.rooms
            if let exact = rooms.first(where: { $0.name.lowercased() == q }) { return exact }
            if q.count >= 3 {
                if let starts = rooms.first(where: { $0.name.lowercased().hasPrefix(q) }) { return starts }
                if let inside = rooms.first(where: { $0.name.lowercased().contains(q) }) { return inside }
            }
            if let byType = rooms.first(where: { $0.kind.title.lowercased() == q || $0.kind.planLabel.lowercased() == q }) {
                return byType
            }
            // "l'dry" for a room called Laundry, "living" for one called Lounge. Not for numbered rooms.
            let numbered = q.contains(where: { $0.isNumber })
            if !numbered, let kind = PlanNames.kind(forName: q), let byKind = rooms.first(where: { $0.kind == kind }) {
                return byKind
            }
        }
        // Near misses.
        var best: (room: Room, d: Int)?
        for q in tried where q.count >= 3 {
            for room in floor.rooms where !room.name.isEmpty {
                let d = distance(q, room.name.lowercased())
                if d <= allowance(q), best == nil || d < best!.d { best = (room, d) }
            }
        }
        return best?.room
    }

    /// "kitchen" → "Kitchen", "bath" → "Bath": a typed part name as it is printed.
    static func splitName(_ word: String) -> String {
        if let hit = PlanNames.common.first(where: { $0.name.lowercased() == word }) { return hit.name }
        return word.prefix(1).uppercased() + word.dropFirst()
    }

    private static func match(_ pattern: String, _ text: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = re.firstMatch(in: text, range: range) else { return nil }
        var groups: [String] = []
        for i in 1..<max(1, m.numberOfRanges) {
            guard let r = Range(m.range(at: i), in: text) else { groups.append(""); continue }
            groups.append(String(text[r]))
        }
        return groups
    }
}

extension Floor {
    /// Makes a room a set size across the page (`horizontal`) or down it by sliding its far side.
    /// Like dragging its far wall: everything beyond moves too, and the room keeps its shape.
    @discardableResult
    public mutating func setRoomExtent(_ roomID: UUID, horizontal: Bool, to target: Double) -> Bool {
        guard target >= 0.3, let room = rooms.first(where: { $0.id == roomID }) else { return false }
        let poly = polygon(of: room)
        guard poly.count >= 3 else { return false }
        let values = poly.map { horizontal ? $0.x : $0.y }
        let current = values.max()! - values.min()!
        let delta = target - current
        if abs(delta) < 0.0005 { return true }

        // The far side of the room slides in or out and the near side stays where it is. Walls
        // keep their angles, so the room keeps its shape whatever shape it is.
        let axis = horizontal ? Point2(1, 0) : Point2(0, 1)
        let lo = values.min()!, hi = values.max()!
        var far = Set<UUID>(), near = Set<UUID>()
        for id in room.vertexIDs {
            guard let p = point(id) else { continue }
            let c = horizontal ? p.x : p.y
            if c >= hi - 0.05 { far.insert(id) }
            if c <= lo + 0.05 { near.insert(id) }
        }
        guard !far.isEmpty, let any = far.first.flatMap({ point($0) }) else { return false }
        let pivot = horizontal ? Point2(hi, any.y) : Point2(any.x, hi)
        slide(from: far, holding: near, pivot: pivot, outward: axis, by: delta)
        // Check it landed: if the far side could not move cleanly, say so and let the caller undo.
        let after = polygon(of: room).map { horizontal ? $0.x : $0.y }
        guard let newLo = after.min(), let newHi = after.max() else { return false }
        return abs((newHi - newLo) - target) < 0.02
    }

    /// Sets the two numbers printed in the middle of a room (length × width, the bigger one first as
    /// drawn). The room's far sides slide to match and the label then reads exactly what was typed.
    @discardableResult
    public mutating func setRoomSize(_ roomID: UUID, length: Double?, width: Double?) -> Bool {
        guard let room = rooms.first(where: { $0.id == roomID }) else { return false }
        let poly = polygon(of: room)
        guard poly.count >= 3, let measured = Geometry.orientedExtents(poly) else { return false }
        let xs = poly.map(\.x), ys = poly.map(\.y)
        let ex = xs.max()! - xs.min()!, ey = ys.max()! - ys.min()!
        guard ex > 0.01, ey > 0.01, measured.length > 0.01, measured.width > 0.01 else { return false }
        // Which way across the page the longer side runs.
        let lengthIsHorizontal = ex >= ey
        // A hand-drawn section has no walls and shares its corners with nothing: it is stretched on
        // its own, from its top-left corner, and nothing else on the plan moves.
        if room.isSection {
            let targetX = lengthIsHorizontal ? (length ?? ex) : (width ?? ex)
            let targetY = lengthIsHorizontal ? (width ?? ey) : (length ?? ey)
            guard targetX > 0.2, targetY > 0.2, targetX < 200, targetY < 200 else { return false }
            let minX = xs.min()!, minY = ys.min()!
            for vid in room.vertexIDs {
                guard let vi = vertexIndex(vid) else { continue }
                let pos = vertices[vi].position
                vertices[vi].position = Point2(minX + (pos.x - minX) * targetX / ex, minY + (pos.y - minY) * targetY / ey)
            }
            if let i = rooms.firstIndex(where: { $0.id == roomID }) {
                rooms[i].typedSize = [max(targetX, targetY), min(targetX, targetY)]
            }
            return true
        }
        // The sizes typed are inside sizes: wall face to wall face. Where the scan measured a wall's
        // thickness, the wall lines sit that much further apart than the faces.
        let inside = Geometry.orientedExtents(insidePolygon(of: room)) ?? measured
        let lengthAllowance = max(0, measured.length - inside.length)
        let widthAllowance = max(0, measured.width - inside.width)
        var ok = true
        if let length {
            let page = lengthIsHorizontal ? ex : ey
            ok = setRoomExtent(roomID, horizontal: lengthIsHorizontal, to: (length + lengthAllowance) * page / measured.length) && ok
        }
        if let width {
            let page = lengthIsHorizontal ? ey : ex
            ok = setRoomExtent(roomID, horizontal: !lengthIsHorizontal, to: (width + widthAllowance) * page / measured.width) && ok
        }
        if ok, let i = rooms.firstIndex(where: { $0.id == roomID }) {
            rooms[i].typedSize = [length ?? inside.length, width ?? inside.width]
        }
        return ok
    }

    /// Adds `count` of a catalogue item inside a room, in rows from its top-left inside corner.
    /// Returns how many were placed.
    @discardableResult
    public mutating func addItems(_ key: String, count: Int, in roomID: UUID) -> Int {
        guard let item = CommandParser.catalogue[key], count > 0,
              let room = rooms.first(where: { $0.id == roomID }) else { return 0 }
        let poly = polygon(of: room)
        guard poly.count >= 3 else { return 0 }
        let xs = poly.map(\.x), ys = poly.map(\.y)
        let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!
        let gap = 0.35
        var x = minX + gap, y = minY + gap
        // "add 3 steps": one set of steps with three treads, not three sets.
        if item.symbol == LevelSteps.symbol {
            let treads = max(1, min(8, count))
            let depth = Double(treads) * LevelSteps.treadDepth
            icons.append(PlacedIcon(symbol: item.symbol, position: Point2(x + item.width / 2, y + depth / 2),
                                    width: item.width, depth: depth))
            return 1
        }
        for _ in 0..<count {
            if x + item.width > maxX - 0.2, x > minX + gap {
                x = minX + gap
                y += item.depth + gap
            }
            icons.append(PlacedIcon(symbol: item.symbol, position: Point2(x + item.width / 2, y + item.depth / 2),
                                    width: item.width, depth: item.depth))
            x += item.width + gap
        }
        return count
    }

    /// Removes icons of a catalogue item, only those inside the given room if there is one. Returns how many.
    @discardableResult
    public mutating func removeItems(_ key: String, in roomID: UUID?) -> Int {
        guard let item = CommandParser.catalogue[key] else { return 0 }
        let poly = roomID.flatMap { id in rooms.first { $0.id == id } }.map { polygon(of: $0) }
        let before = icons.count
        // "Remove stairs" means the plan's stairs as well as a set of steps.
        let stairs = key == "steps"
        icons.removeAll { icon in
            (icon.symbol == item.symbol || (stairs && icon.symbol.hasPrefix("stairs")))
                && (poly.map { Geometry.contains($0, icon.position) } ?? true)
        }
        return before - icons.count
    }

    /// Removes the door on one of the room's walls nearest its middle.
    @discardableResult
    public mutating func deleteDoor(in roomID: UUID) -> Bool {
        guard let room = rooms.first(where: { $0.id == roomID }) else { return false }
        let ids = room.vertexIDs
        var roomWalls = Set<UUID>()
        for i in ids.indices {
            let u = ids[i], v = ids[(i + 1) % ids.count]
            for w in walls where (w.start == u && w.end == v) || (w.start == v && w.end == u) { roomWalls.insert(w.id) }
        }
        let c = Geometry.centroid(polygon(of: room))
        let doors = openings.filter { roomWalls.contains($0.wallID) && [.door, .doubleDoor, .slidingDoor].contains($0.kind) }
        guard let nearest = doors.min(by: { (center(of: $0) ?? c).distance(to: c) < (center(of: $1) ?? c).distance(to: c) }) else {
            return false
        }
        openings.removeAll { $0.id == nearest.id }
        return true
    }
}
