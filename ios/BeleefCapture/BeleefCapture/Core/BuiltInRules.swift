import Foundation

// Built-ins (robes, linen, pantry, cupboards) go on the plan only on evidence: a storage unit the
// scanner saw against a wall, the right size and (for a robe) full height, or one a still from the
// scan's video clearly shows. A bedroom never gets a robe just because it is a bedroom. The same
// built-in seen twice is drawn once, and no two things are drawn on top of each other.

public enum BuiltInEvidence {
    public enum Verdict: Equatable {
        /// Drawn; the words say why it counts.
        case draw(String)
        /// Left off; the words say why.
        case skip(String)
    }

    /// A built-in this close to a wall (its back to the wall's line) stands against it.
    public static let wallReach = 0.35
    /// A robe is at least this long, and no deeper than `robeDeepest`.
    public static let robeShortest = 0.9
    public static let robeDeepest = 1.0
    /// A robe reaches at least this high; a chest of drawers or a bedside table does not.
    public static let robeLowest = 1.4
    /// The scanner was unsure (low confidence): a robe is still drawn when it is plainly full height.
    public static let unsureRobeLowest = 1.8

    /// "2.4 × 0.6 m, 2.1 m high" for the scan's notes.
    public static func size(_ o: ScanObject) -> String {
        let long = max(o.width, o.depth), short = min(o.width, o.depth)
        var text = String(format: "%.1f × %.1f m", long, short)
        if let h = o.height { text += String(format: ", %.1f m high", h) }
        return text
    }

    static func confidenceWord(_ c: Int?) -> String {
        switch c {
        case 0: return "low confidence"
        case 1: return "medium confidence"
        case 2: return "high confidence"
        default: return "confidence not given"
        }
    }

    /// How far the side of a box nearest a wall stands from that wall's line, and the wall's direction.
    /// Nil when no wall runs along any side of it.
    public static func gapToWall(center c: Point2, rotation r: Double, width w: Double, depth d: Double,
                                 walls: [(Point2, Point2)]) -> (gap: Double, along: Point2)? {
        let ax = Point2(cos(r), sin(r)), ay = Point2(-sin(r), cos(r))
        var best: (gap: Double, along: Point2)?
        for (a, b) in walls {
            let len = a.distance(to: b)
            guard len > 0.2 else { continue }
            let u = (b - a) / len
            let half: Double
            if abs(u.cross(ax)) < 0.26 {
                half = d / 2
            } else if abs(u.cross(ay)) < 0.26 {
                half = w / 2
            } else {
                continue
            }
            // Beside the wall, not past either end of it.
            let t = (c - a).dot(u)
            let reach = abs(u.dot(ax)) * w / 2 + abs(u.dot(ay)) * d / 2
            guard t > -reach + 0.1, t < len + reach - 0.1 else { continue }
            let gap = max(0, abs((c - a).cross(u)) - half)
            if best == nil || gap < best!.gap { best = (gap, u) }
        }
        return best
    }

    /// Whether a storage unit the scanner saw is drawn as a built-in, and why.
    public static func judge(_ o: ScanObject, roomKind: RoomKind?, walls: [(Point2, Point2)]) -> Verdict {
        let long = max(o.width, o.depth), short = min(o.width, o.depth)
        if short < 0.3 { return .skip("under 30 cm: scan noise, not a cupboard") }
        let gap = gapToWall(center: o.center, rotation: o.rotation, width: o.width, depth: o.depth, walls: walls)?.gap
        let hugs = (gap ?? .infinity) <= wallReach
        let sure = confidenceWord(o.confidence)
        if roomKind == .bedroom {
            if !hugs { return .skip("stands away from the walls: furniture, not a built-in robe") }
            if long < robeShortest { return .skip(String(format: "only %.1f m long: a bedside table or chest, not a robe", long)) }
            if short > robeDeepest { return .skip(String(format: "%.1f m deep: too deep for a robe", short)) }
            if let h = o.height {
                if h < robeLowest { return .skip(String(format: "%.1f m high: a chest of drawers or dresser, not a robe", h)) }
                if o.confidence == 0, h < unsureRobeLowest { return .skip("the scanner was unsure of it (low confidence)") }
            } else {
                if long < 1.2 { return .skip("height not given and under 1.2 m long: not clearly a robe") }
                if o.confidence == 0 { return .skip("the scanner was unsure of it (low confidence) and its height is not given") }
            }
            return .draw("against a wall, \(sure)")
        }
        if o.confidence == 0, !hugs { return .skip("the scanner was unsure of it (low confidence) and it stands away from the walls") }
        return .draw(hugs ? "against a wall, \(sure)" : sure)
    }

