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
        // A wall's menu is open: the wall stays in view above it, moved or zoomed out only if it is hidden.
        if case .wall(let id)? = model.panel {
            let top = model.bottomStackTop
            if view.revealedWall != id || abs(view.revealedTop - top) > 8 {
                view.revealedWall = id
                view.revealedTop = top
                view.reveal(wall: id, above: top)
            }
        } else {
            view.revealedWall = nil
        }
        view.setNeedsDisplay()
    }
}

final class PlanCanvasView: UIView, UIGestureRecognizerDelegate {
    weak var model: EditorModel?
    var viewport = PlanViewport(scale: 40, offset: CGPoint(x: 40, y: 120))
    var lastFit = -1
    var lastFloorID: UUID?
    /// The wall last brought into view above its menu, and where the menu's top was then.
    var revealedWall: UUID?
    var revealedTop: CGFloat = 0
    private var hasLaidOut = false
    /// The one-finger drag, stopped when a second finger lands so a pinch only ever zooms.
    private weak var oneFinger: UIPanGestureRecognizer?

    private enum Drag {
        case pan(start: CGPoint)
        case vertex(UUID, grab: Point2)
        case icon(UUID, grab: Point2)
        case label(UUID, grab: Point2)
        case roomLabel(UUID, grab: Point2)
        case opening(UUID)
        case draw(start: Point2)
        /// A whole wall, moved sideways. `base` is the plan as the drag began; `from` is where the finger went down.
        case wall(UUID, base: Floor, from: Point2)
        /// One side of a fixture or built-in, stretched.
        case iconSide(UUID, alongWidth: Bool, positive: Bool)
        /// The round handle above a fixture, shape or text: dragged round to turn it.
        case iconTurn(UUID)
        case labelTurn(UUID)
        case roomTurn(UUID)
    }
    private var drag: Drag?
    private var draft: (Point2, Point2)?
    /// The line a dragged wall or corner has snapped onto, drawn while the finger is down.
    private var guide: (Point2, Point2)?
    private var wasSnapped = false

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
        oneFinger = pan1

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
        // the edit panel, or two rows of suggestions, the internal size line, the talk bar and the toolbar.
        let rect = bounds.inset(by: UIEdgeInsets(top: 52, left: 10, bottom: 280, right: 10))
        viewport = PlanViewport.fit(min: b.min, max: b.max, in: rect, margin: 30)
        setNeedsDisplay()
    }

    /// Moves the plan (and zooms out only if the wall is too long to fit) so the wall sits in the part of
    /// the canvas above the stack under the plan. Nothing moves when it is already in view.
    func reveal(wall id: UUID, above windowTop: CGFloat) {
        guard let model, bounds.height > 0, let wall = model.floor.wall(id),
              case let (a, b)? = model.floor.ends(of: wall) else { return }
        let coverTop = windowTop > 0 ? min(bounds.maxY, convert(CGPoint(x: 0, y: windowTop), from: nil).y) : bounds.maxY
        let visible = CGRect(x: 16, y: 56, width: bounds.width - 32, height: coverTop - 16 - 56)
        guard visible.width > 60, visible.height > 60 else { return }
        func box(_ vp: PlanViewport) -> CGRect {
            let pa = vp.screen(a), pb = vp.screen(b)
            return CGRect(x: min(pa.x, pb.x), y: min(pa.y, pb.y), width: abs(pa.x - pb.x), height: abs(pa.y - pb.y))
                .insetBy(dx: -14, dy: -14)
        }
        guard !visible.contains(box(viewport)) else { return }
        var vp = viewport
        let first = box(vp)
        let need = max(first.width / visible.width, first.height / visible.height)
        if need > 1 {
            // Zoomed out about the wall's middle, just enough for the whole wall.
            let mid = vp.screen((a + b) / 2)
            let scale = max(vp.scale / need, 1)
            vp.offset = CGPoint(x: mid.x - (mid.x - vp.offset.x) * scale / vp.scale, y: mid.y - (mid.y - vp.offset.y) * scale / vp.scale)
            vp.scale = scale
        }
        // The smallest move that brings it in.
        let r = box(vp)
        var dx: CGFloat = 0, dy: CGFloat = 0
        if r.minX < visible.minX { dx = visible.minX - r.minX } else if r.maxX > visible.maxX { dx = visible.maxX - r.maxX }
        if r.minY < visible.minY { dy = visible.minY - r.minY } else if r.maxY > visible.maxY { dy = visible.maxY - r.maxY }
        vp.offset = CGPoint(x: vp.offset.x + dx, y: vp.offset.y + dy)
        viewport = vp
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
        model.planScale = viewport.scale
        var options = PlanDrawOptions.forProject(model.project)
        options.editing = true
        // Red dots are never the default: the scan and the AI check settle every open end themselves.
        // They show while drawing, or when the to-fix list is open.
        options.markGaps = model.showingFixes || model.tool != .select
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
        model.liveViewport = viewport
        let drawn = PlanRenderer.draw(model.floor, in: ctx, viewport: viewport, style: model.style, options: options,
                                      layout: reuse)
        layout = drawn
        layoutKey = key
        layoutOffset = viewport.offset
        drawGuide(ctx)
        drawHandles(ctx, model: model)
    }

    /// A thin line through the walls or corners that are now level with each other.
    private func drawGuide(_ ctx: CGContext) {
        guard let guide else { return }
        ctx.saveGState()
        ctx.setStrokeColor(UIColor.systemBlue.withAlphaComponent(0.8).cgColor)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [6, 4])
        ctx.move(to: viewport.screen(guide.0))
        ctx.addLine(to: viewport.screen(guide.1))
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Round grips on the four sides of the selected fixture, and a grip on the selected wall.
    private func drawHandles(_ ctx: CGContext, model: EditorModel) {
        func grip(_ p: Point2) {
            let c = viewport.screen(p)
            let r = CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillEllipse(in: r)
            ctx.setStrokeColor(model.style.accent.cgColor)
            ctx.setLineWidth(2)
            ctx.strokeEllipse(in: r)
        }
        switch model.selection {
        case .icon(let id)?:
            guard let icon = model.floor.icons.first(where: { $0.id == id }) else { return }
            for h in model.floor.iconHandles(icon) { grip(h.point) }
            turnGrip(at: turnHandle(for: icon), from: icon.position, ctx: ctx)
        case .label(let id)?:
            guard let label = model.floor.labels.first(where: { $0.id == id }) else { return }
            turnGrip(at: turnHandle(for: label), from: label.position, ctx: ctx)
        case .room(let id)?:
            // A room's name can be turned too.
            guard let room = model.floor.rooms.first(where: { $0.id == id }) else { return }
            turnGrip(at: turnHandle(for: room, in: model.floor), from: roomLabelPoint(room, model.floor), ctx: ctx)
        case .wall(let id)?:
            guard let w = model.floor.wall(id), !w.isDivider, case let (a, b)? = model.floor.ends(of: w) else { return }
            // The whole run that will move is outlined, with its corners as small dots.
            let members = model.partOnly ? [id] : model.floor.run(of: id)
            ctx.saveGState()
            ctx.setStrokeColor(UIColor.black.withAlphaComponent(0.45).cgColor)
            ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            for m in members {
                guard let piece = model.floor.wall(m), case let (p, q)? = model.floor.ends(of: piece) else { continue }
                let off = (q - p).normalized.perpendicular * Double(7 / viewport.scale)
                for side in [1.0, -1.0] {
                    ctx.move(to: viewport.screen(p + off * side))
                    ctx.addLine(to: viewport.screen(q + off * side))
                }
                ctx.strokePath()
                for end in [p, q] {
                    let s = viewport.screen(end)
                    ctx.setFillColor(UIColor.black.cgColor)
                    ctx.fillEllipse(in: CGRect(x: s.x - 2.5, y: s.y - 2.5, width: 5, height: 5))
                }
            }
            ctx.restoreGState()
            moveHandle(at: (a + b) / 2, across: (b - a).normalized.perpendicular, ctx: ctx)
        default:
            break
        }
    }

    /// The handle in the middle of a selected wall: a round grip with an arrow each way it can move.
    private func moveHandle(at p: Point2, across n: Point2, ctx: CGContext) {
        let s = viewport.screen(p)
        let d = CGPoint(x: CGFloat(n.x), y: CGFloat(n.y))
        ctx.saveGState()
        let r = CGRect(x: s.x - 13, y: s.y - 13, width: 26, height: 26)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillEllipse(in: r)
        ctx.setStrokeColor(UIColor.black.cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: r)
        // The shaft, then a head at each end.
        ctx.move(to: CGPoint(x: s.x - d.x * 8, y: s.y - d.y * 8))
        ctx.addLine(to: CGPoint(x: s.x + d.x * 8, y: s.y + d.y * 8))
        for side in [CGFloat(1), CGFloat(-1)] {
            let tip = CGPoint(x: s.x + d.x * 8 * side, y: s.y + d.y * 8 * side)
            let back = CGPoint(x: s.x + d.x * 4 * side, y: s.y + d.y * 4 * side)
            ctx.move(to: CGPoint(x: back.x - d.y * 3.5, y: back.y + d.x * 3.5))
            ctx.addLine(to: tip)
            ctx.addLine(to: CGPoint(x: back.x + d.y * 3.5, y: back.y - d.x * 3.5))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Where the turn handle sits: a little beyond the top of the thing, along its own "up".
    private func turnHandle(for icon: PlacedIcon) -> Point2 {
        let up = Point2(sin(icon.rotation), -cos(icon.rotation))
        return icon.position + up * (icon.depth / 2 + Double(30 / viewport.scale))
    }

    private func turnHandle(for room: Room, in floor: Floor) -> Point2 {
        let turn = room.nameTurn ?? 0
        let up = Point2(sin(turn), -cos(turn))
        return roomLabelPoint(room, floor) + up * Double(46 / viewport.scale)
    }

    private func turnHandle(for label: TextLabel) -> Point2 {
        let up = Point2(sin(label.rotation), -cos(label.rotation))
        return label.position + up * (label.size + Double(30 / viewport.scale))
    }

    /// A round handle on a short stalk, with a curved arrow in it.
    private func turnGrip(at p: Point2, from centre: Point2, ctx: CGContext) {
        let s = viewport.screen(p), c = viewport.screen(centre)
        ctx.saveGState()
        ctx.setStrokeColor(UIColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setLineWidth(1)
        ctx.move(to: c)
        ctx.addLine(to: s)
        ctx.strokePath()
        let r = CGRect(x: s.x - 11, y: s.y - 11, width: 22, height: 22)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillEllipse(in: r)
        ctx.setStrokeColor(UIColor.black.cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: r)
        ctx.addArc(center: s, radius: 5, startAngle: -.pi * 0.9, endAngle: .pi * 0.4, clockwise: false)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// The angle a thing takes when its turn handle is dragged to `p`: snapped to 15° steps.
    private func turnAngle(centre: Point2, to p: Point2) -> Double {
        let d = p - centre
        guard d.length > 0.01 else { return 0 }
        let raw = atan2(d.x, -d.y)
        let step = Double.pi / 12
        return (raw / step).rounded() * step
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

    /// When the finger now on the plan first touched it.
    private var touchDownAt: TimeInterval = 0

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let t = touches.first { touchDownAt = t.timestamp }
        super.touchesBegan(touches, with: event)
    }

    // MARK: Zoom and pan

    @objc private func onPinch(_ g: UIPinchGestureRecognizer) {
        if g.state == .began, let pan = oneFinger, pan.state == .began || pan.state == .changed {
            // The first finger had started a drag: the pinch takes over, so nothing on the plan moves.
            pan.isEnabled = false
            pan.isEnabled = true
        }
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
            drag = beginDrag(at: start, model: model, heading: g.velocity(in: self))
            if case .draw = drag {} else if case .pan = drag {} else { model.beginDrag() }
        case .changed:
            guard let drag else { return }
            // Two fingers down: that's a pinch or a two-finger pan, not a drag.
            if g.numberOfTouches > 1 { return }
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
                    // Dragged well clear of its wall and onto another: it moves to that wall.
                    if Geometry.distance(from: p, toSegment: a, b) > 0.6,
                       let other = f.nearestWall(to: p, within: 0.45), other.id != w.id, !other.isDivider,
                       case let (c, d)? = f.ends(of: other), c.distance(to: d) >= f.openings[i].width + 0.1 {
                        let length = c.distance(to: d)
                        let half = f.openings[i].width / 2
                        f.openings[i].wallID = other.id
                        f.openings[i].offset = min(max(Geometry.projectedOffset(of: p, onto: c, d), half), length - half)
                        return
                    }
                    let len = a.distance(to: b)
                    let half = min(f.openings[i].width / 2, len / 2)
                    f.openings[i].offset = min(max(Geometry.projectedOffset(of: p, onto: a, b), half), len - half)
                }
            case .wall(let id, let base, let from):
                // Sideways only, so the wall stays parallel to where it was.
                guard let w = base.wall(id), case let (a, b)? = base.ends(of: w) else { break }
                let n = (b - a).normalized.perpendicular
                var offset = (p - from).dot(n)
                if let lined = base.wallAlignment(for: id, offset: offset, tolerance: Double(10 / viewport.scale)) {
                    offset = lined.offset
                    guide = lined.guide
                    if !wasSnapped { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                    wasSnapped = true
                } else {
                    guide = nil
                    wasSnapped = false
                }
                let part = model.partOnly
                model.dragEdit { f in
                    f = base
                    if part { f.moveWall(id, by: offset) } else { f.moveRun(id, by: offset) }
                }
            case .iconTurn(let id):
                model.dragEdit { f in
                    guard let i = f.icons.firstIndex(where: { $0.id == id }) else { return }
                    f.icons[i].rotation = self.turnAngle(centre: f.icons[i].position, to: p)
                }
            case .roomTurn(let id):
                let centre = model.floor.rooms.first { $0.id == id }.map { self.roomLabelPoint($0, model.floor) }
                model.dragEdit { f in
                    guard let centre, let i = f.rooms.firstIndex(where: { $0.id == id }) else { return }
                    let angle = self.turnAngle(centre: centre, to: p)
                    f.rooms[i].nameTurn = abs(angle) < 0.01 ? nil : angle
                }
            case .labelTurn(let id):
                model.dragEdit { f in
                    guard let i = f.labels.firstIndex(where: { $0.id == id }) else { return }
                    f.labels[i].rotation = self.turnAngle(centre: f.labels[i].position, to: p)
                }
            case .iconSide(let id, let alongWidth, let positive):
                var snapped = false
                model.dragEdit { f in
                    snapped = f.resizeIcon(id, alongWidth: alongWidth, positive: positive, to: p, snap: Double(10 / self.viewport.scale))
                }
                if snapped && !wasSnapped { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                wasSnapped = snapped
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
            guide = nil
            wasSnapped = false
            setNeedsDisplay()
        default:
            break
        }
    }

    private func beginDrag(at p: Point2, model: EditorModel, heading: CGPoint = .zero) -> Drag {
        let floor = model.floor
        switch model.tool {
        case .wall, .measure, .divider, .section:
            return .draw(start: snapPoint(p, floor: floor))
        case .door, .window, .opening:
            return .pan(start: viewport.screen(p))
        case .select:
            // The grips of whatever is selected come first: the turn handle, a fixture's sides, then a wall's body.
            if case .icon(let id)? = model.selection, let icon = floor.icons.first(where: { $0.id == id }),
               turnHandle(for: icon).distance(to: p) <= tol * 0.9 {
                return .iconTurn(id)
            }
            if case .label(let id)? = model.selection, let label = floor.labels.first(where: { $0.id == id }),
               turnHandle(for: label).distance(to: p) <= tol * 0.9 {
                return .labelTurn(id)
            }
            if case .room(let id)? = model.selection, let room = floor.rooms.first(where: { $0.id == id }),
               turnHandle(for: room, in: floor).distance(to: p) <= tol * 0.9 {
                return .roomTurn(id)
            }
            if case .icon(let id)? = model.selection, let icon = floor.icons.first(where: { $0.id == id }),
               let h = floor.iconHandles(icon).min(by: { $0.point.distance(to: p) < $1.point.distance(to: p) }),
               h.point.distance(to: p) <= tol * 0.9 {
                return .iconSide(id, alongWidth: h.alongWidth, positive: h.positive)
            }
            if case .wall(let id)? = model.selection, let w = floor.wall(id), !w.isDivider,
               case let (a, b)? = floor.ends(of: w),
               Geometry.distance(from: p, toSegment: a, b) <= tol,
               p.distance(to: a) > tol * 0.8, p.distance(to: b) > tol * 0.8 {
                return .wall(id, base: floor, from: p)
            }
            model.showPopover = false
            if let v = floor.nearestVertex(to: p, within: tol) {
                model.selection = .vertex(v.id)
                return .vertex(v.id, grab: v.position - p)
            }
            // A drag that starts on the body of a wall and heads across it moves the wall, with no
            // tap first. Along the wall, or from empty floor, it still pans the plan.
            if hitIcon(p, floor) == nil, hitLabel(p, floor) == nil, floor.nearestOpening(to: p, within: tol * 1.2) == nil,
               let w = floor.nearestWall(to: p, within: tol * 0.5), !w.isDivider, case let (a, b)? = floor.ends(of: w),
               p.distance(to: a) > tol, p.distance(to: b) > tol {
                let n = (b - a).normalized.perpendicular
                let speed = (heading.x * heading.x + heading.y * heading.y).squareRoot()
                // The finger has to rest on the wall for a moment first, so a quick pan across a wall
                // never moves it by accident.
                let held = ProcessInfo.processInfo.systemUptime - touchDownAt
                if held >= 0.15, speed > 1, abs(Double(heading.x) * n.x + Double(heading.y) * n.y) / Double(speed) > 0.8 {
                    model.selection = .wall(w.id)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    return .wall(w.id, base: floor, from: p)
                }
            }
            if let icon = hitIcon(p, floor) {
                model.selection = .icon(icon.id)
                return .icon(icon.id, grab: icon.position - p)
            }
            if let label = hitLabel(p, floor) {
                model.selection = .label(label.id)
                return .label(label.id, grab: label.position - p)
            }
            if let o = floor.nearestOpening(to: p, within: tol * 1.2) {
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

    /// While dragging a corner: keep the walls that meet at it straight (within about 8° they snap
    /// level or upright), then line it up with any other corner of the plan.
    private func snapVertex(_ id: UUID, to p: Point2, floor: Floor) -> Point2 {
        let neighbours = floor.walls(touching: id).compactMap { w -> Point2? in
            floor.point(w.start == id ? w.end : w.start)
        }
        let near = Double(10 / viewport.scale)
        let lean = tan(8 * Double.pi / 180)
        var out = p
        var snappedX: Point2?, snappedY: Point2?
        // A wall to a neighbour that is nearly upright or nearly level is made exactly so.
        for n in neighbours {
            let dx = abs(n.x - p.x), dy = abs(n.y - p.y)
            if snappedX == nil, dx < max(near, dy * lean) { out.x = n.x; snappedX = n }
            if snappedY == nil, dy < max(near, dx * lean) { out.y = n.y; snappedY = n }
        }
        // Otherwise line up with any other corner.
        for v in floor.vertices where v.id != id {
            if snappedX == nil, abs(v.position.x - p.x) < near * 0.7 { out.x = v.position.x; snappedX = v.position }
            if snappedY == nil, abs(v.position.y - p.y) < near * 0.7 { out.y = v.position.y; snappedY = v.position }
        }
        if let n = snappedY ?? snappedX {
            guide = (n, out)
            if !wasSnapped { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            wasSnapped = true
        } else {
            guide = nil
            wasSnapped = false
        }
        return out
    }

    // MARK: Tap

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        guard let model else { return }
        let p = viewport.plan(g.location(in: self))
        let wasOpen = model.panel != nil
        // The door and window tools: one tap on a wall puts it there.
        if model.tool == .door || model.tool == .window || model.tool == .opening {
            let kind: AddKind = model.tool == .door ? .door : (model.tool == .window ? .window : .opening)
            model.tool = .select
            model.add(kind, at: p, anchor: g.location(in: self))
            setNeedsDisplay()
            return
        }
        guard model.tool == .select else { return }
        let floor = model.floor
        // "Line up with…" is waiting for the wall to line up with.
        if let moving = model.liningUp {
            if let w = hitWallOrLength(p, floor), w.id != moving {
                model.lineUp(moving, with: w.id)
                model.selection = .wall(moving)
            } else {
                model.liningUp = nil
                model.show("Tap another wall to line up with it.")
            }
            setNeedsDisplay()
            return
        }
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
        } else if let o = floor.nearestOpening(to: p, within: tol * 1.2), let c = floor.center(of: o) {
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
        // Everything under the finger, so the panel can offer the others when things overlap.
        var under: [EditorModel.Under] = []
        if let icon = hitIcon(p, floor) {
            under.append(.init(selection: .icon(icon.id), title: FixtureSymbols.item(icon.symbol)?.title ?? "Fixture", at: viewport.screen(icon.position)))
        }
        if let label = hitLabel(p, floor) { under.append(.init(selection: .label(label.id), title: "Text", at: viewport.screen(label.position))) }
        if let o = floor.nearestOpening(to: p, within: tol * 1.2), let c = floor.center(of: o) {
            under.append(.init(selection: .opening(o.id), title: o.kind.title, at: viewport.screen(c)))
        }
        if let w = hitWallOrLength(p, floor), case let (a, b)? = floor.ends(of: w) {
            under.append(.init(selection: .wall(w.id), title: w.isDivider ? "Divider" : "Wall", at: viewport.screen((a + b) / 2)))
        }
        if let r = floor.room(containing: p) {
            under.append(.init(selection: .room(r.id), title: r.name.isEmpty ? r.kind.title : r.name, at: viewport.screen(roomLabelPoint(r, floor))))
        }
        model.under = under.count > 1 ? under : []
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
            guard icon.isShown(fixtures: showFixtures, furniture: showFurniture) else { return false }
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
