import Foundation

// Which room a still from a scan's video belongs to: the room the camera stood in, on the level it
// was on. Two rooms on different floors never share stills, even where their outlines overlap on the
// plan (the first floor's office is right over the meeting room below it). Pure Foundation, tested
// with `swift test`.

extension RoomLocator {
    /// Each level's floor height worked out from the phone's own heights through the video, for a
    /// scan whose floor heights were not saved (or don't match its levels). The phone is held at
    /// about the same height on each floor for minutes, and only passes between floors on the stairs
    /// for seconds: heights that are common, grouped, give one group a floor. Nil unless exactly
    /// `levels` groups are found, at least 1.8 m apart.
    public static func levelHeights(fromPoseHeights heights: [Double], levels: Int) -> [Double]? {
        guard levels >= 2, heights.count >= 20 else { return nil }
        let bin = 0.25
        var counts: [Int: Int] = [:]
        for h in heights { counts[Int((h / bin).rounded(.down)), default: 0] += 1 }
        // A bin is a place the phone stayed: at least 3% of the video, never fewer than 5 samples.
        let needed = max(5, heights.count * 3 / 100)
        let busy = counts.filter { $0.value >= needed }.keys.sorted()
        guard !busy.isEmpty else { return nil }
        var groups: [[Int]] = [[busy[0]]]
        for b in busy.dropFirst() {
            // Bins less than a metre apart are one floor (the phone raised and lowered as it looks about).
            if Double(b - groups[groups.count - 1].last!) * bin < 1.0 { groups[groups.count - 1].append(b) } else { groups.append([b]) }
        }
        guard groups.count == levels else { return nil }
        let lows = groups.map { Double($0.first!) * bin }
        for k in 1..<lows.count where lows[k] - lows[k - 1] < 1.8 { return nil }
        // The floor is taken a metre under the lowest height the phone was held at on it.
        return lows.map { $0 - 1.0 }
    }

    /// The floor heights to use for a scan: the saved ones when there is one a level, otherwise the
    /// ones the phone's heights show. Empty when neither says.
    public static func usableFloorHeights(saved: [Double], levels: Int, poseHeights: [Double]) -> [Double] {
        if levels >= 2, saved.count == levels { return saved }
        return levelHeights(fromPoseHeights: poseHeights, levels: levels) ?? (saved.count == levels ? saved : [])
    }

    /// The room the phone stood in for a still: inside a room's outline on the level the phone was
    /// on (`inside` true), or, when it stood in no room on that level (a doorway, the top of the
    /// stairs), the nearest room on that level (`inside` false). With no level known, the first room
    /// containing the spot on any level. `level` is the index of the floor in level order.
    public static func stillRoom(at spot: Point2, height: Double?, floors: [Floor],
                                 floorHeights: [Double]) -> (floor: Floor, room: Room, inside: Bool, level: Int?)? {
        let ordered = floors.sorted { $0.level < $1.level }
        var known: Int?
        if let height, ordered.count >= 2, floorHeights.count == ordered.count,
           let k = level(ofHeight: height, floorHeights: floorHeights.sorted()), ordered.indices.contains(k) {
            known = k
        }
        if let k = known {
            let floor = ordered[k]
            if let room = floor.room(containing: spot) { return (floor, room, true, k) }
            var best: (Room, Double)?
            for room in floor.rooms {
                let poly = floor.polygon(of: room)
                guard poly.count >= 3 else { continue }
                var d = Double.greatestFiniteMagnitude
                for i in poly.indices { d = min(d, Geometry.distance(from: spot, toSegment: poly[i], poly[(i + 1) % poly.count])) }
                if best == nil || d < best!.1 { best = (room, d) }
            }
            return best.map { (floor, $0.0, false, k) }
        }
        for (k, floor) in ordered.enumerated() {
            if let room = floor.room(containing: spot) { return (floor, room, true, ordered.count == 1 ? k : nil) }
        }
        return nil
    }
}

/// Keeps every still in the room the camera was in after the AI has sorted the stills into rooms.
public enum FrameRoomLock {
    /// `assigned`: the room each still was sorted into; `original`: the room the camera position
    /// gave it; `placed`: the camera stood inside that room's outline; `levels`: the level the phone
    /// was on, when known. A placed still keeps its room. A still the AI moved goes back when the room
    /// it was moved to is only ever seen on another level (from the placed stills), so rooms on
    /// different floors never share stills.
    public static func apply(assigned: [String], original: [String], placed: [Bool], levels: [Int?]) -> [String] {
        guard assigned.count == original.count, placed.count == original.count, levels.count == original.count else { return assigned }
        var roomLevels: [String: Set<Int>] = [:]
        for i in original.indices where placed[i] {
            if let l = levels[i] { roomLevels[ConditionReport.normalise(original[i]), default: []].insert(l) }
        }
        var out = assigned
        for i in out.indices {
            if placed[i] {
                out[i] = original[i]
                continue
            }
            guard let l = levels[i], let there = roomLevels[ConditionReport.normalise(out[i])], !there.isEmpty else { continue }
            if !there.contains(l) { out[i] = original[i] }
        }
        return out
    }
}

extension FrameSampling {
    /// Areas of a whole building rather than a room (fire services, exit signs and smoke detectors
    /// are all over it): read from stills of every room, since none were filmed "in" them.
    public static func isBuildingWide(_ area: String) -> Bool {
        let n = ConditionReport.normalise(area)
        return n.hasPrefix("fireand") || n.hasPrefix("fireservice") || n.hasPrefix("firesafety") || n == "services"
    }

    /// The stills to read for a building-wide area: every room's footage, thinned evenly to `cap`.
    public static func buildingWideSample(_ frames: [(index: Int, time: Double, marked: Bool)], cap: Int) -> [Int] {
        sample(frames.map { (index: $0.index, time: $0.time, marked: false) }, cap: cap)
    }
}
