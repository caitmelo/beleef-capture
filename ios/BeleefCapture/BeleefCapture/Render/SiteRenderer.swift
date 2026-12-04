import UIKit

/// Draws the site plan as a drawing, in the same style as the floor plan beside it. The photo it came
/// from is never shown here: lot, planting, paving, pool and the scanned house footprint only.
enum SiteRenderer {
    struct Palette {
        var lot: UIColor
        var lotLine: UIColor
        var garden: UIColor
        var tree: UIColor
        var treeLine: UIColor?
        var paving: UIColor
        var driveway: UIColor
        var pool: UIColor
        var poolLine: UIColor
        var deck: UIColor
        var shed: UIColor
        var other: UIColor
        var featureLine: UIColor?
        var hatch: UIColor
        var ink: UIColor

        static func make(_ template: PlanTemplate) -> Palette {
            if template == .mono {
                // The reference black and white plan still colours its site plan: green lawn, darker green
                // planting, pale grey paving, beige deck, and the house a plain white block in a black outline.
                return Palette(lot: UIColor(red: 0.58, green: 0.80, blue: 0.47, alpha: 1), lotLine: UIColor(white: 0.55, alpha: 1),
                               garden: UIColor(red: 0.44, green: 0.68, blue: 0.36, alpha: 1),
                               tree: UIColor(red: 0.26, green: 0.58, blue: 0.24, alpha: 1), treeLine: nil,
                               paving: PlanStyle.patioGrey, driveway: PlanStyle.patioGrey,
                               pool: UIColor(red: 0.62, green: 0.84, blue: 0.93, alpha: 1),
                               poolLine: UIColor(red: 0.30, green: 0.58, blue: 0.72, alpha: 1),
                               deck: PlanStyle.deckBeige, shed: UIColor(white: 0.97, alpha: 1),
                               other: UIColor(white: 0.9, alpha: 1), featureLine: UIColor(white: 0.55, alpha: 1),
                               // No hatching: the house stays plain white.
                               hatch: .white, ink: .black)
            }
            return Palette(lot: UIColor(red: 0.61, green: 0.80, blue: 0.49, alpha: 1), lotLine: UIColor(white: 0.25, alpha: 1),
                           garden: UIColor(red: 0.44, green: 0.68, blue: 0.36, alpha: 1),
                           tree: UIColor(red: 0.22, green: 0.55, blue: 0.27, alpha: 1), treeLine: nil,
                           paving: UIColor(white: 0.86, alpha: 1), driveway: UIColor(white: 0.80, alpha: 1),
                           pool: UIColor(red: 0.62, green: 0.84, blue: 0.93, alpha: 1),
                           poolLine: UIColor(red: 0.30, green: 0.58, blue: 0.72, alpha: 1),
                           deck: UIColor(red: 0.91, green: 0.83, blue: 0.76, alpha: 1), shed: UIColor(white: 0.97, alpha: 1),
                           other: UIColor(white: 0.9, alpha: 1), featureLine: nil,
                           hatch: UIColor(white: 0.55, alpha: 1), ink: UIColor(white: 0.1, alpha: 1))
        }

        func fill(_ kind: SiteFeatureKind) -> UIColor {
            switch kind {
            case .lawn: return lot
            case .garden: return garden
            case .tree: return tree
            case .driveway: return driveway
            case .paving: return paving
            case .pool: return pool
            case .deck: return deck
            case .shed: return shed
            case .other: return other
            default: return SiteRenderer.extraFill(kind, mono: isMono)
            }
        }

        /// Every palette is coloured now, so the extra kinds always use their colours.
        var isMono: Bool { false }
    }

    /// The level the house is drawn from: the one nearest the ground.
    static func house(_ project: Project) -> Floor? {
        let main = project.floors.filter { $0.building == nil && (!$0.walls.isEmpty || !$0.rooms.isEmpty) }
        let pool = main.isEmpty ? project.floors.filter { !$0.walls.isEmpty || !$0.rooms.isEmpty } : main
        return pool.min { abs($0.level) < abs($1.level) }
    }

    /// The other buildings on the block (a granny flat, a studio): the lowest level of each.
    static func others(_ project: Project) -> [Floor] {
        var out: [Floor] = []
        for name in project.buildingNames {
            guard let name else { continue }
            let levels = project.floors.filter { $0.building == name && (!$0.walls.isEmpty || !$0.rooms.isEmpty) }
            if let lowest = levels.min(by: { abs($0.level) < abs($1.level) }) { out.append(lowest) }
        }
        return out
    }