    /// Longer than this (metres), a storage run in an office is not one cupboard: it is the scanner joining
    /// desks, filing and the wall into a bar along the room (166 Belmore Rd, 10 Dec rescan).
    public static let longestOfficeRun = 4.0
    /// Swivel chairs that make a room an office (a home has one at a desk, if any).
    public static let officeChairs = 3

    /// Why a storage unit in an office is not drawn as a cupboard, or nil when it may be (or the room is not an
    /// office). Only in a room with three or more swivel (office) chairs, and never near a sink, cooktop, oven,
    /// fridge or dishwasher (kitchen joinery is real): a run over 4 m, a run of 2.5 m or more along 70% of the
    /// room, an unsure (low-confidence) run of 2 m or more, or an unsure unit under a table or desk.
    public static func notOfficeJoinery(_ o: ScanObject, home poly: [Point2]?, objects: [ScanObject],
                                        walls: [(Point2, Point2)]) -> String? {
        guard o.userLabel == nil, let poly = poly, poly.count >= 3 else { return nil }
        let inRoom = objects.filter { Geometry.contains(poly, $0.center) }
        let swivels = inRoom.filter { $0.category == "chair" && $0.subtype == "swivel" }.count
        guard swivels >= officeChairs else { return nil }
        let ax = Point2(cos(o.rotation), sin(o.rotation))
        let u = o.width >= o.depth ? ax : ax.perpendicular
        let long = max(o.width, o.depth)
        let a = o.center - u * (long / 2), b = o.center + u * (long / 2)
        let kitchen: Set<String> = ["sink", "stove", "oven", "refrigerator", "dishwasher"]
        if objects.contains(where: { kitchen.contains($0.category) && Geometry.distance(from: $0.center, toSegment: a, b) <= 1.5 }) {
            return nil
        }
        if long > longestOfficeRun {
            return String(format: "%.1f m long in an office: longer than a cupboard run", long)
        }
        let along = poly.map { $0.dot(u) }
        let span = (along.max() ?? 0) - (along.min() ?? 0)
        if long >= 2.5, span > 0, long >= span * 0.7 {
            return String(format: "runs %.1f m of the room's %.1f m in an office: not one cupboard", long, span)
        }
        if o.confidence == 0 {
            if long >= 2.0 { return "the scanner was unsure of a long run in an office (low confidence)" }
            let under = inRoom.contains { t in
                (t.category == "table" || t.category == "chair") && PlanBuilder.overlapShare(o, t) > 0.25
            }
            if under { return "the scanner was unsure of it and it stands under a desk or chair (low confidence)" }
        }
        return nil
    }

    /// The same checks for an item already on the plan: against a wall with a robe's shape.
    public static func looksLikeRobe(_ icon: PlacedIcon, walls: [(Point2, Point2)]) -> Bool {
        let long = max(icon.width, icon.depth), short = min(icon.width, icon.depth)
        guard long >= robeShortest, short >= 0.4, short <= robeDeepest else { return false }
        let gap = gapToWall(center: icon.position, rotation: icon.rotation, width: icon.width, depth: icon.depth, walls: walls)?.gap
        return (gap ?? .infinity) <= wallReach
    }
}

