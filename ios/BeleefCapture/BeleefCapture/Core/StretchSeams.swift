import Foundation

/// One wall the room scanner saw in two stretches of the walk. A home is scanned as a string of short captures
/// (`StretchWatch`); when one is saved and the next starts partway along a wall, each draws its own piece of that wall:
/// end to end with a small gap, or overlapping where both saw it, a few centimetres apart and a degree or two turned.
/// Left alone the plan showed a step, a second line beside the wall, or "a new wall from that point" (office scans,
/// Dec 2026). Pieces from different stretches of the same part that lie on one line are joined back into one wall.
/// Pieces from one stretch are never joined here: the room scanner split those itself, for a reason of its own.
public enum StretchSeams {
    /// The most two pieces may be turned from each other.
    public static let maxDegrees = 5.0
    /// The most one piece may stand off the other's line where they meet.
    public static let maxOffset = 0.15
    /// The widest gap between the ends of two pieces that is still one wall (a doorway is far wider).
    public static let maxGap = 0.3
    /// A piece must carry the wall on past the other's end by this much; one lying within the other is a double
    /// (`ScanDoubles.mergeWalls`), not a seam.
    public static let minCarryOn = 0.2

    /// Whether `p` and `q` are two pieces of one wall split between stretches. `stretchesP` and `stretchesQ` are the
    /// stretches each piece is made of (more than one once pieces have been joined).
    public static func joinable(_ p: ScanSurface, _ q: ScanSurface, stretchesP: Set<Int>, stretchesQ: Set<Int>) -> Bool {
        guard p.kind == .wall, q.kind == .wall, p.story == q.story, p.piece == q.piece, p.glass == q.glass else { return false }
        guard !p.curved, !q.curved, !p.unsure, !q.unsure else { return false }
        guard !stretchesP.isEmpty, !stretchesQ.isEmpty, stretchesP.isDisjoint(with: stretchesQ) else { return false }
        // The same kind of wall: a low wall carrying on from a full one is a wall of its own.
        guard abs((p.centerY - p.height / 2) - (q.centerY - q.height / 2)) <= 0.3, abs(p.height - q.height) <= 0.6 else { return false }
        guard abs(p.axis.cross(q.axis)) <= sin(maxDegrees * Double.pi / 180) else { return false }
        let long = p.width >= q.width ? p : q
        let short = p.width >= q.width ? q : p
        let n = long.axis.perpendicular
        let half = long.width / 2
        let ta = (short.a - long.center).dot(long.axis), tb = (short.b - long.center).dot(long.axis)
        let oa = (short.a - long.center).dot(n), ob = (short.b - long.center).dot(n)
        let lo = min(ta, tb), hi = max(ta, tb)
        // How far they share the line (negative: the gap between their ends).
        let shared = min(hi, half) - max(lo, -half)
        guard shared >= -maxGap else { return false }
        // The short piece carries the wall on past one end of the long one, and only one.
        let past = hi - half, before = -half - lo
        guard max(past, before) >= minCarryOn, min(past, before) <= 0 else { return false }
        // Where they meet, the short piece stands on the long one's line: at its end nearest the long piece, and over
        // all they share.
        func offset(at t: Double) -> Double {
            guard abs(tb - ta) > 1e-9 else { return (oa + ob) / 2 }
            return oa + (ob - oa) * (t - ta) / (tb - ta)
        }
        let near = past >= before ? lo : hi
        let end = past >= before ? half : -half
        var probes = [near]
        if shared > 0 { probes.append(end) }
        return probes.allSatisfy { abs(offset(at: $0)) <= maxOffset }
    }

    /// One wall from two pieces: along their length-weighted line, from the furthest end of either to the other.
    public static func joined(_ p: ScanSurface, _ q: ScanSurface) -> ScanSurface {
        let long = p.width >= q.width ? p : q
        let short = p.width >= q.width ? q : p
        let along = short.axis.dot(long.axis) >= 0 ? short.axis : short.axis * -1
        var axis = (long.axis * long.width + along * short.width)
        axis = axis.length > 1e-9 ? axis.normalized : long.axis
        let total = max(long.width + short.width, 1e-9)
        let middle = (long.center * long.width + short.center * short.width) / total
        let ts = [long.a, long.b, short.a, short.b].map { ($0 - middle).dot(axis) }
        let lo = ts.min() ?? 0, hi = ts.max() ?? 0
        var out = long
        out.axis = axis
        out.center = middle + axis * ((lo + hi) / 2)
        out.width = hi - lo
        if short.height > long.height {
            out.height = short.height
            out.centerY = short.centerY
        }
        out.confidence = [long.confidence, short.confidence].compactMap { $0 }.max()
        return out
    }

    /// Joins every pair of pieces split between stretches, longest first, until none is left. Walls with no stretch
    /// (older scans, glass the user marked) are left as they are. Returns the walls and how many joins were made.
    public static func join(_ list: [ScanSurface]) -> (walls: [ScanSurface], joined: Int) {
        var walls = list
        var made: [Set<Int>] = list.map { wall -> Set<Int> in
            guard let k = wall.stretch else { return [] }
            return [k]
        }
        guard made.filter({ !$0.isEmpty }).count >= 2 else { return (list, 0) }
        var joins = 0
        var changed = true
        while changed {
            changed = false
            let order = walls.indices.sorted { a, b in
                walls[a].width != walls[b].width ? walls[a].width > walls[b].width : a < b
            }
            search: for i in order where walls[i].kind == .wall && !made[i].isEmpty {
                for j in order where j != i && walls[j].kind == .wall && !made[j].isEmpty {
                    guard joinable(walls[i], walls[j], stretchesP: made[i], stretchesQ: made[j]) else { continue }
                    walls[i] = joined(walls[i], walls[j])
                    made[i].formUnion(made[j])
                    walls.remove(at: j)
                    made.remove(at: j)
                    joins += 1
                    changed = true
                    break search
                }
            }
        }
        return (walls, joins)
    }
}
