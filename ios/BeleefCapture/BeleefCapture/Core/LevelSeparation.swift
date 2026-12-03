import Foundation

// Keeps the levels of a home apart. A scan that lost its place on the stairs can come back with the
// upper floor in the same heights as the ground floor and turned by some angle: two floors drawn
// over each other. Nothing here needs RoomPlan or UIKit, so it is testable.

public enum LevelSeparation {
    /// The outline round a set of points (convex), anticlockwise.
    static func hull(_ points: [Point2]) -> [Point2] {
        let pts = points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        guard pts.count >= 3 else { return pts }
        var lower: [Point2] = []
        for p in pts {
            while lower.count >= 2, (lower[lower.count - 1] - lower[lower.count - 2]).cross(p - lower[lower.count - 1]) <= 0 {
                lower.removeLast()
            }
            lower.append(p)
        }
        var upper: [Point2] = []
        for p in pts.reversed() {
            while upper.count >= 2, (upper[upper.count - 1] - upper[upper.count - 2]).cross(p - upper[upper.count - 1]) <= 0 {
                upper.removeLast()
            }
            upper.append(p)
        }
        lower.removeLast()
        upper.removeLast()
        return lower + upper
    }

    /// The ground a set of walls covers: the outline round their ends.
    static func footprint(_ surfaces: [ScanSurface]) -> [Point2] {
        var ends: [Point2] = []
        for s in surfaces where s.kind == .wall {
            ends.append(s.a)
            ends.append(s.b)
        }
        return hull(ends)
    }

    /// How much of the smaller of two outlines lies inside the other, 0 to 1.
    static func overlapShare(_ a: [Point2], _ b: [Point2]) -> Double {
        guard a.count >= 3, b.count >= 3 else { return 0 }
        let all = a + b
        let minX = all.map(\.x).min() ?? 0, maxX = all.map(\.x).max() ?? 0
        let minY = all.map(\.y).min() ?? 0, maxY = all.map(\.y).max() ?? 0
        // A grid fine enough for a small room and coarse enough for a warehouse.
        let step = max(0.2, max(maxX - minX, maxY - minY) / 120)
        var inA = 0, inB = 0, inBoth = 0
        var y = minY + step / 2
        while y < maxY {
            var x = minX + step / 2
            while x < maxX {
                let p = Point2(x, y)
                let ia = Geometry.contains(a, p), ib = Geometry.contains(b, p)
                if ia { inA += 1 }
                if ib { inB += 1 }
                if ia && ib { inBoth += 1 }
                x += step
            }
            y += step
        }
        let smaller = min(inA, inB)
        return smaller > 0 ? Double(inBoth) / Double(smaller) : 0
    }

    /// A wall's direction folded into a quarter turn, in degrees from 0 up to 90.
    static func folded(_ axis: Point2) -> Double {
        var d = atan2(axis.y, axis.x) * 180 / Double.pi
        d = d.truncatingRemainder(dividingBy: 90)
        if d < 0 { d += 90 }
        return d
    }