// MARK: - Built-ins seen twice

extension ScanDoubles {
    /// Storage units along the same wall that overlap or nearly meet end to end are one built-in seen
    /// twice (or in two halves): one box covering both, the surer one's line along the wall.
    public static func joinBuiltIns(_ list: [ScanObject]) -> [ScanObject] {
        var out = list
        var joined = true
        while joined {
            joined = false
            outer: for i in out.indices where out[i].category == "storage" {
                for j in out.indices where j > i && out[j].category == "storage" {
                    if let both = joinedBuiltIn(out[i], out[j]) {
                        out[i] = both
                        out.remove(at: j)
                        joined = true
                        break outer
                    }
                }
            }
        }
        return out
    }

    static func joinedBuiltIn(_ a: ScanObject, _ b: ScanObject) -> ScanObject? {
        // Two pieces the user named differently (a linen press beside a robe) stay two.
        guard a.story == b.story, a.userLabel == b.userLabel || a.userLabel == nil || b.userLabel == nil else { return nil }
        func run(_ o: ScanObject) -> (u: Point2, len: Double, deep: Double) {
            let ax = Point2(cos(o.rotation), sin(o.rotation))
            return o.width >= o.depth ? (ax, o.width, o.depth) : (ax.perpendicular, o.depth, o.width)
        }
        let ra = run(a), rb = run(b)
        guard abs(ra.u.cross(rb.u)) < 0.17 else { return nil }
        let n = ra.u.perpendicular
        let d = b.center - a.center
        // On one line along the wall, about as deep as each other.
        guard abs(d.dot(n)) <= 0.25, abs(ra.deep - rb.deep) <= 0.3 else { return nil }
        let tb = d.dot(ra.u)
        guard abs(tb) - (ra.len + rb.len) / 2 <= 0.15 else { return nil }
        let lo = min(-ra.len / 2, tb - rb.len / 2), hi = max(ra.len / 2, tb + rb.len / 2)
        let sure = (a.confidence ?? 1) >= (b.confidence ?? 1) ? a : b
        var out = sure
        out.userLabel = a.userLabel ?? b.userLabel
        let across = (sure.center - a.center).dot(n)
        out.center = a.center + ra.u * ((lo + hi) / 2) + n * across
        out.rotation = atan2(ra.u.y, ra.u.x)
        out.width = hi - lo
        out.depth = max(ra.deep, rb.deep)
        out.confidence = [a.confidence, b.confidence].compactMap { $0 }.max()
        out.height = [a.height, b.height].compactMap { $0 }.max()
        return out
    }
}

// MARK: - On the plan

extension FixtureSymbols {
    /// The built-in offered in one tap for a room of this kind: a robe in a bedroom, a pantry in a
    /// kitchen, linen in a hall, a cupboard anywhere else.
    public static func quickBuiltIn(for kind: RoomKind) -> (title: String, symbol: String) {
        switch kind {
        case .bedroom, .wir: return ("Add robe", "robe.builtin")
        case .kitchen, .dining: return ("Add pantry", "pantry.builtin")
        case .hallway, .entry: return ("Add linen", "linen.builtin")
        case .garage, .storage: return ("Add store", "store.builtin")
        default: return ("Add cupboard", "cabinet.fill")
        }
    }
}

extension Floor {
    /// Every wall that is drawn (not a divider), as its two ends.
    public var wallSegments: [(Point2, Point2)] {
        walls.filter { !$0.isDivider }.compactMap { ends(of: $0) }
    }

