import Foundation

/// A thing drawn outside the house, or a free area on the plan, as a shape the user can mould:
/// a rectangle, an oval, a circle, a straight-edged outline, or a line (a fence).
/// It is a `SiteFeature` with a shape; the outline in `polygon` is always kept up to date so
/// drawing and hit testing need nothing else.
public typealias SiteShape = SiteFeature

public enum ShapeForm: String, CaseIterable, Identifiable, Sendable {
    case rect, ellipse, circle, polygon, line

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .rect: return "Rectangle"
        case .ellipse: return "Oval"
        case .circle: return "Circle"
        case .polygon: return "Freeform"
        case .line: return "Line"
        }
    }
}

public extension SiteFeature {
    var form: ShapeForm {
        if let shape, let f = ShapeForm(rawValue: shape) { return f }
        return .polygon
    }

    var isLine: Bool { form == .line }

    /// Whether the name is printed. Off only when the user hid it.
    var labelShown: Bool { showLabel ?? true }

    /// The box around the outline, with no turn: centre, width, height.
    var looseFrame: [Double] {
        if let frame, frame.count == 4 { return frame }
        let xs = polygon.map(\.x), ys = polygon.map(\.y)
        guard let lx = xs.min(), let hx = xs.max(), let ly = ys.min(), let hy = ys.max() else { return [0, 0, 1, 1] }
        return [(lx + hx) / 2, (ly + hy) / 2, max(hx - lx, 0.05), max(hy - ly, 0.05)]
    }

    var width: Double { looseFrame[2] }
    var height: Double { looseFrame[3] }

    /// A new shape with its outline made.
    static func make(kind: SiteFeatureKind, form: ShapeForm, center: Point2, width: Double, height: Double,
                     turn: Double = 0, label: String? = nil, border: Double? = nil) -> SiteFeature {
        var f = SiteFeature(kind: kind, label: label, isManual: true)
        f.shape = form.rawValue
        let side = form == .circle ? max(width, height) : width
        f.frame = [center.x, center.y, max(side, 0.05), max(form == .circle ? side : height, 0.05)]
        f.turn = turn
        f.border = border
        f.rebuildOutline()
        return f
    }

    /// A shape from a drawn outline (freeform or line).
    static func make(kind: SiteFeatureKind, points: [Point2], line: Bool, label: String? = nil) -> SiteFeature {
        var f = SiteFeature(kind: kind, polygon: points, label: label, isManual: true)
        f.shape = (line ? ShapeForm.line : ShapeForm.polygon).rawValue
        return f
    }

    /// Remakes `polygon` from the frame for a rectangle, oval or circle. Freeform and lines keep theirs.
    mutating func rebuildOutline() {
        guard let frame, frame.count == 4 else { return }
        let c = Point2(frame[0], frame[1]), w = frame[2] / 2, h = frame[3] / 2
        let a = turn ?? 0, cs = cos(a), sn = sin(a)
        func place(_ x: Double, _ y: Double) -> Point2 { Point2(c.x + x * cs - y * sn, c.y + x * sn + y * cs) }
        switch form {
        case .rect:
            polygon = [place(-w, -h), place(w, -h), place(w, h), place(-w, h)]
        case .ellipse, .circle:
            let n = 40
            polygon = (0..<n).map { i in
                let t = Double(i) / Double(n) * 2 * .pi
                return place(cos(t) * w, sin(t) * h)
            }
        case .polygon, .line:
            break
        }
    }

    /// Changes the kind of outline, keeping the place and size.
    mutating func setForm(_ new: ShapeForm) {
        let box = looseFrame
        switch new {
        case .rect, .ellipse:
            shape = new.rawValue
            frame = box
            rebuildOutline()
        case .circle:
            shape = new.rawValue
            let d = max(box[2], box[3])
            frame = [box[0], box[1], d, d]
            rebuildOutline()
        case .polygon:
            // The outline as it stands becomes corners to drag. An oval is thinned to 12 corners.
            if form == .ellipse || form == .circle {
                var kept: [Point2] = []
                var i = 0
                while i < polygon.count { kept.append(polygon[i]); i += max(1, polygon.count / 12) }
                polygon = kept
            }
            shape = new.rawValue
            frame = nil
            turn = nil
        case .line:
            shape = new.rawValue
            frame = nil
            turn = nil
        }
    }

