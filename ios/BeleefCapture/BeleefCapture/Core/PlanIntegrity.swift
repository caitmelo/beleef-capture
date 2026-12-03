import Foundation

// Edge-case rules that keep a plan honest: the model is never left broken by an edit, areas follow
// the listing convention, rooms are numbered across the whole home, and every printed number is
// rounded in one place.

// MARK: - A plan that is never left broken

extension Floor {
    /// Problems found in the model. Empty when the floor is sound.
    public func integrityProblems() -> [String] {
        var out: [String] = []
        let ids = Set(vertices.map(\.id))
        if ids.count != vertices.count { out.append("two corners share an id") }
        if vertices.contains(where: { !$0.position.x.isFinite || !$0.position.y.isFinite }) { out.append("a corner has no position") }
        for w in walls {
            guard ids.contains(w.start), ids.contains(w.end) else { out.append("a wall has lost a corner"); continue }
            if w.start == w.end || length(of: w) < 0.001 { out.append("a wall has no length") }
            if !(w.thickness.isFinite && w.height.isFinite) { out.append("a wall has a bad size") }
        }
        let wallIDs = Set(walls.map(\.id))
        for o in openings {
            if !wallIDs.contains(o.wallID) { out.append("a door or window has lost its wall") }
            if !(o.offset.isFinite && o.width.isFinite) || o.width <= 0 { out.append("a door or window has a bad size") }
        }
        for r in rooms {
            let known = r.vertexIDs.filter { ids.contains($0) }
            if known.count != r.vertexIDs.count { out.append("a room has lost a corner") }
            if known.count < 3 { out.append("a room has fewer than three corners") }
        }
        if icons.contains(where: { !$0.position.x.isFinite || !$0.position.y.isFinite || !$0.width.isFinite || !$0.depth.isFinite || !$0.rotation.isFinite }) {
            out.append("an object has no position")
        }
        return out
    }

