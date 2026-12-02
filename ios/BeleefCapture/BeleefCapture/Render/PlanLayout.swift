import UIKit

/// Where the plan's text goes, worked out once per drawing so that no two pieces of text,
/// and no text and wall, door or fixture, overlap. The editor keeps it for tapping labels.
struct PlanLayout {
    struct RoomLabel {
        var roomID: UUID
        /// Centre of the text block, in view points.
        var center: CGPoint
        /// The text block, in view points.
        var rect: CGRect
        var lines: [(String, UIFont, UIColor)]
    }

    struct WallLabel {
        var wallID: UUID
        var center: CGPoint
        /// Bounding box of the (possibly rotated) text, in view points.
        var rect: CGRect
        var angle: CGFloat
        var text: String
        var font: UIFont
    }

    var roomLabels: [RoomLabel] = []
    var wallLabels: [WallLabel] = []

    func roomLabel(_ id: UUID) -> RoomLabel? { roomLabels.first { $0.roomID == id } }
    func wallLabel(_ id: UUID) -> WallLabel? { wallLabels.first { $0.wallID == id } }

    /// The same layout after the view was panned.
    func shifted(by d: CGPoint) -> PlanLayout {
        guard d != .zero else { return self }
        var out = self
        for i in out.roomLabels.indices {
            out.roomLabels[i].center = out.roomLabels[i].center + d
            out.roomLabels[i].rect = out.roomLabels[i].rect.offsetBy(dx: d.x, dy: d.y)
        }
        for i in out.wallLabels.indices {
            out.wallLabels[i].center = out.wallLabels[i].center + d
            out.wallLabels[i].rect = out.wallLabels[i].rect.offsetBy(dx: d.x, dy: d.y)
        }
        return out
    }
}

/// Things text must stay clear of, in view points.
private struct Obstacles {
    var rects: [CGRect] = []
    struct Segment {
        var a: CGPoint
        var b: CGPoint
        var half: CGFloat
        /// Lets a wall's own length label ignore it.
        var owner: UUID?
    }
    /// Thick lines: walls and measurement lines.
    var segments: [Segment] = []

    /// Overlap area with boxes, plus a heavy penalty for each line the box touches.
    func cost(_ r: CGRect, ignoring owner: UUID? = nil) -> CGFloat {
        var c: CGFloat = 0
        for o in rects {
            let i = r.intersection(o)
            if !i.isNull, i.width > 0, i.height > 0 { c += i.width * i.height }
        }
        for s in segments where owner == nil || s.owner != owner {
            if LayoutGeometry.segment(s.a, s.b, hits: r.insetBy(dx: -s.half, dy: -s.half)) { c += 400 }
        }
        return c
    }
}

enum LayoutGeometry {
    /// Whether the segment a–b passes through the rectangle (Liang–Barsky clipping).
    static func segment(_ a: CGPoint, _ b: CGPoint, hits r: CGRect) -> Bool {
        var t0: CGFloat = 0, t1: CGFloat = 1
        let dx = b.x - a.x, dy = b.y - a.y
        let checks: [(CGFloat, CGFloat)] = [(-dx, a.x - r.minX), (dx, r.maxX - a.x), (-dy, a.y - r.minY), (dy, r.maxY - a.y)]
        for (p, q) in checks {
            if p == 0 {
                if q < 0 { return false }
            } else {
                let t = q / p
                if p < 0 { if t > t1 { return false }; if t > t0 { t0 = t } }
                else { if t < t0 { return false }; if t < t1 { t1 = t } }
            }
        }
        return true
    }

