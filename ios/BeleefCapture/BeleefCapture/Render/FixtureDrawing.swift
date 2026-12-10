import UIKit

/// Top-down line drawings of fixtures, as on a listing floor plan.
/// The rectangle's top edge is the back of the fixture (against the wall).
enum FixtureDrawing {
    static func draw(_ symbol: String, in r: CGRect, ctx: CGContext, color: UIColor, lineWidth: CGFloat) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        let w = r.width, h = r.height

        func rr(_ rect: CGRect, _ radius: CGFloat) {
            ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: radius).cgPath)
            ctx.strokePath()
        }
        func oval(_ rect: CGRect) {
            ctx.strokeEllipse(in: rect)
        }
        func seg(_ a: CGPoint, _ b: CGPoint) {
            ctx.move(to: a)
            ctx.addLine(to: b)
            ctx.strokePath()
        }

        switch symbol {
        case "toilet.fill":
            rr(CGRect(x: r.minX, y: r.minY, width: w, height: h * 0.28), w * 0.08)
            oval(CGRect(x: r.minX + w * 0.08, y: r.minY + h * 0.3, width: w * 0.84, height: h * 0.68))
        case "bathtub.fill":
            ctx.stroke(r)
            rr(r.insetBy(dx: w * 0.06, dy: h * 0.12), min(w, h) * 0.3)
            oval(CGRect(x: r.minX + w * 0.1, y: r.midY - h * 0.06, width: h * 0.12, height: h * 0.12))
        case "shower.fill":
            ctx.stroke(r)
            seg(CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY))
            seg(CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY))
            oval(CGRect(x: r.midX - w * 0.06, y: r.midY - w * 0.06, width: w * 0.12, height: w * 0.12))
        case "sink.fill":
            ctx.stroke(r)
            oval(r.insetBy(dx: w * 0.15, dy: h * 0.2))
            oval(CGRect(x: r.midX - w * 0.04, y: r.minY + h * 0.08, width: w * 0.08, height: w * 0.08))
        case "stove.fill":
            ctx.stroke(r)
            let d = min(w, h) * 0.3
            for (fx, fy) in [(0.28, 0.28), (0.72, 0.28), (0.28, 0.72), (0.72, 0.72)] {
                oval(CGRect(x: r.minX + w * fx - d / 2, y: r.minY + h * fy - d / 2, width: d, height: d))
            }
        case "oven.fill":
            ctx.stroke(r)
            rr(r.insetBy(dx: w * 0.15, dy: h * 0.2), 2)
        case "refrigerator.fill":
            ctx.stroke(r)
            seg(CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.midX, y: r.maxY))
            text("F", in: r, ctx: ctx, color: color)
        case "dishwasher.fill":
            ctx.stroke(r)
            text("DW", in: r, ctx: ctx, color: color)
        case "washer.fill", "dryer.fill":
            ctx.stroke(r)
            oval(r.insetBy(dx: w * 0.18, dy: h * 0.18))
            text(symbol == "washer.fill" ? "W" : "D", in: r, ctx: ctx, color: color)
        case "fireplace.fill":
            // A solid back against the wall, the hearth in front, and "FP".
            ctx.fill(CGRect(x: r.minX, y: r.minY, width: w, height: h * 0.4))
            ctx.stroke(r)
            text("FP", in: CGRect(x: r.minX, y: r.minY + h * 0.4, width: w, height: h * 0.6), ctx: ctx, color: color)
        case "steps.level":
            drawSteps(in: r, ctx: ctx, color: color, lineWidth: lineWidth, treads: max(1, min(8, Int((h / max(w, 1)) * 4 + 0.5))))
        case "garden.zen", "garden.indoor":
            // A bed of pebbles (or planting): an outline, a scatter of small stones, and its name.
            rr(r, min(w, h) * 0.08)
            let stone = max(1.5, min(w, h) * 0.07)
            let cols = max(3, Int(w / (stone * 3))), rows = max(2, Int(h / (stone * 3)))
            for iy in 0..<rows {
                for ix in 0..<cols {
                    let jitter = CGFloat((ix * 7 + iy * 13) % 5) / 5 - 0.4
                    let x = r.minX + w * (CGFloat(ix) + 0.5 + jitter * 0.5) / CGFloat(cols)
                    let y = r.minY + h * (CGFloat(iy) + 0.5 - jitter * 0.4) / CGFloat(rows)
                    if symbol == "garden.zen" {
                        oval(CGRect(x: x - stone / 2, y: y - stone / 3, width: stone, height: stone * 0.66))
                    } else {
                        seg(CGPoint(x: x - stone / 2, y: y), CGPoint(x: x + stone / 2, y: y))
                        seg(CGPoint(x: x, y: y - stone / 2), CGPoint(x: x, y: y + stone / 2))
                    }
                }
            }
        case "wine.wall":
            ctx.stroke(r)
            let n = max(3, Int(w / max(h, 1)))
            for i in 1..<n {
                let x = r.minX + w * CGFloat(i) / CGFloat(n)
                seg(CGPoint(x: x, y: r.minY), CGPoint(x: x, y: r.maxY))
            }
        case "water.feature":
            rr(r, min(w, h) * 0.2)
            for f in [0.35, 0.55, 0.75] {
                let y = r.minY + h * CGFloat(f)
                ctx.move(to: CGPoint(x: r.minX + w * 0.15, y: y))
                ctx.addCurve(to: CGPoint(x: r.maxX - w * 0.15, y: y),
                             control1: CGPoint(x: r.minX + w * 0.38, y: y - h * 0.1),
                             control2: CGPoint(x: r.minX + w * 0.62, y: y + h * 0.1))
                ctx.strokePath()
            }
        case "vanity.double":
            // A vanity top with two basins, each with its tap dot, as on listing plans.
            ctx.stroke(r)
            for fx in [0.27, 0.73] {
                let bw = w * 0.34, bh = h * 0.56
                let cx = r.minX + w * CGFloat(fx)
                oval(CGRect(x: cx - bw / 2, y: r.minY + h * 0.3, width: bw, height: bh))
                let dot = min(w, h) * 0.07
                ctx.fillEllipse(in: CGRect(x: cx - dot / 2, y: r.minY + h * 0.12, width: dot, height: dot))
            }
        case "sink.kitchen":
            // A double-bowl kitchen sink set in the bench.
            ctx.stroke(r)
            let bowlW = w * 0.4, bowlH = h * 0.62
            rr(CGRect(x: r.minX + w * 0.07, y: r.minY + h * 0.26, width: bowlW, height: bowlH), min(w, h) * 0.08)
            rr(CGRect(x: r.maxX - w * 0.07 - bowlW, y: r.minY + h * 0.26, width: bowlW, height: bowlH), min(w, h) * 0.08)
            let tap = min(w, h) * 0.09
            ctx.fillEllipse(in: CGRect(x: r.midX - tap / 2, y: r.minY + h * 0.08, width: tap, height: tap))
        case "bench.island":
            // An island bench: a plain outline, free of the walls.
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(r)
            ctx.stroke(r)
        case "bench.builtin":
            ctx.setFillColor(color.withAlphaComponent(0.13).cgColor)
            ctx.fill(r)
            ctx.stroke(r)
            seg(CGPoint(x: r.minX, y: r.minY + h * 0.3), CGPoint(x: r.maxX, y: r.minY + h * 0.3))
        case "bar.builtin":
            ctx.setFillColor(color.withAlphaComponent(0.13).cgColor)
            ctx.fill(r)
            ctx.stroke(r)
            text("BAR", in: r, ctx: ctx, color: color)
        case "screen.glass":
            // A shower screen: a fine double line where the glass stands, with a stop at each end. Never a wall.
            let gap = max(lineWidth, min(h * 0.5, w * 0.02))
            seg(CGPoint(x: r.minX, y: r.midY - gap / 2), CGPoint(x: r.maxX, y: r.midY - gap / 2))
            seg(CGPoint(x: r.minX, y: r.midY + gap / 2), CGPoint(x: r.maxX, y: r.midY + gap / 2))
            seg(CGPoint(x: r.minX, y: r.midY - gap), CGPoint(x: r.minX, y: r.midY + gap))
            seg(CGPoint(x: r.maxX, y: r.midY - gap), CGPoint(x: r.maxX, y: r.midY + gap))
        case "skylight":
            // A window in the roof: a dashed outline with its name.
            ctx.saveGState()
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.stroke(r)
            ctx.restoreGState()
            text("SKYLIGHT", in: CGRect(x: r.minX, y: r.midY - min(w, h) * 0.25, width: w, height: min(w, h) * 0.5), ctx: ctx, color: color)
        case "stairs.spiral":
            // A spiral stair: a circle of wedge-shaped treads round a centre post.
            let radius = min(w, h) / 2
            let centre = CGPoint(x: r.midX, y: r.midY)
            ctx.strokeEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
            let post = radius * 0.18
            ctx.strokeEllipse(in: CGRect(x: centre.x - post, y: centre.y - post, width: post * 2, height: post * 2))
            for i in 0..<12 {
                let a = CGFloat(i) * CGFloat.pi / 6
                seg(CGPoint(x: centre.x + cos(a) * post, y: centre.y + sin(a) * post),
                    CGPoint(x: centre.x + cos(a) * radius, y: centre.y + sin(a) * radius))
            }
        case "lift":
            // A lift car: a box with a cross through it, and its name.
            ctx.stroke(r)
            seg(CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY))
            seg(CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY))
            text("LIFT", in: CGRect(x: r.minX, y: r.midY - min(w, h) * 0.2, width: w, height: min(w, h) * 0.4), ctx: ctx, color: color)
        case "landing.stair":
            // The landing where a flight turns: a plain square with its name.
            ctx.stroke(r)
            text("LANDING", in: CGRect(x: r.minX, y: r.midY - min(w, h) * 0.15, width: w, height: min(w, h) * 0.3), ctx: ctx, color: color)
        case "stairs.turn":
            // Where a flight turns: winder treads fanning from the inner corner, and the red arrow carried on
            // round the corner. Entered from the bottom edge, left through the right edge (mirrored by the
            // renderer for a flight that turns left).
            ctx.stroke(r)
            let pivot = CGPoint(x: r.maxX, y: r.maxY)
            for p in [CGPoint(x: r.minX, y: r.maxY - h * 0.45), CGPoint(x: r.minX, y: r.minY),
                      CGPoint(x: r.maxX - w * 0.45, y: r.minY)] {
                seg(pivot, p)
            }
            ctx.setStrokeColor(PlanStyle.arrowRed.cgColor)
            let bend = CGPoint(x: r.midX - w * 0.1, y: r.midY - h * 0.1)
            let tip = CGPoint(x: r.maxX - w * 0.06, y: bend.y)
            seg(CGPoint(x: bend.x, y: r.maxY), bend)
            seg(bend, tip)
            let head = min(w, h) * 0.13
            seg(tip, CGPoint(x: tip.x - head, y: tip.y - head * 0.8))
            seg(tip, CGPoint(x: tip.x - head, y: tip.y + head * 0.8))
            ctx.setStrokeColor(color.cgColor)
        case "stairs.down":
            // The top of a flight, on the upper level: treads, an arrow down the flight and "DN".
            ctx.stroke(r)
            let steps = max(3, Int((h / max(w, 1)) * 4))
            for i in 1..<steps {
                let y = r.minY + h * CGFloat(i) / CGFloat(steps)
                seg(CGPoint(x: r.minX, y: y), CGPoint(x: r.maxX, y: y))
            }
            // The direction arrow is red, as on listing plans.
            ctx.setStrokeColor(PlanStyle.arrowRed.cgColor)
            seg(CGPoint(x: r.midX, y: r.minY + h * 0.08), CGPoint(x: r.midX, y: r.maxY - h * 0.1))
            seg(CGPoint(x: r.midX, y: r.maxY - h * 0.1), CGPoint(x: r.midX - w * 0.12, y: r.maxY - h * 0.1 - w * 0.15))
            seg(CGPoint(x: r.midX, y: r.maxY - h * 0.1), CGPoint(x: r.midX + w * 0.12, y: r.maxY - h * 0.1 - w * 0.15))
            ctx.setStrokeColor(color.cgColor)
            text("DN", in: CGRect(x: r.minX, y: r.minY, width: w, height: min(h * 0.2, w * 0.5)), ctx: ctx, color: color)
        case "stairs":
            text("UP", in: CGRect(x: r.minX, y: r.maxY - min(h * 0.2, w * 0.5), width: w, height: min(h * 0.2, w * 0.5)), ctx: ctx, color: color)
            ctx.stroke(r)
            let treads = max(3, Int((h / max(w, 1)) * 4))
            for i in 1..<treads {
                let y = r.minY + h * CGFloat(i) / CGFloat(treads)
                seg(CGPoint(x: r.minX, y: y), CGPoint(x: r.maxX, y: y))
            }
            // Arrow up the flight, in red.
            ctx.setStrokeColor(PlanStyle.arrowRed.cgColor)
            seg(CGPoint(x: r.midX, y: r.maxY - h * 0.08), CGPoint(x: r.midX, y: r.minY + h * 0.1))
            seg(CGPoint(x: r.midX, y: r.minY + h * 0.1), CGPoint(x: r.midX - w * 0.12, y: r.minY + h * 0.1 + w * 0.15))
            seg(CGPoint(x: r.midX, y: r.minY + h * 0.1), CGPoint(x: r.midX + w * 0.12, y: r.minY + h * 0.1 + w * 0.15))
            ctx.setStrokeColor(color.cgColor)
        case "bed.double.fill":
            ctx.stroke(r)
            let pw = w * 0.4, ph = h * 0.13
            rr(CGRect(x: r.minX + w * 0.06, y: r.minY + h * 0.05, width: pw, height: ph), ph * 0.3)
            rr(CGRect(x: r.maxX - w * 0.06 - pw, y: r.minY + h * 0.05, width: pw, height: ph), ph * 0.3)
            seg(CGPoint(x: r.minX, y: r.minY + h * 0.3), CGPoint(x: r.maxX, y: r.minY + h * 0.3))
        case "sofa.fill":
            let back = h * 0.28, arm = w * 0.1
            ctx.stroke(r)
            seg(CGPoint(x: r.minX + arm, y: r.minY + back), CGPoint(x: r.maxX - arm, y: r.minY + back))
            seg(CGPoint(x: r.minX + arm, y: r.minY + back), CGPoint(x: r.minX + arm, y: r.maxY))
            seg(CGPoint(x: r.maxX - arm, y: r.minY + back), CGPoint(x: r.maxX - arm, y: r.maxY))
        case "table.furniture.fill":
            let t = r.insetBy(dx: w * 0.12, dy: h * 0.2)
            ctx.stroke(t)
            let cw = min(w, h) * 0.18
            for fx in [0.3, 0.7] {
                ctx.stroke(CGRect(x: r.minX + w * fx - cw / 2, y: r.minY, width: cw, height: h * 0.16))
                ctx.stroke(CGRect(x: r.minX + w * fx - cw / 2, y: r.maxY - h * 0.16, width: cw, height: h * 0.16))
            }
        case "chair.fill":
            rr(r, w * 0.15)
            seg(CGPoint(x: r.minX, y: r.minY + h * 0.25), CGPoint(x: r.maxX, y: r.minY + h * 0.25))
        case "tv.fill":
            ctx.fill(CGRect(x: r.minX, y: r.minY, width: w, height: h * 0.4))
        case "cabinet.fill", "robe.builtin", "pantry.builtin", "linen.builtin", "store.builtin", "joinery.builtin":
            // Built-in joinery: a quiet grey box. Its name is printed by the plan renderer, upright.
            ctx.setFillColor(color.withAlphaComponent(0.13).cgColor)
            ctx.fill(r)
            ctx.stroke(r)
        case "car.fill":
            drawCar(in: r, ctx: ctx, color: color)
        case "tree.fill":
            ctx.setFillColor(UIColor(red: 0.36, green: 0.62, blue: 0.33, alpha: 0.55).cgColor)
            ctx.fillEllipse(in: r)
            oval(r)
        case _ where CommercialFixtures.symbols.contains(symbol):
            CommercialFixtureDrawing.draw(symbol, in: r, ctx: ctx, color: color, lineWidth: lineWidth)
        default:
            // Anything else: the SF Symbol itself.
            if let image = UIImage(systemName: symbol)?.withTintColor(color, renderingMode: .alwaysOriginal) {
                let side = min(w, h)
                image.draw(in: CGRect(x: r.midX - side / 2, y: r.midY - side / 2, width: side, height: side))
            } else {
                ctx.stroke(r)
            }
        }
    }

    /// A short run of steps inside a level: tread lines across, an arrow pointing down the steps
    /// (towards the top edge), and how many when there is room for the words.
    static func drawSteps(in r: CGRect, ctx: CGContext, color: UIColor, lineWidth: CGFloat, treads: Int) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(lineWidth)
        let w = r.width, h = r.height
        let count = max(1, treads)
        ctx.stroke(r)
        if count > 1 {
            for i in 1..<count {
                let y = r.minY + h * CGFloat(i) / CGFloat(count)
                ctx.move(to: CGPoint(x: r.minX, y: y))
                ctx.addLine(to: CGPoint(x: r.maxX, y: y))
                ctx.strokePath()
            }
        }
        // The arrow runs down the steps, which is towards the top edge of the symbol.
        let x = r.minX + w * 0.2, head = min(w * 0.08, h * 0.2)
        ctx.setStrokeColor(PlanStyle.arrowRed.cgColor)
        ctx.move(to: CGPoint(x: x, y: r.maxY - h * 0.1))
        ctx.addLine(to: CGPoint(x: x, y: r.minY + h * 0.1))
        ctx.move(to: CGPoint(x: x - head, y: r.minY + h * 0.1 + head))
        ctx.addLine(to: CGPoint(x: x, y: r.minY + h * 0.1))
        ctx.addLine(to: CGPoint(x: x + head, y: r.minY + h * 0.1 + head))
        ctx.strokePath()
        let words = count == 1 ? "1 STEP" : "\(count) STEPS"
        let size = max(4, min(w * 0.11, h * 0.3))
        let a = NSAttributedString(string: words, attributes: [.font: PlanStyle.planFont(size), .foregroundColor: color])
        let sz = a.size()
        // Only when the words fit clear of the arrow; a white pad keeps them off the tread lines.
        if sz.width < w * 0.6, sz.height < h * 0.8 {
            let at = CGPoint(x: r.minX + w * 0.62 - sz.width / 2, y: r.midY - sz.height / 2)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(CGRect(origin: at, size: sz).insetBy(dx: -1.5, dy: -0.5))
            a.draw(at: at)
        }
    }

    /// A car seen from above, nose towards the top edge: body, bonnet line, windscreen, roof,
    /// rear window, mirrors and a hint of each wheel.
    static func drawCar(in r: CGRect, ctx: CGContext, color: UIColor) {
        let w = r.width, h = r.height
        func pt(_ fx: CGFloat, _ fy: CGFloat) -> CGPoint { CGPoint(x: r.minX + w * fx, y: r.minY + h * fy) }
        // Wheels first, peeping out from under the body.
        ctx.setFillColor(color.withAlphaComponent(0.55).cgColor)
        for (fx, fy) in [(0.0, 0.17), (0.93, 0.17), (0.0, 0.70), (0.93, 0.70)] as [(CGFloat, CGFloat)] {
            ctx.fill(CGRect(x: r.minX + w * fx, y: r.minY + h * fy, width: w * 0.07, height: h * 0.13))
        }
        let body = UIBezierPath()
        body.move(to: pt(0.22, 0.0))
        body.addCurve(to: pt(0.78, 0.0), controlPoint1: pt(0.36, -0.025), controlPoint2: pt(0.64, -0.025))
        body.addCurve(to: pt(0.95, 0.14), controlPoint1: pt(0.90, 0.01), controlPoint2: pt(0.95, 0.06))
        body.addLine(to: pt(0.96, 0.84))
        body.addCurve(to: pt(0.80, 1.0), controlPoint1: pt(0.96, 0.94), controlPoint2: pt(0.90, 0.99))
        body.addCurve(to: pt(0.20, 1.0), controlPoint1: pt(0.62, 1.02), controlPoint2: pt(0.38, 1.02))
        body.addCurve(to: pt(0.04, 0.84), controlPoint1: pt(0.10, 0.99), controlPoint2: pt(0.04, 0.94))
        body.addLine(to: pt(0.05, 0.14))
        body.addCurve(to: pt(0.22, 0.0), controlPoint1: pt(0.05, 0.06), controlPoint2: pt(0.10, 0.01))
        body.close()
        ctx.addPath(body.cgPath)
        ctx.setFillColor(UIColor(white: 0.93, alpha: 1).cgColor)
        ctx.fillPath()
        ctx.addPath(body.cgPath)
        ctx.strokePath()
        // Windscreen and rear window, shaded like glass.
        func glass(_ pts: [CGPoint]) {
            let p = UIBezierPath()
            p.move(to: pts[0])
            for q in pts.dropFirst() { p.addLine(to: q) }
            p.close()
            ctx.addPath(p.cgPath)
            ctx.setFillColor(UIColor(white: 0.45, alpha: 1).cgColor)
            ctx.fillPath()
            ctx.addPath(p.cgPath)
            ctx.strokePath()
        }
        glass([pt(0.16, 0.30), pt(0.84, 0.30), pt(0.76, 0.43), pt(0.24, 0.43)])
        glass([pt(0.26, 0.74), pt(0.74, 0.74), pt(0.82, 0.84), pt(0.18, 0.84)])
        // Roof and bonnet lines.
        ctx.addPath(UIBezierPath(roundedRect: CGRect(x: r.minX + w * 0.24, y: r.minY + h * 0.43, width: w * 0.52, height: h * 0.31),
                                 cornerRadius: w * 0.06).cgPath)
        ctx.strokePath()
        ctx.move(to: pt(0.30, 0.05)); ctx.addLine(to: pt(0.22, 0.28))
        ctx.move(to: pt(0.70, 0.05)); ctx.addLine(to: pt(0.78, 0.28))
        // Mirrors.
        ctx.move(to: pt(0.05, 0.31)); ctx.addLine(to: pt(-0.03, 0.335))
        ctx.move(to: pt(0.95, 0.31)); ctx.addLine(to: pt(1.03, 0.335))
        ctx.strokePath()
    }

    private static func text(_ s: String, in r: CGRect, ctx: CGContext, color: UIColor) {
        let size = max(4, min(r.width, r.height) * 0.35)
        let a = NSAttributedString(string: s, attributes: [.font: PlanStyle.planFont(size), .foregroundColor: color])
        let sz = a.size()
        a.draw(at: CGPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2))
    }
}
