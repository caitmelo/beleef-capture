import Foundation

/// Checks across the whole home: is the scale believable, do the areas add up, does every bedroom
/// have a window, and is the sheet ready to print (rooms named, address filled in, north set).
extension PlanQuality {
    /// A hinged door opening is about this wide in metres.
    public static let usualDoorWidth = 0.82
    /// Ceilings in homes fall within this range in metres.
    public static let usualCeiling = 2.3...3.0

    public static func checkProject(_ project: Project) -> [PlanIssue] {
        var issues: [PlanIssue] = []
        let anchor = project.floors.first?.id ?? project.id
        let drawn = project.floors.contains { !$0.walls.isEmpty }

        // Scale.
        if drawn, let scale = scaleEvidence(project) {
            let off = scale.off
            let pct = Int((abs(off) * 100).rounded())
            issues.append(PlanIssue(kind: .scaleOff, severity: abs(off) > 0.06 && scale.sure ? .blocker : .warning, floorID: anchor,
                                    location: .zero,
                                    text: "Sizes may be off by about \(pct)% — set one wall you've measured",
                                    fixes: [.setScale]))
        }

        // The printed internal size against the rooms.
        if let t = areaTotals(project), t.rooms > 1, abs(t.printed - t.rooms) > t.rooms * 0.05 {
            issues.append(PlanIssue(kind: .areaMismatch, severity: .warning, floorID: anchor, location: .zero,
                                    text: "The sheet says \(Int(t.printed.rounded())) m² but the rooms add up to \(Int(t.rooms.rounded())) m²",
                                    fixes: [.showMe], forSheet: true))
        }

        for floor in project.floors {
            // Areas.
            issues += areaIssues(floor)
            // Windows.
            for room in floor.rooms where !room.isSection && !room.isVoid && [RoomKind.bedroom, .living, .family].contains(room.kind) {
                let walls = Set(floor.walls(of: room).map(\.id))
                let glazed = floor.openings.contains { walls.contains($0.wallID) && ($0.kind == .window || $0.kind == .slidingDoor) }
                if !glazed {
                    issues.append(PlanIssue(kind: .noWindow, severity: .warning, floorID: floor.id,
                                            location: centre(of: floor.polygon(of: room)), roomIDs: [room.id],
                                            text: "\(room.name.isEmpty ? room.kind.title : room.name) has no window",
                                            fixes: [.keepScanning, .showMe]))
                }
            }
            // A level with nothing to show.
            let shown = floor.rooms.filter { !$0.isHiddenOnPlan && !$0.isVoid }
            if shown.isEmpty {
                // An Apple-walls level with walls whose walls close no room is drawn as scanned (it says so on the
                // plan): a note, not a stop, once the user chose to use it anyway.
                let asScanned = floor.isAppleWalls && !floor.walls.isEmpty && floor.scanAccepted == true
                issues.append(PlanIssue(kind: .emptyLevel, severity: asScanned ? .warning : .blocker, floorID: floor.id, location: .zero,
                                        text: "\(floor.name.isEmpty ? Floor.defaultName(level: floor.level) : floor.name) has no rooms",
                                        fixes: [.keepScanning, .remove], forSheet: true))
            }
        }

        // Room names on the sheet.
        var unnamed: [UUID] = []
        var firstFloor: UUID?
        var at = Point2.zero
        for floor in project.floors {
            for room in floor.rooms where !room.isHiddenOnPlan && !room.isVoid && room.commercialKind == nil && isPlaceholderName(room.name, section: room.isSection) {
                unnamed.append(room.id)
                if firstFloor == nil { firstFloor = floor.id; at = centre(of: floor.polygon(of: room)) }
            }
        }
        // Never stops export: an unnamed room prints under its kind ("Room") and can be named any time.
        if !unnamed.isEmpty {
            let n = unnamed.count
            issues.append(PlanIssue(kind: .unnamedRoom, severity: .warning, floorID: firstFloor ?? anchor, location: at,
                                    roomIDs: unnamed, text: n == 1 ? "Name 1 room" : "Name \(n) rooms",
                                    fixes: [.nameRooms], forSheet: true))
        }

        // Address.
        if project.sample != true, isPlaceholderAddress(project.addressLine1) {
            issues.append(PlanIssue(kind: .noAddress, severity: .blocker, floorID: anchor, location: .zero,
                                    text: "Add the address", fixes: [.addAddress], forSheet: true))
        }

        // North.
        if drawn, project.sample != true, project.planUpBearing == nil, project.northStyle != .none {
            issues.append(PlanIssue(kind: .northNotSet, severity: .warning, floorID: anchor, location: .zero,
                                    text: "North not set", fixes: [.setNorth], forSheet: true))
        }
        return issues
    }