    /// A built-in put in by hand, along the longest free stretch of wall in the room, clear of doors
    /// and of everything already there. Returns its id, or nil when nowhere is free.
    @discardableResult
    public mutating func addBuiltIn(_ symbol: String, inRoom id: UUID) -> UUID? {
        guard let room = rooms.first(where: { $0.id == id }), !room.isSection else { return nil }
        let poly = polygon(of: room)
        guard poly.count >= 3 else { return nil }
        let item = FixtureSymbols.item(symbol)
        let wanted = item?.width ?? 1.2
        let depth = min(item?.depth ?? 0.6, 0.6)
        let centre = Geometry.centroid(poly)
        let ids = room.vertexIDs
        var edges: [(a: Point2, b: Point2, thickness: Double, out: Point2, len: Double)] = []
        for i in ids.indices {
            let ida = ids[i], idb = ids[(i + 1) % ids.count]
            guard let a = point(ida), let b = point(idb),
                  let wall = walls.first(where: { ($0.start == ida && $0.end == idb) || ($0.start == idb && $0.end == ida) }),
                  !wall.isDivider else { continue }
            var n = (b - a).normalized.perpendicular
            if n.dot((a + b) / 2 - centre) < 0 { n = -n }
            edges.append((a, b, wall.thickness, n, a.distance(to: b)))
        }
        var offsets: [Double] = [0]
        for k in 1...40 { offsets += [Double(k) * 0.1, -Double(k) * 0.1] }
        for e in edges.sorted(by: { $0.len > $1.len }) where e.len >= 0.8 {
            let dir = (e.b - e.a).normalized
            let w = min(wanted, e.len - 0.1)
            let inset = e.thickness / 2 + depth / 2 + 0.01
            for t in offsets {
                let along = e.len / 2 + t
                guard along - w / 2 >= 0.05, along + w / 2 <= e.len - 0.05 else { continue }
                var icon = PlacedIcon(symbol: symbol, position: e.a + dir * along - e.out * inset,
                                      rotation: atan2(dir.y, dir.x), width: w, depth: depth)
                icon.source = "user"
                if isClearSpot(icon, roomPolygon: poly) {
                    icons.append(icon)
                    return icon.id
                }
            }
        }
        return nil
    }

    /// Inside the room, clear of every other item (bar those that sit together, like a sink on a
    /// bench) and not across a doorway.
    func isClearSpot(_ icon: PlacedIcon, roomPolygon poly: [Point2]?) -> Bool {
        let outline = ItemOverlap.outline(icon)
        if let poly = poly, poly.count >= 3 {
            for p in outline where !Geometry.contains(poly, p) && Geometry.distance(from: p, toPolygon: poly) > 0.08 { return false }
        }
        let mine = Geometry.area(outline)
        for other in icons where other.id != icon.id && !other.isShape && !ItemOverlap.belongTogether(icon.symbol, other.symbol) {
            let theirs = ItemOverlap.outline(other)
            let shared = ItemOverlap.intersectionArea(outline, theirs)
            if shared > 0.02 * max(0.1, min(mine, Geometry.area(theirs))) { return false }
        }
        for o in openings where o.kind != .window {
            guard let c = center(of: o) else { continue }
            if Geometry.contains(outline, c) || Geometry.distance(from: c, toPolygon: outline) < 0.35 { return false }
        }
        return true
    }
}

// MARK: - Things drawn on top of each other

public enum ItemOverlap {
    /// Two things overlap materially when they share this much (intersection over union)…
    public static let iouLimit = 0.3
    /// …or when more than this much of the smaller lies on the bigger (a cupboard on a bed).
    public static let coverLimit = 0.5
    /// Nearly the same footprint and size: one thing read as two kinds. The less sure goes.
    public static let sameThing = 0.6

    /// Ceiling and wall-mounted things are drawn over whatever is under them.
    static let overhead: Set<String> = ["fan.ceiling.fill", "skylight", "air.conditioner.horizontal.fill"]
    /// Benches and cupboards that things stand in or on.
    static let benches: Set<String> = ["joinery.builtin", "bench.builtin", "bench.island", "vanity.double", "cabinet.fill",
                                       "bar.builtin", "sink.kitchen"]
    static let onBench: Set<String> = ["sink.fill", "sink.kitchen", "stove.fill", "oven.fill", "dishwasher.fill", "washer.fill",
                                       "dryer.fill", "tv.fill", "refrigerator.fill"]

