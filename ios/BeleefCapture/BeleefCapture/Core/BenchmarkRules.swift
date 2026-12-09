import Foundation

// What the benchmark plans always get right, done by the app after every scan and rebuild:
// square walls with no stray diagonal pieces, balconies (not rooms) behind sliding doors upstairs,
// sliding doors (not swing doors) out to them, robes and cupboards (not rooms, never stairs) behind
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

        // 4. Stairs are only real where they are long and wide enough to climb. A short or narrow "stair" is a
        //    cupboard; in a bedroom it is a robe only when it has a robe's shape against a wall, and
        //    otherwise it goes (a bedroom is never given a robe just for being a bedroom). A room named
        //    for stairs with none in it loses the name.
        let segments = wallSegments
        var misreads = Set<UUID>()
        for i in icons.indices where icons[i].symbol == "stairs" || icons[i].symbol == "stairs.down" {
            let long = max(icons[i].width, icons[i].depth), short = min(icons[i].width, icons[i].depth)
            guard short < 0.7 || long < 1.5 else { continue }
            let kind = room(containing: icons[i].position)?.kind
            if kind == .bedroom || kind == .wir {
                if BuiltInEvidence.looksLikeRobe(icons[i], walls: segments) {
                    icons[i].symbol = "robe.builtin"
                    icons[i].source = "scan"
                    done.append("Changed a stair that was too small to climb into a robe (against the wall, robe sized)")
                } else {
                    misreads.insert(icons[i].id)
                    done.append("Removed a stair that was too small to climb")
                }
            } else {
                icons[i].symbol = "cabinet.fill"
                done.append("Changed a stair that was too small to climb into a cupboard")
            }
        }
        if !misreads.isEmpty { icons.removeAll { misreads.contains($0.id) } }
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
