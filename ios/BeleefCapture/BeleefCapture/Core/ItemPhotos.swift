import Foundation

// Photos for every row, as the reference report has them: about 17 to 40 an area, each on a row
// ("Image 3: Walls"), sharp and not near-repeats of each other. The AI says which stills show each
// item; rows it didn't place get a still by what it shows (a still aimed at the ceiling is the
// Ceiling's, one of the floor the Floor's); the rest of the area's good stills, spread through the
// time spent in it, go to the row they show until the area has its share. Then the numbering and
// labels the PDF prints, and how hard photos are compressed so a full report can still be emailed.
// Pure Foundation, tested with `swift test`.

/// How many photos an area and a row get.
public enum ItemPhotoQuota {
    /// At least this many photos an area when the footage has them (the reference's smallest area has 17).
    public static let minPerArea = 17
    /// The aim, as near the reference's average as the footage allows.
    public static let target = 30
    /// Never more than this in an area.
    public static let maxPerArea = 40

    /// Photos the AI's own picks for a row may give it: walls and cupboards have the most to show.
    public static func want(forKey key: String) -> Int {
        switch key {
        case "walls", "cupboards": return 8
        case "floor", "robes", "benchtops", "shower", "windows": return 4
        default: return 3
        }
    }

    /// The row a still belongs to by what it shows: the AI's view label first, then where the camera pointed.
    public static func itemKey(view: String?, aim: String?) -> String? {
        switch view.map({ PhotoView(label: $0) }) {
        case .ceiling?: return "ceiling"
        case .floor?: return "floor"
        case .wall?, .wide?: return "walls"
        default: break
        }
        switch aim ?? "" {
        case "ceiling": return "ceiling"
        case "floor": return "floor"
        case "walls": return "walls"
        default: return nil
        }
    }
}

/// One row asking for photos: its id, its key ("walls"), the stills the AI said show it, and how
/// many photos it has already.
public struct ItemPhotoRequest: Sendable {
    public var id: UUID
    public var key: String
    public var asked: [Int]
    public var have: Int

    public init(id: UUID, key: String, asked: [Int] = [], have: Int = 0) {
        self.id = id
        self.key = key
        self.asked = asked
        self.have = have
    }
}

extension PhotoPlanner {
    /// Sharp enough and of this area for a row's photo. A still of the ceiling, a wall or the floor is
    /// right for those rows, so only blurred, tilted and dark ones are left out; the AI's label may
    /// only veto a still it says is of another kind of area.
    public func usableForItem(_ f: PhotoCandidate, room: String) -> Bool {
        guard f.room == room else { return false }
        var g = f
        if let v = f.photoView, [.ceiling, .wall, .floor, .unknown].contains(v) { g.view = nil }
        guard isGood(g) else { return false }
        return PhotoPlacement.agrees(label: f.label, view: nil, with: room, placed: true)
    }

    /// New photos for each row of one area: row id → still indexes. `aims` is where the camera
    /// pointed for each still ("floor", "walls", "ceiling"); `existing` the area's photos already on
    /// the report. Each still is used once and no two are near-repeats.
    public mutating func planItemPhotos(room: String, items: [ItemPhotoRequest], aims: [Int: String] = [:], existing: Int = 0,
                                        target: Int = ItemPhotoQuota.target, cap: Int = ItemPhotoQuota.maxPerArea) -> [UUID: [Int]] {
        var out: [UUID: [Int]] = [:]
        guard !items.isEmpty else { return out }
        let pool = frames.filter { usableForItem($0, room: room) }
        guard !pool.isEmpty else { return out }
        var total = existing
        func count(_ item: ItemPhotoRequest) -> Int { item.have + (out[item.id]?.count ?? 0) }
        func room2x(_ item: ItemPhotoRequest) -> Bool { count(item) < 2 * ItemPhotoQuota.want(forKey: item.key) }
        func take(_ f: PhotoCandidate, for item: ItemPhotoRequest) -> Bool {
            guard total < cap, !isDuplicate(f) else { return false }
            claim(f.index)
            out[item.id, default: []].append(f.index)
            total += 1
            return true
        }
        // 1. The stills the AI said show each row, best first, up to the row's share.
        for item in items {
            for index in item.asked where count(item) < ItemPhotoQuota.want(forKey: item.key) {
                guard let asked = frames.first(where: { $0.index == index }) else { continue }
                // That still, or the nearest good one a moment either side.
                let near = pool.filter { abs($0.time - asked.time) <= 0.7 && !isDuplicate($0) }
                if let best = near.min(by: { abs($0.time - asked.time) < abs($1.time - asked.time) }) { _ = take(best, for: item) }
            }
        }
        // 2. Every row still without a photo: a still that shows its kind of thing, or failing that
        //    any good wide still of the area.
        for item in items where count(item) == 0 {
            let fitting = pool.filter { !isDuplicate($0) && ItemPhotoQuota.itemKey(view: $0.view, aim: aims[$0.index]) == item.key }
            let fallback = pool.filter { !isDuplicate($0) && ($0.photoView == nil || $0.photoView == .wide || $0.photoView == .detail) }
            if let f = fitting.first ?? fallback.first { _ = take(f, for: item) }
        }
        // 3. Up to the area's share: the stills furthest in time from those already used, each to the
        //    row it shows (walls when it shows the room), never past twice a row's share.
        while total < target {
            let left = pool.filter { !isDuplicate($0) }
            let mine = used.filter { $0.room == room }.map(\.time)
            guard let next = left.max(by: { a, b in
                (mine.map { abs($0 - a.time) }.min() ?? .infinity) < (mine.map { abs($0 - b.time) }.min() ?? .infinity)
            }) else { break }
            let key = ItemPhotoQuota.itemKey(view: next.view, aim: aims[next.index]) ?? "walls"
            let byTime = items.filter(room2x).min { a, b in
                // A close-up goes to the row whose own stills are nearest in time.
                let ta = a.asked.compactMap { i in frames.first { $0.index == i }?.time }.map { abs($0 - next.time) }.min() ?? .infinity
                let tb = b.asked.compactMap { i in frames.first { $0.index == i }?.time }.map { abs($0 - next.time) }.min() ?? .infinity
                return ta < tb
            }
            let detail = next.photoView == .detail ? byTime : nil
            guard let item = detail ?? items.first(where: { $0.key == key && room2x($0) }) ?? items.first(where: { $0.key == "walls" && room2x($0) })
                    ?? items.filter(room2x).min(by: { count($0) < count($1) }) else {
                claim(next.index)
                continue
            }
            if !take(next, for: item) { break }
        }
        return out
    }
}

