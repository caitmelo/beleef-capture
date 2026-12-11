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
    /// The aim, as near the reference's average (about 35 an area) as the footage allows.
    public static let target = 48
    /// Never more than this in an area (close-ups of every item included). Inspectors want more
    /// photos rather than fewer; near-repeats and blurred ones are still left out.
    public static let maxPerArea = 90

    /// Photos the AI's own picks for a row may give it: three to six an item, walls up to ten.
    public static func want(forKey key: String) -> Int {
        switch key {
        case "walls": return 10
        case "cupboards", "robes": return 6
        case "floor", "benchtops", "shower", "windows": return 5
        default: return 4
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
    /// The row's name, for checking the AI's boxes of it.
    public var name: String
    /// Where the AI boxed the item in the stills it picked.
    public var boxes: [FrameBox]

    public init(id: UUID, key: String, asked: [Int] = [], have: Int = 0, name: String = "", boxes: [FrameBox] = []) {
        self.id = id
        self.key = key
        self.asked = asked
        self.have = have
        self.name = name
        self.boxes = boxes
    }

    /// Walls, floors and ceilings: rows a still shows by where the camera pointed.
    public var isSurface: Bool { ["walls", "floor", "ceiling"].contains(key) }
}

extension PhotoPlanner {
    /// Sharp enough and of this area for a row's photo. A still of the ceiling, a wall or the floor is
    /// right for those rows, so only blurred, tilted and dark ones are left out; the AI's label may
    /// only veto a still it says is of another kind of area.
    public func usableForItem(_ f: PhotoCandidate, room: String) -> Bool {
        guard belongs(f, room) else { return false }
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
        func room2x(_ item: ItemPhotoRequest) -> Bool { count(item) < ItemPhotoQuota.most(forKey: item.key) }
        func take(_ f: PhotoCandidate, for item: ItemPhotoRequest) -> Bool {
            guard total < cap, !isDuplicate(f) else { return false }
            claim(f.index)
            out[item.id, default: []].append(f.index)
            total += 1
            return true
        }
        // A row's picks, best still first when the AI boxed the item; otherwise in the AI's order.
        // A still where the AI boxed the item comes before one it only listed, and one with people's
        // faces in it after every other still of the item.
        func ranked(_ item: ItemPhotoRequest) -> [Int] {
            func score(_ i: Int) -> Double {
                guard let f = frames.first(where: { $0.index == i }) else { return -2 }
                let box = item.boxes.first { $0.frame == i }?.box
                var s = item.boxes.isEmpty ? 0 : FrameScore.score(box: box, sharpness: sharpnessRatio(f), roll: f.roll)
                if box != nil { s += 1 }
                if f.quality?.hasFaces == true { s -= 3 }
                return s
            }
            let order = Dictionary(item.asked.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
            return item.asked.sorted { a, b in
                let sa = score(a), sb = score(b)
                return sa != sb ? sa > sb : (order[a] ?? 0) < (order[b] ?? 0)
            }
        }
        // 1. The stills the AI said show each row, up to the row's share: the best first (sharp, level,
        //    the item filling the picture), never one whose box is somewhere the item can't be.
        //    Sharp stills first: a blurred one is printed only when the row has nothing sharper, and a
        //    sharp still a moment either side (the camera barely moved) takes its place when there is one.
        func sharp(_ i: Int) -> Bool { frames.first { $0.index == i }.map { isSharpEnough($0) } ?? true }
        for item in items {
            let order = ranked(item)
            for index in order.filter(sharp) + order.filter({ !sharp($0) }) where count(item) < ItemPhotoQuota.want(forKey: item.key) {
                guard let asked = frames.first(where: { $0.index == index }) else { continue }
                let verdict: LabelVerdict = item.boxes.isEmpty ? .unsure : self.verdict(item: item.name, frame: index, boxes: item.boxes)
                if verdict == .rejected { continue }
                if !isSharpEnough(asked) {
                    if let better = sharperNear(asked, room: room) {
                        if take(better, for: item) { labelVerdicts[better.index] = .unsure }
                        continue
                    }
                    if count(item) > 0 { continue }
                }
                // That still, or the nearest good one a moment either side (whose box wasn't checked).
                let near = pool.filter { abs($0.time - asked.time) <= 0.7 && !isDuplicate($0) }
                guard let best = near.min(by: { abs($0.time - asked.time) < abs($1.time - asked.time) }) else { continue }
                if take(best, for: item) { labelVerdicts[best.index] = best.index == index ? verdict : .unsure }
            }
        }
        // 1b. A row the AI saw but that has no photo yet (its still went to another row first) shares
        //     that still: every row that was seen has a photo. A still with its box somewhere the item
        //     can't be is never used.
        for item in items where count(item) == 0 {
            for index in ranked(item) {
                guard total < cap, let f = frames.first(where: { $0.index == index }), usableForItem(f, room: room) else { continue }
                let verdict: LabelVerdict = item.boxes.isEmpty ? .unsure : self.verdict(item: item.name, frame: index, boxes: item.boxes)
                if verdict == .rejected { continue }
                out[item.id, default: []].append(index)
                total += 1
                // The still keeps the better of its verdicts (it is one picture on two rows).
                if labelVerdicts[index] != .verified { labelVerdicts[index] = verdict }
                break
            }
        }
        // 2. Walls, floor and ceiling without a photo: a still that shows that surface (by where the
        //    camera pointed); walls take any good wide view. Other rows get a photo only from the AI's
        //    own picks: better none than the oven's name on a picture of the fridge.
        for item in items where count(item) == 0 && item.isSurface {
            func sharpFirst(_ list: [PhotoCandidate]) -> [PhotoCandidate] { list.filter { isSharpEnough($0) } + list.filter { !isSharpEnough($0) } }
            let fitting = sharpFirst(pool.filter { !isDuplicate($0) && $0.quality?.hasFaces != true && ItemPhotoQuota.itemKey(view: $0.view, aim: aims[$0.index]) == item.key })
            let wide = item.key == "walls" ? sharpFirst(pool.filter { !isDuplicate($0) && $0.quality?.hasFaces != true && ($0.photoView == nil || $0.photoView == .wide) }) : []
            // A wide view only shows the walls in passing (a sofa, a plant): its name is checked by hand.
            if let f = fitting.first { if take(f, for: item) { labelVerdicts[f.index] = .verified } } else if let f = wide.first, take(f, for: item) { labelVerdicts[f.index] = .unsure }
        }
        // 3. Up to the area's share: the stills furthest in time from those already used, each to the
        //    surface it shows (walls when it shows the room), never past twice a row's share. A close-up
        //    goes to the row whose own picks are a moment away, unchecked; otherwise it is left out.
        while total < target {
            // Extra views never have people in them, and are never blurred.
            let left = pool.filter { !isDuplicate($0) && $0.quality?.hasFaces != true && isSharpEnough($0) }
            let mine = used.filter { $0.room == room }.map(\.time)
            guard let next = left.max(by: { a, b in
                (mine.map { abs($0 - a.time) }.min() ?? .infinity) < (mine.map { abs($0 - b.time) }.min() ?? .infinity)
            }) else { break }
            func gap(_ item: ItemPhotoRequest) -> Double {
                item.asked.compactMap { i in frames.first { $0.index == i }?.time }.map { abs($0 - next.time) }.min() ?? .infinity
            }
            if next.photoView == .detail {
                if let item = items.filter({ room2x($0) && gap($0) <= 1.5 }).min(by: { gap($0) < gap($1) }) {
                    if !take(next, for: item) { break }
                    labelVerdicts[next.index] = .unsure
                } else {
                    claim(next.index)
                }
                continue
            }
            let shown = ItemPhotoQuota.itemKey(view: next.view, aim: aims[next.index])
            let key = shown ?? "walls"
            // An overview of a part of the area the row has no photo of yet: each wall is shown.
            func overview(_ item: ItemPhotoRequest) -> Bool {
                guard item.isSurface, count(item) < ItemPhotoQuota.overviewMost(forKey: item.key) else { return false }
                let times = (out[item.id] ?? []).compactMap { i in frames.first { $0.index == i }?.time }
                return times.allSatisfy { abs($0 - next.time) >= ItemPhotoQuota.overviewGap }
            }
            guard let item = items.first(where: { $0.key == key && room2x($0) }) ?? items.first(where: { $0.key == "walls" && room2x($0) })
                    ?? items.first(where: { $0.key == key && overview($0) }) else {
                claim(next.index)
                continue
            }
            if !take(next, for: item) { break }
            // Named only when the still was aimed at that surface; a general view of the room is checked by hand.
            labelVerdicts[next.index] = shown == item.key ? .verified : .unsure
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

    /// The row's name may be printed with the photo: it was checked against the picture or kept.
    public var verified: Bool { photo.labelShown }

    /// "Image 3: Walls", or "Image 7: Marked during the walk-through". A photo whose row name wasn't
    /// checked is printed as "Image 3" alone.
    public var label: String {
        if !item.isEmpty && !verified { return "Image \(number)" }
        return "Image \(number): " + (item.isEmpty ? "Marked during the walk-through" : item)
    }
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
    /// Never printed smaller than this on the long side.
    public static let smallestSide = 520.0

    /// Longest side and JPEG quality for `count` photos: 1200 px at 0.6 while the whole report fits
    /// the budget that way (a photo is printed a quarter of a page), then quality 0.5 and a smaller
    /// side until it does: about 760 px for 400 photos, so a reference-sized report stays under 25 MB.
    public static func settings(photoCount count: Int) -> (side: Double, quality: Double) {
        if Double(count) * bytesPerPhoto(side: 1200, quality: 0.6) <= Double(budget) { return (1200, 0.6) }
        var side = 1200.0
        while side > smallestSide, Double(count) * bytesPerPhoto(side: side, quality: 0.5) > Double(budget) { side -= 20 }
        return (max(side, smallestSide), 0.5)
    }

    /// Longest side and quality for a frame from the video printed small beside a bubble or a note.
    public static let notePicture = (side: 900.0, quality: 0.55)

    /// About how many bytes one photo takes at these settings: a 4:3 picture, at about 0.145 bytes a
    /// pixel at quality 0.6 as measured on real walk-through stills (video frames are noisy).
    public static func bytesPerPhoto(side: Double, quality: Double) -> Double {
        let pixels = side * side * 3 / 4
        return pixels * (0.03 + 0.19 * quality)
    }

    /// The report's likely size in bytes: the photos, and about 15 KB a page for everything else.
    public static func estimatedBytes(photoCount count: Int, pages: Int) -> Double {
        let s = settings(photoCount: count)
        return Double(count) * bytesPerPhoto(side: s.side, quality: s.quality) + Double(pages) * 15_000
    }

    /// "About 18 MB".
    public static func sizeText(_ bytes: Double) -> String {
        bytes >= 1_000_000 ? String(format: "about %.0f MB", bytes / 1_000_000) : String(format: "about %.0f KB", bytes / 1000)
    }
}
