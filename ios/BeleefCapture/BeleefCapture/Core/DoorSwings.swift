import Foundation

// Which way a scanned door opens is not in the scan, so it is guessed the way plans are usually
// drawn, and one tap flips it.

extension Floor {
    /// The side a door most likely swings to and the end it is hinged at.
    /// - A door between a passage and a room opens into the room.
    /// - A door between two rooms opens into the larger one.
    /// - A door with a room on one side only (the front door) opens inwards.
    /// - The hinge goes at the end nearer a corner, so the open door rests against the side wall.
    /// Returns nil when there is nothing to go on.
    public func likelySwing(of door: Opening) -> (flipSide: Bool, hingeAtEnd: Bool)? {
        guard let wall = self.wall(door.wallID), case let (a, b)? = ends(of: wall) else { return nil }
        let v = b - a
        let len = v.length
        guard len > 0.3 else { return nil }
        let d = Point2(v.x / len, v.y / len)
        let n = d.perpendicular
        let c = a + d * door.offset
        let near = room(containing: c + n * 0.45)   // the side an unflipped door opens to
        let far = room(containing: c - n * 0.45)
        func isPassage(_ r: Room) -> Bool { r.kind == .hallway || r.kind == .entry || r.kind == .stairs }
        var flip: Bool
        switch (near, far) {
        case (nil, nil): return nil
        case (.some, nil): flip = false
        case (nil, .some): flip = true
        case let (.some(x), .some(y)):
            if isPassage(x) != isPassage(y) {
                flip = isPassage(x)
            } else {
                flip = area(of: y) > area(of: x)
            }
        }
        let startGap = door.offset - door.width / 2
        let endGap = len - door.offset - door.width / 2
        return (flip, endGap < startGap)
    }

    /// Sets every hinged door to its likely swing. Used once, when a plan is made from a scan.
    public mutating func guessDoorSwings() {
        for i in openings.indices where openings[i].kind == .door || openings[i].kind == .doubleDoor {
            guard let guess = likelySwing(of: openings[i]) else { continue }
            openings[i].flipSide = guess.flipSide
            openings[i].hingeAtEnd = guess.hingeAtEnd
        }
    }
}
