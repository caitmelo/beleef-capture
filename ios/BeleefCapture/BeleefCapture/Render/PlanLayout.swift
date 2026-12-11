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
        /// Radians clockwise: a name the user turned.
        var turn: CGFloat = 0
    }

    var roomLabels: [RoomLabel] = []

    func roomLabel(_ id: UUID) -> RoomLabel? { roomLabels.first { $0.roomID == id } }

    /// The same layout after the view was panned.
    func shifted(by d: CGPoint) -> PlanLayout {
        guard d != .zero else { return self }
        var out = self
        for i in out.roomLabels.indices {
            out.roomLabels[i].center = out.roomLabels[i].center + d
            out.roomLabels[i].rect = out.roomLabels[i].rect.offsetBy(dx: d.x, dy: d.y)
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
            if LayoutGeometry.segment(s.a, s.b, hits: r.insetBy(dx: -s.half - 2, dy: -s.half - 2)) { c += 400 }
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
    /// Places every room name and size so nothing overlaps. Measurements live inside rooms only.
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
            // A section switched off is named in the editor only.
            if room.isHiddenOnPlan && !options.editing { continue }
            let poly = floor.polygon(of: room)
            guard poly.count >= 3 else { continue }
            guard var placed = placeRoomLabel(room, poly: poly, floor: floor, vp: vp, style: style, options: options,
                                              obstacles: obstacles) else { continue }
            if let turn = room.nameTurn, abs(turn) > 0.01 {
                // Standing on its side, the block is as wide as it was tall. A turned name that would run out of
                // its room (and be cut by the walls, like "TAIRS") stays as it was placed, which fits.
                let quarter = abs(abs(turn).truncatingRemainder(dividingBy: Double.pi) - Double.pi / 2) < 0.4
                let r = placed.rect
                let turned = quarter
                    ? CGRect(x: placed.center.x - r.height / 2, y: placed.center.y - r.width / 2, width: r.height, height: r.width)
                    : r
                let screenPoly = poly.map { vp.screen($0) }
                let xs = screenPoly.map(\.x), ys = screenPoly.map(\.y)
                let roomBox = CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0,
                                     width: (xs.max() ?? 0) - (xs.min() ?? 0), height: (ys.max() ?? 0) - (ys.min() ?? 0))
                if !quarter || roomBox.insetBy(dx: -2, dy: -2).contains(turned) {
                    placed.turn = CGFloat(turn)
                    placed.rect = turned
                }
            }
            layout.roomLabels.append(placed)
            obstacles.rects.append(placed.rect.insetBy(dx: -2, dy: -2))
        }

        return layout
    }

    private static func baseObstacles(_ floor: Floor, vp: PlanViewport, style: PlanStyle, options: PlanDrawOptions) -> Obstacles {
        var o = Obstacles()
        // Walls.
        let exterior = exteriorWalls(floor)
        for wall in floor.walls where !wall.isDivider {
            guard case let (a, b)? = floor.ends(of: wall) else { continue }
            let drawn = CGFloat(drawnHalf(wall, exterior: exterior, style: style))
            o.segments.append(Obstacles.Segment(a: vp.screen(a), b: vp.screen(b), half: drawn * vp.scale, owner: wall.id))
        }
        // Fixtures and furniture that are shown.
        for icon in floor.icons where icon.isShown(fixtures: options.showFixtures, furniture: options.showFurniture) {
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
            switch op.drawnKind {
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
        // Every room is labelled. A room with no name yet shows what kind of room it is.
        let rawName = room.name.trimmingCharacters(in: .whitespaces).isEmpty ? room.kind.title : room.name
        let fullName = style.uppercaseLabels ? rawName.uppercased() : rawName
        let digits = rawName.filter(\.isNumber)
        // Too small for its name: the short form plans use (WC, LIN, ROBE, PTY, ENS, WIR, L'DRY).
        let shortRaw = RoomAbbreviations.short(for: rawName) ?? (room.kind.planLabel + (digits.isEmpty ? "" : " \(digits)"))
        let shortName = style.uppercaseLabels ? shortRaw.uppercased() : shortRaw
        let sizeText: String? = {
            guard options.showRoomSizes, room.showSize, let s = floor.size(of: room) else { return nil }
            return TemplateText.size(s.length, s.width, format: style.sizeFormat)
        }()
        var nameSize = fontSize(0.24 * style.labelScale, vp: vp, options: options)
        var sizeSize = fontSize(0.2 * style.labelScale, vp: vp, options: options)
        // The sheet can go smaller than the screen: it is printed and zoomed.
        let floorSize: CGFloat = options.editing ? 7 : 5

        func lines(name: String, withSize: Bool) -> [(String, UIFont, UIColor)] {
            // White lettering on a section's dark fill.
            var out: [(String, UIFont, UIColor)] = [(name, style.labelFont(nameSize),
                                                     room.isSection && !room.isHiddenOnPlan && !room.isOutdoorArea && !room.isVoid ? UIColor.white : style.label)]
            if withSize, let sizeText { out.append((sizeText, style.sizeFont(sizeSize), style.sizeText)) }
            // A raked ceiling is given low to high, never as one height.
            if options.showRoomSizes, let raked = room.rakedRange {
                out.append((KeptShapes.rakedText(raked), style.sizeFont(sizeSize), style.sizeText))
            }
            // On screen only: the exported sheet never marks a room.
            if options.markAssumed, room.isApproximate {
                out.append(("approx.", style.sizeFont(sizeSize), PlanRenderer.gapRed))
            }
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

        // Keep clear of the wall lines: the full drawn wall thickness plus a little air.
        let wallThickness = exteriorWallMetres / 2 * Double(style.wallScale)
        let inset = CGFloat(wallThickness) * vp.scale + 2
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

        // A long narrow room (a galley kitchen) has its name printed on its side at full size rather
        // than shrunk to fit across. Only when the user has not turned the name themselves.
        if room.nameTurn == nil {
            let l = lines(name: fullName, withSize: sizeText != nil)
            let flat = LayoutGeometry.textSize(l)
            if LabelTurn.turnsOnItsSide(roomWidth: Double(box.width), roomHeight: Double(box.height),
                                        textWidth: Double(flat.width), textHeight: Double(flat.height), margin: Double(inset)) {
                var bestTurned: (CGPoint, CGRect, CGFloat)?
                for j in 0...12 {
                    for i in 0...4 {
                        let c = CGPoint(x: box.minX + box.width * (0.3 + 0.1 * CGFloat(i)),
                                        y: box.minY + box.height * CGFloat(j) / 12)
                        let r = CGRect(x: c.x - flat.height / 2, y: c.y - flat.width / 2, width: flat.height, height: flat.width)
                        guard LayoutGeometry.polygon(screenPoly, contains: r.insetBy(dx: -inset, dy: -inset)) else { continue }
                        let score = obstacles.cost(r) + hypot(c.x - centroid.x, c.y - centroid.y) / reach * 20
                        if bestTurned == nil || score < bestTurned!.2 { bestTurned = (c, r, score) }
                    }
                }
                if let t = bestTurned, obstacles.cost(t.1) < 0.5 {
                    return PlanLayout.RoomLabel(roomID: room.id, center: t.0, rect: t.1, lines: l, turn: -CGFloat.pi / 2)
                }
            }
        }

        // A room's size is never dropped to make space: only the user hides it. The text shrinks, then
        // the name shortens, and if it is still crowded the label goes in the least crowded spot.
        var useShort = false
        let hasSize = sizeText != nil
        var fallback: (CGPoint, CGRect, CGFloat, [(String, UIFont, UIColor)])?
        while true {
            let l = lines(name: useShort ? shortName : fullName, withSize: hasSize)
            if case let (c, r, overlap)? = search(l) {
                if overlap < 0.5 { return PlanLayout.RoomLabel(roomID: room.id, center: c, rect: r, lines: l) }
                if fallback == nil || overlap <= fallback!.2 { fallback = (c, r, overlap, l) }
            }
            if nameSize - 1 >= floorSize {
                nameSize -= 1
                sizeSize = max(floorSize - 1, sizeSize - 1)
            } else if !useShort && shortName != fullName {
                useShort = true
            } else {
                break
            }
        }
        // A name is never left off, however small the room: it goes in the least crowded spot.
        if let f = fallback {
            return PlanLayout.RoomLabel(roomID: room.id, center: f.0, rect: f.1, lines: f.3)
        }
        // Too small for the text to fit inside at all: centre it at the smallest size so the measurement is still there.
        let l = lines(name: useShort ? shortName : fullName, withSize: hasSize)
        let size = LayoutGeometry.textSize(l)
        return PlanLayout.RoomLabel(roomID: room.id, center: centroid,
                                    rect: CGRect(x: centroid.x - size.width / 2, y: centroid.y - size.height / 2,
                                                 width: size.width, height: size.height),
                                    lines: l)
    }
}
