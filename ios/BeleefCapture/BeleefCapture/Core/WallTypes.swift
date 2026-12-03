import Foundation

/// What a straight wall is: a plain wall, fixed glass, a sliding door, or just an opening.
public enum WallType: String, CaseIterable, Sendable {
    case solid, glass, sliding, opening

    public var title: String {
        switch self {
        case .solid: return "Solid wall"
        case .glass: return "Fixed glass"
        case .sliding: return "Sliding door"
        case .opening: return "Opening"
        }
    }
}

extension Floor {
    /// The type the wall reads as now. An opening or slider on it wins over the wall's own material,
    /// because that is what is drawn.
    public func wallType(of ids: [UUID]) -> WallType {
        let ops = openings.filter { ids.contains($0.wallID) }
        if ops.contains(where: { $0.kind == .opening }) { return .opening }
        if ops.contains(where: { $0.drawnKind == .slidingDoor }) { return .sliding }
        if ids.contains(where: { wall($0)?.isGlass == true }) { return .glass }
        return .solid
    }

    /// Makes these walls one type. Hinged doors stay; anything that would be drawn instead of the
    /// chosen type (a slider on a solid wall, windows in a glass wall) goes.
    public mutating func setWallType(_ type: WallType, walls ids: [UUID]) {
        guard !ids.isEmpty else { return }
        let hinged: (Opening) -> Bool = { op in op.drawnKind == .door || op.drawnKind == .doubleDoor }
        for id in ids {
            if let i = walls.firstIndex(where: { $0.id == id }) { walls[i].isGlass = (type == .glass) }
        }
        switch type {
        case .solid:
            openings.removeAll { ids.contains($0.wallID) && ($0.kind == .opening || $0.drawnKind == .slidingDoor) }
        case .glass:
            openings.removeAll { ids.contains($0.wallID) && !hinged($0) }
        case .sliding:
            openings.removeAll { ids.contains($0.wallID) && !hinged($0) }
            // One slider on the longest piece, nearly end to end.
            var best: (id: UUID, length: Double)?
            for id in ids {
                guard let w = wall(id), case let (p, q)? = ends(of: w) else { continue }
                let length = p.distance(to: q)
                if length > (best?.length ?? 0) { best = (id, length) }
            }
            if let best, best.length >= 0.9 {
                openings.append(Opening(wallID: best.id, kind: .slidingDoor, offset: best.length / 2,
                                        width: max(0.8, best.length - 0.2)))
            }
        case .opening:
            openings.removeAll { ids.contains($0.wallID) }
            for id in ids {
                guard let w = wall(id), case let (p, q)? = ends(of: w) else { continue }
                let length = p.distance(to: q)
                openings.append(Opening(wallID: id, kind: .opening, offset: length / 2, width: length))
            }
        }
    }
}
