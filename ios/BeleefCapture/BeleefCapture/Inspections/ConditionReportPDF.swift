import UIKit

/// Prints the condition report in the Schedule 2 layout: landscape A4 tables room by room,
/// the standards pages, signatures, the photos, then the bubbles from the walk-through video.
enum ConditionReportPDF {
    static let page = CGRect(x: 0, y: 0, width: 841.89, height: 595.28)
    static let margin: CGFloat = 28

    static func write(_ report: ConditionReport) -> URL? {
        let name = (report.address.isEmpty ? "Condition report" : "\(report.address) - \(report.kind.title) condition report")
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).pdf")
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            var printer = Printer(ctx: ctx, report: report)
            printer.rooms()
            printer.questions()
            printer.details()
            printer.signatures()
            printer.photos()
            printer.pins()
        }
        do { try data.write(to: url, options: .atomic) } catch { return nil }
        return url
    }

    // Column edges of the room table.
    private static let colItem: CGFloat = 28
    private static let colStart: CGFloat = 178
    private static let colAgent: CGFloat = 238
    private static let colAgree: CGFloat = 418
    private static let colTenant: CGFloat = 442
    private static let colEnd: CGFloat = 582
    private static let colEndComment: CGFloat = 642
    private static let colRight: CGFloat = 814

    private struct Printer {
        let ctx: UIGraphicsPDFRendererContext
        let report: ConditionReport
        var y: CGFloat = 0
        var pageNumber = 0

        let ink = UIColor.black
        let grey = UIColor(white: 0.45, alpha: 1)
        let rule = UIColor(white: 0.75, alpha: 1)

        func font(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont { .systemFont(ofSize: size, weight: weight) }

        @discardableResult
        func draw(_ text: String, in rect: CGRect, font: UIFont, color: UIColor? = nil, align: NSTextAlignment = .left) -> CGFloat {
            let style = NSMutableParagraphStyle()
            style.alignment = align
            let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color ?? ink, .paragraphStyle: style])
            attributed.draw(with: rect, options: [.usesLineFragmentOrigin], context: nil)
            return attributed.boundingRect(with: CGSize(width: rect.width, height: 2000), options: [.usesLineFragmentOrigin], context: nil).height
        }

        func height(_ text: String, width: CGFloat, font: UIFont) -> CGFloat {
            guard !text.isEmpty else { return 0 }
            return NSAttributedString(string: text, attributes: [.font: font])
                .boundingRect(with: CGSize(width: width, height: 2000), options: [.usesLineFragmentOrigin], context: nil).height
        }

        func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, width: CGFloat = 0.5, color: UIColor? = nil) {
            let c = ctx.cgContext
            c.setStrokeColor((color ?? rule).cgColor)
            c.setLineWidth(width)
            c.move(to: CGPoint(x: x1, y: y1))
            c.addLine(to: CGPoint(x: x2, y: y2))
            c.strokePath()
        }

        mutating func newPage(_ heading: String) {
            ctx.beginPage()
            pageNumber += 1
            let m = ConditionReportPDF.margin, w = ConditionReportPDF.page.width
            draw("Condition report", in: CGRect(x: m, y: 20, width: 300, height: 16), font: font(12, .bold))
            draw("Address of premises: \(report.address)", in: CGRect(x: m, y: 36, width: w - 2 * m - 220, height: 12), font: font(8.5))
            draw(heading, in: CGRect(x: w - m - 300, y: 22, width: 300, height: 12), font: font(8.5, .semibold), align: .right)
            draw("Residential Tenancies Regulation 2019 Schedule 2: Condition report   \(pageNumber)",
                 in: CGRect(x: m, y: ConditionReportPDF.page.height - 20, width: w - 2 * m, height: 10), font: font(6.5), color: grey, align: .right)
            line(m, 52, w - m, 52, width: 1, color: ink)
            y = 60
        }

        var bottom: CGFloat { ConditionReportPDF.page.height - 30 }

        // MARK: Rooms

        mutating func tableHeader() {
            let P = ConditionReportPDF.self
            let f = font(6, .semibold)
            draw("Condition of premises at START of tenancy", in: CGRect(x: P.colStart, y: y, width: P.colEnd - P.colStart, height: 9), font: font(7, .bold), align: .center)
            draw("Condition of premises at END of tenancy", in: CGRect(x: P.colEnd, y: y, width: P.colRight - P.colEnd, height: 9), font: font(7, .bold), align: .center)
            y += 11
            for (i, t) in ["Clean", "Undam.", "Work."].enumerated() {
                draw(t, in: CGRect(x: P.colStart + CGFloat(i) * 20, y: y, width: 20, height: 8), font: f, align: .center)
                draw(t, in: CGRect(x: P.colEnd + CGFloat(i) * 20, y: y, width: 20, height: 8), font: f, align: .center)
            }
            draw("Landlord/agent comments", in: CGRect(x: P.colAgent + 3, y: y, width: 170, height: 8), font: f)
            draw("Agrees", in: CGRect(x: P.colAgree, y: y, width: 24, height: 8), font: f, align: .center)
            draw("Tenant comments", in: CGRect(x: P.colTenant + 3, y: y, width: 130, height: 8), font: f)
            draw("Comments", in: CGRect(x: P.colEndComment + 3, y: y, width: 160, height: 8), font: f)
            y += 10
            line(P.colItem, y, P.colRight, y, width: 0.8, color: ink)
        }

        mutating func rooms() {
            let P = ConditionReportPDF.self
            newPage("Tenant received a copy of this report on: \(report.tenantReceivedCopyOn)")
            tableHeader()
            let body = font(7), bold = font(7.5, .bold)
            for room in report.rooms {
                if y + 40 > bottom {
                    newPage("")
                    tableHeader()
                }
                ctx.cgContext.setFillColor(UIColor(white: 0.9, alpha: 1).cgColor)
                ctx.cgContext.fill(CGRect(x: P.colItem, y: y, width: P.colRight - P.colItem, height: 13))
                draw(room.name.uppercased(), in: CGRect(x: P.colItem + 3, y: y + 2, width: 300, height: 10), font: bold)
                y += 13
                for item in room.items {
                    let hs = [height(item.name, width: 146, font: body),
                              height(item.start.comment, width: P.colAgree - P.colAgent - 6, font: body),
                              height(item.start.tenantComment, width: P.colEnd - P.colTenant - 6, font: body),
                              height(item.end.comment, width: P.colRight - P.colEndComment - 6, font: body)]
                    let h = max(13, (hs.max() ?? 0) + 5)
                    if y + h > bottom {
                        newPage("")
                        tableHeader()
                    }
                    draw(item.name, in: CGRect(x: P.colItem + 3, y: y + 2.5, width: 146, height: h), font: body)
                    for (i, v) in [item.start.clean, item.start.undamaged, item.start.working].enumerated() {
                        draw(v.letter, in: CGRect(x: P.colStart + CGFloat(i) * 20, y: y + 2.5, width: 20, height: 9), font: font(7, .semibold), align: .center)
                    }
                    draw(item.start.comment, in: CGRect(x: P.colAgent + 3, y: y + 2.5, width: P.colAgree - P.colAgent - 6, height: h), font: body)
                    draw(item.start.tenantAgrees.letter, in: CGRect(x: P.colAgree, y: y + 2.5, width: 24, height: 9), font: font(7, .semibold), align: .center)
                    draw(item.start.tenantComment, in: CGRect(x: P.colTenant + 3, y: y + 2.5, width: P.colEnd - P.colTenant - 6, height: h), font: body)
                    for (i, v) in [item.end.clean, item.end.undamaged, item.end.working].enumerated() {
                        draw(v.letter, in: CGRect(x: P.colEnd + CGFloat(i) * 20, y: y + 2.5, width: 20, height: 9), font: font(7, .semibold), align: .center)
                    }
                    draw(item.end.comment, in: CGRect(x: P.colEndComment + 3, y: y + 2.5, width: P.colRight - P.colEndComment - 6, height: h), font: body)
                    for x in [P.colItem, P.colStart, P.colStart + 20, P.colStart + 40, P.colAgent, P.colAgree, P.colTenant, P.colEnd, P.colEnd + 20, P.colEnd + 40, P.colEndComment, P.colRight] {
                        line(x, y, x, y + h)
                    }
                    y += h
                    line(P.colItem, y, P.colRight, y)
                }
                y += 6
            }
        }

        // MARK: Standards pages

        mutating func questions() {
            let m = ConditionReportPDF.margin
            let colW = (ConditionReportPDF.page.width - 2 * m - 24) / 2
            newPage("")
            var column = 0
            let top = y
            func x() -> CGFloat { m + CGFloat(column) * (colW + 24) }
            for section in ConditionReport.questionSections {
                let qs = report.questions.filter { $0.section == section }
                let needed = qs.reduce(CGFloat(18)) { $0 + max(12, height($1.text, width: colW - 44, font: font(7.5)) + 4) + ($1.dateLabel == nil ? 0 : 11) }
                if y + min(needed, 120) > bottom {
                    if column == 0 { column = 1; y = top } else { newPage(""); column = 0 }
                }
                draw(section.uppercased(), in: CGRect(x: x(), y: y, width: colW, height: 11), font: font(8.5, .bold))
                y += 13
                for q in qs {
                    let h = max(12, height(q.text, width: colW - 44, font: font(7.5)) + 4)
                    if y + h > bottom {
                        if column == 0 { column = 1; y = top } else { newPage(""); column = 0 }
                    }
                    draw(q.text, in: CGRect(x: x(), y: y, width: colW - 44, height: h), font: font(7.5))
                    let answer = q.answer == .unset ? "Yes / No" : (q.answer == .yes ? "Yes" : q.answer == .no ? "No" : "N/A")
                    draw(answer, in: CGRect(x: x() + colW - 40, y: y, width: 40, height: 10),
                         font: font(7.5, q.answer == .unset ? .regular : .bold), color: q.answer == .unset ? grey : ink, align: .right)
                    y += h
                    if let label = q.dateLabel {
                        draw("\(label): \(q.date)", in: CGRect(x: x() + 8, y: y, width: colW - 8, height: 10), font: font(7), color: grey)
                        y += 11
                    }
                    if q.noteLabel != nil, !q.note.isEmpty {
                        y += draw(q.note, in: CGRect(x: x() + 8, y: y, width: colW - 8, height: 60), font: font(7)) + 3
                    }
                }
                y += 8
            }
        }

        mutating func details() {
            let m = ConditionReportPDF.margin, w = ConditionReportPDF.page.width - 2 * m
            newPage("")
            func row(_ label: String, _ value: String) -> (String, String) { (label, value) }
            var rows: [(String, String)] = [
                row("Date premises last checked for water efficiency measures", report.waterLastChecked),
                row("Water meter reading at START of tenancy", "\(report.meterStart)    Date of reading: \(report.meterStartDate)"),
                row("Water meter reading at END of tenancy", "\(report.meterEnd)    Date of reading: \(report.meterEndDate)"),
            ]
            for key in ConditionReport.workDateKeys { rows.append(row("Work last done: \(key)", report.workDates[key] ?? "")) }
            rows.append(row("Landlord's promise to undertake work", report.landlordPromise))
            rows.append(row("The landlord agrees to complete that work by", report.landlordPromiseBy))
            rows.append(row("Furniture", report.furniture))
            rows.append(row("Additional comments / information", report.additionalComments))
            for (label, value) in rows {
                let h = max(14, height(value, width: w - 290, font: font(8.5)) + 6)
                if y + h > bottom { newPage("") }
                draw(label, in: CGRect(x: m, y: y + 2, width: 280, height: h), font: font(8.5, .semibold))
                draw(value, in: CGRect(x: m + 290, y: y + 2, width: w - 290, height: h), font: font(8.5))
                y += h
                line(m, y, m + w, y)
            }
            y += 10
            let media = report.hasVideo ? "A video walk-through was recorded (\(Int(report.videoSeconds)) seconds) and \(report.photoCount) photographs are attached."
                : "\(report.photoCount) photographs are attached."
            draw("PHOTOGRAPHS/VIDEO RECORDINGS OF THE PREMISES", in: CGRect(x: m, y: y, width: w, height: 11), font: font(8.5, .bold))
            y += 13
            y += draw(media, in: CGRect(x: m, y: y, width: w, height: 30), font: font(8.5)) + 4
            draw("Note. Photographs and video recordings are not a substitute for accurate written descriptions of the condition of the premises.",
                 in: CGRect(x: m, y: y, width: w, height: 20), font: font(7), color: grey)
        }

        mutating func signatures() {
            let m = ConditionReportPDF.margin
            newPage("")
            draw("SIGNATURE", in: CGRect(x: m, y: y, width: 300, height: 14), font: font(11, .bold))
            y += 22
            let blocks: [(String, ReportSignature, ReportSignature)] = [
                ("Condition report at START of tenancy", report.startAgent, report.startTenant),
                ("Condition report at END of tenancy", report.endAgent, report.endTenant),
            ]
            for (title, agent, tenant) in blocks {
                draw(title, in: CGRect(x: m, y: y, width: 400, height: 12), font: font(9.5, .semibold))
                y += 16
                for (i, pair) in [("Landlord/agent's signature:", agent), ("Tenant's signature:", tenant)].enumerated() {
                    let x = m + CGFloat(i) * 300
                    draw(pair.0, in: CGRect(x: x, y: y, width: 260, height: 11), font: font(8.5))
                    if let name = pair.1.fileName, let image = UIImage(contentsOfFile: InspectionStore.signatureURL(report.id, name).path) {
                        let s = min(240 / image.size.width, 64 / image.size.height)
                        image.draw(in: CGRect(x: x, y: y + 14, width: image.size.width * s, height: image.size.height * s))
                    }
                    line(x, y + 82, x + 250, y + 82, color: ink)
                    draw("Date: \(pair.1.date)", in: CGRect(x: x, y: y + 86, width: 260, height: 11), font: font(8.5))
                }
                y += 120
            }
        }

        // MARK: Photos

        mutating func photos() {
            var all: [(ReportPhoto, String)] = []
            for room in report.rooms {
                for item in room.items {
                    for p in item.photos {
                        let comment = item.state(p.phase).comment
                        all.append((p, "\(room.name) · \(item.title)\(comment.isEmpty ? "" : " · \(comment)")"))
                    }
                }
                for p in room.loosePhotos { all.append((p, "\(room.name) · marked during the walk-through")) }
            }
            guard !all.isEmpty else { return }
            let m = ConditionReportPDF.margin
            let cols = 3, rows = 2
            let cellW = (ConditionReportPDF.page.width - 2 * m - CGFloat(cols - 1) * 14) / CGFloat(cols)
            let cellH: CGFloat = 235
            for (n, entry) in all.enumerated() {
                let slot = n % (cols * rows)
                if slot == 0 { newPage("Photographs") }
                let x = m + CGFloat(slot % cols) * (cellW + 14)
                let top = 62 + CGFloat(slot / cols) * (cellH + 14)
                let frame = CGRect(x: x, y: top, width: cellW, height: cellH - 34)
                ctx.cgContext.setFillColor(UIColor(white: 0.95, alpha: 1).cgColor)
                ctx.cgContext.fill(frame)
                if let image = InspectionStore.image(report.id, entry.0), image.size.width > 0, image.size.height > 0 {
                    let s = min(frame.width / image.size.width, frame.height / image.size.height)
                    let size = CGSize(width: image.size.width * s, height: image.size.height * s)
                    image.draw(in: CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height))
                }
                let when = entry.0.phase == .start ? "Start of tenancy" : "End of tenancy"
                let stamp = entry.0.timeLabel.isEmpty ? when : "\(when) · video \(entry.0.timeLabel)"
                draw(entry.1, in: CGRect(x: x, y: frame.maxY + 4, width: cellW, height: 20), font: font(7.5, .semibold))
                draw(stamp, in: CGRect(x: x, y: frame.maxY + 23, width: cellW, height: 10), font: font(7), color: grey)
            }
        }

        // MARK: Walk-through pins

        /// Maintenance requests on a page of their own, then every bubble on the frame it was put on.
        mutating func pins() {
            let requests = report.maintenancePins
            let rest = report.pinList.filter { !$0.isMaintenance }.sorted { $0.time < $1.time }
            let all = requests + rest
            guard !all.isEmpty else { return }
            let m = ConditionReportPDF.margin, w = ConditionReportPDF.page.width - 2 * m
            let red = UIColor(red: 0.70, green: 0.15, blue: 0.12, alpha: 1)

            if !requests.isEmpty {
                newPage("Maintenance requests")
                draw("MAINTENANCE REQUESTS", in: CGRect(x: m, y: y, width: w, height: 14), font: font(11, .bold))
                y += 20
                for pin in requests {
                    let what = report.item(of: pin)?.title ?? "Marked moment"
                    let comment = report.comment(of: pin)
                    let h = max(16, height(comment, width: w - 370, font: font(8.5)) + 6)
                    if y + h > bottom { newPage("Maintenance requests") }
                    draw(pin.room, in: CGRect(x: m, y: y + 2, width: 130, height: h), font: font(8.5, .semibold))
                    draw(what, in: CGRect(x: m + 135, y: y + 2, width: 165, height: h), font: font(8.5))
                    draw("Video \(pin.timeLabel)", in: CGRect(x: m + 305, y: y + 2, width: 60, height: h), font: font(8.5), color: grey)
                    draw(comment, in: CGRect(x: m + 370, y: y + 2, width: w - 370, height: h), font: font(8.5))
                    y += h
                    line(m, y, m + w, y)
                }
            }

            let video = InspectionStore.videoURL(report.id)
            let generator = FileManager.default.fileExists(atPath: video.path) ? PinFrames.generator(video) : nil
            let cols = 5, rows = 2
            let cellW = (w - CGFloat(cols - 1) * 12) / CGFloat(cols)
            let cellH: CGFloat = 245
            let c = ctx.cgContext
            for (n, pin) in all.enumerated() {
                let slot = n % (cols * rows)
                if slot == 0 { newPage("Walk-through pins") }
                let x = m + CGFloat(slot % cols) * (cellW + 12)
                let top = 62 + CGFloat(slot / cols) * (cellH + 8)
                let frame = CGRect(x: x, y: top, width: cellW, height: cellH - 50)
                c.setFillColor(UIColor(white: 0.95, alpha: 1).cgColor)
                c.fill(frame)
                // The picture, and where on the page it landed.
                var shownIn = frame
                if let generator, let image = PinFrames.frameNow(generator, at: pin.time), image.size.width > 0, image.size.height > 0 {
                    let s = min(frame.width / image.size.width, frame.height / image.size.height)
                    let size = CGSize(width: image.size.width * s, height: image.size.height * s)
                    shownIn = CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
                    image.draw(in: shownIn)
                }
                // The bubble, where it was put.
                let colour = report.needsAttention(pin) ? red : ink
                let point = CGPoint(x: shownIn.minX + CGFloat(pin.screenX) * shownIn.width, y: shownIn.minY + CGFloat(pin.screenY) * shownIn.height)
                let label = NSAttributedString(string: report.label(of: pin), attributes: [.font: font(6.5, .semibold), .foregroundColor: UIColor.white])
                let textSize = label.size()
                var box = CGRect(x: point.x - textSize.width / 2 - 5, y: point.y - 12 - textSize.height - 4, width: textSize.width + 10, height: textSize.height + 4)
                box.origin.x = max(frame.minX + 1, min(box.minX, frame.maxX - box.width - 1))
                box.origin.y = max(box.minY, frame.minY + 1)
                c.setFillColor(colour.cgColor)
                c.addPath(UIBezierPath(roundedRect: box, cornerRadius: 5).cgPath)
                c.fillPath()
                label.draw(at: CGPoint(x: box.minX + 5, y: box.minY + 2))
                line(point.x, box.maxY, point.x, point.y, width: 1, color: colour)
                let dot = CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)
                c.setFillColor(colour.cgColor)
                c.fillEllipse(in: dot)
                c.setStrokeColor(UIColor.white.cgColor)
                c.setLineWidth(1)
                c.strokeEllipse(in: dot)

                let what = report.item(of: pin)?.title ?? "Marked moment"
                let heading = "\(pin.room) · \(what)"
                draw(heading, in: CGRect(x: x, y: frame.maxY + 4, width: cellW, height: 18), font: font(7, .semibold))
                let stamp = pin.isMaintenance ? "Video \(pin.timeLabel) · maintenance requested" : "Video \(pin.timeLabel)"
                draw(stamp, in: CGRect(x: x, y: frame.maxY + 22, width: cellW, height: 9), font: font(6.5), color: pin.isMaintenance ? red : grey)
                draw(report.comment(of: pin), in: CGRect(x: x, y: frame.maxY + 31, width: cellW, height: 18), font: font(6.5))
            }
        }
    }
}