    /// The box around the house and every other building.
    static func bounds(house: Floor?, others: [Floor]) -> (min: Point2, max: Point2)? {
        var box = house?.bounds
        for o in others {
            guard let b = o.bounds else { continue }
            if let a = box {
                box = (Point2(Swift.min(a.min.x, b.min.x), Swift.min(a.min.y, b.min.y)), Point2(Swift.max(a.max.x, b.max.x), Swift.max(a.max.y, b.max.y)))
            } else {
                box = b
            }
        }
        return box
    }

    /// Space kept under the drawing for its caption.
    static let captionHeight: CGFloat = 34

    /// How the block fits a rectangle. Nil when there is neither a boundary nor a house to frame.
    static func viewport(site: SitePlan, house: Floor?, others: [Floor] = [], in rect: CGRect) -> PlanViewport? {
        guard let lot = site.lot(houseBounds: bounds(house: house, others: others)) else { return nil }
        let lo = Point2(lot.map(\.x).min() ?? 0, lot.map(\.y).min() ?? 0)
        let hi = Point2(lot.map(\.x).max() ?? 0, lot.map(\.y).max() ?? 0)
        let area = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(10, rect.height - captionHeight))
        return PlanViewport.fit(min: lo, max: hi, in: area, margin: 4)
    }

    /// The feature under a plan position, topmost first.
    static func feature(at p: Point2, in site: SitePlan) -> SiteFeature? {
        let order = drawOrder(site.features)
        return order.last { $0.contains(p) }
    }

    static func drawOrder(_ features: [SiteFeature]) -> [SiteFeature] {
        func rank(_ k: SiteFeatureKind) -> Int {
            switch k {
            case .lawn: return 0
            case .garden: return 1
            case .paving, .other: return 2
            case .driveway: return 3
            case .deck: return 4
            case .shed: return 5
            case .pool: return 6
            case .tree: return 7
            default: return SiteRenderer.extraRank(k)
            }
        }
        return features.enumerated().sorted { a, b in
            let ra = rank(a.element.kind), rb = rank(b.element.kind)
            return ra == rb ? a.offset < b.offset : ra < rb
        }.map(\.element)
    }

    /// Draws the site into `rect`. `selected` outlines one feature, for the correction screen.
    static func draw(site: SitePlan, house: Floor?, others: [Floor] = [], template: PlanTemplate, in rect: CGRect, ctx: CGContext,
                     selected: UUID? = nil, showCaption: Bool = true) {
        guard let lot = site.lot(houseBounds: bounds(house: house, others: others)),
              let vp = viewport(site: site, house: house, others: others, in: rect) else { return }
        let pal = Palette.make(template)
        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }

        // The block.
        let lotPath = PlanRenderer.polygonPath(lot, vp)
        ctx.addPath(lotPath)
        ctx.setFillColor(pal.lot.cgColor)
        ctx.fillPath()

        // Everything on it stays inside the block.
        ctx.saveGState()
        ctx.addPath(lotPath)
        ctx.clip()
        for f in drawOrder(site.features) {
            if f.isTree, let c = f.center, let r = f.radius {
                drawTree(at: vp.screen(c), radius: CGFloat(r) * vp.scale, pal: pal, ctx: ctx)
                continue
            }
            // Fences, edged pools, pavers, decks and the rest of the yard shapes draw themselves.
            if drawsItself(f) {
                drawShape(f, vp: vp, pal: pal, ctx: ctx)
                continue
            }
            guard f.polygon.count >= 3 else { continue }
            let path = PlanRenderer.polygonPath(f.polygon, vp)
            ctx.addPath(path)
            ctx.setFillColor(pal.fill(f.kind).cgColor)
            ctx.fillPath()
            let line: UIColor? = f.kind == .pool ? pal.poolLine : (f.kind == .shed ? pal.lotLine : pal.featureLine)
            if let line {
                ctx.addPath(path)
                ctx.setStrokeColor(line.cgColor)
                ctx.setLineWidth(f.kind == .pool ? 1.5 : 0.6)
                ctx.strokePath()
            }
        }
        ctx.restoreGState()

        ctx.addPath(lotPath)
        ctx.setStrokeColor(pal.lotLine.cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()

        var placed: [CGRect] = []
        if let house { placed.append(contentsOf: drawHouse(house, vp: vp, pal: pal, ctx: ctx)) }
        for other in others {
            placed.append(contentsOf: drawHouse(other, vp: vp, pal: pal, ctx: ctx, name: (other.building ?? "Building").uppercased()))
        }

        // Labels, where they fit without touching each other.
        for f in drawOrder(site.features).reversed() where !f.isTree && !f.isLine && f.labelShown {
            guard let label = (f.label ?? f.kind.defaultLabel), f.polygon.count >= 3 else { continue }
            let xs = f.polygon.map { vp.screen($0).x }, ys = f.polygon.map { vp.screen($0).y }
            let box = CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0, width: (xs.max() ?? 0) - (xs.min() ?? 0),
                             height: (ys.max() ?? 0) - (ys.min() ?? 0))
            let middle = Geometry.contains(f.polygon, f.middle) ? vp.screen(f.middle) : CGPoint(x: box.midX, y: box.midY)
            if let r = fitLabel(label.uppercased(), at: middle, inside: box, avoiding: placed, color: pal.ink) {
                placed.append(r)
            }
        }

        if let selected, let f = site.features.first(where: { $0.id == selected }) {
            ctx.setStrokeColor(UIColor.systemBlue.cgColor)
            ctx.setLineWidth(2)
            ctx.setLineDash(phase: 0, lengths: [5, 3])
            if let c = f.center, let r = f.radius {
                let s = vp.screen(c), rr = CGFloat(r) * vp.scale + 3
                ctx.strokeEllipse(in: CGRect(x: s.x - rr, y: s.y - rr, width: 2 * rr, height: 2 * rr))
            } else if f.polygon.count >= 3 {
                ctx.addPath(PlanRenderer.polygonPath(f.polygon, vp))
                ctx.strokePath()
            }
            ctx.setLineDash(phase: 0, lengths: [])
        }

        guard showCaption else { return }
        var caption = "SITE PLAN"
        if site.hasTracedBoundary {
            caption += String(format: "  ·  LOT %.0f sqm", Geometry.area(site.boundary).rounded())
        }
        let a = NSAttributedString(string: caption, attributes: [
            .font: PlanStyle.planFont(14, bold: true),
            .foregroundColor: pal.ink, .kern: 0.4,
        ])
        let size = a.size()
        let ys = lot.map { vp.screen($0).y }
        let y = min((ys.max() ?? rect.maxY) + 10, rect.maxY - size.height)
        a.draw(at: CGPoint(x: rect.midX - size.width / 2, y: y))
    }

    /// A canopy seen from above: a ring of lobes.
    static func drawTree(at c: CGPoint, radius: CGFloat, pal: Palette, ctx: CGContext) {
        let r = max(radius, 3)
        let lobes = 9
        let path = CGMutablePath()
        for i in 0..<lobes {
            let a = CGFloat(i) / CGFloat(lobes) * 2 * .pi
            let p = CGPoint(x: c.x + cos(a) * r * 0.68, y: c.y + sin(a) * r * 0.68)
            path.addEllipse(in: CGRect(x: p.x - r * 0.36, y: p.y - r * 0.36, width: r * 0.72, height: r * 0.72))
        }
        path.addEllipse(in: CGRect(x: c.x - r * 0.7, y: c.y - r * 0.7, width: r * 1.4, height: r * 1.4))
        if let line = pal.treeLine {
            // Stroke first, fill over it: only the outside of the lobes keeps its line.
            ctx.addPath(path)
            ctx.setStrokeColor(line.cgColor)
            ctx.setLineWidth(1.2)
            ctx.strokePath()
        }
        ctx.addPath(path)
        ctx.setFillColor(pal.tree.cgColor)
        ctx.fillPath(using: .winding)
    }

    /// The scanned footprint: white, a heavy outline, 45° hatching in colour, and its name.
    /// Returns the rectangles its lettering took.
    /// The house on the site: the residence hatched and named, with its garage and outdoor areas (alfresco,
    /// porch, deck, balcony) drawn beside it, outlined and named, like the benchmark site plans.
    static func drawHouse(_ house: Floor, vp: PlanViewport, pal: Palette, ctx: CGContext, name: String = "RESIDENCE") -> [CGRect] {
        let outer = house.rooms.filter { !$0.isSection && ($0.kind.isExternal || $0.kind == .garage) }
        var inside = house
        if !outer.isEmpty, outer.count < house.rooms.count {
            let ids = Set(outer.map(\.id))
            inside.rooms.removeAll { ids.contains($0.id) }
        }
        var placed = drawHouseBody(inside, vp: vp, pal: pal, ctx: ctx, name: name)
        guard inside.rooms.count < house.rooms.count else { return placed }
        for room in outer {
            let ring = house.polygon(of: room)
            guard ring.count >= 3 else { continue }
            let path = PlanRenderer.polygonPath(ring, vp)
            ctx.addPath(path)
            ctx.setFillColor(UIColor(white: 0.93, alpha: 1).cgColor)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(UIColor.black.cgColor)
            ctx.setLineWidth(1.2)
            ctx.strokePath()
            let label = (room.name.isEmpty ? room.kind.title : room.name).uppercased()
            let box = path.boundingBoxOfPath
            if let r = fitLabel(label, at: CGPoint(x: box.midX, y: box.midY), inside: box, avoiding: placed, color: pal.ink) {
                placed.append(r)
            }
        }
        return placed
    }

    private static func drawHouseBody(_ house: Floor, vp: PlanViewport, pal: Palette, ctx: CGContext, name: String) -> [CGRect] {
        var rings = house.rooms.map { house.polygon(of: $0) }.filter { $0.count >= 3 }
        if rings.isEmpty, let b = house.bounds {
            rings = [[b.min, Point2(b.max.x, b.min.y), b.max, Point2(b.min.x, b.max.y)]]
        }
        guard !rings.isEmpty else { return [] }
        let all = CGMutablePath()
        for ring in rings { all.addPath(PlanRenderer.polygonPath(ring, vp)) }

        // Heavy stroke under a white fill leaves a line around the whole house only.
        ctx.addPath(all)
        ctx.setStrokeColor(UIColor.black.cgColor)
        ctx.setLineWidth(5)
        ctx.setLineJoin(.miter)
        ctx.strokePath()
        ctx.addPath(all)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillPath(using: .winding)

        let box = all.boundingBoxOfPath
        ctx.saveGState()
        ctx.addPath(all)
        ctx.clip(using: .winding)
        ctx.setStrokeColor(pal.hatch.cgColor)
        ctx.setLineWidth(0.5)
        let step: CGFloat = 7
        var x = box.minX - box.height
        while x < box.maxX {
            ctx.move(to: CGPoint(x: x, y: box.maxY))
            ctx.addLine(to: CGPoint(x: x + box.height, y: box.minY))
            x += step
        }
        ctx.strokePath()
        ctx.restoreGState()

        // Name on a white patch, in the biggest room so it sits inside the house.
        let biggest = rings.max { Geometry.area($0) < Geometry.area($1) } ?? rings[0]
        let centre = vp.screen(Geometry.centroid(biggest))
        let a = NSAttributedString(string: name, attributes: [
            .font: PlanStyle.roomNameFont(max(6, min(9, box.width / 9))), .foregroundColor: pal.ink, .kern: 0.6,
        ])
        let size = a.size()
        guard size.width + 6 <= box.width else { return [] }
        let r = CGRect(x: centre.x - size.width / 2 - 3, y: centre.y - size.height / 2 - 1, width: size.width + 6, height: size.height + 2)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(r)
        ctx.setStrokeColor(pal.hatch.cgColor)
        ctx.setLineWidth(0.5)
        ctx.stroke(r)
        a.draw(at: CGPoint(x: r.minX + 3, y: r.minY + 1))
        return [r]
    }

    /// Draws a label centred at `c` if it fits inside `box` and touches none of `avoiding`,
    /// stepping the lettering down from 8.5 to 6 pt. Returns where it went.
    static func fitLabel(_ text: String, at c: CGPoint, inside box: CGRect, avoiding: [CGRect], color: UIColor) -> CGRect? {
        for size in stride(from: CGFloat(8.5), through: 6, by: -0.5) {
            let a = NSAttributedString(string: text, attributes: [
                .font: PlanStyle.roomNameFont(size), .foregroundColor: color, .kern: 0.4,
            ])
            let s = a.size()
            let r = CGRect(x: c.x - s.width / 2, y: c.y - s.height / 2, width: s.width, height: s.height)
            guard r.width + 4 <= box.width, r.height + 2 <= box.height else { continue }
            if avoiding.contains(where: { $0.intersects(r.insetBy(dx: -2, dy: -2)) }) { return nil }
            a.draw(at: r.origin)
            return r
        }
        return nil
    }

    /// The drawing as an image, for thumbnails.
    static func image(project: Project, template: PlanTemplate, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { c in
            UIColor.white.setFill()
            c.fill(CGRect(origin: .zero, size: size))
            draw(site: project.site, house: house(project), others: others(project), template: template,
                 in: CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 8), ctx: c.cgContext)
        }
    }
}
