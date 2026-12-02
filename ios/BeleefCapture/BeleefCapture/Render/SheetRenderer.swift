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
        if let keepClear = internalSizeRect(p), r.intersects(keepClear.insetBy(dx: -6, dy: -6)) {
            r.origin.y = keepClear.minY - 10 - h
        }
        return r
    }

    static func internalSizeAttributes(_ ink: UIColor) -> [NSAttributedString.Key: Any] {
        [.font: UIFont.systemFont(ofSize: 18, weight: .bold), .foregroundColor: ink]
    }

    /// Where "Internal Size : … (approx.)" goes, bottom right, or nil when it is switched off.
    static func internalSizeRect(_ p: Project) -> CGRect? {
        guard p.showInternalSize else { return nil }
        let size = NSAttributedString(string: p.internalSizeText, attributes: internalSizeAttributes(.black)).size()
        let m: CGFloat = 48
        let pageSize = page(p)
        // Bottom right, just above the disclaimer strip.
        let y = pageSize.height - disclaimerHeight(p) - 12 - size.height
        return CGRect(x: pageSize.width - m - size.width, y: y, width: size.width, height: size.height)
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
        let style = PlanStyle.make(input.template, accent: accent)
        let ink = UIColor(white: 0.12, alpha: 1)
        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }

        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(CGRect(origin: .zero, size: pageSize))

        // Header. The black and white plan puts the address along the bottom instead.
        if !mono {
            let line1 = p.addressLine1.isEmpty ? "Floor plan" : p.addressLine1 + (p.addressLine2.isEmpty ? "" : ",")
            text(line1, at: CGPoint(x: m, y: 40), font: .systemFont(ofSize: 30, weight: .regular), color: ink)
            if !p.addressLine2.isEmpty {
                text(p.addressLine2, at: CGPoint(x: m, y: 76), font: .systemFont(ofSize: 30, weight: .bold), color: accent)
            }
        }
        if let logo = input.logo {
            logo.draw(in: logoRect(logo, input.logoPlacement, for: p))
        } else if !p.agencyName.isEmpty {
            wordmark(p.agencyName, rightEdge: W - m, top: 40, mono: mono, ctx: ctx)
        }

        // Areas.
        let showSite = input.includeSite && input.siteImage != nil && p.site.source != .none
        let top: CGFloat = mono ? 56 : 140
        let footer: CGFloat = 130
        let contentH = B - top - footer
        let planRect: CGRect, siteRect: CGRect
        if portrait {
            // Plan on top, site underneath.
            planRect = CGRect(x: m, y: top, width: W - 2 * m, height: showSite ? contentH * 0.62 : contentH)
            siteRect = CGRect(x: m + (W - 2 * m) * 0.2, y: top + contentH * 0.66, width: (W - 2 * m) * 0.6, height: contentH * 0.34 - 30)
        } else {
            planRect = CGRect(x: m, y: top, width: (showSite ? W * 0.64 : W - 2 * m) - m, height: contentH)
            siteRect = CGRect(x: W * 0.66, y: top + 10, width: W * 0.34 - m, height: contentH - 30)
        }

        let floors = p.floors.filter { !$0.walls.isEmpty || !$0.rooms.isEmpty }
        var drawnScale: CGFloat = 0
        if input.template == .iso3D {
            drawIso(input.isoImages, floors: floors, in: planRect, ink: ink)
        } else {
            drawnScale = drawFloors(floors, in: planRect, style: style, ink: ink, ctx: ctx, drawOptions: .forProject(p))
        }
        if showSite, let img = input.siteImage { drawSite(p, image: img, in: siteRect, ctx: ctx, ink: ink) }

        // Footer: address (black and white plan), internal size, scale, north, disclaimer.
        if mono, !p.addressLine1.isEmpty {
            let address = [p.addressLine1, p.addressLine2].filter { !$0.isEmpty }.joined(separator: ", ")
            text(address, at: CGPoint(x: m, y: B - 44), font: .systemFont(ofSize: 26, weight: .regular), color: ink)
        }
        if let r = internalSizeRect(p) {
            // Bottom right, always worded the same: "Internal Size : 112 m² (approx.)".
            NSAttributedString(string: p.internalSizeText, attributes: internalSizeAttributes(ink)).draw(at: r.origin)
        }
        // On the black and white plan the address runs along the bottom, so the scale bar sits above it.
        if drawnScale > 0 { scaleBar(pointsPerMetre: drawnScale, at: CGPoint(x: W * 0.4, y: mono ? B - 76 : B - 48), ink: ink, ctx: ctx) }
        if let up = p.planUpBearing, p.northStyle != .none {
            // Above the internal size line, bottom right.
            northArrow(at: CGPoint(x: W - m - 34, y: B - 78), bearingOfPageUp: up, style: p.northStyle,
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
                .font: UIFont.systemFont(ofSize: 10.5, weight: .regular), .foregroundColor: UIColor(white: 0.25, alpha: 1),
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
        let captionFont = UIFont.systemFont(ofSize: 13, weight: .medium)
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

    static func drawSite(_ p: Project, image: UIImage, in rect: CGRect, ctx: CGContext, ink: UIColor) {
        let site = p.site
        let house = p.floors.min { abs($0.level) < abs($1.level) }
        // Frame the block if it was traced, otherwise about three house-widths around the home.
        var lo: Point2, hi: Point2
        if site.boundary.count >= 3 {
            lo = Point2(site.boundary.map(\.x).min()!, site.boundary.map(\.y).min()!)
            hi = Point2(site.boundary.map(\.x).max()!, site.boundary.map(\.y).max()!)
        } else if let b = house?.bounds {
            let pad = max(b.max.x - b.min.x, b.max.y - b.min.y)
            lo = b.min - Point2(pad, pad)
            hi = b.max + Point2(pad, pad)
        } else {
            return
        }
        let vp = PlanViewport.fit(min: lo, max: hi, in: rect, margin: 6)

        ctx.saveGState()
        if site.boundary.count >= 3 {
            ctx.addPath(PlanRenderer.polygonPath(site.boundary, vp))
        } else {
            ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: 6).cgPath)
        }
        ctx.clip()
        var s = site
        s.showOnPlan = true
        var options = PlanDrawOptions()
        options.showBoundary = false
        PlanRenderer.drawSite(s, image: image, ctx: ctx, vp: vp, options: options)
        ctx.restoreGState()

        if site.boundary.count >= 3 {
            ctx.addPath(PlanRenderer.polygonPath(site.boundary, vp))
            ctx.setStrokeColor(ink.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokePath()
        }

        // The house footprint from the scan, on top.
        if let house {
            var footprint = house
            footprint.icons = []
            footprint.labels = []
            footprint.dimensions = []
            var style = PlanStyle.make(.mono, accent: .black)
            style.fill = { _ in UIColor(white: 1, alpha: 0.92) }
            var options = PlanDrawOptions()
            options.showText = false
            PlanRenderer.draw(footprint, in: ctx, viewport: vp, style: style, options: options)
            if let b = house.bounds {
                let c = vp.screen((b.min + b.max) / 2)
                let a = NSAttributedString(string: "RESIDENCE", attributes: [
                    .font: UIFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: ink, .kern: 0.8,
                ])
                a.draw(at: CGPoint(x: c.x - a.size().width / 2, y: c.y - a.size().height / 2))
            }
        }
        if site.boundary.count >= 3 {
            text(String(format: "LOT %.0f sqm", Geometry.area(site.boundary).rounded()),
                 at: CGPoint(x: rect.minX, y: rect.maxY + 10), font: .systemFont(ofSize: 12, weight: .medium), color: ink)
        }
        if site.source == .satellite {
            text("Imagery © Apple Maps", at: CGPoint(x: rect.maxX - 110, y: rect.maxY + 10),
                 font: .systemFont(ofSize: 8), color: UIColor(white: 0.4, alpha: 1))
        }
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
