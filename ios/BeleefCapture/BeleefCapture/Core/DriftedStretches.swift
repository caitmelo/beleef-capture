import Foundation

// MARK: - Stretches scanned after the phone lost its heading

/// 1178 Forest Rd (11 Dec): about 500 s into the walk the phone's own idea of where it was turned about 84° and
/// slid several metres, with no break the app could see (relocalised 0, the camera track smooth, the mesh moving with
/// it). RoomPlan drew everything after that in the turned axes: the kitchen came out beyond the glass doors, where the
/// alfresco is, its walls crossing the house's back wall, and the family room's walls ran out through the side of the
/// house. The camera walked on without a break from the kitchen into the family room, so the stretches scanned after
/// the turn share it. So each stretch, with the stretches of its part scanned after it, is checked against the
/// stretches scanned before it: when, as scanned, they cut through or stand inside what is already there and match
/// none of it, and turned well over 15° they sit on its walls, they are all moved there together.
extension RawStretches {
    /// Smallest turn (degrees) taken as the phone having lost its heading. Smaller slides are left to the other fits.
    public static let driftTurnDegrees = 15.0

    /// How well walls sit on `base` as they are: metres matched along a base wall, less two for each wall crossing
    /// one and the length of walls standing unmatched inside what the base saw (the same count `StretchAligner.fit`
    /// ranks placements by).
    static func placementScore(_ walls: [ScanSurface], onto base: [ScanSurface]) -> Double {
        let pw = walls.filter { $0.kind == .wall && $0.width >= 0.5 }
        let bw = base.filter { $0.kind == .wall && $0.width >= 0.5 }
        guard !pw.isEmpty, let first = bw.first else { return 0 }
        var lo = first.a, hi = first.a
        for b in bw {
            for e in [b.a, b.b] {
                lo = Point2(min(lo.x, e.x), min(lo.y, e.y))
                hi = Point2(max(hi.x, e.x), max(hi.y, e.y))
            }
        }
        var matched = 0.0, crossings = 0.0, stray = 0.0
        for p in pw {
            var top = 0.0
            for b in bw {
                if abs(p.axis.cross(b.axis)) >= 0.09 {
                    if StretchAligner.crosses(p, b) { crossings += 1 }
                    continue
                }
                let d = p.center - b.center
                guard abs(d.cross(b.axis)) <= 0.15 else { continue }
                let overlap = min(p.width, b.width, (p.width + b.width) / 2 - abs(d.dot(b.axis)))
                if overlap > top { top = overlap }
            }
            if top <= 0.3 {
                let c = p.center
                if c.x > lo.x + 0.5, c.x < hi.x - 0.5, c.y > lo.y + 0.5, c.y < hi.y - 0.5 { stray += p.width }
                continue
            }
            matched += top
        }
        return matched - 2 * crossings - stray
    }

    /// Moves the stretches scanned after the phone lost its heading back onto what was scanned before (see above).
    /// Stretches the LiDAR mesh put back are left as they are. Returns a note for each move.
    @discardableResult
    public static func refitDrifted(_ stretches: inout [Stretch]) -> [String] {
        var notes: [String] = []
        guard stretches.count >= 2 else { return notes }
        for k in 1..<stretches.count {
            let s = stretches[k]
            guard !isScrap(s), s.fittedTurn == nil, s.reframed == nil else { continue }
            func sameRun(_ o: Stretch) -> Bool { o.level == s.level && o.part == s.part }
            let before = (0..<k).filter { !isScrap(stretches[$0]) && sameRun(stretches[$0]) }
            let base = before.flatMap { stretches[$0].data.surfaces.filter { $0.kind == .wall } }
            guard base.count >= 2 else { continue }
            // This stretch and the rest of its part after it: the camera carried on in the same turned axes.
            let group = (k..<stretches.count).filter { !isScrap(stretches[$0]) && stretches[$0].fittedTurn == nil && sameRun(stretches[$0]) }
            let walls = group.flatMap { stretches[$0].data.surfaces.filter { $0.kind == .wall } }
            let length = walls.filter { $0.width >= 0.5 }.reduce(0.0) { $0 + $1.width }
            let asScanned = placementScore(walls, onto: base)
            // As scanned it must clash with what is there (crossing it, inside it) more than it matches it.
            guard asScanned <= 0, let fit = StretchAligner.fit(piece: walls, onto: base) else { continue }
            let turn = abs(remainder(fit.angle, 2 * Double.pi)) * 180 / Double.pi
            guard turn >= driftTurnDegrees else { continue }
            let placed = walls.map { w -> ScanSurface in
                var t = w
                t.center = StretchAligner.place(w.center, fit)
                t.axis = StretchAligner.turn(w.axis, fit.angle)
                return t
            }
            let fitted = placementScore(placed, onto: base)
            guard fitted - asScanned >= max(5, 0.25 * length) else { continue }
            let pts = samples(stretches[k].data, step: 0.3)
            let middle = pts.isEmpty ? Point2.zero : pts.reduce(Point2.zero) { $0 + $1 } / Double(pts.count)
            let metres = StretchAligner.place(middle, fit).distance(to: middle)
            for i in group {
                StretchAligner.apply(fit, to: &stretches[i].data)
                stretches[i].reframed = (turn, metres)
            }
            let names = group.map { String($0 + 1) }.joined(separator: ", ")
            notes.append(String(format: "Stretch%@ %@ scanned after the phone lost its heading moved back onto the walls scanned before (turned %.0f° and moved %.1f m; %.1f m of wall matched)",
                                group.count == 1 ? "" : "es", names, turn, metres, fit.matched))
        }
        return notes
    }

    /// Takes out of `piece` what it shares with stretches that were moved and are already used elsewhere: Apple's copy
    /// of them still lies where the phone thought it was. Returns true when anything was taken out.
    static func dropMovedCopies(_ piece: inout ScanData, moved: [Stretch]) -> Bool {
        var ids = Set<UUID>()
        for s in moved {
            for x in s.data.surfaces { if let id = x.identifier { ids.insert(id) } }
            for o in s.data.objects { if let id = o.identifier { ids.insert(id) } }
        }
        guard !ids.isEmpty else { return false }
        let walls = piece.surfaces.filter { $0.kind == .wall }
        guard walls.contains(where: { $0.identifier.map(ids.contains) ?? false }) else { return false }
        piece.surfaces.removeAll { $0.identifier.map(ids.contains) ?? false }
        piece.objects.removeAll { $0.identifier.map(ids.contains) ?? false }
        if !piece.surfaces.contains(where: { $0.kind == .wall }) {
            piece.sections = piece.sections.filter { $0.userName != nil }
            piece.objects = []
        }
        return true
    }
}