    /// Pairs that are meant to overlap: a sink in a bench, chairs at a table, a fan over a bed,
    /// a shower over a bath, a cupboard under the stairs.
    public static func belongTogether(_ a: String, _ b: String) -> Bool {
        if overhead.contains(a) || overhead.contains(b) { return true }
        if a.hasPrefix("stairs") || b.hasPrefix("stairs") || a == "steps.level" || b == "steps.level" { return true }
        if (benches.contains(a) && onBench.contains(b)) || (benches.contains(b) && onBench.contains(a)) { return true }
        func seat(_ s: String) -> Bool { s.contains("chair") }
        func top(_ s: String) -> Bool { s.contains("table") || s.contains("desk") }
        if (seat(a) && top(b)) || (seat(b) && top(a)) { return true }
        let wet: Set<String> = ["shower.fill", "bathtub.fill"]
        if wet.contains(a), wet.contains(b), a != b { return true }
        return false
    }

    /// The four corners of an item on the plan.
    public static func outline(_ i: PlacedIcon) -> [Point2] {
        let ax = Point2(cos(i.rotation), sin(i.rotation)) * (i.width / 2)
        let ay = Point2(-sin(i.rotation), cos(i.rotation)) * (i.depth / 2)
        let c = i.position
        return [c - ax - ay, c + ax - ay, c + ax + ay, c - ax + ay]
    }

    /// Area shared by two convex outlines.
    public static func intersectionArea(_ a: [Point2], _ b: [Point2]) -> Double {
        guard a.count >= 3, b.count >= 3 else { return 0 }
        return Geometry.area(clip(a, by: b))
    }

    static func clip(_ subject: [Point2], by clipper: [Point2]) -> [Point2] {
        var output = subject
        let ccw = Geometry.signedArea(clipper) > 0
        for k in clipper.indices {
            if output.isEmpty { break }
            let p = clipper[k], q = clipper[(k + 1) % clipper.count]
            func inside(_ x: Point2) -> Bool {
                let c = (q - p).cross(x - p)
                return ccw ? c >= -1e-9 : c <= 1e-9
            }
            let input = output
            output = []
            for m in input.indices {
                let cur = input[m], prev = input[(m + input.count - 1) % input.count]
                let curIn = inside(cur), prevIn = inside(prev)
                if curIn {
                    if !prevIn, let x = crossing(prev, cur, p, q) { output.append(x) }
                    output.append(cur)
                } else if prevIn, let x = crossing(prev, cur, p, q) {
                    output.append(x)
                }
            }
        }
        return output
    }

    static func crossing(_ a: Point2, _ b: Point2, _ p: Point2, _ q: Point2) -> Point2? {
        let r = b - a, s = q - p
        let denom = r.cross(s)
        guard abs(denom) > 1e-12 else { return nil }
        let t = (p - a).cross(s) / denom
        return a + r * t
    }

    /// Intersection over union, and how much of the smaller lies on the other.
    public static func overlap(_ a: PlacedIcon, _ b: PlacedIcon) -> (iou: Double, cover: Double) {
        let pa = outline(a), pb = outline(b)
        let sa = Geometry.area(pa), sb = Geometry.area(pb)
        let shared = intersectionArea(pa, pb)
        guard shared > 0 else { return (0, 0) }
        return (shared / max(sa + sb - shared, 1e-9), shared / max(min(sa, sb), 1e-9))
    }

    /// Two things drawn materially on top of each other that are not meant to be.
    public static func clash(_ a: PlacedIcon, _ b: PlacedIcon) -> Bool {
        guard !a.isShape, !b.isShape, !belongTogether(a.symbol, b.symbol) else { return false }
        let o = overlap(a, b)
        return o.iou > iouLimit || o.cover > coverLimit
    }
}

