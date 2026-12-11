import Foundation

// Close-ups of every item, as the reference report has them: three to six photos of each item the
// video saw (walls up to ten), taken from the moments where the item fills the picture. When the
// AI's box of the item is small (a light, a power point, a blind seen across the room) the still is
// cropped to the box with a margin, so the photo is of the item and not of the room. A photo whose
// row name can't be trusted (no box and not the surface the camera was aimed at) is dropped rather
// than printed under the wrong name. Pure Foundation, tested with `swift test`.

/// One photo for a row: a still, cropped or whole, and how far its row name can be trusted.
public struct ItemShot: Equatable, Sendable {
    public var index: Int
    /// [x, y, width, height] in fractions of the still, from the top left; nil for the whole still.
    public var crop: [Double]?
    public var verdict: LabelVerdict

    public init(index: Int, crop: [Double]? = nil, verdict: LabelVerdict = .verified) {
        self.index = index
        self.crop = crop
        self.verdict = verdict
    }
}

/// How a still is cropped to an item's box.
public enum CloseUp {
    /// A box smaller than this share of the picture is cropped to.
    public static let cropBelow = 0.30
    /// Space kept around the box on each side, as a share of the box's own size.
    public static let margin = 0.35
    /// The crop is never narrower or shorter than this share of the picture, so it stays sharp.
    public static let minSide = 0.34
    /// The crop is never more than this many times as wide as it is tall, or the other way round.
    public static let maxStretch = 2.0

    /// The part of the still to keep for a close-up of the item in `box`, or nil when the item already
    /// fills enough of the picture (or the box can't be read). Always inside the picture.
    public static func crop(box b: [Double]) -> [Double]? {
        guard b.count == 4, b[2] > 0, b[3] > 0, b.allSatisfy({ $0.isFinite }) else { return nil }
        guard b[2] * b[3] < cropBelow else { return nil }
        var w = min(1, max(minSide, b[2] * (1 + 2 * margin)))
        var h = min(1, max(minSide, b[3] * (1 + 2 * margin)))
        if w > h * maxStretch { h = min(1, w / maxStretch) }
        if h > w * maxStretch { w = min(1, h / maxStretch) }
        // A crop that keeps nearly the whole still is the whole still.
        if w * h > 0.72 { return nil }
        let cx = b[0] + b[2] / 2, cy = b[1] + b[3] / 2
        let x = min(max(0, cx - w / 2), 1 - w)
        let y = min(max(0, cy - h / 2), 1 - h)
        return [x, y, w, h].map { ($0 * 10_000).rounded() / 10_000 }
    }

    /// The crop in pixels for a picture `width` × `height`, whole pixels, inside the picture.
    public static func pixelRect(_ crop: [Double], width: Double, height: Double) -> (x: Double, y: Double, width: Double, height: Double)? {
        guard crop.count == 4, width > 0, height > 0 else { return nil }
        let x = (crop[0] * width).rounded(.down), y = (crop[1] * height).rounded(.down)
        let w = min(width - x, (crop[2] * width).rounded()), h = min(height - y, (crop[3] * height).rounded())
        guard w >= 8, h >= 8 else { return nil }
        return (x, y, w, h)
    }
}

extension ItemPhotoQuota {
    /// Never more photos than this on one row: walls ten, everything else six.
    public static func most(forKey key: String) -> Int { key == "walls" ? 10 : 6 }

    /// Whether a still shows a surface row by what the AI said of it and where the camera pointed.
    /// Walls are shown by a wide view of the room; the AI's word wins over the phone's tilt, so a
    /// still the AI called the floor is never the ceiling's.
    public static func shows(surface key: String, view: String?, aim: String?) -> Bool {
        let v = view.map { PhotoView(label: $0) }
        switch key {
        case "ceiling":
            if v == .floor || v == .wall || v == .front { return false }
            return v == .ceiling || (v == nil || v == .unknown || v == .wide) && aim == "ceiling"
        case "floor":
            if v == .ceiling || v == .wall || v == .front { return false }
            return v == .floor || (v == nil || v == .unknown || v == .wide) && aim == "floor"
        case "walls":
            if v == .ceiling || v == .floor || v == .front { return false }
            if v == .wall || v == .wide { return true }
            return aim == "walls" && v != .detail
        default:
            return false
        }
    }
}

