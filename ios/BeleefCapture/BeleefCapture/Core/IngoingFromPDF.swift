import Foundation

// An outgoing inspection when someone else did the ingoing: the ingoing report is supplied as a PDF
// (another agency's, or a scanned paper form). Its pages are read on the phone (text, or OCR for a
// scanned page), sent to Claude a batch of pages at a time, and the answer becomes an ingoing report
// marked "from PDF": rooms, rows, Clean / Undamaged / Working and comments, with the PDF's photos put
// in the room whose heading is on their page. The outgoing report then compares with it like any
// ingoing report. The parsing and mapping here are pure Foundation, tested with `swift test`.

/// Where an ingoing report's answers came from, when that was a PDF.
public struct PDFBaselineSource: Codable, Equatable, Sendable {
    /// The original PDF, kept in the report's "reference" folder.
    public var fileName: String
    /// The date the PDF's inspection was made, when it could be read.
    public var dated: Date?
    public var pages: Int
    /// Pages that had no text and were read by OCR.
    public var scannedPages: Int
    public var importedAt: Date

    public init(fileName: String, dated: Date?, pages: Int, scannedPages: Int = 0, importedAt: Date = Date()) {
        self.fileName = fileName
        self.dated = dated
        self.pages = pages
        self.scannedPages = scannedPages
        self.importedAt = importedAt
    }

    /// "from PDF, dated 3 Feb 2024", or "from PDF" when the date wasn't found.
    public var note: String {
        dated.map { "from PDF, dated " + Comparison.dateText($0) } ?? "from PDF"
    }
}

/// One row as read from the PDF.
public struct PDFRow: Equatable, Sendable {
    public var item: String
    public var clean: Tri
    public var undamaged: Tri
    public var working: Tri
    public var comment: String

    public init(item: String, clean: Tri = .unset, undamaged: Tri = .unset, working: Tri = .unset, comment: String = "") {
        self.item = item
        self.clean = clean
        self.undamaged = undamaged
        self.working = working
        self.comment = comment
    }

    public var state: ItemState {
        ItemState(clean: clean, undamaged: undamaged, working: working, comment: comment)
    }
}

/// One room (area) as read from the PDF.
public struct PDFRoom: Equatable, Sendable {
    public var name: String
    /// The page its heading is on (1-based), when known.
    public var page: Int?
    public var rows: [PDFRow]

    public init(name: String, page: Int? = nil, rows: [PDFRow] = []) {
        self.name = name
        self.page = page
        self.rows = rows
    }
}

/// A picture taken out of the PDF, saved in the report's photos folder.
public struct PDFPagePhoto: Equatable, Sendable {
    public var fileName: String
    /// 1-based page number.
    public var page: Int

    public init(fileName: String, page: Int) {
        self.fileName = fileName
        self.page = page
    }
}

public enum IngoingPDF {
    /// About this many characters of page text go in one request.
    public static let batchChars = 40_000

    /// Consecutive pages grouped so each group's text stays under `maxChars` (a long page goes alone).
    /// `lengths` is each page's text length; the result is 0-based page ranges.
    public static func batches(_ lengths: [Int], maxChars: Int = batchChars) -> [Range<Int>] {
        var out: [Range<Int>] = []
        var start = 0, total = 0
        for (i, n) in lengths.enumerated() {
            if i > start, total + n > maxChars {
                out.append(start..<i)
                start = i
                total = 0
            }
            total += n
        }
        if start < lengths.count { out.append(start..<lengths.count) }
        return out
    }

    public static let instructions = """
    These are pages of a residential condition report (an ingoing inspection of a rental property), as text. \
    Some pages were read by OCR and may have errors. Turn them into data.
    For every room or area (Entry, Lounge, Kitchen, Bedroom 1, Bathroom, Laundry, Outside…), list every row \
    (walls, ceiling, floor, doors, windows, light fittings…) with its Clean, Undamaged and Working answers and \
    its comment, exactly as the report has them. Answers are "Y", "N", "NA" or "" when the report leaves it blank \
    or doesn't ask. Ticks or crosses in a Yes column mean Y; in a No column mean N. Keep comments in the report's words.
    Give the page number (from the === Page n === markers) where each room's heading is.
    Give the date the inspection was made, if it is on these pages, as YYYY-MM-DD.
    Leave out page headers, footers, legal text, signatures and anything that is not a room's rows.
    A room may continue from an earlier batch of pages: just give its name and the rows on these pages.
    Reply with JSON only:
    {"date": "2024-02-03", "rooms": [{"name": "Kitchen", "page": 4, "rows": [{"item": "Walls", "clean": "Y", "undamaged": "N", "working": "", "comment": "Scuff near door"}]}]}
    """

