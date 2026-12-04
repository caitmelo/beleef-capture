import Foundation

// The quality gate. A plan is never shown to anyone unless it passes. Measured against what the scan
// itself gave (and against a contractor-quality floor plan such as the reference ones): every level
// present, rooms closed, room count and total area within reach of the raw result, no more stray lines
// than the raw result, and never a level that is nothing but one line.
//
// After every automatic step (scan pipeline, rebuild, clean-up, AI check) the result is compared with
// the version before it. If it is worse, that version comes back, then a gentler pass (joins and
// squaring only, nothing taken away) is tried, and if that fails too the version before stays.

public enum PlanGate {
    /// A level that is next to nothing: a stray line or two and no room.
    public static func isWiped(_ floor: Floor) -> Bool {
        floor.drawnWallLength < 6 && floor.drawnRoomArea < 3
    }

    /// Rooms whose outline is a closed ring of walls with a real area.
    public static func closedRooms(_ floor: Floor) -> (closed: Int, total: Int) {
        let rooms = floor.rooms.filter { !$0.isSection && !$0.isVoid }
        let closed = rooms.filter { room in
            let poly = floor.polygon(of: room)
            return poly.count >= 3 && poly.count == room.vertexIDs.count
                && floor.walls(of: room).count >= room.vertexIDs.count && Geometry.area(poly) > 0.5
        }
        return (closed.count, rooms.count)
    }

    /// Why `result` is worse than `raw` for one level, in plain words. Empty when it passes.
    public static func floorFailures(_ result: Floor, against raw: Floor) -> [String] {
        var why: [String] = []
        if isWiped(result), !isWiped(raw) {
            why.append("the level is left as little more than a line")
        }
        let rawWall = raw.drawnWallLength, wall = result.drawnWallLength
        if rawWall >= 5, wall < rawWall * 0.7 { why.append("it lost over 30% of the walls") }
        let rawRooms = raw.rooms.filter { !$0.isSection && !$0.isVoid }.count
        let rooms = result.rooms.filter { !$0.isSection && !$0.isVoid }.count
        if rawRooms >= 2, Double(rooms) < (Double(rawRooms) * 0.7).rounded(.up) { why.append("it lost too many rooms") }
        // Total area within about 15% (a few square metres of leftover may go).
        let rawArea = raw.drawnRoomArea, area = result.drawnRoomArea
        if rawArea >= 8 {
            if rawArea - area > max(rawArea * 0.15, 6) { why.append("the total area dropped by over 15%") }
            if area > rawArea * 1.6 { why.append("the total area grew far beyond the scan") }
        }
        // Rooms stay closed.
        let rawClosed = closedRooms(raw), closed = closedRooms(result)
        if rawClosed.total > 0, closed.total > 0 {
            let before = Double(rawClosed.closed) / Double(rawClosed.total)
            let after = Double(closed.closed) / Double(closed.total)
            if after < before - 0.05 { why.append("fewer rooms are closed") }
        }
        // No more stray lines than before.
        if result.openEnds.count > raw.openEnds.count + 2 { why.append("more stray wall ends") }
        return why
    }

    /// Levels of `result` that fail against the same level of `raw`, with the reasons. A missing level fails too.
    public static func review(_ result: [Floor], against raw: [Floor]) -> [Int: [String]] {
        var out: [Int: [String]] = [:]
        for (i, was) in raw.enumerated() {
            guard result.indices.contains(i) else { out[i] = ["the level is missing"]; continue }
            let why = floorFailures(result[i], against: was)
            if !why.isEmpty { out[i] = why }
        }
        return out
    }

    /// The plan against the raw scan itself: every level present, and a believable amount of wall and room.
    public static func scanFailures(_ floors: [Floor], scan: ScanData) -> [String] {
        var why: [String] = []
        let stories = scan.stories.count
        if stories > 0, floors.count < stories { why.append("a level of the scan is missing") }
        let scanWall = scan.surfaces.filter { $0.kind == .wall }.reduce(0.0) { $0 + $1.width }
        let planWall = floors.reduce(0.0) { $0 + $1.drawnWallLength }
        if scanWall >= 8, planWall < scanWall * 0.25 { why.append("the plan has far less wall than the scan") }
        if scanWall >= 12, floors.allSatisfy({ $0.rooms.filter { !$0.isSection }.isEmpty }) { why.append("the plan has no rooms") }
        for floor in floors where isWiped(floor) && scanWall >= 12 && stories <= 1 { why.append("\(floor.name) is left as a line"); break }
        return why
    }
}

extension Floor {
    /// The gentle pass: wall ends that nearly meet are joined and fixtures squared. Nothing is taken away.
    public mutating func gentlePass() {
        _ = autoJoinNearEnds()
        _ = straightenFixtures()
    }
}

extension Project {
    /// Runs the gate over the result of the automatic steps. Any level that fails goes back to `raw`, a gentler
    /// pass is tried on it, and if that fails too it stays exactly as `raw`. Returns a plain line for each level
    /// that was put back.
    @discardableResult
    public mutating func enforceGate(against raw: [Floor]) -> [String] {
        var notes: [String] = []
        for (i, why) in PlanGate.review(floors, against: raw).sorted(by: { $0.key < $1.key }) {
            let was = raw[i]
            if floors.indices.contains(i) {
                floors[i] = was
            } else {
                floors.append(was)
            }
            let index = min(i, floors.count - 1)
            floors[index].gentlePass()
            if !PlanGate.floorFailures(floors[index], against: was).isEmpty { floors[index] = was }
            notes.append("\(was.name) kept as scanned: the automatic clean-up would have made it worse (\(why.first ?? "quality check"))")
        }
        return notes
    }
}
