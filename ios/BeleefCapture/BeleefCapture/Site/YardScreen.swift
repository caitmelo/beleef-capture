import SwiftUI
import UIKit

/// The yard, as layers: the lot, the satellite or drone image, the picture made from the walk, and
/// the shapes drawn from them. Select an area with a finger and type what it is; tap any shape to
/// mould it. Everything here ends up on the site plan beside the floor plan.
struct YardScreen: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var yard = YardBuilder.shared
    @ObservedObject private var net = Connectivity.shared

    @State private var site = SitePlan()
    @State private var loaded = false
    @State private var selected: UUID?
    @State private var naming: UUID?
    @State private var lasso = false
    @State private var text = ""
    @State private var note: String?
    @State private var thinking = false
    @FocusState private var typing: Bool

    private var id: UUID { model.project.id }
    private var feature: SiteFeature? { selected.flatMap { s in site.features.first { $0.id == s } } }
    private var hidden: Set<String> { Set(site.hiddenLayers ?? []) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                YardCanvas(site: $site, selected: $selected, lasso: $lasso,
                           house: SiteRenderer.house(model.project), others: SiteRenderer.others(model.project),
                           template: model.project.template == .mono ? .mono : .colour,
                           photo: hidden.contains("photo") ? nil : model.siteImage,
                           walk: hidden.contains("walk") ? nil : model.store.walkImage(model.project),
                           onDrawn: drawn, onEdited: { commit() })
                    .background(Color.white)
                VStack(spacing: 10) {
                    statusRow
                    layerRow
                    if let f = feature {
                        ShapePanel(feature: f, naming: naming == f.id, change: change, remove: { remove(f.id) })
                    } else {
                        Text(lasso ? "Draw around the area with your finger. It becomes a neat shape."
                             : "Tap Select, draw around an area, then type what it is. Or tap a shape to change it.")
                            .font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let note {
                        Text(note).font(.footnote).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    typeBar
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 8)
                .background(Theme.paper)
            }
            .background(Theme.paper)
            .navigationTitle("Yard")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { commit(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Toggle("On the sheet", isOn: Binding(get: { site.showOnPlan && site.source != .none }, set: { on in
                        site.showOnPlan = on
                        if on, site.source == .none { site.source = .walk }
                        commit()
                    }))
                    .toggleStyle(.button)
                    .font(.footnote)
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            site = model.project.site
        }
        .onReceive(NotificationCenter.default.publisher(for: .yardChanged)) { n in
            guard (n.object as? UUID) == id, let fresh = model.store.project(id) else { return }
            // A reading finished while this screen was open: take its shapes, keep what was done here.
            site.walkImage = fresh.site.walkImage
            site.walkScale = fresh.site.walkScale
            site.walkOrigin = fresh.site.walkOrigin
            site.yardPending = fresh.site.yardPending
            site.features = YardParser.merge(fresh.site.features.filter { !$0.isManual }, into: site.features)
            if site.source == .none { site.source = fresh.site.source }
            commit()
        }
        .onChange(of: net.cameBack) { _, _ in
            if site.yardPending == "offline" { yard.run(id, store: model.store) }
        }
    }

    // MARK: Rows

    @ViewBuilder
    private var statusRow: some View {
        if let line = yard.status[id] {
            HStack(spacing: 8) {
                ProgressView()
                Text(line).font(.footnote).foregroundStyle(Theme.muted)
                Spacer()
            }
        } else if let waiting = YardText.waiting(site.yardPending) {
            HStack(spacing: 8) {
                Image(systemName: site.yardPending == "offline" ? "wifi.slash" : "exclamationmark.circle")
                    .foregroundStyle(Theme.muted)
                Text(waiting).font(.footnote).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if ProjectStore.hasOutdoor(id) {
                    Button("Try again") { commit(); yard.run(id, store: model.store, reread: true) }.font(.footnote.weight(.semibold))
                }
            }
        } else if ProjectStore.hasOutdoor(id), site.walkImage != nil {
            HStack {
                Text(YardText.found(site) ?? "Nothing found in the yard yet.").font(.footnote).foregroundStyle(Theme.muted)
                Spacer()
                Button("Read the yard again") { commit(); yard.run(id, store: model.store, reread: true) }
                    .font(.footnote.weight(.semibold))
                    .disabled(!Connectivity.isOnline)
            }
        }
    }

    private var layerRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    lasso.toggle()
                    if lasso { selected = nil; naming = nil; note = nil }
                } label: {
                    Label(lasso ? "Drawing…" : "Select", systemImage: "lasso")
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(lasso ? Color.white : Theme.ink)
                        .padding(.horizontal, 14).frame(height: 36)
                        .background(lasso ? Theme.ink : Color.white, in: Capsule())
                        .overlay(Capsule().stroke(Color(white: 0.84)))
                }
                layerChip("Shapes", "shapes", available: true)
                layerChip("Walk picture", "walk", available: site.walkImage != nil)
                layerChip(site.source == .photo ? "Drone photo" : "Satellite", "photo", available: model.siteImage != nil)
                layerChip("Lot", "lot", available: site.hasTracedBoundary)
            }
        }
    }

    @ViewBuilder
    private func layerChip(_ title: String, _ key: String, available: Bool) -> some View {
        if available {
            let on = !hidden.contains(key)
            Button {
                var h = hidden
                if on { h.insert(key) } else { h.remove(key) }
                site.hiddenLayers = h.isEmpty ? nil : h.sorted()
                commit()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: on ? "eye" : "eye.slash").font(.system(.caption))
                    Text(title).font(.system(.subheadline))
                }
                .foregroundStyle(on ? Theme.ink : Theme.muted)
                .padding(.horizontal, 12).frame(height: 36)
                .background(Color.white.opacity(on ? 1 : 0.5), in: Capsule())
                .overlay(Capsule().stroke(Color(white: 0.84)))
            }
        }
    }

    private var typeBar: some View {
        HStack(spacing: 8) {
            TextField(naming != nil ? "What goes here?" : (selected != nil ? "Type a change: make this oval, add a border…" : "Add a pool, a garden bed, pavers…"),
                      text: $text)
                .font(.system(.subheadline))
                .focused($typing)
                .submitLabel(.done)
                .autocorrectionDisabled()
                .onSubmit(run)
            if thinking { ProgressView() }
            Button(action: run) {
                Image(systemName: "arrow.up")
                    .font(.system(.subheadline, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(text.trimmingCharacters(in: .whitespaces).isEmpty ? Color(white: 0.74) : Theme.ink, in: Circle())
            }
            .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.leading, 18).padding(.trailing, 6)
        .frame(height: 52)
        .background(Color.white, in: Capsule())
        .overlay(Capsule().stroke(Color(white: 0.84)))
    }

    // MARK: Changes

    private func commit() {
        let s = site
        guard s != model.project.site else { return }
        model.editProject { $0.site = s }
    }

    private func update(_ id: UUID, _ change: (inout SiteFeature) -> Void) {
        guard let i = site.features.firstIndex(where: { $0.id == id }) else { return }
        change(&site.features[i])
        site.features[i].isManual = true
        site.features[i].check = nil
        commit()
    }

    private func change(_ change: (inout SiteFeature) -> Void) {
        guard let selected else { return }
        update(selected, change)
        if naming == selected, let f = feature, f.kind != .other { naming = nil }
    }

    private func remove(_ id: UUID) {
        site.features.removeAll { $0.id == id }
        selected = nil
        naming = nil
        commit()
    }

    /// A finger-drawn outline, in plan metres, becomes a neat shape waiting for a name.
    private func drawn(_ points: [Point2]) {
        lasso = false
        guard let result = ShapeRecognizer.recognise(points) else {
            note = "That was too small to make a shape. Draw around the area again."
            return
        }
        guard let f = YardShapes.feature(from: result, kind: .other) else { return }
        site.features.append(f)
        selected = f.id
        naming = f.id
        note = nil
        typing = true
        commit()
    }

    private func run() {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return }
        note = nil
        if let selected {
            let fresh = naming == selected
            // A shape just drawn is being named; an existing one is being changed.
            if fresh, let m = YardWords.match(typed) {
                apply(m, to: selected, typed: typed)
            } else if let command = ShapeCommand.parse(typed) {
                if command == .remove { remove(selected) } else { update(selected) { command.apply(to: &$0) } }
                naming = nil
            } else if let m = YardWords.match(typed) {
                apply(m, to: selected, typed: typed)
            } else {
                askAI(typed, for: selected)
                return
            }
            text = ""
            typing = false
            return
        }
        // Nothing selected: "add a pool" puts one in the middle to drag into place.
        if let m = YardWords.match(typed) {
            let at = YardShapes.middle(site: site, house: SiteRenderer.house(model.project))
            var f = SiteFeature.make(kind: m.kind, form: m.form ?? (m.kind == .tree ? .circle : .rect), center: at,
                                     width: m.kind == .pool ? 6 : 3, height: m.kind == .pool ? 3 : 2, label: m.label, border: m.border)
            if m.kind == .tree { f = SiteFeature(kind: .tree, center: at, radius: 1.5, isManual: true) }
            if m.kind == .fence || m.kind == .retainingWall {
                f = SiteFeature.make(kind: m.kind, points: [at - Point2(2, 0), at + Point2(2, 0)], line: true)
            }
            site.features.append(f)
            selected = f.id
            text = ""
            typing = false
            note = "\(m.kind.title) added. Drag it into place and pull its sides to size it."
            commit()
        } else {
            note = "Tap Select and draw around the area first, or tap a shape, then type what it is."
        }
    }

    private func apply(_ m: YardWords.Match, to id: UUID, typed: String) {
        update(id) { f in
            f.kind = m.kind
            if let label = m.label { f.label = label }
            if let form = m.form, !f.isLine { f.setForm(form) }
            if let border = m.border { f.border = border > 0 ? border : nil }
            if (m.kind == .fence || m.kind == .retainingWall), !f.isLine { f.setForm(.line) }
        }
        naming = nil
        note = "\(m.kind.title). Pull the round grips to change its size."
    }

    /// Words the phone doesn't know go to the AI; with no connection the words become the shape's name.
    private func askAI(_ typed: String, for id: UUID) {
        thinking = true
        Task {
            let m = await YardTracer.describe(typed)
            thinking = false
            if let m {
                apply(m, to: id, typed: typed)
            } else {
                update(id) { $0.label = String(typed.prefix(30)); $0.showLabel = true }
                naming = nil
                note = "Named it \"\(typed.prefix(30))\". Pick what kind of thing it is below."
            }
            text = ""
            typing = false
        }
    }
}

