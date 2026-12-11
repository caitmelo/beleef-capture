import Foundation

// Finishing another day: "Add to this scan" on a home. The camera starts with the home's saved map of the place
// (ARWorldMap) and looks for somewhere it has seen. Found: what is scanned now is in the first scan's own axes, so
// it goes onto the plan exactly where it belongs, through the same transform the plan was made with. Not found
// within 20 s: the new part is placed by a door it shares with the plan (the door it was walked through), and the
// user checks it on the usual line-up screen, where it can still be dragged and turned.

public enum AddToScan {
    /// How the new piece (built with its own transform `scanned`) lands on the home's plan (made with `home`),
    /// when the camera found its place on the home's map: both scans are in the same axes. As the line-up
    /// screen's turn about the piece's middle and move (`Floor.placed`).
    public static func placement(of piece: Floor, scanned: PlanTransform, home: PlanTransform) -> (angle: Double, offset: Point2) {
        func map(_ p: Point2) -> Point2 { home.apply(scanned.unapply(p)) }
        let o = map(.zero), x = map(Point2(1, 0))
        let angle = atan2(x.y - o.y, x.x - o.x)
        let c = piece.middle
        // placed(p) = c + R(p − c) + offset must equal map(p) = R p + o, for every p.
        let rc = Point2(c.x * cos(angle) - c.y * sin(angle), c.x * sin(angle) + c.y * cos(angle))
        return (angle, o - c + rc)
    }

    /// A door of the piece matched to a door of the plan: same kind of passage, widths within 10 cm, on a plan
    /// wall with a room on one side only (the piece goes on the other), the piece's room on the far side of the
    /// plan's wall. Of every pair, the one whose rooms overlap the plan's least (under 15% of the piece) wins.
    public static func doorPlacement(of piece: Floor, onto plan: Floor) -> (angle: Double, offset: Point2)? {
        let planRooms = plan.rooms.filter { !$0.isSection && !$0.isVoid }.map { plan.polygon(of: $0) }
        let pieceRooms = piece.rooms.filter { !$0.isSection && !$0.isVoid }
        let pieceArea = pieceRooms.reduce(0.0) { $0 + piece.area(of: $1) }
        guard pieceArea > 0.5 else { return nil }
        func passage(_ o: Opening) -> Bool { o.kind != .window }
        var best: (angle: Double, offset: Point2, overlap: Double)?
        for q in plan.openings where passage(q) {
            guard let qw = plan.wall(q.wallID), case let (qa, qb)? = plan.ends(of: qw), plan.rooms(besideWall: qw.id).filter({ !$0.isSection }).count == 1,
                  let qc = plan.center(of: q) else { continue }
            let qu = (qb - qa).normalized
            var qn = qu.perpendicular
            // Out of the plan: the side its room is not on.
            if planRooms.contains(where: { Geometry.contains($0, qc + qn * 0.3) }) { qn = -qn }
            for d in piece.openings where passage(d) && abs(d.width - q.width) <= 0.1 {
                guard let dw = piece.wall(d.wallID), case let (da, db)? = piece.ends(of: dw), let dc = piece.center(of: d) else { continue }
                let du = (db - da).normalized
                var dn = du.perpendicular
                // Into the piece: the side its room is on.
                let into = pieceRooms.contains { Geometry.contains(piece.polygon(of: $0), dc + dn * 0.3) }
                if !into { dn = -dn }
                guard pieceRooms.contains(where: { Geometry.contains(piece.polygon(of: $0), dc + dn * 0.3) }) else { continue }
                // Turn the piece's "in" onto the plan's "out", and put the two doors on each other.
                let angle = atan2(qn.y, qn.x) - atan2(dn.y, dn.x)
                let c = piece.middle
                let turned = c + rotate(dc - c, angle)
                let offset = qc - turned
                var overlap = 0.0
                for r in pieceRooms {
                    let poly = piece.polygon(of: r).map { piece.placed($0, angle: angle, offset: offset) }
                    for other in planRooms { overlap += sharedArea(poly, other) }
                }
                if best == nil || overlap < best!.overlap { best = (angle, offset, overlap) }
            }
        }
        guard let b = best, b.overlap < pieceArea * 0.15 else { return nil }
        return (b.angle, b.offset)
    }

    static func rotate(_ p: Point2, _ a: Double) -> Point2 {
        Point2(p.x * cos(a) - p.y * sin(a), p.x * sin(a) + p.y * cos(a))
    }

    /// The area two outlines share, sampled on a 10 cm grid (good enough to tell a fit from a pile-up).
    static func sharedArea(_ a: [Point2], _ b: [Point2]) -> Double {
        guard a.count >= 3, b.count >= 3 else { return 0 }
        let xs = a.map(\.x), ys = a.map(\.y)
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max(), (x1 - x0) * (y1 - y0) < 2500 else { return 0 }
        let step = 0.1
        var n = 0
        var y = y0 + step / 2
        while y < y1 {
            var x = x0 + step / 2
            while x < x1 {
                let p = Point2(x, y)
                if Geometry.contains(a, p), Geometry.contains(b, p) { n += 1 }
                x += step
            }
            y += step
        }
        return Double(n) * step * step
    }
}