    static func centre(of poly: [Point2]) -> Point2 {
        poly.isEmpty ? Point2.zero : poly.reduce(Point2.zero, +) / Double(poly.count)
    }

    // MARK: Scale

    static func median(_ xs: [Double]) -> Double? {
        guard !xs.isEmpty else { return nil }
        let s = xs.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    /// How far the plan's sizes look from true, as a fraction (+0.04 = 4% too big), or nil when they
    /// look right or there is nothing to judge by. Judged from hinged doors (three or more), else from
    /// ceiling heights. A plan the user has already set from a measured wall is trusted.
    public static func scaleError(_ project: Project) -> Double? {
        scaleEvidence(project)?.off
    }

    /// The scale estimate and whether two kinds of evidence agree on it: doors that are too wide or
    /// too narrow, and ceilings outside the usual range the same way. Only then is it sure enough to
    /// stop export; doors alone vary too much from home to home.
    static func scaleEvidence(_ project: Project) -> (off: Double, sure: Bool)? {
        guard abs(project.calibrationScale - 1) < 1e-6 else { return nil }
        var doors: [Double] = []
        var heights: [Double] = []
        for floor in project.floors {
            for o in floor.openings where o.kind == .door && o.drawnKind == .door && o.width >= 0.55 && o.width <= 1.1 {
                // A door still at the drawing default was placed, not measured.
                if abs(o.width - o.kind.defaultWidth) > 1e-6 { doors.append(o.width) }
            }
            for w in floor.walls where !w.isAssumed && !w.isDivider && w.height > 1.5 { heights.append(w.height) }
        }
        var fromCeiling: Double?
        if let h = median(heights) {
            if h < usualCeiling.lowerBound { fromCeiling = h / usualCeiling.lowerBound - 1 }
            if h > usualCeiling.upperBound { fromCeiling = h / usualCeiling.upperBound - 1 }
        }
        if doors.count >= 3, let m = median(doors) {
            let off = m / usualDoorWidth - 1
            guard abs(off) > 0.03 else { return nil }
            let agree = fromCeiling.map { $0 * off > 0 && abs($0) > 0.03 } ?? false
            return (off, agree)
        }
        guard let c = fromCeiling, abs(c) > 0.03 else { return nil }
        return (c, false)
    }

    // MARK: Areas

    /// The space inside a level's walls (flood-filled from outside, walls left out) against the rooms
    /// drawn in it. Flags space inside the walls that no room covers, and rooms that run outside.
    static func areaIssues(_ floor: Floor) -> [PlanIssue] {
        let rooms = floor.rooms.filter { !$0.isHiddenOnPlan && !$0.isVoid && !$0.kind.isExternal }
        guard !rooms.isEmpty else { return [] }
        guard let grid = InsideGrid(floor) else { return [] }
        let insides = rooms.map { floor.insidePolygon(of: $0) }
        let cell = grid.step * grid.step
        let elsewhere = floor.rooms.filter { $0.isVoid || $0.kind.isExternal }.map { floor.polygon(of: $0) }.filter { $0.count >= 3 }
        var uncovered: [Point2] = []
        var inside = 0
        for row in 0..<grid.rows {
            for col in 0..<grid.cols where grid.isInterior(col, row) {
                inside += 1
                let p = grid.point(col, row)
                if !insides.contains(where: { $0.count >= 3 && Geometry.contains($0, p) }) &&
                    !elsewhere.contains(where: { Geometry.contains($0, p) }) {
                    uncovered.append(p)
                }
            }
        }
        let interiorArea = Double(inside) * cell
        guard interiorArea > 5 else { return [] }
        var issues: [PlanIssue] = []
        let gap = Double(uncovered.count) * cell
        if gap > 2, gap > interiorArea * 0.05 {
            let at = centre(of: uncovered)
            let nearest = rooms.enumerated().min { a, b in
                Geometry.distance(from: at, toPolygon: insides[a.offset]) < Geometry.distance(from: at, toPolygon: insides[b.offset])
            }?.element
            issues.append(PlanIssue(kind: .areaMismatch, severity: .warning, floorID: floor.id, location: at,
                                    roomIDs: nearest.map { [$0.id] } ?? [],
                                    text: "About \(Int(gap.rounded())) m² inside the walls isn't in any room" + (nearest.map { " (near \($0.name))" } ?? ""),
                                    fixes: [.keepScanning, .showMe]))
        }
        // A room reaching outside the walls is no question for the user: the review redraws it
        // from its walls, or makes a yard over the house an outdoor area beside it.
        return issues
    }

    /// Rooms of the house (not outdoor areas) running outside its walls, with how much lies outside in m².
    public static func roomsReachingOutside(_ floor: Floor) -> [(room: Room, outside: Double)] {
        let rooms = floor.rooms.filter { !$0.isHiddenOnPlan && !$0.isVoid && !$0.kind.isExternal && !$0.isOutdoorArea }
        guard !rooms.isEmpty, let grid = InsideGrid(floor) else { return [] }
        var out: [(room: Room, outside: Double)] = []
        for room in rooms {
            let inside = floor.insidePolygon(of: room)
            guard inside.count >= 3 else { continue }
            let a = Geometry.area(inside)
            guard a > 1 else { continue }
            var total = 0, outside = 0
            let box = Box(inside)
            var y = box.minY + grid.step / 2
            while y < box.maxY {
                var x = box.minX + grid.step / 2
                while x < box.maxX {
                    let p = Point2(x, y)
                    if Geometry.contains(inside, p) {
                        total += 1
                        if !grid.isInterior(at: p) && !grid.isWall(at: p) { outside += 1 }
                    }
                    x += grid.step
                }
                y += grid.step
            }
            guard total > 0 else { continue }
            let m2 = a * Double(outside) / Double(total)
            if m2 > 1, m2 > a * 0.05 { out.append((room, m2)) }
        }
        return out
    }

    /// The internal size as printed against the rooms it should add up from. Differences over 5%
    /// mean a fixed size on the sheet has gone stale, or a room is counted twice or not at all.
    public static func areaTotals(_ project: Project) -> (printed: Double, rooms: Double)? {
        guard let text = project.sheetSizeText, !text.lowercased().contains("ft"), !text.lowercased().contains("sq") else { return nil }
        let rooms = project.listingInternalArea
        let digits = text.split(whereSeparator: { !"0123456789.".contains($0) }).compactMap { Double($0) }
        guard let printed = digits.first(where: { $0 > 0 }) else { return nil }
        return (printed, rooms)
    }

    // MARK: Sheet

    /// "Room", "Room 1", "Room 12" or nothing at all: a name the app made up, not a name.
    public static func isPlaceholderName(_ name: String, section: Bool) -> Bool {
        let t = name.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return !section }
        let base = t.trimmingCharacters(in: .decimalDigits.union(.whitespaces)).lowercased()
        return base == "room" || base == "untitled" || base == "new room"
    }