    /// Puts right anything `integrityProblems` would report, losing as little as possible.
    /// Returns how many things were removed or corrected. Safe to call after every edit.
    @discardableResult
    public mutating func repairIntegrity() -> Int {
        var fixed = 0
        // Corners: one per id, each with a real position.
        var seenIDs = Set<UUID>()
        let before = vertices.count
        vertices = vertices.filter { v in
            guard v.position.x.isFinite, v.position.y.isFinite else { return false }
            return seenIDs.insert(v.id).inserted
        }
        fixed += before - vertices.count
        let ids = Set(vertices.map(\.id))

        // Walls: both corners known, some length, sensible sizes.
        let wallsBefore = walls.count
        walls = walls.filter { w in
            guard ids.contains(w.start), ids.contains(w.end), w.start != w.end else { return false }
            return length(of: w) >= 0.001
        }
        fixed += wallsBefore - walls.count
        for i in walls.indices {
            if !walls[i].thickness.isFinite || walls[i].thickness <= 0 { walls[i].thickness = 0.11; fixed += 1 }
            if !walls[i].height.isFinite || walls[i].height <= 0 { walls[i].height = 2.7; fixed += 1 }
            if !(walls[i].labelOffset.x.isFinite && walls[i].labelOffset.y.isFinite) { walls[i].labelOffset = .zero; fixed += 1 }
        }

        // Doors and windows: on a wall that exists, inside its length, never wider than it.
        let wallIDs = Set(walls.map(\.id))
        let openingsBefore = openings.count
        openings = openings.filter { wallIDs.contains($0.wallID) && $0.offset.isFinite && $0.width.isFinite && $0.width > 0 }
        fixed += openingsBefore - openings.count
        for i in openings.indices {
            guard let w = wall(openings[i].wallID) else { continue }
            let len = length(of: w)
            let fitted = Floor.fitOpening(offset: openings[i].offset, width: openings[i].width, wallLength: len)
            if abs(fitted.offset - openings[i].offset) > 1e-9 || abs(fitted.width - openings[i].width) > 1e-9 {
                openings[i].offset = fitted.offset
                openings[i].width = fitted.width
                fixed += 1
            }
            if !openings[i].height.isFinite || openings[i].height <= 0 { openings[i].height = openings[i].kind.defaultHeight; fixed += 1 }
            if !openings[i].sill.isFinite || openings[i].sill < 0 { openings[i].sill = openings[i].kind.defaultSill; fixed += 1 }
        }

        // Rooms: only corners that exist, no corner twice in a row, at least a triangle.
        let roomsBefore = rooms.count
        for i in rooms.indices {
            var ring: [UUID] = []
            for id in rooms[i].vertexIDs where ids.contains(id) && ring.last != id { ring.append(id) }
            if ring.count > 1, ring.first == ring.last { ring.removeLast() }
            if ring != rooms[i].vertexIDs { rooms[i].vertexIDs = ring; fixed += 1 }
            if !(rooms[i].labelOffset.x.isFinite && rooms[i].labelOffset.y.isFinite) { rooms[i].labelOffset = .zero; fixed += 1 }
            if let t = rooms[i].typedSize, t.count != 2 || !t.allSatisfy({ $0.isFinite && $0 > 0 }) { rooms[i].typedSize = nil; fixed += 1 }
        }
        rooms = rooms.filter { $0.vertexIDs.count >= 3 }
        fixed += roomsBefore - rooms.count

        // Objects, labels and measurements with no position.
        let iconsBefore = icons.count
        icons = icons.filter { $0.position.x.isFinite && $0.position.y.isFinite && $0.rotation.isFinite }
        fixed += iconsBefore - icons.count
        for i in icons.indices {
            if !icons[i].width.isFinite || icons[i].width <= 0 { icons[i].width = 0.6; fixed += 1 }
            if !icons[i].depth.isFinite || icons[i].depth <= 0 { icons[i].depth = 0.6; fixed += 1 }
        }
        let labelsBefore = labels.count
        labels = labels.filter { $0.position.x.isFinite && $0.position.y.isFinite }
        fixed += labelsBefore - labels.count
        let dimsBefore = dimensions.count
        dimensions = dimensions.filter { $0.start.x.isFinite && $0.start.y.isFinite && $0.end.x.isFinite && $0.end.y.isFinite }
        fixed += dimsBefore - dimensions.count
        return fixed
    }

    /// A door or window fitted to its wall: never wider than the wall, never hanging off an end.
    public static func fitOpening(offset: Double, width: Double, wallLength: Double) -> (offset: Double, width: Double) {
        guard wallLength > 0.02 else { return (wallLength / 2, max(0.01, wallLength)) }
        let w = min(width, max(0.05, wallLength - 0.02))
        let lo = w / 2 + 0.01, hi = wallLength - w / 2 - 0.01
        let o = lo <= hi ? min(max(offset, lo), hi) : wallLength / 2
        return (o, w)
    }
}

extension Project {
    /// Everything wrong with the model, by floor. Empty when the home is sound.
    public func integrityProblems() -> [String] { floors.flatMap { $0.integrityProblems() } }

    @discardableResult
    public mutating func repairIntegrity() -> Int {
        var fixed = 0
        for i in floors.indices { fixed += floors[i].repairIntegrity() }
        return fixed
    }
}

// MARK: - Areas, the way listings count them

extension Project {
    /// The levels of one building, lowest first.
    private func levels(ofBuilding name: String?) -> [Floor] {
        floors.filter { $0.building == name }.sorted { $0.level < $1.level }
    }

    /// Floor area of stair rooms that are counted a second time: a stairwell is counted once, on the
    /// lowest level of its building that has it.
    public var repeatedStairArea: Double {
        var extra = 0.0
        let buildings = Set(floors.map(\.building))
        for b in buildings {
            var seenStairs = false
            for f in levels(ofBuilding: b) {
                let stairs = f.rooms.filter { $0.kind == .stairs && !$0.isVoid && !$0.isHiddenOnPlan }
                if seenStairs { extra += stairs.reduce(0) { $0 + f.area(of: $1) } }
                if !stairs.isEmpty { seenStairs = true }
            }
        }
        return extra
    }