extension Floor {
    /// No two things drawn on top of each other. Of two that overlap materially the surer stays (placed
    /// by hand, then the scanner's confidence, then a fitting over a built-in, then the bigger). The
    /// other is the same thing read twice and goes, or it is real and moves to the nearest free spot:
    /// along its wall for a built-in, a short step otherwise. Things only touching (a bedside table
    /// against the bed) are never moved. Returns what was done.
    @discardableResult
    public mutating func resolveItemOverlaps() -> [String] {
        var done: [String] = []
        var settled = Set<String>()
        func title(_ i: PlacedIcon) -> String {
            if let word = FixtureSymbols.builtInLabel(i.symbol) { return word.lowercased() }
            return (FixtureSymbols.item(i.symbol)?.title ?? "item").lowercased()
        }
        // Stairs always stay where the scanner put them; then what the user placed, the scanner's confidence,
        // and a fitting over storage.
        func rank(_ i: PlacedIcon) -> (Int, Int, Int, Int, Double) {
            (i.symbol.hasPrefix("stairs") ? 1 : 0, i.isByUser ? 1 : 0, i.confidence ?? 1, FixtureSymbols.isBuiltIn(i.symbol) ? 0 : 1, i.width * i.depth)
        }
        for _ in 0..<40 {
            var worst: (keep: PlacedIcon, lose: PlacedIcon, iou: Double)?
            let items = icons.filter { !$0.isShape }
            for i in items.indices {
                for j in items.indices where j > i {
                    let a = items[i], b = items[j]
                    if a.isByUser && b.isByUser { continue }
                    if a.symbol.hasPrefix("stairs") && b.symbol.hasPrefix("stairs") { continue }
                    let key = [a.id.uuidString, b.id.uuidString].sorted().joined()
                    if settled.contains(key) || !ItemOverlap.clash(a, b) { continue }
                    let o = ItemOverlap.overlap(a, b)
                    let aStays = rank(a) >= rank(b)
                    if worst == nil || o.iou > worst!.iou { worst = (aStays ? a : b, aStays ? b : a, o.iou) }
                }
            }
            guard let clash = worst else { break }
            settled.insert([clash.keep.id.uuidString, clash.lose.id.uuidString].sorted().joined())
            let keep = clash.keep, lose = clash.lose
            let sa = keep.width * keep.depth, sb = lose.width * lose.depth
            let alike = min(sa, sb) / max(max(sa, sb), 1e-9)
            if clash.iou >= ItemOverlap.sameThing, alike >= 0.6, !lose.isByUser {
                icons.removeAll { $0.id == lose.id }
                done.append("Removed a \(title(lose)) read over the \(title(keep))")
                continue
            }
            if let spot = freeSpot(for: lose) {
                if let k = icons.firstIndex(where: { $0.id == lose.id }) { icons[k].position = spot }
                done.append("Moved the \(title(lose)) off the \(title(keep))")
            } else if !lose.isByUser {
                icons.removeAll { $0.id == lose.id }
                done.append("Removed a \(title(lose)) drawn over the \(title(keep)) with no room beside it")
            }
        }
        return done
    }

    /// The nearest spot where this item stands clear of everything else, in its own room: slid along
    /// the wall it stands against, or stepped along its own sides. Nil when there is none.
    func freeSpot(for icon: PlacedIcon) -> Point2? {
        let home = room(containing: icon.position).map { polygon(of: $0) }
        let hug = BuiltInEvidence.gapToWall(center: icon.position, rotation: icon.rotation, width: icon.width,
                                            depth: icon.depth, walls: wallSegments)
        let directions: [Point2]
        let reach: Double
        if let hug = hug, hug.gap <= BuiltInEvidence.wallReach {
            directions = [hug.along, -hug.along]
            reach = 6
        } else {
            let ax = Point2(cos(icon.rotation), sin(icon.rotation)), ay = Point2(-sin(icon.rotation), cos(icon.rotation))
            directions = [ax, -ax, ay, -ay]
            reach = 1.5
        }
        var step = 0.05
        while step <= reach {
            for d in directions {
                var moved = icon
                moved.position = icon.position + d * step
                if isClearSpot(moved, roomPolygon: home) { return moved.position }
            }
            step += 0.05
        }
        return nil
    }
}

