import Foundation

// 164A Belmore Rd (17 Dec): the kitchen's top wall was drawn twice, the wall itself and a dashed line 0.45 m inside
// it. RoomPlan read the face of something standing against the wall in the corner (1.4 m of it, full height) as a
// wall, and ended the side wall on it instead of on the real wall. Gap closing then ran that piece on across the
// kitchen to the far wall: a second, guessed top wall, with the real one left outside the room.

extension Floor {
    /// How far (metres) in front of a wall a piece may stand and still be the face of something against it.
    public static let cornerFaceGap = 0.8
    /// The longest piece taken for such a face.
    public static let cornerFaceLength = 2.5

    /// A short wall piece `S` standing in front of a wall `L`, joined at one end to a side wall `W` and free at the
    /// other, where `L` stops (free) just past that corner on `W`'s line, is the face of something standing in the
    /// corner, not a wall. Precisely, all of:
    /// - `S` is at most 2.5 m long, with no doors or windows, one end joined to exactly one wall `W` (within 10° of
    ///   square to it) and its other end free;
    /// - `L` runs within 5° of `S`, at least as long, alongside all of it;
    /// - `L` has a free end 15–80 cm on from the corner along `W`'s direction, and within 25 cm of `W`'s line.
    /// Then `S` goes and `W` runs on to `L`'s end, which becomes the room's corner. Returns how many went.
    @discardableResult
    public mutating func dropCornerFaces() -> Int {
        var done = 0
        for _ in 0..<8 {
            guard let fix = nextCornerFace() else { break }
            walls.removeAll { $0.id == fix.face }
            for i in walls.indices {
                if walls[i].start == fix.corner { walls[i].start = fix.target }
                if walls[i].end == fix.corner { walls[i].end = fix.target }
            }
            for i in rooms.indices {
                rooms[i].vertexIDs = rooms[i].vertexIDs.compactMap { id in
                    id == fix.corner ? fix.target : (id == fix.free ? nil : id)
                }
            }
            pruneVertices()
            done += 1
        }
        return done
    }

    private func nextCornerFace() -> (face: UUID, corner: UUID, free: UUID, target: UUID)? {
        var degree: [UUID: Int] = [:]
        for w in walls { degree[w.start, default: 0] += 1; degree[w.end, default: 0] += 1 }
        let real = walls.filter { !$0.isDivider }
        for s in real where !s.isGlass {
            guard case let (sa, sb)? = ends(of: s) else { continue }
            let len = sa.distance(to: sb)
            guard len >= 0.3, len <= Self.cornerFaceLength, !openings.contains(where: { $0.wallID == s.id }) else { continue }
            for (corner, free, at) in [(s.start, s.end, sa), (s.end, s.start, sb)] {
                guard degree[corner] == 2, degree[free] == 1 else { continue }
                guard let w = real.first(where: { $0.id != s.id && ($0.start == corner || $0.end == corner) }),
                      case let (wa, wb)? = ends(of: w) else { continue }
                let far = w.start == corner ? wb : wa
                let wl = far.distance(to: at)
                guard wl > 0.3 else { continue }
                let away = (at - far) / wl
                let sAxis = (sb - sa) / len
                guard RawStretches.lineTurn(away, sAxis) >= 80 else { continue }
                for l in real where l.id != s.id && l.id != w.id {
                    guard case let (la, lb)? = ends(of: l) else { continue }
                    let ll = la.distance(to: lb)
                    guard ll >= len, RawStretches.lineTurn((lb - la) / ll, sAxis) <= 5 else { continue }
                    for (end, endID) in [(la, l.start), (lb, l.end)] where degree[endID] == 1 {
                        let on = (end - at).dot(away)
                        let off = abs((end - at).dot(away.perpendicular))
                        guard on >= 0.15, on <= Self.cornerFaceGap, off <= 0.25 else { continue }
                        // Alongside all of S.
                        let lAxis = (lb - la) / ll
                        let t1 = (sa - la).dot(lAxis), t2 = (sb - la).dot(lAxis)
                        guard min(t1, t2) >= -0.3, max(t1, t2) <= ll + 0.3 else { continue }
                        return (s.id, corner, free, endID)
                    }
                }
            }
        }
        return nil
    }
}
