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

    // MARK: Empty rooms

    /// 8 Asimus Cct: an empty house, so RoomPlan named nothing and most rooms came out "ROOM". Only rooms with
    /// nothing of a home's in them, still unnamed (kind other), are touched:
    /// - 7–22 m², 2.4 m or more across, with a window: a bedroom when a door closes it off; a living space
    ///   (Family, when the home already has a living room) when it opens off the rest only through a doorway.
    /// - 2.5–10 m² with no window, a door out of the house (in a wall no other room is beside) and two or more
    ///   other doors or doorways into rooms: the entry.
    @discardableResult
    public mutating func nameEmptyRooms() -> [String] {
        var made: [String] = []
        let furnished: Set<String> = ["bed.double.fill", "sofa.fill", "tv.fill", "toilet.fill", "bathtub.fill", "shower.fill", "sink.fill",
                                      "sink.kitchen", "vanity.double", "stove.fill", "oven.fill", "refrigerator.fill", "dishwasher.fill",
                                      "washer.fill", "dryer.fill", "table.furniture.fill", "chair.fill", "car.fill", "fireplace.fill",
                                      "pantry.builtin", "stairs", "stairs.down", "stairs.spiral"]
        var hasLiving = rooms.contains { $0.kind == .living || $0.kind == .family }
        let doorKinds: [OpeningKind] = [.door, .doubleDoor, .slidingDoor]
        for room in rooms where room.kind == .other && !room.isSection && !room.isVoid && (room.name.isEmpty || PlanNames.isAutomatic(room.name)) {
            let size = area(of: room)
            let poly = polygon(of: room)
            guard poly.count >= 3, let e = Geometry.orientedExtents(poly) else { continue }
            if icons.contains(where: { furnished.contains($0.symbol) && Geometry.contains(poly, $0.position) }) { continue }
            let mine = Set(walls(of: room).filter { !$0.isDivider }.map(\.id))
            let own = openings.filter { mine.contains($0.wallID) }
            let windows = own.filter { $0.kind == .window }
            let doors = own.filter { doorKinds.contains($0.kind) && !$0.isGlassDoor }
            let ways = own.filter { $0.kind == .opening }
            if size >= 7, size <= 22, min(e.length, e.width) >= 2.4, !windows.isEmpty {
                if !doors.isEmpty {
                    setKind(.bedroom, of: room.id)
                    made.append("Bedroom")
                } else if !ways.isEmpty {
                    setKind(hasLiving ? .family : .living, of: room.id)
                    made.append(hasLiving ? "Family" : "Living")
                    hasLiving = true
                }
            } else if size >= 2.5, size <= 10, windows.isEmpty {
                let out = own.filter { doorKinds.contains($0.kind) && rooms(besideWall: $0.wallID).count == 1 }
                let inside = own.filter { $0.kind != .window && rooms(besideWall: $0.wallID).count >= 2 }
                if !out.isEmpty, inside.count >= 2 {
                    setKind(.entry, of: room.id)
                    made.append("Entry")
                }
            }
        }
        if !made.isEmpty { renumberRooms() }
        return made
    }

    // MARK: Studies

    /// 5 Uhrig Rd: the small room with a desk came out "Dining 2" beside the open-plan dining. A dining room
    /// under 9 m², closed off by walls (its doors and doorways 1.2 m wide or less), holding only desk-sized tables
    /// (1.6 m or shorter) and two chairs at most, on a level that already has a bigger kitchen, dining or living
    /// space, is a study.
    @discardableResult
    public mutating func nameStudies() -> [String] {
        var made: [String] = []
        let other: Set<String> = ["bed.double.fill", "sofa.fill", "tv.fill", "toilet.fill", "bathtub.fill", "shower.fill",
                                  "sink.kitchen", "stove.fill", "oven.fill", "refrigerator.fill", "dishwasher.fill", "washer.fill"]
        for room in rooms where room.kind == .dining && !room.isSection && !room.isVoid && (room.name.isEmpty || PlanNames.isAutomatic(room.name)) {
            let size = area(of: room)
            guard size >= 3, size < 9 else { continue }
            let poly = polygon(of: room)
            guard poly.count >= 3 else { continue }
            let inside = icons.filter { Geometry.contains(poly, $0.position) }
            if inside.contains(where: { other.contains($0.symbol) }) { continue }
            let tables = inside.filter { $0.symbol.hasPrefix("table") }
            let chairs = inside.filter { $0.symbol == "chair.fill" }
            guard !tables.isEmpty, chairs.count <= 2, tables.allSatisfy({ max($0.width, $0.depth) <= 1.6 }) else { continue }
            let mine = Set(walls(of: room).map(\.id))
            let own = openings.filter { mine.contains($0.wallID) && $0.kind != .window }
            guard !own.isEmpty, own.allSatisfy({ $0.width <= 1.2 }), walls(of: room).allSatisfy({ !$0.isDivider }) else { continue }
            let bigger = rooms.contains { r in
                r.id != room.id && [.kitchen, .dining, .living].contains(r.kind) && area(of: r) > size
            }
            guard bigger else { continue }
            setKind(.study, of: room.id)
            made.append("Study")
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

    // MARK: Showers the scanner can't see

    /// Where a shower goes in a bathroom: a square in one of its corners.
    public struct ShowerSpot: Sendable {
        public var centre: Point2
        public var turn: Double
        public var size: Double
    }

    /// RoomPlan has no shower. A bathroom or ensuite with neither a bath nor a shower gets a 900 × 900
    /// shower in its most likely corner: clear of the door's swing and of the toilet and vanity,
    /// as far from the door as it can be. Marked as put in by the app; nothing is asked. Returns how many.
    @discardableResult
    public mutating func addMissingShowers() -> Int {
        var added = 0
        for room in rooms where !room.isSection && !room.isVoid {
            let name = room.name.lowercased()
            let wet = room.kind == .bathroom || room.kind == .ensuite || name.contains("bath") || name.contains("ensuite")
            guard wet, !name.contains("powder"), room.kind != .wc else { continue }
            let poly = insidePolygon(of: room)
            guard poly.count >= 3, Geometry.area(poly) >= 2.0 else { continue }
            let inside = icons.filter { !$0.isShape && Geometry.contains(poly, $0.position) }
            if inside.contains(where: { $0.symbol == "shower.fill" || $0.symbol == "bathtub.fill" }) { continue }
            // A shower cubicle drawn as a little room of its own next door counts.
            let cubicle = walls(of: room).flatMap { rooms(besideWall: $0.id) }
                .contains { $0.id != room.id && $0.name.lowercased().contains("shower") }
            if cubicle { continue }
            var doors: [(centre: Point2, width: Double)] = []
            for o in openings where o.kind != .window {
                guard let c = center(of: o), Geometry.distance(from: c, toPolygon: polygon(of: room)) < 0.3 else { continue }
                doors.append((c, o.width))
            }
            guard let spot = Floor.showerSpot(in: poly, doors: doors, fittings: inside) else { continue }
            var icon = PlacedIcon(symbol: "shower.fill", position: spot.centre, rotation: spot.turn, width: spot.size, depth: spot.size)
            icon.guessed = true
            icons.append(icon)
            added += 1
        }
        return added
    }

    /// The best corner of a room's outline for a shower square, or nil when none fits.
    public static func showerSpot(in poly: [Point2], doors: [(centre: Point2, width: Double)], fittings: [PlacedIcon]) -> ShowerSpot? {
        for size in [0.9, 0.8] {
            var best: (spot: ShowerSpot, score: Double)?
            for i in poly.indices {
                let v = poly[i], prev = poly[(i + poly.count - 1) % poly.count], next = poly[(i + 1) % poly.count]
                guard v.distance(to: prev) >= size - 0.01, v.distance(to: next) >= size - 0.01 else { continue }
                let e1 = (prev - v).normalized, e2 = (next - v).normalized
                guard abs(e1.dot(e2)) < 0.3 else { continue }
                let square = [v, v + e1 * size, v + e1 * size + e2 * size, v + e2 * size]
                let centre = v + (e1 + e2) * (size / 2)
                let inset = square.map { $0 + ($0 == centre ? .zero : (centre - $0).normalized * 0.03) }
                guard Geometry.contains(poly, centre), inset.allSatisfy({ Geometry.contains(poly, $0) }) else { continue }
                func reach(_ p: Point2) -> Double { Geometry.contains(square, p) ? 0 : Geometry.distance(from: p, toPolygon: square) }
                // Never where a door swings: a door sweeps about its own width into the room.
                let doorGaps = doors.map { reach($0.centre) - $0.width - 0.05 }
                if doorGaps.contains(where: { $0 < 0 }) { continue }
                // Never over the toilet, the vanity or anything else in the room.
                let blocked = fittings.contains { f in
                    let ux = Point2(cos(f.rotation), sin(f.rotation)), uy = Point2(-sin(f.rotation), cos(f.rotation))
                    for sx in [-0.5, -0.25, 0, 0.25, 0.5] {
                        for sy in [-0.5, -0.25, 0, 0.25, 0.5] {
                            let p = f.position + ux * (sx * f.width) + uy * (sy * f.depth)
                            if Geometry.contains(square, p) { return true }
                        }
                    }
                    return false
                }
                if blocked { continue }
                let doorScore = min(3, doors.map { reach($0.centre) }.min() ?? 3)
                let fitScore = min(2, fittings.map { reach($0.position) }.min() ?? 2)
                let score = doorScore + 0.5 * fitScore
                if best == nil || score > best!.score {
                    best = (ShowerSpot(centre: centre, turn: atan2(e1.y, e1.x), size: size), score)
                }
            }
            if let best { return best.spot }
        }
        return nil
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
        done += nameEmptyRooms()
        done += nameStudies()
        done += nameEnsuitesAndRobes()
        let cubicles = fixShowerCubicles()
        if cubicles > 0 { done.append("Shower") }
        let showers = addMissingShowers()
        if showers > 0 { done.append(showers == 1 ? "Shower put in a bathroom (check)" : "Showers put in \(showers) bathrooms (check)") }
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