/// Shared helpers for turning a recognised outline into a shape.
enum YardShapes {
    static func feature(from result: ShapeRecognizer.Result, kind: SiteFeatureKind) -> SiteFeature? {
        switch result {
        case .rect(let c, let w, let h, let turn):
            guard w > 0.15, h > 0.15 else { return nil }
            return SiteFeature.make(kind: kind, form: .rect, center: c, width: w, height: h, turn: turn)
        case .circle(let c, let r):
            guard r > 0.1 else { return nil }
            return SiteFeature.make(kind: kind, form: .circle, center: c, width: 2 * r, height: 2 * r)
        case .ellipse(let c, let w, let h):
            return SiteFeature.make(kind: kind, form: .ellipse, center: c, width: w, height: h)
        case .polygon(let pts):
            guard Geometry.area(pts) > 0.05 else { return nil }
            return SiteFeature.make(kind: kind, points: pts, line: false)
        case .line(let pts):
            return SiteFeature.make(kind: kind == .other ? .fence : kind, points: pts, line: true)
        }
    }

    /// Somewhere sensible to drop a new shape: beside the house, inside the block.
    static func middle(site: SitePlan, house: Floor?) -> Point2 {
        if let b = house?.bounds { return Point2((b.min.x + b.max.x) / 2, b.max.y + 3) }
        return site.center
    }