    /// Sets the width and height. A freeform outline is stretched to fit.
    mutating func setSize(width w: Double, height h: Double) {
        let w = max(w, 0.05), h = max(h, 0.05)
        if var f = frame, f.count == 4 {
            f[2] = w
            f[3] = form == .circle ? w : h
            frame = f
            rebuildOutline()
            return
        }
        let box = looseFrame
        let sx = w / max(box[2], 1e-6), sy = h / max(box[3], 1e-6)
        polygon = polygon.map { Point2(box[0] + ($0.x - box[0]) * sx, box[1] + ($0.y - box[1]) * sy) }
    }

    /// Turns the shape about its middle, clockwise, by `angle` radians.
    mutating func rotate(by angle: Double) {
        if frame != nil {
            turn = (turn ?? 0) + angle
            rebuildOutline()
            return
        }
        let box = looseFrame
        let c = Point2(box[0], box[1]), cs = cos(angle), sn = sin(angle)
        polygon = polygon.map { p in
            let d = p - c
            return Point2(c.x + d.x * cs - d.y * sn, c.y + d.x * sn + d.y * cs)
        }
    }

    /// The outline moved in by `distance`, for drawing an edge band. Works for any convex-ish outline
    /// by pulling each corner toward the middle; exact for rectangles and ovals with a frame.
    func inset(by distance: Double) -> [Point2] {
        guard distance > 0 else { return polygon }
        if let frame, frame.count == 4, frame[2] > 2 * distance, frame[3] > 2 * distance {
            var inner = self
            inner.frame = [frame[0], frame[1], frame[2] - 2 * distance, frame[3] - 2 * distance]
            inner.rebuildOutline()
            return inner.polygon
        }
        let c = Geometry.centroid(polygon)
        return polygon.map { p in
            let d = p - c
            let l = d.length
            return l > distance * 1.5 ? c + d * ((l - distance) / l) : c + d * 0.3
        }
    }

    /// Length of a line shape, or the outline's perimeter.
    var lineLength: Double {
        guard polygon.count >= 2 else { return 0 }
        var total = 0.0
        for i in 1..<polygon.count { total += polygon[i - 1].distance(to: polygon[i]) }
        return total
    }

    /// Whether a plan point is on the shape. A line is hit within `slop` of it.
    func hit(_ p: Point2, slop: Double = 0.35) -> Bool {
        if isLine {
            guard polygon.count >= 2 else { return false }
            for i in 1..<polygon.count where Geometry.distance(from: p, toSegment: polygon[i - 1], polygon[i]) <= slop { return true }
            return false
        }
        return contains(p)
    }
}

/// Turns what the user typed about a selected area into a kind of thing. Runs on the phone.
public enum YardWords {
    public struct Match: Equatable, Sendable {
        public var kind: SiteFeatureKind
        public var label: String?
        public var form: ShapeForm?
        public var border: Double?
    }

    /// Words for each kind, longest first so "garden bed" wins over "bed".
    static let table: [(words: [String], kind: SiteFeatureKind, label: String?)] = [
        (["plunge pool"], .pool, "Plunge Pool"),
        (["swimming pool", "pool"], .pool, nil),
        (["spa", "jacuzzi", "hot tub"], .spa, nil),
        (["pond", "water feature", "fountain"], .pond, nil),
        (["garden bed", "garden", "planter", "veggie patch", "vegetable patch", "flower bed", "plants"], .garden, nil),
        (["hedge", "hedging"], .hedge, nil),
        (["lawn", "grass", "turf"], .lawn, nil),
        (["pavers", "paver"], .pavers, nil),
        (["paving", "paved", "patio", "courtyard", "tiles", "tiled"], .paving, nil),
        (["deck", "decking"], .deck, nil),
        (["concrete", "slab"], .concrete, nil),
        (["gravel", "pebbles", "stones"], .gravel, nil),
        (["driveway", "drive", "carport"], .driveway, nil),
        (["path", "pathway", "footpath", "stepping stones"], .path, nil),
        (["retaining wall", "retaining"], .retainingWall, nil),
        (["fence", "fencing", "gate"], .fence, nil),
        (["shed", "garden shed"], .shed, nil),
        (["cabana", "gazebo", "pool house"], .cabana, nil),
        (["pergola", "awning", "shade sail"], .pergola, nil),
        (["tank", "water tank", "rainwater tank"], .tank, nil),
        (["clothesline", "clothes line", "washing line"], .clothesline, nil),
        (["tree", "palm"], .tree, nil),
        (["granny flat", "studio", "garage", "building"], .building, nil),
    ]

