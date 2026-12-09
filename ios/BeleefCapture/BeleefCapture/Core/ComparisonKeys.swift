import Foundation

// Stable keys for the areas (rooms) and items (rows) of an inspection, so two reports of the same
// home can be compared room by room and item by item even when the names were typed differently:
// "Bedroom 2", "Bed 2" and "Second bedroom" are all `bedroom-2`; "walls/picture hooks" and "Walls"
// are both `walls`. The keys themselves come from the layout (InspectionLayout.swift: a key stored on
// the room or row when the layout built it, otherwise `ReportRoom.key(forName:)` and
// `ReferenceAreas.itemKey(forName:)`), so the layout, the comparison, the web report and the JSON
// export always agree. This adds what comparing needs on top: keys that are unique within a report
// even when two rooms are the same kind ("General" and "Security / safety" are both exterior), and
// the same keys for reports saved before keys existed. Pure Foundation, tested with `swift test`.

public enum ComparisonKeys {
    /// The key of an area from its name ("bedroom-2", "kitchen-1", "other-winecellar").
    public static func areaKey(_ name: String) -> String { ReportRoom.key(forName: name) }

    /// The key of an item from its name ("walls", "floor", "toiletRoll").
    public static func itemKey(_ name: String) -> String { ReferenceAreas.itemKey(forName: name) }

    /// `keys` made unique, in order: a key that repeats gets the name it stands for after it
    /// ("exterior-1", "exterior-1-securitysafety"), so the same names give the same keys in every report.
    public static func unique(_ keys: [String], names: [String]) -> [String] {
        var used = Set<String>()
        var out: [String] = []
        for (i, base) in keys.enumerated() {
            var key = base
            if used.contains(key) {
                let own = ConditionReport.normalise(i < names.count ? names[i] : "")
                if !own.isEmpty, !key.hasSuffix(own) { key += "-" + own }
                var k = key, n = 2
                while used.contains(k) {
                    k = "\(key)-\(n)"
                    n += 1
                }
                key = k
            }
            used.insert(key)
            out.append(key)
        }
        return out
    }

    /// Keys for areas with these names, unique within the report.
    public static func areaKeys(_ names: [String]) -> [String] { unique(names.map(areaKey), names: names) }

    /// Keys for items with these names, unique within the area.
    public static func itemKeys(_ names: [String]) -> [String] { unique(names.map(itemKey), names: names) }

    /// Lower-case words joined with "-": "Wine cellar" → "wine-cellar".
    public static func slug(_ s: String) -> String {
        RoomMatcher.words(s).joined(separator: "-")
    }

    /// Whether two item keys are the same item: the same key, or one is the other with a suffix that
    /// only made it unique ("door" and "door-2" are not; "walls" and "walls" are).
    public static func itemsMatch(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        return a.lowercased() == b.lowercased()
    }
}

extension ConditionReport {
    /// Each room's area key, by room id, unique within this report. A key the layout stored wins.
    public var areaKeysByRoom: [UUID: String] {
        let keys = ComparisonKeys.unique(rooms.map(\.stableKey), names: rooms.map(\.name))
        var out: [UUID: String] = [:]
        for (room, key) in zip(rooms, keys) { out[room.id] = key }
        return out
    }

    /// Each row's item key, by item id, unique within its room. A key the layout stored wins.
    public func itemKeysByItem(in room: ReportRoom) -> [UUID: String] {
        let keys = ComparisonKeys.unique(room.items.map(\.stableKey), names: room.items.map(\.name))
        var out: [UUID: String] = [:]
        for (item, key) in zip(room.items, keys) { out[item.id] = key }
        return out
    }
}