// MARK: - Numbering and labels

/// One photo as the report prints it: "Image 3: Walls", under its area, with when it was taken.
public struct AreaImage: Equatable, Sendable {
    public var area: String
    /// Numbered from 1 within the area, as the reference does.
    public var number: Int
    /// The row's printed name, or "" for a photo marked during filming that is on no row.
    public var item: String
    public var itemID: UUID?
    public var photo: ReportPhoto

    /// "Image 3: Walls", or "Image 7: Marked during the walk-through".
    public var label: String { "Image \(number): " + (item.isEmpty ? "Marked during the walk-through" : item) }
}

extension ConditionReport {
    /// Every photo of the inspection being recorded, area by area, numbered within the area: each
    /// row's photos in the order of the rows, then the area's photos on no row.
    public var areaImages: [AreaImage] {
        var out: [AreaImage] = []
        for room in rooms where !isNotApplicable(room) {
            var n = 0
            for item in room.items {
                for p in item.photos {
                    n += 1
                    out.append(AreaImage(area: room.name, number: n, item: item.name, itemID: item.id, photo: p))
                }
            }
            for p in room.loosePhotos {
                n += 1
                out.append(AreaImage(area: room.name, number: n, item: "", itemID: nil, photo: p))
            }
        }
        return out
    }

    /// "Refer to image: 3 4", or "" when there are none.
    public static func referText(_ numbers: [Int]) -> String {
        let list = Array(Set(numbers)).sorted()
        return list.isEmpty ? "" : "Refer to image: " + list.map(String.init).joined(separator: " ")
    }
}

/// How photos are put in the PDF so a full report stays small enough to email (under 25 MB).
public enum PhotoCompression {
    /// The whole report's photos should fit in about this many bytes.
    public static let budget = 22_000_000
    /// Longest side and JPEG quality for `count` photos: 1280 px at 0.6 up to about 150 photos,
    /// smaller past that (never under 800 px).
    public static func settings(photoCount count: Int) -> (side: Double, quality: Double) {
        guard count > 150 else { return (1280, 0.6) }
        let side = max(800, min(1280, (1280 * (150 / Double(count)).squareRoot()).rounded()))
        return (side, 0.55)
    }

    /// About how many bytes one photo takes at these settings (a 16:9 picture, about 0.1 bytes a pixel at q 0.6).
    public static func bytesPerPhoto(side: Double, quality: Double) -> Double {
        let pixels = side * side * 9 / 16
        return pixels * (0.04 + 0.1 * quality)
    }

    /// The report's likely size in bytes: the photos, and about 60 KB a page for everything else.
    public static func estimatedBytes(photoCount count: Int, pages: Int) -> Double {
        let s = settings(photoCount: count)
        return Double(count) * bytesPerPhoto(side: s.side, quality: s.quality) + Double(pages) * 60_000
    }

    /// "About 18 MB".
    public static func sizeText(_ bytes: Double) -> String {
        bytes >= 1_000_000 ? String(format: "about %.0f MB", bytes / 1_000_000) : String(format: "about %.0f KB", bytes / 1000)
    }
}
