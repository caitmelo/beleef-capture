import UIKit

/// Top-down drawings of office furniture and columns, in the same line style as the home fixtures.
enum CommercialFixtureDrawing {
    static func draw(_ symbol: String, in r: CGRect, ctx: CGContext, color: UIColor, lineWidth: CGFloat) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineJoin(.round)
        let w = r.width, h = r.height

        func seat(_ cx: CGFloat, _ cy: CGFloat, _ side: CGFloat) {
            let rect = CGRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side)
            ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: side * 0.3).cgPath)
            ctx.strokePath()
        }
        func line(_ a: CGPoint, _ b: CGPoint) {
            ctx.move(to: a)
            ctx.addLine(to: b)
            ctx.strokePath()
        }
        func label(_ s: String) {
            let size = max(4, min(w, h) * 0.32)
            let a = NSAttributedString(string: s, attributes: [.font: UIFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: color])
            let sz = a.size()
            a.draw(at: CGPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2))
        }

        switch symbol {
        case "desk.office":
            // The desk against the back, the chair in front of it.
            let top = CGRect(x: r.minX, y: r.minY, width: w, height: h * 0.62)
            ctx.stroke(top)
            seat(r.midX, r.minY + h * 0.82, min(w * 0.3, h * 0.3))
        case "desk.reception":
            let top = CGRect(x: r.minX, y: r.minY, width: w, height: h * 0.55)
            ctx.stroke(top)
            ctx.stroke(top.insetBy(dx: w * 0.04, dy: h * 0.1))
            seat(r.midX, r.minY + h * 0.8, min(w * 0.2, h * 0.32))
        case "workstation.four", "workstation.six":
            // Two rows of desks back to back, a chair at each.
            let columns = symbol == "workstation.six" ? 3 : 2
            let band = h * 0.24
            let desks = CGRect(x: r.minX, y: r.minY + band, width: w, height: h - 2 * band)
            ctx.stroke(desks)
            line(CGPoint(x: desks.minX, y: desks.midY), CGPoint(x: desks.maxX, y: desks.midY))
            let cw = w / CGFloat(columns)
            for i in 0..<columns {
                let x = r.minX + cw * (CGFloat(i) + 0.5)
                if i > 0 {
                    let split = r.minX + cw * CGFloat(i)
                    line(CGPoint(x: split, y: desks.minY), CGPoint(x: split, y: desks.maxY))
                }
                let side = min(cw * 0.34, band * 0.8)
                seat(x, r.minY + band / 2, side)
                seat(x, r.maxY - band / 2, side)
            }
        case "table.meeting":
            let table = r.insetBy(dx: w * 0.1, dy: h * 0.24)
            ctx.addPath(UIBezierPath(roundedRect: table, cornerRadius: min(table.width, table.height) * 0.25).cgPath)
            ctx.strokePath()
            let n = max(2, Int((w / max(h, 1)) * 2))
            let side = min(table.width / CGFloat(n) * 0.5, h * 0.18)
            for i in 0..<n {
                let x = table.minX + table.width * (CGFloat(i) + 0.5) / CGFloat(n)
                seat(x, r.minY + h * 0.11, side)
                seat(x, r.maxY - h * 0.11, side)
            }
        case "chair.office":
            ctx.strokeEllipse(in: r.insetBy(dx: w * 0.08, dy: h * 0.08))
            line(CGPoint(x: r.minX + w * 0.2, y: r.minY + h * 0.22), CGPoint(x: r.maxX - w * 0.2, y: r.minY + h * 0.22))
        case "column.square":
            // Structure is drawn solid, like a wall.
            ctx.fill(r)
        case "column.round":
            ctx.fillEllipse(in: r)
        case "printer.office":
            ctx.stroke(r)
            label("P")
        case "rack.server":
            ctx.setFillColor(color.withAlphaComponent(0.13).cgColor)
            ctx.fill(r)
            ctx.stroke(r)
            line(CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY))
        default:
            ctx.stroke(r)
        }
    }
}
