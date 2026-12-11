import CoreText
import UIKit

/// Prints the condition report in the Schedule 2 layout: landscape A4 tables room by room,
/// what changed since the start (outgoing reports), the standards pages, signatures, the photos,
/// the bubbles from the walk-through video, then area notes and spoken notes.
enum ConditionReportPDF {
    static let page = CGRect(x: 0, y: 0, width: 841.89, height: 595.28)
    static let margin: CGFloat = 28

    /// `previous` is the last report for the address, which a periodic report's "Changed since last
    /// inspection?" column is worked out from.
    static func write(_ report: ConditionReport, previous: ConditionReport? = nil, videoSent: Bool = false) -> URL? {
        // Every periodic report, old or new, is printed as a routine report.
        if report.usesRoutineFormat { return RoutineReportPDF.write(report, previous: previous, videoSent: videoSent) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(report.fileName())
        // A first pass without the pictures counts the pages, so every page can say "3 of 12".
        var pages = 0
        let look = Look(report)
        _ = UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            var counter = Printer(ctx: ctx, report: report)
            counter.look = look
            counter.measuring = true
            counter.everything()
            pages = counter.pageNumber
        }
        // The real pass is written straight to the file a page at a time, so a report with hundreds of
        // photos is never held in memory whole.
        do {
            try UIGraphicsPDFRenderer(bounds: page).writePDF(to: url) { ctx in
                var printer = Printer(ctx: ctx, report: report)
                printer.look = look
                printer.pageTotal = pages
                printer.everything()
            }
        } catch { return nil }
        return url
    }

    /// How the report is used, as the NSW form sets it out, in short.
    static let instructions = [
        "The landlord or agent completes this report and gives the tenant two copies (or one electronic copy) before or when the tenant signs the residential tenancy agreement.",
        "The tenant checks the report carefully, notes in the tenant columns whether they agree with each item and adds any comments, signs it, and returns one copy within 7 days of moving in. The tenant keeps the other copy.",
        "Y means yes and N means no. Clean, Undamaged and Working (and Keys, where it applies) are answered for every item; an N is printed in red. \"Refer to image\" gives the numbers of that area's photographs at the back of the report.",
        "At the end of the tenancy this report is used to compare the condition of the premises at the start and at the end. Photographs and video recordings are not a substitute for accurate written descriptions.",
    ]

    /// How to complete a commercial condition report (a lease, a lessor and a lessee; no tenancy form).
    static let commercialInstructions = [
        "The lessor or agent completes this report at the start of the lease and gives the lessee a copy.",
        "The lessee checks the report, notes in the lessee columns whether they agree with each item and adds any comments, signs it and returns a copy.",
        "Y means yes and N means no. Clean, Undamaged and Working are answered for every item; an N is printed in red. \"Refer to image\" gives the numbers of the item's photographs at the back of the report.",
        "At the end of the lease this report is used to compare the condition of the premises at the start and at the end (make good). Photographs and video recordings are not a substitute for accurate written descriptions.",
    ]

    /// What the reference layout prints on every page, read once: the agency's heading, the logo,
    /// the signatures in the footer, page 1's details and the photos' numbers.
    struct Look {
        var agency = AgencyDetails()
        var logo: UIImage?
        var agentSignature: UIImage?
        var tenantSignature: UIImage?
        var agentDate = ""
        var tenantDate = ""
        var front = FrontDetails()
        var images: [AreaImage] = []
        var references: [UUID: [ReportPhase: [Int]]] = [:]

        init() {}

        init(_ report: ConditionReport) {
            agency = RoutineReportPDF.agency(report)
            // Kept as it is (a PNG keeps its transparent background); the one picture is reused on every page.
            logo = RoutineReportPDF.logo.map { ReportPhotoTools.fitted($0, side: 500) }
            let end = report.phase == .end
            let agent = end ? report.endAgent : report.startAgent
            let tenant = end ? report.endTenant : report.startTenant
            func signature(_ s: ReportSignature) -> UIImage? {
                guard let name = s.fileName else { return nil }
                return UIImage(contentsOfFile: InspectionStore.signatureURL(report.id, name).path)
            }
            agentSignature = signature(agent)
            // The first tenant who signed when the form's own tenant signature is blank.
            tenantSignature = signature(tenant) ?? report.tenants.first { $0.signature.isSigned }.flatMap { signature($0.signature) }
            agentDate = agent.date
            tenantDate = tenant.date.isEmpty ? (report.tenants.first { $0.signature.isSigned }?.signature.date ?? "") : tenant.date
            front = report.frontDetails(inspector: RoutineReportPDF.inspector(report))
            images = report.numberedImages
            references = report.imageReferences
        }
    }

    /// The reference report's words for page 1, in short.
    static let importantInformation = [
        "It is a requirement that a condition report be completed by the landlord and the tenant. This condition report is an important record of the condition of the residential premises when the tenancy begins and may be used as evidence of the state of repair or general condition of the premises at the start of the tenancy. It is important to complete the report accurately.",
        "At the end of the tenancy the premises will be inspected and their condition at that time compared with the condition stated in this report.",
        "A condition report should be filled out whether or not a rental bond is paid. If you do not have enough space on the report, attach a separate sheet.",
        "Call Fair Trading on 13 32 20 or visit the website for information about the rights and responsibilities of landlords and tenants before completing the condition report.",
    ]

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
        var look = Look()
        var y: CGFloat = 0
        var pageNumber = 0
        /// Pages in the whole report, once counted. 0 while counting.
        var pageTotal = 0
        /// Counting pages only: pictures are not drawn.
        var measuring = false

        /// Every part of the report in order. Signatures come last.
        mutating func everything() {
            if byArea {
                referenceOrder()
                return
            }
            rooms()
            checks()
            appliances()
            handover()
            sitePhotoPages()
            tenantAnswers()
            tenantPhotoPages()
            comparison()
            // The residential standards questions are not part of a commercial report.
            if !report.isCommercial { questions() }
            details()
            photos()
            pins()
            notes()
            signOffRecord()
            referencePages()
            signatures()
        }

        /// The reference report's order: the front pages (details, instructions, the standards
        /// questions, smoke alarms, furniture, signatures), one table per area, then the photographs.
        mutating func referenceOrder() {
            cover()
            // The residential standards questions are not part of a commercial report.
            if !report.isCommercial { questions() }
            checks()
            details()
            signatures()
            areaTables()
            appliances()
            handover()
            sitePhotoPages()
            tenantAnswers()
            tenantPhotoPages()
            comparison()
            areaPhotos()
            pins()
            notes()
            signOffRecord()
            referencePages()
        }

        /// A picture as it is printed: fitted to the page, with faces blurred when the report asks for
        /// that, and kept as a JPEG at a size that lets the whole report be emailed.
        func printable(_ image: UIImage) -> UIImage {
            let s = PhotoCompression.settings(photoCount: report.photoCount)
            let shown = edge.blurFaces == true ? ReportPhotoTools.facesBlurred(image) : image
            return ReportPhotoTools.compressed(shown, side: CGFloat(s.side), quality: CGFloat(s.quality))
        }

        /// A frame from the video as it is printed small beside a bubble or a note: faces blurred when
        /// asked, and compressed to a JPEG so the report stays small enough to email.
        func notePicture(_ raw: UIImage) -> UIImage {
            let shown = edge.blurFaces == true ? ReportPhotoTools.facesBlurred(raw) : raw
            return ReportPhotoTools.compressed(shown, side: CGFloat(PhotoCompression.notePicture.side) * 0.67,
                                               quality: CGFloat(PhotoCompression.notePicture.quality))
        }