    static let kinds: [SiteFeatureKind] = [.pool, .garden, .lawn, .pavers, .paving, .deck, .concrete, .gravel, .driveway, .path,
                                           .pond, .spa, .shed, .cabana, .pergola, .hedge, .fence, .retainingWall, .tank,
                                           .clothesline, .building, .other]
}

/// The one panel for a selected yard shape: what it is, its outline, its size, its edge and its name.
struct ShapePanel: View {
    var feature: SiteFeature
    var naming: Bool
    var change: ((inout SiteFeature) -> Void) -> Void
    var remove: () -> Void

    @State private var width = ""
    @State private var height = ""
    @State private var name = ""
    @State private var edge = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(naming ? "NEW AREA" : feature.kind.title.uppercased())
                    .font(.system(.caption, weight: .semibold)).foregroundStyle(Theme.muted)
                if feature.check == true {
                    Text("Check this one").font(.system(.caption, weight: .semibold))
                        .foregroundStyle(Color(red: 0.70, green: 0.15, blue: 0.12))
                    Button("Looks right") { change { $0.check = nil } }.font(.system(.caption, weight: .semibold))
                }
                Spacer()
                Button("Remove", role: .destructive, action: remove).font(.system(.footnote))
            }
            if !feature.isTree {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(YardShapes.kinds) { kind in
                            chip(kind.title, on: feature.kind == kind) {
                                change { f in
                                    f.kind = kind
                                    if (kind == .fence || kind == .retainingWall) != f.isLine, kind == .fence || kind == .retainingWall { f.setForm(.line) }
                                }
                            }
                        }
                    }
                }
            }
            if !feature.isTree, !feature.isLine {
                HStack(spacing: 6) {
                    ForEach([ShapeForm.rect, .ellipse, .circle, .polygon]) { form in
                        chip(form.title, on: feature.form == form) { change { $0.setForm(form) } }
                    }
                }
                HStack(spacing: 8) {
                    field("Width m", $width)
                    field("Height m", $height)
                    field("Border m", $edge)
                    Button("Set") {
                        let w = Double(width.replacingOccurrences(of: ",", with: ".")), h = Double(height.replacingOccurrences(of: ",", with: "."))
                        let b = Double(edge.replacingOccurrences(of: ",", with: "."))
                        change { f in
                            if let w, let h, w > 0, h > 0 { f.setSize(width: w, height: h) }
                            f.border = (b ?? 0) > 0 ? min(b ?? 0, 2) : nil
                        }
                    }
                    .font(.system(.subheadline, weight: .semibold))
                    .padding(.horizontal, 12).frame(height: 36)
                    .background(Theme.ink, in: Capsule()).foregroundStyle(.white)
                }
            }
            HStack(spacing: 6) {
                TextField(feature.kind.defaultLabel ?? "Name (optional)", text: $name)
                    .font(.system(.subheadline)).padding(.horizontal, 10).frame(height: 36)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(white: 0.87)))
                    .onSubmit { let n = name; change { $0.label = n.trimmingCharacters(in: .whitespaces).isEmpty ? nil : n } }
                chip(feature.labelShown ? "Hide name" : "Show name", on: false) { change { $0.showLabel = !($0.showLabel ?? true) } }
                if !feature.isTree {
                    chip("Turn", on: false) { change { $0.rotate(by: .pi / 12) } }
                    chip("Copy", on: false) { duplicate() }
                }
            }
        }
        .padding(12)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onAppear(perform: fill)
        .onChange(of: feature) { _, _ in fill() }
    }

    private func fill() {
        width = String(format: "%.2f", feature.width)
        height = String(format: "%.2f", feature.height)
        edge = (feature.border ?? 0) > 0 ? String(format: "%.2f", feature.border ?? 0) : ""
        name = feature.label ?? ""
    }

    /// A copy is made by the screen: this asks for it through a change that marks the shape.
    private func duplicate() {
        NotificationCenter.default.post(name: .yardDuplicate, object: feature.id)
    }

    private func chip(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(.footnote)).lineLimit(1)
                .foregroundStyle(on ? Color.white : Theme.ink)
                .padding(.horizontal, 11).frame(height: 32)
                .background(on ? Theme.ink : Color(white: 0.95), in: Capsule())
        }
    }

    private func field(_ label: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(.caption)).foregroundStyle(Theme.muted)
            TextField("0.00", text: text)
                .font(.system(.subheadline, weight: .semibold).monospacedDigit())
                .keyboardType(.decimalPad)
                .padding(.horizontal, 8).frame(height: 34)
                .background(Color(white: 0.96), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

extension Notification.Name {
    static let yardDuplicate = Notification.Name("beleef.yardDuplicate")
}

// MARK: The canvas

struct YardCanvas: UIViewRepresentable {
    @Binding var site: SitePlan
    @Binding var selected: UUID?
    @Binding var lasso: Bool
    var house: Floor?
    var others: [Floor]
    var template: PlanTemplate
    var photo: UIImage?
    var walk: UIImage?
    var onDrawn: ([Point2]) -> Void
    var onEdited: () -> Void

    func makeUIView(context: Context) -> YardCanvasView {
        let v = YardCanvasView()
        v.backgroundColor = .white
        v.host = self
        return v
    }

    func updateUIView(_ v: YardCanvasView, context: Context) {
        v.host = self
        v.setNeedsDisplay()
    }
}

final class YardCanvasView: UIView, UIGestureRecognizerDelegate {
    var host: YardCanvas?
    private var zoom: CGFloat = 1
    private var shift = CGPoint.zero
    private var stroke: [CGPoint] = []
    /// The block's own framing, fixed while a finger is down so a shape dragged past the edge doesn't
    /// rescale the drawing under it.
    private var frozen: PlanViewport?

    private enum Drag {
        case view(start: CGPoint)
        case move(UUID, last: Point2)
        case grip(UUID, Int)
        case corner(UUID, Int)
    }
    private var drag: Drag?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = true
        contentMode = .redraw
        let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        addGestureRecognizer(pan)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(onPinch(_:)))
        pinch.delegate = self
        addGestureRecognizer(pinch)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(onTap(_:))))
        NotificationCenter.default.addObserver(self, selector: #selector(onDuplicate(_:)), name: .yardDuplicate, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { false }

    private var drawingRect: CGRect { bounds.insetBy(dx: 10, dy: 10) }

    /// The site as shown: shapes hidden when that layer is off, the lot dropped when it is off.
    private var shown: SitePlan? {
        guard var s = host?.site else { return nil }
        let hidden = Set(s.hiddenLayers ?? [])
        if hidden.contains("shapes") { s.features = [] }
        if hidden.contains("lot") { s.boundary = [] }
        return s
    }

    /// Plan ↔ screen, with the user's zoom and drag on top of the block's own framing.
    private func viewport() -> PlanViewport? {
        guard let host else { return nil }
        let base: PlanViewport
        if let frozen {
            base = frozen
        } else if let fit = SiteRenderer.viewport(site: framing(host.site), house: host.house, others: host.others, in: drawingRect) {
            base = fit
        } else {
            return nil
        }
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        return PlanViewport(scale: base.scale * zoom,
                            offset: CGPoint(x: (base.offset.x - c.x) * zoom + c.x + shift.x, y: (base.offset.y - c.y) * zoom + c.y + shift.y))
    }

    /// The framing never depends on which layers are showing.
    private func framing(_ site: SitePlan) -> SitePlan { site }

    private func baseViewport() -> PlanViewport? {
        guard let host else { return nil }
        return frozen ?? SiteRenderer.viewport(site: host.site, house: host.house, others: host.others, in: drawingRect)
    }

    override func draw(_ rect: CGRect) {
        guard let host, let ctx = UIGraphicsGetCurrentContext(), let site = shown, let vp = viewport(), let base = baseViewport() else { return }
        // The drawn site, scaled and moved as the user has it.
        ctx.saveGState()
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        ctx.translateBy(x: c.x + shift.x, y: c.y + shift.y)
        ctx.scaleBy(x: zoom, y: zoom)
        ctx.translateBy(x: -c.x, y: -c.y)
        _ = base
        var framed = site
        // Keep the same framing as the full site even when a layer is hidden: with the lot hidden,
        // the block is drawn as the plain box around it.
        if framed.boundary.isEmpty, let lot = host.site.lot(houseBounds: SiteRenderer.bounds(house: host.house, others: host.others)) {
            let xs = lot.map(\.x), ys = lot.map(\.y)
            let lo = Point2(xs.min() ?? 0, ys.min() ?? 0), hi = Point2(xs.max() ?? 0, ys.max() ?? 0)
            framed.boundary = [lo, Point2(hi.x, lo.y), hi, Point2(lo.x, hi.y)]
        }
        SiteRenderer.draw(site: framed, house: host.house, others: host.others, template: host.template, in: drawingRect, ctx: ctx,
                          selected: nil, showCaption: false)
        ctx.restoreGState()

        // Pictures over the drawing, then the shapes' outlines over the pictures so they can be traced.
        UIGraphicsPushContext(ctx)
        var overPicture = false
        if let photo = host.photo, host.site.source == .satellite || host.site.source == .photo {
            var s = host.site
            s.showOnPlan = true
            ctx.saveGState()
            ctx.setAlpha(0.92)
            PlanRenderer.drawSite(s, image: photo, ctx: ctx, vp: vp, options: PlanDrawOptions())
            ctx.restoreGState()
            overPicture = true
        }
        if let walk = host.walk, let scale = host.site.walkScale, let origin = host.site.walkOrigin {
            let o = vp.screen(origin)
            let size = CGSize(width: walk.size.width * walk.scale * CGFloat(scale) * vp.scale,
                              height: walk.size.height * walk.scale * CGFloat(scale) * vp.scale)
            walk.draw(in: CGRect(origin: o, size: size), blendMode: .normal, alpha: 0.95)
            overPicture = true
        }
        if overPicture {
            ctx.setLineWidth(1.4)
            for f in site.features {
                ctx.setStrokeColor(UIColor.white.cgColor)
                outline(f, vp: vp, ctx: ctx)
                ctx.setLineWidth(3)
                ctx.strokePath()
                ctx.setStrokeColor(UIColor(white: 0.1, alpha: 1).cgColor)
                outline(f, vp: vp, ctx: ctx)
                ctx.setLineWidth(1.2)
                ctx.strokePath()
            }
            for floor in [host.house].compactMap({ $0 }) + host.others {
                guard let b = floor.bounds else { continue }
                let a = vp.screen(b.min), d = vp.screen(b.max)
                ctx.setStrokeColor(UIColor.white.cgColor)
                ctx.setLineWidth(2)
                ctx.stroke(CGRect(x: a.x, y: a.y, width: d.x - a.x, height: d.y - a.y))
            }
        }
        SiteRenderer.drawCheckMarks(site: site, vp: vp, ctx: ctx)

        // The selected shape: outline and grips.
        if let id = host.selected, let f = site.features.first(where: { $0.id == id }) {
            ctx.setStrokeColor(UIColor.systemBlue.cgColor)
            ctx.setLineWidth(2)
            ctx.setLineDash(phase: 0, lengths: [5, 3])
            outline(f, vp: vp, ctx: ctx)
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
            for g in grips(f) {
                let p = vp.screen(g)
                let r = CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16)
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fillEllipse(in: r)
                ctx.setStrokeColor(UIColor.systemBlue.cgColor)
                ctx.setLineWidth(2)
                ctx.strokeEllipse(in: r)
            }
        }

        // The finger's line while selecting an area.
        if stroke.count > 1 {
            let path = CGMutablePath()
            path.addLines(between: stroke)
            ctx.addPath(path)
            ctx.setStrokeColor(UIColor.systemBlue.cgColor)
            ctx.setLineWidth(2.5)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()
        }
        UIGraphicsPopContext()
    }

    private func outline(_ f: SiteFeature, vp: PlanViewport, ctx: CGContext) {
        if let c = f.center, let r = f.radius {
            let s = vp.screen(c), rr = CGFloat(r) * vp.scale
            ctx.addEllipse(in: CGRect(x: s.x - rr, y: s.y - rr, width: 2 * rr, height: 2 * rr))
        } else if f.isLine, f.polygon.count >= 2 {
            let path = CGMutablePath()
            path.addLines(between: f.polygon.map { vp.screen($0) })
            ctx.addPath(path)
        } else if f.polygon.count >= 3 {
            ctx.addPath(PlanRenderer.polygonPath(f.polygon, vp))
        }
    }

    /// Where a shape can be pulled: the middle of each side for a rectangle or oval, every corner
    /// for a freeform outline or a line, the edge for a tree.
    private func grips(_ f: SiteFeature) -> [Point2] {
        if let c = f.center, let r = f.radius { return [Point2(c.x + r, c.y)] }
        if let frame = f.frame, frame.count == 4 {
            let c = Point2(frame[0], frame[1]), w = frame[2] / 2, h = frame[3] / 2
            let a = f.turn ?? 0, cs = cos(a), sn = sin(a)
            func place(_ x: Double, _ y: Double) -> Point2 { Point2(c.x + x * cs - y * sn, c.y + x * sn + y * cs) }
            return [place(w, 0), place(0, h), place(-w, 0), place(0, -h)]
        }
        return f.polygon
    }

    // MARK: Touches

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        guard let host, let vp = viewport(), let site = shown else { return }
        let p = vp.plan(g.location(in: self))
        let slop = Double(14 / vp.scale)
        let hit = SiteRenderer.drawOrder(site.features).last { f in
            if let c = f.center, let r = f.radius { return c.distance(to: p) <= r }
            return f.hit(p, slop: slop)
        }
        host.selected = hit?.id
        setNeedsDisplay()
    }

    @objc private func onPinch(_ g: UIPinchGestureRecognizer) {
        if g.state == .changed {
            zoom = min(8, max(0.5, zoom * g.scale))
            g.scale = 1
            setNeedsDisplay()
        }
    }

    @objc private func onPan(_ g: UIPanGestureRecognizer) {
        guard let host else { return }
        let at = g.location(in: self)
        switch g.state {
        case .began:
            frozen = baseViewport()
            guard let vp = viewport() else { return }
            if host.lasso {
                stroke = [at]
                drag = nil
                return
            }
            let p = vp.plan(at)
            if let id = host.selected, let f = host.site.features.first(where: { $0.id == id }) {
                let gs = grips(f)
                if let i = gs.firstIndex(where: { hypot(vp.screen($0).x - at.x, vp.screen($0).y - at.y) < 22 }) {
                    drag = f.frame != nil || f.center != nil ? .grip(id, i) : .corner(id, i)
                    return
                }
                let inside = f.center.map { $0.distance(to: p) <= (f.radius ?? 0) } ?? f.hit(p, slop: Double(14 / vp.scale))
                if inside { drag = .move(id, last: p); return }
            }
            drag = .view(start: at)
        case .changed:
            guard let vp = viewport() else { return }
            if host.lasso {
                stroke.append(at)
                setNeedsDisplay()
                return
            }
            let p = vp.plan(at)
            if let current = drag {
                switch current {
                case .view(let start):
                    shift.x += at.x - start.x
                    shift.y += at.y - start.y
                    drag = .view(start: at)
                case .move(let id, let last):
                    edit(id) { $0.translate(by: p - last) }
                    drag = .move(id, last: p)
                case .grip(let id, let i):
                    edit(id) { Self.pull(&$0, grip: i, to: p) }
                case .corner(let id, let i):
                    edit(id) { f in if i < f.polygon.count { f.polygon[i] = p } }
                }
            }
            setNeedsDisplay()
        case .ended, .cancelled, .failed:
            if host.lasso, let vp = viewport() {
                let pts = stroke.map { vp.plan($0) }
                stroke = []
                frozen = nil
                setNeedsDisplay()
                if g.state == .ended { host.onDrawn(pts) }
                return
            }
            if let current = drag {
                var edited = true
                if case .view = current { edited = false }
                if edited { host.onEdited() }
            }
            drag = nil
            frozen = nil
            setNeedsDisplay()
        default:
            break
        }
    }

    private func edit(_ id: UUID, _ change: (inout SiteFeature) -> Void) {
        guard let host, let i = host.site.features.firstIndex(where: { $0.id == id }) else { return }
        var f = host.site.features[i]
        change(&f)
        f.isManual = true
        f.check = nil
        host.site.features[i] = f
    }

    /// Pulls one side of a rectangle or oval to the finger, keeping the opposite side where it is.
    static func pull(_ f: inout SiteFeature, grip: Int, to p: Point2) {
        if let c = f.center {
            f.radius = min(max(c.distance(to: p), 0.3), 12)
            return
        }
        guard var frame = f.frame, frame.count == 4 else { return }
        let a = f.turn ?? 0, cs = cos(a), sn = sin(a)
        let c = Point2(frame[0], frame[1])
        let d = p - c
        // The finger in the shape's own axes.
        let lx = d.x * cs + d.y * sn, ly = -d.x * sn + d.y * cs
        var w = frame[2], h = frame[3]
        var mx = 0.0, my = 0.0 // how far the middle moves, in the shape's axes
        if f.form == .circle {
            let r = max(0.15, d.length)
            frame[2] = 2 * r; frame[3] = 2 * r
            f.frame = frame
            f.rebuildOutline()
            return
        }
        switch grip {
        case 0: let nw = max(0.2, lx + w / 2); mx = (nw - w) / 2; w = nw
        case 2: let nw = max(0.2, w / 2 - lx); mx = -(nw - w) / 2; w = nw
        case 1: let nh = max(0.2, ly + h / 2); my = (nh - h) / 2; h = nh
        default: let nh = max(0.2, h / 2 - ly); my = -(nh - h) / 2; h = nh
        }
        frame[0] = c.x + mx * cs - my * sn
        frame[1] = c.y + mx * sn + my * cs
        frame[2] = w
        frame[3] = h
        f.frame = frame
        f.rebuildOutline()
    }

    @objc private func onDuplicate(_ n: Notification) {
        guard let host, let id = n.object as? UUID, let f = host.site.features.first(where: { $0.id == id }) else { return }
        var copy = f
        copy.id = UUID()
        copy.translate(by: Point2(1, 1))
        copy.isManual = true
        host.site.features.append(copy)
        host.selected = copy.id
        host.onEdited()
        setNeedsDisplay()
    }
}