    /// Internal size by the listing convention: indoor rooms only. Garage, carport, balcony,
    /// alfresco, deck, courtyards, voids and hidden sections are left out, and stairs count once.
    public var listingInternalArea: Double {
        return max(0, summedInternalArea - repeatedStairArea)
    }
}

// MARK: - Room numbers across the whole home

extension Project {
    /// Numbers automatically named rooms across every level of each building, so a home has one
    /// Bed 1, Bed 2, Bed 3… (biggest first) rather than a Bed 1 on each floor. Names the user typed
    /// are never touched. Commercial rooms keep their own numbering.
    public mutating func renumberRoomsAcrossLevels() {
        guard floors.count > 1 else { return }
        let buildings = Set(floors.map(\.building))
        for b in buildings {
            let floorIdx = floors.indices.filter { floors[$0].building == b }
            guard floorIdx.count > 1 else { continue }
            var counts: [RoomKind: Int] = [:]
            var entries: [(floor: Int, room: Int, area: Double, level: Int)] = []
            for fi in floorIdx {
                for ri in floors[fi].rooms.indices {
                    let r = floors[fi].rooms[ri]
                    guard r.commercialKind == nil, !r.isSection else { continue }
                    counts[r.kind, default: 0] += 1
                    guard r.name.isEmpty || PlanNames.isAutomatic(r.name) else { continue }
                    entries.append((fi, ri, floors[fi].area(of: r), floors[fi].level))
                }
            }
            // Bedrooms biggest first, as listings do; everything else lower level first, then biggest.
            entries.sort { x, y in
                let kx = floors[x.floor].rooms[x.room].kind, ky = floors[y.floor].rooms[y.room].kind
                if kx == .bedroom && ky == .bedroom { return x.area > y.area }
                if x.level != y.level { return x.level < y.level }
                return x.area > y.area
            }
            var seen: [RoomKind: Int] = [:]
            for e in entries {
                let kind = floors[e.floor].rooms[e.room].kind
                seen[kind, default: 0] += 1
                floors[e.floor].rooms[e.room].name = PlanNames.name(for: kind, index: seen[kind] ?? 1, of: counts[kind] ?? 1)
            }
        }
    }
}

// MARK: - One place for rounding and units

/// How every length and area on a plan is written. Sizes go to 0.1 m and areas to a whole m²;
/// with feet chosen, sizes go to the nearest inch and areas to a whole ft².
public enum PlanNumbers {
    public enum Units: String, Codable, Sendable { case metric, imperial }

    /// The units the plan being drawn uses. Set by whoever draws (the editor, the sheet).
    public static var units: Units = .metric

    public static let feetPerMetre = 3.280839895
    public static let squareFeetPerSquareMetre = 10.763910417

    /// A length to one decimal place of a metre, without a trailing ".0".
    public static func metres(_ v: Double) -> String {
        let s = String(format: "%.1f", (v * 10).rounded() / 10)
        return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
    }

    /// A length in feet and inches, to the nearest inch: 3.05 m is 10'0".
    public static func feetInches(_ metresValue: Double) -> String {
        let totalInches = Int((metresValue * feetPerMetre * 12).rounded())
        return "\(totalInches / 12)'\(totalInches % 12)\""
    }

    /// A whole-number area with its unit: "112 m²" or "1,206 ft²".
    public static func area(_ squareMetres: Double, units u: Units = PlanNumbers.units) -> String {
        switch u {
        case .metric: return "\(Int(squareMetres.rounded())) m²"
        case .imperial:
            let ft = Int((squareMetres * squareFeetPerSquareMetre).rounded())
            let f = NumberFormatter()
            f.numberStyle = .decimal
            f.groupingSeparator = ","
            f.usesGroupingSeparator = true
            return "\(f.string(from: NSNumber(value: ft)) ?? String(ft)) ft²"
        }
    }

