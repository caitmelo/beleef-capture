import SwiftUI
import UIKit

/// The interactive plan. Pinch to zoom, two fingers to pan; one finger depends on the tool.
struct PlanCanvas: UIViewRepresentable {
    @ObservedObject var model: EditorModel

    func makeUIView(context: Context) -> PlanCanvasView {
        let view = PlanCanvasView()
        view.model = model
        return view
    }

    func updateUIView(_ view: PlanCanvasView, context: Context) {
        view.model = model
        if view.lastFit != model.fitRequest || view.lastFloorID != model.floor.id {
            view.lastFit = model.fitRequest
            view.lastFloorID = model.floor.id
            view.fitToContent()
        }
        view.setNeedsDisplay()
    }
}

final class PlanCanvasView: UIView, UIGestureRecognizerDelegate {
    weak var model: EditorModel?
    var viewport = PlanViewport(scale: 40, offset: CGPoint(x: 40, y: 120))
    var lastFit = -1
    var lastFloorID: UUID?
    private var hasLaidOut = false

    private enum Drag {
        case pan(start: CGPoint)
        case vertex(UUID, grab: Point2)
        case icon(UUID, grab: Point2)
        case label(UUID, grab: Point2)
        case roomLabel(UUID, grab: Point2)
        case opening(UUID)
        case draw(start: Point2)
    }
    private var drag: Drag?
    private var draft: (Point2, Point2)?

    /// Where the text went on the last drawing. Reused while only panning, rebuilt when anything else changes.
    private(set) var layout: PlanLayout?
    private var layoutKey: LayoutKey?
    private var layoutOffset: CGPoint = .zero

    private struct LayoutKey: Equatable {
        var floor: Int
        var scale: CGFloat
        var template: PlanTemplate
        var fixtures: Bool
        var furniture: Bool
        var selection: PlanSelection?
        var editing: Bool
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .white
        isMultipleTouchEnabled = true
        contentMode = .redraw

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(onPinch(_:)))
        pinch.delegate = self
        addGestureRecognizer(pinch)

        let pan2 = UIPanGestureRecognizer(target: self, action: #selector(onPan2(_:)))
        pan2.minimumNumberOfTouches = 2
        pan2.delegate = self
        addGestureRecognizer(pan2)

        let pan1 = UIPanGestureRecognizer(target: self, action: #selector(onPan1(_:)))
        pan1.maximumNumberOfTouches = 1
        addGestureRecognizer(pan1)

        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
        addGestureRecognizer(tap)

        let hold = UILongPressGestureRecognizer(target: self, action: #selector(onHold(_:)))
        hold.minimumPressDuration = 0.45
        addGestureRecognizer(hold)
        pan1.require(toFail: hold)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if !hasLaidOut, bounds.width > 0 {
            hasLaidOut = true
            fitToContent()
        }
    }

    func fitToContent() {
        guard bounds.width > 0, let model else { return }
        guard let b = model.floor.bounds else {
            viewport = PlanViewport(scale: 40, offset: CGPoint(x: bounds.midX, y: bounds.midY))
            setNeedsDisplay()
            return
        }
        // Leave room above for a message, and below for the tallest state of the bottom stack:
        // the edit panel, or two rows of suggestions, the internal size line and the type bar.
        let rect = bounds.inset(by: UIEdgeInsets(top: 52, left: 10, bottom: 236, right: 10))
        viewport = PlanViewport.fit(min: b.min, max: b.max, in: rect, margin: 30)
        setNeedsDisplay()
    }

    /// Touch tolerance in metres.
    private var tol: Double { Double(22 / viewport.scale) }

    // MARK: Drawing

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), let model else { return }
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(bounds)
        drawGrid(ctx)
        var options = PlanDrawOptions.forProject(model.project)
        options.editing = true
        options.markGaps = true
        options.markAssumed = true
        options.selection = model.selection
        options.minimumFontSize = 9
        if model.tool == .section { options.draftBox = draft } else { options.draft = draft }
        let key = LayoutKey(floor: model.floor.hashValue, scale: viewport.scale, template: model.project.template,
                            fixtures: options.showFixtures, furniture: options.showFurniture,
                            selection: model.selection, editing: true)
        var reuse: PlanLayout?
        if let layout, layoutKey == key {
            reuse = layout.shifted(by: viewport.offset - layoutOffset)
        }
        let drawn = PlanRenderer.draw(model.floor, in: ctx, viewport: viewport, style: model.style, options: options,
                                      layout: reuse)
        layout = drawn
        layoutKey = key
        layoutOffset = viewport.offset
    }