    /// The text sent for one batch of pages. `pages` is (1-based page number, its text).
    public static func prompt(pages: [(number: Int, text: String)]) -> String {
        var out = instructions + "\n\n"
        for p in pages {
            out += "=== Page \(p.number) ===\n" + p.text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n"
        }
        return out
    }

    /// A Y / N / NA answer as written in the reply ("Y", "yes", "✓", "x", "N/A", true…).
    public static func tri(_ value: Any?) -> Tri {
        if let b = value as? Bool { return b ? .yes : .no }
        guard let raw = value as? String else { return .unset }
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch s {
        case "y", "yes", "true", "✓", "✔", "tick", "ok": return .yes
        case "n", "no", "false", "✗", "✘", "x", "cross": return .no
        case "na", "n/a", "n.a.", "not applicable": return .notApplicable
        default: return .unset
        }
    }

    /// The rooms and date in one reply. Anything unreadable is left out.
    public static func parseReply(_ text: String) -> (date: Date?, rooms: [PDFRoom]) {
        guard let lo = text.firstIndex(of: "{"), let hi = text.lastIndex(of: "}"), lo < hi,
              let data = String(text[lo...hi]).data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return (nil, []) }
        let date = (json["date"] as? String).flatMap(parseDate)
        var rooms: [PDFRoom] = []
        for entry in json["rooms"] as? [[String: Any]] ?? [] {
            let name = (entry["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            var page: Int?
            if let n = entry["page"] as? Int { page = n } else if let s = entry["page"] as? String { page = Int(s) }
            var rows: [PDFRow] = []
            for r in entry["rows"] as? [[String: Any]] ?? [] {
                let item = (r["item"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !item.isEmpty else { continue }
                rows.append(PDFRow(item: item, clean: tri(r["clean"]), undamaged: tri(r["undamaged"]), working: tri(r["working"]),
                                   comment: (r["comment"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))
            }
            rooms.append(PDFRoom(name: name, page: page, rows: rows))
        }
        return (date, rooms)
    }

    static func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// The rooms of every batch as one list, in order. A room that runs on from one batch to the next
    /// (same name) is one room; a row given twice keeps the fuller answer.
    public static func merge(_ parts: [[PDFRoom]]) -> [PDFRoom] {
        var out: [PDFRoom] = []
        for room in parts.flatMap({ $0 }) {
            guard let i = out.firstIndex(where: { key($0.name) == key(room.name) }) else {
                out.append(room)
                continue
            }
            if out[i].page == nil { out[i].page = room.page }
            for row in room.rows {
                if let j = out[i].rows.firstIndex(where: { key($0.item) == key(row.item) }) {
                    let old = out[i].rows[j]
                    var merged = old
                    if merged.clean == .unset { merged.clean = row.clean }
                    if merged.undamaged == .unset { merged.undamaged = row.undamaged }
                    if merged.working == .unset { merged.working = row.working }
                    if !row.comment.isEmpty, !old.comment.contains(row.comment) {
                        merged.comment = old.comment.isEmpty ? row.comment : old.comment + " " + row.comment
                    }
                    out[i].rows[j] = merged
                } else {
                    out[i].rows.append(row)
                }
            }
        }
        return out
    }

    /// "2024-02-03", "3/02/2024", "03-02-24", "3 Feb 2024", "3 February 2024" (Australian day-first order).
    public static func parseDate(_ text: String) -> Date? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_AU_POSIX")
        f.timeZone = TimeZone.current
        f.isLenient = false
        for format in ["yyyy-MM-dd", "d/M/yyyy", "d/M/yy", "d-M-yyyy", "d-M-yy", "d.M.yyyy", "d MMM yyyy", "d MMMM yyyy", "MMMM d, yyyy", "d MMM yy"] {
            f.dateFormat = format
            if let d = f.date(from: s) {
                let year = Calendar(identifier: .gregorian).component(.year, from: d)
                if year >= 1990, year <= 2100 { return d }
            }
        }
        return nil
    }

    /// The room whose heading is at the top of a page: one of the first few lines matches a room name
    /// (or starts with it: "Kitchen (continued)"). Nil when none does.
    public static func heading(of pageText: String, rooms: [String], lines limit: Int = 6) -> String? {
        let lines = pageText.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let names = rooms.map { (name: $0, key: key($0)) }.filter { !$0.key.isEmpty }.sorted { $0.key.count > $1.key.count }
        for line in lines.prefix(limit) {
            let k = key(line)
            guard !k.isEmpty, line.count <= 60 else { continue }
            if let hit = names.first(where: { k == $0.key || k.hasPrefix($0.key) }) { return hit.name }
        }
        return nil
    }

    /// The room each page belongs to: the heading on that page, or failing that the room whose heading
    /// came last before it. `headings` is page (1-based) → room found at its top.
    public static func pageRooms(pageCount: Int, rooms: [PDFRoom], headings: [Int: String]) -> [Int: String] {
        var starts = headings
        for room in rooms {
            if let p = room.page, starts[p] == nil { starts[p] = room.name }
        }
        var out: [Int: String] = [:]
        var current: String?
        if pageCount > 0 {
            for page in 1...pageCount {
                if let s = starts[page] { current = s }
                if let current { out[page] = current }
            }
        }
        return out
    }

    /// The PDF's photos, by the room their page belongs to. Photos on a page before any room heading
    /// (a cover page) are under "".
    public static func assign(_ photos: [PDFPagePhoto], pageRooms: [Int: String]) -> [String: [PDFPagePhoto]] {
        var out: [String: [PDFPagePhoto]] = [:]
        for p in photos { out[pageRooms[p.page] ?? "", default: []].append(p) }
        return out
    }

    /// The heading photos with no room go under on the report.
    public static let unplacedRoom = "Photos from the PDF"

    /// The ingoing report made from the PDF: its own rooms and rows with the START answers filled in,
    /// its photos in their rooms, dated as the PDF was. `photos` is room name → photos.
    public static func report(id: UUID = UUID(), address: String, rooms: [PDFRoom], photos: [String: [ReportPhoto]],
                              source: PDFBaselineSource, now: Date = Date()) -> ConditionReport {
        var r = ConditionReport(kind: .ingoing, address: address, id: id, now: source.dated ?? now)
        r.rooms = rooms.map { room in
            ReportRoom(name: room.name,
                       items: room.rows.map { ReportItem(name: $0.item, start: $0.state) },
                       loosePhotos: photos[room.name] ?? [])
        }
        if let loose = photos[""], !loose.isEmpty {
            r.rooms.append(ReportRoom(name: unplacedRoom, items: [], loosePhotos: loose))
        }
        r.analysis = "pdf"
        r.updatedAt = now
        r.editEdge { $0.startFromPDF = source }
        return r
    }
}

extension ConditionReport {
    /// The PDF this report's start of tenancy was read from, if it was.
    public var startFromPDF: PDFBaselineSource? { edgeData.startFromPDF }

    /// "Ingoing", or "Ingoing (from PDF, dated 3 Feb 2024)" when the start of tenancy came from a PDF.
    public var ingoingLabel: String {
        guard let source = startFromPDF else { return InspectionKind.ingoing.title }
        return InspectionKind.ingoing.title + " (" + source.note + ")"
    }
}

extension ConditionReport {
    /// For an outgoing report taking its start from an ingoing one made elsewhere: the ingoing's rooms
    /// this report has no room for are added, with their start answers and photos, END left to fill.
    /// Returns how many rows came with them.
    @discardableResult
    public mutating func addRooms(missingFrom ingoing: ConditionReport) -> Int {
        guard kind == .outgoing else { return 0 }
        let matched = Set(roomPairs(with: ingoing).values)
        var added = 0
        for room in ingoing.rooms where !matched.contains(room.id) {
            let items = room.items.map { item -> ReportItem in
                ReportItem(name: item.name, start: item.start, photos: item.photos.filter { $0.phase == .start })
            }
            rooms.append(ReportRoom(name: room.name, items: items, loosePhotos: room.loosePhotos.filter { $0.phase == .start }))
            added += items.filter { $0.start.isChecked || !$0.start.comment.isEmpty }.count
        }
        return added
    }
}
