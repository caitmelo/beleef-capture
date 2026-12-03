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
        case "stairs.down":
            // The top of a flight, on the upper level: treads, an arrow down the flight and "DN".
            ctx.stroke(r)
            let steps = max(3, Int((h / max(w, 1)) * 4))
            for i in 1..<steps {
                let y = r.minY + h * CGFloat(i) / CGFloat(steps)
                seg(CGPoint(x: r.minX, y: y), CGPoint(x: r.maxX, y: y))
            }
            seg(CGPoint(x: r.midX, y: r.minY + h * 0.08), CGPoint(x: r.midX, y: r.maxY - h * 0.1))
            seg(CGPoint(x: r.midX, y: r.maxY - h * 0.1), CGPoint(x: r.midX - w * 0.12, y: r.maxY - h * 0.1 - w * 0.15))
            seg(CGPoint(x: r.midX, y: r.maxY - h * 0.1), CGPoint(x: r.midX + w * 0.12, y: r.maxY - h * 0.1 - w * 0.15))
            text("DN", in: CGRect(x: r.minX, y: r.minY, width: w, height: min(h * 0.2, w * 0.5)), ctx: ctx, color: color)
        case "stairs":
            text("UP", in: CGRect(x: r.minX, y: r.maxY - min(h * 0.2, w * 0.5), width: w, height: min(h * 0.2, w * 0.5)), ctx: ctx, color: color)
            ctx.stroke(r)
            let treads = max(3, Int((h / max(w, 1)) * 4))
            for i in 1..<treads {
                let y = r.minY + h * CGFloat(i) / CGFloat(treads)
                seg(CGPoint(x: r.minX, y: y), CGPoint(x: r.maxX, y: y))
            }
            // Arrow up the flight.
            seg(CGPoint(x: r.midX, y: r.maxY - h * 0.08), CGPoint(x: r.midX, y: r.minY + h * 0.1))
            seg(CGPoint(x: r.midX, y: r.minY + h * 0.1), CGPoint(x: r.midX - w * 0.12, y: r.minY + h * 0.1 + w * 0.15))
            seg(CGPoint(x: r.midX, y: r.minY + h * 0.1), CGPoint(x: r.midX + w * 0.12, y: r.minY + h * 0.1 + w * 0.15))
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
        case "cabinet.fill", "robe.builtin", "pantry.builtin", "store.builtin", "joinery.builtin":
            // Built-in joinery: a quiet grey box. Its name is printed by the plan renderer, upright.
            ctx.setFillColor(color.withAlphaComponent(0.13).cgColor)
            ctx.fill(r)
            ctx.stroke(r)
        case "car.fill":
            rr(r, w * 0.3)
            rr(CGRect(x: r.minX + w * 0.12, y: r.minY + h * 0.25, width: w * 0.76, height: h * 0.45), w * 0.15)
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
        ctx.move(to: CGPoint(x: x, y: r.maxY - h * 0.1))
        ctx.addLine(to: CGPoint(x: x, y: r.minY + h * 0.1))
        ctx.move(to: CGPoint(x: x - head, y: r.minY + h * 0.1 + head))
        ctx.addLine(to: CGPoint(x: x, y: r.minY + h * 0.1))
        ctx.addLine(to: CGPoint(x: x + head, y: r.minY + h * 0.1 + head))
        ctx.strokePath()
        let words = count == 1 ? "1 STEP" : "\(count) STEPS"
        let size = max(4, min(w * 0.11, h * 0.3))
        let a = NSAttributedString(string: words, attributes: [.font: UIFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: color])
        let sz = a.size()
        // Only when the words fit clear of the arrow; a white pad keeps them off the tread lines.
        if sz.width < w * 0.6, sz.height < h * 0.8 {
            let at = CGPoint(x: r.minX + w * 0.62 - sz.width / 2, y: r.midY - sz.height / 2)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(CGRect(origin: at, size: sz).insetBy(dx: -1.5, dy: -0.5))
            a.draw(at: at)
        }
    }

    private static func text(_ s: String, in r: CGRect, ctx: CGContext, color: UIColor) {
        let size = max(4, min(r.width, r.height) * 0.35)
        let a = NSAttributedString(string: s, attributes: [.font: UIFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: color])
        let sz = a.size()
        a.draw(at: CGPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2))
    }
}
