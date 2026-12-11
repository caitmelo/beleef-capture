import Foundation

// Apartments and units. The plan is the unit: walking out of its front door into the building's common
// corridor or lift lobby must not put the corridor on the plan (it is not part of the lot). The corridor is left
// out the way the yard is kept apart from the house: before the plan is checked against the scan, so nothing
// puts it back. The balcony is counted on its own line in the areas (AreaBreakdown), as strata plans show it.

public enum ApartmentRules {
    /// A common corridor: long and narrow.
    public static let corridorLength = 5.0
    public static let corridorWidth = 2.6

    /// Whether a space beyond the unit's front door is the building's corridor: long and narrow, reached from
    /// the unit through one door only, and either very long (8 m+) or with other doors in it leading to rooms
    /// that are not scanned (the neighbours' doors, the lift, the fire stairs).
    public static func isCommonCorridor(length: Double, width: Double, doorsFromUnit: Int, otherDoors: Int) -> Bool {
        guard length >= corridorLength, width <= corridorWidth, length >= width * 2.5, doorsFromUnit == 1 else { return false }
        return length >= 8 || otherDoors >= 1
    }
}

extension Floor {
    /// Leaves the building's common corridor out of an apartment's plan (ApartmentRules). The unit's own front
    /// wall and front door stay. Returns a note for each corridor left out.
    @discardableResult
    public mutating func leaveOutCommonCorridor() -> [String] {
        var notes: [String] = []
        let real = rooms.filter { !$0.isSection && !$0.isVoid }
        // The unit is the biggest connected group of rooms; the corridor is never the biggest room.
        guard real.count >= 2 else { return [] }
        let biggest = real.max { area(of: $0) < area(of: $1) }
        for room in real where room.id != biggest?.id && [.hallway, .entry, .other].contains(room.kind) {
            guard room.name.isEmpty || PlanNames.isAutomatic(room.name),
                  let e = Geometry.orientedExtents(polygon(of: room)) else { continue }
            let mine = walls(of: room).filter { !$0.isDivider }
            var fromUnit = 0, other = 0, sharedWalls = Set<UUID>()
            for w in mine {
                let beside = rooms(besideWall: w.id).filter { !$0.isSection && $0.id != room.id }
                let doors = openings.filter { $0.wallID == w.id && $0.kind != .window && $0.kind != .opening }
                if beside.isEmpty {
                    other += doors.count
                } else {
                    sharedWalls.insert(w.id)
                    fromUnit += doors.count
                    // An open way through to the unit: it is the unit's own hall.
                    if openings.contains(where: { $0.wallID == w.id && $0.kind == .opening }) { fromUnit += 2 }
                }
            }
            // A divider into another room: one space with it, the unit's own.
            if walls(of: room).contains(where: \.isDivider) { continue }
            guard ApartmentRules.isCommonCorridor(length: e.length, width: e.width, doorsFromUnit: fromUnit, otherDoors: other) else { continue }
            let keep = sharedWalls
            let gone = Set(mine.map(\.id)).subtracting(keep)
            walls.removeAll { gone.contains($0.id) }
            openings.removeAll { gone.contains($0.wallID) }
            let poly = polygon(of: room)
            icons.removeAll { Geometry.contains(poly, $0.position) }
            labels.removeAll { Geometry.contains(poly, $0.position) }
            rooms.removeAll { $0.id == room.id }
            pruneVertices()
            notes.append(String(format: "Common corridor (%@): a %.1f × %.1f m corridor outside the unit's front door left off the plan",
                                name, e.length, e.width))
        }
        return notes
    }
}
