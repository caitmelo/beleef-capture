import Foundation

// Offline rules run on every finished scan, with no phone signal and no taps: they name what the
// scanner could not (garages, ensuites, walk-in robes), stop indoor rooms being read as outdoor
// ones, and take out things that cannot be where the scanner put them. Each is deliberately
// cautious: when the evidence is thin the room is left exactly as scanned.

extension Floor {
    /// Furniture that only stands indoors. Outdoor furniture (a table and chairs) is left out on
    /// purpose: it is what a balcony has.
    static let indoorOnlySymbols: Set<String> = ["bed.double.fill", "sofa.fill", "tv.fill", "robe.builtin", "fireplace.fill"]

    /// A room with a bed, a sofa or a built-in robe in it is not a balcony, a deck or a void.
    public func hasIndoorFurniture(_ room: Room) -> Bool {
        let poly = polygon(of: room)
        guard poly.count >= 3 else { return false }
        return icons.contains { Floor.indoorOnlySymbols.contains($0.symbol) && Geometry.contains(poly, $0.position) }
    }

    // MARK: Garages

    /// A wide door in an outside wall, onto a room with nothing of a home's in it, is a garage door.
    /// Only on the ground level. The room becomes a Garage: counted as garage area, never internal.
    @discardableResult
    public mutating func detectGarages(isGroundLevel: Bool) -> [String] {
        guard isGroundLevel else { return [] }
        var made: [String] = []
        let indoor: Set<String> = ["bed.double.fill", "sofa.fill", "tv.fill", "robe.builtin", "toilet.fill", "bathtub.fill", "shower.fill",
                                   "stove.fill", "oven.fill", "refrigerator.fill", "dishwasher.fill", "sink.kitchen", "fireplace.fill"]
        for room in rooms where room.kind == .other && !room.isSection && !room.isVoid && (room.name.isEmpty || PlanNames.isAutomatic(room.name)) {
            let size = area(of: room)
            guard size >= 14, size <= 70 else { continue }
            let poly = polygon(of: room)
            guard poly.count >= 3 else { continue }
            if icons.contains(where: { indoor.contains($0.symbol) && Geometry.contains(poly, $0.position) }) { continue }
            let mine = Set(walls(of: room).map(\.id))
            let wideDoor = openings.contains { o in
                guard mine.contains(o.wallID), o.kind != .window, o.width >= 2.2 else { return false }
                return rooms(besideWall: o.wallID).count == 1
            }
            let hasCar = icons.contains { $0.symbol == "car.fill" && Geometry.contains(poly, $0.position) }
            guard wideDoor || hasCar else { continue }
            setKind(.garage, of: room.id)
            made.append("Garage")
        }
        if !made.isEmpty { renumberRooms() }
        return made
    }

    // MARK: Ensuites and walk-in robes

    /// The rooms a room opens into: those on the far side of a wall that has a door or an opening in it.
    func connectedRooms(_ room: Room) -> [Room] {
        var out: [Room] = []
        for wall in walls(of: room) where !wall.isDivider {
            guard openings.contains(where: { $0.wallID == wall.id && $0.kind != .window }) else { continue }
            for other in rooms(besideWall: wall.id) where other.id != room.id && !out.contains(where: { $0.id == other.id }) {
                out.append(other)
            }
        }
        return out
    }

    /// A small room whose only way in is from a bedroom is that bedroom's ensuite (with a toilet,
    /// shower, bath or basin in it) or its walk-in robe (without). Rooms already named by hand, and
    /// rooms with more than one way in, are left alone.
    @discardableResult
    public mutating func nameEnsuitesAndRobes() -> [String] {
        var made: [String] = []
        let wet: Set<String> = ["toilet.fill", "bathtub.fill", "shower.fill", "sink.fill", "vanity.double"]
        let candidates: Set<RoomKind> = [.bathroom, .wc, .other, .storage, .wir]
        for room in rooms where !room.isSection && !room.isVoid && (room.name.isEmpty || PlanNames.isAutomatic(room.name)) {
            guard candidates.contains(room.kind) else { continue }
            let size = area(of: room)
            guard size >= 1.5, size <= 9 else { continue }
            let ways = connectedRooms(room)
            guard ways.count == 1, ways[0].kind == .bedroom else { continue }
            let poly = polygon(of: room)
            let fittings = icons.filter { Geometry.contains(poly, $0.position) }
            let hasWet = fittings.contains { wet.contains($0.symbol) }
            if hasWet {
                // A toilet alone in a closet-sized room is still a WC; anything more is an ensuite.
                if room.kind == .wc, fittings.filter({ wet.contains($0.symbol) }).count == 1, size < 2.2 { continue }
                if room.kind != .ensuite {
                    setKind(.ensuite, of: room.id)
                    made.append("Ensuite")
                }
            } else if room.kind == .other || room.kind == .storage {
                // No fittings: a robe, when it is big enough to walk into.
                guard size >= 2.0, let e = Geometry.orientedExtents(poly), e.width >= 1.2 else { continue }
                setKind(.wir, of: room.id)
                made.append("Walk-in robe")
            }
        }
        if !made.isEmpty { renumberRooms() }
        return made
    }