        /// Draws a picture centred in a frame, keeping its shape.
        func drawFitted(_ image: UIImage, in frame: CGRect) {
            guard image.size.width > 0, image.size.height > 0 else { return }
            let s = min(frame.width / image.size.width, frame.height / image.size.height)
            let size = CGSize(width: image.size.width * s, height: image.size.height * s)
            image.draw(in: CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height))
        }

        /// A grid of captioned pictures, three across, on as many pages as it takes.
        mutating func photoGrid(_ entries: [(title: String, photo: ReportPhoto)], heading: String) {
            guard !entries.isEmpty else { return }
            let m = ConditionReportPDF.margin
            let cols = 3, rowsPerPage = 2
            let cellW = (ConditionReportPDF.page.width - 2 * m - CGFloat(cols - 1) * 14) / CGFloat(cols)
            let cellH = (bottom - top0 - 14) / CGFloat(rowsPerPage)
            for (n, entry) in entries.enumerated() {
                let slot = n % (cols * rowsPerPage)
                if slot == 0 { newPage(heading) }
                let x = m + CGFloat(slot % cols) * (cellW + 14)
                let top = top0 + CGFloat(slot / cols) * (cellH + 14)
                let frame = CGRect(x: x, y: top, width: cellW, height: cellH - 34)
                ctx.cgContext.setFillColor(UIColor(white: 0.95, alpha: 1).cgColor)
                ctx.cgContext.fill(frame)
                if !measuring {
                    autoreleasepool {
                        if let loaded = InspectionStore.image(report.id, entry.photo) { drawFitted(printable(loaded), in: frame) }
                    }
                }
                draw(entry.title, in: CGRect(x: x, y: frame.maxY + 4, width: cellW, height: 20), font: font(7.5, .semibold))
                if !entry.photo.caption.isEmpty {
                    draw(entry.photo.caption, in: CGRect(x: x, y: frame.maxY + 23, width: cellW, height: 10), font: font(7), color: grey)
                }
            }
        }

        /// Photos of keys, furniture, pets, the garden and bins.
        mutating func sitePhotoPages() {
            var entries: [(title: String, photo: ReportPhoto)] = []
            for group in report.sitePhotoGroups {
                for p in group.photos { entries.append((group.title, p)) }
            }
            photoGrid(entries, heading: "Keys, furniture and other notes: photographs")
        }

        /// Photos the tenant attached to their comments.
        mutating func tenantPhotoPages() {
            var entries: [(title: String, photo: ReportPhoto)] = []
            for room in report.rooms {
                for item in room.items {
                    if let p = report.tenantNote(item)?.photo { entries.append(("\(report.partyWord)'s photo · \(room.name) · \(item.title)", p)) }
                }
            }
            photoGrid(entries, heading: "\(report.partyWord)'s photographs")
        }

        /// An ingoing report made somewhere else, attached as it was supplied.
        mutating func referencePages() {
            let files = report.referenceFiles
            guard !files.isEmpty else { return }
            let m = ConditionReportPDF.margin, w = ConditionReportPDF.page.width - 2 * m
            let area = CGRect(x: m, y: top0, width: w, height: bottom - top0 - 8)
            for name in files {
                let url = InspectionStore.referenceURL(report.id, name)
                if name.lowercased().hasSuffix(".pdf"), let doc = CGPDFDocument(url as CFURL) {
                    for n in 1...max(1, doc.numberOfPages) {
                        guard let pdfPage = doc.page(at: n) else { continue }
                        newPage("Ingoing report supplied: \(name), page \(n)")
                        if measuring { continue }
                        let box = pdfPage.getBoxRect(.mediaBox)
                        guard box.width > 0, box.height > 0 else { continue }
                        let s = min(area.width / box.width, area.height / box.height)
                        let c = ctx.cgContext
                        c.saveGState()
                        // PDF pages are drawn bottom-up.
                        c.translateBy(x: area.midX - box.width * s / 2, y: area.midY + box.height * s / 2)
                        c.scaleBy(x: s, y: -s)
                        c.translateBy(x: -box.minX, y: -box.minY)
                        c.drawPDFPage(pdfPage)
                        c.restoreGState()
                    }
                } else {
                    newPage("Ingoing report supplied: \(name)")
                    if measuring { continue }
                    autoreleasepool {
                        if let image = UIImage(contentsOfFile: url.path) { drawFitted(ReportPhotoTools.compressed(image, side: 1600, quality: 0.6), in: area) }
                    }
                }
            }
        }

        var edge: ReportEdgeData { report.edge ?? ReportEdgeData() }
        var pageLabel: String { pageTotal > 0 ? "\(pageNumber) of \(pageTotal)" : "\(pageNumber)" }
        var inspectedLine: String {
            let f = DateFormatter()
            f.dateFormat = "dd/MM/yyyy"
            let on = edge.inspectedOn ?? f.string(from: report.createdAt)
            return edge.inspectedBy.map { "Inspected \(on) by \($0)" } ?? "Inspected \(on)"
        }

        let ink = UIColor.black
        let grey = UIColor(white: 0.45, alpha: 1)
        let rule = UIColor(white: 0.75, alpha: 1)

        /// The system font with a plain colon: San Francisco raises the colon between digits ("0:02",
        /// "16:57") with a contextual alternate, which a PDF reader copies and searches as a stray ":" on a
        /// line of its own ("video 0 02"). Turned off so times read as written.
        func font(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            let plain = base.fontDescriptor.addingAttributes([
                .featureSettings: [[UIFontDescriptor.FeatureKey.type: kContextualAlternatesType,
                                    UIFontDescriptor.FeatureKey.selector: kContextualAlternatesOffSelector]],
            ])
            return UIFont(descriptor: plain, size: size)
        }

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
            if byArea {
                referencePage(heading)
                return
            }
            ctx.beginPage()
            pageNumber += 1
            let m = ConditionReportPDF.margin, w = ConditionReportPDF.page.width
            draw(report.isCommercial ? report.displayTitle : (report.kind == .periodic ? "Periodic inspection report" : "Condition report"), in: CGRect(x: m, y: 20, width: 300, height: 16), font: font(12, .bold))
            draw("Address of premises: \(report.address)   ·   \(inspectedLine)", in: CGRect(x: m, y: 36, width: w - 2 * m - 220, height: 12), font: font(8.5))
            draw(heading, in: CGRect(x: w - m - 300, y: 22, width: 300, height: 12), font: font(8.5, .semibold), align: .right)
            draw(report.isCommercial ? "\(report.displayTitle)   \(pageLabel)" : "Residential Tenancies Regulation 2019 Schedule 2: Condition report   \(pageLabel)",
                 in: CGRect(x: m, y: ConditionReportPDF.page.height - 20, width: w - 2 * m, height: 10), font: font(6.5), color: grey, align: .right)
            if let stamp = ReportSeal.stamp(report) {
                // The finalised stamp, on every page.
                draw(stamp, in: CGRect(x: m, y: ConditionReportPDF.page.height - 20, width: w - 2 * m - 270, height: 10), font: font(6), color: grey)
            }
            line(m, 52, w - m, 52, width: 1, color: ink)
            y = 60
        }

        var bottom: CGFloat { ConditionReportPDF.page.height - (byArea ? 46 : 30) }
        /// Where a page's content starts under its heading.
        var top0: CGFloat { byArea ? 92 : 62 }
        /// Page 1 has the address in its own box, not under the heading.
        var onCover = false

        let navy = UIColor(red: 0.04, green: 0.07, blue: 0.13, alpha: 1)
        let tickGreen = UIColor(red: 0.30, green: 0.69, blue: 0.40, alpha: 1)
        let linkBlue = UIColor(red: 0.13, green: 0.45, blue: 0.75, alpha: 1)
        let band = UIColor(white: 0.93, alpha: 1)

        func fill(_ rect: CGRect, _ color: UIColor) {
            ctx.cgContext.setFillColor(color.cgColor)
            ctx.cgContext.fill(rect)
        }

        /// A page in the reference layout: the agency's heading at the top (logo, name, office, phone,
        /// inspector, the report's title), the address of the premises, and the signature footer with
        /// the page number at the bottom.
        mutating func referencePage(_ heading: String) {
            ctx.beginPage()
            pageNumber += 1
            let m = ConditionReportPDF.margin, W = ConditionReportPDF.page.width, H = ConditionReportPDF.page.height
            let a = look.agency
            // The logo, or the agency's name in a dark box as the reference prints it.
            let logoBox = CGRect(x: m, y: 12, width: 104, height: 42)
            var textX = m
            if let logo = look.logo, logo.size.width > 0 {
                if !measuring { drawFitted(logo, in: logoBox) }
                textX = logoBox.maxX + 14
            } else if !a.name.isEmpty {
                fill(logoBox, navy)
                draw(a.name.uppercased(), in: CGRect(x: logoBox.minX + 4, y: logoBox.midY - 7, width: logoBox.width - 8, height: 14),
                     font: font(9, .semibold), color: .white, align: .center)
                textX = logoBox.maxX + 14
            }
            draw(a.name.uppercased(), in: CGRect(x: textX, y: 13, width: 260, height: 14), font: font(11, .bold))
            for (i, text) in a.addressLines.enumerated() {
                draw(text, in: CGRect(x: textX, y: 29 + CGFloat(i) * 10, width: 150, height: 10), font: font(7.5))
            }
            if !a.phone.isEmpty { draw("T: \(a.phone)", in: CGRect(x: textX + 150, y: 29, width: 110, height: 10), font: font(7.5)) }
            let inspector = look.front.inspector
            if !inspector.isEmpty { draw("Inspector: \(inspector)", in: CGRect(x: textX + 265, y: 29, width: 170, height: 10), font: font(7.5)) }
            let title = ReportHeading.title(kind: report.kind, commercial: report.isCommercial)
            draw(title, in: CGRect(x: W - m - 260, y: 13, width: 260, height: 14), font: font(11, .bold), align: .right)
            for (i, text) in ReportHeading.subtitle(kind: report.kind, commercial: report.isCommercial).enumerated() {
                draw(text, in: CGRect(x: W - m - 260, y: 29 + CGFloat(i) * 10, width: 260, height: 10), font: font(7.5), color: grey, align: .right)
            }
            line(m, 58, W - m, 58, width: 1, color: ink)
            if !onCover {
                draw("Address of premises", in: CGRect(x: m, y: 62, width: 300, height: 9), font: font(6.5), color: grey)
                draw(report.address, in: CGRect(x: m, y: 71, width: W - 2 * m - 260, height: 14), font: font(10.5, .bold))
                if !heading.isEmpty { draw(heading, in: CGRect(x: W - m - 250, y: 73, width: 250, height: 11), font: font(8, .semibold), color: grey, align: .right) }
            }
            // The footer: who signed, when, and the page.
            let fy = H - 36
            line(m, fy - 4, W - m, fy - 4, width: 0.5, color: rule)
            draw("Inspector Signature", in: CGRect(x: m, y: fy + 6, width: 80, height: 10), font: font(7))
            if !measuring, let sig = look.agentSignature { drawFitted(sig, in: CGRect(x: m + 82, y: fy, width: 70, height: 20)) }
            draw("Date", in: CGRect(x: m + 160, y: fy + 6, width: 24, height: 10), font: font(7))
            draw(look.agentDate, in: CGRect(x: m + 186, y: fy + 6, width: 70, height: 10), font: font(7.5, .semibold))
            draw(report.partyWord, in: CGRect(x: m + 280, y: fy + 6, width: 50, height: 10), font: font(7))
            if !measuring, let sig = look.tenantSignature { drawFitted(sig, in: CGRect(x: m + 330, y: fy, width: 70, height: 20)) }
            draw("Date", in: CGRect(x: m + 410, y: fy + 6, width: 24, height: 10), font: font(7))
            draw(look.tenantDate, in: CGRect(x: m + 436, y: fy + 6, width: 70, height: 10), font: font(7.5, .semibold))
            draw(pageTotal > 0 ? "\(pageNumber)/\(pageTotal)" : "\(pageNumber)", in: CGRect(x: W - m - 60, y: fy + 6, width: 60, height: 10),
                 font: font(7.5), align: .right)
            if let stamp = ReportSeal.stamp(report) {
                draw(stamp, in: CGRect(x: m, y: H - 13, width: W - 2 * m, height: 9), font: font(6), color: grey)
            }
            y = onCover ? 68 : top0
        }

        /// A round Y or N, green or red, as the reference prints ticks; NT, NI and N/A in grey.
        func tick(_ letter: String, centre: CGPoint) {
            guard !letter.isEmpty else { return }
            let r: CGFloat = letter.count > 1 ? 7 : 5.5
            let dot = CGRect(x: centre.x - r, y: centre.y - r, width: 2 * r, height: 2 * r)
            let colour = letter == "Y" ? tickGreen : letter == "N" ? red : UIColor(white: 0.62, alpha: 1)
            ctx.cgContext.setFillColor(colour.cgColor)
            ctx.cgContext.fillEllipse(in: dot)
            draw(letter, in: CGRect(x: dot.minX - 2, y: centre.y - 4.2, width: dot.width + 4, height: 9),
                 font: font(letter.count > 1 ? 5.5 : 6.5, .bold), color: .white, align: .center)
        }

        /// The reference report's layout for an ingoing or outgoing report, residential or commercial:
        /// front pages first, a Keys column, "Refer to image: 3 4" and photos numbered through the
        /// report, four a page, with the agency's heading and the signature footer on every page.
        var byArea: Bool { report.kind != .periodic }
        var keysOn: Bool { byArea }
        var agentX: CGFloat { ConditionReportPDF.colAgent + (keysOn ? 20 : 0) }
        var endCommentX: CGFloat { ConditionReportPDF.colEndComment + (keysOn ? 20 : 0) }
        let red = UIColor(red: 0.80, green: 0.10, blue: 0.10, alpha: 1)

        func refs(_ numbers: [Int]) -> String {
            if byArea { return ConditionReport.referText(numbers) }
            let text = ConditionReport.photoRangeText(numbers)
            return text.isEmpty ? "" : "(\(text))"
        }

        // MARK: Rooms

        mutating func tableHeader() {
            let P = ConditionReportPDF.self
            let f = font(6, .semibold)
            draw(report.kind == .periodic ? "Condition of premises at this inspection" : (report.isCommercial ? "Condition of premises at START of lease" : "Condition of premises at START of tenancy"), in: CGRect(x: P.colStart, y: y, width: P.colEnd - P.colStart, height: 9), font: font(7, .bold), align: .center)
            draw(report.kind == .periodic ? "" : (report.isCommercial ? "Condition of premises at END of lease (make good)" : "Condition of premises at END of tenancy"), in: CGRect(x: P.colEnd, y: y, width: P.colRight - P.colEnd, height: 9), font: font(7, .bold), align: .center)
            y += 11
            for (i, t) in ["Clean", "Undam.", "Work."].enumerated() {
                draw(t, in: CGRect(x: P.colStart + CGFloat(i) * 20, y: y, width: 20, height: 8), font: f, align: .center)
                draw(t, in: CGRect(x: P.colEnd + CGFloat(i) * 20, y: y, width: 20, height: 8), font: f, align: .center)
            }
            if keysOn {
                draw("Keys", in: CGRect(x: P.colStart + 60, y: y, width: 20, height: 8), font: f, align: .center)
                draw("Keys", in: CGRect(x: P.colEnd + 60, y: y, width: 20, height: 8), font: f, align: .center)
            }
            draw(keysOn ? "Inspector comments" : "Landlord/agent comments", in: CGRect(x: agentX + 3, y: y, width: 170, height: 8), font: f)
            draw("Agrees", in: CGRect(x: P.colAgree, y: y, width: 24, height: 8), font: f, align: .center)
            draw("\(report.partyWord) comments", in: CGRect(x: P.colTenant + 3, y: y, width: 130, height: 8), font: f)
            draw("Comments", in: CGRect(x: endCommentX + 3, y: y, width: 160, height: 8), font: f)
            y += 10
            line(P.colItem, y, P.colRight, y, width: 0.8, color: ink)
        }

        mutating func rooms() {
            let P = ConditionReportPDF.self
            newPage("\(report.partyWord) received a copy of this report on: \(report.tenantReceivedCopyOn)")
            tableHeader()
            let body = font(7), bold = font(7.5, .bold)
            // Each row says which numbered photographs at the back are its own.
            var photoNumbers: [UUID: [ReportPhase: [Int]]] = [:]
            var rowOfPhoto: [UUID: UUID] = [:]
            for room in report.rooms {
                for item in room.items {
                    // A photo whose row name wasn't checked isn't referred to from the row.
                    for p in item.photos where p.labelShown { rowOfPhoto[p.id] = item.id }
                }
            }
            if byArea {
                // Numbered within each area, as the photo pages print them ("Image 3: Walls").
                for image in report.areaImages {
                    guard let row = image.itemID, image.verified else { continue }
                    photoNumbers[row, default: [:]][image.photo.phase, default: []].append(image.number)
                }
            } else {
                for entry in report.numberedPhotos {
                    guard let row = rowOfPhoto[entry.photo.id] else { continue }
                    photoNumbers[row, default: [:]][entry.photo.phase, default: []].append(entry.number)
                }
            }
            for room in report.rooms {
                if y + 40 > bottom {
                    newPage("")
                    tableHeader()
                }
                ctx.cgContext.setFillColor(UIColor(white: 0.9, alpha: 1).cgColor)
                ctx.cgContext.fill(CGRect(x: P.colItem, y: y, width: P.colRight - P.colItem, height: 13))
                let notFilmed = report.isNotFilmed(room)
                let notApplicable = report.isNotApplicable(room)
                let title = room.name.uppercased() + (notApplicable ? "   ·   N/A (NOT APPLICABLE TO THIS PROPERTY)"
                    : notFilmed ? "   ·   " + ConditionReport.notFilmedWords.uppercased()
                    : report.isNotVisible(room) ? "   ·   NOT CLEARLY VISIBLE AT THIS INSPECTION" : "")
                draw(title, in: CGRect(x: P.colItem + 3, y: y + 2, width: 600, height: 10), font: bold)
                y += 13
                if notApplicable || notFilmed {
                    y += 6
                    continue
                }
                for original in room.items {
                    // What the form has no column for is printed with the comment it belongs to.
                    var item = original
                    let wear = report.wearNote(original)
                    if !wear.isEmpty { item.end.comment += (item.end.comment.isEmpty ? "" : " ") + "Fair wear and tear: \(wear)" }
                    if let said = report.tenantNote(original), !said.comment.isEmpty {
                        if report.phase == .start {
                            item.start.tenantComment += (item.start.tenantComment.isEmpty ? "" : " ") + said.comment
                        } else {
                            item.end.comment += (item.end.comment.isEmpty ? "" : " ") + "\(report.partyWord): \(said.comment)"
                        }
                    }
                    let startRefs = refs(photoNumbers[original.id]?[.start] ?? [])
                    let endRefs = refs(photoNumbers[original.id]?[.end] ?? [])
                    if !startRefs.isEmpty { item.start.comment += (item.start.comment.isEmpty ? "" : (byArea ? "\n" : " ")) + startRefs }
                    if !endRefs.isEmpty { item.end.comment += (item.end.comment.isEmpty ? "" : (byArea ? "\n" : " ")) + endRefs }
                    let keys = report.keysAnswer(original).letter
                    let untested = report.isNotTested(original)
                    let notSeen = report.isNotInspected(original)
                    let hs = [height(item.name, width: 146, font: body),
                              height(item.start.comment, width: P.colAgree - agentX - 6, font: body),
                              height(item.start.tenantComment, width: P.colEnd - P.colTenant - 6, font: body),
                              height(item.end.comment, width: P.colRight - endCommentX - 6, font: body)]
                    let h = max(13, (hs.max() ?? 0) + 5)
                    if y + h > bottom {
                        newPage("")
                        tableHeader()
                    }
                    draw(item.name, in: CGRect(x: P.colItem + 3, y: y + 2.5, width: 146, height: h), font: body)
                    for (i, v) in [item.start.clean, item.start.undamaged, item.start.working].enumerated() {
                        let letter = notSeen && report.phase == .start ? "NI" : i == 2 && untested && report.phase == .start && v == .unset ? "NT" : v.letter
                        draw(letter, in: CGRect(x: P.colStart + CGFloat(i) * 20, y: y + 2.5, width: 20, height: 9), font: font(7, .semibold),
                             color: letter == "N" ? red : nil, align: .center)
                    }
                    if keysOn, report.phase == .start {
                        draw(keys, in: CGRect(x: P.colStart + 60, y: y + 2.5, width: 20, height: 9), font: font(7, .semibold),
                             color: keys == "N" ? red : nil, align: .center)
                    }
                    draw(item.start.comment, in: CGRect(x: agentX + 3, y: y + 2.5, width: P.colAgree - agentX - 6, height: h), font: body)
                    draw(item.start.tenantAgrees.letter, in: CGRect(x: P.colAgree, y: y + 2.5, width: 24, height: 9), font: font(7, .semibold), align: .center)
                    draw(item.start.tenantComment, in: CGRect(x: P.colTenant + 3, y: y + 2.5, width: P.colEnd - P.colTenant - 6, height: h), font: body)
                    for (i, v) in [item.end.clean, item.end.undamaged, item.end.working].enumerated() {
                        let letter = notSeen && report.phase == .end ? "NI" : i == 2 && untested && report.phase == .end && v == .unset ? "NT" : v.letter
                        draw(letter, in: CGRect(x: P.colEnd + CGFloat(i) * 20, y: y + 2.5, width: 20, height: 9), font: font(7, .semibold),
                             color: letter == "N" ? red : nil, align: .center)
                    }
                    if keysOn, report.phase == .end {
                        draw(keys, in: CGRect(x: P.colEnd + 60, y: y + 2.5, width: 20, height: 9), font: font(7, .semibold),
                             color: keys == "N" ? red : nil, align: .center)
                    }
                    draw(item.end.comment, in: CGRect(x: endCommentX + 3, y: y + 2.5, width: P.colRight - endCommentX - 6, height: h), font: body)
                    for x in [P.colItem, P.colStart, P.colStart + 20, P.colStart + 40, P.colStart + 60, agentX, P.colAgree, P.colTenant, P.colEnd, P.colEnd + 20, P.colEnd + 40, P.colEnd + 60, endCommentX, P.colRight] {
                        line(x, y, x, y + h)
                    }
                    y += h
                    line(P.colItem, y, P.colRight, y)
                }
                y += 6
            }
            if !(edge.notTested ?? []).isEmpty {
                if y + 12 > bottom { newPage("") }
                draw("NT = not tested at this inspection (for example, power or water was off).", in: CGRect(x: P.colItem, y: y, width: 500, height: 10), font: font(7), color: grey)
                y += 12
            }
            if !(edge.notInspected ?? []).isEmpty {
                if y + 12 > bottom { newPage("") }
                draw("NI = not inspected at this inspection (for example, locked or out of reach).", in: CGRect(x: P.colItem, y: y, width: 500, height: 10), font: font(7), color: grey)
                y += 12
            }
        }

        // MARK: The reference layout's area tables

        /// Column edges of the reference table: the ingoing report has one set of ticks (Clean,
        /// Undamaged, Working, Keys), the inspector's comments, the tenant's agreement and comments; the
        /// outgoing report adds the END of tenancy ticks and comments beside the START ones.
        struct RefColumns {
            var item: CGFloat, ticks: CGFloat, comment: CGFloat, commentW: CGFloat, agree: CGFloat
            var tenant: CGFloat, tenantW: CGFloat
            var endTicks: CGFloat?, endComment: CGFloat?, endCommentW: CGFloat
            static let tickW: CGFloat = 26

            init(outgoing: Bool, left m: CGFloat, right r: CGFloat) {
                item = m
                let t = RefColumns.tickW
                if outgoing {
                    let tickX = m + 118, commentX = tickX + 4 * t + 4
                    let agreeX = commentX + 196 + 4, tenantX = agreeX + 30
                    let endCommentX = tenantX + 4 + 4 * t + 4
                    ticks = tickX
                    comment = commentX
                    commentW = 196
                    agree = agreeX
                    tenant = tenantX
                    tenantW = 0
                    endTicks = tenantX + 4
                    endComment = endCommentX
                    endCommentW = r - endCommentX
                } else {
                    let tickX = m + 150, commentX = tickX + 4 * t + 8
                    let agreeX = commentX + 300 + 8, tenantX = agreeX + 40
                    ticks = tickX
                    comment = commentX
                    commentW = 300
                    agree = agreeX
                    tenant = tenantX
                    tenantW = r - tenantX
                    endTicks = nil
                    endComment = nil
                    endCommentW = 0
                }
            }
        }

        var refColumns: RefColumns {
            RefColumns(outgoing: report.kind == .outgoing, left: ConditionReportPDF.margin,
                       right: ConditionReportPDF.page.width - ConditionReportPDF.margin)
        }

        mutating func areaTableHeader() {
            let k = refColumns
            let f = font(7, .semibold)
            let right = ConditionReportPDF.page.width - ConditionReportPDF.margin
            if let e = k.endTicks {
                let term = report.isCommercial ? "lease" : "tenancy"
                draw("START of \(term)", in: CGRect(x: k.ticks, y: y, width: k.agree + 30 - k.ticks, height: 9), font: font(7, .bold), align: .center)
                draw("END of \(term)", in: CGRect(x: e, y: y, width: right - e, height: 9), font: font(7, .bold), align: .center)
                y += 11
            }
            for (i, t) in ["Clean", "Undamaged", "Working", "Keys"].enumerated() {
                draw(t, in: CGRect(x: k.ticks + CGFloat(i) * RefColumns.tickW - 4, y: y + 6, width: RefColumns.tickW + 8, height: 9), font: font(6.5), align: .center)
                if let e = k.endTicks {
                    draw(t, in: CGRect(x: e + CGFloat(i) * RefColumns.tickW - 4, y: y + 6, width: RefColumns.tickW + 8, height: 9), font: font(6.5), align: .center)
                }
            }
            draw("Inspector Comments", in: CGRect(x: k.comment, y: y + 6, width: k.commentW, height: 9), font: f)
            draw("\(report.partyWord) Agrees", in: CGRect(x: k.agree - 4, y: y + 1, width: 36, height: 18), font: font(6.5), align: .center)
            if k.tenantW > 0 { draw("\(report.partyWord) Comments", in: CGRect(x: k.tenant, y: y + 6, width: k.tenantW, height: 9), font: f) }
            if let e = k.endComment { draw("Comments", in: CGRect(x: e, y: y + 6, width: k.endCommentW, height: 9), font: f) }
            y += 22
        }

        /// One table per area, as the reference prints them: a dark bar with the area's name, then a row
        /// for each item with round Y and N ticks, the comment only where there is something to note,
        /// and "Refer to image: 182 183" for the item's photographs.
        mutating func areaTables() {
            let k = refColumns
            let m = ConditionReportPDF.margin
            let right = ConditionReportPDF.page.width - m
            newPage("\(report.partyWord) received a copy of this report on: \(report.tenantReceivedCopyOn)")
            areaTableHeader()
            let body = font(7.5)
            let refs = look.references
            for room in report.rooms {
                if y + 46 > bottom {
                    newPage("")
                    areaTableHeader()
                }
                fill(CGRect(x: m, y: y, width: right - m, height: 20), navy)
                let notApplicable = report.isNotApplicable(room)
                // An area the video never went into is one line, not a table of blank rows.
                let notFilmed = report.isNotFilmed(room)
                let title = room.name + (notApplicable ? "   ·   N/A (not applicable to this property)"
                    : notFilmed ? "   ·   " + ConditionReport.notFilmedWords.lowercased()
                    : report.isNotVisible(room) ? "   ·   not clearly visible at this inspection" : "")
                draw(title, in: CGRect(x: m + 6, y: y + 5, width: right - m - 12, height: 11), font: font(9, .bold), color: .white)
                y += 22
                if notApplicable || notFilmed { continue }
                for (rowIndex, original) in room.items.enumerated() {
                    var item = original
                    let wear = report.wearNote(original)
                    if !wear.isEmpty { item.end.comment += (item.end.comment.isEmpty ? "" : " ") + "Fair wear and tear: \(wear)" }
                    var tenantStart = item.start.tenantComment
                    if let said = report.tenantNote(original), !said.comment.isEmpty {
                        if report.phase == .start {
                            tenantStart += (tenantStart.isEmpty ? "" : " ") + said.comment
                        } else {
                            item.end.comment += (item.end.comment.isEmpty ? "" : " ") + "\(report.partyWord): \(said.comment)"
                        }
                    }
                    // Only a comment with something to note; the fair wear and tear and the tenant's words always.
                    var startText = CommentRule.printed(item.start)
                    let endText = wear.isEmpty && report.tenantNote(original) == nil ? CommentRule.printed(item.end) : item.end.comment
                    if k.tenantW == 0, !tenantStart.isEmpty { startText += (startText.isEmpty ? "" : " ") + "\(report.partyWord): \(tenantStart)" }
                    let startRefs = ConditionReport.referText(refs[original.id]?[.start] ?? [])
                    let endRefs = ConditionReport.referText(refs[original.id]?[.end] ?? [])
                    let commentW = k.commentW - 6
                    var h = max(height(item.name, width: k.ticks - k.item - 8, font: body),
                                height(startText, width: commentW, font: body) + (startRefs.isEmpty ? 0 : height(startRefs, width: commentW, font: body) + 2))
                    if k.tenantW > 0 { h = max(h, height(tenantStart, width: k.tenantW - 6, font: body)) }
                    if k.endComment != nil {
                        h = max(h, height(endText, width: k.endCommentW - 6, font: body) + (endRefs.isEmpty ? 0 : height(endRefs, width: k.endCommentW - 6, font: body) + 2))
                    }
                    h = max(20, h + 8)
                    if y + h > bottom {
                        newPage("")
                        areaTableHeader()
                        fill(CGRect(x: m, y: y, width: right - m, height: 16), navy)
                        draw("\(room.name) (continued)", in: CGRect(x: m + 6, y: y + 3, width: right - m - 12, height: 11), font: font(8.5, .bold), color: .white)
                        y += 18
                    }
                    if rowIndex % 2 == 1 { fill(CGRect(x: m, y: y, width: right - m, height: h), band) }
                    draw(item.name, in: CGRect(x: k.item + 4, y: y + 4, width: k.ticks - k.item - 8, height: h), font: body)
                    let cy = y + h / 2
                    let untested = report.isNotTested(original), notSeen = report.isNotInspected(original)
                    func letters(_ state: ItemState, _ phase: ReportPhase) -> [String] {
                        guard report.phase == phase || phase == .start else { return ["", "", "", ""] }
                        var out = [state.clean, state.undamaged, state.working].enumerated().map { i, v -> String in
                            if notSeen && report.phase == phase { return "NI" }
                            if i == 2 && untested && report.phase == phase && v == .unset { return "NT" }
                            return v.letter
                        }
                        out.append(report.phase == phase ? report.keysAnswer(original).letter : "")
                        return out
                    }
                    for (i, letter) in letters(item.start, .start).enumerated() {
                        tick(letter, centre: CGPoint(x: k.ticks + CGFloat(i) * RefColumns.tickW + RefColumns.tickW / 2, y: cy))
                    }
                    var cyText = y + 4
                    if !startText.isEmpty { cyText += draw(startText, in: CGRect(x: k.comment, y: cyText, width: commentW, height: h), font: body) + 2 }
                    if !startRefs.isEmpty { draw(startRefs, in: CGRect(x: k.comment, y: cyText, width: commentW, height: 30), font: body, color: linkBlue) }
                    if report.phase == .start || item.start.tenantAgrees != .unset {
                        tick(item.start.tenantAgrees.letter, centre: CGPoint(x: k.agree + 14, y: cy))
                    }
                    if k.tenantW > 0, !tenantStart.isEmpty {
                        draw(tenantStart, in: CGRect(x: k.tenant + 3, y: y + 4, width: k.tenantW - 6, height: h), font: body)
                    }
                    if let e = k.endTicks, let ec = k.endComment {
                        for (i, letter) in letters(item.end, .end).enumerated() {
                            tick(letter, centre: CGPoint(x: e + CGFloat(i) * RefColumns.tickW + RefColumns.tickW / 2, y: cy))
                        }
                        var ey = y + 4
                        if !endText.isEmpty { ey += draw(endText, in: CGRect(x: ec, y: ey, width: k.endCommentW - 6, height: h), font: body) + 2 }
                        if !endRefs.isEmpty { draw(endRefs, in: CGRect(x: ec, y: ey, width: k.endCommentW - 6, height: 30), font: body, color: linkBlue) }
                    }
                    y += h
                }
                y += 4
            }
        }

        // MARK: Keys, furniture and other notes

        /// What the form has no table for: keys handed over, furniture let with the premises, pets, garden, bins.
        mutating func handover() {
            let keys = (edge.keys ?? []).filter { !$0.kind.isEmpty }
            let things = (edge.inventory ?? []).filter { !$0.name.isEmpty }
            let notes = ReportEdgeData.siteNoteHeadings.compactMap { h in edge.siteNotes?[h].map { (h, $0) } }
            var rows: [(String, String)] = []
            for k in keys { rows.append(("Key or remote: \(k.kind)", "\(k.count)")) }
            for t in things { rows.append(("Furniture or equipment: \(t.name) × \(t.count)", t.condition)) }
            for n in notes { rows.append((n.0, n.1)) }
            if let label = edge.amendsLabel { rows.insert(("This report amends", label), at: 0) }
            if report.checks == nil { for lineText in report.meterNoAccessLines { rows.append(("Meter", lineText)) } }
            if let filmed = report.clipsLine { rows.append(("Video", filmed)) }
            // How each area was filmed (time, holding still, close up, what was seen), and the photos' size.
            for lineText in report.captureNoteLines { rows.append(("How it was filmed", lineText)) }
            if byArea, report.photoCount > 0 {
                let s = PhotoCompression.settings(photoCount: report.photoCount)
                let size = PhotoCompression.estimatedBytes(photoCount: report.photoCount, pages: max(pageTotal, 1))
                rows.append(("Photographs", "\(report.photoCount) photographs, printed at \(Int(s.side)) px (JPEG quality \(String(format: "%.2f", s.quality))). Report size \(PhotoCompression.sizeText(size))."))
            }
            if let off = edge.comparisonOff { rows.append(("Start and end", off)) }
            guard !rows.isEmpty else { return }
            let m = ConditionReportPDF.margin, w = ConditionReportPDF.page.width - 2 * m
            newPage("Keys, furniture and other notes")
            for (label, value) in rows {
                let h = max(14, max(height(value, width: w - 330, font: font(8.5)), height(label, width: 310, font: font(8.5, .semibold))) + 6)
                if y + h > bottom { newPage("Keys, furniture and other notes") }
                draw(label, in: CGRect(x: m, y: y + 2, width: 310, height: h), font: font(8.5, .semibold))
                draw(value, in: CGRect(x: m + 330, y: y + 2, width: w - 330, height: h), font: font(8.5))
                y += h
                line(m, y, m + w, y)
            }
        }

        // MARK: Compared with ingoing

        func changeHeader(m: CGFloat, xItem: CGFloat, xKind: CGFloat, xStart: CGFloat, xEnd: CGFloat, colW: CGFloat, start: String, end: String) {
            draw("Room", in: CGRect(x: m, y: y, width: 105, height: 10), font: font(7.5, .semibold), color: grey)
            draw("Item", in: CGRect(x: xItem, y: y, width: 120, height: 10), font: font(7.5, .semibold), color: grey)
            draw("Change", in: CGRect(x: xKind, y: y, width: 90, height: 10), font: font(7.5, .semibold), color: grey)
            draw(start, in: CGRect(x: xStart, y: y, width: colW, height: 10), font: font(7.5, .semibold), color: grey)
            draw(end, in: CGRect(x: xEnd, y: y, width: colW, height: 10), font: font(7.5, .semibold), color: grey)
        }

        /// For an outgoing report: compared with the ingoing report item by item (Comparison.swift),
        /// a table of what changed, then the photos from both inspections side by side.
        mutating func comparison() {
            guard report.hasComparison else { return }
            let m = ConditionReportPDF.margin, w = ConditionReportPDF.page.width - 2 * m
            let red = UIColor(red: 0.70, green: 0.15, blue: 0.12, alpha: 1)
            let found = ComparisonSource.outgoingChanges(report)
            let rows = found.changes
            let outDate = Comparison.dateText(report.createdAt)
            let startLabel = found.ingoing.map { "At ingoing, \(Comparison.dateText($0.date))" } ?? "At START of tenancy"
            let endLabel = "At outgoing, \(outDate)"
            let heading = "Compared with ingoing"
            newPage(heading)
            draw("COMPARED WITH THE INGOING REPORT", in: CGRect(x: m, y: y, width: w, height: 14), font: font(11, .bold))
            y += 16
            let intro = found.ingoing.map { "The ingoing report of \(Comparison.dateText($0.date)) against this outgoing inspection of \(outDate), room by room and item by item." }
                ?? "The start of the tenancy as recorded on this report against the end, item by item."
            draw(intro, in: CGRect(x: m, y: y, width: w, height: 12), font: font(8.5), color: grey)
            y += 18
            if rows.isEmpty {
                draw("No item is recorded as worse than at the start of the tenancy.", in: CGRect(x: m, y: y, width: w, height: 12), font: font(8.5))
                return
            }
            let xItem = m + 108, xKind = m + 232, xStart = m + 330, xEnd = m + 330 + (w - 330) / 2
            let colW = (w - 330) / 2 - 8
            changeHeader(m: m, xItem: xItem, xKind: xKind, xStart: xStart, xEnd: xEnd, colW: colW, start: startLabel, end: endLabel)
            y += 12
            line(m, y, m + w, y, width: 0.8, color: ink)
            for row in rows {
                let before = row.before.map { $0.text.isEmpty ? "Nothing written" : $0.text } ?? "Not recorded"
                let after = row.after.text
                let h = max(16, max(height(before, width: colW, font: font(8.5)), height(after, width: colW, font: font(8.5)),
                                    height(row.summary, width: 90, font: font(8.5))) + 6)
                if y + h > bottom {
                    newPage(heading)
                    changeHeader(m: m, xItem: xItem, xKind: xKind, xStart: xStart, xEnd: xEnd, colW: colW, start: startLabel, end: endLabel)
                    y += 12
                }
                draw(row.area, in: CGRect(x: m, y: y + 2, width: 105, height: h), font: font(8.5, .semibold))
                draw(row.item.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Whole area", in: CGRect(x: xItem, y: y + 2, width: 120, height: h), font: font(8.5))
                draw(row.summary, in: CGRect(x: xKind, y: y + 2, width: 90, height: h), font: font(8.5, .semibold),
                     color: row.kind.isDamage ? red : ink)
                draw(before, in: CGRect(x: xStart, y: y + 2, width: colW, height: h), font: font(8.5))
                draw(after, in: CGRect(x: xEnd, y: y + 2, width: colW, height: h), font: font(8.5, .semibold), color: row.kind.isDamage ? red : ink)
                y += h
                line(m, y, m + w, y)
            }
            photoPairs(rows)
        }

        // MARK: Area notes and spoken notes

        /// Each box drawn on the video, on its frame, then what was said while filming.
        mutating func notes() {
            let m = ConditionReportPDF.margin, w = ConditionReportPDF.page.width - 2 * m
            let red = UIColor(red: 0.70, green: 0.15, blue: 0.12, alpha: 1)
            let areas = report.areaList.sorted { $0.time < $1.time }
            if !areas.isEmpty {
                let video = InspectionStore.videoURL(report.id)
                let generator = FileManager.default.fileExists(atPath: video.path) ? PinFrames.generator(video) : nil
                let cols = 5, rows = 2
                let cellW = (w - CGFloat(cols - 1) * 12) / CGFloat(cols)
                let cellH = (bottom - top0 - 8) / CGFloat(rows)
                let c = ctx.cgContext
                for (n, area) in areas.enumerated() {
                    let slot = n % (cols * rows)
                    if slot == 0 { newPage("Area notes") }
                    let x = m + CGFloat(slot % cols) * (cellW + 12)
                    let top = top0 + CGFloat(slot / cols) * (cellH + 8)
                    let frame = CGRect(x: x, y: top, width: cellW, height: cellH - 50)
                    c.setFillColor(UIColor(white: 0.95, alpha: 1).cgColor)
                    c.fill(frame)
                    var shownIn = frame
                    if !measuring, let generator, let rawFrame = PinFrames.frameNow(generator, at: area.time), rawFrame.size.width > 0, rawFrame.size.height > 0 {
                        // A video frame printed small: compressed like the photos, never the raw frame (about 1 MB each).
                        let image = notePicture(rawFrame)
                        let s = min(frame.width / image.size.width, frame.height / image.size.height)
                        let size = CGSize(width: image.size.width * s, height: image.size.height * s)
                        shownIn = CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
                        image.draw(in: shownIn)
                    }
                    // The box, where it was drawn.
                    let box = CGRect(x: shownIn.minX + CGFloat(area.x) * shownIn.width, y: shownIn.minY + CGFloat(area.y) * shownIn.height,
                                     width: CGFloat(area.width) * shownIn.width, height: CGFloat(area.height) * shownIn.height)
                    c.setStrokeColor(red.cgColor)
                    c.setLineWidth(1.5)
                    c.stroke(box)
                    let name = area.label.isEmpty ? "Noted" : area.label
                    draw("\(area.room) · \(name)", in: CGRect(x: x, y: frame.maxY + 4, width: cellW, height: 18), font: font(7, .semibold), color: red)
                    draw("Video \(area.timeLabel)", in: CGRect(x: x, y: frame.maxY + 22, width: cellW, height: 9), font: font(6.5), color: grey)
                }
            }

            let said = report.spokenList.sorted { $0.time < $1.time }
            guard !said.isEmpty else { return }
            newPage("Spoken notes")
            draw("NOTES SPOKEN DURING THE WALK-THROUGH", in: CGRect(x: m, y: y, width: w, height: 14), font: font(11, .bold))
            y += 20
            for note in said {
                let h = max(16, height(note.text, width: w - 215, font: font(8.5)) + 6)
                if y + h > bottom { newPage("Spoken notes") }
                draw(note.room, in: CGRect(x: m, y: y + 2, width: 140, height: h), font: font(8.5, .semibold))
                draw("Video \(note.timeLabel)", in: CGRect(x: m + 145, y: y + 2, width: 60, height: h), font: font(8.5), color: grey)
                draw(note.text, in: CGRect(x: m + 215, y: y + 2, width: w - 215, height: h), font: font(8.5))
                y += h
                line(m, y, m + w, y)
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
            for section in ConditionReport.questionSections(for: report.isShortPeriodic ? .periodic : .ingoing) {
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

        // MARK: Checks and the tenant's answers

        /// Smoke alarms and meter readings, with the meter photos.
        mutating func checks() {
            guard report.checks != nil else { return }
            let m = ConditionReportPDF.margin, w = ConditionReportPDF.page.width - 2 * m
            let c = report.checkList
            newPage("Checks")
            draw("SMOKE ALARMS AND METERS", in: CGRect(x: m, y: y, width: w, height: 14), font: font(11, .bold))
            y += 20
            var rows: [(String, String, String?)] = []
            if c.alarmsNotApplicable {
                rows.append(("Smoke alarms", "Not applicable", nil))
            } else {
                for (i, alarm) in c.alarms.enumerated() {
                    let place = alarm.location.isEmpty ? "Smoke alarm \(i + 1)" : "Smoke alarm: \(alarm.location)"
                    let present = alarm.present == .yes ? "Present" : alarm.present == .no ? "Missing" : "Not recorded"
                    let working = alarm.working == .yes ? "working" : alarm.working == .no ? "not working" : "not tested"
                    rows.append((place, "\(present), \(working)\(alarm.tested.isEmpty ? "" : ". Tested \(alarm.tested)")", alarm.photo))
                }
            }
            // A meter that could not be reached says so, with the reason, rather than printing a blank.
            func reading(_ meter: String, _ value: String) -> String {
                guard report.meterNoAccess(meter), value.trimmingCharacters(in: .whitespaces).isEmpty else { return value }
                let why = report.meterNoAccessReason(meter)
                return why.isEmpty ? "No access" : "No access (\(why))"
            }
            rows.append(("Water meter reading", c.water.notApplicable ? "Not applicable" : reading("water", report.waterReading), c.water.photo))
            rows.append(("Electricity meter reading", c.electricity.notApplicable ? "Not applicable" : reading("electricity", c.electricity.reading), c.electricity.photo))
            rows.append(("Gas meter reading", c.gas.notApplicable ? "Not applicable" : reading("gas", c.gas.reading), c.gas.photo))
            for (label, value, photo) in rows {
                let image = photo.flatMap { UIImage(contentsOfFile: InspectionStore.photoURL(report.id, $0).path) }.map { ReportPhotoTools.compressed($0, side: 600, quality: 0.6) }
                let h: CGFloat = image == nil ? max(14, height(value, width: w - 290, font: font(8.5)) + 6) : 76
                if y + h > bottom { newPage("Checks") }
                draw(label, in: CGRect(x: m, y: y + 2, width: 280, height: h), font: font(8.5, .semibold))
                draw(value, in: CGRect(x: m + 290, y: y + 2, width: w - 400, height: h), font: font(8.5))
                if let image, image.size.width > 0, image.size.height > 0 {
                    let s = min(96 / image.size.width, 70 / image.size.height)
                    image.draw(in: CGRect(x: m + w - 100, y: y + 3, width: image.size.width * s, height: image.size.height * s))
                }
                y += h
                line(m, y, m + w, y)
            }
        }

        /// The appliance register: each appliance's plate as read, with its photo, and on an outgoing
        /// report the ingoing unit's plate photo and date beside it.
        mutating func appliances() {
            let m = ConditionReportPDF.margin, w = ConditionReportPDF.page.width - 2 * m
            let table = ApplianceTable(report: report, width: w, compact: false)
            guard !table.isEmpty else { return }
            newPage("Appliance register")
            draw("APPLIANCE REGISTER", in: CGRect(x: m, y: y, width: w, height: 14), font: font(11, .bold))
            y += 18
            y += draw(table.intro, in: CGRect(x: m, y: y, width: w, height: 30), font: font(7.5), color: grey) + 6
            y += table.drawHeader(ctx.cgContext, x: m, y: y)
            let measuring = self.measuring
            let printer = self
            for line in table.lines {
                let h = table.rowHeight(line)
                if y + h > bottom {
                    newPage("Appliance register")
                    y += table.drawHeader(ctx.cgContext, x: m, y: y)
                }
                table.drawRow(line, ctx.cgContext, x: m, y: y) { p in
                    measuring ? nil : InspectionStore.image(printer.report.id, p).map { printer.printable($0) }
                }
                y += h
            }
        }

        /// Where the start of tenancy came from (a PDF), when the report went to the tenant and what
        /// came back, why it was locked, and the dated addenda added after locking (SignOffRules.swift).
        mutating func signOffRecord() {
            var lines: [String] = []
            if let source = report.startFromPDF {
                lines.append("Start of tenancy: \(report.ingoingLabel). Read from \(source.fileName) (\(source.pages) page\(source.pages == 1 ? "" : "s")); the original PDF is kept with this report.")
            }
            if let send = report.tenantSend { lines.append(SignOffRules.sentLine(send) + ".") }
            if let reason = report.lockReason, let when = report.finalisedAt { lines.append("\(reason.text), \(ReportSeal.dateText(when)).") }
            lines.append(contentsOf: report.addendumLines)
            guard !lines.isEmpty else { return }
            let m = ConditionReportPDF.margin, w = ConditionReportPDF.page.width - 2 * m
            newPage("Record")
            draw("RECORD OF THIS REPORT", in: CGRect(x: m, y: y, width: w, height: 14), font: font(11, .bold))
            y += 20
            for text in lines {
                let h = max(14, height(text, width: w, font: font(8.5)) + 6)
                if y + h > bottom { newPage("Record") }
                draw(text, in: CGRect(x: m, y: y + 2, width: w, height: h), font: font(8.5))
                y += h
                line(m, y, m + w, y)
            }
        }

        /// What the tenant said room by room when the phone was handed to them.
        mutating func tenantAnswers() {
            guard let signed = report.tenantSign, !signed.rooms.isEmpty else { return }
            let m = ConditionReportPDF.margin, w = ConditionReportPDF.page.width - 2 * m
            newPage("\(report.partyWord)'s answers")
            draw("\(report.partyWord.uppercased())'S ANSWERS, ROOM BY ROOM", in: CGRect(x: m, y: y, width: w, height: 14), font: font(11, .bold))
            y += 18
            let when = signed.signedAt.map { ReportSeal.dateText($0) } ?? "not signed"
            draw("Given on the agent's phone by \(signed.name.isEmpty ? "the \(report.partyWord.lowercased())" : signed.name), \(when).",
                 in: CGRect(x: m, y: y, width: w, height: 12), font: font(8.5), color: grey)
            y += 16
            for answer in signed.rooms {
                let text = answer.comment.isEmpty ? (answer.agrees == .yes ? "Agrees" : "No answer") : answer.comment
                let h = max(14, height(text, width: w - 290, font: font(8.5)) + 6)
                if y + h > bottom { newPage("\(report.partyWord)'s answers") }
                draw(answer.room, in: CGRect(x: m, y: y + 2, width: 280, height: h), font: font(8.5, .semibold))
                draw(text, in: CGRect(x: m + 290, y: y + 2, width: w - 290, height: h), font: font(8.5))
                y += h
                line(m, y, m + w, y)
            }
        }

        /// The ingoing and outgoing photos of each item that got worse, side by side, with their dates.
        mutating func photoPairs(_ rows: [Change]) {
            let m = ConditionReportPDF.margin, w = ConditionReportPDF.page.width - 2 * m
            let pairs = rows.filter { ($0.kind.isDamage || $0.kind == .cleaning) && !($0.after.photos.isEmpty && ($0.before?.photos.isEmpty ?? true)) }
            guard !pairs.isEmpty else { return }
            let cellW = (w - 24) / 2, cellH = (bottom - top0 - 32) / 3
            for (n, pair) in pairs.enumerated() {
                let slot = n % 6
                if slot == 0 { newPage("Compared with ingoing: photos") }
                let x = m + CGFloat(slot % 2) * (cellW + 24)
                let top = top0 + CGFloat(slot / 2) * (cellH + 16)
                draw("\(pair.title) · \(pair.summary)", in: CGRect(x: x, y: top, width: cellW, height: 11), font: font(8.5, .semibold))
                for (i, side) in [pair.before, pair.after].enumerated() {
                    let frame = CGRect(x: x + CGFloat(i) * (cellW / 2 + 3), y: top + 14, width: cellW / 2 - 6, height: cellH - 30)
                    ctx.cgContext.setFillColor(UIColor(white: 0.95, alpha: 1).cgColor)
                    ctx.cgContext.fill(frame)
                    if !measuring, let side, let photo = side.photos.first {
                        autoreleasepool {
                            if let image = UIImage(contentsOfFile: InspectionStore.photoURL(side.point.reportID, photo.fileName).path) {
                                drawFitted(printable(image), in: frame)
                            }
                        }
                    }
                    let when = side.map { "\($0.point.label), \(Comparison.dateText($0.photos.first?.takenAt ?? $0.point.date))" } ?? (i == 0 ? "At START" : "At END")
                    draw(when, in: CGRect(x: frame.minX, y: frame.maxY + 2, width: frame.width, height: 10), font: font(7), color: grey)
                }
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
            if report.isShortPeriodic {
                // A routine visit: no meters, work dates or landlord promises.
                rows = [row("Additional comments / information", report.additionalComments)]
            } else if report.isCommercial {
                // A commercial report keeps only what applies to it: no tenancy water or landlord rows.
                rows = [row("Furniture, fittings and equipment", report.furniture),
                        row("Additional comments / information", report.additionalComments)]
            }
            for (label, value) in rows {
                let h = max(14, height(value, width: w - 290, font: font(8.5)) + 6)
                if y + h > bottom { newPage("") }
                draw(label, in: CGRect(x: m, y: y + 2, width: 280, height: h), font: font(8.5, .semibold))
                draw(value, in: CGRect(x: m + 290, y: y + 2, width: w - 290, height: h), font: font(8.5))
                y += h
                line(m, y, m + w, y)
            }
            y += 10
            let how = InspectionStore.videoSource(report.id)?.uploaded == true ? "uploaded" : "recorded"
            let media = report.hasVideo ? "A video walk-through was \(how) (\(Int(report.videoSeconds)) seconds) and \(report.photoCount) photographs are attached."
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
            // A commercial report speaks of a lease, a lessor and a lessee.
            let term = report.isCommercial ? "lease" : "tenancy"
            let party = report.partyWord, owner = report.ownerWord
            let blocks: [(String, ReportSignature, ReportSignature)] = report.isShortPeriodic
                ? [("Periodic inspection", report.startAgent, report.startTenant)]
                : [("Condition report at START of \(term)", report.startAgent, report.startTenant),
                   ("Condition report at END of \(term)", report.endAgent, report.endTenant)]
            for (title, agent, tenant) in blocks {
                draw(title, in: CGRect(x: m, y: y, width: 400, height: 12), font: font(9.5, .semibold))
                y += 16
                for (i, pair) in [("\(owner)/agent's signature:", agent), ("\(party)'s signature:", tenant)].enumerated() {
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
            // Every tenant named on the report, the landlord if they signed, and why a signature is missing.
            var people: [(String, ReportSignature?, String)] = report.tenants.map { t in
                let who = "\(party): \(t.name.isEmpty ? "(name not given)" : t.name)"
                let why = t.signature.isSigned ? t.comment : [t.notSigned.isEmpty ? "Not signed" : "\(t.notSigned), recorded \(t.notSignedOn)", t.comment].filter { !$0.isEmpty }.joined(separator: ". ")
                return (who, t.signature.isSigned ? t.signature : nil, why)
            }
            if let landlord = edge.landlord { people.append(("\(owner): \(edge.landlordName ?? "")", landlord, "")) }
            for (n, person) in people.enumerated() {
                let column = n % 2
                if column == 0, y + 110 > bottom { newPage("") }
                let x = m + CGFloat(column) * 300
                draw(person.0, in: CGRect(x: x, y: y, width: 260, height: 11), font: font(8.5, .semibold))
                if !measuring, let name = person.1?.fileName, let image = UIImage(contentsOfFile: InspectionStore.signatureURL(report.id, name).path) {
                    let s = min(240 / image.size.width, 56 / image.size.height)
                    image.draw(in: CGRect(x: x, y: y + 14, width: image.size.width * s, height: image.size.height * s))
                }
                line(x, y + 74, x + 250, y + 74, color: ink)
                draw(person.1.map { "Date: \($0.date)" } ?? person.2, in: CGRect(x: x, y: y + 78, width: 260, height: 22), font: font(8))
                if person.1 != nil, !person.2.isEmpty {
                    draw(person.2, in: CGRect(x: x, y: y + 90, width: 260, height: 12), font: font(7.5), color: grey)
                }
                if column == 1 || n == people.count - 1 { y += 108 }
            }
        }

        // MARK: Photos

        mutating func photos() {
            let all = report.numberedPhotos
            guard !all.isEmpty else { return }
            let stampFormat = DateFormatter()
            stampFormat.dateFormat = "dd/MM/yyyy HH:mm"
            let dayFormat = DateFormatter()
            dayFormat.dateFormat = "dd/MM/yyyy"
            let m = ConditionReportPDF.margin
            let cols = 3, rows = 2
            let cellW = (ConditionReportPDF.page.width - 2 * m - CGFloat(cols - 1) * 14) / CGFloat(cols)
            let cellH = (bottom - top0 - 14) / CGFloat(rows)
            for (n, entry) in all.enumerated() {
                let slot = n % (cols * rows)
                if slot == 0 { newPage("Photographs") }
                let x = m + CGFloat(slot % cols) * (cellW + 14)
                let top = top0 + CGFloat(slot / cols) * (cellH + 14)
                let frame = CGRect(x: x, y: top, width: cellW, height: cellH - 34)
                ctx.cgContext.setFillColor(UIColor(white: 0.95, alpha: 1).cgColor)
                ctx.cgContext.fill(frame)
                if !measuring {
                    // One picture at a time, at the size it is printed, so memory stays flat however many there are.
                    autoreleasepool {
                        if let loaded = InspectionStore.image(report.id, entry.photo) { drawFitted(printable(loaded), in: frame) }
                    }
                }
                // Which room and row the photograph belongs to, so it can be found from the table and back.
                var title = "Photo \(entry.number).  \(entry.room)"
                // A row's name goes on its photo only when it was checked against the picture.
                if entry.row.isEmpty {
                    title += " · marked during the walk-through"
                } else if entry.photo.labelShown {
                    title += " · \(entry.row)"
                }
                if !entry.photo.caption.isEmpty { title += " · \(entry.photo.caption)" }
                let when = report.kind == .periodic ? "This inspection" : (entry.photo.phase == .start ? "Start of tenancy" : "End of tenancy")
                var stamp = entry.photo.timeLabel.isEmpty ? when : "\(when) · video \(entry.photo.timeLabel)"
                if let taken = entry.photo.takenAt { stamp += " · \((entry.photo.dayOnly == true ? dayFormat : stampFormat).string(from: taken))" }
                if let lat = entry.photo.latitude, let lon = entry.photo.longitude {
                    stamp += " · \(ConditionReport.locationText(latitude: lat, longitude: lon))"
                }
                draw(title, in: CGRect(x: x, y: frame.maxY + 4, width: cellW, height: 20), font: font(7.5, .semibold))
                draw(stamp, in: CGRect(x: x, y: frame.maxY + 23, width: cellW, height: 10), font: font(7), color: grey)
            }
        }

        // MARK: The reference layout's front page and photo pages

        /// Page 1 as the reference prints it: the premises, the tenants, the lease start and the
        /// inspection date, the water meter, the condition codes, then how to complete the report and
        /// the important information.
        mutating func cover() {
            let m = ConditionReportPDF.margin, W = ConditionReportPDF.page.width
            onCover = true
            newPage("")
            onCover = false
            let f = look.front
            let leftW: CGFloat = 300
            func box(_ label: String, _ value: String, height h: CGFloat) {
                fill(CGRect(x: m, y: y, width: leftW, height: h), band)
                draw(label, in: CGRect(x: m + 12, y: y + 7, width: leftW - 24, height: 12), font: font(9, .semibold))
                draw(value.isEmpty ? " " : value, in: CGRect(x: m + 12, y: y + 21, width: leftW - 24, height: h - 24), font: font(9))
                y += h + 6
            }
            box("Address of premises", report.address, height: 44)
            box("\(report.partyWord)'s name(s)", f.tenants.joined(separator: ", "), height: 44)
            // The dates, side by side in dark pills.
            var dates: [(String, String)] = [("Lease Start Date:", f.leaseStart), ("Inspection Date:", f.inspectionDate)]
            if report.kind == .outgoing { dates.insert(("Lease End Date:", f.leaseEnd), at: 1) }
            let dw = (leftW - CGFloat(dates.count - 1) * 6) / CGFloat(dates.count)
            for (i, d) in dates.enumerated() {
                let x = m + CGFloat(i) * (dw + 6)
                fill(CGRect(x: x, y: y, width: dw, height: 44), band)
                draw(d.0, in: CGRect(x: x, y: y + 6, width: dw, height: 11), font: font(8, .semibold), align: .center)
                let pill = CGRect(x: x + 12, y: y + 21, width: dw - 24, height: 16)
                fill(pill, navy)
                draw(d.1, in: CGRect(x: pill.minX, y: pill.minY + 3, width: pill.width, height: 11), font: font(8.5, .bold), color: .white, align: .center)
            }
            y += 50
            if !report.isCommercial {
                fill(CGRect(x: m, y: y, width: leftW, height: 40), band)
                draw("Water Meter Location", in: CGRect(x: m + 12, y: y + 6, width: 150, height: 11), font: font(8, .semibold))
                draw("Water Meter Reading", in: CGRect(x: m + 170, y: y + 6, width: 120, height: 11), font: font(8, .semibold))
                draw(f.waterMeterLocation, in: CGRect(x: m + 12, y: y + 20, width: 150, height: 18), font: font(8.5))
                draw(f.waterMeterReading, in: CGRect(x: m + 170, y: y + 20, width: 120, height: 18), font: font(8.5))
                y += 46
            }
            // The codes the tables use.
            draw("CONDITION/ ACTION CODES", in: CGRect(x: m, y: y + 6, width: 170, height: 14), font: font(10, .semibold))
            tick("Y", centre: CGPoint(x: m + 200, y: y + 12))
            draw("YES", in: CGRect(x: m + 188, y: y + 20, width: 24, height: 9), font: font(6.5), color: grey, align: .center)
            tick("N", centre: CGPoint(x: m + 240, y: y + 12))
            draw("NO", in: CGRect(x: m + 228, y: y + 20, width: 24, height: 9), font: font(6.5), color: grey, align: .center)
            y += 34
            if !(edge.notTested ?? []).isEmpty || !(edge.notInspected ?? []).isEmpty {
                draw("NT = not tested (power or water off).  NI = not inspected (locked or out of reach).",
                     in: CGRect(x: m, y: y, width: leftW, height: 20), font: font(7), color: grey)
            }
            // How to complete the report, and the important information, on the right.
            let rx = m + leftW + 18, rw = W - m - rx
            var ry: CGFloat = 68
            func bar(_ title: String) {
                fill(CGRect(x: rx, y: ry, width: rw, height: 16), navy)
                draw(title, in: CGRect(x: rx + 8, y: ry + 3, width: rw - 16, height: 11), font: font(8.5, .bold), color: .white)
                ry += 20
            }
            func bullets(_ list: [String]) {
                for text in list {
                    let h = height(text, width: rw - 12, font: font(7.5)) + 3
                    guard ry + h < bottom else { return }
                    draw("•", in: CGRect(x: rx, y: ry, width: 10, height: 10), font: font(7.5))
                    draw(text, in: CGRect(x: rx + 10, y: ry, width: rw - 12, height: h), font: font(7.5))
                    ry += h
                }
                ry += 6
            }
            bar("HOW TO COMPLETE THIS REPORT")
            bullets(report.isCommercial ? ConditionReportPDF.commercialInstructions : ConditionReportPDF.instructions)
            if !report.isCommercial {
                bar("IMPORTANT INFORMATION")
                bullets(ConditionReportPDF.importantInformation)
            }
            y = max(y, ry)
        }

        /// The photographs after the tables, four a page in a 2 × 2 grid: each with its area in a dark
        /// bar, the date and time it was taken and "Image N: Item", numbered through the report as
        /// the rows refer to them.
        mutating func areaPhotos() {
            let all = look.images
            guard !all.isEmpty else { return }
            let stampFormat = DateFormatter()
            stampFormat.dateFormat = "dd/MM/yyyy  h:mm a"
            // A video with no date of its own: the day alone, never a made-up time.
            let dayFormat = DateFormatter()
            dayFormat.dateFormat = "dd/MM/yyyy"
            let m = ConditionReportPDF.margin
            let cols = 2, rows = 2, gap: CGFloat = 10
            let cellW = (ConditionReportPDF.page.width - 2 * m - gap) / CGFloat(cols)
            let cellH = (bottom - top0 - gap) / CGFloat(rows)
            let c = ctx.cgContext
            for (n, entry) in all.enumerated() {
                let slot = n % (cols * rows)
                if slot == 0 { newPage("Photographs") }
                let x = m + CGFloat(slot % cols) * (cellW + gap)
                let top = top0 + CGFloat(slot / cols) * (cellH + gap)
                let cell = CGRect(x: x, y: top, width: cellW, height: cellH)
                c.setStrokeColor(rule.cgColor)
                c.setLineWidth(0.6)
                c.stroke(cell)
                // The photo on the left, the words on the right.
                let photoW = (cellW * 0.6).rounded()
                let frame = CGRect(x: x + 1, y: top + 1, width: photoW - 2, height: cellH - 2)
                if !measuring {
                    autoreleasepool {
                        if let loaded = InspectionStore.image(report.id, entry.photo) { drawFitted(printable(loaded), in: frame) }
                    }
                }
                let tx = x + photoW + 4, tw = cellW - photoW - 8
                fill(CGRect(x: tx - 4, y: top, width: tw + 8, height: 16), navy)
                draw(entry.area, in: CGRect(x: tx, y: top + 3, width: tw, height: 11), font: font(8, .semibold), color: .white)
                var stamp = entry.photo.takenAt.map { (entry.photo.dayOnly == true ? dayFormat : stampFormat).string(from: $0) } ?? ""
                if report.kind == .outgoing { stamp = (entry.photo.phase == .start ? report.ingoingLabel : "Outgoing") + (stamp.isEmpty ? "" : "  " + stamp) }
                draw(stamp, in: CGRect(x: tx, y: top + 20, width: tw, height: 10), font: font(7.5))
                draw(entry.label, in: CGRect(x: tx, y: top + 33, width: tw, height: 24), font: font(8.5, .semibold), color: linkBlue)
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
            let cellH = (bottom - top0 - 8) / CGFloat(rows)
            let c = ctx.cgContext
            for (n, pin) in all.enumerated() {
                let slot = n % (cols * rows)
                if slot == 0 { newPage("Walk-through pins") }
                let x = m + CGFloat(slot % cols) * (cellW + 12)
                let top = top0 + CGFloat(slot / cols) * (cellH + 8)
                let frame = CGRect(x: x, y: top, width: cellW, height: cellH - 50)
                c.setFillColor(UIColor(white: 0.95, alpha: 1).cgColor)
                c.fill(frame)
                // The picture, and where on the page it landed.
                var shownIn = frame
                if !measuring, let generator, let raw = PinFrames.frameNow(generator, at: pin.time), raw.size.width > 0, raw.size.height > 0 {
                    let image = notePicture(raw)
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
