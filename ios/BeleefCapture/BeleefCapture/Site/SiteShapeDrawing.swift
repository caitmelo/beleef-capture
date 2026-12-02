import UIKit

/// How the yard's shapes are drawn on the site plan, in the plan's own look: a pool with its coping,
/// pavers as a grid, a deck as boards, a fence as a line with posts.
extension SiteRenderer {
    static func extraFill(_ kind: SiteFeatureKind, mono: Bool) -> UIColor {
        if mono {
            switch kind {
            case .pond, .spa: return UIColor(white: 0.6, alpha: 1)
            case .pavers, .concrete, .path: return UIColor(white: 0.9, alpha: 1)
            case .gravel: return UIColor(white: 0.84, alpha: 1)
            case .hedge: return UIColor(white: 0.66, alpha: 1)
            case .cabana, .pergola, .building, .tank, .clothesline: return .white
            default: return UIColor(white: 0.86, alpha: 1)
            }
        }
        switch kind {
        case .pond: return UIColor(red: 0.52, green: 0.74, blue: 0.80, alpha: 1)
        case .spa: return UIColor(red: 0.70, green: 0.88, blue: 0.95, alpha: 1)
        case .pavers: return UIColor(red: 0.87, green: 0.85, blue: 0.81, alpha: 1)
        case .concrete: return UIColor(white: 0.84, alpha: 1)
        case .gravel: return UIColor(red: 0.84, green: 0.81, blue: 0.75, alpha: 1)
        case .path: return UIColor(red: 0.88, green: 0.86, blue: 0.82, alpha: 1)
        case .hedge: return UIColor(red: 0.30, green: 0.58, blue: 0.30, alpha: 1)
        case .cabana, .building, .tank: return UIColor(white: 0.97, alpha: 1)
        case .pergola, .clothesline: return UIColor(white: 1, alpha: 0.35)
        default: return UIColor(white: 0.9, alpha: 1)
        }
    }

    static func extraRank(_ kind: SiteFeatureKind) -> Int {
        switch kind {
        case .gravel, .concrete, .pavers, .path: return 2
        case .hedge: return 4
        case .pond, .spa: return 6
        case .cabana, .pergola, .building, .tank, .clothesline: return 6
        case .fence, .retainingWall: return 8
        default: return 3
        }
    }

    /// Shapes with a look of their own. The plain kinds with no edge band keep the simple fill.
    static func drawsItself(_ f: SiteFeature) -> Bool {
        if f.isLine || (f.border ?? 0) > 0 { return true }
        switch f.kind {
        case .lawn, .garden, .tree, .driveway, .paving, .pool, .shed, .other: return false
        default: return true
        }
    }

    static func drawShape(_ f: SiteFeature, vp: PlanViewport, pal: Palette, ctx: CGContext) {
        let mono = pal.isMono
        if f.isLine || f.kind == .fence || f.kind == .retainingWall {
            drawLine(f, vp: vp, pal: pal, ctx: ctx)
            return
        }
        guard f.polygon.count >= 3 else { return }
        let outer = PlanRenderer.polygonPath(f.polygon, vp)
        let fill = pal.fill(f.kind)
        let line: UIColor = mono ? UIColor(white: 0.3, alpha: 1) : UIColor(white: 0.45, alpha: 1)

        // An edge band first (coping, edging), then the inside over it.
        var inner = outer
        if let band = f.border, band > 0 {
            let edge: UIColor
            switch f.kind {
            case .pool, .spa, .pond: edge = mono ? .white : UIColor(red: 0.93, green: 0.91, blue: 0.86, alpha: 1)
            case .garden, .hedge: edge = mono ? UIColor(white: 0.5, alpha: 1) : UIColor(red: 0.55, green: 0.47, blue: 0.38, alpha: 1)
            default: edge = mono ? .white : UIColor(white: 0.95, alpha: 1)
            }
            ctx.addPath(outer)
            ctx.setFillColor(edge.cgColor)
            ctx.fillPath()
            ctx.addPath(outer)
            ctx.setStrokeColor(line.cgColor)
            ctx.setLineWidth(0.6)
            ctx.strokePath()
            inner = PlanRenderer.polygonPath(f.inset(by: band), vp)
        }
        ctx.addPath(inner)
        ctx.setFillColor(fill.cgColor)
        ctx.fillPath()

        // What is inside the outline.
        ctx.saveGState()
        ctx.addPath(inner)
        ctx.clip()
        let box = inner.boundingBoxOfPath
        let soft = (mono ? UIColor(white: 0.55, alpha: 1) : UIColor(white: 0.62, alpha: 1)).cgColor
        ctx.setStrokeColor(soft)
        ctx.setLineWidth(0.4)
        switch f.kind {
        case .pavers:
            grid(in: box, step: max(4, 0.5 * vp.scale), ctx: ctx)
        case .concrete:
            grid(in: box, step: max(10, 2.5 * vp.scale), ctx: ctx)
        case .deck:
            boards(in: box, step: max(3, 0.14 * vp.scale), angle: CGFloat(f.turn ?? 0), ctx: ctx)
        case .gravel:
            dots(in: box, step: max(4, 0.35 * vp.scale), color: soft, ctx: ctx)
        case .pergola:
            boards(in: box, step: max(5, 0.45 * vp.scale), angle: CGFloat(f.turn ?? 0), ctx: ctx)
        case .spa:
            let r = min(box.width, box.height) * 0.3
            ctx.strokeEllipse(in: CGRect(x: box.midX - r, y: box.midY - r, width: 2 * r, height: 2 * r))
        case .clothesline:
            ctx.move(to: CGPoint(x: box.minX, y: box.midY)); ctx.addLine(to: CGPoint(x: box.maxX, y: box.midY))
            ctx.move(to: CGPoint(x: box.midX, y: box.minY)); ctx.addLine(to: CGPoint(x: box.midX, y: box.maxY))
            ctx.strokePath()
        default:
            break
        }
        ctx.restoreGState()

        // The outline itself.
        ctx.addPath(inner)
        switch f.kind {
        case .pool, .spa, .pond:
            ctx.setStrokeColor(pal.poolLine.cgColor)
            ctx.setLineWidth(1.2)
        case .cabana, .building, .tank, .shed:
            ctx.setStrokeColor(pal.lotLine.cgColor)
            ctx.setLineWidth(1.4)
        case .pergola, .clothesline:
            ctx.setStrokeColor(line.cgColor)
            ctx.setLineWidth(0.8)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
        case .garden, .hedge:
            ctx.setStrokeColor((mono ? UIColor(white: 0.35, alpha: 1) : UIColor(red: 0.30, green: 0.52, blue: 0.27, alpha: 1)).cgColor)
            ctx.setLineWidth(0.8)
        default:
            ctx.setStrokeColor(line.cgColor)
            ctx.setLineWidth(0.5)
        }
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
    }

