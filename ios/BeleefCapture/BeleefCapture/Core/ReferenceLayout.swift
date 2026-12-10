import Foundation

// The owner's reference reports, as rules the PDF and the web report share: the agency's heading on
// every page, the report's title, image numbers that run through the whole report ("Image 89:
// Lights/ Fixtures", and "Refer to image: 182 183" on the row), and a comment printed only where it
// says something worth recording. Pure Foundation, tested with `swift test`.

/// Who the report is from: printed at the top of every page.
public struct AgencyDetails: Equatable, Sendable {
    public var name: String
    public var officeAddress: String
    public var phone: String
    public var inspector: String

    public init(name: String = "", officeAddress: String = "", phone: String = "", inspector: String = "") {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.officeAddress = officeAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        self.phone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        self.inspector = inspector.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The office address on up to two lines: "166 Belmore Road" and "Riverwood NSW 2210" (split at
    /// the first comma, or as typed on two lines).
    public var addressLines: [String] {
        let t = officeAddress
        if t.isEmpty { return [] }
        let lines = t.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if lines.count > 1 { return Array(lines.prefix(2)) }
        guard let comma = t.firstIndex(of: ",") else { return [t] }
        let first = t[..<comma].trimmingCharacters(in: .whitespaces)
        let rest = t[t.index(after: comma)...].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
        return rest.isEmpty ? [first] : [first, rest]
    }

    /// The heading's lines under the agency's name: the office, "T: 02 9011 6888", "Inspector: Josiah".
    public var headingLines: [String] {
        var out = addressLines
        if !phone.isEmpty { out.append("T: \(phone)") }
        if !inspector.isEmpty { out.append("Inspector: \(inspector)") }
        return out
    }

    public var isEmpty: Bool { name.isEmpty && officeAddress.isEmpty && phone.isEmpty }
}

/// The report's title at the top right of every page, as the reference prints it.
public enum ReportHeading {
    public static func title(kind: InspectionKind, commercial: Bool) -> String {
        if commercial { return kind == .periodic ? "COMMERCIAL INSPECTION REPORT" : "COMMERCIAL CONDITION REPORT" }
        switch kind {
        case .ingoing: return "INGOING CONDITION REPORT"
        case .outgoing: return "OUTGOING CONDITION REPORT"
        case .periodic: return "ROUTINE INSPECTION REPORT"
        }
    }

    /// The lines under the title.
    public static func subtitle(kind: InspectionKind, commercial: Bool) -> [String] {
        if commercial || kind == .periodic { return [] }
        return ["Residential Tenancies Regulation 2019", "New South Wales"]
    }
}

/// A comment is printed only where it says something worth recording: an N tick, a defect, a count
/// ("2 ceiling light fittings", "three drawers"), or work done or still to do. Otherwise the row's
/// ticks and "Refer to image" say it all, as in the reference.
public enum CommentRule {
    static let counted = #"\b(?:\d+|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|both|pair|several|multiple)\b"#
    static let worthRecording = #"\b(?:new|newly|replaced|repaired|repainted|freshly|missing|not tested|no access|not inspected|locked|removed|added|stored|left behind|tenant'?s|landlord'?s)\b"#

    public static func isNoteworthy(_ state: ItemState) -> Bool {
        if [state.clean, state.undamaged, state.working].contains(.no) { return true }
        return isNoteworthy(comment: state.comment)
    }

    public static func isNoteworthy(comment: String) -> Bool {
        let c = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty else { return false }
        if !DefectReader.defects(in: c).isEmpty { return true }
        let lower = c.lowercased()
        if lower.range(of: counted, options: .regularExpression) != nil { return true }
        return lower.range(of: worthRecording, options: .regularExpression) != nil
    }

    /// The comment as printed: the comment when it is worth recording, otherwise nothing.
    public static func printed(_ state: ItemState) -> String {
        isNoteworthy(state) ? state.comment.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }
}

extension ConditionReport {
    /// The report's photos, numbered 1, 2, 3… through the whole report as the reference does, area by
    /// area in the report's order: each row's photos in row order, then the area's photos on no row.
    public var numberedImages: [AreaImage] {
        var out: [AreaImage] = []
        var n = 0
        for image in areaImages {
            n += 1
            var numbered = image
            numbered.number = n
            out.append(numbered)
        }
        return out
    }

    /// Each row's image numbers for "Refer to image", by row id and inspection (start or end). Only
    /// photos whose row name was checked against the picture are referred to from the row.
    public var imageReferences: [UUID: [ReportPhase: [Int]]] {
        var out: [UUID: [ReportPhase: [Int]]] = [:]
        for image in numberedImages {
            guard let row = image.itemID, image.verified else { continue }
            out[row, default: [:]][image.photo.phase, default: []].append(image.number)
        }
        return out
    }

    /// "Refer to image: 3 4 5" for a row on one side of the form, or "".
    public func referText(row: UUID, phase: ReportPhase) -> String {
        ConditionReport.referText(imageReferences[row]?[phase] ?? [])
    }
}
