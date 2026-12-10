import Foundation

// What the benchmark plans always get right, done by the app after every scan and rebuild:
// square walls with no stray diagonal pieces, balconies (not rooms) behind sliding doors upstairs,
// sliding doors (not swing doors) out to them, robes and cupboards (not rooms) behind
// small doors into shallow spaces. Each pass goes through the quality gate: if it makes a level worse,
// none of it is kept.

extension Floor {
    /// How far a wall turns away from the level's two main directions, as a fraction (tan of the angle).
    func offAxis(_ wall: Wall, degrees: Double = 15) -> Bool {
        guard case let (a, b)? = ends(of: wall) else { return false }
        let theta = dominantAngle
        let u = Point2(cos(theta), sin(theta)), v = Point2(-sin(theta), cos(theta))
        let d = b - a
        let du = abs(d.dot(u)), dv = abs(d.dot(v))
        let limit = tan(degrees * .pi / 180)
        return !(dv <= du * limit || du <= dv * limit)
    }

    private func length(_ wall: Wall) -> Double {
        guard case let (a, b)? = ends(of: wall) else { return 0 }
        return a.distance(to: b)
    }

    /// A shallow strip, 2.5 m or longer, with glass (windows, sliding or glass doors) along 60% or more of an
    /// outside wall (one no other room is beside), and glass doors, a window or a doorway in the wall it shares
    /// with the room inside. A cupboard has neither.
    func isGlazedStrip(_ room: Room, longSide: Double) -> Bool {
        guard longSide >= 2.5 else { return false }
        let mine = walls(of: room).filter { !$0.isDivider }
        func glazed(_ o: Opening) -> Bool { o.kind == .window || o.kind == .slidingDoor || o.isGlassDoor }
        let outer = mine.contains { w in
            let l = length(w)
            guard l >= 0.6 * longSide, rooms(besideWall: w.id).count == 1 else { return false }
            let glass = openings.filter { $0.wallID == w.id && glazed($0) }.reduce(0.0) { $0 + $1.width }
            return glass >= 0.6 * l
        }
        guard outer else { return false }
        return mine.contains { w in
            rooms(besideWall: w.id).contains { $0.id != room.id && !$0.kind.isExternal } &&
                openings.contains { $0.wallID == w.id && (glazed($0) || $0.kind == .opening) }
        }
    }

    /// Short walls at an odd angle: the jagged and diagonal pieces a contractor would never draw.
    public var nonOrthogonalStubs: Int {
        walls.filter { !$0.isDivider && length($0) < 1.5 && offAxis($0) }.count
    }

    /// Squares the walls, clears diagonal leftovers, and sets balconies, sliding doors, robes and stairs right.
    /// Returns plain lines for what it did. Rolled back whole if the level comes out worse.
    @discardableResult
    public mutating func applyBenchmarkRules() -> [String] {
        let before = self
        var done: [String] = []

        // 1. Walls within 15° of the main directions are squared onto them.
        let squared = straighten(within: 15)
        if squared > 0 { done.append("Squared \(squared) wall\(squared == 1 ? "" : "s")") }

        // 2. Short diagonal pieces that bound no room are scan junk.
        var cleared = 0
        for w in walls where !w.isDivider && length(w) < 1.5 && offAxis(w) && rooms(besideWall: w.id).isEmpty {
            deleteWall(w.id)
            cleared += 1
        }
        if cleared > 0 {
            _ = removeStubs(shorterThan: 0.6)
            done.append("Cleared \(cleared) stray diagonal wall piece\(cleared == 1 ? "" : "s")")
        }

        // 3. Upstairs there is no terrace, deck or patio: it is a balcony.
        if level > 0 {
            for i in rooms.indices where !rooms[i].isVoid {
                let named = rooms[i].name.lowercased()
                if [.patio, .deck, .alfresco].contains(rooms[i].kind) || named.contains("terrace") {
                    rooms[i].kind = .balcony
                    if named.contains("terrace") { rooms[i].name = "" }
                    done.append("Named the outdoor area upstairs a balcony")
                }
            }
        }

        // 4. Stairs stay stairs. RoomPlan's stairs are often drawn short or narrow (only part of the flight was
        //    in view), but a stair is never turned into a cupboard or robe, or taken away: the scanner saw it.
        //    A room named for stairs with none in it loses the name.
        for i in rooms.indices where rooms[i].kind == .stairs {
            let poly = polygon(of: rooms[i])
            let hasStairs = icons.contains { ($0.symbol == "stairs" || $0.symbol == "stairs.down") && Geometry.contains(poly, $0.position) }
            if !hasStairs {
                rooms[i].kind = .other
                rooms[i].name = ""
            }
        }

        // 5. A shallow space behind a door (under 0.8 m deep) is a built-in robe or cupboard, with sliding doors.
        for room in rooms where !room.isSection && !room.isVoid && !room.kind.isExternal && room.kind != .garage {
            let poly = polygon(of: room)
            guard let ext = Geometry.orientedExtents(poly), min(ext.length, ext.width) < 0.8,
                  Geometry.area(poly) < 2.5, Geometry.area(poly) > 0.15 else { continue }
            let boundary = walls(of: room).map(\.id)
            let next = Set(boundary.flatMap { rooms(besideWall: $0) }.filter { $0.id != room.id }.map(\.kind))
            guard let i = rooms.firstIndex(where: { $0.id == room.id }) else { continue }
            // 5 Uhrig Rd: an enclosed balcony (a wintergarden) behind full-height glass doors is shallow too, but
            // glazed along its outside wall. It stays outdoor space, with its edge at the glass doors.
            if isGlazedStrip(room, longSide: max(ext.length, ext.width)) {
                rooms[i].kind = .balcony
                if PlanNames.isAutomatic(rooms[i].name) { rooms[i].name = "" }
                done.append("Kept the glazed strip behind the glass doors a balcony")
                continue
            }
            let robe = next.contains(.bedroom) || next.contains(.wir)
            rooms[i].kind = .storage
            rooms[i].name = robe ? "BIR" : (next.contains(.hallway) ? "Linen" : "Cupboard")
            rooms[i].showSize = false
            for o in openings.indices where boundary.contains(openings[o].wallID) && openings[o].kind == .door {
                openings[o].kind = .slidingDoor
            }
            done.append("Made the shallow space off \(robe ? "the bedroom" : "the room") a \(robe ? "built-in robe" : "cupboard")")
        }

        // 6. Wide or double doors out to the open upstairs, or out to an outdoor area, slide.
        for o in openings.indices where openings[o].kind == .door || openings[o].kind == .doubleDoor {
            guard openings[o].width >= 1.3 else { continue }
            let beside = rooms(besideWall: openings[o].wallID).filter { !$0.isSection }
            let indoor = beside.filter { !$0.kind.isExternal && $0.kind != .garage }
            let outdoor = beside.contains { $0.kind.isExternal }
            guard indoor.count <= 1, outdoor || level > 0 else { continue }
            openings[o].kind = .slidingDoor
            done.append("Made the doors out to the \(outdoor ? "outdoor area" : "outside") a sliding door")
        }

        renumberRooms()
        if !PlanGate.floorFailures(self, against: before).isEmpty {
            self = before
            return []
        }
        var seen = Set<String>()
        return done.filter { seen.insert($0).inserted }
    }
}