// MARK: - The two switches

/// What the plan's two switches are called and what each one shows. Built-ins go with the fixed items;
/// stairs, a lift and the north arrow are drawn whatever the switches say.
public enum PlanItemGroups {
    public static let fixedTitle = "Fixed items (always useful)"
    public static let fixedDetail = "Toilet, bath, basin, shower, oven, fridge, laundry. Stairs, benches, built-in robes, pantry and cupboards always stay"
    public static let movableTitle = "Movable furniture"
    public static let movableDetail = "Beds, sofas, tables, desks, cars"
    /// Short names for tight places (a menu, a row of switches).
    public static let fixedShort = "Fixed items"
    public static let movableShort = "Movable furniture"
}

// MARK: - Words on built-ins

/// The words printed on built-ins, the way the reference plans do it: a robe, pantry or linen
/// cupboard is named; kitchen joinery is drawn as bench outlines with no words (the fridge, the
/// dishwasher and the pantry carry their own short marks); and no two words ever sit on each other.
public enum BuiltInLabels {
    /// Kitchen fittings: cupboards near them are kitchen joinery.
    public static let kitchenFittings: Set<String> = ["sink.kitchen", "stove.fill", "oven.fill", "refrigerator.fill",
                                                      "dishwasher.fill", "bench.island", "bench.builtin"]

    /// The word printed on a built-in, or nil for none.
    public static func word(for icon: PlacedIcon, in floor: Floor) -> String? {
        guard let word = FixtureSymbols.builtInLabel(icon.symbol) else { return nil }
        guard icon.symbol == "cabinet.fill" else { return word }
        // Cupboards in a kitchen, or in the open-plan space round one, are kitchen joinery.
        if let kind = floor.room(containing: icon.position)?.kind, kind == .kitchen || kind == .dining { return nil }
        let nearKitchen = floor.icons.contains { $0.id != icon.id && kitchenFittings.contains($0.symbol) && $0.position.distance(to: icon.position) < 2.5 }
        return nearKitchen ? nil : word
    }

    /// Which word comes first when two would meet: a robe or pantry before a plain cupboard, then the bigger.
    public static func priority(_ icon: PlacedIcon) -> Double {
        let rank: Double
        switch icon.symbol {
        case "robe.builtin", "pantry.builtin", "linen.builtin": rank = 100
        case "store.builtin": rank = 50
        default: rank = 0
        }
        return rank + icon.width * icon.depth
    }

    /// A word's box on the page (or anything a word must stay off), with its owner.
    public struct Box: Sendable {
        public var id: UUID
        public var minX: Double, minY: Double, maxX: Double, maxY: Double
        public var priority: Double
        public init(id: UUID, minX: Double, minY: Double, maxX: Double, maxY: Double, priority: Double = 0) {
            self.id = id
            self.minX = minX; self.minY = minY; self.maxX = maxX; self.maxY = maxY
            self.priority = priority
        }
        func overlaps(_ o: Box) -> Bool { minX < o.maxX && o.minX < maxX && minY < o.maxY && o.minY < maxY }
    }

    /// The words that are drawn: the most important first, each only where it meets no word already
    /// kept and nothing else drawn (an obstacle with the word's own id is its own box and is ignored).
    public static func clear(_ words: [Box], of obstacles: [Box]) -> Set<UUID> {
        var kept: [Box] = []
        for w in words.sorted(by: { $0.priority > $1.priority }) {
            if kept.contains(where: { $0.overlaps(w) }) { continue }
            if obstacles.contains(where: { $0.id != w.id && $0.overlaps(w) }) { continue }
            kept.append(w)
        }
        return Set(kept.map(\.id))
    }
}
