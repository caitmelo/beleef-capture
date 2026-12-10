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
        // A change that clears a serious problem (a giant guessed room, overlapping rooms, crossing walls)
        // without emptying the level is always kept, even if it opens a room or removes one.
        if fixesBlockers(result, from: raw) { return [] }
        var why: [String] = []
        if isWiped(result), !isWiped(raw) {
            why.append("the level is left as little more than a line")
        }
        let rawWall = raw.drawnWallLength, wall = result.drawnWallLength
        if rawWall >= 5, wall < rawWall * 0.7 { why.append("it lost over 30% of the walls") }
        // Junk slivers (narrower than 0.8 m or under 1 m²) don't count: taking them away is the point of a clean-up.
        let rawRooms = realRoomCount(raw)
        let rooms = realRoomCount(result)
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
        // No new jagged or diagonal wall pieces.
        if result.nonOrthogonalStubs > raw.nonOrthogonalStubs + 1 { why.append("more crooked wall pieces") }
        // Like the benchmark plans: every room keeps a name and a size.
        if unlabelledRooms(result) > unlabelledRooms(raw) + max(2, rooms / 4) { why.append("rooms lost their names or sizes") }
        return why
    }

    /// Serious problems on the level: the export blockers, plus a big room closed by a guess and an item
    /// far outside the rooms (notes on the plan now, but a step that clears them is still kept).
    public static func blockerCount(_ floor: Floor) -> Int {
        // `serious`, not `isBlocker`: what stops export was relaxed, the gate's judgement was not.
        PlanQuality.check(floor).filter(\.serious).count
    }

    /// True when `result` has fewer serious problems than `raw` and still has most of its walls and rooms.
    public static func fixesBlockers(_ result: Floor, from raw: Floor) -> Bool {
        guard !isWiped(result) || isWiped(raw), !result.lostTooMuch(from: raw) else { return false }
        let before = blockerCount(raw)
        return before > 0 && blockerCount(result) < before
    }

    /// Rooms that are real rooms, not slivers the scan left behind.
    public static func realRoomCount(_ floor: Floor) -> Int {
        floor.rooms.filter { room in
            guard !room.isSection, !room.isVoid else { return false }
            let poly = floor.polygon(of: room)
            guard poly.count >= 3 else { return false }
            let xs = poly.map(\.x), ys = poly.map(\.y)
            let short = min((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0))
            return Geometry.area(poly) >= 1 && short >= 0.8
        }.count
    }

    /// Rooms with no name to print, or a room big enough for a size that doesn't show one.
    public static func unlabelledRooms(_ floor: Floor) -> Int {
        floor.rooms.filter { room in
            guard !room.isSection, !room.isVoid else { return false }
            let unnamed = room.kind == .other && room.name.trimmingCharacters(in: .whitespaces).isEmpty
            let unsized = room.showSize != true && Floor.showsSize(kind: room.kind, area: floor.area(of: room))
            return unnamed || unsized
        }.count
    }

    /// How a level measures up to the benchmark plans, in plain words: rooms closed, named and sized, no stray lines.
    /// Empty when it matches.
    public static func referenceIssues(_ floor: Floor) -> [String] {
        var out: [String] = []
        let c = closedRooms(floor)
        if c.total > c.closed { out.append("\(c.total - c.closed) room\(c.total - c.closed == 1 ? " isn't" : "s aren't") closed") }
        let unlabelled = unlabelledRooms(floor)
        if unlabelled > 0 { out.append("\(unlabelled) room\(unlabelled == 1 ? " has" : "s have") no name or size") }
        let ends = floor.openEnds.count
        if ends > 0 { out.append("\(ends) stray wall end\(ends == 1 ? "" : "s")") }
        let crooked = floor.nonOrthogonalStubs
        if crooked > 0 { out.append("\(crooked) crooked wall piece\(crooked == 1 ? "" : "s")") }
        if isWiped(floor) { out.append("the level is nearly empty") }
        return out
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

/// The gentlest ways to make a plan from a scan, used when a level has to be put back. In order: the plan as the
/// builder first draws it, then each level built straight from the scan's own walls and closed into rooms.
public enum PlanRescue {
    /// How many walls the scan holds on each of its levels, lowest first.
    public static func wallCounts(_ scan: ScanData) -> [Int] {
        scan.stories.map { story in scan.surfaces.filter { $0.kind == .wall && $0.story == story }.count }
    }

    public static func rawBuilds(_ scan: ScanData) -> [[Floor]] {
        var out: [[Floor]] = []
        var built = PlanBuilder.build(scan).floors
        for i in built.indices where !built[i].walls.isEmpty { built[i].completePlan() }
        if !built.isEmpty { out.append(built) }
        var bare: [Floor] = []
        for story in scan.stories {
            var floor = PlanBuilder.buildFloor(scan: scan, story: story, options: PlanBuilder.Options())
            floor.completePlan()
            bare.append(floor)
        }
        if !bare.isEmpty { out.append(bare) }
        return out
    }

    /// The level in `floors` that stands for `floor`: the same id, else the same level number, else the same place in the list.
    public static func match(_ floor: Floor, index: Int, in floors: [Floor]) -> Floor? {
        if let same = floors.first(where: { $0.id == floor.id }) { return same }
        if let same = floors.first(where: { $0.level == floor.level }) { return same }
        return floors.indices.contains(index) ? floors[index] : nil
    }

    /// A level good enough to put back: not a stray line, with at least a small room's worth of wall.
    public static func usable(_ floor: Floor?) -> Bool {
        guard let floor else { return false }
        return !PlanGate.isWiped(floor) && floor.drawnWallLength >= 8
    }
}