    /// Nil when nothing in the text is a known thing.
    public static func match(_ text: String) -> Match? {
        let t = " " + text.lowercased().replacingOccurrences(of: "-", with: " ") + " "
        var best: (len: Int, kind: SiteFeatureKind, label: String?, word: String)?
        for row in table {
            for w in row.words where t.contains(" " + w + " ") || t.contains(" " + w + "s ") || t.contains(" " + w + ",") || t.contains(" " + w + ".") {
                if best == nil || w.count > best!.len { best = (w.count, row.kind, row.label, w) }
            }
        }
        guard let best else { return nil }
        var label = best.label
        if best.kind == .building {
            label = best.word.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
        return Match(kind: best.kind, label: label, form: form(in: t), border: border(in: t))
    }

    /// "oval", "round", "rectangular" in the text.
    public static func form(in text: String) -> ShapeForm? {
        let t = text.lowercased()
        if t.contains("oval") || t.contains("ellip") { return .ellipse }
        if t.contains("circle") || t.contains("circular") || t.contains("round") { return .circle }
        if t.contains("rectang") || t.contains("square") { return .rect }
        if t.contains("freeform") || t.contains("free form") || t.contains("kidney") { return .polygon }
        return nil
    }

    /// "with a border", "30 cm border", "0.3m edge" → metres. A border with no size is 0.3 m.
    public static func border(in text: String) -> Double? {
        let t = text.lowercased()
        guard t.contains("border") || t.contains("edging") || t.contains("coping") || t.contains(" edge") else { return nil }
        if t.contains("no border") || t.contains("remove border") || t.contains("without") { return 0 }
        if let n = numbers(in: t, unit: "cm").first { return min(max(n / 100, 0.02), 2) }
        if let n = numbers(in: t, unit: "mm").first { return min(max(n / 1000, 0.02), 2) }
        if let n = numbers(in: t, unit: "m").first { return min(max(n, 0.02), 2) }
        return 0.3
    }

    /// Numbers written just before a unit: "30 cm", "0.3m".
    static func numbers(in text: String, unit: String) -> [Double] {
        var out: [Double] = []
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            if chars[i].isNumber {
                var j = i
                while j < chars.count, chars[j].isNumber || chars[j] == "." { j += 1 }
                var k = j
                while k < chars.count, chars[k] == " " { k += 1 }
                let rest = String(chars[k..<min(chars.count, k + unit.count + 1)])
                let after = rest.dropFirst(unit.count).first
                if rest.hasPrefix(unit), after == nil || !(after!.isLetter), let v = Double(String(chars[i..<j])) {
                    out.append(v)
                }
                i = j
            } else {
                i += 1
            }
        }
        return out
    }
}

/// A typed change to a shape that is already selected: "make this oval", "add a 30 cm border",
/// "make it 4 by 8", "rename to plunge pool", "rotate 45".
public enum ShapeCommand: Equatable, Sendable {
    case form(ShapeForm)
    case border(Double)
    case size(Double, Double)
    case rename(String)
    case kind(SiteFeatureKind, String?)
    case rotate(Double)
    case remove