    /// One wall's length as the editor writes it: "3.42 m", or 11'3" with feet chosen.
    public static func wallLength(_ metresValue: Double, units u: Units = PlanNumbers.units) -> String {
        switch u {
        case .metric: return String(format: "%.2f m", (metresValue * 100).rounded() / 100)
        case .imperial: return feetInches(metresValue)
        }
    }

    /// A room's two sizes in feet and inches: 12'6" x 10'0".
    public static func imperialSize(_ a: Double, _ b: Double) -> String { "\(feetInches(a)) x \(feetInches(b))" }

    /// A file name made from an address: no characters a file system or a mail attachment refuses,
    /// no control characters, no leading dots, never empty, never over 80 characters.
    public static func fileName(from text: String, fallback: String = "Floor plan") -> String {
        let banned = CharacterSet(charactersIn: "/\\:?%*|\"<>#&{}$!'`@+=^~;").union(.controlCharacters).union(.newlines)
        var parts = text.components(separatedBy: banned).joined(separator: " ")
        while parts.contains("  ") { parts = parts.replacingOccurrences(of: "  ", with: " ") }
        parts = parts.trimmingCharacters(in: CharacterSet(charactersIn: " .-_"))
        if parts.count > 80 { parts = String(parts.prefix(80)).trimmingCharacters(in: .whitespaces) }
        return parts.isEmpty ? fallback : parts
    }

    /// A scale bar length that reads well: 1, 2, 5, 10, 20 or 50 m, the longest that fits.
    public static func scaleBarMetres(pointsPerMetre: Double, maxPoints: Double = 160) -> Double {
        let steps = [1.0, 2.0, 5.0, 10.0, 20.0, 50.0]
        return steps.last { $0 * pointsPerMetre <= maxPoints } ?? (pointsPerMetre * 0.5 <= maxPoints ? 0.5 : 1)
    }
}

extension Project {
    public var planUnits: PlanNumbers.Units {
        get { units == "imperial" ? .imperial : .metric }
        set { units = newValue == .imperial ? "imperial" : nil }
    }
}

// MARK: - Many levels: more pages, not smaller plans

public enum SheetPaging {
    /// Points per metre when these floors are drawn side by side in a block `rectW` × `rectH` points.
    /// Mirrors the sheet's own layout: a gap between floors and a caption under each.
    public static func scale(sizes: [(w: Double, h: Double)], rectW: Double, rectH: Double) -> Double {
        guard !sizes.isEmpty else { return 0 }
        let gap = 50.0, caption = 34.0
        let totalW = sizes.reduce(0.0) { $0 + $1.w } + Double(sizes.count)
        let maxH = sizes.map(\.h).max() ?? 1
        return min((rectW - gap * Double(sizes.count - 1)) / max(0.1, totalW), (rectH - caption) / (maxH + 0.6))
    }

    /// Which floors go on which page. Everything stays on one page while the drawing is readable;
    /// below `minScale` points per metre the floors flow onto more pages, a building at a time and
    /// lowest level first, rather than shrinking. A single floor is never split.
    public static func pages(sizes: [(w: Double, h: Double)], buildings: [String?], rectW: Double, rectH: Double,
                             minScale: Double = 14) -> [[Int]] {
        let all = Array(sizes.indices)
        guard sizes.count > 1, sizes.count == buildings.count else { return [all] }
        if scale(sizes: sizes, rectW: rectW, rectH: rectH) >= minScale { return [all] }
        var pages: [[Int]] = []
        var current: [Int] = []
        for i in all {
            let sameBuilding = current.last.map { buildings[$0] == buildings[i] } ?? true
            let fits = scale(sizes: (current + [i]).map { sizes[$0] }, rectW: rectW, rectH: rectH) >= minScale
            if !current.isEmpty, !(sameBuilding && fits) {
                pages.append(current)
                current = []
            }
            current.append(i)
        }
        if !current.isEmpty { pages.append(current) }
        return pages
    }
}
