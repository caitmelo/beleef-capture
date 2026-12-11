import UIKit

/// Maps plan metres to points on screen or on a page.
struct PlanViewport: Equatable {
    /// Points per metre.
    var scale: CGFloat
    /// Where plan (0, 0) lands.
    var offset: CGPoint

    func screen(_ p: Point2) -> CGPoint { CGPoint(x: CGFloat(p.x) * scale + offset.x, y: CGFloat(p.y) * scale + offset.y) }
    func plan(_ p: CGPoint) -> Point2 { Point2(Double((p.x - offset.x) / scale), Double((p.y - offset.y) / scale)) }

    /// Fits plan bounds into a rectangle with a margin.
    static func fit(min lo: Point2, max hi: Point2, in rect: CGRect, margin: CGFloat = 24) -> PlanViewport {
        let w = max(hi.x - lo.x, 1), h = max(hi.y - lo.y, 1)
        let s = min((rect.width - 2 * margin) / CGFloat(w), (rect.height - 2 * margin) / CGFloat(h))
        let scale = max(s, 1)
        let cx = CGFloat(lo.x + hi.x) / 2, cy = CGFloat(lo.y + hi.y) / 2
        return PlanViewport(scale: scale, offset: CGPoint(x: rect.midX - cx * scale, y: rect.midY - cy * scale))
    }
}

/// What is selected in the editor.
enum PlanSelection: Equatable {
    case wall(UUID)
    case vertex(UUID)
    case opening(UUID)
    case room(UUID)
    case icon(UUID)
    case label(UUID)
    case dimension(UUID)
}

struct PlanDrawOptions {
    /// Editor extras: every wall's length, corner dots, selection.
    var editing = false
    var selection: PlanSelection?
    var showRoomSizes = true
    /// Room names, text labels and measurements. Off for thumbnails.
    var showText = true
    /// The plan's two toggles.
    var showFixtures = true
    var showFurniture = true

    /// Options with a home's toggles applied.
    static func forProject(_ p: Project) -> PlanDrawOptions {
        var o = PlanDrawOptions()
        o.showFixtures = p.showFixtures
        o.showFurniture = p.showFurniture
        return o
    }
    /// Smallest text size in points, so labels stay readable when zoomed out on screen.
    var minimumFontSize: CGFloat = 0
    /// Text size scales with the drawing: this many points per metre of plan gives 1 pt of type.
    var typeScale: CGFloat = 1
    /// Draw a dashed line around the lot boundary.
    var showBoundary = true
    /// A wall being drawn, shown with its live length.
    var draft: (Point2, Point2)?
    /// A section being drawn: the rectangle between two corners.
    var draftBox: (Point2, Point2)?
    /// Red dots on wall ends that leave a gap, and a red dashed line across each gap.
    var markGaps = false
    /// Walls the app filled in are drawn dashed until the user confirms them. Off on the printed sheet.
    var markAssumed = false
    /// A gap end the user has picked, waiting for the second one.
    var pickedEnd: UUID?
}

/// Draws a floor into any CoreGraphics context. The editor and the exported sheets both use it.
enum PlanRenderer {
    /// Draws the floor. Returns where its text went, so the editor can hit-test labels.
    /// Pass a `layout` worked out earlier for the same floor and viewport to skip recomputing it.
    @discardableResult
    static func draw(_ floor: Floor, in ctx: CGContext, viewport vp: PlanViewport, style: PlanStyle,
                     options: PlanDrawOptions = PlanDrawOptions(), layout precomputed: PlanLayout? = nil) -> PlanLayout {
        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }
        let layout = precomputed ?? makeLayout(floor, vp: vp, style: style, options: options)