    public static func parse(_ text: String) -> ShapeCommand? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = raw.lowercased()
        guard !t.isEmpty else { return nil }
        if t == "remove" || t == "delete" || t.hasPrefix("remove this") || t.hasPrefix("delete this") || t.hasPrefix("remove it") || t.hasPrefix("delete it") {
            return .remove
        }
        for lead in ["rename to ", "rename it to ", "call it ", "call this ", "name it ", "label it ", "label "] where t.hasPrefix(lead) {
            let name = String(raw.dropFirst(lead.count)).trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { return .rename(name.prefix(1).uppercased() + name.dropFirst()) }
        }
        if let b = YardWords.border(in: t) { return .border(b) }
        if let s = size(in: t) { return .size(s.0, s.1) }
        if t.contains("rotate") || t.contains("turn") {
            let digits = t.split(whereSeparator: { !($0.isNumber || $0 == ".") }).compactMap { Double($0) }
            return .rotate((digits.first ?? 90) * .pi / 180)
        }
        if let f = YardWords.form(in: t) { return .form(f) }
        if let m = YardWords.match(t) { return .kind(m.kind, m.label) }
        return nil
    }

    /// "4 by 8", "4 x 8", "4m x 8m" → (4, 8).
    static func size(in text: String) -> (Double, Double)? {
        let t = text.replacingOccurrences(of: "metres", with: "").replacingOccurrences(of: "meters", with: "")
            .replacingOccurrences(of: "m ", with: " ").replacingOccurrences(of: " by ", with: " x ")
            .replacingOccurrences(of: "×", with: "x")
        let parts = t.components(separatedBy: "x")
        guard parts.count == 2 else { return nil }
        func last(_ s: String) -> Double? {
            s.split(whereSeparator: { !($0.isNumber || $0 == ".") }).last.flatMap { Double($0) }
        }
        func first(_ s: String) -> Double? {
            s.split(whereSeparator: { !($0.isNumber || $0 == ".") }).first.flatMap { Double($0) }
        }
        guard let a = last(parts[0]), let b = first(parts[1]), a > 0, b > 0, a < 500, b < 500 else { return nil }
        return (a, b)
    }

    /// Applies the change. Returns false for `.remove`, which the caller does.
    @discardableResult
    public func apply(to f: inout SiteFeature) -> Bool {
        switch self {
        case .form(let form): f.setForm(form)
        case .border(let b): f.border = b > 0 ? b : nil
        case .size(let w, let h): f.setSize(width: w, height: h)
        case .rename(let name): f.label = name; f.showLabel = true
        case .kind(let k, let label): f.kind = k; if let label { f.label = label }
        case .rotate(let a): f.rotate(by: a)
        case .remove: return false
        }
        f.isManual = true
        f.check = nil
        return true
    }
}

// MARK: More than one building

public extension Floor {
    /// Groups of walls that share corners, as sets of wall ids, biggest first by total wall length.
    func wallGroups() -> [Set<UUID>] {
        var parent: [UUID: UUID] = [:]
        func find(_ v: UUID) -> UUID {
            var r = v
            while let p = parent[r], p != r { r = p }
            return r
        }
        for v in vertices { parent[v.id] = v.id }
        for w in walls {
            let a = find(w.start), b = find(w.end)
            if a != b { parent[a] = b }
        }
        var groups: [UUID: Set<UUID>] = [:]
        for w in walls { groups[find(w.start), default: []].insert(w.id) }
        func total(_ ids: Set<UUID>) -> Double {
            walls.filter { ids.contains($0.id) }.reduce(0) { $0 + length(of: $1) }
        }
        return groups.values.sorted { total($0) > total($1) }
    }

