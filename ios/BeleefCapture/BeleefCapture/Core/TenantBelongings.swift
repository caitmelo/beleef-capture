import Foundation

// A lived-in home is full of the tenant's things: boxes, toys, clothes, their own furniture. None of
// it is the property's condition. Things lying about never make a row "Undamaged N"; only the
// property's own surfaces being dirty make it "Clean N" (dirty clothes on a clean floor don't). A
// periodic report mentions the clutter only where it kept something from being inspected, in one
// neutral line: "Some areas obscured by belongings." Pure Foundation, tested with `swift test`.

public enum TenantBelongings {
    /// The tenant's things, as the AI and agents write them.
    static let things = #"(?:personal (?:items|effects|belongings|possessions)|belongings|possessions|tenant'?s? (?:items|furniture|things|goods)|stored (?:items|goods)|boxes|cartons|toys?|clothes(?!\s*line)|clothing|shoes|laundry baskets?|bags?|suitcases?|luggage|furniture|sofas?|couch(?:es)?|armchairs?|mattress(?:es)?|desks?|chairs?|bookshel(?:f|ves)|books|papers|dishes|cables?|cords?|rugs?|bikes?|bicycles?|prams?|strollers?|storage tubs?|piles? of|stacks? of|clutter|cluttered|untidy|messy|household items|ornaments|pot plants?)\b"#

    /// Rubbish left behind is a cleaning matter, unlike belongings.
    static let rubbish = #"\b(?:rubbish|garbage|trash|litter|debris|food scraps|food waste|bin bags?)\b"#

    /// Words that say something could not be seen or reached for them.
    static let blocking = #"\b(?:obscur\w*|block\w*|cover(?:ed|s|ing)?|hidden|hid|hiding|behind|under(?:neath)?|could ?n[o']t be (?:seen|inspected|checked|viewed|accessed)|unable to (?:see|inspect|check|view|access)|not (?:visible|accessible)|restricted|limited (?:view|access)|prevent\w*|stacked against|in front of)\b"#

    public static let obscuredNote = "Some areas obscured by belongings."

    /// True when the text talks about the tenant's things.
    public static func mentions(_ text: String) -> Bool {
        text.lowercased().range(of: #"\b"# + things, options: .regularExpression) != nil
    }

    public static func mentionsRubbish(_ text: String) -> Bool {
        text.lowercased().range(of: rubbish, options: .regularExpression) != nil
    }

    /// The text with the tenant's dirty things put aside: "dirty clothes on the floor" says nothing
    /// about the floor being dirty. Lower case.
    public static func withoutDirtyThings(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: #"\b(?:dirty|soiled|stained|grubby|dusty|greasy)\s+(?:\w+\s+)?"# + things,
                                               with: "belongings", options: .regularExpression)
    }

    /// True when any sentence of the text says belongings kept something from view.
    public static func obscures(_ text: String) -> Bool {
        CommentCleaner.sentences(text).contains(where: blocksInspection)
    }

    /// True for a clause that is about belongings keeping something from view.
    public static func blocksInspection(_ clause: String) -> Bool {
        mentions(clause) && clause.lowercased().range(of: blocking, options: .regularExpression) != nil
    }

    /// A periodic area's note without what it said about the tenant's things: those clauses go, and
    /// where any said they kept something from view, one neutral line says so instead.
    /// `line`: add the neutral line where belongings kept something from view.
    public static func neutralNote(_ note: String, line: Bool = true) -> String {
        let clauses = CommentCleaner.sentences(note)
        guard clauses.contains(where: mentions) else { return note }
        var kept: [String] = []
        var obscured = false
        for clause in clauses {
            guard mentions(clause) else {
                kept.append(clause)
                continue
            }
            if blocksInspection(clause) { obscured = true }
            // "Bench clean and undamaged, with a few dishes beside the sink": the part about the bench stays.
            let parts = clause.components(separatedBy: CharacterSet(charactersIn: ",;"))
            let own = parts.filter { !mentions($0) }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if parts.count > 1, !own.isEmpty, own.count < parts.count {
                kept.append(CommentCleaner.clean(own.joined(separator: ", ")))
            }
        }
        if line, obscured, !kept.contains(obscuredNote) { kept.append(obscuredNote) }
        return kept.joined(separator: " ")
    }
}
