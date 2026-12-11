import Foundation

// Comments in the reference report's style, and ticks that agree with them. The AI names the kinds
// of defect it sees for each item and writes two to four plain sentences about the item; here the
// defects named in a comment are read back (minding "no visible cracks"), the ticks are made to
// agree (a defect in the comment means the matching tick is N), and the text is cleaned of the
// stray ", ." gaps and empty clauses models leave. Pure Foundation, tested with `swift test`.

/// A kind of defect, and the tick it takes to N.
public enum DefectType: String, Codable, CaseIterable, Sendable {
    case scratch, scuff, stain, chip, peeling, crack, mould, missingPart, hole, dent, tear, marks, dirt, broken, notWorking

    /// The words the AI is asked to use, as the prompt lists them.
    public static let promptWords = ["scratch", "scuff", "stain", "chip", "peeling", "crack", "mould", "missing part",
                                     "hole", "dent", "tear", "marks", "dirt", "broken", "not working"]

    /// Which tick a defect of this kind makes N.
    public enum Tick: Sendable { case clean, undamaged, working }

    public var tick: Tick {
        switch self {
        case .stain, .mould, .marks, .dirt: return .clean
        case .notWorking: return .working
        default: return .undamaged
        }
    }

    /// Reads the AI's word for a defect ("scuffs", "Missing part", "none visible" is nil).
    public init?(word: String) {
        let w = word.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if w.isEmpty || w.contains("none") || w == "no" { return nil }
        let table: [(String, DefectType)] = [
            ("not work", .notWorking), ("faulty", .notWorking), ("missing", .missingPart), ("scratch", .scratch), ("scuff", .scuff),
            ("stain", .stain), ("chip", .chip), ("peel", .peeling), ("crack", .crack), ("mould", .mould), ("mold", .mould),
            ("hole", .hole), ("dent", .dent), ("tear", .tear), ("torn", .tear), ("mark", .marks), ("spot", .marks),
            ("dirt", .dirt), ("dust", .dirt), ("grime", .dirt), ("cobweb", .dirt), ("broken", .broken), ("damage", .broken),
        ]
        guard let hit = table.first(where: { w.contains($0.0) }) else { return nil }
        self = hit.1
    }
}

