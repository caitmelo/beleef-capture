import UIKit

/// The listing sheet: an A3 page, landscape or portrait, with every level, the site, the internal
/// size, north and the disclaimer.
enum SheetRenderer {
    /// A3 in points.
    static func page(_ orientation: SheetOrientation) -> CGSize {
        orientation == .landscape ? CGSize(width: 1190.55, height: 841.89) : CGSize(width: 841.89, height: 1190.55)
    }

    static func page(_ p: Project) -> CGSize { page(p.orientation) }

    /// Height kept for the disclaimer strip along the bottom, when it is on.
    static func disclaimerHeight(_ p: Project) -> CGFloat {
        p.showDisclaimer && !p.disclaimer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 52 : 0
    }

    struct Input {
        var project: Project
        var template: PlanTemplate
        var includeSite: Bool
        /// No longer drawn. Kept so older callers still build.
        var siteImage: UIImage?
        /// 3D renders, one per floor, for the 3D template.
        var isoImages: [UIImage] = []
        /// The agency logo, and where it sits on the page.
        var logo: UIImage?
        var logoPlacement = LogoPlacement.corner(.topRight)
    }

    /// The logo's rectangle on the page. It never covers the disclaimer strip or the internal size line:
    /// if it would, it sits just above them.
    static func logoRect(_ image: UIImage, _ placement: LogoPlacement, for p: Project) -> CGRect {
        let pageSize = page(p)
        let w = CGFloat(placement.width) * min(pageSize.width, 1190.55)
        let h = w * image.size.height / max(image.size.width, 1)
        var r = CGRect(x: CGFloat(placement.x) * pageSize.width - w / 2, y: CGFloat(placement.y) * pageSize.height - h / 2,
                       width: w, height: h)
        r.origin.x = min(max(r.origin.x, 12), pageSize.width - w - 12)
        let floorY = pageSize.height - disclaimerHeight(p) - 8
        if r.maxY > floorY { r.origin.y = floorY - h }
        if let keepClear = sizeStack(p).bounds, r.intersects(keepClear.insetBy(dx: -6, dy: -6)) {
            r.origin.y = keepClear.minY - 10 - h
        }
        // In the same corner as the north symbol, the logo is stacked above it.
        if let north = northRect(p), r.intersects(north.insetBy(dx: -6, dy: -6)) {
            r.origin.y = north.minY - 10 - h
        }
        return r
    }

    static func internalSizeAttributes(_ ink: UIColor, family: String? = nil) -> [NSAttributedString.Key: Any] {
        [.font: FontLibrary.font(family: family, weight: .bold, size: 18), .foregroundColor: ink]
    }

    /// The typeface of the brand template this plan is drawn in, if any.
    static func family(_ p: Project) -> String? { p.brandTemplate(for: p.template)?.fontFamily }

    /// Everything stacked in the bottom right corner, from the bottom up: the internal size, the land
    /// size, then the areas table. Each sits clear above the one below, so none can overlap.
    struct SizeStack {
        var internalSize: CGRect?
        var landSize: CGRect?
        var table: CGRect?

        /// The box around all of it, or nil when nothing is shown.
        var bounds: CGRect? {
            var out: CGRect?
            for r in [internalSize, landSize, table] {
                guard let r else { continue }
                out = out.map { $0.union(r) } ?? r
            }
            return out
        }
    }

    static let tableWidth: CGFloat = 200
    static let tableRowHeight: CGFloat = 16

    static func sizeStack(_ p: Project) -> SizeStack {
        let m: CGFloat = 48
        let pageSize = page(p)
        let right = pageSize.width - m
        // Bottom right, just above the disclaimer strip.
        var y = pageSize.height - disclaimerHeight(p) - 12
        var stack = SizeStack()
        if p.showInternalSize {
            let size = NSAttributedString(string: p.internalSizeText, attributes: internalSizeAttributes(.black, family: family(p))).size()
            y -= size.height
            stack.internalSize = CGRect(x: right - size.width, y: y, width: size.width, height: size.height)
            y -= 4
        }
        if p.showLandSize, let text = p.landSizeText {
            let size = NSAttributedString(string: text, attributes: internalSizeAttributes(.black, family: family(p))).size()
            y -= size.height
            stack.landSize = CGRect(x: right - size.width, y: y, width: size.width, height: size.height)
            y -= 4
        }
        if p.showAreaTable {
            let rows = p.areaRows
            if rows.count >= 2 {
                let h = CGFloat(rows.count) * tableRowHeight + 4
                y -= 6 + h
                stack.table = CGRect(x: right - tableWidth, y: y, width: tableWidth, height: h)
            }
        }
        return stack
    }

