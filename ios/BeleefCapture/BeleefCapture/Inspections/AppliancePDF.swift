import UIKit

/// The appliance register as a printed table, for the condition report (landscape, with the ingoing
/// unit's plate photo and date beside each appliance) and the routine report (portrait, compact).
/// The printers own the pages; this lays out and draws the rows.
struct ApplianceTable {
    let report: ConditionReport
    let lines: [ApplianceComparison]
    /// The routine report's narrow page: fewer columns, no ingoing photo.
    let compact: Bool
    let width: CGFloat
    let now: Date

    let ink = UIColor.black
    let grey = UIColor(white: 0.45, alpha: 1)
    let rule = UIColor(white: 0.78, alpha: 1)

    init(report: ConditionReport, width: CGFloat, compact: Bool, now: Date = Date()) {
        self.report = report
        self.lines = report.applianceLines
        self.width = width
        self.compact = compact
        self.now = now
    }

    var comparing: Bool { report.comparesAppliances && report.applianceBaseline != nil }
    var isEmpty: Bool { lines.isEmpty }

    /// One line above the table saying what it is compared with.
    var intro: String {
        var s = "Each appliance supplied, as its data plate, service tag and safety check sticker read in the video or as typed. "
            + "\"Not readable\" means the plate was seen but that detail couldn't be read; it is never guessed. Ages are as of \(Comparison.dateText(now))."
        if report.comparesAppliances {
            if let b = report.applianceBaseline {
                s += " Compared with the ingoing inspection on \(b.dateText)."
            } else {
                s += " No ingoing register was found to compare with."
            }
        }
        return s
    }

    // MARK: Columns

    struct Column {
        var title: String
        var width: CGFloat
    }

    var photoW: CGFloat { compact ? 56 : 64 }

    var columns: [Column] {
        if compact {
            let rest = width - photoW
            return [Column(title: "Appliance", width: rest * 0.27), Column(title: "Brand, model, serial", width: rest * 0.29),
                    Column(title: "Made / age", width: rest * 0.17), Column(title: "Service and safety", width: rest * 0.27),
                    Column(title: "Plate", width: photoW)]
        }
        let compare: CGFloat = comparing ? 190 : 0
        let rest = width - photoW - compare
        var cols = [Column(title: "Appliance", width: rest * 0.15), Column(title: "Type", width: rest * 0.07),
                    Column(title: "Brand / model", width: rest * 0.16), Column(title: "Serial", width: rest * 0.14),
                    Column(title: "Made / age", width: rest * 0.13), Column(title: "Condition", width: rest * 0.08),
                    Column(title: "Last service / safety check", width: rest * 0.27), Column(title: "Plate photo", width: photoW)]
        if comparing { cols.append(Column(title: "Compared with ingoing", width: compare)) }
        return cols
    }

    // MARK: Cells