        // The floor plan is always on white. The site photo is never drawn under it.
        drawRoomFills(floor, ctx: ctx, vp: vp, style: style, options: options)
        drawIcons(floor, ctx: ctx, vp: vp, style: style, options: options)
        drawWalls(floor, ctx: ctx, vp: vp, style: style, options: options)
        drawOpenings(floor, ctx: ctx, vp: vp, style: style, options: options)
        if options.showText {
            drawRoomLabels(layout)
            drawTextLabels(floor, ctx: ctx, vp: vp, style: style, options: options)
            drawDimensions(floor, ctx: ctx, vp: vp, style: style, options: options)
        }
        if options.editing { drawEditing(floor, layout: layout, ctx: ctx, vp: vp, style: style, options: options) }
        if options.markAssumed, options.markGaps { drawApproximate(floor, ctx: ctx, vp: vp) }
        if options.markGaps { drawGaps(floor, ctx: ctx, vp: vp, options: options) }
        return layout
    }

    // MARK: Site

    /// The site photo, placed to scale. Only the site plan screen uses this, as a tracing background.
    static func drawSite(_ site: SitePlan, image: UIImage, ctx: CGContext, vp: PlanViewport, options: PlanDrawOptions) {
        guard let cg = image.cgImage else { return }
        let w = CGFloat(cg.width) * CGFloat(site.metresPerPixel) * vp.scale
        let h = CGFloat(cg.height) * CGFloat(site.metresPerPixel) * vp.scale
        let c = vp.screen(site.center)
        ctx.saveGState()
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: CGFloat(site.rotation))
        image.draw(in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        ctx.restoreGState()
        if options.showBoundary, site.boundary.count >= 3 {
            let path = polygonPath(site.boundary, vp)
            ctx.saveGState()
            ctx.addPath(path)
            ctx.setStrokeColor(UIColor.white.cgColor)
            ctx.setLineWidth(max(1.5, vp.scale * 0.08))
            ctx.setLineDash(phase: 0, lengths: [6, 4])
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    // MARK: Rooms

    static func polygonPath(_ pts: [Point2], _ vp: PlanViewport) -> CGPath {
        let path = CGMutablePath()
        guard let first = pts.first else { return path }
        path.move(to: vp.screen(first))
        for p in pts.dropFirst() { path.addLine(to: vp.screen(p)) }
        path.closeSubpath()
        return path
    }

    static func drawRoomFills(_ floor: Floor, ctx: CGContext, vp: PlanViewport, style: PlanStyle, options: PlanDrawOptions) {
        for room in floor.rooms {
            let poly = floor.polygon(of: room)
            guard poly.count >= 3 else { continue }
            let path = polygonPath(poly, vp)
            if room.isHiddenOnPlan {
                // Switched off: a dashed outline while editing, nothing at all on a finished plan.
                if options.editing {
                    ctx.saveGState()
                    ctx.addPath(path)
                    ctx.setStrokeColor(style.thinLine.withAlphaComponent(0.6).cgColor)
                    ctx.setLineWidth(1)
                    ctx.setLineDash(phase: 0, lengths: [5, 4])
                    ctx.strokePath()
                    ctx.restoreGState()
                }
            } else if room.isVoid {
                // Open to the level below: white, a dashed edge and a cross, as plans draw a void.
                ctx.saveGState()
                ctx.addPath(path)
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fillPath()
                ctx.setStrokeColor(style.thinLine.cgColor)
                ctx.setLineWidth(max(0.6, vp.scale * 0.012))
                ctx.setLineDash(phase: 0, lengths: [5, 4])
                ctx.addPath(path)
                ctx.strokePath()
                let box = path.boundingBoxOfPath
                ctx.addPath(path)
                ctx.clip()
                ctx.move(to: CGPoint(x: box.minX, y: box.minY)); ctx.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
                ctx.move(to: CGPoint(x: box.maxX, y: box.minY)); ctx.addLine(to: CGPoint(x: box.minX, y: box.maxY))
                ctx.strokePath()
                ctx.restoreGState()
            } else if room.isOutdoorArea {
                // A balcony or deck walked out with the camera: outdoor tint and a fine edge line.
                ctx.addPath(path)
                ctx.setFillColor((style.fill(room.kind) ?? UIColor(white: 0.93, alpha: 1)).cgColor)
                ctx.fillPath()
                ctx.addPath(path)
                ctx.setStrokeColor(style.wall.cgColor)
                ctx.setLineWidth(max(0.8, vp.scale * 0.025))
                ctx.strokePath()
            } else if room.isNotAccessed {
                // A room nobody could get into: a fine outline, hatched, labelled "Not accessed".
                ctx.saveGState()
                ctx.addPath(path)
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fillPath()
                ctx.addPath(path)
                ctx.clip()
                let box = path.boundingBoxOfPath
                let gap = max(4, vp.scale * 0.2)
                var x = box.minX - box.height
                while x < box.maxX {
                    ctx.move(to: CGPoint(x: x, y: box.maxY))
                    ctx.addLine(to: CGPoint(x: x + box.height, y: box.minY))
                    x += gap
                }
                ctx.setStrokeColor(style.thinLine.withAlphaComponent(0.7).cgColor)
                ctx.setLineWidth(max(0.5, vp.scale * 0.008))
                ctx.strokePath()
                ctx.restoreGState()
                ctx.saveGState()
                ctx.addPath(path)
                ctx.setStrokeColor(style.wall.cgColor)
                ctx.setLineWidth(max(0.8, vp.scale * 0.02))
                ctx.setLineDash(phase: 0, lengths: [6, 4])
                ctx.strokePath()
                ctx.restoreGState()
            } else if room.isSection {
                // A hand-drawn section reads apart from the white rooms: dark grey, mid grey in black and white.
                ctx.addPath(path)
                ctx.setFillColor(style.sectionFill.cgColor)
                ctx.fillPath()
                ctx.addPath(path)
                ctx.setStrokeColor(style.wall.cgColor)
                ctx.setLineWidth(max(0.8, vp.scale * 0.02))
                ctx.strokePath()
            } else if let fill = style.fill(room.kind) {
                ctx.addPath(path)
                ctx.setFillColor(fill.cgColor)
                ctx.fillPath()
            }
            // Wet areas are tiled: a pale grid under the fixtures.
            if !room.isHiddenOnPlan, !room.isVoid, !room.isSection, isTiled(room.kind) {
                drawTileGrid(poly, ctx: ctx, vp: vp)
            }
            if options.editing, options.selection == .room(room.id) {
                ctx.addPath(path)
                ctx.setFillColor(style.accent.withAlphaComponent(0.18).cgColor)
                ctx.fillPath()
            }
        }
    }

    /// A thin red outline on rooms whose size is an estimate. On screen only.
    static func drawApproximate(_ floor: Floor, ctx: CGContext, vp: PlanViewport) {
        for room in floor.rooms where room.isApproximate {
            let poly = floor.polygon(of: room)
            guard poly.count >= 3 else { continue }
            ctx.saveGState()
            ctx.addPath(polygonPath(poly, vp))
            ctx.setStrokeColor(gapRed.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    static func fontSize(_ metres: CGFloat, vp: PlanViewport, options: PlanDrawOptions) -> CGFloat {
        max(metres * vp.scale * options.typeScale, options.minimumFontSize)
    }

    /// Room names and sizes, where the layout placed them.
    static func drawRoomLabels(_ layout: PlanLayout) {
        for label in layout.roomLabels { drawLines(label.lines, centeredAt: label.center, rotation: label.turn) }
    }

    static func drawLines(_ lines: [(String, UIFont, UIColor)], centeredAt c: CGPoint, rotation: CGFloat = 0) {
        let attributed = lines.map { NSAttributedString(string: $0.0, attributes: [.font: $0.1, .foregroundColor: $0.2]) }
        let sizes = attributed.map { $0.size() }
        let total = sizes.reduce(0) { $0 + $1.height }
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.saveGState()
        ctx.translateBy(x: c.x, y: c.y)
        if rotation != 0 { ctx.rotate(by: rotation) }
        var y = -total / 2
        for (a, s) in zip(attributed, sizes) {
            a.draw(at: CGPoint(x: -s.width / 2, y: y))
            y += s.height
        }
        ctx.restoreGState()
    }

    // MARK: Walls

    /// Each wall is filled as a band, broken where doors and windows sit.
    static func drawWalls(_ floor: Floor, ctx: CGContext, vp: PlanViewport, style: PlanStyle, options: PlanDrawOptions) {
        // Outside walls are drawn heavy and walls between rooms lighter, each at one fixed weight, so
        // an edited or re-joined wall never looks thinner than its neighbours.
        let exterior = exteriorWalls(floor)
        for wall in floor.walls {
            let thickness = drawnHalf(wall, exterior: exterior, style: style) * 2 / Double(max(style.wallScale, 0.01))
            guard case let (a, b)? = floor.ends(of: wall) else { continue }
            let len = a.distance(to: b)
            guard len > 1e-4 else { continue }
            let d = (b - a) / len
            let n = d.perpendicular
            if wall.isDivider {
                // An open-plan divider: a thin dashed line in the editor, nothing at all on a finished plan.
                guard options.editing else { continue }
                let picked = options.selection == .wall(wall.id)
                ctx.saveGState()
                ctx.setStrokeColor(UIColor(white: picked ? 0.15 : 0.55, alpha: 1).cgColor)
                ctx.setLineWidth(picked ? 2.5 : 1.5)
                ctx.setLineDash(phase: 0, lengths: [6, 5])
                line(ctx, vp, a, b)
                ctx.restoreGState()
                continue
            }
            let half = thickness / 2 * Double(style.wallScale)

            // Intervals along the wall that are solid.
            let gaps = floor.openings.filter { $0.wallID == wall.id }
                .map { (max(0, $0.offset - $0.width / 2), min(len, $0.offset + $0.width / 2)) }
                .sorted { $0.0 < $1.0 }
            var solid: [(Double, Double)] = []
            var cursor = 0.0
            for g in gaps {
                if g.0 > cursor { solid.append((cursor, g.0)) }
                cursor = max(cursor, g.1)
            }
            if cursor < len { solid.append((cursor, len)) }

            let selected = options.editing && options.selection == .wall(wall.id)
            if options.markAssumed, wall.isAssumed {
                // A wall the app filled in: dashed until it is checked against the house.
                ctx.saveGState()
                ctx.setStrokeColor(style.wall.cgColor)
                ctx.setLineWidth(max(1.5, CGFloat(thickness) * style.wallScale * vp.scale * 0.6))
                ctx.setLineDash(phase: 0, lengths: [7, 5])
                for (s, e) in solid { line(ctx, vp, a + d * s, a + d * e) }
                ctx.restoreGState()
                continue
            }
            if wall.isGlass {
                // A wall of glass: two fine lines the width of the wall, lighter than a solid wall.
                ctx.saveGState()
                ctx.setStrokeColor(style.wall.cgColor)
                ctx.setLineWidth(max(0.7, vp.scale * 0.012))
                let side = d.perpendicular * (thickness / 2 * Double(style.wallScale) * 0.7)
                for (s, e) in solid {
                    line(ctx, vp, a + d * s + side, a + d * e + side)
                    line(ctx, vp, a + d * s - side, a + d * e - side)
                    // Closed off at each end, like a frame.
                    line(ctx, vp, a + d * s + side, a + d * s - side)
                    line(ctx, vp, a + d * e + side, a + d * e - side)
                }
                ctx.restoreGState()
                continue
            }
            if wall.isLow {
                // A balustrade or half-height wall: a fine line, so a balcony doesn't read as a room.
                ctx.saveGState()
                ctx.setStrokeColor(style.wall.cgColor)
                ctx.setLineWidth(max(1, CGFloat(thickness) * style.wallScale * vp.scale * 0.3))
                for (s, e) in solid { line(ctx, vp, a + d * s, a + d * e) }
                ctx.restoreGState()
                continue
            }
            // A selected wall keeps its full weight and colour, with a dashed outline round it.
            ctx.setFillColor(style.wall.cgColor)
            if wall.isCurved && gaps.isEmpty {
                // A piece of a curved wall: drawn with round ends, so the pieces run together as one smooth arc.
                ctx.saveGState()
                ctx.setStrokeColor(style.wall.cgColor)
                ctx.setLineWidth(CGFloat(half * 2) * vp.scale)
                ctx.setLineCap(.round)
                line(ctx, vp, a, b)
                ctx.restoreGState()
            }
            for (s, e) in solid where !(wall.isCurved && gaps.isEmpty) {
                // Extend by half a thickness at real corners so joints close up.
                let s2 = s == 0 ? -half : s
                let e2 = e == len ? len + half : e
                let p0 = a + d * s2 - n * half, p1 = a + d * e2 - n * half
                let p2 = a + d * e2 + n * half, p3 = a + d * s2 + n * half
                ctx.addPath(polygonPath([p0, p1, p2, p3], vp))
                ctx.fillPath()
            }
            if selected {
                let pad = half + 5 / Double(max(vp.scale, 1))
                let q0 = a - d * pad - n * pad, q1 = b + d * pad - n * pad
                let q2 = b + d * pad + n * pad, q3 = a - d * pad + n * pad
                ctx.saveGState()
                ctx.addPath(polygonPath([q0, q1, q2, q3], vp))
                ctx.setStrokeColor(UIColor(white: 0.35, alpha: 1).cgColor)
                ctx.setLineWidth(1.5)
                ctx.setLineDash(phase: 0, lengths: [4, 3])
                ctx.strokePath()
                ctx.restoreGState()
            }
        }
    }

    static func drawOpenings(_ floor: Floor, ctx: CGContext, vp: PlanViewport, style: PlanStyle, options: PlanDrawOptions) {
        let thin = max(0.5, vp.scale * 0.011)
        let exterior = exteriorWalls(floor)
        for o in floor.openings {
            guard let wall = floor.wall(o.wallID), case let (a, b)? = floor.ends(of: wall) else { continue }
            let d = (b - a).normalized
            var n = d.perpendicular
            if o.flipSide { n = -n }
            let half = drawnHalf(wall, exterior: exterior, style: style)
            let c = a + d * o.offset
            let s = c - d * (o.width / 2), e = c + d * (o.width / 2)
            let selected = options.editing && options.selection == .opening(o.id)
            let color = selected ? style.accent : style.thinLine
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(selected ? thin * 2 : thin)

            // A roller or panel door on a garage: one dashed line across the opening.
            if floor.isGarageDoor(o) {
                ctx.saveGState()
                ctx.setLineDash(phase: 0, lengths: [max(2, vp.scale * 0.12), max(2, vp.scale * 0.08)])
                line(ctx, vp, s, e)
                ctx.restoreGState()
                line(ctx, vp, s - d.perpendicular * half, s + d.perpendicular * half)
                line(ctx, vp, e - d.perpendicular * half, e + d.perpendicular * half)
                continue
            }
            if o.kind != .window, o.leaf == "bifold" {
                // Folding panels: a zig-zag across the opening, standing out on the side it opens to.
                let panels = max(2, Int((o.width / 0.45).rounded()))
                let step = o.width / Double(panels)
                var from = s
                for i in 1...panels {
                    let to = s + d * (step * Double(i)) + n * (i % 2 == 1 ? step * 0.7 : 0)
                    line(ctx, vp, from, to)
                    from = to
                }
                line(ctx, vp, s - d.perpendicular * half, s + d.perpendicular * half)
                line(ctx, vp, e - d.perpendicular * half, e + d.perpendicular * half)
                continue
            }
            if o.kind != .window, o.leaf == "pocket" {
                // A cavity slider: the door half out across the opening, and its pocket dashed inside the wall.
                let into = o.hingeAtEnd ? d * -1 : d
                let mouth = o.hingeAtEnd ? s : e
                let far = o.hingeAtEnd ? e : s
                line(ctx, vp, far + into * (o.width * 0.45), mouth)
                ctx.saveGState()
                ctx.setLineDash(phase: 0, lengths: [3, 2])
                line(ctx, vp, mouth, mouth + into * (o.width * 0.9))
                ctx.restoreGState()
                line(ctx, vp, s - d.perpendicular * half, s + d.perpendicular * half)
                line(ctx, vp, e - d.perpendicular * half, e + d.perpendicular * half)
                continue
            }
            switch o.drawnKind {
            case .window:
                // The wall is cut clean: white through the opening, then the frame and the glass line.
                ctx.addPath(polygonPath([s - d.perpendicular * half, e - d.perpendicular * half,
                                         e + d.perpendicular * half, s + d.perpendicular * half], vp))
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fillPath()
                for k in [-half, 0, half] {
                    line(ctx, vp, s + d.perpendicular * k, e + d.perpendicular * k)
                }
                line(ctx, vp, s - d.perpendicular * half, s + d.perpendicular * half)
                line(ctx, vp, e - d.perpendicular * half, e + d.perpendicular * half)
            case .door:
                let hinge = o.hingeAtEnd ? e : s
                let free = o.hingeAtEnd ? s : e
                if o.isGlassDoor { glassPane(ctx, vp, from: s, to: e, across: d.perpendicular, half: half) }
                doorLeaf(ctx, vp, hinge: hinge, closed: free, normal: n, wallHalf: half)
            case .doubleDoor:
                if o.isGlassDoor { glassPane(ctx, vp, from: s, to: e, across: d.perpendicular, half: half) }
                doorLeaf(ctx, vp, hinge: s, closed: c, normal: n, wallHalf: half)
                doorLeaf(ctx, vp, hinge: e, closed: c, normal: n, wallHalf: half)
            case .slidingDoor:
                let q = half * 0.5
                ctx.addPath(polygonPath([s - d.perpendicular * half, e - d.perpendicular * half,
                                         e + d.perpendicular * half, s + d.perpendicular * half], vp))
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fillPath()
                line(ctx, vp, s + n * q, c + d * (o.width * 0.1) + n * q)
                line(ctx, vp, c - d * (o.width * 0.1) - n * q, e - n * q)
                line(ctx, vp, s - d.perpendicular * half, s + d.perpendicular * half)
                line(ctx, vp, e - d.perpendicular * half, e + d.perpendicular * half)
                // Two small red arrows on the room side show the way the panels slide.
                if o.width > 0.9, !selected {
                    let off = n * (half + 0.12)
                    drawRedArrow(ctx, vp, from: c - d * 0.04 + off, to: c - d * min(0.32, o.width * 0.22) + off)
                    drawRedArrow(ctx, vp, from: c + d * 0.04 + off, to: c + d * min(0.32, o.width * 0.22) + off)
                    ctx.setStrokeColor(color.cgColor)
                    ctx.setLineWidth(thin)
                }
            case .opening:
                if options.editing {
                    ctx.saveGState()
                    ctx.setLineDash(phase: 0, lengths: [3, 3])
                    line(ctx, vp, s, e)
                    ctx.restoreGState()
                }
            }
        }
    }

    /// A glass door's pane: the wall cut clean through the opening and a fine double line of glass across it,
    /// so a glass door reads as a door (its swing is drawn over this) and not as a glass wall.
    static func glassPane(_ ctx: CGContext, _ vp: PlanViewport, from s: Point2, to e: Point2, across p: Point2, half: Double) {
        ctx.addPath(polygonPath([s - p * half, e - p * half, e + p * half, s + p * half], vp))
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillPath()
        for k in [-half * 0.3, half * 0.3] { line(ctx, vp, s + p * k, e + p * k) }
        line(ctx, vp, s - p * half, s + p * half)
        line(ctx, vp, e - p * half, e + p * half)
    }

    static func doorLeaf(_ ctx: CGContext, _ vp: PlanViewport, hinge: Point2, closed: Point2, normal n: Point2, wallHalf: Double) {
        let r = hinge.distance(to: closed)
        let h = hinge + n * wallHalf
        let open = h + n * r
        line(ctx, vp, h, open)
        // Quarter arc from the open leaf back to the closed position.
        let centre = vp.screen(h)
        let start = atan2(CGFloat(n.y), CGFloat(n.x))
        let toClosed = (closed + n * wallHalf) - h
        let end = atan2(CGFloat(toClosed.y), CGFloat(toClosed.x))
        var sweep = end - start
        while sweep > .pi { sweep -= 2 * .pi }
        while sweep < -.pi { sweep += 2 * .pi }
        ctx.addArc(center: centre, radius: CGFloat(r) * vp.scale, startAngle: start, endAngle: start + sweep, clockwise: sweep < 0)
        ctx.strokePath()
    }

    static func line(_ ctx: CGContext, _ vp: PlanViewport, _ p: Point2, _ q: Point2) {
        ctx.move(to: vp.screen(p))
        ctx.addLine(to: vp.screen(q))
        ctx.strokePath()
    }

    // MARK: Icons, labels, dimensions

    static func drawIcons(_ floor: Floor, ctx: CGContext, vp: PlanViewport, style: PlanStyle, options: PlanDrawOptions) {
        let words = builtInWords(floor, vp: vp, style: style, options: options)
        for icon in floor.icons {
            guard icon.isShown(fixtures: options.showFixtures, furniture: options.showFurniture) else { continue }
            let c = vp.screen(icon.position)
            let w = CGFloat(icon.width) * vp.scale, h = CGFloat(icon.depth) * vp.scale
            ctx.saveGState()
            ctx.translateBy(x: c.x, y: c.y)
            ctx.rotate(by: CGFloat(icon.rotation))
            // The turn of a flight that turns left is the right-hand turn drawn in a mirror.
            if icon.mirrored == true { ctx.scaleBy(x: -1, y: 1) }
            let rect = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
            let selected = options.editing && options.selection == .icon(icon.id)
            if icon.isShape {
                drawShape(icon, in: rect, ctx: ctx, color: selected ? style.accent : style.wall, scale: vp.scale)
            } else if icon.symbol == LevelSteps.symbol {
                // The number of treads follows how long the steps are drawn.
                FixtureDrawing.drawSteps(in: rect, ctx: ctx, color: selected ? style.accent : style.fixture,
                                         lineWidth: max(0.5, vp.scale * 0.012), treads: LevelSteps.treads(forDepth: icon.depth))
            } else {
                FixtureDrawing.draw(icon.symbol, in: rect, ctx: ctx, color: selected ? style.accent : style.fixture,
                                    lineWidth: max(0.5, vp.scale * 0.012))
            }
            if selected {
                ctx.setStrokeColor(style.accent.cgColor)
                ctx.setLineWidth(1)
                ctx.setLineDash(phase: 0, lengths: [4, 3])
                ctx.stroke(rect.insetBy(dx: -4, dy: -4))
            }
            ctx.restoreGState()
            // A built-in's name, where `builtInWords` placed it: never over another word or anything drawn.
            if let text = words[icon.id] {
                drawLines([(text.word, style.sizeFont(text.size), selected ? style.accent : style.fixture)], centeredAt: c, rotation: text.turn)
            }
        }
    }

    struct BuiltInWord {
        var word: String
        var size: CGFloat
        var turn: CGFloat
    }

    /// The names printed on built-ins: upright and readable, inside their box and clear of the grips
    /// at its ends. A narrow box standing up the page has it run up its long side, bottom to top,
    /// like the benchmark plans' robes. Rotate label on the item's panel turns only the words (0 or
    /// 90°). Kitchen joinery has none, and a word that would sit on another word, or on a fitting or
    /// piece of furniture, is left off (the less important one goes).
    static func builtInWords(_ floor: Floor, vp: PlanViewport, style: PlanStyle, options: PlanDrawOptions) -> [UUID: BuiltInWord] {
        guard options.showText else { return [:] }
        var found: [UUID: BuiltInWord] = [:]
        var boxes: [BuiltInLabels.Box] = []
        var obstacles: [BuiltInLabels.Box] = []
        func box(_ id: UUID, _ r: CGRect, _ priority: Double = 0) -> BuiltInLabels.Box {
            BuiltInLabels.Box(id: id, minX: Double(r.minX), minY: Double(r.minY), maxX: Double(r.maxX), maxY: Double(r.maxY), priority: priority)
        }
        for icon in floor.icons where icon.isShown(fixtures: options.showFixtures, furniture: options.showFurniture) {
            let c = vp.screen(icon.position)
            let w = CGFloat(icon.width) * vp.scale, h = CGFloat(icon.depth) * vp.scale
            let outline = LayoutGeometry.rotatedBounds(center: c, size: CGSize(width: w, height: h), angle: CGFloat(icon.rotation))
            obstacles.append(box(icon.id, outline.insetBy(dx: 1, dy: 1)))
            guard let word = BuiltInLabels.word(for: icon, in: floor) else { continue }
            let long = max(w, h), short = min(w, h)
            // The angle the box's long side makes with the page, read bottom to top when it stands up.
            var along = CGFloat(icon.rotation) + (w >= h ? 0 : .pi / 2)
            while along >= .pi / 2 - 0.01 { along -= .pi }
            while along < -.pi / 2 - 0.01 { along += .pi }
            func width(_ size: CGFloat) -> CGFloat {
                NSAttributedString(string: word, attributes: [.font: style.sizeFont(size)]).size().width
            }
            let turn = CGFloat(icon.nameTurn ?? Double(Self.autoLabelTurn(along: along, long: long, short: short,
                                                                          fitsUpright: { width($0) })))
            // Does the text run along the long side, or across it?
            var diff = abs(turn - along).truncatingRemainder(dividingBy: .pi)
            if diff > .pi / 2 { diff = .pi - diff }
            let runs = diff < .pi / 4
            let room = runs ? long * 0.74 : short * 0.9
            let cross = runs ? short : long
            var size = min(cross * 0.42, 0.17 * vp.scale)
            while size > 3, width(size) > room { size -= 0.25 }
            guard size >= 3, width(size) <= room else { continue }
            let text = NSAttributedString(string: word, attributes: [.font: style.sizeFont(size)]).size()
            let r = LayoutGeometry.rotatedBounds(center: c, size: text, angle: turn)
            found[icon.id] = BuiltInWord(word: word, size: size, turn: turn)
            boxes.append(box(icon.id, r, BuiltInLabels.priority(icon)))
        }
        let keep = BuiltInLabels.clear(boxes, of: obstacles)
        return found.filter { keep.contains($0.key) }
    }

    /// The turn a built-in's name takes by itself: along the box when it lies across the page; upright when
    /// it stands up and the name still fits across it at a readable size; otherwise up its long side.
    static func autoLabelTurn(along: CGFloat, long: CGFloat, short: CGFloat, fitsUpright width: (CGFloat) -> CGFloat) -> CGFloat {
        if abs(along) < .pi / 4 { return abs(along) < 0.03 ? 0 : along }
        var size = min(short * 0.6, long * 0.42)
        while size > 6, width(size) > short * 0.9 { size -= 0.5 }
        return width(size) <= short * 0.9 && size >= 6 ? 0 : along
    }

    /// A hand-drawn rectangle, ellipse or line, in the box `r` (already turned to the shape's angle).
    static func drawShape(_ icon: PlacedIcon, in r: CGRect, ctx: CGContext, color: UIColor, scale: CGFloat) {
        ctx.saveGState()
        let path = CGMutablePath()
        switch icon.symbol {
        case "shape.ellipse": path.addEllipse(in: r)
        case "shape.line":
            path.move(to: CGPoint(x: r.minX, y: r.midY))
            path.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        default: path.addRect(r)
        }
        if icon.symbol != "shape.line" {
            let fill: UIColor?
            switch icon.fill ?? "none" {
            case "white": fill = .white
            case "light": fill = UIColor(white: 0.88, alpha: 1)
            case "dark": fill = UIColor(white: 0.35, alpha: 1)
            default: fill = nil
            }
            if let fill {
                ctx.addPath(path)
                ctx.setFillColor(fill.cgColor)
                ctx.fillPath()
            }
        }
        ctx.addPath(path)
        ctx.setStrokeColor(color.cgColor)
        switch icon.outline ?? "thin" {
        case "thick": ctx.setLineWidth(max(2, scale * 0.06))
        case "dashed":
            ctx.setLineWidth(max(0.8, scale * 0.015))
            ctx.setLineDash(phase: 0, lengths: [5, 4])
        default: ctx.setLineWidth(max(0.8, scale * 0.015))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    static func drawTextLabels(_ floor: Floor, ctx: CGContext, vp: PlanViewport, style: PlanStyle, options: PlanDrawOptions) {
        for label in floor.labels {
            let text = style.uppercaseLabels ? label.text.uppercased() : label.text
            let size = fontSize(CGFloat(label.size), vp: vp, options: options)
            let selected = options.editing && options.selection == .label(label.id)
            drawLines([(text, style.labelFont(size), selected ? style.accent : style.label)],
                      centeredAt: vp.screen(label.position), rotation: CGFloat(label.rotation))
        }
    }

    static func drawDimensions(_ floor: Floor, ctx: CGContext, vp: PlanViewport, style: PlanStyle, options: PlanDrawOptions) {
        for dim in floor.dimensions {
            let selected = options.editing && options.selection == .dimension(dim.id)
            dimensionLine(dim.start, dim.end, offset: dim.offset, text: PlanNumbers.wallLength(dim.length),
                          ctx: ctx, vp: vp, color: selected ? style.accent : style.thinLine, style: style, options: options)
        }
        if case let (p, q)? = options.draft {
            dimensionLine(p, q, offset: 0, text: PlanNumbers.wallLength(p.distance(to: q)),
                          ctx: ctx, vp: vp, color: style.accent, style: style, options: options)
        }
    }

    static func dimensionLine(_ p: Point2, _ q: Point2, offset: Double, text: String, ctx: CGContext, vp: PlanViewport,
                              color: UIColor, style: PlanStyle, options: PlanDrawOptions) {
        let d = (q - p).normalized
        let n = d.perpendicular
        let a = p + n * offset, b = q + n * offset
        let tick = 0.08
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(max(0.6, vp.scale * 0.01))
        line(ctx, vp, a, b)
        line(ctx, vp, a - n * tick - d * tick, a + n * tick + d * tick)
        line(ctx, vp, b - n * tick - d * tick, b + n * tick + d * tick)
        if offset != 0 {
            ctx.saveGState()
            ctx.setLineDash(phase: 0, lengths: [2, 2])
            line(ctx, vp, p, a)
            line(ctx, vp, q, b)
            ctx.restoreGState()
        }
        var angle = CGFloat(atan2(d.y, d.x))
        if angle > .pi / 2 { angle -= .pi }
        if angle < -.pi / 2 { angle += .pi }
        let mid = (a + b) / 2 + n * 0.14
        let size = fontSize(0.18, vp: vp, options: options)
        let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
        drawLines([(text, font, color)], centeredAt: vp.screen(mid), rotation: angle)
    }

    // MARK: Editor overlay

    static func drawEditing(_ floor: Floor, layout: PlanLayout, ctx: CGContext, vp: PlanViewport, style: PlanStyle,
                            options: PlanDrawOptions) {
        // Corners. Wall lengths are not printed outside the plan: sizes live inside the rooms.
        for v in floor.vertices {
            let p = vp.screen(v.position)
            let selected = options.selection == .vertex(v.id)
            let r: CGFloat = selected ? 6 : 3.5
            ctx.setFillColor((selected ? style.accent : UIColor(white: 0.15, alpha: 1)).cgColor)
            ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        }
        if case let (p, q)? = options.draft {
            ctx.setStrokeColor(style.accent.cgColor)
            ctx.setLineWidth(max(2, 0.11 * vp.scale))
            line(ctx, vp, p, q)
        }
        if case let (p, q)? = options.draftBox {
            let box = [p, Point2(q.x, p.y), q, Point2(p.x, q.y)]
            ctx.saveGState()
            ctx.addPath(polygonPath(box, vp))
            ctx.setFillColor(UIColor(white: 0.3, alpha: 0.25).cgColor)
            ctx.fillPath()
            ctx.addPath(polygonPath(box, vp))
            ctx.setStrokeColor(UIColor(white: 0.2, alpha: 1).cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineDash(phase: 0, lengths: [5, 4])
            ctx.strokePath()
            ctx.restoreGState()
        }
    }
}

extension PlanRenderer {
    static let gapRed = UIColor(red: 0.84, green: 0.16, blue: 0.13, alpha: 1)

    /// Where the walls don't close: a red dot on each open end and a dashed red line across each gap.
    static func drawGaps(_ floor: Floor, ctx: CGContext, vp: PlanViewport, options: PlanDrawOptions) {
        ctx.saveGState()
        ctx.setStrokeColor(gapRed.cgColor)
        ctx.setLineWidth(1.5)
        ctx.setLineDash(phase: 0, lengths: [5, 4])
        // The suggested join shows only for an end the user has tapped, never across the room unasked.
        let pickedID: UUID? = {
            if let id = options.pickedEnd { return id }
            if case .vertex(let id)? = options.selection { return id }
            return nil
        }()
        if let id = pickedID, let at = floor.point(id) {
            for (p, q) in floor.gapPairs where p.distance(to: at) < 0.01 || q.distance(to: at) < 0.01 { line(ctx, vp, p, q) }
        }
        ctx.setLineDash(phase: 0, lengths: [])
        for end in floor.openEnds {
            let p = vp.screen(end.position)
            let picked = options.pickedEnd == end.vertexID || options.selection == .vertex(end.vertexID)
            let r: CGFloat = picked ? 9 : 6
            ctx.setFillColor(gapRed.cgColor)
            ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            ctx.setStrokeColor(UIColor.white.cgColor)
            ctx.setLineWidth(picked ? 2.5 : 1.5)
            ctx.strokeEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        }
        ctx.restoreGState()
    }
}

extension CGPoint {
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
}