    /// Where "Internal Size : … (approx.)" goes, bottom right, or nil when it is switched off.
    static func internalSizeRect(_ p: Project) -> CGRect? { sizeStack(p).internalSize }

    /// The areas table: level names on the left, square metres on the right, the total under a hairline.
    static func drawAreaTable(_ rows: [Project.AreaRow], in rect: CGRect, ink: UIColor, ctx: CGContext) {
        var y = rect.minY + 2
        for row in rows {
            let font = UIFont.systemFont(ofSize: 11.5, weight: row.isTotal ? .bold : .regular)
            if row.isTotal {
                ctx.setStrokeColor(ink.cgColor)
                ctx.setLineWidth(0.5)
                ctx.move(to: CGPoint(x: rect.minX, y: y))
                ctx.addLine(to: CGPoint(x: rect.maxX, y: y))
                ctx.strokePath()
            }
            let value = NSAttributedString(string: "\(Int(row.area.rounded())) m²", attributes: [.font: font, .foregroundColor: ink])
            let valueSize = value.size()
            value.draw(at: CGPoint(x: rect.maxX - valueSize.width, y: y + 1))
            let name = NSAttributedString(string: row.name, attributes: [.font: font, .foregroundColor: ink])
            // A long level name is cut short rather than running into its number.
            name.draw(with: CGRect(x: rect.minX, y: y + 1, width: rect.width - valueSize.width - 8, height: tableRowHeight),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            y += tableRowHeight
        }
    }

    /// Radius that holds the north symbol and its "N" at any rotation.
    static let northRadius: CGFloat = 56

    /// The square the north symbol is drawn in: a bottom corner only, or nil when it isn't shown.
    /// Left: in the bottom-left margin, above the disclaimer strip. Right: above the internal size line.
    static func northRect(_ p: Project) -> CGRect? {
        guard p.planUpBearing != nil, p.northStyle != .none else { return nil }
        let pageSize = page(p)
        let m: CGFloat = 48, r = northRadius
        var bottom = pageSize.height - disclaimerHeight(p) - 8
        if p.northSide == .right, let stack = sizeStack(p).bounds { bottom = stack.minY - 8 }
        let x = p.northSide == .left ? m : pageSize.width - m - 2 * r
        return CGRect(x: x, y: bottom - 2 * r, width: 2 * r, height: 2 * r)
    }

    /// Height kept clear at the bottom of the page (above the disclaimer) for the address line,
    /// scale bar, internal size and north symbol. The plan and site blocks never enter it.
    static func footerHeight(_ p: Project) -> CGFloat {
        var height: CGFloat = 130
        let B = page(p).height - disclaimerHeight(p)
        if let stack = sizeStack(p).bounds { height = max(height, B - stack.minY + 10) }
        if let north = northRect(p) { height = max(height, B - north.minY + 10) }
        return height
    }

    static func pdf(_ input: Input) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: page(input.project)))
        return renderer.pdfData { ctx in
            ctx.beginPage()
            draw(input, in: ctx.cgContext)
        }
    }

    static func image(_ input: Input, scale: CGFloat = 3) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: page(input.project), format: format).image { ctx in
            draw(input, in: ctx.cgContext)
        }
    }

    static func draw(_ input: Input, in ctx: CGContext) {
        let p = input.project
        let pageSize = page(p)
        let W = pageSize.width, H = pageSize.height
        let m: CGFloat = 48
        let portrait = p.orientation == .portrait
        // Everything above the disclaimer strip is laid out as if the page ended there.
        let strip = disclaimerHeight(p)
        let B = H - strip
        let accent = UIColor(hex: p.accentHex) ?? .systemTeal
        let mono = input.template == .mono
        // A brand template lays its own look over the standard one. Nil draws exactly as before.
        let tpl = p.brandTemplate(for: input.template)
        let style = PlanStyle.make(input.template, accent: accent, overrides: tpl)
        let family = tpl?.fontFamily
        let ink = UIColor(white: 0.12, alpha: 1)
        // The black and white plan puts the address along the bottom; a template can choose either.
        let addressSpot: String? = tpl?.addressPlacement
        let addressBottom = addressSpot == nil ? mono : addressSpot == "bottom"
        let addressHex: String? = tpl?.addressHex
        let addressInk = addressHex.flatMap { UIColor(hex: $0) } ?? ink
        let addressScale = CGFloat(min(max(tpl?.addressScale ?? 1, 0.6), 1.6))
        let addressCaps = tpl?.addressUppercase ?? false
        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }

        ctx.setFillColor(style.paper.cgColor)
        ctx.fill(CGRect(origin: .zero, size: pageSize))

        let logoBox: CGRect? = input.logo.map { logoRect($0, input.logoPlacement, for: p) }
        // Header.
        if !addressBottom {
            var line1 = p.addressLine1.isEmpty ? "Floor plan" : p.addressLine1 + (p.addressLine2.isEmpty ? "" : ",")
            var line2 = p.addressLine2
            if addressCaps {
                line1 = line1.uppercased()
                line2 = line2.uppercased()
            }
            // About 20% smaller than before, so it sits well clear of the plan.
            let font1 = FontLibrary.font(family: family, weight: .regular, size: 24 * addressScale)
            let font2 = FontLibrary.font(family: family, weight: .bold, size: 24 * addressScale)
            let w1 = NSAttributedString(string: line1, attributes: [.font: font1]).size().width
            let w2 = line2.isEmpty ? 0 : NSAttributedString(string: line2, attributes: [.font: font2]).size().width
            let blockW = max(w1, w2)
            // Left unless the template says otherwise and that spot is clear of the logo or agency name.
            var x1 = m, x2 = m
            let wantedAlign: String? = tpl?.addressAlign
            if let align = wantedAlign, align != "left" {
                let left = align == "center" ? (W - blockW) / 2 : W - m - blockW
                let block = CGRect(x: left, y: 36, width: blockW, height: 70 * addressScale)
                let taken: CGRect? = logoBox ?? (p.agencyName.isEmpty ? nil : CGRect(x: W - m - 340, y: 30, width: 340, height: 80))
                if taken.map({ !$0.insetBy(dx: -12, dy: -8).intersects(block) }) ?? true {
                    x1 = align == "center" ? (W - w1) / 2 : W - m - w1
                    x2 = align == "center" ? (W - w2) / 2 : W - m - w2
                }
            }
            text(line1, at: CGPoint(x: x1, y: 40), font: font1, color: addressInk)
            if !line2.isEmpty {
                text(line2, at: CGPoint(x: x2, y: 40 + 29 * addressScale), font: font2,
                     color: addressHex == nil ? accent : addressInk)
            }
        }
        if let logo = input.logo, let box = logoBox {
            logo.draw(in: box)
        } else if !p.agencyName.isEmpty {
            wordmark(p.agencyName, rightEdge: W - m, top: 40, mono: mono, ctx: ctx)
        }

        // Areas.
        // The site is a drawing made from the photo. The photo itself never goes on the sheet.
        let showSite = input.includeSite && p.site.source != .none
        // The address ends near y 98 (two 29 pt lines from 40). The plan starts two line heights below.
        let top: CGFloat = addressBottom ? 56 : 160
        let footer = footerHeight(p)
        let north = northRect(p)
        let contentH = B - top - footer
        let planRect: CGRect, siteRect: CGRect
        if portrait {
            // Plan on top, site underneath.
            planRect = CGRect(x: m, y: top, width: W - 2 * m, height: showSite ? contentH * 0.6 : contentH)
            siteRect = CGRect(x: m + (W - 2 * m) * 0.15, y: top + contentH * 0.64, width: (W - 2 * m) * 0.7, height: contentH * 0.36)
        } else {
            // Plan on the left (about 62%), site on the right, with clear space between.
            let full = W - 2 * m
            planRect = CGRect(x: m, y: top, width: showSite ? full * 0.62 : full, height: contentH)
            siteRect = CGRect(x: m + full * 0.66, y: top + 10, width: full * 0.34, height: contentH - 20)
        }

        let floors = p.floors.filter { !$0.walls.isEmpty || !$0.rooms.isEmpty }
        var drawnScale: CGFloat = 0
        if input.template == .iso3D {
            drawIso(input.isoImages, floors: floors, in: planRect, ink: ink)
        } else {
            drawnScale = drawFloors(floors, in: planRect, style: style, ink: ink, ctx: ctx, drawOptions: .forProject(p))
        }
        if showSite { drawSite(p, template: input.template, in: siteRect, ctx: ctx) }

        // Footer: address (black and white plan), internal size, scale, north, disclaimer.
        if addressBottom, !p.addressLine1.isEmpty {
            var address = [p.addressLine1, p.addressLine2].filter { !$0.isEmpty }.joined(separator: ", ")
            if addressCaps { address = address.uppercased() }
            // Moves right of the north symbol when that sits bottom left.
            let addressX = (p.northSide == .left && north != nil) ? m + 2 * northRadius + 16 : m
            text(address, at: CGPoint(x: addressX, y: B - 44), font: FontLibrary.font(family: family, weight: .regular, size: 21 * min(addressScale, 1.2)), color: addressInk)
        }
        let stack = sizeStack(p)
        if let r = stack.internalSize {
            // Bottom right, always worded the same: "Internal Size : 112 m² (approx.)".
            NSAttributedString(string: p.internalSizeText, attributes: internalSizeAttributes(ink, family: family)).draw(at: r.origin)
        }
        if let r = stack.landSize, let landText = p.landSizeText {
            // Same lettering, directly above.
            NSAttributedString(string: landText, attributes: internalSizeAttributes(ink, family: family)).draw(at: r.origin)
        }
        if let r = stack.table { drawAreaTable(p.areaRows, in: r, ink: ink, ctx: ctx) }
        // On the black and white plan the address runs along the bottom, so the scale bar sits above it.
        // It stays left of whatever is stacked in the bottom right corner.
        let barX = max(m, min(W * 0.4, (stack.bounds?.minX ?? W) - 200))
        if drawnScale > 0 { scaleBar(pointsPerMetre: drawnScale, at: CGPoint(x: barX, y: addressBottom ? B - 76 : B - 48), ink: ink, ctx: ctx) }
        if let up = p.planUpBearing, let north {
            // A bottom corner only, in space the plan and site blocks leave clear.
            northArrow(at: CGPoint(x: north.midX, y: north.midY), bearingOfPageUp: up, style: p.northStyle,
                       accent: mono ? ink : accent, ink: ink, ctx: ctx)
        }
        if strip > 0 {
            // One strip along the bottom, under a hairline.
            ctx.setStrokeColor(UIColor(white: 0.75, alpha: 1).cgColor)
            ctx.setLineWidth(0.5)
            ctx.move(to: CGPoint(x: m, y: H - strip))
            ctx.addLine(to: CGPoint(x: W - m, y: H - strip))
            ctx.strokePath()
            let disclaimer = NSAttributedString(string: p.disclaimer, attributes: [
                .font: FontLibrary.font(family: family, weight: .regular, size: 10.5), .foregroundColor: UIColor(white: 0.25, alpha: 1),
            ])
            disclaimer.draw(with: CGRect(x: m, y: H - strip + 6, width: W - 2 * m, height: strip - 12),
                            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        }
    }

    // MARK: Floors

    /// Lays out every level side by side at one shared scale. Returns points per metre.
    @discardableResult
    static func drawFloors(_ floors: [Floor], in rect: CGRect, style: PlanStyle, ink: UIColor, ctx: CGContext,
                           drawOptions: PlanDrawOptions = PlanDrawOptions()) -> CGFloat {
        let boxes = floors.compactMap { f -> (Floor, Point2, Point2)? in
            guard let b = f.bounds else { return nil }
            return (f, b.min, b.max)
        }
        guard !boxes.isEmpty else { return 0 }
        let gap: CGFloat = 50, caption: CGFloat = 34
        let totalW = boxes.reduce(0.0) { $0 + ($1.2.x - $1.1.x) } + 1.0 * Double(boxes.count) // a little air
        let maxH = boxes.map { $0.2.y - $0.1.y }.max() ?? 1
        let scale = min((rect.width - gap * CGFloat(boxes.count - 1)) / CGFloat(totalW),
                        (rect.height - caption) / CGFloat(maxH + 0.6))
        let usedW = CGFloat(totalW) * scale + gap * CGFloat(boxes.count - 1)
        var x = rect.minX + (rect.width - usedW) / 2
        // Same lettering in every 2D template.
        let captionFont = FontLibrary.font(family: style.fontFamily, weight: .medium, size: 13)
        for (floor, lo, hi) in boxes {
            let w = CGFloat(hi.x - lo.x + 1) * scale
            let h = CGFloat(hi.y - lo.y) * scale
            let top = rect.minY + (rect.height - caption - h) / 2
            let vp = PlanViewport(scale: scale, offset: CGPoint(x: x + CGFloat(0.5) * scale - CGFloat(lo.x) * scale,
                                                                y: top - CGFloat(lo.y) * scale))
            var options = drawOptions
            // Keep room names near 8.5 pt whatever the scale.
            options.typeScale = 8.5 / (0.24 * scale)
            options.minimumFontSize = 6
            PlanRenderer.draw(floor, in: ctx, viewport: vp, style: style, options: options)
            if boxes.count > 1 || floors.count == 1 {
                let name = floor.name.uppercased()
                let a = NSAttributedString(string: name, attributes: [
                    .font: captionFont, .foregroundColor: ink, .kern: 1.2,
                ])
                let s = a.size()
                a.draw(at: CGPoint(x: x + w / 2 - s.width / 2, y: top + h + 14))
            }
            x += w + gap
        }
        return scale
    }

    static func drawIso(_ images: [UIImage], floors: [Floor], in rect: CGRect, ink: UIColor) {
        guard !images.isEmpty else { return }
        let gap: CGFloat = 30
        let cellW = (rect.width - gap * CGFloat(images.count - 1)) / CGFloat(images.count)
        for (i, img) in images.enumerated() {
            let cell = CGRect(x: rect.minX + CGFloat(i) * (cellW + gap), y: rect.minY, width: cellW, height: rect.height - 30)
            let s = min(cell.width / img.size.width, cell.height / img.size.height)
            let size = CGSize(width: img.size.width * s, height: img.size.height * s)
            img.draw(in: CGRect(x: cell.midX - size.width / 2, y: cell.midY - size.height / 2, width: size.width, height: size.height))
            if images.count > 1, floors.indices.contains(i) {
                let a = NSAttributedString(string: floors[i].name.uppercased(), attributes: [
                    .font: UIFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: ink, .kern: 1.2,
                ])
                a.draw(at: CGPoint(x: cell.midX - a.size().width / 2, y: cell.maxY + 8))
            }
        }
    }

    // MARK: Site

    /// The site plan as a drawing in the sheet's own style, in its own block beside or under the floor plan.
    static func drawSite(_ p: Project, template: PlanTemplate, in rect: CGRect, ctx: CGContext) {
        SiteRenderer.draw(site: p.site, house: SiteRenderer.house(p), template: template, in: rect, ctx: ctx)
    }

    // MARK: Furniture of the sheet

    static func text(_ s: String, at p: CGPoint, font: UIFont, color: UIColor) {
        NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color]).draw(at: p)
    }

    /// The agency's name in a simple box. Not any agency's real logo.
    static func wordmark(_ name: String, rightEdge: CGFloat, top: CGFloat, mono: Bool, ctx: CGContext) {
        let a = NSAttributedString(string: name.uppercased(), attributes: [
            .font: UIFont.systemFont(ofSize: 30, weight: .heavy), .foregroundColor: UIColor(white: 0.15, alpha: 1), .kern: 6,
        ])
        let s = a.size()
        let box = CGRect(x: rightEdge - s.width - 36, y: top, width: s.width + 36, height: s.height + 22)
        if !mono {
            ctx.setStrokeColor(UIColor(white: 0.15, alpha: 1).cgColor)
            ctx.setLineWidth(4)
            ctx.stroke(box)
        }
        a.draw(at: CGPoint(x: box.minX + 18 + 3, y: box.minY + 11))
    }

    static func scaleBar(pointsPerMetre s: CGFloat, at p: CGPoint, ink: UIColor, ctx: CGContext) {
        let metres = [1.0, 2.0, 5.0, 10.0].last { CGFloat($0) * s <= 160 } ?? 1
        let w = CGFloat(metres) * s
        ctx.setFillColor(ink.cgColor)
        ctx.fill(CGRect(x: p.x, y: p.y, width: w / 2, height: 5))
        ctx.setStrokeColor(ink.cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(CGRect(x: p.x, y: p.y, width: w, height: 5))
        text("0", at: CGPoint(x: p.x - 3, y: p.y + 8), font: .systemFont(ofSize: 10), color: ink)
        text(String(format: "%.0f m", metres), at: CGPoint(x: p.x + w - 8, y: p.y + 8), font: .systemFont(ofSize: 10), color: ink)
    }

    /// North arrow. `bearingOfPageUp` is the compass bearing that points up the page.
    static func northArrow(at c: CGPoint, bearingOfPageUp up: Double, style: NorthStyle = .arrow,
                           accent: UIColor, ink: UIColor, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: CGFloat(-up * .pi / 180))
        let r: CGFloat = 30
        if style == .circle || style == .line {
            let letter = NSAttributedString(string: "N", attributes: [.font: UIFont.systemFont(ofSize: 15, weight: .bold), .foregroundColor: ink])
            ctx.setStrokeColor(ink.cgColor)
            ctx.setFillColor(ink.cgColor)
            ctx.setLineWidth(2)
            if style == .circle {
                ctx.strokeEllipse(in: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
                let head = UIBezierPath()
                head.move(to: CGPoint(x: 0, y: -r))
                head.addLine(to: CGPoint(x: -r * 0.36, y: r * 0.2))
                head.addLine(to: CGPoint(x: 0, y: 0))
                head.addLine(to: CGPoint(x: r * 0.36, y: r * 0.2))
                head.close()
                ctx.addPath(head.cgPath)
                ctx.fillPath()
                letter.draw(at: CGPoint(x: -letter.size().width / 2, y: r * 0.28))
            } else {
                ctx.move(to: CGPoint(x: 0, y: r))
                ctx.addLine(to: CGPoint(x: 0, y: -r * 0.7))
                ctx.move(to: CGPoint(x: -r * 0.3, y: -r * 0.3))
                ctx.addLine(to: CGPoint(x: 0, y: -r * 0.75))
                ctx.addLine(to: CGPoint(x: r * 0.3, y: -r * 0.3))
                ctx.strokePath()
                letter.draw(at: CGPoint(x: -letter.size().width / 2, y: -r - 20))
            }
            ctx.restoreGState()
            return
        }
        let left = UIBezierPath()
        left.move(to: CGPoint(x: 0, y: -r))
        left.addLine(to: CGPoint(x: -r * 0.42, y: r * 0.75))
        left.addLine(to: CGPoint(x: 0, y: r * 0.35))
        left.close()
        ctx.setFillColor(accent.cgColor)
        ctx.addPath(left.cgPath)
        ctx.fillPath()
        let right = UIBezierPath()
        right.move(to: CGPoint(x: 0, y: -r))
        right.addLine(to: CGPoint(x: r * 0.42, y: r * 0.75))
        right.addLine(to: CGPoint(x: 0, y: r * 0.35))
        right.close()
        ctx.setStrokeColor(ink.cgColor)
        ctx.setLineWidth(1.5)
        ctx.addPath(right.cgPath)
        ctx.strokePath()
        let n = NSAttributedString(string: "N", attributes: [.font: UIFont.systemFont(ofSize: 18, weight: .bold), .foregroundColor: ink])
        n.draw(at: CGPoint(x: -n.size().width / 2, y: -r - 24))
        ctx.restoreGState()
    }
}
