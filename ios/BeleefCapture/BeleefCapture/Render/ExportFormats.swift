import UIKit

/// How big a shared PNG or JPEG is.
enum ExportImageSize: String, CaseIterable, Identifiable {
    case web, a3, a4

    var id: String { rawValue }

    var title: String {
        switch self {
        case .web: return "Web"
        case .a3: return "A3 print"
        case .a4: return "A4 print"
        }
    }

    var detail: String {
        switch self {
        case .web: return "2000 px wide, for listings and email."
        case .a3: return "300 dpi at A3."
        case .a4: return "300 dpi at A4."
        }
    }

    /// Pixels along the sheet's long side.
    var longSidePixels: CGFloat {
        switch self {
        case .web: return 2000
        case .a3: return 4961   // 420 mm at 300 dpi
        case .a4: return 3508   // 297 mm at 300 dpi
        }
    }

    /// The drawing scale that gives that many pixels for this page.
    func scale(for page: CGSize) -> CGFloat {
        longSidePixels / max(page.width, page.height, 1)
    }
}

/// The sheet as an SVG, for people who want to restyle it in a drawing program. Walls, room names and
/// sizes, level names, the address and the size lines only: doors, fixtures, the site plan, the north
/// symbol and the logo are not in it.
enum SheetSVG {
    static func svg(_ raw: SheetRenderer.Input) -> String {
        let input = SheetRenderer.settle(raw)
        let p = input.project
        let pageSize = SheetRenderer.page(p)
        let W = pageSize.width, H = pageSize.height
        let m: CGFloat = 48
        let B = H - SheetRenderer.disclaimerHeight(p)
        let mono = input.template == .mono
        let accent = UIColor(hex: p.accentHex) ?? UIColor.black
        let style = PlanStyle.make(mono ? .mono : .colour, accent: accent, overrides: p.brandTemplate(for: mono ? .mono : .colour))
        let ink = "#1F1F1F"

        var out: [String] = []
        out.append("<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
        out.append("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(n(W))\" height=\"\(n(H))\" viewBox=\"0 0 \(n(W)) \(n(H))\" font-family=\"Helvetica, Arial, sans-serif\">")
        out.append("<rect width=\"\(n(W))\" height=\"\(n(H))\" fill=\"#FFFFFF\"/>")

        // Address.
        if mono {
            let address = [p.addressLine1, p.addressLine2].filter { !$0.isEmpty }.joined(separator: ", ")
            if !address.isEmpty { out.append(text(address, x: m, y: B - 24, size: 21, weight: "400", fill: ink, anchor: "start")) }
        } else {
            let line1 = p.addressLine1.isEmpty ? "Floor plan" : p.addressLine1
            out.append(text(line1, x: m, y: 63, size: 24, weight: "400", fill: ink, anchor: "start"))
            if !p.addressLine2.isEmpty {
                out.append(text(p.addressLine2, x: m, y: 92, size: 24, weight: "700", fill: accent.hexString, anchor: "start"))
            }
        }

        // Levels, side by side at one scale, as on the sheet.
        let top: CGFloat = mono ? 56 : 160
        let rect = CGRect(x: m, y: top, width: W - 2 * m, height: B - top - SheetRenderer.footerHeight(p))
        var boxes: [(floor: Floor, lo: Point2, hi: Point2)] = []
        for floor in p.floors where !floor.walls.isEmpty || !floor.rooms.isEmpty {
            if let b = floor.bounds { boxes.append((floor: floor, lo: b.min, hi: b.max)) }
        }
        if !boxes.isEmpty {
            let gap: CGFloat = 50, caption: CGFloat = 34
            var totalW = 0.0, maxH = 1.0
            for box in boxes {
                totalW += box.hi.x - box.lo.x + 1.0
                maxH = max(maxH, box.hi.y - box.lo.y)
            }
            let count = CGFloat(boxes.count)
            let scale = max(1, min((rect.width - gap * (count - 1)) / CGFloat(totalW), (rect.height - caption) / CGFloat(maxH + 0.6)))
            let usedW = CGFloat(totalW) * scale + gap * (count - 1)
            var x = rect.minX + (rect.width - usedW) / 2
            for box in boxes {
                let floor = box.floor
                let w = CGFloat(box.hi.x - box.lo.x + 1) * scale
                let h = CGFloat(box.hi.y - box.lo.y) * scale
                let y = rect.minY + (rect.height - caption - h) / 2
                let vp = PlanViewport(scale: scale, offset: CGPoint(x: x + 0.5 * scale - CGFloat(box.lo.x) * scale,
                                                                    y: y - CGFloat(box.lo.y) * scale))
                out.append("<g>")
                for wall in floor.walls where !wall.isDivider {
                    guard case let (a, b)? = floor.ends(of: wall) else { continue }
                    let s = vp.screen(a), e = vp.screen(b)
                    let width = max(1, CGFloat(wall.thickness) * scale)
                    out.append("<line x1=\"\(n(s.x))\" y1=\"\(n(s.y))\" x2=\"\(n(e.x))\" y2=\"\(n(e.y))\" stroke=\"\(style.wall.hexString)\" stroke-width=\"\(n(width))\" stroke-linecap=\"square\"/>")
                }
                // Room names and sizes exactly where the sheet puts them.
                var options = PlanDrawOptions.forProject(p)
                options.showFixtures = false
                options.showFurniture = false
                options.typeScale = SheetRenderer.roomNameSize(scale: scale) / (0.24 * scale)
                options.minimumFontSize = 6
                let layout = PlanRenderer.makeLayout(floor, vp: vp, style: style, options: options)
                for label in layout.roomLabels {
                    var total: CGFloat = 0
                    for line in label.lines { total += line.1.lineHeight }
                    var lineTop = label.center.y - total / 2
                    for line in label.lines {
                        let font = line.1
                        out.append(text(line.0, x: label.center.x, y: lineTop + font.ascender, size: font.pointSize,
                                        weight: "500", fill: line.2.hexString, anchor: "middle"))
                        lineTop += font.lineHeight
                    }
                }
                out.append(text(floor.name.uppercased(), x: x + w / 2, y: y + h + 26, size: 13, weight: "500", fill: ink, anchor: "middle"))
                out.append("</g>")
                x += w + gap
            }
        }

        // The size lines, bottom right.
        let stack = SheetRenderer.sizeStack(p)
        if let r = stack.internalSize {
            out.append(text(p.internalSizeText, x: r.maxX, y: r.maxY - 5, size: 18, weight: "700", fill: ink, anchor: "end"))
        }
        if let r = stack.landSize, let land = p.landSizeText {
            out.append(text(land, x: r.maxX, y: r.maxY - 5, size: 18, weight: "700", fill: ink, anchor: "end"))
        }
        out.append("</svg>")
        return out.joined(separator: "\n")
    }

    private static func n(_ v: CGFloat) -> String { String(format: "%.2f", Double(v)) }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func text(_ s: String, x: CGFloat, y: CGFloat, size: CGFloat, weight: String, fill: String, anchor: String) -> String {
        "<text x=\"\(n(x))\" y=\"\(n(y))\" font-size=\"\(n(size))\" font-weight=\"\(weight)\" fill=\"\(fill)\" text-anchor=\"\(anchor)\">\(escape(s))</text>"
    }
}
