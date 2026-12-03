import UIKit

/// The listing sheet: an A3 page, landscape or portrait, with every level, the site, the internal
/// size, north and the disclaimer.
enum SheetRenderer {
    /// A3 in points.
    static func page(_ orientation: SheetOrientation) -> CGSize {
        orientation == .landscape ? CGSize(width: 1190.55, height: 841.89) : CGSize(width: 841.89, height: 1190.55)
    }

    static func page(_ p: Project) -> CGSize { page(orientation(p)) }

    /// The size of a room's name on the sheet, in points: 1.6% of the page's short side at least
    /// (the size line under it comes out at 1.3%), up to 2.6% on a plan drawn large.
    static func roomNameSize(scale: CGFloat) -> CGFloat {
        let short = min(page(.landscape).width, page(.landscape).height)
        return min(max(0.24 * scale * 0.4, short * 0.016), short * 0.026)
    }

    /// The orientation the sheet is drawn in. Landscape or portrait if that was chosen; otherwise
    /// whichever lets the plan (and the site plan, when it is shown) be drawn larger.
    static func orientation(_ p: Project) -> SheetOrientation {
        guard p.orientationFixed != true else { return p.orientation }
        let showSite = p.site.source != .none && p.site.showOnPlan
        return autoOrientation(p, template: p.template, showSite: showSite)
    }

    static func autoOrientation(_ p: Project, template: PlanTemplate, showSite: Bool) -> SheetOrientation {
        var l = p
        l.orientationFixed = true
        l.orientation = .landscape
        var q = l
        q.orientation = .portrait
        let m = planMetres(p)
        guard m.w > 0, m.h > 0 else { return .landscape }
        let portrait = SheetFit.prefersPortrait(landscape: freeArea(l, template: template), portrait: freeArea(q, template: template),
                                                planW: m.w, planH: m.h, fixedW: m.fixedW, fixedH: m.fixedH, site: showSite)
        return portrait ? .portrait : .landscape
    }

    /// The project with its orientation settled, so nothing further down has to work it out again.
    static func settled(_ p: Project, template: PlanTemplate? = nil, showSite: Bool? = nil) -> Project {
        // The copy carries the style being drawn, so the page furniture can follow it.
        var out = p
        if let template { out.template = template }
        guard p.orientationFixed != true else { return out }
        out.orientation = autoOrientation(p, template: template ?? p.template,
                                          showSite: showSite ?? (p.site.source != .none && p.site.showOnPlan))
        out.orientationFixed = true
        return out
    }

    /// Every level side by side, in metres, the way `drawFloors` lays them out, plus the points it
    /// needs for the gaps between levels and the caption under them.
    static func planMetres(_ p: Project) -> (w: Double, h: Double, fixedW: Double, fixedH: Double) {
        let boxes = p.floors.filter { !$0.walls.isEmpty || !$0.rooms.isEmpty }.compactMap { $0.bounds }
        guard !boxes.isEmpty else { return (0, 0, 0, 0) }
        let w = boxes.reduce(0.0) { $0 + ($1.max.x - $1.min.x) } + 1.0 * Double(boxes.count)
        let h = (boxes.map { $0.max.y - $0.min.y }.max() ?? 1) + 0.6
        return (w, h, 50 * Double(boxes.count - 1), 34)
    }

    /// True when the address runs along the bottom of the sheet rather than across the top.
    static func addressAtBottom(_ p: Project, template: PlanTemplate) -> Bool {
        let spot: String? = p.brandTemplate(for: template)?.addressPlacement
        return spot == nil ? template == .mono : spot == "bottom"
    }

    /// The part of the page the plan and site plan may use: under the address, above the footer.
    /// `p` must have its orientation settled.
    static func freeArea(_ p: Project, template: PlanTemplate) -> SheetFit.Box {
        let size = page(p.orientation)
        let m: Double = 48
        let top: Double = addressAtBottom(p, template: template) ? 56 : 160
        let bottom = Double(size.height - disclaimerHeight(p) - footerHeight(p))
        return SheetFit.Box(x: m, y: top, w: Double(size.width) - 2 * m, h: max(40, bottom - top))
    }

    /// Where the plan and the site plan are drawn, after the user's own dragging and resizing.
    struct Blocks {
        /// The rectangle the levels are centred in.
        var plan: CGRect
        /// The drawing itself inside `plan`: what a finger has to land on to drag it.
        var planDrawn: CGRect
        var site: CGRect?
    }

    static func rect(_ b: SheetFit.Box) -> CGRect { CGRect(x: b.x, y: b.y, width: b.w, height: b.h) }
    static func box(_ r: CGRect) -> SheetFit.Box { SheetFit.Box(x: Double(r.minX), y: Double(r.minY), w: Double(r.width), h: Double(r.height)) }