    // MARK: Shower cubicles

    /// A shower cubicle walled off inside a bathroom is not a cupboard. A tiny room that the scan
    /// called Storage but that holds a shower or bath, or opens only into a bathroom, ensuite or WC,
    /// is named Shower and left as part of the wet area.
    @discardableResult
    public mutating func fixShowerCubicles() -> Int {
        var fixed = 0
        for room in rooms where room.kind == .storage && !room.isSection && (room.name.isEmpty || PlanNames.isAutomatic(room.name)) {
            let size = area(of: room)
            guard size <= 2.4 else { continue }
            let poly = polygon(of: room)
            let showerInside = icons.contains { ($0.symbol == "shower.fill" || $0.symbol == "bathtub.fill") && Geometry.contains(poly, $0.position) }
            let wetNeighbours: Set<RoomKind> = [.bathroom, .ensuite, .wc]
            let sharing = Set(walls(of: room).flatMap { rooms(besideWall: $0.id) }.filter { $0.id != room.id }.map(\.kind))
            let ways = connectedRooms(room)
            let opensIntoWet = ways.count >= 1 && ways.allSatisfy { wetNeighbours.contains($0.kind) }
            let againstWet = !sharing.isEmpty && !sharing.isDisjoint(with: wetNeighbours)
            guard showerInside || (opensIntoWet && againstWet) else { continue }
            guard let i = rooms.firstIndex(where: { $0.id == room.id }) else { continue }
            rooms[i].kind = .other
            rooms[i].name = "Shower"
            rooms[i].showSize = false
            fixed += 1
        }
        return fixed
    }

    // MARK: Fixtures that cannot be where they are

    /// Takes out stairs, and fittings, standing in a room they cannot be in: stairs in a bedroom or
    /// wet room, a cooker in a bathroom, a toilet on a balcony. A studio or open-plan room can hold a bed,
    /// a cooker and a sofa, so those rooms are never judged. Returns how many went.
    @discardableResult
    public mutating func dropImpossibleFixtures() -> Int {
        let stairsNever: Set<RoomKind> = [.bedroom, .wir, .ensuite, .bathroom, .wc, .laundry, .storage]
        let cookingNever: Set<RoomKind> = [.wir, .ensuite, .bathroom, .wc, .balcony, .deck]
        let wetNever: Set<RoomKind> = [.wir, .balcony, .deck, .patio, .alfresco]
        // Decided first, then removed: the room lookup reads the plan while the list is being changed.
        var impossible = Set<UUID>()
        for icon in icons where !icon.isShape {
            guard let home = room(containing: icon.position) else { continue }
            let kind = home.kind
            let s = icon.symbol
            // A small kitchen or kitchenette cannot hold a flight of stairs.
            if s.hasPrefix("stairs"), kind == .kitchen, area(of: home) < 12 {
                impossible.insert(icon.id)
            } else if s.hasPrefix("stairs"), stairsNever.contains(kind) {
                impossible.insert(icon.id)
            } else if s == "stove.fill" || s == "oven.fill" || s == "dishwasher.fill", cookingNever.contains(kind) {
                impossible.insert(icon.id)
            } else if s == "toilet.fill" || s == "bathtub.fill" || s == "shower.fill", wetNever.contains(kind) {
                impossible.insert(icon.id)
            }
        }
        guard !impossible.isEmpty else { return 0 }
        icons.removeAll { impossible.contains($0.id) }
        return impossible.count
    }

    // MARK: All of them

    /// Every offline rule, in the order they make sense. Returns short lines for the scan's record.
    @discardableResult
    public mutating func applyScanAutoRules(isGroundLevel: Bool) -> [String] {
        var done: [String] = []
        done += detectGarages(isGroundLevel: isGroundLevel)
        done += nameEnsuitesAndRobes()
        let cubicles = fixShowerCubicles()
        if cubicles > 0 { done.append("Shower") }
        let dropped = dropImpossibleFixtures()
        if dropped > 0 { done.append("Removed \(dropped) misplaced item\(dropped == 1 ? "" : "s")") }
        if !done.isEmpty { renumberRooms() }
        return done
    }
}

extension Project {
    /// The offline rules on every level, ground level first.
    @discardableResult
    public mutating func applyScanAutoRules() -> [String] {
        let ground = floors.map(\.level).min() ?? 0
        var done: [String] = []
        for i in floors.indices {
            done += floors[i].applyScanAutoRules(isGroundLevel: floors[i].level == ground)
        }
        return done
    }
}

// MARK: - A new floor, when height and barometer agree

extension FloorTracker {
    /// The camera's climb and the barometer's agree: both say the phone is about a storey or more
    /// away from where it was, and within 0.8 m of each other. Both in metres, up positive.
    public static func barometerConfirms(heightChange: Double, barometerChange: Double) -> Bool {
        guard abs(heightChange) >= 2.0 else { return false }
        guard heightChange * barometerChange > 0 else { return false }
        return abs(heightChange - barometerChange) <= 0.8
    }
}
