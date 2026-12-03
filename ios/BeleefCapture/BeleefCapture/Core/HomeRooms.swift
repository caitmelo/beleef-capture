import Foundation

/// Rooms a larger home has beyond the everyday ones: a sauna, a sun room, a cellar. Each borrows an
/// existing kind for its colour and for the rules that already exist (wet areas, outdoor areas,
/// what counts in the internal size), and keeps its own name on the plan.
public enum HomeRooms {
    public struct Extra: Identifiable, Hashable, Sendable {
        public var id: String { name }
        public var name: String
        public var kind: RoomKind
    }

    /// Most used first; shown after the everyday chips in the same row.
    public static let extras: [Extra] = [
        Extra(name: "Powder Room", kind: .wc),
        Extra(name: "Butler's Pantry", kind: .kitchen),
        Extra(name: "Mud Room", kind: .laundry),
        Extra(name: "Rumpus", kind: .family),
        Extra(name: "Theatre", kind: .family),
        Extra(name: "Gym", kind: .family),
        Extra(name: "Sun Room", kind: .family),
        Extra(name: "Games", kind: .family),
        Extra(name: "Library", kind: .study),
        Extra(name: "Studio", kind: .study),
        Extra(name: "Bar", kind: .family),
        Extra(name: "Cellar", kind: .family),
        Extra(name: "Wine Room", kind: .family),
        Extra(name: "Sauna", kind: .bathroom),
        Extra(name: "Steam Room", kind: .bathroom),
        Extra(name: "Spa", kind: .bathroom),
        Extra(name: "Conservatory", kind: .family),
        Extra(name: "Atrium", kind: .family),
        Extra(name: "Courtyard", kind: .patio),
        Extra(name: "Pool House", kind: .family),
        Extra(name: "Cabana", kind: .alfresco),
    ]

    /// Other ways people write the same rooms.
    static let aliases: [String: String] = [
        "sunroom": "Sun Room", "sun room": "Sun Room", "powder": "Powder Room", "powder room": "Powder Room",
        "butlers pantry": "Butler's Pantry", "butler's pantry": "Butler's Pantry", "butlers": "Butler's Pantry", "bp": "Butler's Pantry",
        "mudroom": "Mud Room", "mud room": "Mud Room", "theater": "Theatre", "home theatre": "Theatre", "cinema": "Theatre",
        "media room": "Theatre", "home gym": "Gym", "games room": "Games", "game room": "Games", "billiards": "Games",
        "wine cellar": "Cellar", "wine room": "Wine Room", "steam": "Steam Room", "steam room": "Steam Room",
        "pool house": "Pool House", "poolhouse": "Pool House", "rumpus room": "Rumpus",
    ]

    /// The room a typed name means ("sunroom 2" → Sun Room), if it is one of these.
    public static func extra(forName name: String) -> Extra? {
        let n = name.lowercased().trimmingCharacters(in: CharacterSet.decimalDigits.union(.whitespaces))
        if let hit = extras.first(where: { $0.name.lowercased() == n }) { return hit }
        if let title = aliases[n] { return extras.first { $0.name == title } }
        return nil
    }
}

extension Floor {
    /// Names a room as one of the larger-home rooms and gives it the kind it borrows. A second
    /// sauna becomes "Sauna 2".
    public mutating func setHomeRoom(_ id: UUID, _ extra: HomeRooms.Extra) {
        guard let i = rooms.firstIndex(where: { $0.id == id }) else { return }
        let taken = Set(rooms.filter { $0.id != id }.map { $0.name.lowercased() })
        var name = extra.name
        var n = 2
        while taken.contains(name.lowercased()) {
            name = "\(extra.name) \(n)"
            n += 1
        }
        rooms[i].kind = extra.kind
        rooms[i].name = name
        rooms[i].showSize = extra.kind.showsSizeByDefault || extra.kind == .wc
        renumberRooms()
    }
}