    /// `p` must have its orientation settled.
    static func blocks(_ p: Project, template: PlanTemplate, showSite: Bool) -> Blocks {
        let size = page(p.orientation)
        let area = freeArea(p, template: template)
        let m = planMetres(p)
        let fit = SheetFit.blocks(area: area, planW: m.w, planH: m.h, fixedW: m.fixedW, fixedH: m.fixedH, site: showSite)
        // Nothing may leave the page, sit on the address, or enter the footer band.
        let regionTop: Double = addressAtBottom(p, template: template) ? 24 : 110
        let region = SheetFit.Box(x: 24, y: regionTop, w: Double(size.width) - 48, h: area.y + area.h - regionTop)

        var plan = rect(fit.plan)
        let drawnW = CGFloat(m.w * fit.scale + m.fixedW), drawnH = CGFloat(m.h * fit.scale + m.fixedH)
        var drawn = CGRect(x: plan.midX - drawnW / 2, y: plan.minY + (plan.height - drawnH) * 0.4, width: drawnW, height: drawnH)
        if let o = p.sheetPlanOffset {
            let wanted = Point2(o.x * Double(size.width), o.y * Double(size.height))
            let shift = SheetFit.clampShift(block: box(drawn), wanted: wanted, region: region)
            plan = plan.offsetBy(dx: CGFloat(shift.x), dy: CGFloat(shift.y))
            drawn = drawn.offsetBy(dx: CGFloat(shift.x), dy: CGFloat(shift.y))
        }

        var site: CGRect? = fit.site.map { rect($0) }
        if var s = site {
            let k = CGFloat(min(max(p.sheetSiteScale ?? 1, 0.5), 1.8))
            var w = s.width * k, h = s.height * k
            // Never bigger than the space it may move in.
            let shrink = min(1, CGFloat(region.w) / max(w, 1), CGFloat(region.h) / max(h, 1))
            w *= shrink
            h *= shrink
            s = CGRect(x: s.midX - w / 2, y: s.midY - h / 2, width: w, height: h)
            let o = p.sheetSiteOffset ?? Point2(0, 0)
            let wanted = Point2(o.x * Double(size.width), o.y * Double(size.height))
            let shift = SheetFit.clampShift(block: box(s), wanted: wanted, region: region)
            site = s.offsetBy(dx: CGFloat(shift.x), dy: CGFloat(shift.y))
        }
        return Blocks(plan: plan, planDrawn: drawn, site: site)
    }

    /// The same sheet with landscape or portrait settled for the template and site plan it is drawn with.
    static func settle(_ input: Input) -> Input {
        var out = input
        out.project = settled(input.project, template: input.template,
                              showSite: input.includeSite && input.project.site.source != .none)
        return out
    }

    /// The blocks for a sheet about to be drawn, in page points.
    static func blocks(for input: Input) -> Blocks {
        let i = settle(input)
        return blocks(i.project, template: i.template, showSite: i.includeSite && i.project.site.source != .none)
    }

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
            let value = NSAttributedString(string: PlanNumbers.area(row.area), attributes: [.font: font, .foregroundColor: ink])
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

    /// Which bottom corner the north symbol takes. The 3D sheet always uses the right.
    static func northOnRight(_ p: Project) -> Bool { p.northSide == .right || p.template == .iso3D }

