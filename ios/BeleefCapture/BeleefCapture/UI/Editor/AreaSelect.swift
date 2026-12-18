import SwiftUI

/// "+" → Select area on the floor plan: draw around an area with a finger, it becomes a neat
/// shape, and the type bar asks what goes there.
extension EditorModel {
    func startLasso() {
        closePanel()
        help = nil
        tool = .select
        area = nil
        lassoing = true
        show("Draw around the area with your finger.")
    }

    func cancelArea() {
        lassoing = false
        area = nil
    }

    /// The finger's path, in the canvas's own points.
    func finishLasso(_ screen: [CGPoint]) {
        lassoing = false
        let pts = screen.map { liveViewport.plan($0) }
        guard let result = ShapeRecognizer.recognise(pts) else {
            show("That was too small. To try again: Edit › Advanced editing › Add walls, doors, shapes…, then Select area.")
            return
        }
        // A shape far bigger than the plan (a stray big loop) is never kept: it would cover everything.
        let box = areaBox(result)
        let xs = floor.vertices.map(\.position.x), ys = floor.vertices.map(\.position.y)
        if let lx = xs.min(), let hx = xs.max(), let ly = ys.min(), let hy = ys.max(),
           box.width > (hx - lx) * 1.3 + 2 || box.height > (hy - ly) * 1.3 + 2 {
            show("That area is bigger than the plan. To try again: Edit › Advanced editing › Add walls, doors, shapes…, then Select area, and circle just the spot.")
            return
        }
        area = result
        show("What goes here? Type it below: a rug, an island bench, a void, a garage…")
    }

    /// The box around the selected area: middle, width, height and turn.
    private func areaBox(_ r: ShapeRecognizer.Result) -> (center: Point2, width: Double, height: Double, turn: Double, lo: Point2, hi: Point2) {
        switch r {
        case .rect(let c, let w, let h, let turn):
            return (c, w, h, turn, Point2(c.x - w / 2, c.y - h / 2), Point2(c.x + w / 2, c.y + h / 2))
        case .circle(let c, let radius):
            return (c, 2 * radius, 2 * radius, 0, Point2(c.x - radius, c.y - radius), Point2(c.x + radius, c.y + radius))
        case .ellipse(let c, let w, let h):
            return (c, w, h, 0, Point2(c.x - w / 2, c.y - h / 2), Point2(c.x + w / 2, c.y + h / 2))
        case .polygon(let pts), .line(let pts):
            let xs = pts.map(\.x), ys = pts.map(\.y)
            let lo = Point2(xs.min() ?? 0, ys.min() ?? 0), hi = Point2(xs.max() ?? 0, ys.max() ?? 0)
            return ((lo + hi) / 2, max(hi.x - lo.x, 0.1), max(hi.y - lo.y, 0.1), 0, lo, hi)
        }
    }

