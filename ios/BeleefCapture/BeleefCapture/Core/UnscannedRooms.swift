import Foundation

// A locked room, a room too dark to scan, a room with a sleeping baby: the scan stops at an open
// wall end and nothing is invented behind it. The user is asked once, and one tap adds a room by
// hand there, with a size to type.

extension Floor {
    /// Raises one question for a level, never more: every open wall end that is left (after the
    /// scan's tidy-up and the AI check) is the same question, so it is asked once.
    @discardableResult
    public mutating func flagUnscannedSpaces() -> Int {
        var list = checks ?? []
        var raised = 0
        for end in openEnds.prefix(1) {
            guard let wall = walls.first(where: { ($0.start == end.vertexID || $0.end == end.vertexID) && !$0.isDivider }) else { continue }
            // The user already said the room there could not be got into.
            if notAccessedRooms.contains(where: { Geometry.distance(from: end.position, toPolygon: polygon(of: $0)) < 3 }) { continue }
            if list.contains(where: { $0.kind == "unscanned" }) { continue }
            list.append(PlanCheck(kind: "unscanned", text: "A room past this open wall couldn't be scanned. Add it by hand?", wallID: wall.id))
            raised += 1
        }
        if raised > 0 { checks = list }
        return raised
    }

    /// Adds a 3 m square room by hand just past the loose end of this wall, counted in the internal
    /// size, with its size shown ready to be typed over. Returns the new room, or nil.
    @discardableResult
    public mutating func addRoomByHand(pastWall wallID: UUID) -> UUID? {
        guard let wall = self.wall(wallID) else { return nil }
        guard let end = openEnds.first(where: { $0.vertexID == wall.start || $0.vertexID == wall.end }) ?? looseEnds.first(where: { $0.vertexID == wall.start || $0.vertexID == wall.end }) else { return nil }
        let side: Double = 3
        let a = end.position + end.direction * 0.15
        // Square to the page: the box grows the way the wall was heading.
        let dx: Double = end.direction.x >= 0 ? side : -side
        let dy: Double = end.direction.y >= 0 ? side : -side
        guard let id = addSection(from: a, to: Point2(a.x + dx, a.y + dy), name: "Room"),
              let i = rooms.firstIndex(where: { $0.id == id }) else { return nil }
        rooms[i].showSize = true
        rooms[i].countInInternal = true
        rooms[i].approximate = true
        return id
    }
}
