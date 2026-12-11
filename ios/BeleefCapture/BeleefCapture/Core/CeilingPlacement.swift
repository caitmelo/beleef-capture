import Foundation

/// Where something on the ceiling (a skylight, a ceiling fan, an air con head) seen in the scan's video
/// sits on the plan. A line of sight pointing up meets no wall and no floor, so `PinGeometry` can't place
/// it (1178 Forest Rd: skylights pointed at while scanning never reached the plan). Here it goes where the
/// line of sight meets the ceiling: the height the walls around it reach, and for a double-height room or a
/// void under the roof, the higher ceiling. Works in "plan 3D" like `PinGeometry`.
public enum CeilingPlacement {
    /// Ceiling height above the floor when no wall says otherwise.
    public static let defaultHeight = 2.4
    /// How steeply the line of sight must point up to be read as looking at the ceiling (about 10 degrees).
    public static let minRise = 0.17
    /// Furthest along the line of sight a ceiling is looked for, in metres.
    public static let reach = 12.0
    /// How steeply the camera must look up for a still to be worth sending (about 30 degrees).
    public static let lookingUp = 0.5

    /// True for things that hang from or sit in the ceiling.
    public static func isOverhead(_ what: String) -> Bool {
        if case .fixture(let symbol, _, _) = MarkCatalog.item(for: what) { return BuiltInRules.overhead.contains(symbol) }
        return false
    }

    /// The ceiling heights over the floor the camera stands on, lowest first: the tops of the walls on that
    /// floor, and of the walls on the level above (the roof over a void). With no walls, 2.4 m up.
    public static func ceilings(over origin: Vec3, walls: [TrackWall], floors: [Double]) -> [Double] {
        let ground = PinGeometry.floor(below: origin.y, floors: floors) ?? (origin.y - 1.4)
        let upper = floors.filter { $0 > ground + 1.5 }.min()
        var tops: [Double] = []
        for wall in walls {
            var stands = abs(wall.bottom - ground) < 0.4
            if let upperY = upper, abs(wall.bottom - upperY) < 0.4 { stands = true }
            guard stands, wall.top > origin.y + 0.2 else { continue }
            tops.append(wall.top)
        }
        if tops.isEmpty { tops = [max(ground + defaultHeight, origin.y + 0.3)] }
        var out: [Double] = []
        for h in tops.sorted() {
            if let last = out.last, h - last < 0.3 { continue }
            out.append(h)
        }
        return out
    }

    /// True when walls standing at height `y` are found on at least three sides of `q`: the point is inside
    /// a space that reaches that high.
    public static func enclosed(_ q: Point2, at y: Double, walls: [TrackWall]) -> Bool {
        let origin = Vec3(q.x, y, q.y)
        var sides = 0
        for d in [Vec3(1, 0, 0), Vec3(-1, 0, 0), Vec3(0, 0, 1), Vec3(0, 0, -1)] {
            if walls.contains(where: { (PinGeometry.distance(origin: origin, direction: d, to: $0) ?? .infinity) < 15 }) { sides += 1 }
        }
        return sides >= 3
    }

    /// Where a line of sight pointing up meets the ceiling. A higher ceiling is used only where walls reach
    /// that high around it and no level's floor lies between (`floorBetween(q, low, high)`); otherwise the
    /// lowest. Nil when the line of sight isn't pointing up or hits a wall first.
    public static func hit(origin: Vec3, direction: Vec3, walls: [TrackWall], floors: [Double],
                           floorBetween: (Point2, Double, Double) -> Bool = { _, _, _ in false }) -> Vec3? {
        let d = direction.normalized
        guard d.y >= minRise else { return nil }
        let heights = ceilings(over: origin, walls: walls, floors: floors)
        guard let lowest = heights.first else { return nil }
        let ground = PinGeometry.floor(below: origin.y, floors: floors) ?? (origin.y - 1.4)
        var wallT = Double.infinity
        for wall in walls {
            if let t = PinGeometry.distance(origin: origin, direction: d, to: wall), t < wallT { wallT = t }
        }
        for h in heights.reversed() {
            let t = (h - origin.y) / d.y
            guard t > 0.05, t <= reach, t <= wallT + 0.05 else { continue }
            let p = origin + d * t
            if h > lowest {
                let q = Point2(p.x, p.z)
                guard enclosed(q, at: h - 0.3, walls: walls), !floorBetween(q, ground + 0.5, h - 0.3) else { continue }
            }
            return p
        }
        return nil
    }

    /// The point on the ceiling under a spot in the video at `time`. Nil when the camera wasn't recorded
    /// then, or wasn't looking up at it.
    public static func place(tap screen: Point2, at time: Double, in track: WalkTrack,
                             floorBetween: (Point2, Double, Double) -> Bool = { _, _, _ in false }) -> Vec3? {
        guard let k = track.intrinsics, let cam = PinGeometry.camera(at: time, in: track.cameras) else { return nil }
        let r = PinGeometry.ray(through: screen, camera: cam, intrinsics: k)
        return hit(origin: r.origin, direction: r.direction, walls: track.walls, floors: track.floors, floorBetween: floorBetween)
    }

    /// True when one of the plan's levels has floor (a room, not a void) at `q` with its floor height
    /// between `low` and `high`. `heights` are the levels' floor heights, lowest level first.
    public static func hasFloor(at q: Point2, from low: Double, to high: Double, floors: [Floor], heights: [Double]) -> Bool {
        for (n, floor) in floors.sorted(by: { $0.level < $1.level }).enumerated() where n < heights.count {
            guard heights[n] > low, heights[n] < high else { continue }
            if let room = floor.room(containing: q), !room.isVoid { return true }
        }
        return false
    }

    /// The room a ceiling thing at `p` and `height` belongs to: the highest level below it with a room
    /// (not a void) there. A skylight over a void on the first floor goes on the ground-floor room under it.
    public static func planRoom(at p: Point2, height: Double? = nil, floors: [Floor], heights: [Double] = []) -> (floor: Floor, room: Room)? {
        let levels = floors.sorted { $0.level < $1.level }
        for n in levels.indices.reversed() {
            if let y = height, n < heights.count, heights[n] > y - 0.5 { continue }
            if let room = levels[n].room(containing: p), !room.isVoid { return (levels[n], room) }
        }
        return RoomLocator.planRoom(at: p, floors: floors)
    }

    /// Moments the camera looked up at the ceiling, at least `gap` seconds apart and at most `limit`, so a
    /// skylight pointed at is in the stills sent to be looked at.
    public static func lookingUpTimes(_ cameras: [CameraSample], limit: Int = 8, gap: Double = 2.0) -> [Double] {
        var out: [Double] = []
        for cam in cameras where -cam.back.normalized.y >= lookingUp {
            if let last = out.last, cam.time - last < gap { continue }
            out.append(cam.time)
        }
        guard out.count > limit, limit > 0 else { return out }
        var thinned: [Double] = []
        for k in 0..<limit { thinned.append(out[k * out.count / limit]) }
        return thinned
    }
}