    /// The square the north symbol is drawn in: a bottom corner only, or nil when it isn't shown.
    /// Left: in the bottom-left margin, above the disclaimer strip. Right: above the internal size line.
    static func northRect(_ p: Project) -> CGRect? {
        guard p.planUpBearing != nil, p.northStyle != .none else { return nil }
        let pageSize = page(p)
        let m: CGFloat = 48, r = northRadius
        var bottom = pageSize.height - disclaimerHeight(p) - 8
        // The 3D sheet carries its north arrow bottom right, as the reference render does.
        let onRight = northOnRight(p)
        if onRight, let stack = sizeStack(p).bounds { bottom = stack.minY - 8 }
        let x = onRight ? pageSize.width - m - 2 * r : m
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

    static func pdf(_ raw: Input) -> Data {
        let input = settle(raw)
        let pages = pageInputs(input)
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: page(input.project)))
        return renderer.pdfData { ctx in
            for one in pages {
                let settledPage = settle(one)
                ctx.beginPage(withBounds: CGRect(origin: .zero, size: page(settledPage.project)), pageInfo: [:])
                draw(settledPage, in: ctx.cgContext)
            }
        }
    }

    /// One input per page. A home whose levels would be drawn too small to read side by side is
    /// spread over more pages; every page still prints the whole home's sizes. The site plan and
    /// the areas table go on the first page only.
    static func pageInputs(_ input: Input) -> [Input] {
        let p = input.project
        guard input.template != .iso3D else { return [input] }
        let shown = p.floors.indices.filter { !p.floors[$0].walls.isEmpty || !p.floors[$0].rooms.isEmpty }
        guard shown.count > 1 else { return [input] }
        let showSite = input.includeSite && p.site.source != .none
        let rect = blocks(p, template: input.template, showSite: showSite).plan
        var sizes: [(w: Double, h: Double)] = []
        for i in shown {
            guard let b = p.floors[i].bounds else { return [input] }
            sizes.append((b.max.x - b.min.x, b.max.y - b.min.y))
        }
        let groups = SheetPaging.pages(sizes: sizes, buildings: shown.map { p.floors[$0].building },
                                       rectW: Double(rect.width), rectH: Double(rect.height))
        guard groups.count > 1 else { return [input] }
        let wholeSize = p.internalSizeText
        let wholeRows = p.areaRows
        var out: [Input] = []
        for (n, group) in groups.enumerated() {
            var one = input
            one.project.floors = group.map { p.floors[shown[$0]] }
            one.project.sheetSizeText = wholeSize
            one.project.sheetAreaRows = wholeRows
            one.project.sheetPageNote = "Page \(n + 1) of \(groups.count)"
            if n > 0 {
                one.includeSite = false
                one.project.showAreaTable = false
            }
            out.append(one)
        }
        return out
    }

    /// How many pages this sheet takes: one, unless the levels flow onto more.
    static func pageCount(_ raw: Input) -> Int { max(1, pageInputs(settle(raw)).count) }

    /// Every page as an image, in order.
    static func images(_ raw: Input, scale: CGFloat = 3) -> [UIImage] {
        (0..<pageCount(raw)).map { image(raw, scale: scale, page: $0) }
    }

    /// One page of the sheet as an image. Pages match the PDF's.
    static func image(_ raw: Input, scale: CGFloat = 3, page index: Int = 0) -> UIImage {
        let pages = pageInputs(settle(raw))
        let input = pages.isEmpty ? settle(raw) : settle(pages[min(max(index, 0), pages.count - 1)])
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: page(input.project), format: format).image { ctx in
            draw(input, in: ctx.cgContext)
        }
    }

    static func draw(_ input: Input, in ctx: CGContext) {
        // Settle landscape or portrait once, for everything below.
        let p = settled(input.project, template: input.template,
                        showSite: input.includeSite && input.project.site.source != .none)
        // Metres or feet for everything printed on this sheet.
        PlanNumbers.units = p.planUnits
        let pageSize = page(p)
        let W = pageSize.width, H = pageSize.height
        let m: CGFloat = 48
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
        let addressBottom = addressAtBottom(p, template: input.template)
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
            var font1 = FontLibrary.font(family: family, weight: .regular, size: 24 * addressScale)
            var font2 = FontLibrary.font(family: family, weight: .bold, size: 24 * addressScale)
            var w1 = NSAttributedString(string: line1, attributes: [.font: font1]).size().width
            var w2 = line2.isEmpty ? 0 : NSAttributedString(string: line2, attributes: [.font: font2]).size().width
            // A long address is made smaller, never run into the logo or off the page.
            let roomForAddress = W - 2 * m - ((logoBox != nil || !p.agencyName.isEmpty) ? 360 : 0)
            let widest = max(w1, w2)
            if widest > roomForAddress, widest > 0 {
                let shrink = max(0.5, roomForAddress / widest)
                font1 = FontLibrary.font(family: family, weight: .regular, size: 24 * addressScale * shrink)
                font2 = FontLibrary.font(family: family, weight: .bold, size: 24 * addressScale * shrink)
                w1 = NSAttributedString(string: line1, attributes: [.font: font1]).size().width
                w2 = line2.isEmpty ? 0 : NSAttributedString(string: line2, attributes: [.font: font2]).size().width
                // Still too long at half size: cut with an ellipsis.
                while w1 > roomForAddress, line1.count > 8 {
                    line1 = String(line1.dropLast(4)).trimmingCharacters(in: .whitespaces) + "…"
                    w1 = NSAttributedString(string: line1, attributes: [.font: font1]).size().width
                }
                while w2 > roomForAddress, line2.count > 8 {
                    line2 = String(line2.dropLast(4)).trimmingCharacters(in: .whitespaces) + "…"
                    w2 = NSAttributedString(string: line2, attributes: [.font: font2]).size().width
                }
            }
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
        // The plan is drawn as large as the page allows; the site plan sits beside a tall plan and
        // under a wide one. Both can be dragged on the Export preview.
        let north = northRect(p)
        let layout = blocks(p, template: input.template, showSite: showSite)
        // Last check before drawing: the plan and the site plan stay on the page and clear of the
        // logo, the north symbol, the size lines and each other. A block in the way is drawn
        // smaller, never clipped.
        let safePage = SheetFit.Box(x: 24, y: 24, w: Double(W) - 48, h: Double(B - footerHeight(p)) - 24)
        var inTheWay: [SheetFit.Box] = []
        if let logoBox { inTheWay.append(box(logoBox)) }
        if let north { inTheWay.append(box(north)) }
        let sizeLines = sizeStack(p)
        if let r = sizeLines.internalSize { inTheWay.append(box(r)) }
        var siteRect = layout.site ?? .zero
        if showSite, layout.site != nil {
            siteRect = rect(SheetFit.keepClear(box(siteRect), of: inTheWay, inside: safePage))
            // The site plan gives way to the drawing itself, not the other way round.
            if siteRect.intersects(layout.planDrawn) {
                siteRect = rect(SheetFit.keepClear(box(siteRect), of: [box(layout.planDrawn)], inside: safePage))
            }
        }
        var planRect = layout.plan
        let planObstacles = inTheWay.filter { SheetFit.overlap($0, box(layout.planDrawn)) }
        if !planObstacles.isEmpty || !SheetFit.contains(safePage, box(layout.planDrawn)) {
            let cleared = rect(SheetFit.keepClear(box(layout.plan), of: planObstacles, inside: safePage))
            if cleared.width > 80, cleared.height > 80 { planRect = cleared }
        }

        // With several buildings each one's first level names the building and gives its own size.
        let floors = p.withSheetCaptions(p.floors.filter { !$0.walls.isEmpty || !$0.rooms.isEmpty })
        var drawnScale: CGFloat = 0
        if input.template == .iso3D {
            drawIso(input.isoImages, floors: floors, in: planRect, ink: ink)
        } else {
            drawnScale = drawFloors(floors, in: planRect, style: style, ink: ink, ctx: ctx, drawOptions: .forProject(p))
        }
        if showSite, siteRect.width > 40, siteRect.height > 40 { drawSite(p, template: input.template, in: siteRect, ctx: ctx) }

        // Footer: address (black and white plan), internal size, scale, north, disclaimer.
        if addressBottom, !p.addressLine1.isEmpty {
            var address = [p.addressLine1, p.addressLine2].filter { !$0.isEmpty }.joined(separator: ", ")
            if addressCaps { address = address.uppercased() }
            // Moves right of the north symbol when that sits bottom left.
            let addressX = (!northOnRight(p) && north != nil) ? m + 2 * northRadius + 16 : m
            // Large and light, as on the reference plan; a brand's own typeface when it has one.
            func bottomAddressFont(_ size: CGFloat) -> UIFont {
                if family == nil, let light = UIFont(name: "HelveticaNeue-Light", size: size) { return light }
                return FontLibrary.font(family: family, weight: .regular, size: size)
            }
            var addressFont = bottomAddressFont(26 * min(addressScale, 1.2))
            // A long address is made smaller, then cut with an ellipsis, before it can reach the size line.
            let addressRight: CGFloat = (sizeStack(p).internalSize?.minX ?? ((northOnRight(p) && north != nil) ? W - m - 2 * northRadius : W - m)) - 18
            let addressRoom = max(120, addressRight - addressX)
            var addressWidth = NSAttributedString(string: address, attributes: [.font: addressFont]).size().width
            if addressWidth > addressRoom {
                let shrink = max(0.6, addressRoom / addressWidth)
                addressFont = bottomAddressFont(26 * min(addressScale, 1.2) * shrink)
                addressWidth = NSAttributedString(string: address, attributes: [.font: addressFont]).size().width
                while addressWidth > addressRoom, address.count > 8 {
                    address = String(address.dropLast(4)).trimmingCharacters(in: .whitespaces) + "…"
                    addressWidth = NSAttributedString(string: address, attributes: [.font: addressFont]).size().width
                }
            }
            // The address and the internal size sit on one baseline.
            var addressY = B - 44
            if let size = sizeStack(p).internalSize, let sizeFont = internalSizeAttributes(ink, family: family)[.font] as? UIFont {
                addressY = size.minY + sizeFont.ascender - addressFont.ascender
            }
            text(address, at: CGPoint(x: addressX, y: addressY), font: addressFont, color: addressInk)
        }
        if let note = p.sheetPageNote {
            // A home spread over several pages says which page this is, top centre, small.
            let a = NSAttributedString(string: note.uppercased(), attributes: [
                .font: FontLibrary.font(family: family, weight: .medium, size: 9), .foregroundColor: ink.withAlphaComponent(0.6), .kern: 1,
            ])
            a.draw(at: CGPoint(x: (W - a.size().width) / 2, y: 18))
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
            // Centred under a 3D plan, as on the reference render; left-aligned under a 2D plan.
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = input.template == .iso3D ? .center : .left
            let disclaimer = NSAttributedString(string: p.disclaimer, attributes: [
                .font: FontLibrary.font(family: family, weight: .regular, size: 10.5), .foregroundColor: UIColor(white: 0.25, alpha: 1),
                .paragraphStyle: paragraph,
            ])
            disclaimer.draw(with: CGRect(x: m, y: H - strip + 6, width: W - 2 * m, height: strip - 12),
                            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        }
    }

    // MARK: Floors

    /// Where one level sits on the sheet.
    struct LevelPlacement {
        var floor: Floor
        var lo: Point2
        /// The drawing's own box, without its title.
        var box: CGRect
    }

    /// Levels in columns at one shared scale, each moved by the user's own offset, kept inside `rect`.
    static func placeFloors(_ floors: [Floor], in rect: CGRect) -> (scale: CGFloat, placements: [LevelPlacement]) {
        let boxes = floors.compactMap { f -> (Floor, Point2, Point2)? in
            guard let b = f.bounds else { return nil }
            return (f, b.min, b.max)
        }
        guard !boxes.isEmpty else { return (0, []) }
        let gap: CGFloat = 44, caption: CGFloat = 38
        // Levels are set out in columns, as listing plans do: a tall level has a column to itself and
        // short levels are stacked in one. The scale is the largest at which the columns fit.
        let sizes = boxes.map { (w: $0.2.x - $0.1.x + 1.0, h: $0.2.y - $0.1.y) }
        let fit = SheetColumns.fit(sizes: sizes.map { SheetColumns.Size(w: $0.w, h: $0.h) },
                                   width: Double(rect.width), height: Double(rect.height),
                                   gap: Double(gap), caption: Double(caption))
        let scale = CGFloat(fit.scale)
        let colWidths = fit.columns.map { col in CGFloat(col.map { sizes[$0].w }.max() ?? 0) * scale }
        let usedW = colWidths.reduce(0, +) + gap * CGFloat(max(0, fit.columns.count - 1))
        var x = rect.minX + (rect.width - usedW) / 2
        var out: [LevelPlacement] = []
        for (c, column) in fit.columns.enumerated() {
            let colW = colWidths[c]
            let usedH = column.reduce(CGFloat(0)) { $0 + CGFloat(sizes[$1].h) * scale + caption }
            // A little above centre: spare room goes under the plan, next to the footer, not above it.
            var top = rect.minY + max(0, rect.height - usedH) * 0.4
            for index in column {
                let floor = boxes[index].0, lo = boxes[index].1, hi = boxes[index].2
                let w = CGFloat(hi.x - lo.x + 1) * scale
                let h = CGFloat(hi.y - lo.y) * scale
                var box = CGRect(x: x + (colW - w) / 2, y: top, width: w, height: h)
                if let o = floor.sheetOffset {
                    // Moved by hand: kept inside the plan area with its title.
                    var nx = box.minX + CGFloat(o.x) * rect.width
                    var ny = box.minY + CGFloat(o.y) * rect.height
                    nx = min(max(nx, rect.minX), max(rect.minX, rect.maxX - w))
                    ny = min(max(ny, rect.minY), max(rect.minY, rect.maxY - h - caption))
                    box.origin = CGPoint(x: nx, y: ny)
                }
                out.append(LevelPlacement(floor: floor, lo: lo, box: box))
                top += h + caption
            }
            x += colW + gap
        }
        return (scale, out)
    }

    /// Lays out every level side by side at one shared scale. Returns points per metre.
    @discardableResult
    static func drawFloors(_ floors: [Floor], in rect: CGRect, style: PlanStyle, ink: UIColor, ctx: CGContext,
                           drawOptions: PlanDrawOptions = PlanDrawOptions()) -> CGFloat {
        let placed = placeFloors(floors, in: rect)
        guard !placed.placements.isEmpty else { return 0 }
        let scale = placed.scale
        // Level titles are bold capitals under each level.
        let captionFont: UIFont = style.fontFamily == nil
            ? PlanStyle.planFont(14, bold: true)
            : FontLibrary.font(family: style.fontFamily, weight: .bold, size: 14)
        for item in placed.placements {
            let floor = item.floor, lo = item.lo
            let left = item.box.minX, top = item.box.minY, w = item.box.width, h = item.box.height
            let vp = PlanViewport(scale: scale, offset: CGPoint(x: left + CGFloat(0.5) * scale - CGFloat(lo.x) * scale,
                                                                y: top - CGFloat(lo.y) * scale))
            var options = drawOptions
            // Room names are readable on the page whatever the plan's scale, and grow a little with a
            // big drawing. A3 is 842 pt on its short side, so a name is never under about 13 pt.
            let nameSize = SheetRenderer.roomNameSize(scale: scale)
            options.typeScale = nameSize / (0.24 * scale)
            options.minimumFontSize = 6
            PlanRenderer.draw(floor, in: ctx, viewport: vp, style: style, options: options)
            if placed.placements.count > 1 || floors.count == 1 {
                let name = floor.sheetCaption.uppercased()
                let a = NSAttributedString(string: name, attributes: [
                    .font: captionFont, .foregroundColor: ink, .kern: 0.4,
                ])
                let s = a.size()
                a.draw(at: CGPoint(x: left + w / 2 - s.width / 2, y: top + h + 12))
            }
        }
        return scale
    }

    /// Each level's box on the page (title included), for dragging levels one at a time.
    struct LevelBox: Identifiable {
        var id: UUID
        var box: CGRect
    }

    static func levelBoxes(for input: Input) -> [LevelBox] {
        let i = settle(input)
        let p = i.project
        let showSite = i.includeSite && p.site.source != .none
        let plan = blocks(p, template: i.template, showSite: showSite).plan
        let floors = p.withSheetCaptions(p.floors.filter { !$0.walls.isEmpty || !$0.rooms.isEmpty })
        return placeFloors(floors, in: plan).placements.map { LevelBox(id: $0.floor.id, box: $0.box.union($0.box.offsetBy(dx: 0, dy: 30))) }
    }

    struct Blocks {
        /// The rectangle the levels are centred in.
        var plan: CGRect
        /// The drawing itself inside `plan`: what a finger has to land on to drag it.
        var planDrawn: CGRect
        var site: CGRect?
    }

    static func rect(_ b: SheetFit.Box) -> CGRect { CGRect(x: b.x, y: b.y, width: b.w, height: b.h) }
    static func box(_ r: CGRect) -> SheetFit.Box { SheetFit.Box(x: Double(r.minX), y: Double(r.minY), w: Double(r.width), h: Double(r.height)) }

    /// `p` must have its orientation settled.
    static func blocks(_ p: Project, template: PlanTemplate, showSite: Bool) -> Blocks {
        let size = page(p.orientation)
        let area = freeArea(p, template: template)
        let m = planMetres(p)
        let fit = SheetFit.blocks(area: area, planW: m.w, planH: m.h, fixedW: m.fixedW, fixedH: m.fixedH, site: showSite)
        // Nothing may leave the page, sit on the address, or enter the footer band.
        let regionTop: Double = addressAtBottom(p, template: template) ? 24 : 110
        let region = SheetFit.Box(x: 24, y: regionTop, w: Double(size.width) - 48, h: area.y + area.h - regionTop)

        var plan = rect(fit.plan)
        let drawnW = CGFloat(m.w * fit.scale + m.fixedW), drawnH = CGFloat(m.h * fit.scale + m.fixedH)
        var drawn = CGRect(x: plan.midX - drawnW / 2, y: plan.minY + (plan.height - drawnH) * 0.4, width: drawnW, height: drawnH)
        if let o = p.sheetPlanOffset {
            let wanted = Point2(o.x * Double(size.width), o.y * Double(size.height))
            let shift = SheetFit.clampShift(block: box(drawn), wanted: wanted, region: region)
            plan = plan.offsetBy(dx: CGFloat(shift.x), dy: CGFloat(shift.y))
            drawn = drawn.offsetBy(dx: CGFloat(shift.x), dy: CGFloat(shift.y))
        }

        var site: CGRect? = fit.site.map { rect($0) }
        if var s = site {
            let k = CGFloat(min(max(p.sheetSiteScale ?? 1, 0.5), 1.8))
            var w = s.width * k, h = s.height * k
            // Never bigger than the space it may move in.
            let shrink = min(1, CGFloat(region.w) / max(w, 1), CGFloat(region.h) / max(h, 1))
            w *= shrink
            h *= shrink
            s = CGRect(x: s.midX - w / 2, y: s.midY - h / 2, width: w, height: h)
            let o = p.sheetSiteOffset ?? Point2(0, 0)
            let wanted = Point2(o.x * Double(size.width), o.y * Double(size.height))
            let shift = SheetFit.clampShift(block: box(s), wanted: wanted, region: region)
            site = s.offsetBy(dx: CGFloat(shift.x), dy: CGFloat(shift.y))
        }
        return Blocks(plan: plan, planDrawn: drawn, site: site)
    }

    /// The same sheet with landscape or portrait settled for the template and site plan it is drawn with.
    static func settle(_ input: Input) -> Input {
        var out = input
        out.project = settled(input.project, template: input.template,
                              showSite: input.includeSite && input.project.site.source != .none)
        return out
    }

    /// The blocks for a sheet about to be drawn, in page points.
    static func blocks(for input: Input) -> Blocks {
        let i = settle(input)
        return blocks(i.project, template: i.template, showSite: i.includeSite && i.project.site.source != .none)
    }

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
            let value = NSAttributedString(string: PlanNumbers.area(row.area), attributes: [.font: font, .foregroundColor: ink])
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

    /// Which bottom corner the north symbol takes. The 3D sheet always uses the right.
    static func northOnRight(_ p: Project) -> Bool { p.northSide == .right || p.template == .iso3D }

    /// The square the north symbol is drawn in: a bottom corner only, or nil when it isn't shown.
    /// Left: in the bottom-left margin, above the disclaimer strip. Right: above the internal size line.
    static func northRect(_ p: Project) -> CGRect? {
        guard p.planUpBearing != nil, p.northStyle != .none else { return nil }
        let pageSize = page(p)
        let m: CGFloat = 48, r = northRadius
        var bottom = pageSize.height - disclaimerHeight(p) - 8
        // The 3D sheet carries its north arrow bottom right, as the reference render does.
        let onRight = northOnRight(p)
        if onRight, let stack = sizeStack(p).bounds { bottom = stack.minY - 8 }
        let x = onRight ? pageSize.width - m - 2 * r : m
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

    static func pdf(_ raw: Input) -> Data {
        let input = settle(raw)
        let pages = pageInputs(input)
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: page(input.project)))
        return renderer.pdfData { ctx in
            for one in pages {
                let settledPage = settle(one)
                ctx.beginPage(withBounds: CGRect(origin: .zero, size: page(settledPage.project)), pageInfo: [:])
                draw(settledPage, in: ctx.cgContext)
            }
        }
    }

    /// One input per page. A home whose levels would be drawn too small to read side by side is
    /// spread over more pages; every page still prints the whole home's sizes. The site plan and
    /// the areas table go on the first page only.
    static func pageInputs(_ input: Input) -> [Input] {
        let p = input.project
        guard input.template != .iso3D else { return [input] }
        let shown = p.floors.indices.filter { !p.floors[$0].walls.isEmpty || !p.floors[$0].rooms.isEmpty }
        guard shown.count > 1 else { return [input] }
        let showSite = input.includeSite && p.site.source != .none
        let rect = blocks(p, template: input.template, showSite: showSite).plan
        var sizes: [(w: Double, h: Double)] = []
        for i in shown {
            guard let b = p.floors[i].bounds else { return [input] }
            sizes.append((b.max.x - b.min.x, b.max.y - b.min.y))
        }
        let groups = SheetPaging.pages(sizes: sizes, buildings: shown.map { p.floors[$0].building },
                                       rectW: Double(rect.width), rectH: Double(rect.height))
        guard groups.count > 1 else { return [input] }
        let wholeSize = p.internalSizeText
        let wholeRows = p.areaRows
        var out: [Input] = []
        for (n, group) in groups.enumerated() {
            var one = input
            one.project.floors = group.map { p.floors[shown[$0]] }
            one.project.sheetSizeText = wholeSize
            one.project.sheetAreaRows = wholeRows
            one.project.sheetPageNote = "Page \(n + 1) of \(groups.count)"
            if n > 0 {
                one.includeSite = false
                one.project.showAreaTable = false
            }
            out.append(one)
        }
        return out
    }

    /// How many pages this sheet takes: one, unless the levels flow onto more.
    static func pageCount(_ raw: Input) -> Int { max(1, pageInputs(settle(raw)).count) }

    /// Every page as an image, in order.
    static func images(_ raw: Input, scale: CGFloat = 3) -> [UIImage] {
        (0..<pageCount(raw)).map { image(raw, scale: scale, page: $0) }
    }

    /// One page of the sheet as an image. Pages match the PDF's.
    static func image(_ raw: Input, scale: CGFloat = 3, page index: Int = 0) -> UIImage {
        let pages = pageInputs(settle(raw))
        let input = pages.isEmpty ? settle(raw) : settle(pages[min(max(index, 0), pages.count - 1)])
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: page(input.project), format: format).image { ctx in
            draw(input, in: ctx.cgContext)
        }
    }

    static func draw(_ input: Input, in ctx: CGContext) {
        // Settle landscape or portrait once, for everything below.
        let p = settled(input.project, template: input.template,
                        showSite: input.includeSite && input.project.site.source != .none)
        // Metres or feet for everything printed on this sheet.
        PlanNumbers.units = p.planUnits
        let pageSize = page(p)
        let W = pageSize.width, H = pageSize.height
        let m: CGFloat = 48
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
        let addressBottom = addressAtBottom(p, template: input.template)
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
            var font1 = FontLibrary.font(family: family, weight: .regular, size: 24 * addressScale)
            var font2 = FontLibrary.font(family: family, weight: .bold, size: 24 * addressScale)
            var w1 = NSAttributedString(string: line1, attributes: [.font: font1]).size().width
            var w2 = line2.isEmpty ? 0 : NSAttributedString(string: line2, attributes: [.font: font2]).size().width
            // A long address is made smaller, never run into the logo or off the page.
            let roomForAddress = W - 2 * m - ((logoBox != nil || !p.agencyName.isEmpty) ? 360 : 0)
            let widest = max(w1, w2)
            if widest > roomForAddress, widest > 0 {
                let shrink = max(0.5, roomForAddress / widest)
                font1 = FontLibrary.font(family: family, weight: .regular, size: 24 * addressScale * shrink)
                font2 = FontLibrary.font(family: family, weight: .bold, size: 24 * addressScale * shrink)
                w1 = NSAttributedString(string: line1, attributes: [.font: font1]).size().width
                w2 = line2.isEmpty ? 0 : NSAttributedString(string: line2, attributes: [.font: font2]).size().width
                // Still too long at half size: cut with an ellipsis.
                while w1 > roomForAddress, line1.count > 8 {
                    line1 = String(line1.dropLast(4)).trimmingCharacters(in: .whitespaces) + "…"
                    w1 = NSAttributedString(string: line1, attributes: [.font: font1]).size().width
                }
                while w2 > roomForAddress, line2.count > 8 {
                    line2 = String(line2.dropLast(4)).trimmingCharacters(in: .whitespaces) + "…"
                    w2 = NSAttributedString(string: line2, attributes: [.font: font2]).size().width
                }
            }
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
        // The plan is drawn as large as the page allows; the site plan sits beside a tall plan and
        // under a wide one. Both can be dragged on the Export preview.
        let north = northRect(p)
        let layout = blocks(p, template: input.template, showSite: showSite)
        // Last check before drawing: the plan and the site plan stay on the page and clear of the
        // logo, the north symbol, the size lines and each other. A block in the way is drawn
        // smaller, never clipped.
        let safePage = SheetFit.Box(x: 24, y: 24, w: Double(W) - 48, h: Double(B - footerHeight(p)) - 24)
        var inTheWay: [SheetFit.Box] = []
        if let logoBox { inTheWay.append(box(logoBox)) }
        if let north { inTheWay.append(box(north)) }
        let sizeLines = sizeStack(p)
        if let r = sizeLines.internalSize { inTheWay.append(box(r)) }
        var siteRect = layout.site ?? .zero
        if showSite, layout.site != nil {
            siteRect = rect(SheetFit.keepClear(box(siteRect), of: inTheWay, inside: safePage))
            // The site plan gives way to the drawing itself, not the other way round.
            if siteRect.intersects(layout.planDrawn) {
                siteRect = rect(SheetFit.keepClear(box(siteRect), of: [box(layout.planDrawn)], inside: safePage))
            }
        }
        var planRect = layout.plan
        let planObstacles = inTheWay.filter { SheetFit.overlap($0, box(layout.planDrawn)) }
        if !planObstacles.isEmpty || !SheetFit.contains(safePage, box(layout.planDrawn)) {
            let cleared = rect(SheetFit.keepClear(box(layout.plan), of: planObstacles, inside: safePage))
            if cleared.width > 80, cleared.height > 80 { planRect = cleared }
        }

        // With several buildings each one's first level names the building and gives its own size.
        let floors = p.withSheetCaptions(p.floors.filter { !$0.walls.isEmpty || !$0.rooms.isEmpty })
        var drawnScale: CGFloat = 0
        if input.template == .iso3D {
            drawIso(input.isoImages, floors: floors, in: planRect, ink: ink)
        } else {
            drawnScale = drawFloors(floors, in: planRect, style: style, ink: ink, ctx: ctx, drawOptions: .forProject(p))
        }
        if showSite, siteRect.width > 40, siteRect.height > 40 { drawSite(p, template: input.template, in: siteRect, ctx: ctx) }

        // Footer: address (black and white plan), internal size, scale, north, disclaimer.
        if addressBottom, !p.addressLine1.isEmpty {
            var address = [p.addressLine1, p.addressLine2].filter { !$0.isEmpty }.joined(separator: ", ")
            if addressCaps { address = address.uppercased() }
            // Moves right of the north symbol when that sits bottom left.
            let addressX = (!northOnRight(p) && north != nil) ? m + 2 * northRadius + 16 : m
            // Large and light, as on the reference plan; a brand's own typeface when it has one.
            func bottomAddressFont(_ size: CGFloat) -> UIFont {
                if family == nil, let light = UIFont(name: "HelveticaNeue-Light", size: size) { return light }
                return FontLibrary.font(family: family, weight: .regular, size: size)
            }
            var addressFont = bottomAddressFont(26 * min(addressScale, 1.2))
            // A long address is made smaller, then cut with an ellipsis, before it can reach the size line.
            let addressRight: CGFloat = (sizeStack(p).internalSize?.minX ?? ((northOnRight(p) && north != nil) ? W - m - 2 * northRadius : W - m)) - 18
            let addressRoom = max(120, addressRight - addressX)
            var addressWidth = NSAttributedString(string: address, attributes: [.font: addressFont]).size().width
            if addressWidth > addressRoom {
                let shrink = max(0.6, addressRoom / addressWidth)
                addressFont = bottomAddressFont(26 * min(addressScale, 1.2) * shrink)
                addressWidth = NSAttributedString(string: address, attributes: [.font: addressFont]).size().width
                while addressWidth > addressRoom, address.count > 8 {
                    address = String(address.dropLast(4)).trimmingCharacters(in: .whitespaces) + "…"
                    addressWidth = NSAttributedString(string: address, attributes: [.font: addressFont]).size().width
                }
            }
            // The address and the internal size sit on one baseline.
            var addressY = B - 44
            if let size = sizeStack(p).internalSize, let sizeFont = internalSizeAttributes(ink, family: family)[.font] as? UIFont {
                addressY = size.minY + sizeFont.ascender - addressFont.ascender
            }
            text(address, at: CGPoint(x: addressX, y: addressY), font: addressFont, color: addressInk)
        }
        if let note = p.sheetPageNote {
            // A home spread over several pages says which page this is, top centre, small.
            let a = NSAttributedString(string: note.uppercased(), attributes: [
                .font: FontLibrary.font(family: family, weight: .medium, size: 9), .foregroundColor: ink.withAlphaComponent(0.6), .kern: 1,
            ])
            a.draw(at: CGPoint(x: (W - a.size().width) / 2, y: 18))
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
            // Centred under a 3D plan, as on the reference render; left-aligned under a 2D plan.
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = input.template == .iso3D ? .center : .left
            let disclaimer = NSAttributedString(string: p.disclaimer, attributes: [
                .font: FontLibrary.font(family: family, weight: .regular, size: 10.5), .foregroundColor: UIColor(white: 0.25, alpha: 1),
                .paragraphStyle: paragraph,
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
        let gap: CGFloat = 44, caption: CGFloat = 38
        // Levels are set out in columns, as listing plans do: a tall level has a column to itself and
        // short levels are stacked in one. The scale is the largest at which the columns fit.
        let sizes = boxes.map { (w: $0.2.x - $0.1.x + 1.0, h: $0.2.y - $0.1.y) }
        let fit = SheetColumns.fit(sizes: sizes.map { SheetColumns.Size(w: $0.w, h: $0.h) },
                                   width: Double(rect.width), height: Double(rect.height),
                                   gap: Double(gap), caption: Double(caption))
        let scale = CGFloat(fit.scale)
        let colWidths = fit.columns.map { col in CGFloat(col.map { sizes[$0].w }.max() ?? 0) * scale }
        let usedW = colWidths.reduce(0, +) + gap * CGFloat(max(0, fit.columns.count - 1))
        var x = rect.minX + (rect.width - usedW) / 2
        // Level titles are bold capitals under each level.
        let captionFont: UIFont = style.fontFamily == nil
            ? PlanStyle.planFont(14, bold: true)
            : FontLibrary.font(family: style.fontFamily, weight: .bold, size: 14)
        for (c, column) in fit.columns.enumerated() {
            let colW = colWidths[c]
            let usedH = column.reduce(CGFloat(0)) { $0 + CGFloat(sizes[$1].h) * scale + caption }
            // A little above centre: spare room goes under the plan, next to the footer, not above it.
            var top = rect.minY + max(0, rect.height - usedH) * 0.4
            for index in column {
                let floor = boxes[index].0, lo = boxes[index].1, hi = boxes[index].2
                let w = CGFloat(hi.x - lo.x + 1) * scale
                let h = CGFloat(hi.y - lo.y) * scale
                let left = x + (colW - w) / 2
                let vp = PlanViewport(scale: scale, offset: CGPoint(x: left + CGFloat(0.5) * scale - CGFloat(lo.x) * scale,
                                                                    y: top - CGFloat(lo.y) * scale))
                var options = drawOptions
                // Room names are readable on the page whatever the plan's scale, and grow a little with a
                // big drawing. A3 is 842 pt on its short side, so a name is never under about 13 pt.
                let nameSize = SheetRenderer.roomNameSize(scale: scale)
                options.typeScale = nameSize / (0.24 * scale)
                options.minimumFontSize = 6
                PlanRenderer.draw(floor, in: ctx, viewport: vp, style: style, options: options)
                if boxes.count > 1 || floors.count == 1 {
                    let name = floor.sheetCaption.uppercased()
                    let a = NSAttributedString(string: name, attributes: [
                        .font: captionFont, .foregroundColor: ink, .kern: 0.4,
                    ])
                    let s = a.size()
                    a.draw(at: CGPoint(x: left + w / 2 - s.width / 2, y: top + h + 12))
                }
                top += h + caption
            }
            x += colW + gap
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
                let a = NSAttributedString(string: floors[i].sheetCaption.uppercased(), attributes: [
                    .font: PlanStyle.planFont(14, bold: true), .foregroundColor: ink, .kern: 0.4,
                ])
                a.draw(at: CGPoint(x: cell.midX - a.size().width / 2, y: cell.maxY + 8))
            }
        }
    }

    // MARK: Site

    /// The site plan as a drawing in the sheet's own style, in its own block beside or under the floor plan.
    static func drawSite(_ p: Project, template: PlanTemplate, in rect: CGRect, ctx: CGContext) {
        SiteRenderer.draw(site: p.site, house: SiteRenderer.house(p), others: SiteRenderer.others(p), template: template, in: rect, ctx: ctx)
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
        let metres = PlanNumbers.scaleBarMetres(pointsPerMetre: Double(s))
        let w = CGFloat(metres) * s
        ctx.setFillColor(ink.cgColor)
        ctx.fill(CGRect(x: p.x, y: p.y, width: w / 2, height: 5))
        ctx.setStrokeColor(ink.cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(CGRect(x: p.x, y: p.y, width: w, height: 5))
        text("0", at: CGPoint(x: p.x - 3, y: p.y + 8), font: .systemFont(ofSize: 10), color: ink)
        text(metres < 1 ? "0.5 m" : String(format: "%.0f m", metres), at: CGPoint(x: p.x + w - 8, y: p.y + 8), font: .systemFont(ofSize: 10), color: ink)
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