    /// Splits off parts of this level that stand clear of the main part by at least `gap` metres and
    /// are big enough to be a building (walls adding up to 8 m or more). The main part stays here;
    /// each other part is returned as its own level. Groups that sit close together stay together.
    mutating func splitDetachedBuildings(gap: Double = 3) -> [Floor] {
        let groups = wallGroups()
        guard groups.count > 1 else { return [] }
        // A copy to read from, so the helpers below never touch the level while it is being changed.
        let snap = self
        func points(_ ids: Set<UUID>) -> [Point2] {
            snap.walls.filter { ids.contains($0.id) }.flatMap { w in [snap.point(w.start), snap.point(w.end)].compactMap { $0 } }
        }
        func box(_ pts: [Point2]) -> (lo: Point2, hi: Point2)? {
            guard let lx = pts.map(\.x).min(), let hx = pts.map(\.x).max(),
                  let ly = pts.map(\.y).min(), let hy = pts.map(\.y).max() else { return nil }
            return (Point2(lx, ly), Point2(hx, hy))
        }
        func apart(_ a: (lo: Point2, hi: Point2), _ b: (lo: Point2, hi: Point2)) -> Double {
            let dx = max(0, max(a.lo.x - b.hi.x, b.lo.x - a.hi.x))
            let dy = max(0, max(a.lo.y - b.hi.y, b.lo.y - a.hi.y))
            return (dx * dx + dy * dy).squareRoot()
        }
        // Cluster the groups: anything within `gap` of a cluster joins it.
        var clusters: [Set<UUID>] = []
        for g in groups {
            guard let gb = box(points(g)) else { continue }
            if let i = clusters.firstIndex(where: { c in box(points(c)).map { apart($0, gb) < gap } ?? false }) {
                clusters[i].formUnion(g)
            } else {
                clusters.append(g)
            }
        }
        guard clusters.count > 1 else { return [] }
        func total(_ ids: Set<UUID>) -> Double {
            snap.walls.filter { ids.contains($0.id) }.reduce(0) { $0 + snap.length(of: $1) }
        }
        let ordered = clusters.sorted { total($0) > total($1) }
        var out: [Floor] = []
        for cluster in ordered.dropFirst() where total(cluster) >= 8 {
            guard let b = box(points(cluster)) else { continue }
            let lo = Point2(b.lo.x - 0.3, b.lo.y - 0.3), hi = Point2(b.hi.x + 0.3, b.hi.y + 0.3)
            func inside(_ p: Point2) -> Bool { p.x >= lo.x && p.x <= hi.x && p.y >= lo.y && p.y <= hi.y }
            var part = Floor(name: name, level: level)
            let partWalls = walls.filter { cluster.contains($0.id) }
            let vids = Set(partWalls.flatMap { [$0.start, $0.end] })
            part.walls = partWalls
            part.vertices = vertices.filter { vids.contains($0.id) }
            part.openings = openings.filter { cluster.contains($0.wallID) }
            part.rooms = rooms.filter { r in !r.vertexIDs.isEmpty && r.vertexIDs.allSatisfy { vids.contains($0) } }
            part.icons = icons.filter { inside($0.position) }
            part.labels = labels.filter { inside($0.position) }
            let roomIDs = Set(part.rooms.map(\.id)), iconIDs = Set(part.icons.map(\.id)), labelIDs = Set(part.labels.map(\.id))
            walls.removeAll { cluster.contains($0.id) }
            openings.removeAll { cluster.contains($0.wallID) }
            rooms.removeAll { roomIDs.contains($0.id) }
            icons.removeAll { iconIDs.contains($0.id) }
            labels.removeAll { labelIDs.contains($0.id) }
            let used = Set(walls.flatMap { [$0.start, $0.end] }).union(rooms.flatMap(\.vertexIDs))
            vertices.removeAll { vids.contains($0.id) && !used.contains($0.id) }
            out.append(part)
        }
        return out
    }
}

public extension Floor {
    /// The name under this level on the sheet. A separate building carries its own internal size,
    /// since the sheet's Internal Size line is the total for every building.
    var sheetCaption: String {
        guard building != nil, internalArea >= 0.5 else { return name }
        return "\(name) · \(Int(internalArea.rounded())) m²"
    }
}

public enum BuildingNames {
    public static let choices = ["Granny Flat", "Studio", "Garage", "Pool House", "Shed", "Other"]

    /// The name for the nth extra building found (0 is the first after the main house).
    public static func automatic(_ n: Int) -> String { n == 0 ? "Granny Flat" : "Building \(n + 2)" }
}

public extension Project {
    /// The buildings in the order they are shown: the main house (nil) first.
    var buildingNames: [String?] {
        var seen: [String?] = [nil]
        for f in floors { if let b = f.building, !seen.contains(b) { seen.append(b) } }
        return seen
    }

    var hasSeveralBuildings: Bool { floors.contains { $0.building != nil } }

    /// A level's name in a list: with more than one building it says which building it is in.
    func levelTitle(_ floor: Floor) -> String {
        guard hasSeveralBuildings else { return floor.name }
        guard let b = floor.building else { return "Main House · \(floor.name)" }
        return b == floor.name ? b : "\(b) · \(floor.name)"
    }

    /// Internal size of one building (nil is the main house), in square metres.
    func internalArea(building: String?) -> Double {
        floors.filter { $0.building == building }.reduce(0) { $0 + $1.internalArea }
    }

    /// Pulls buildings that stand apart from the house out of each level, so each gets its own
    /// block on the sheet and its own footprint on the site plan. Returns how many were found.
    @discardableResult
    mutating func separateBuildings(gap: Double = 3) -> Int {
        var found = 0
        var added: [Floor] = []
        for i in floors.indices where floors[i].building == nil {
            let parts = floors[i].splitDetachedBuildings(gap: gap)
            for var part in parts {
                let name = BuildingNames.automatic(found)
                part.building = name
                part.name = name
                found += 1
                added.append(part)
            }
        }
        floors.append(contentsOf: added)
        return found
    }

    /// Renames a building on every level it has.
    mutating func renameBuilding(_ old: String, to new: String) {
        let name = new.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        for i in floors.indices where floors[i].building == old {
            if floors[i].name == old { floors[i].name = name }
            floors[i].building = name
        }
    }
}