    func font(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont { .systemFont(ofSize: size, weight: weight) }
    var size: CGFloat { compact ? 7.5 : 7 }

    /// A value and, under it in grey, where it came from.
    func field(_ f: PlateField) -> (String, String) {
        if f.isNotReadable { return ("Not readable", "") }
        guard !f.isBlank else { return ("–", "") }
        return (f.trimmed, f.source == .plate ? "from plate" : f.source == .typed ? "typed" : "")
    }

    /// Each column's text for a line: main text, and a grey note under it.
    func cells(_ line: ApplianceComparison) -> [(String, String)] {
        guard let r = line.current ?? line.baseline else { return [] }
        let missing = line.current == nil
        var title = r.title
        if !r.location.isEmpty { title += "\n" + r.location }
        let dash = ("–", "")
        let madeText = r.madeText(asOf: now)
        let made = missing ? dash : (madeText.isEmpty ? ("–", "") : (madeText.replacingOccurrences(of: "Made ", with: ""), field(r.made).1))
        let service = missing ? "–" : r.serviceText(asOf: now) + "\n" + r.safetyText(asOf: now)
        if compact {
            var who = title
            if let status = line.status { who += "\n" + status.title }
            let ids = missing ? "Not seen at this inspection"
                : [r.brandModelText, r.serial.isBlank && !r.serial.isNotReadable ? "" : "S/N " + r.serial.text].filter { !$0.isEmpty }.joined(separator: "\n")
            return [(who, line.status == nil ? "" : report.applianceStatusText(line)), (ids.isEmpty ? "–" : ids, ""), made, (service, ""), ("", "")]
        }
        var out: [(String, String)] = [(title, missing ? "" : (r.notes.isEmpty ? "" : r.notes)),
                                       (missing || r.fuel == .unknown ? "–" : r.fuel.title, ""),
                                       missing ? dash : field(r.brand.isBlank && r.model.isBlank ? r.brand : PlateField(r.brandModelText, source: r.model.source ?? r.brand.source)),
                                       missing ? dash : field(r.serial), made,
                                       (missing || r.condition.isEmpty ? "–" : r.condition, ""), (service, ""), ("", "")]
        if comparing { out.append(("", "")) }
        return out
    }

    func textHeight(_ s: String, _ w: CGFloat, _ f: UIFont) -> CGFloat {
        guard !s.isEmpty else { return 0 }
        return NSAttributedString(string: s, attributes: [.font: f])
            .boundingRect(with: CGSize(width: w, height: 2000), options: [.usesLineFragmentOrigin], context: nil).height
    }

    func compareText(_ line: ApplianceComparison) -> String {
        guard let status = line.status else { return "" }
        return status.title + ". " + report.applianceStatusText(line)
    }

    func rowHeight(_ line: ApplianceComparison) -> CGFloat {
        var h: CGFloat = compact ? 46 : 54
        for (c, cell) in zip(columns, cells(line)) {
            let t = textHeight(cell.0, c.width - 6, font(size)) + textHeight(cell.1, c.width - 6, font(size - 1)) + 8
            h = max(h, t)
        }
        if comparing, !compact {
            h = max(h, textHeight(compareText(line), 190 - 66, font(size)) + 10, 60)
        }
        return h
    }

    // MARK: Drawing

    func draw(_ text: String, in rect: CGRect, font: UIFont, color: UIColor? = nil) {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color ?? ink])
            .draw(with: rect, options: [.usesLineFragmentOrigin], context: nil)
    }

    func line(_ c: CGContext, _ x1: CGFloat, _ y: CGFloat, _ x2: CGFloat, width: CGFloat = 0.5, color: UIColor? = nil) {
        c.setStrokeColor((color ?? rule).cgColor)
        c.setLineWidth(width)
        c.move(to: CGPoint(x: x1, y: y))
        c.addLine(to: CGPoint(x: x2, y: y))
        c.strokePath()
    }

    /// The column headings. Returns their height.
    @discardableResult
    func drawHeader(_ c: CGContext, x: CGFloat, y: CGFloat) -> CGFloat {
        var cx = x
        for col in columns {
            draw(col.title, in: CGRect(x: cx + 3, y: y, width: col.width - 6, height: 20), font: font(size - 0.5, .semibold))
            cx += col.width
        }
        line(c, x, y + 12, x + width, width: 0.8, color: ink)
        return 16
    }

    /// One appliance. `image` loads and prepares a photo (nil while counting pages).
    func drawRow(_ lineItem: ApplianceComparison, _ c: CGContext, x: CGFloat, y: CGFloat, image: (ReportPhoto) -> UIImage?) {
        let h = rowHeight(lineItem)
        var cx = x
        let strong = lineItem.status == .replaced || lineItem.status == .missing
        for (n, (col, cell)) in zip(columns, cells(lineItem)).enumerated() {
            let isPhoto = col.title == "Plate photo" || col.title == "Plate"
            if isPhoto {
                if let p = lineItem.current?.platePhoto ?? lineItem.current?.photo, let im = image(p) {
                    fitted(im, in: CGRect(x: cx + 2, y: y + 3, width: col.width - 4, height: min(h - 6, col.width * 0.75)))
                }
            } else if col.title == "Compared with ingoing" {
                let thumb: CGFloat = 58
                if let b = lineItem.baseline, let p = b.platePhoto ?? b.photo, let im = image(p) {
                    fitted(im, in: CGRect(x: cx + 3, y: y + 3, width: thumb, height: thumb * 0.75))
                    draw(report.applianceBaseline?.dateText ?? "", in: CGRect(x: cx + 3, y: y + 4 + thumb * 0.75, width: thumb, height: 10), font: font(size - 1.5), color: grey)
                }
                draw(compareText(lineItem), in: CGRect(x: cx + thumb + 8, y: y + 3, width: col.width - thumb - 10, height: h - 4),
                     font: font(size, strong ? .semibold : .regular))
            } else {
                let bold = n == 0
                let main = font(size, bold ? .semibold : .regular)
                let top = textHeight(cell.0, col.width - 6, main)
                draw(cell.0, in: CGRect(x: cx + 3, y: y + 3, width: col.width - 6, height: top + 2), font: main,
                     color: lineItem.current == nil && n > 0 ? grey : ink)
                if !cell.1.isEmpty {
                    draw(cell.1, in: CGRect(x: cx + 3, y: y + 4 + top, width: col.width - 6, height: h - top - 4), font: font(size - 1), color: grey)
                }
            }
            cx += col.width
        }
        line(c, x, y + h, x + width)
    }

    func fitted(_ image: UIImage, in frame: CGRect) {
        guard image.size.width > 0, image.size.height > 0 else { return }
        let s = min(frame.width / image.size.width, frame.height / image.size.height)
        let size = CGSize(width: image.size.width * s, height: image.size.height * s)
        image.draw(in: CGRect(x: frame.minX, y: frame.minY, width: size.width, height: size.height))
    }
}
