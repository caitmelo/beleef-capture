import ImageIO
import UIKit

/// The periodic (routine) inspection report, printed the way agencies send it to landlords:
/// a cover with the agency's logo, the address and a photo of the front; the tenancy details and
/// one row per area (notes, changed since last inspection, needs work, potential bond claim) with
/// the pool and the video; recommendations; then the photos under each area's heading.
/// No tenant columns, meters, Schedule 2 questions, work dates, furniture or tenancy signatures.
enum RoutineReportPDF {
    static let page = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
    static let margin: CGFloat = 40

    /// The file's name says what it is, so the summary and the full report can't be mixed up:
    /// "6 85 Dora Street Hurstville - Routine inspection report - 2026-12-08.pdf".
    static func fileName(_ report: ConditionReport) -> String {
        report.fileName().replacingOccurrences(of: report.kind.reportTitle, with: "Routine inspection report")
    }

    /// `videoSent`: the walk-through video goes with the report, so the Video row says so.
    static func write(_ report: ConditionReport, previous: ConditionReport?, videoSent: Bool = false) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName(report))
        let areas = report.routineAreas(previous: previous)
        var pages = 0
        _ = UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            var counter = Printer(ctx: ctx, report: report, areas: areas)
            counter.videoSent = videoSent
            counter.measuring = true
            counter.everything()
            pages = counter.pageNumber
        }
        do {
            try UIGraphicsPDFRenderer(bounds: page).writePDF(to: url) { ctx in
                var printer = Printer(ctx: ctx, report: report, areas: areas)
                printer.videoSent = videoSent
                printer.pageTotal = pages
                printer.everything()
            }
        } catch { return nil }
        return url
    }

    /// The saved brands, default first.
    static var brands: [Brand] {
        guard let data = UserDefaults.standard.data(forKey: "brands"),
              let list = try? JSONDecoder().decode([Brand].self, from: data) else { return [] }
        let first = UUID(uuidString: UserDefaults.standard.string(forKey: "defaultBrandID") ?? "")
        return list.filter { $0.id == first } + list.filter { $0.id != first }
    }

    /// The agency's name as saved in Settings, else the brand's, for beside or instead of the logo.
    static var agencyName: String {
        let saved = (UserDefaults.standard.string(forKey: "agencyName") ?? "").trimmingCharacters(in: .whitespaces)
        if !saved.isEmpty { return saved }
        for b in brands {
            let a = b.agencyName.trimmingCharacters(in: .whitespaces)
            if !a.isEmpty { return a }
        }
        return ""
    }

    /// The agency logo in use, else the first brand's logo.
    static var logo: UIImage? {
        if let current = UIImage(contentsOfFile: ProjectStore.logoURL.path) { return current }
        for b in brands where b.hasLogo {
            if let image = UIImage(contentsOfFile: ProjectStore.brandLogoURL(b.id).path) { return image }
        }
        return nil
    }

    /// Who inspected: as typed on the report, else the name the inspector gave before.
    static func inspector(_ report: ConditionReport) -> String {
        let typed = (report.edgeData.inspectedBy ?? "").trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? InspectorProfile.name : typed
    }

    /// The agency as printed at the top of every report page: the name, and the office address and
    /// phone from the default brand (Settings → Brands → Agency), else the first brand that has them.
    static func agency(_ report: ConditionReport) -> AgencyDetails {
        let list = brands
        func first(_ value: (Brand) -> String?) -> String {
            for b in list {
                let v = (value(b) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !v.isEmpty { return v }
            }
            return ""
        }
        return AgencyDetails(name: agencyName, officeAddress: first { $0.officeAddress }, phone: first { $0.phone },
                             inspector: inspector(report))
    }

    /// Upright size of a report photo, without loading it. Nil when unreadable.
    static func size(_ report: ConditionReport, _ p: ReportPhoto) -> CGSize? {
        ReportPhotoTools.pixelSize(InspectionStore.photoURL(report.id, p.fileName))
    }

    private struct Printer {
        let ctx: UIGraphicsPDFRendererContext
        let report: ConditionReport
        let areas: [RoutineAreaView]
        var y: CGFloat = 0
        var pageNumber = 0
        var pageTotal = 0
        var measuring = false
        var videoSent = false

        let ink = UIColor.black
        let grey = UIColor(white: 0.45, alpha: 1)
        let rule = UIColor(white: 0.8, alpha: 1)
        let red = UIColor(red: 0.70, green: 0.15, blue: 0.12, alpha: 1)
        let green = UIColor(red: 0.13, green: 0.55, blue: 0.30, alpha: 1)
        let shade = UIColor(white: 0.95, alpha: 1)

        var m: CGFloat { RoutineReportPDF.margin }
        var w: CGFloat { RoutineReportPDF.page.width - 2 * RoutineReportPDF.margin }
        var bottom: CGFloat { RoutineReportPDF.page.height - 44 }
        var data: RoutineData { report.routineData }
        var edge: ReportEdgeData { report.edge ?? ReportEdgeData() }

        mutating func everything() {
            cover()
            findings()
            appliances()
            recommendations()
            photos()
        }

        // MARK: Drawing

        func font(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont { .systemFont(ofSize: size, weight: weight) }

        @discardableResult
        func draw(_ text: String, in rect: CGRect, font: UIFont, color: UIColor? = nil, align: NSTextAlignment = .left) -> CGFloat {
            let style = NSMutableParagraphStyle()
            style.alignment = align
            let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color ?? ink, .paragraphStyle: style])
            attributed.draw(with: rect, options: [.usesLineFragmentOrigin], context: nil)
            return attributed.boundingRect(with: CGSize(width: rect.width, height: 4000), options: [.usesLineFragmentOrigin], context: nil).height
        }

        func height(_ text: String, width: CGFloat, font: UIFont) -> CGFloat {
            guard !text.isEmpty else { return 0 }
            return NSAttributedString(string: text, attributes: [.font: font])
                .boundingRect(with: CGSize(width: width, height: 4000), options: [.usesLineFragmentOrigin], context: nil).height
        }

        func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, width: CGFloat = 0.5, color: UIColor? = nil) {
            let c = ctx.cgContext
            c.setStrokeColor((color ?? rule).cgColor)
            c.setLineWidth(width)
            c.move(to: CGPoint(x: x1, y: y1))
            c.addLine(to: CGPoint(x: x2, y: y2))
            c.strokePath()
        }

        func fill(_ rect: CGRect, _ color: UIColor) {
            ctx.cgContext.setFillColor(color.cgColor)
            ctx.cgContext.fill(rect)
        }

        func drawFitted(_ image: UIImage, in frame: CGRect) {
            guard image.size.width > 0, image.size.height > 0 else { return }
            let s = min(frame.width / image.size.width, frame.height / image.size.height)
            let size = CGSize(width: image.size.width * s, height: image.size.height * s)
            image.draw(in: CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height))
        }

        /// The photo filling its frame, cropped to it: never letterboxed with grey bars.
        func photo(_ p: ReportPhoto, in frame: CGRect) {
            guard !measuring else { return }
            autoreleasepool {
                guard let loaded = InspectionStore.image(report.id, p) else {
                    fill(frame, shade)
                    return
                }
                let image = edge.blurFaces == true ? ReportPhotoTools.facesBlurred(loaded) : loaded
                ReportPhotoTools.filled(image, to: frame.size).draw(in: frame)
            }
        }

        var inspectedOn: String {
            if let on = edge.inspectedOn, !on.isEmpty { return on }
            let f = DateFormatter()
            f.dateFormat = "dd/MM/yyyy"
            return f.string(from: report.createdAt)
        }

        var inspectedBy: String { RoutineReportPDF.inspector(report) }

        mutating func footer() {
            let label = pageTotal > 0 ? "\(pageNumber) / \(pageTotal)" : "\(pageNumber)"
            let top = RoutineReportPDF.page.height - 28
            draw(label, in: CGRect(x: m, y: top, width: w, height: 10), font: font(7.5), color: grey, align: .right)
            if let stamp = ReportSeal.stamp(report) {
                draw(stamp, in: CGRect(x: m, y: top, width: w - 60, height: 10), font: font(6.5), color: grey)
            }
        }

        /// A page with the address and "Routine Report" along the top.
        mutating func newPage() {
            ctx.beginPage()
            pageNumber += 1
            let address = report.address.isEmpty ? "Address not entered" : report.address
            let label = NSMutableAttributedString(string: "Property Address: ", attributes: [.font: font(8.5, .semibold), .foregroundColor: ink])
            label.append(NSAttributedString(string: address, attributes: [.font: font(8.5), .foregroundColor: ink]))
            label.draw(with: CGRect(x: m, y: 26, width: w - 110, height: 12), options: [.usesLineFragmentOrigin], context: nil)
            draw("Routine Report", in: CGRect(x: m + w - 110, y: 26, width: 110, height: 12), font: font(8.5), align: .right)
            line(m, 42, m + w, 42, width: 1, color: ink)
            footer()
            y = 58
        }

        // MARK: Cover

        mutating func cover() {
            ctx.beginPage()
            pageNumber += 1
            // The agency at the top left (name and office), its logo at the top right, as the reference.
            let agency = RoutineReportPDF.agency(report)
            if !agency.name.isEmpty { draw(agency.name, in: CGRect(x: m, y: 34, width: w - 190, height: 13), font: font(9, .bold)) }
            let office = [agency.officeAddress.replacingOccurrences(of: "\n", with: ", "), agency.phone.isEmpty ? "" : "T: \(agency.phone)"]
                .filter { !$0.isEmpty }.joined(separator: "   ")
            if !office.isEmpty { draw(office, in: CGRect(x: m, y: 48, width: w - 190, height: 11), font: font(7.5), color: grey) }
            if let logo = RoutineReportPDF.logo, logo.size.width > 0, logo.size.height > 0 {
                if !measuring { drawFitted(logo, in: CGRect(x: m + w - 170, y: 28, width: 170, height: 44)) }
            } else if !agency.name.isEmpty {
                draw(agency.name.uppercased(), in: CGRect(x: m + w - 220, y: 38, width: 220, height: 22), font: font(15, .semibold), align: .right)
            }
            line(m, 82, m + w, 82, width: 0.8, color: ink)
            // Only ever the front of the property; a portrait photo gets a portrait frame.
            if let front = report.routineCoverPhoto(areas) {
                let size = RoutineReportPDF.size(report, front) ?? CGSize(width: 4, height: 3)
                let portrait = size.height > size.width * 1.05
                let fw: CGFloat = portrait ? 260 : w - 60
                photo(front, in: CGRect(x: m + (w - fw) / 2, y: portrait ? 130 : 150, width: fw, height: portrait ? 350 : 330))
            }
            var top: CGFloat = 520
            top += draw("Routine Inspection Report", in: CGRect(x: m, y: top, width: w, height: 30), font: font(22, .semibold), align: .center) + 8
            top += draw(report.address.isEmpty ? "Address not entered" : report.address, in: CGRect(x: m, y: top, width: w, height: 40),
                        font: font(12), align: .center) + 18
            top += draw("Report Completed on \(FrontDetails.longDate(inspectedOn))", in: CGRect(x: m, y: top, width: w, height: 14),
                        font: font(9.5), color: grey, align: .center) + 3
            if !inspectedBy.isEmpty {
                draw("Prepared by \(inspectedBy)", in: CGRect(x: m, y: top, width: w, height: 14), font: font(9.5), color: grey, align: .center)
            }
            footer()
        }

        // MARK: Tenancy detail and findings

        mutating func tenancyBox() {
            // Filled from the report, which starts with what the property's profile knows.
            let f = report.frontDetails(inspector: inspectedBy)
            let rows: [(String, String, String, String)] = [
                ("Property Address", report.address, "Tenancy Start Date", FrontDetails.longDate(f.leaseStart)),
                ("Tenant/s", f.tenants.joined(separator: "; "), "Tenancy End Date", FrontDetails.longDate(f.leaseEnd)),
                ("Lease Amount", f.rent, "", ""),
            ]
            let top = y
            fill(CGRect(x: m, y: y, width: w, height: 24), shade)
            draw("Tenancy Detail", in: CGRect(x: m + 10, y: y + 6, width: w - 20, height: 14), font: font(11, .semibold))
            y += 24
            let leftValue = w * 0.5 - 100
            for row in rows {
                let h = max(22, max(height(row.1, width: leftValue, font: font(8.5)), height(row.3, width: w * 0.5 - 120, font: font(8.5))) + 10)
                draw(row.0, in: CGRect(x: m + 10, y: y + 6, width: 90, height: h), font: font(8.5, .semibold))
                draw(row.1, in: CGRect(x: m + 100, y: y + 6, width: leftValue, height: h), font: font(8.5))
                draw(row.2, in: CGRect(x: m + w * 0.5 + 10, y: y + 6, width: 100, height: h), font: font(8.5, .semibold))
                draw(row.3, in: CGRect(x: m + w * 0.5 + 115, y: y + 6, width: w * 0.5 - 120, height: h), font: font(8.5))
                y += h
                line(m, y, m + w, y)
            }
            let c = ctx.cgContext
            c.setStrokeColor(rule.cgColor)
            c.setLineWidth(0.8)
            c.stroke(CGRect(x: m, y: top, width: w, height: y - top))
            y += 26
        }

        // Columns of the findings table, as the reference: the area, Cln, Udg, Wkg, the agent's
        // comments, then Changed since last inspection?, Needs Work? and Potential Bond Claim?
        var colCln: CGFloat { m + 120 }
        var colNote: CGFloat { m + 210 }
        var colChanged: CGFloat { m + w - 150 }
        var colNeeds: CGFloat { m + w - 96 }
        var colBond: CGFloat { m + w - 48 }

        /// The heading row of one area's block: its name, then the column titles.
        mutating func blockHeader(_ name: String) {
            let f = font(7.5, .semibold)
            if y + 100 > bottom { newPage() }
            fill(CGRect(x: m, y: y, width: w, height: 40), shade)
            draw(name, in: CGRect(x: m + 8, y: y + 8, width: colCln - m - 12, height: 30), font: font(11, .semibold))
            for (i, t) in ["Cln", "Udg", "Wkg"].enumerated() {
                draw(t, in: CGRect(x: colCln + CGFloat(i) * 28, y: y + 10, width: 28, height: 10), font: f, align: .center)
            }
            draw("Agent comments", in: CGRect(x: colNote, y: y + 10, width: colChanged - colNote - 8, height: 10), font: f)
            draw("Changed since last inspection?", in: CGRect(x: colChanged, y: y + 4, width: 52, height: 34), font: font(7, .semibold))
            draw("Needs Work?", in: CGRect(x: colNeeds, y: y + 4, width: 46, height: 24), font: font(7, .semibold))
            draw("Potential Bond Claim?", in: CGRect(x: colBond, y: y + 4, width: 48, height: 34), font: font(7, .semibold))
            y += 40
            line(m, y, m + w, y)
        }

        func answer(_ t: Tri, _ bad: Bool) -> (String, UIColor) {
            switch t {
            case .yes: return ("Y", bad ? red : ink)
            case .no: return ("N", ink)
            default: return ("", ink)
            }
        }

        /// One row of a block: its name, the three ticks (green Y, red N), the comment, the three answers.
        mutating func findingRow(_ name: String, ticks: [Tri], _ note: String, _ answers: [(Tri, Bool)], link: URL? = nil, linkText: String = "") {
            let noteW = colChanged - colNote - 10
            let full = linkText.isEmpty ? note : note + (note.isEmpty ? "" : " ") + linkText
            let h = max(26, max(height(full, width: noteW, font: font(8.5)), height(name, width: colCln - m - 12, font: font(8.5))) + 12)
            if y + h > bottom { newPage() }
            draw(name, in: CGRect(x: m + 8, y: y + 6, width: colCln - m - 12, height: h), font: font(8.5))
            for (i, t) in ticks.enumerated() {
                let colour = t == .yes ? green : t == .no ? red : ink
                draw(t.letter, in: CGRect(x: colCln + CGFloat(i) * 28, y: y + 6, width: 28, height: 12), font: font(8.5, .semibold), color: colour, align: .center)
            }
            let noteH = draw(note, in: CGRect(x: colNote, y: y + 6, width: noteW, height: h), font: font(8.5))
            if !linkText.isEmpty {
                let ly = y + 6 + (note.isEmpty ? 0 : noteH + 2)
                draw(linkText, in: CGRect(x: colNote, y: ly, width: noteW, height: h), font: font(8.5), color: UIColor.systemBlue)
                if let link, !measuring { ctx.setURL(link, for: CGRect(x: colNote, y: ly, width: noteW, height: 12)) }
            }
            for (i, a) in answers.enumerated() {
                let shown = answer(a.0, a.1)
                let x = [colChanged, colNeeds, colBond][i]
                draw(shown.0, in: CGRect(x: x, y: y + 6, width: 46, height: 12), font: font(8.5, .semibold), color: shown.1)
            }
            y += h
            line(m, y, m + w, y)
        }

        mutating func findings() {
            newPage()
            tenancyBox()
            draw("Inspection Findings", in: CGRect(x: m, y: y, width: w, height: 24), font: font(17, .semibold))
            y += 30
            draw("Agent section", in: CGRect(x: m, y: y, width: w, height: 11), font: font(8, .semibold))
            y += 12
            draw("Each item has been given a column description of \u{2018}clean\u{2019} (Cln), \u{2018}undamaged\u{2019} (Udg), \u{2018}working\u{2019} (Wkg).",
                 in: CGRect(x: m, y: y, width: w, height: 12), font: font(7.5), color: grey)
            y += 18
            for a in areas {
                // The pool is left out where there isn't one.
                if a.notApplicable, a.kind == .pool { continue }
                blockHeader(a.name)
                findingRow("Overall", ticks: [], a.overall, [])
                if a.notApplicable {
                    findingRow(a.name, ticks: [], "Not applicable", [])
                } else {
                    findingRow(a.name, ticks: [a.clean, a.undamaged, a.working], a.note,
                               [(a.changed, true), (a.needsWork, true), (a.bondClaim, true)])
                }
                y += 10
            }
            // The video, as its own block.
            blockHeader("Video")
            findingRow("Overall", ticks: [], "Satisfactory", [], link: videoURL, linkText: videoURL == nil ? "" : "Video link: \(data.videoLink)")
            let disclaimer = "Overall the property is as described above. This routine inspection is conducted to view the tenant's general care and maintenance of the property and any major issues that may be present. It is not a detailed condition report; the condition of the property at the end of the tenancy is compared with the ingoing condition report."
            findingRow("Video", ticks: [], videoText + " " + disclaimer, [(.no, true)])
        }

        var videoURL: URL? {
            let link = data.videoLink.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !link.isEmpty else { return nil }
            let full = link.lowercased().hasPrefix("http") ? link : "https://" + link
            return URL(string: full)
        }

        var videoText: String {
            let link = data.videoLink.trimmingCharacters(in: .whitespacesAndNewlines)
            let seconds = Int(report.videoSeconds.rounded())
            let length = String(format: "%d:%02d", seconds / 60, seconds % 60)
            if !link.isEmpty { return "Walkthrough video: \(link)" + (seconds > 0 ? " (\(length))" : "") }
            if videoSent { return "Walkthrough video sent with this report" + (seconds > 0 ? " (\(length))." : ".") }
            let how = InspectionStore.videoSource(report.id)?.uploaded == true ? "uploaded" : "recorded"
            if report.hasVideo { return "Walkthrough video \(how) (\(length)). Available on request." }
            return "No video was recorded at this inspection."
        }

        // MARK: Appliance register

        /// The register, compact: evidence of what was there, compared with the ingoing register.
        mutating func appliances() {
            let table = ApplianceTable(report: report, width: w, compact: true)
            guard !table.isEmpty else { return }
            if y + 120 > bottom { newPage() } else { y += 22 }
            draw("Appliance Register", in: CGRect(x: m, y: y, width: w, height: 22), font: font(15, .semibold))
            y += 24
            y += draw(table.intro, in: CGRect(x: m, y: y, width: w, height: 40), font: font(7.5), color: grey) + 6
            y += table.drawHeader(ctx.cgContext, x: m, y: y)
            let measuring = self.measuring
            let blur = edge.blurFaces == true
            let id = report.id
            for line in table.lines {
                let h = table.rowHeight(line)
                if y + h > bottom {
                    newPage()
                    y += table.drawHeader(ctx.cgContext, x: m, y: y)
                }
                table.drawRow(line, ctx.cgContext, x: m, y: y) { p in
                    guard !measuring, let loaded = InspectionStore.image(id, p) else { return nil }
                    let small = ReportPhotoTools.compressed(loaded, side: 600, quality: 0.6)
                    return blur ? ReportPhotoTools.facesBlurred(small) : small
                }
                y += h
            }
        }

        // MARK: Recommendations

        mutating func recommendations() {
            newPage()
            draw("Recommendations", in: CGRect(x: m, y: y, width: w, height: 28), font: font(20, .semibold))
            y += 38
            let text = report.routineRecommendations(areas)
            for paragraph in text.components(separatedBy: "\n") where !paragraph.trimmingCharacters(in: .whitespaces).isEmpty {
                let h = height(paragraph, width: w, font: font(10))
                if y + h > bottom { newPage() }
                draw(paragraph, in: CGRect(x: m, y: y, width: w, height: h + 2), font: font(10))
                y += h + 8
            }
            var tenancy: [String] = []
            let rent = data.rentAmount.trimmingCharacters(in: .whitespaces)
            if !rent.isEmpty { tenancy.append("The current rent on this property is \(rent).") }
            let end = data.tenancyEnd.trimmingCharacters(in: .whitespaces)
            if !end.isEmpty { tenancy.append("The fixed term agreement is due to expire on \(end).") }
            if !tenancy.isEmpty {
                if y + 60 > bottom { newPage() }
                y += 10
                draw("Tenancy Detail", in: CGRect(x: m, y: y, width: w, height: 18), font: font(13, .semibold))
                y += 24
                for t in tenancy {
                    y += draw(t, in: CGRect(x: m, y: y, width: w, height: 30), font: font(10)) + 8
                }
            }
            // One "Inspected by" line, with the agent's signature only when one was drawn.
            if y + 130 > bottom { newPage() }
            y += 20
            if let name = report.startAgent.fileName,
               let image = UIImage(contentsOfFile: InspectionStore.signatureURL(report.id, name).path) {
                let box = CGRect(x: m, y: y, width: 200, height: 60)
                if !measuring { drawFitted(image, in: box.insetBy(dx: 8, dy: 6)) }
                line(m, y + 62, m + 200, y + 62, width: 0.6, color: rule)
                y += 68
            }
            let who = NSMutableAttributedString(string: "Inspected by ", attributes: [.font: font(9), .foregroundColor: ink])
            who.append(NSAttributedString(string: inspectedBy.isEmpty ? "Not recorded" : inspectedBy, attributes: [.font: font(9, .semibold), .foregroundColor: ink]))
            who.draw(with: CGRect(x: m, y: y, width: w, height: 12), options: [.usesLineFragmentOrigin], context: nil)
            y += 14
            draw("Report completed on \(inspectedOn)", in: CGRect(x: m, y: y, width: w, height: 12), font: font(9))
            y += 14
        }

        // MARK: Photos

        /// Each area's photos under its heading, portrait photos three to a row in portrait cells and
        /// landscape photos two to a row in landscape cells, each filling its cell.
        mutating func photos() {
            let shown = areas.filter { !$0.notApplicable && !$0.photos.isEmpty }
            guard !shown.isEmpty else { return }
            let gap: CGFloat = 10
            newPage()
            for area in shown {
                var portrait: [ReportPhoto] = []
                var landscape: [ReportPhoto] = []
                for p in area.photos {
                    let size = RoutineReportPDF.size(report, p) ?? CGSize(width: 4, height: 3)
                    if size.height > size.width * 1.05 { portrait.append(p) } else { landscape.append(p) }
                }
                var rows: [(photos: [ReportPhoto], cols: Int, cellH: CGFloat)] = []
                let tallW = (w - 2 * gap) / 3
                let wideW = (w - gap) / 2
                for start in stride(from: 0, to: portrait.count, by: 3) {
                    rows.append((photos: Array(portrait[start..<min(start + 3, portrait.count)]), cols: 3, cellH: (tallW * 4 / 3).rounded()))
                }
                for start in stride(from: 0, to: landscape.count, by: 2) {
                    rows.append((photos: Array(landscape[start..<min(start + 2, landscape.count)]), cols: 2, cellH: (wideW * 3 / 4).rounded()))
                }
                // The heading never sits alone at the bottom of a page.
                if y + 30 + (rows.first?.cellH ?? 0) > bottom { newPage() }
                draw(area.name, in: CGRect(x: m, y: y, width: w, height: 20), font: font(15, .semibold))
                y += 28
                for row in rows {
                    if y + row.cellH > bottom { newPage() }
                    let cellW = row.cols == 3 ? tallW : wideW
                    for (n, p) in row.photos.enumerated() {
                        photo(p, in: CGRect(x: m + CGFloat(n) * (cellW + gap), y: y, width: cellW, height: row.cellH))
                    }
                    y += row.cellH + gap
                }
                y += 16
            }
        }
    }
}
