import Foundation

// Adding a separately scanned room to a plan that already exists.
// The new piece is turned and slid over the plan, then its walls, doors and fixtures are added.
// Nothing already on the plan is changed, so edits and labels are kept.

extension Floor {
    /// The middle of the floor's outline, which the piece turns about.
    public var middle: Point2 {
        guard let b = bounds else { return .zero }
        return (b.min + b.max) / 2
    }

    /// Where a point of this floor lands once the floor is turned by `angle` about its middle and moved by `offset`.
    public func placed(_ p: Point2, angle: Double, offset: Point2) -> Point2 {
        let c = middle
        let d = p - c
        let ca = cos(angle), sa = sin(angle)
        return Point2(c.x + d.x * ca - d.y * sa + offset.x, c.y + d.x * sa + d.y * ca + offset.y)
    }

    /// A small nudge that brings the piece's nearest corner onto a corner of this plan, if one is within `reach`.
    public func snap(for piece: Floor, angle: Double, offset: Point2, reach: Double = 0.4) -> Point2 {
        var best: (Double, Point2)?
        for v in piece.vertices {
            let p = piece.placed(v.position, angle: angle, offset: offset)
            for mine in vertices {
                let d = mine.position.distance(to: p)
                if d <= reach, best == nil || d < best!.0 { best = (d, mine.position - p) }
            }
        }
        return offset + (best?.1 ?? .zero)
    }

    /// Adds the piece's walls, doors, windows and fixtures at that position. Walls join corners already
    /// here within `join` metres; a wall that is already here is not added twice. New rooms take the
    /// piece's room types and names. Returns how many walls were added.
    @discardableResult
    public mutating func merge(_ piece: Floor, angle: Double, offset: Point2, join: Double = 0.2) -> Int {
        var added = 0
        // A room that is already on the plan (scanned a second time) is not drawn again: only walls
        // that also edge a room that is new are added.
        let repeated = repeatedRooms(in: piece, angle: angle, offset: offset)
        var skip = Set<UUID>()
        if !repeated.isEmpty {
            for wall in piece.walls {
                let users = piece.rooms.filter { $0.vertexIDs.contains(wall.start) && $0.vertexIDs.contains(wall.end) }
                if !users.isEmpty, users.allSatisfy({ repeated.contains($0.id) }) { skip.insert(wall.id) }
            }
        }
        for wall in piece.walls where !skip.contains(wall.id) {
            guard case let (a, b)? = piece.ends(of: wall) else { continue }
            let p = piece.placed(a, angle: angle, offset: offset), q = piece.placed(b, angle: angle, offset: offset)
            if addWall(from: p, to: q, snap: join, thickness: wall.thickness) != nil { added += 1 }
        }
        for opening in piece.openings {
            guard let centre = piece.center(of: opening) else { continue }
            let p = piece.placed(centre, angle: angle, offset: offset)
            guard let wall = nearestWall(to: p, within: 0.3), case let (a, b)? = ends(of: wall) else { continue }
            let t = Geometry.projectedOffset(of: p, onto: a, b)
            // A door already at this spot (the shared doorway) is left alone.
            if openings.contains(where: { $0.wallID == wall.id && abs($0.offset - t) < 0.5 }) { continue }
            let len = a.distance(to: b)
            let width = min(opening.width, max(0.3, len - 0.1))
            var copy = Opening(wallID: wall.id, kind: opening.kind, offset: min(max(t, width / 2), len - width / 2), width: width,
                               height: opening.height, sill: opening.sill, flipSide: opening.flipSide, hingeAtEnd: opening.hingeAtEnd)
            copy.id = UUID()
            openings.append(copy)
        }
        for icon in piece.icons {
            // Furniture in a room that is already here would be drawn twice.
            if let home = piece.room(containing: icon.position), repeated.contains(home.id) { continue }
            var copy = icon
            copy.id = UUID()
            copy.position = piece.placed(icon.position, angle: angle, offset: offset)
            copy.rotation = icon.rotation + angle
            icons.append(copy)
        }
        let before = Set(rooms.map(\.id))
        adoptNewRooms()
        // A new room is the kind of room the piece said it was.
        for room in piece.rooms {
            let poly = piece.polygon(of: room)
            guard poly.count >= 3 else { continue }
            let c = piece.placed(Geometry.centroid(poly), angle: angle, offset: offset)
            guard let target = self.room(containing: c), !before.contains(target.id),
                  let i = rooms.firstIndex(where: { $0.id == target.id }) else { continue }
            rooms[i].kind = room.kind
            rooms[i].name = PlanNames.isAutomatic(room.name) ? "" : room.name
            rooms[i].showSize = room.showSize
        }
        // Balconies and decks outlined in this scan come with it; a balcony scanned as a room with its
        // balustrade is a balcony; every outdoor area prints its size.
        added += takeOutdoorAreas(of: piece, angle: angle, offset: offset)
        markBalconies()
        renumberRooms()
        refreshApproximate()
        measureOutdoorAreas()
        return added
    }
}