    static func contains(_ poly: [CGPoint], _ p: CGPoint) -> Bool {
        guard poly.count >= 3 else { return false }
        var inside = false
        var j = poly.count - 1
        for i in poly.indices {
            let a = poly[i], b = poly[j]
            if (a.y > p.y) != (b.y > p.y) {
                let x = (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x
                if p.x < x { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    /// The rectangle lies wholly inside the polygon: corners inside and no edge crossing it.
    static func polygon(_ poly: [CGPoint], contains r: CGRect) -> Bool {
        let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                       CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        guard corners.allSatisfy({ contains(poly, $0) }) else { return false }
        for i in poly.indices where segment(poly[i], poly[(i + 1) % poly.count], hits: r) { return false }
        return true
    }

    /// Bounding box of a w × h box centred at c and turned by `angle`.
    static func rotatedBounds(center c: CGPoint, size: CGSize, angle: CGFloat) -> CGRect {
        let cs = abs(cos(angle)), sn = abs(sin(angle))
        let w = size.width * cs + size.height * sn
        let h = size.width * sn + size.height * cs
        return CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
    }

    static func textSize(_ lines: [(String, UIFont, UIColor)]) -> CGSize {
        var w: CGFloat = 0, h: CGFloat = 0
        for (text, font, _) in lines {
            let s = NSAttributedString(string: text, attributes: [.font: font]).size()
            w = max(w, s.width)
            h += s.height
        }
        return CGSize(width: ceil(w), height: ceil(h))
    }
}

extension PlanRenderer {
    /// Places every room name and size, and in the editor every wall length, so nothing overlaps.
    static func makeLayout(_ floor: Floor, vp: PlanViewport, style: PlanStyle, options: PlanDrawOptions) -> PlanLayout {
        var layout = PlanLayout()
        guard options.showText else { return layout }
        var obstacles = baseObstacles(floor, vp: vp, style: style, options: options)

        // Room names and sizes. Labels the user dragged go first and stay put; then the rest,
        // biggest rooms first so they get the best spots.
        let order = floor.rooms.sorted { a, b in
            let da = a.labelOffset != .zero, db = b.labelOffset != .zero
            if da != db { return da }
            return floor.area(of: a) > floor.area(of: b)
        }
        for room in order {
            let poly = floor.polygon(of: room)
            guard poly.count >= 3 else { continue }
            guard let placed = placeRoomLabel(room, poly: poly, floor: floor, vp: vp, style: style, options: options,
                                              obstacles: obstacles) else { continue }
            layout.roomLabels.append(placed)
            obstacles.rects.append(placed.rect.insetBy(dx: -2, dy: -2))
        }

        // In the editor, each wall's length sits outside the building, clear of everything else.
        if options.editing {
            let centre = floor.vertices.isEmpty ? Point2.zero
                : floor.vertices.map(\.position).reduce(Point2.zero, +) / Double(floor.vertices.count)
            let font = UIFont.monospacedDigitSystemFont(ofSize: max(9, min(13, vp.scale * 0.16)), weight: .semibold)
            for wall in floor.walls {
                guard case let (a, b)? = floor.ends(of: wall) else { continue }
                let len = a.distance(to: b)
                guard len * Double(vp.scale) > 34 else { continue }
                let d = (b - a) / len
                var n = d.perpendicular
                if ((a + b) / 2 - centre).dot(n) < 0 { n = -n }
                var angle = CGFloat(atan2(d.y, d.x))
                if angle > .pi / 2 { angle -= .pi }
                if angle < -.pi / 2 { angle += .pi }
                let text = MeasureFormat.metres(len)
                let size = NSAttributedString(string: text, attributes: [.font: font]).size()
                let selected = options.selection == .wall(wall.id)
                var chosen: (CGPoint, CGRect)?
                if wall.labelOffset != .zero {
                    // Dragged by the user: exactly where they put it.
                    let c = vp.screen((a + b) / 2 + wall.labelOffset)
                    chosen = (c, LayoutGeometry.rotatedBounds(center: c, size: size, angle: angle))
                } else {
                    // Slide along the wall first, then further out from it, before giving up.
                    var first: (CGPoint, CGRect)?
                    search: for out in [CGFloat(9), 22, 36] {
                        for t in [0.5, 0.35, 0.65, 0.2, 0.8] {
                            let along = a + d * (len * t)
                            let c = vp.screen(along + n * (wall.thickness / 2)) + CGPoint(x: CGFloat(n.x) * out, y: CGFloat(n.y) * out)
                            let r = LayoutGeometry.rotatedBounds(center: c, size: size, angle: angle)
                            if first == nil { first = (c, r) }
                            if obstacles.cost(r, ignoring: wall.id) < 0.5 { chosen = (c, r); break search }
                        }
                    }
                    if chosen == nil && selected { chosen = first }
                }
                // A selected wall always shows its length; others are left out if there is no room.
                guard case let (c, r)? = chosen else { continue }
                layout.wallLabels.append(PlanLayout.WallLabel(wallID: wall.id, center: c, rect: r, angle: angle, text: text, font: font))
                obstacles.rects.append(r.insetBy(dx: -2, dy: -2))
            }
        }
        return layout
    }

    private static func baseObstacles(_ floor: Floor, vp: PlanViewport, style: PlanStyle, options: PlanDrawOptions) -> Obstacles {
        var o = Obstacles()
        // Walls.
        for wall in floor.walls {
            guard case let (a, b)? = floor.ends(of: wall) else { continue }
            o.segments.append(Obstacles.Segment(a: vp.screen(a), b: vp.screen(b), half: CGFloat(wall.thickness / 2) * vp.scale, owner: wall.id))
        }
        // Fixtures and furniture that are shown.
        for icon in floor.icons where FixtureSymbols.isFurniture(icon.symbol) ? options.showFurniture : options.showFixtures {
            let size = CGSize(width: CGFloat(icon.width) * vp.scale, height: CGFloat(icon.depth) * vp.scale)
            o.rects.append(LayoutGeometry.rotatedBounds(center: vp.screen(icon.position), size: size, angle: CGFloat(icon.rotation)))
        }
        // Door swings, windows and openings.
        for op in floor.openings {
            guard let wall = floor.wall(op.wallID), case let (a, b)? = floor.ends(of: wall) else { continue }
            let d = (b - a).normalized
            var n = d.perpendicular
            if op.flipSide { n = -n }
            let c = a + d * op.offset
            let s = c - d * (op.width / 2), e = c + d * (op.width / 2)
            let half = wall.thickness / 2
            var pts: [Point2]
            switch op.kind {
            case .door: pts = [s, e, s + n * (half + op.width), e + n * (half + op.width)]
            case .doubleDoor: pts = [s, e, s + n * (half + op.width / 2), e + n * (half + op.width / 2)]
            default: pts = [s - d.perpendicular * half, e - d.perpendicular * half, s + d.perpendicular * half, e + d.perpendicular * half]
            }
            let sp = pts.map { vp.screen($0) }
            let xs = sp.map(\.x), ys = sp.map(\.y)
            o.rects.append(CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!))
        }
        // Free text and measurement lines.
        for label in floor.labels {
            let text = style.uppercaseLabels ? label.text.uppercased() : label.text
            let size = NSAttributedString(string: text, attributes: [.font: style.labelFont(fontSize(CGFloat(label.size), vp: vp, options: options))]).size()
            o.rects.append(LayoutGeometry.rotatedBounds(center: vp.screen(label.position), size: size, angle: CGFloat(label.rotation)))
        }
        for dim in floor.dimensions {
            let n = (dim.end - dim.start).normalized.perpendicular
            let a = vp.screen(dim.start + n * dim.offset), b = vp.screen(dim.end + n * dim.offset)
            o.segments.append(Obstacles.Segment(a: a, b: b, half: 2, owner: nil))
            let mid = vp.screen((dim.start + dim.end) / 2 + n * (dim.offset + 0.14))
            o.rects.append(CGRect(x: mid.x - 26, y: mid.y - 8, width: 52, height: 16))
        }
        return o
    }

    private static func placeRoomLabel(_ room: Room, poly: [Point2], floor: Floor, vp: PlanViewport, style: PlanStyle,
                                       options: PlanDrawOptions, obstacles: Obstacles) -> PlanLayout.RoomLabel? {
        let screenPoly = poly.map { vp.screen($0) }
        let centroid = vp.screen(Geometry.centroid(poly))
        let fullName = style.uppercaseLabels ? room.name.uppercased() : room.name
        let digits = room.name.filter(\.isNumber)
        let shortRaw = room.kind.planLabel + (digits.isEmpty ? "" : " \(digits)")
        let shortName = style.uppercaseLabels ? shortRaw.uppercased() : shortRaw
        let sizeText: String? = {
            guard options.showRoomSizes, room.showSize, let s = floor.size(of: room) else { return nil }
            return PlanText.size(s.length, s.width)
        }()
        var nameSize = fontSize(0.24 * style.labelScale, vp: vp, options: options)
        var sizeSize = fontSize(0.2 * style.labelScale, vp: vp, options: options)
        let floorSize: CGFloat = options.editing ? 8 : 6

        func lines(name: String, withSize: Bool) -> [(String, UIFont, UIColor)] {
            var out: [(String, UIFont, UIColor)] = [(name, style.labelFont(nameSize), style.label)]
            if withSize, let sizeText { out.append((sizeText, style.sizeFont(sizeSize), style.sizeText)) }
            return out
        }

        // A label the user dragged stays exactly where they put it.
        if room.labelOffset != .zero {
            let l = lines(name: fullName, withSize: true)
            let c = vp.screen(Geometry.centroid(poly) + room.labelOffset)
            let size = LayoutGeometry.textSize(l)
            return PlanLayout.RoomLabel(roomID: room.id, center: c,
                                        rect: CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height),
                                        lines: l)
        }

        let inset = CGFloat(0.06) * vp.scale + 2
        let xs = screenPoly.map(\.x), ys = screenPoly.map(\.y)
        let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        let reach = max(box.width, box.height, 1)

        /// Best spot for this text: (centre, rect, overlap, total score).
        func search(_ l: [(String, UIFont, UIColor)]) -> (CGPoint, CGRect, CGFloat)? {
            let size = LayoutGeometry.textSize(l)
            var candidates = [centroid]
            let steps = 8
            for i in 0...steps {
                for j in 0...steps {
                    candidates.append(CGPoint(x: box.minX + box.width * CGFloat(i) / CGFloat(steps),
                                              y: box.minY + box.height * CGFloat(j) / CGFloat(steps)))
                }
            }
            var best: (CGPoint, CGRect, CGFloat, CGFloat)?
            for c in candidates {
                let r = CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height)
                guard LayoutGeometry.polygon(screenPoly, contains: r.insetBy(dx: -inset, dy: -inset)) else { continue }
                let overlap = obstacles.cost(r)
                let score = overlap + hypot(c.x - centroid.x, c.y - centroid.y) / reach * 20
                if best == nil || score < best!.3 { best = (c, r, overlap, score) }
            }
            return best.map { ($0.0, $0.1, $0.2) }
        }

        var useShort = false
        var dropSize = sizeText == nil
        var fallback: PlanLayout.RoomLabel?
        while true {
            let l = lines(name: useShort ? shortName : fullName, withSize: !dropSize)
            if case let (c, r, overlap)? = search(l) {
                let placed = PlanLayout.RoomLabel(roomID: room.id, center: c, rect: r, lines: l)
                if overlap < 0.5 { return placed }
                if fallback == nil { fallback = placed }
            }
            // Still crowded: smaller type, then no size line, then the short name.
            if nameSize - 1 >= floorSize {
                nameSize -= 1
                sizeSize = max(floorSize - 1, sizeSize - 1)
            } else if !dropSize {
                dropSize = true
            } else if !useShort && shortName != fullName {
                useShort = true
            } else {
                break
            }
        }
        if let fallback { return fallback }
        // Nowhere inside fits at all (a tiny room): centre it, smallest form.
        let l = lines(name: shortName, withSize: false)
        let size = LayoutGeometry.textSize(l)
        return PlanLayout.RoomLabel(roomID: room.id, center: centroid,
                                    rect: CGRect(x: centroid.x - size.width / 2, y: centroid.y - size.height / 2,
                                                 width: size.width, height: size.height),
                                    lines: l)
    }
}