    /// How far apart two folded directions are, 0 to 45 degrees.
    static func apart(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 90)
        return min(d, 90 - d)
    }

    /// The direction most of these walls run along (folded, degrees), weighted by length.
    static func mainDirection(_ walls: [ScanSurface]) -> Double? {
        var sx = 0.0, sy = 0.0
        for w in walls {
            let a = folded(w.axis) * 4 * Double.pi / 180
            sx += cos(a) * w.width
            sy += sin(a) * w.width
        }
        guard sx != 0 || sy != 0 else { return nil }
        var d = atan2(sy, sx) * 180 / Double.pi / 4
        if d < 0 { d += 90 }
        return d
    }

    /// True when RoomPlan's own levels sit over each other: stacked floors, whatever their heights say.
    /// A sunken room beside or inside the main floor is not that: it is a small part of the level and
    /// its walls don't cut through the others.
    static func storiesAreStacked(_ scan: ScanData) -> Bool {
        let stories = scan.stories
        guard stories.count >= 2 else { return false }
        let walls = stories.map { s in scan.surfaces.filter { $0.story == s && $0.kind == .wall } }
        let prints = walls.map { footprint($0) }
        for i in prints.indices {
            for j in prints.indices where j > i {
                guard overlapShare(prints[i], prints[j]) > 0.3 else { continue }
                let areaI = Geometry.area(prints[i]), areaJ = Geometry.area(prints[j])
                let wholeFloor = min(areaI, areaJ) >= 0.4 * max(areaI, areaJ)
                var crossings = 0
                for p in walls[i] {
                    for q in walls[j] where StretchAligner.crosses(p, q) { crossings += 1 }
                }
                if wholeFloor || crossings >= 2 { return true }
            }
        }
        return false
    }

    /// Finds, on each level, a second set of walls turned more than 10° from the first and lying over
    /// it, and moves that set onto a level of its own, turned to match the first. That is what a scan
    /// looks like when the camera lost its place between two floors. Returns how many levels were made.
    @discardableResult
    static func splitTurnedLevels(_ scan: inout ScanData) -> Int {
        var made = 0
        // A few passes, in case three floors landed on one.
        for _ in 0..<3 {
            var changed = false
            for story in scan.stories {
                if splitOne(&scan, story: story) {
                    made += 1
                    changed = true
                    break
                }
            }
            if !changed { break }
        }
        return made
    }

    private static func splitOne(_ scan: inout ScanData, story: Int) -> Bool {
        let wallIDs = scan.surfaces.indices.filter { scan.surfaces[$0].story == story && scan.surfaces[$0].kind == .wall }
        let long = wallIDs.filter { scan.surfaces[$0].width >= 0.5 }
        let total = long.reduce(0.0) { $0 + scan.surfaces[$1].width }
        guard long.count >= 6, total > 0 else { return false }
        // The main direction, then the main direction of what is left.
        guard let first = peak(long.map { scan.surfaces[$0] }) else { return false }
        let rest = long.filter { apart(folded(scan.surfaces[$0].axis), first) > 7 }
        guard rest.count >= 3, let second = peak(rest.map { scan.surfaces[$0] }) else { return false }
        guard apart(first, second) > 10 else { return false }
        let groupB = long.filter { apart(folded(scan.surfaces[$0].axis), second) <= 7 }
        let groupA = long.filter { apart(folded(scan.surfaces[$0].axis), first) <= 7 }
        let lengthB = groupB.reduce(0.0) { $0 + scan.surfaces[$1].width }
        guard groupB.count >= 3, groupA.count >= 3, lengthB >= 8, lengthB >= total * 0.25 else { return false }
        let printA = footprint(groupA.map { scan.surfaces[$0] }), printB = footprint(groupB.map { scan.surfaces[$0] })
        guard overlapShare(printA, printB) > 0.3 else { return false }

        let wallsA = groupA.map { scan.surfaces[$0] }, wallsB = groupB.map { scan.surfaces[$0] }
        func nearest(_ p: Point2, _ walls: [ScanSurface]) -> Double {
            walls.map { Geometry.distance(from: p, toSegment: $0.a, $0.b) }.min() ?? .infinity
        }
        /// Which set something belongs to: by its direction when that is clear, else by the nearer wall.
        func isB(direction: Double?, at p: Point2) -> Bool {
            if let d = direction {
                let toA = apart(d, first), toB = apart(d, second)
                if toB <= 7, toA > 7 { return true }
                if toA <= 7, toB > 7 { return false }
            }
            return nearest(p, wallsB) < nearest(p, wallsA)
        }
        let newStory = (scan.stories.max() ?? story) + 1
        // Turn the second set by the smallest angle that brings it square with the first.
        var turn = first - second
        if turn > 45 { turn -= 90 }
        if turn < -45 { turn += 90 }
        let angle = turn * Double.pi / 180
        let pivot = wallsB.map(\.center).reduce(Point2.zero, +) / Double(max(1, wallsB.count))
        func moved(_ p: Point2) -> Point2 { StretchAligner.turn(p - pivot, angle) + pivot }

        for i in scan.surfaces.indices where scan.surfaces[i].story == story {
            let s = scan.surfaces[i]
            guard isB(direction: folded(s.axis), at: s.center) else { continue }
            scan.surfaces[i].story = newStory
            scan.surfaces[i].center = moved(s.center)
            scan.surfaces[i].axis = StretchAligner.turn(s.axis, angle)
        }
        for i in scan.objects.indices where scan.objects[i].story == story {
            let o = scan.objects[i]
            let direction = folded(Point2(cos(o.rotation), sin(o.rotation)))
            guard isB(direction: direction, at: o.center) else { continue }
            scan.objects[i].story = newStory
            scan.objects[i].center = moved(o.center)
            scan.objects[i].rotation += angle
        }
        for i in scan.sections.indices where scan.sections[i].story == story {
            guard isB(direction: nil, at: scan.sections[i].center) else { continue }
            scan.sections[i].story = newStory
            scan.sections[i].center = moved(scan.sections[i].center)
        }
        return true
    }

    /// The strongest wall direction in 5° steps, refined to the weighted average of walls within 7° of it.
    private static func peak(_ walls: [ScanSurface]) -> Double? {
        guard !walls.isEmpty else { return nil }
        var bins = [Double](repeating: 0, count: 18)
        for w in walls {
            let k = Int((folded(w.axis) / 5).rounded()) % 18
            bins[k] += w.width
        }
        var best = 0
        for k in bins.indices where bins[k] + bins[(k + 1) % 18] + bins[(k + 17) % 18] > bins[best] + bins[(best + 1) % 18] + bins[(best + 17) % 18] {
            best = k
        }
        let centre = Double(best) * 5
        return mainDirection(walls.filter { apart(folded($0.axis), centre) <= 7 }) ?? centre
    }

    /// Turns each level so its walls run the same way as the biggest level's. Floors of one building
    /// share their directions; a level that came back turned (the camera drifted or lost its place)
    /// is brought square by the smallest turn, about its own middle. Returns how many were turned.
    @discardableResult
    static func squareLevelsTogether(_ scan: inout ScanData) -> Int {
        let stories = scan.stories
        guard stories.count >= 2 else { return 0 }
        func walls(_ story: Int) -> [ScanSurface] { scan.surfaces.filter { $0.story == story && $0.kind == .wall } }
        func length(_ story: Int) -> Double { walls(story).reduce(0) { $0 + $1.width } }
        guard let lead = stories.max(by: { length($0) < length($1) }), let target = mainDirection(walls(lead)) else { return 0 }
        var turnedCount = 0
        for story in stories where story != lead {
            let mine = walls(story)
            guard mine.count >= 3, let direction = mainDirection(mine) else { continue }
            var turn = target - direction
            if turn > 45 { turn -= 90 }
            if turn < -45 { turn += 90 }
            guard abs(turn) > 3 else { continue }
            let angle = turn * Double.pi / 180
            let pivot = mine.map(\.center).reduce(Point2.zero, +) / Double(mine.count)
            func moved(_ p: Point2) -> Point2 { StretchAligner.turn(p - pivot, angle) + pivot }
            for i in scan.surfaces.indices where scan.surfaces[i].story == story {
                scan.surfaces[i].center = moved(scan.surfaces[i].center)
                scan.surfaces[i].axis = StretchAligner.turn(scan.surfaces[i].axis, angle)
            }
            for i in scan.objects.indices where scan.objects[i].story == story {
                scan.objects[i].center = moved(scan.objects[i].center)
                scan.objects[i].rotation += angle
            }
            for i in scan.sections.indices where scan.sections[i].story == story {
                scan.sections[i].center = moved(scan.sections[i].center)
            }
            for i in scan.outdoor.indices where scan.outdoor[i].story == story {
                scan.outdoor[i].points = scan.outdoor[i].points.map(moved)
            }
            turnedCount += 1
        }
        return turnedCount
    }

    // MARK: Putting a floor over the one below

    public struct Placement: Sendable {
        public var fit: StretchAligner.Fit
        /// How the position was found: "stairs", "outline" or "centre".
        public var by: String
    }

    /// Where a floor scanned in axes of its own goes over the rest of the home. It is squared to the
    /// home's directions; the compass picks which of the four square turns; the stairs, or failing
    /// that the outline, say where it sits. Levels are always drawn apart, so a poor placement only
    /// affects how the floors stack in 3D.
    static func place(_ piece: ScanData, over base: ScanData, baseHeading: Double?, pieceHeading: Double?) -> Placement {
        let baseWalls = base.surfaces.filter { $0.kind == .wall }
        let pieceWalls = piece.surfaces.filter { $0.kind == .wall }
        let basePrint = footprint(baseWalls)
        let baseDir = mainDirection(baseWalls) ?? 0, pieceDir = mainDirection(pieceWalls) ?? 0
        // The four turns that make the floor square with the home.
        var turns: [Double] = (0..<4).map { (baseDir - pieceDir + Double($0) * 90) * Double.pi / 180 }
        turns = turns.map { $0.remainder(dividingBy: 2 * Double.pi) }
        // The compass: a plan direction turns by the difference between the two headings.
        var wanted: Double?
        if let b = baseHeading, let p = pieceHeading { wanted = ((p - b) * Double.pi / 180).remainder(dividingBy: 2 * Double.pi) }

        func turned(_ angle: Double) -> [ScanSurface] {
            pieceWalls.map { w in
                var w = w
                w.center = StretchAligner.turn(w.center, angle)
                w.axis = StretchAligner.turn(w.axis, angle)
                return w
            }
        }
        func centre(_ poly: [Point2]) -> Point2 {
            guard !poly.isEmpty else { return .zero }
            return poly.reduce(Point2.zero, +) / Double(poly.count)
        }
        /// The best slide for one turn: over the stairs when both saw them, else where the outlines overlap most.
        func slide(_ angle: Double) -> (shift: Point2, score: Double, by: String) {
            let walls = turned(angle)
            let outline = footprint(walls)
            let stairsBelow = base.objects.filter { $0.category == "stairs" && $0.tag == nil }
            let stairsHere = piece.objects.filter { $0.category == "stairs" }
            if let below = stairsBelow.first, let here = stairsHere.first {
                let shift = below.center - StretchAligner.turn(here.center, angle)
                let score = overlapShare(basePrint, outline.map { $0 + shift })
                return (shift: shift, score: score + 1, by: "stairs")
            }
            let home = centre(basePrint), mine = centre(outline)
            let centred = home - mine
            var best: (shift: Point2, score: Double, by: String) = (shift: centred, score: overlapShare(basePrint, outline.map { $0 + centred }), by: "centre")
            // Try the floor flush with each side of the home as well.
            let u = Point2(cos(baseDir * Double.pi / 180), sin(baseDir * Double.pi / 180)), v = Point2(-u.y, u.x)
            func span(_ poly: [Point2], _ axis: Point2) -> (lo: Double, hi: Double) {
                let values = poly.map { $0.dot(axis) }
                return (values.min() ?? 0, values.max() ?? 0)
            }
            let bu = span(basePrint, u), bv = span(basePrint, v), pu = span(outline, u), pv = span(outline, v)
            let alongU = [bu.lo - pu.lo, bu.hi - pu.hi, (bu.lo + bu.hi - pu.lo - pu.hi) / 2]
            let alongV = [bv.lo - pv.lo, bv.hi - pv.hi, (bv.lo + bv.hi - pv.lo - pv.hi) / 2]
            for du in alongU {
                for dv in alongV {
                    let shift = u * du + v * dv
                    let score = overlapShare(basePrint, outline.map { $0 + shift })
                    if score > best.score + 0.02 { best = (shift: shift, score: score, by: "outline") }
                }
            }
            return best
        }

        var chosen: (angle: Double, shift: Point2, score: Double, by: String)?
        for angle in turns {
            let s = slide(angle)
            var score = s.score
            // The compass is rough indoors: it only has to pick between turns 90° apart.
            if let wanted {
                let off = abs((angle - wanted).remainder(dividingBy: 2 * Double.pi))
                score += off < Double.pi / 4 ? 0.5 : 0
            } else if abs(angle) < Double.pi / 4 {
                // No compass: prefer the smallest turn.
                score += 0.05
            }
            if chosen == nil || score > (chosen?.score ?? 0) {
                chosen = (angle: angle, shift: s.shift, score: score, by: s.by)
            }
        }
        guard let pick = chosen else {
            return Placement(fit: StretchAligner.Fit(angle: 0, shift: Point2.zero, matched: 0), by: "centre")
        }
        return Placement(fit: StretchAligner.Fit(angle: pick.angle, shift: pick.shift, matched: 0), by: pick.by)
    }

    /// Puts everything in a scan on one level.
    static func force(_ scan: inout ScanData, onto level: Int) {
        for i in scan.surfaces.indices { scan.surfaces[i].story = level }
        for i in scan.objects.indices { scan.objects[i].story = level }
        for i in scan.sections.indices { scan.sections[i].story = level }
        for i in scan.outdoor.indices { scan.outdoor[i].story = level }
    }
}