    public static func isPlaceholderAddress(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t.count < 3 { return true }
        return ["untitled home", "untitled", "address", "new home", "home", "test", "123 example street", "123 example st"].contains(t)
    }
}

/// A level cut into 10 cm squares: which are wall, which can be reached from outside without
/// crossing a wall, and so which are inside the building.
struct InsideGrid {
    let step = 0.1
    let origin: Point2
    let cols: Int
    let rows: Int
    private var wall: [Bool]
    private var outside: [Bool]

    init?(_ floor: Floor) {
        let step = 0.1
        var segs: [(Point2, Point2, Double)] = []
        for w in floor.walls where !w.isDivider {
            guard case let (a, b)? = floor.ends(of: w) else { continue }
            segs.append((a, b, max(w.thickness, 0.1)))
        }
        guard !segs.isEmpty else { return nil }
        let pts = segs.flatMap { [$0.0, $0.1] }
        let minX = pts.map(\.x).min()! - 0.5, minY = pts.map(\.y).min()! - 0.5
        let maxX = pts.map(\.x).max()! + 0.5, maxY = pts.map(\.y).max()! + 0.5
        cols = Int(((maxX - minX) / step).rounded(.up))
        rows = Int(((maxY - minY) / step).rounded(.up))
        guard cols > 0, rows > 0, cols * rows < 1_500_000 else { return nil }
        origin = Point2(minX, minY)
        wall = Array(repeating: false, count: cols * rows)
        outside = Array(repeating: false, count: cols * rows)
        // Mark wall squares.
        for (a, b, t) in segs {
            let half = t / 2 + step * 0.5
            let lo = Point2(min(a.x, b.x) - half, min(a.y, b.y) - half)
            let hi = Point2(max(a.x, b.x) + half, max(a.y, b.y) + half)
            let c0 = max(0, Int((lo.x - minX) / step)), c1 = min(cols - 1, Int((hi.x - minX) / step))
            let r0 = max(0, Int((lo.y - minY) / step)), r1 = min(rows - 1, Int((hi.y - minY) / step))
            if c0 > c1 || r0 > r1 { continue }
            for r in r0...r1 {
                for c in c0...c1 {
                    let p = Point2(minX + (Double(c) + 0.5) * step, minY + (Double(r) + 0.5) * step)
                    if Geometry.distance(from: p, toSegment: a, b) <= half { wall[r * cols + c] = true }
                }
            }
        }
        // Flood from the border.
        var stack: [Int] = []
        for c in 0..<cols { stack.append(c); stack.append((rows - 1) * cols + c) }
        for r in 0..<rows { stack.append(r * cols); stack.append(r * cols + cols - 1) }
        while let i = stack.popLast() {
            if outside[i] || wall[i] { continue }
            outside[i] = true
            let c = i % cols, r = i / cols
            if c > 0 { stack.append(i - 1) }
            if c < cols - 1 { stack.append(i + 1) }
            if r > 0 { stack.append(i - cols) }
            if r < rows - 1 { stack.append(i + cols) }
        }
    }

    func point(_ c: Int, _ r: Int) -> Point2 { Point2(origin.x + (Double(c) + 0.5) * step, origin.y + (Double(r) + 0.5) * step) }
    func isInterior(_ c: Int, _ r: Int) -> Bool { let i = r * cols + c; return !wall[i] && !outside[i] }
    private func index(_ p: Point2) -> Int? {
        let c = Int((p.x - origin.x) / step), r = Int((p.y - origin.y) / step)
        guard c >= 0, r >= 0, c < cols, r < rows else { return nil }
        return r * cols + c
    }
    func isInterior(at p: Point2) -> Bool { index(p).map { !wall[$0] && !outside[$0] } ?? false }
    func isWall(at p: Point2) -> Bool { index(p).map { wall[$0] } ?? false }
}
