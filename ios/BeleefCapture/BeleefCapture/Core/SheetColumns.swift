import Foundation

/// Sets a home's levels out in columns on the sheet, as listing plans do: tall levels side by side,
/// short levels stacked in one column, at the largest scale that fits.
public enum SheetColumns {
    public struct Size: Sendable {
        public var w: Double
        public var h: Double
        public init(w: Double, h: Double) {
            self.w = w
            self.h = h
        }
    }

    public struct Fit: Sendable {
        /// Points per metre.
        public var scale: Double
        /// Indices of the levels in each column, top to bottom.
        public var columns: [[Int]]
    }

    /// Levels in order, filled into columns left to right at `scale`. A level goes under the one
    /// before it while the column still has room.
    public static func columns(sizes: [Size], scale: Double, height: Double, caption: Double) -> [[Int]] {
        var out: [[Int]] = []
        var used = 0.0
        for (i, s) in sizes.enumerated() {
            let need = s.h * scale + caption
            if !out.isEmpty, used + need <= height {
                out[out.count - 1].append(i)
                used += need
            } else {
                out.append([i])
                used = need
            }
        }
        return out
    }

    /// Whether the levels fit the block at this scale.
    static func fits(sizes: [Size], scale: Double, width: Double, height: Double, gap: Double, caption: Double) -> Bool {
        for s in sizes where s.h * scale + caption > height { return false }
        let cols = columns(sizes: sizes, scale: scale, height: height, caption: caption)
        var total = gap * Double(max(0, cols.count - 1))
        for col in cols {
            var widest = 0.0
            for i in col { widest = max(widest, sizes[i].w) }
            total += widest * scale
        }
        return total <= width
    }

    /// The largest scale at which every level fits, and the columns at that scale.
    public static func fit(sizes: [Size], width: Double, height: Double, gap: Double, caption: Double) -> Fit {
        guard !sizes.isEmpty, width > 1, height > caption + 1 else {
            return Fit(scale: 1, columns: sizes.indices.map { [$0] })
        }
        var lo = 0.5, hi = 4000.0
        if !fits(sizes: sizes, scale: lo, width: width, height: height, gap: gap, caption: caption) {
            return Fit(scale: lo, columns: columns(sizes: sizes, scale: lo, height: height, caption: caption))
        }
        for _ in 0..<40 {
            let mid = (lo + hi) / 2
            if fits(sizes: sizes, scale: mid, width: width, height: height, gap: gap, caption: caption) { lo = mid } else { hi = mid }
        }
        return Fit(scale: lo, columns: columns(sizes: sizes, scale: lo, height: height, caption: caption))
    }
}