extension PhotoPlanner {
    /// Photos for every row of one area, close-ups included: row id → shots, best first. The stills
    /// the AI said show each row come first (as `planItemPhotos`), then more close-ups from the other
    /// stills the AI boxed the item in, up to the row's share. A shot whose row name can't be trusted
    /// is dropped. A still may give close-ups of several items (each cropped to its own box), but one
    /// item never gets two shots of the same moment.
    public mutating func planItemShots(room: String, items: [ItemPhotoRequest], aims: [Int: String] = [:], existing: Int = 0,
                                       target: Int = ItemPhotoQuota.target, cap: Int = ItemPhotoQuota.maxPerArea) -> [UUID: [ItemShot]] {
        let base = planItemPhotos(room: room, items: items, aims: aims, existing: existing, target: target, cap: cap)
        var out: [UUID: [ItemShot]] = [:]
        var total = existing
        // Stills printed whole, and which item each close-up went to.
        var whole = Set<Int>()
        func frame(_ i: Int) -> PhotoCandidate? { frames.first { $0.index == i } }

        // 1. The planner's picks, each checked against the item's box in it, or the surface it shows.
        for item in items {
            let picks = base[item.id] ?? []
            // People's faces only when no other still of the item will do.
            let faceless = picks.filter { frame($0)?.quality?.hasFaces != true }
            for index in faceless.isEmpty ? picks : faceless {
                guard let f = frame(index), let shot = trustedShot(item, f, aim: aims[index]) else { continue }
                guard total < cap else { break }
                out[item.id, default: []].append(shot)
                if shot.crop == nil { whole.insert(index) }
                total += 1
            }
        }
        // 2. More close-ups from every still the AI boxed the item in, best first, never the same
        //    moment twice for one item, never a still with people when the item has another photo.
        for item in items where !item.boxes.isEmpty {
            let most = min(ItemPhotoQuota.most(forKey: item.key), max(ItemPhotoQuota.want(forKey: item.key), 3) + 2)
            var mine = out[item.id] ?? []
            guard mine.count < most else { continue }
            let ranked = item.boxes.compactMap { b -> (FrameBox, PhotoCandidate, Double)? in
                guard let f = frame(b.frame), usableForItem(f, room: room) else { return nil }
                let s = FrameScore.score(box: b.box, sharpness: sharpnessRatio(f), roll: f.roll)
                return s < 0 ? nil : (b, f, s - (f.quality?.hasFaces == true ? 3 : 0))
            }.sorted { $0.2 != $1.2 ? $0.2 > $1.2 : $0.1.time < $1.1.time }
            for (box, f, _) in ranked {
                guard mine.count < most, total < cap else { break }
                if f.quality?.hasFaces == true && !mine.isEmpty { continue }
                // A blurred close-up only when the item has no photo at all.
                if !isSharpEnough(f) && !mine.isEmpty { continue }
                guard LabelSanity.verdict(item: item.name, box: box, aim: f.aim ?? aims[f.index], view: f.view) == .verified else { continue }
                // Not the same moment as one of this item's shots.
                let times = mine.compactMap { frame($0.index)?.time }
                if times.contains(where: { abs($0 - f.time) < max(window, 1.0) }) { continue }
                if let h = f.quality?.hash, mine.contains(where: { s in frame(s.index)?.quality.map { FrameQuality.distance($0.hash, h) <= sameView } ?? false }) { continue }
                let crop = CloseUp.crop(box: box.box)
                if crop == nil {
                    // The item fills the still: printed whole, once in the report.
                    if whole.contains(f.index) || isDuplicate(f) { continue }
                    claim(f.index)
                    whole.insert(f.index)
                }
                mine.append(ItemShot(index: f.index, crop: crop, verdict: .verified))
                total += 1
            }
            out[item.id] = mine
        }
        return out.filter { !$0.value.isEmpty }
    }

    /// The shot for `item` from still `f`, or nil when the row name can't be trusted on it: the
    /// item's own box (cropped to when small), or for a wall, floor or ceiling a still that shows it.
    func trustedShot(_ item: ItemPhotoRequest, _ f: PhotoCandidate, aim: String?) -> ItemShot? {
        let where_ = f.aim ?? aim
        if let box = item.boxes.first(where: { $0.frame == f.index }) {
            switch LabelSanity.verdict(item: item.name, box: box, aim: where_, view: f.view) {
            case .verified: return ItemShot(index: f.index, crop: CloseUp.crop(box: box.box), verdict: .verified)
            case .rejected: return nil
            case .unsure: break
            }
        }
        if item.isSurface, ItemPhotoQuota.shows(surface: item.key, view: f.view, aim: where_) {
            return ItemShot(index: f.index, crop: nil, verdict: .verified)
        }
        return nil
    }
}