    /// Faint one-metre grid.
    private func drawGrid(_ ctx: CGContext) {
        let step = viewport.scale
        guard step > 12 else { return }
        ctx.setStrokeColor(UIColor.black.withAlphaComponent(0.04).cgColor)
        ctx.setLineWidth(1)
        var x = viewport.offset.x.truncatingRemainder(dividingBy: step)
        while x < bounds.maxX {
            ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: bounds.maxY))
            x += step
        }
        var y = viewport.offset.y.truncatingRemainder(dividingBy: step)
        while y < bounds.maxY {
            ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: bounds.maxX, y: y))
            y += step
        }
        ctx.strokePath()
    }

    // MARK: Zoom and pan

    @objc private func onPinch(_ g: UIPinchGestureRecognizer) {
        guard g.numberOfTouches >= 2 || g.state == .ended else { return }
        let anchor = g.location(in: self)
        let before = viewport.plan(anchor)
        let newScale = min(max(viewport.scale * g.scale, 4), 600)
        viewport.scale = newScale
        let after = viewport.screen(before)
        viewport.offset = viewport.offset + (anchor - after)
        g.scale = 1
        setNeedsDisplay()
    }

    @objc private func onPan2(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self)
        viewport.offset = viewport.offset + t
        g.setTranslation(.zero, in: self)
        setNeedsDisplay()
    }

    // MARK: One finger

    @objc private func onPan1(_ g: UIPanGestureRecognizer) {
        guard let model else { return }
        let loc = g.location(in: self)
        let p = viewport.plan(loc)

        switch g.state {
        case .began:
            let start = viewport.plan(loc - g.translation(in: self))
            drag = beginDrag(at: start, model: model)
            if case .draw = drag {} else if case .pan = drag {} else { model.beginDrag() }
        case .changed:
            guard let drag else { return }
            switch drag {
            case .pan:
                viewport.offset = viewport.offset + g.translation(in: self)
                g.setTranslation(.zero, in: self)
            case .vertex(let id, let grab):
                // The end of a divider slides along the wall it sits on, so the wall stays straight.
                let target = model.floor.slidePoint(forDividerEnd: id, toward: p + grab)
                    ?? snapVertex(id, to: p + grab, floor: model.floor)
                model.dragEdit { $0.moveVertex(id, to: target) }
            case .icon(let id, let grab):
                model.dragEdit { f in
                    if let i = f.icons.firstIndex(where: { $0.id == id }) { f.icons[i].position = p + grab }
                }
            case .label(let id, let grab):
                model.dragEdit { f in
                    if let i = f.labels.firstIndex(where: { $0.id == id }) { f.labels[i].position = p + grab }
                }
            case .roomLabel(let id, let grab):
                model.dragEdit { f in
                    guard let i = f.rooms.firstIndex(where: { $0.id == id }) else { return }
                    f.rooms[i].labelOffset = p + grab - Geometry.centroid(f.polygon(of: f.rooms[i]))
                }
            case .opening(let id):
                model.dragEdit { f in
                    guard let i = f.openings.firstIndex(where: { $0.id == id }),
                          let w = f.wall(f.openings[i].wallID), case let (a, b)? = f.ends(of: w) else { return }
                    let len = a.distance(to: b)
                    let half = min(f.openings[i].width / 2, len / 2)
                    f.openings[i].offset = min(max(Geometry.projectedOffset(of: p, onto: a, b), half), len - half)
                }
            case .draw(let start):
                // A section is a box, so its far corner goes where the finger is, not square to the start.
                draft = (start, model.tool == .section ? snapPoint(p, floor: model.floor) : snapEnd(from: start, to: p, floor: model.floor))
            }
            setNeedsDisplay()
        case .ended, .cancelled, .failed:
            if case .draw(let start) = drag, case let (_, end)? = draft, g.state == .ended {
                commitDraw(from: start, to: end, model: model)
            } else if let drag {
                if case .pan = drag {} else { model.endDrag() }
            }
            drag = nil
            draft = nil
            setNeedsDisplay()
        default:
            break
        }
    }

    private func beginDrag(at p: Point2, model: EditorModel) -> Drag {
        let floor = model.floor
        switch model.tool {
        case .wall, .measure, .divider, .section:
            return .draw(start: snapPoint(p, floor: floor))
        case .door, .window:
            return .pan(start: viewport.screen(p))
        case .select:
            model.showPopover = false
            if let v = floor.nearestVertex(to: p, within: tol) {
                model.selection = .vertex(v.id)
                return .vertex(v.id, grab: v.position - p)
            }
            if let icon = hitIcon(p, floor) {
                model.selection = .icon(icon.id)
                return .icon(icon.id, grab: icon.position - p)
            }
            if let label = hitLabel(p, floor) {
                model.selection = .label(label.id)
                return .label(label.id, grab: label.position - p)
            }
            if let o = floor.nearestOpening(to: p, within: tol * 0.8) {
                model.selection = .opening(o.id)
                return .opening(o.id)
            }
            if let room = hitRoomLabel(p, floor) {
                model.selection = .room(room.id)
                return .roomLabel(room.id, grab: roomLabelPoint(room, floor) - p)
            }
            return .pan(start: viewport.screen(p))
        }
    }

    private func commitDraw(from start: Point2, to end: Point2, model: EditorModel) {
        guard start.distance(to: end) >= 0.1 else { return }
        if model.tool == .section {
            if let id = model.addSection(from: start, to: end) {
                model.tool = .select
                model.sizeTapped = false
                model.openPopover(for: .room(id), at: viewport.screen((start + end) / 2))
            }
            return
        }
        if model.tool == .divider {
            if let newRoom = model.splitRoom(from: start, to: end) {
                // Straight to naming the new part.
                model.tool = .select
                model.sizeTapped = false
                model.openPopover(for: .room(newRoom), at: viewport.screen((start + end) / 2))
            }
            return
        }
        if model.tool == .wall {
            var newID: UUID?
            model.edit { newID = $0.addWall(from: start, to: end, snap: self.tol * 0.6) }
            if let newID {
                // Straight into typing the exact length.
                model.tool = .select
                model.openPopover(for: .wall(newID), at: viewport.screen((start + end) / 2))
            }
        } else {
            let dim = DimensionLine(start: start, end: end)
            model.edit { $0.dimensions.append(dim) }
            model.tool = .select
            model.openPopover(for: .dimension(dim.id), at: viewport.screen((start + end) / 2))
        }
    }

    // MARK: Snapping

    /// Snaps to a nearby corner, or onto a nearby wall.
    private func snapPoint(_ p: Point2, floor: Floor) -> Point2 {
        if let v = floor.nearestVertex(to: p, within: tol) { return v.position }
        if let w = floor.nearestWall(to: p, within: tol * 0.6), case let (a, b)? = floor.ends(of: w) {
            return a + (b - a).normalized * Geometry.projectedOffset(of: p, onto: a, b)
        }
        return p
    }

    /// The end of a wall or measurement: corners first, then square to the page, then free.
    private func snapEnd(from start: Point2, to p: Point2, floor: Floor) -> Point2 {
        if let v = floor.nearestVertex(to: p, within: tol), v.position.distance(to: start) > 0.05 { return v.position }
        let d = p - start
        let angle = atan2(d.y, d.x)
        let quarter = Double.pi / 4
        let snapped = (angle / quarter).rounded() * quarter
        if abs(angle - snapped) < 6 * Double.pi / 180 {
            let len = d.length
            return start + Point2(cos(snapped), sin(snapped)) * len
        }
        return p
    }

    /// While dragging a corner, line it up with the corners it connects to.
    private func snapVertex(_ id: UUID, to p: Point2, floor: Floor) -> Point2 {
        let neighbours = floor.walls(touching: id).compactMap { w -> Point2? in
            floor.point(w.start == id ? w.end : w.start)
        }
        let t = Double(10 / viewport.scale)
        var out = p
        if let n = neighbours.min(by: { abs($0.x - p.x) < abs($1.x - p.x) }), abs(n.x - p.x) < t { out.x = n.x }
        if let n = neighbours.min(by: { abs($0.y - p.y) < abs($1.y - p.y) }), abs(n.y - p.y) < t { out.y = n.y }
        return out
    }

    // MARK: Tap

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        guard let model else { return }
        let p = viewport.plan(g.location(in: self))
        let wasOpen = model.panel != nil
        // The door and window tools: one tap on a wall puts it there.
        if model.tool == .door || model.tool == .window {
            let kind: AddKind = model.tool == .door ? .door : .window
            model.tool = .select
            model.add(kind, at: p, anchor: g.location(in: self))
            setNeedsDisplay()
            return
        }
        guard model.tool == .select else { return }
        let floor = model.floor
        // A red dot is picked and another is tapped: join the two.
        if case .vertex(let first)? = model.selection,
           let v = floor.nearestVertex(to: p, within: tol), v.id != first {
            let open = floor.openEnds
            if open.contains(where: { $0.vertexID == first }), open.contains(where: { $0.vertexID == v.id }) {
                model.joinGap(first, v.id)
                setNeedsDisplay()
                return
            }
        }
        let target: (PlanSelection, Point2)?
        if let v = floor.nearestVertex(to: p, within: tol * 0.7) {
            target = (.vertex(v.id), v.position)
        } else if let icon = hitIcon(p, floor) {
            target = (.icon(icon.id), icon.position)
        } else if let label = hitLabel(p, floor) {
            target = (.label(label.id), label.position)
        } else if let dim = hitDimension(p, floor) {
            let n = (dim.end - dim.start).normalized.perpendicular * dim.offset
            target = (.dimension(dim.id), (dim.start + dim.end) / 2 + n)
        } else if let o = floor.nearestOpening(to: p, within: tol * 0.8), let c = floor.center(of: o) {
            target = (.opening(o.id), c)
        } else if let w = hitWallOrLength(p, floor), case let (a, b)? = floor.ends(of: w) {
            target = (.wall(w.id), (a + b) / 2)
        } else if let r = hitRoomLabel(p, floor) ?? floor.room(containing: p) {
            // Tapping the size (the lower line of the label) opens it ready to type over.
            model.sizeTapped = false
            if let layout, let label = layout.roomLabels.first(where: { $0.roomID == r.id }), label.lines.count >= 2 {
                let sp = viewport.screen(p)
                model.sizeTapped = label.rect.insetBy(dx: -8, dy: -8).contains(sp) && sp.y >= label.rect.midY
            }
            target = (.room(r.id), roomLabelPoint(r, floor))
        } else {
            target = nil
        }
        if case let (sel, at)? = target, !(wasOpen && isRoomBackground(sel, p, floor)) {
            model.openPopover(for: sel, at: viewport.screen(at))
        } else {
            // An empty spot closes the panel.
            model.closePanel()
        }
        setNeedsDisplay()
    }

    @objc private func onHold(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, let model, model.tool == .select else { return }
        let loc = g.location(in: self)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        model.openAddMenu(at: viewport.plan(loc), screen: loc)
        setNeedsDisplay()
    }

    /// A tap on a room's floor rather than on its name. With a panel open, that just closes it.
    private func isRoomBackground(_ sel: PlanSelection, _ p: Point2, _ floor: Floor) -> Bool {
        guard case .room = sel else { return false }
        return hitRoomLabel(p, floor) == nil
    }

    /// Where a room's name is drawn, in plan metres.
    private func roomLabelPoint(_ room: Room, _ floor: Floor) -> Point2 {
        if let placed = layout?.roomLabel(room.id) { return viewport.plan(placed.center) }
        return Geometry.centroid(floor.polygon(of: room)) + room.labelOffset
    }

    /// A room's name and size, where the layout drew them.
    private func hitRoomLabel(_ p: Point2, _ floor: Floor) -> Room? {
        if let layout {
            let sp = viewport.screen(p)
            guard let hit = layout.roomLabels.first(where: { $0.rect.insetBy(dx: -8, dy: -8).contains(sp) }) else { return nil }
            return floor.rooms.first { $0.id == hit.roomID }
        }
        return floor.rooms.first { room in
            let c = roomLabelPoint(room, floor)
            let halfW = max(0.6, Double(room.name.count) * 0.09) + tol * 0.3
            return abs(p.x - c.x) <= halfW && abs(p.y - c.y) <= 0.35 + tol * 0.3
        }
    }

    /// A wall near the tap.
    private func hitWallOrLength(_ p: Point2, _ floor: Floor) -> Wall? {
        floor.nearestWall(to: p, within: tol)
    }

    /// A fixture or piece of furniture that is showing. Ones hidden by the toggles can't be tapped.
    private func hitIcon(_ p: Point2, _ floor: Floor) -> PlacedIcon? {
        let showFixtures = model?.project.showFixtures ?? true, showFurniture = model?.project.showFurniture ?? true
        return floor.icons.last { icon in
            guard FixtureSymbols.isFurniture(icon.symbol) ? showFurniture : showFixtures else { return false }
            let d = p - icon.position
            let c = cos(-icon.rotation), s = sin(-icon.rotation)
            let local = Point2(d.x * c - d.y * s, d.x * s + d.y * c)
            return abs(local.x) <= icon.width / 2 + tol * 0.3 && abs(local.y) <= icon.depth / 2 + tol * 0.3
        }
    }

    private func hitLabel(_ p: Point2, _ floor: Floor) -> TextLabel? {
        floor.labels.last { label in
            let halfWidth = Double(label.text.count) * label.size * 0.35 + tol * 0.3
            return abs(p.x - label.position.x) <= halfWidth && abs(p.y - label.position.y) <= label.size + tol * 0.3
        }
    }

    private func hitDimension(_ p: Point2, _ floor: Floor) -> DimensionLine? {
        floor.dimensions.first { d in
            let n = (d.end - d.start).normalized.perpendicular * d.offset
            return Geometry.distance(from: p, toSegment: d.start + n, d.end + n) <= tol * 0.7
        }
    }
}