    /// Carries out what was typed about the selected area. Nil when no area is selected.
    func runArea(_ text: String) -> Bool? {
        guard let selected = area else { return nil }
        let typed = text.trimmingCharacters(in: .whitespaces)
        let t = typed.lowercased()
        guard !t.isEmpty else { return false }
        if t == "cancel" || t == "nothing" || t == "never mind" {
            area = nil
            return true
        }
        let box = areaBox(selected)
        func title(_ s: String) -> String { s.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ") }

        // Plain text on the plan.
        for lead in ["text ", "label ", "write "] where t.hasPrefix(lead) {
            let words = String(typed.dropFirst(lead.count))
            edit { $0.labels.append(TextLabel(text: words, position: box.center)) }
            area = nil
            show("Text added. Drag it to move it.")
            return true
        }

        // Areas that are part of the plan itself: a grey section with a name and no size.
        let sections = ["garage", "carport", "store", "storage", "void", "courtyard", "deck", "balcony", "terrace",
                        "verandah", "veranda", "patio", "porch", "alfresco", "workshop", "plant room"]
        if let word = sections.first(where: { t.contains($0) }) {
            var made: UUID?
            let name = title(word == "storage" ? "store" : word)
            edit { made = $0.addSection(from: box.lo, to: box.hi, name: name) }
            area = nil
            if made == nil {
                show("That area is too small for a section. Select a bigger one.")
                return true
            }
            show("\(name) added. Tap it to rename it or show its size.")
            return true
        }

        // Anything else is a drawn shape with its name on it.
        let match = YardWords.match(t)
        let form = match?.form ?? YardWords.form(in: t) ?? selected.form
        let symbol: String
        switch form {
        case .circle, .ellipse: symbol = "shape.ellipse"
        case .line: symbol = "shape.line"
        default: symbol = "shape.rect"
        }
        var name = match?.label ?? match?.kind.title ?? title(typed)
        for lead in ["add ", "a ", "an ", "put ", "the "] where name.lowercased().hasPrefix(lead) { name = title(String(name.dropFirst(lead.count))) }
        var icon = PlacedIcon(symbol: symbol, position: box.center, rotation: box.turn, width: box.width, depth: box.height)
        icon.fill = (match?.kind == .pool || match?.kind == .pond || match?.kind == .spa) ? "light" : "white"
        icon.outline = "thin"
        let nameSize = min(0.28, max(0.14, min(box.width, box.height) / 4))
        edit { f in
            f.icons.append(icon)
            if symbol != "shape.line" { f.labels.append(TextLabel(text: String(name.prefix(30)), position: box.center, size: nameSize)) }
        }
        area = nil
        show("\(String(name.prefix(30))) added. Tap it to pull its sides or turn it.")
        return true
    }

    /// Takes in what the background reading of the yard found, keeping anything changed here.
    func adoptYard() {
        guard let fresh = store.project(project.id) else { return }
        let mine = project.site
        var next = mine
        next.walkImage = fresh.site.walkImage
        next.walkScale = fresh.site.walkScale
        next.walkOrigin = fresh.site.walkOrigin
        next.yardPending = fresh.site.yardPending
        next.features = YardParser.merge(fresh.site.features.filter { !$0.isManual }, into: mine.features)
        if mine.source == .none, fresh.site.source != .none {
            next.source = fresh.site.source
            next.showOnPlan = fresh.site.showOnPlan
        }
        guard next != mine else { return }
        editProject { $0.site = next }
    }
}

/// Sits over the plan while an area is being drawn, and shows the area once it is.
struct AreaSelectOverlay: View {
    @ObservedObject var model: EditorModel
    @State private var stroke: [CGPoint] = []

    var body: some View {
        ZStack {
            if model.lassoing {
                Color.black.opacity(0.001)
                    .gesture(DragGesture(minimumDistance: 2)
                        .onChanged { stroke.append($0.location) }
                        .onEnded { _ in
                            let s = stroke
                            stroke = []
                            model.finishLasso(s)
                        })
                Path { p in
                    guard stroke.count > 1 else { return }
                    p.addLines(stroke)
                }
                .stroke(Color.blue, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .allowsHitTesting(false)
            } else if let area = model.area {
                outline(area)
                    .stroke(Color.blue, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                    .allowsHitTesting(false)
            }
        }
        .allowsHitTesting(model.lassoing)
    }

    private func outline(_ r: ShapeRecognizer.Result) -> Path {
        let vp = model.liveViewport
        var f: SiteFeature?
        f = YardShapes.feature(from: r, kind: .other)
        var path = Path()
        guard let pts = f?.polygon, pts.count >= 2 else { return path }
        path.addLines(pts.map { vp.screen($0) })
        if !(f?.isLine ?? false) { path.closeSubpath() }
        return path
    }
}

/// One line under the plan about the yard: being made, waiting, or found.
struct YardRow: View {
    @ObservedObject var model: EditorModel
    @ObservedObject private var yard = YardBuilder.shared
    @ObservedObject private var net = Connectivity.shared
    var open: () -> Void

    var body: some View {
        Group {
            if let busy = yard.status[model.project.id] {
                row(symbol: "leaf", text: busy, chevron: false)
            } else if let waiting = YardText.waiting(model.project.site.yardPending) {
                Button(action: open) {
                    row(symbol: model.project.site.yardPending == "offline" ? "wifi.slash" : "leaf", text: waiting, chevron: true)
                }
                .buttonStyle(.plain)
            } else if model.project.site.features.contains(where: { $0.check == true }), let found = YardText.found(model.project.site) {
                Button(action: open) { row(symbol: "leaf", text: found + " · Check", chevron: true) }.buttonStyle(.plain)
            }
        }
        // A yard that was waiting for a connection is read as soon as there is one.
        .onAppear { retry() }
        .onChange(of: net.cameBack) { _, _ in retry() }
    }

    private func retry() {
        guard model.project.site.yardPending == "offline", Connectivity.isOnline else { return }
        model.saveNow()
        yard.run(model.project.id, store: model.store)
    }

    private func row(symbol: String, text: String, chevron: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
            Text(text).fixedSize(horizontal: false, vertical: true)
            if chevron { Image(systemName: "chevron.right").font(.caption.weight(.semibold)) }
        }
        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color.white, in: Capsule())
        .overlay(Capsule().stroke(Theme.line))
    }
}