    /// A fence is a thin line with posts; a retaining wall or hedge drawn as a line is a band.
    static func drawLine(_ f: SiteFeature, vp: PlanViewport, pal: Palette, ctx: CGContext) {
        guard f.polygon.count >= 2 else { return }
        let pts = f.polygon.map { vp.screen($0) }
        let path = CGMutablePath()
        path.addLines(between: pts)
        ctx.addPath(path)
        ctx.setLineCap(.butt)
        ctx.setLineJoin(.miter)
        switch f.kind {
        case .retainingWall:
            ctx.setStrokeColor(UIColor(white: pal.isMono ? 0.25 : 0.45, alpha: 1).cgColor)
            ctx.setLineWidth(max(2, 0.2 * vp.scale))
            ctx.strokePath()
        case .hedge:
            ctx.setStrokeColor(pal.fill(.hedge).cgColor)
            ctx.setLineWidth(max(3, 0.6 * vp.scale))
            ctx.setLineCap(.round)
            ctx.strokePath()
        case .path:
            ctx.setStrokeColor(pal.fill(.path).cgColor)
            ctx.setLineWidth(max(3, 0.9 * vp.scale))
            ctx.strokePath()
        default:
            ctx.setStrokeColor(pal.ink.cgColor)
            ctx.setLineWidth(0.9)
            ctx.strokePath()
            // Posts about every 2.4 m, never closer than 7 points on the page.
            let gap = max(7, 2.4 * vp.scale)
            ctx.setFillColor(pal.ink.cgColor)
            for i in 1..<pts.count {
                let a = pts[i - 1], b = pts[i]
                let len = hypot(b.x - a.x, b.y - a.y)
                guard len > 1 else { continue }
                let n = max(1, Int(len / gap))
                for k in 0...n {
                    let t = CGFloat(k) / CGFloat(n)
                    let c = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                    ctx.fill(CGRect(x: c.x - 1.2, y: c.y - 1.2, width: 2.4, height: 2.4))
                }
            }
        }
        ctx.setLineCap(.butt)
    }

    private static func grid(in box: CGRect, step: CGFloat, ctx: CGContext) {
        var x = box.minX
        while x <= box.maxX { ctx.move(to: CGPoint(x: x, y: box.minY)); ctx.addLine(to: CGPoint(x: x, y: box.maxY)); x += step }
        var y = box.minY
        while y <= box.maxY { ctx.move(to: CGPoint(x: box.minX, y: y)); ctx.addLine(to: CGPoint(x: box.maxX, y: y)); y += step }
        ctx.strokePath()
    }

    private static func boards(in box: CGRect, step: CGFloat, angle: CGFloat, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: box.midX, y: box.midY)
        ctx.rotate(by: angle)
        let reach = hypot(box.width, box.height)
        var y = -reach
        while y <= reach { ctx.move(to: CGPoint(x: -reach, y: y)); ctx.addLine(to: CGPoint(x: reach, y: y)); y += step }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func dots(in box: CGRect, step: CGFloat, color: CGColor, ctx: CGContext) {
        ctx.setFillColor(color)
        var row = 0
        var y = box.minY
        while y <= box.maxY {
            var x = box.minX + (row % 2 == 0 ? 0 : step / 2)
            while x <= box.maxX { ctx.fill(CGRect(x: x, y: y, width: 0.9, height: 0.9)); x += step }
            y += step * 0.8
            row += 1
        }
    }

    /// A small "?" on things found by reading the walk that nobody has looked at yet. Editing screens only.
    static func drawCheckMarks(site: SitePlan, vp: PlanViewport, ctx: CGContext) {
        for f in site.features where f.check == true {
            let c = vp.screen(f.middle)
            let r = CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16)
            ctx.setFillColor(UIColor(red: 0.78, green: 0.16, blue: 0.16, alpha: 1).cgColor)
            ctx.fillEllipse(in: r)
            let a = NSAttributedString(string: "?", attributes: [.font: UIFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: UIColor.white])
            let s = a.size()
            UIGraphicsPushContext(ctx)
            a.draw(at: CGPoint(x: c.x - s.width / 2, y: c.y - s.height / 2))
            UIGraphicsPopContext()
        }
    }
}