/// Reads which defects a comment names, minding negations: "no visible cracks, chips, or stains"
/// names none; "scuff marks near the skirting. No other damage" names a scuff.
public enum DefectReader {
    /// Each pattern with the defect it means, longest first so "scuff marks" is a scuff, not marks too.
    static let patterns: [(String, DefectType)] = [
        (#"\b(?:not|isn't|doesn't|does not|won't|no longer)\s+(?:be\s+)?(?:work\w*|function\w*|operat\w*)\b"#, .notWorking),
        (#"\b(?:faulty|inoperable|blown (?:globe|bulb)s?)\b"#, .notWorking),
        (#"\bscuff(?:s|ed|ing)?(?:\s+marks?)?\b"#, .scuff),
        (#"\bscratch(?:es|ed|ing)?(?:\s+marks?)?\b"#, .scratch),
        (#"\bmissing\b"#, .missingPart),
        (#"\bchip(?:s|ped|ping)?\b"#, .chip),
        (#"\bpeel(?:s|ed|ing)?\b"#, .peeling),
        (#"\bcrack(?:s|ed|ing)?\b"#, .crack),
        (#"\bmou?ld(?:y)?\b"#, .mould),
        (#"\bholes?\b"#, .hole),
        (#"\bdent(?:s|ed)?\b"#, .dent),
        (#"\b(?:tears?|torn|ripped|rips?)\b"#, .tear),
        (#"\bstain(?:s|ed|ing)?\b"#, .stain),
        (#"\b(?:marks?|marked|spots?|smudges?|scuffs)\b"#, .marks),
        (#"\b(?:dirt|dirty|dust|dusty|grime|grimy|grease|greasy|cobwebs?|residue|soiled|grubby)\b"#, .dirt),
        (#"\b(?:broken|damaged|cracked|bent|gouge[sd]?|burns?|burnt)\b"#, .broken),
        // "Loose" is damage to a loose handle or tile, not to the floor under loose cables.
        (#"\bloose\b(?!\s+(?:\w+\s+)?"# + DefectReader.lyingAbout + #")"#, .broken),
    ]

    /// Things that lie about on or in front of an item: "loose" with these is no defect of the item.
    static let lyingAbout = #"(?:cables?|cords?|leads?|wires?|wiring|items?|objects?|papers?|boxes|rolls?|rugs?|mats?|furniture|belongings|rubbish|debris|toys?|bags?|clothes|clothing|stock|chairs?)\b"#

    /// Words that, earlier in the same clause, say the defects after them are not there.
    static let negation = #"\b(?:no|not|without|free of|free from|nor|none|nothing|never|any signs? of)\b"#

    /// The defects the comment says are there.
    public static func defects(in comment: String) -> Set<DefectType> {
        var out = Set<DefectType>()
        // Clauses: sentences, and the parts either side of "but" or a semicolon.
        // "Dirty clothes on the floor": the tenant's things, not the floor.
        let clauses = TenantBelongings.withoutDirtyThings(comment)
            // Ordinary use is not a defect: "fair wear and tear", "general wear".
            .replacingOccurrences(of: #"\b(?:fair\s+)?wear\s+and\s+tear\b"#, with: "wear", options: .regularExpression)
            .replacingOccurrences(of: #"\bbut\b|;|\.(?:\s|$)"#, with: "|", options: .regularExpression)
            .split(separator: "|").map(String.init)
        for clause in clauses {
            var text = clause
            // Everything after a negation in the clause is negated ("no visible cracks, chips, or stains").
            if let neg = text.range(of: negation, options: .regularExpression) {
                // "Not working" names a defect even though it starts with "not".
                let tail = String(text[neg.lowerBound...])
                if tail.range(of: patterns[0].0, options: .regularExpression)?.lowerBound == tail.startIndex {
                    out.insert(.notWorking)
                }
                text = String(text[..<neg.lowerBound])
            }
            for (pattern, defect) in patterns {
                guard text.range(of: pattern, options: .regularExpression) != nil else { continue }
                out.insert(defect)
                text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
            }
        }
        // "Damaged" alongside a named defect says nothing more.
        if out.count > 1 { out.remove(.broken) }
        return out
    }

    /// What the comment says the ticks are: N for a defect named, Y where it says clean or intact
    /// and names nothing against it. Nil where it says nothing either way.
    public static func ticks(_ comment: String) -> (clean: Bool?, undamaged: Bool?, working: Bool?) {
        let found = defects(in: comment)
        let lower = " " + comment.lowercased() + " "
        func says(_ pattern: String) -> Bool { lower.range(of: pattern, options: .regularExpression) != nil }
        var clean: Bool?, undamaged: Bool?, working: Bool?
        if found.contains(where: { $0.tick == .clean }) { clean = false } else if says(#"\b(clean|tidy|spotless)\b"#) { clean = true }
        if found.contains(where: { $0.tick == .undamaged }) {
            undamaged = false
        } else if says(#"\b(intact|undamaged|good condition|good order|sound|no visible (damage|defects)|well maintained)\b"#) {
            undamaged = true
        }
        if found.contains(.notWorking) {
            working = false
        } else if says(#"\b(working|works|functional|functioning|operational|illuminated|switched on|turned on)\b"#) {
            working = true
        }
        return (clean, undamaged, working)
    }
}

/// Tidies a comment: no ", ." or ", ," gaps, no empty clauses, no first person or talk of photos,
/// one space between words, a capital at the start of each sentence and a full stop at the end.
public enum CommentCleaner {
    /// `fullStop`: end with a full stop (comments written as sentences); a few words are left without one.
    public static func clean(_ raw: String, fullStop: Bool = true) -> String {
        var t = raw.replacingOccurrences(of: "\n", with: " ")
        // References to the photos: the reference never says "in Photo 3".
        t = t.replacingOccurrences(of: #"(?i)\s*\((?:see\s+)?(?:photos?|images?)\s*[\d,\s&and]+\)"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?i)\s*\b(?:as\s+)?(?:seen|shown|visible)?\s*in\s+(?:photos?|images?)\s+\d+(?:\s*(?:,|and|&)\s*\d+)*"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?i)\b(?:photos?|images?)\s+\d+(?:\s*(?:,|and|&)\s*\d+)*\s+(?:shows?|shown)\s+"#, with: "", options: .regularExpression)
        // First person to third: "I can see" / "I noticed" are dropped.
        t = t.replacingOccurrences(of: #"(?i)\bI\s+(?:can\s+)?(?:see|saw|notice[d]?|observed?)\s+(?:that\s+)?"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        // Gaps: ", ." → ".", ", ," → ",", " ." → ".", "( )" gone, empty "and ." clauses.
        t = t.replacingOccurrences(of: #"\(\s*\)"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+([,.;:!?])"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?i)[,;:]\s*(?:and|or|with|including)?\s*([.!?])"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?i)\s+(?:and|or|with|including|of|the)\s*([.!?])"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"([,;:])\s*[,;:]+"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\.{2,}"#, with: ".", options: .regularExpression)
        t = t.replacingOccurrences(of: #"([.!?])\s*[,;:]+"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"([,;:.!?])(?=[A-Za-z])"#, with: "$1 ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-").union(.whitespaces))
        guard !t.isEmpty else { return "" }
        // A capital at the start of every sentence.
        var out = ""
        var capital = true
        for ch in t {
            if capital, ch.isLetter {
                out.append(contentsOf: String(ch).uppercased())
                capital = false
            } else {
                out.append(ch)
                if ".!?".contains(ch) { capital = true } else if !ch.isWhitespace { capital = false }
            }
        }
        if fullStop, let last = out.last, !".!?".contains(last) { out += "." }
        return out
    }

    /// The comment's sentences.
    public static func sentences(_ text: String) -> [String] {
        text.replacingOccurrences(of: #"([.!?])\s+"#, with: "$1|", options: .regularExpression)
            .split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// At most `max` sentences, as the reference keeps them (2 to 4).
    public static func limited(_ text: String, max: Int = 4) -> String {
        let list = sentences(text)
        return list.count <= max ? text : list.prefix(max).joined(separator: " ")
    }

    /// True for a comment written as sentences (the reference style) rather than a few words.
    public static func isSentences(_ text: String) -> Bool {
        text.count > 60 || sentences(text).count > 1
    }
}

/// Makes a finding's ticks agree with what it says: every defect named (in the comment or in the
/// AI's list) puts its tick to N. A tick is never turned to Y here.
public enum TickConsistency {
    /// The tenant's things are never the property's condition. "Undamaged N" is only for damage to the
    /// item itself: when no damage is named for it (by the AI or in the comment) and the comment talks
    /// about things lying on or in front of it (cables, boxes, toys, clothes, the tenant's furniture),
    /// the N was for those things: Y where the comment says the item is intact, otherwise left blank.
    /// "Clean N" is only for the property's own surfaces being dirty: an N explained only by clutter
    /// (no dirt, stain, mould or marks named on the item, no rubbish left) goes the same way.
    public static func clutterIsNotDamage(_ f: InspectionFinding) -> InspectionFinding {
        guard let c = f.comment, TenantBelongings.mentions(c) else { return f }
        let listed = (f.defects ?? []).compactMap { DefectType(word: $0) }
        let named = DefectReader.defects(in: c)
        let said = DefectReader.ticks(c)
        var out = f
        if f.undamaged == false, !listed.contains(where: { $0.tick == .undamaged }), !named.contains(where: { $0.tick == .undamaged }) {
            out.undamaged = said.undamaged == true ? true : nil
        }
        // "Dirt" listed by the AI for a cluttered room is the clutter; a stain, mould or marks it saw are not.
        if f.clean == false, !named.contains(where: { $0.tick == .clean }),
           !listed.contains(where: { $0.tick == .clean && $0 != .dirt }), !TenantBelongings.mentionsRubbish(c) {
            out.clean = said.clean == true ? true : nil
            if let d = out.defects { out.defects = d.filter { DefectType(word: $0) != .dirt } }
        }
        return out
    }

    public static func apply(_ f: InspectionFinding, itemName: String? = nil) -> InspectionFinding {
        var out = f
        var defects = Set((f.defects ?? []).compactMap { DefectType(word: $0) })
        if let c = f.comment { defects.formUnion(DefectReader.defects(in: c)) }
        if defects.contains(where: { $0.tick == .clean }) { out.clean = false }
        if defects.contains(where: { $0.tick == .undamaged }) { out.undamaged = false }
        if defects.contains(.notWorking) { out.working = false }
        out.defects = defects.isEmpty ? (f.defects == nil ? nil : []) : defects.map(\.rawValue).sorted()
        return out
    }

    /// True when the ticks and the comment agree: no defect named with its tick left Y or blank.
    public static func agrees(_ f: InspectionFinding) -> Bool {
        let defects = DefectReader.defects(in: f.comment ?? "").union((f.defects ?? []).compactMap { DefectType(word: $0) })
        // A few marks named in the comment leave the row clean (see `MinorMarks`).
        let minor = f.clean == true && MinorMarks.onlyMinorMarks(comment: f.comment ?? "", defects: f.defects, item: f.item)
        if defects.contains(where: { $0.tick == .clean }), f.clean != false, !minor { return false }
        if defects.contains(where: { $0.tick == .undamaged }), f.undamaged != false { return false }
        if defects.contains(.notWorking), f.working != false { return false }
        return true
    }
}

extension ConditionReport {
    /// Rows the AI was not confident about: listed in the completeness line, marked "check".
    public func isCheck(_ item: ReportItem) -> Bool { capture?.checkItems?.contains(item.id.uuidString) == true }

    public mutating func setCheck(_ on: Bool, item id: UUID) {
        captureEdit { $0.checkItems = ConditionReport.toggled($0.checkItems, id.uuidString, on: on) }
    }

    public var checkCount: Int {
        let ids = Set(capture?.checkItems ?? [])
        guard !ids.isEmpty else { return 0 }
        return rooms.reduce(0) { $0 + $1.items.filter { ids.contains($0.id.uuidString) }.count }
    }

    /// "Filled 96% · 3 rows to check · 2 for the AI to check", the AI's doubts listed quietly after.
    public var completenessLine: String {
        let n = checkCount
        return n == 0 ? fillLine : fillLine + " · \(n) marked check"
    }

    /// The defects the AI named for a row.
    public func defects(of item: ReportItem) -> [String] { capture?.defects?[item.id.uuidString] ?? [] }

    /// What the AI said beyond the ticks and the comment: the kinds of defect, and rows it was not
    /// sure about. Called after the findings are on the report.
    public mutating func recordAIExtras(_ findings: [InspectionFinding]) {
        for f in findings {
            guard let r = roomIndex(named: f.room), let i = itemIndex(named: f.item, inRoom: r) else { continue }
            let id = rooms[r].items[i].id
            if let d = f.defects {
                captureEdit { c in
                    var map = c.defects ?? [:]
                    map[id.uuidString] = d.isEmpty ? nil : d
                    c.defects = map.isEmpty ? nil : map
                }
            }
            if f.lowConfidence == true { setCheck(true, item: id) }
        }
    }
}

extension ConditionReport {
    /// Rows the reference report has a Keys column for: doors, windows, the garage door, gates, the letterbox and the shed.
    static let keyRows: Set<String> = ["door", "windows", "garageDoor", "gateFence", "letterbox", "shed"]

    public static func asksKeys(_ item: ReportItem) -> Bool { keyRows.contains(item.stableKey) }

    public func keysAnswer(_ item: ReportItem) -> Tri { capture?.keys?[item.id.uuidString] ?? .unset }

    /// Unset → Y → N → N/A → unset.
    public mutating func cycleKeys(_ id: UUID) {
        let now = capture?.keys?[id.uuidString] ?? .unset
        let next = now.next(allowsNA: true)
        captureEdit { c in
            var map = c.keys ?? [:]
            map[id.uuidString] = next == .unset ? nil : next
            c.keys = map.isEmpty ? nil : map
        }
    }
}
