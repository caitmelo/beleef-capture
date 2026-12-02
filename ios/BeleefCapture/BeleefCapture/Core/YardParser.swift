import Foundation

/// Reads the AI's description of the overhead picture and turns it into shapes on the plan.
/// The AI only says what things are and roughly where their edges are in the picture; sizes and
/// positions come from the picture's own scale.
public enum YardParser {
    /// The words the AI may use, and what each becomes.
    public static let kinds: [String: SiteFeatureKind] = [
        "lawn": .lawn, "grass": .lawn,
        "paving": .paving, "pavers": .pavers, "concrete": .concrete, "gravel": .gravel,
        "deck": .deck, "pool": .pool, "spa": .spa, "pond": .pond,
        "garden bed": .garden, "garden": .garden, "tree": .tree, "hedge": .hedge,
        "path": .path, "driveway": .driveway, "fence": .fence, "retaining wall": .retainingWall,
        "shed": .shed, "cabana": .cabana, "pergola": .pergola, "clothesline": .clothesline,
        "water tank": .tank, "tank": .tank, "other building": .building, "building": .building,
    ]

    /// The list given to the AI.
    public static var typeList: String {
        "lawn, paving, pavers, concrete, gravel, deck, pool, spa, pond, garden bed, tree, hedge, path, driveway, fence, retaining wall, shed, cabana, pergola, clothesline, water tank, other building"
    }

    /// The first JSON object in a reply, which may have words around it.
    public static func object(in text: String) -> [String: Any]? {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b,
              let data = String(text[a...b]).data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func number(_ v: Any?) -> Double? {
        if let d = v as? Double { return d.isFinite ? d : nil }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) }
        return nil
    }

    /// Shapes from a reply.
    /// - grid: the overhead picture's grid on the plan.
    /// - sentScale: picture pixels per pixel of the image that was sent (2 when it was sent at half size).
    /// - uprights: fences and walls the laser saw, on the plan, to pull fence lines onto.
    /// - offset: where the sent tile's top-left sits in the full picture, in picture pixels.
    public static func features(from reply: String, grid: MosaicGrid, sentScale: Double = 1, offset: Point2 = .zero,
                                uprights: [(a: Point2, b: Point2)] = []) -> [SiteFeature] {
        guard let root = object(in: reply), let list = root["features"] as? [[String: Any]] else { return [] }
        var out: [SiteFeature] = []
        let wide = Double(grid.width), tall = Double(grid.height)
        for item in list.prefix(80) {
            guard let type = (item["type"] as? String)?.lowercased().trimmingCharacters(in: .whitespaces),
                  let kind = kinds[type] else { continue }
            let confidence = number(item["confidence"]) ?? 0.5
            guard confidence >= 0.25 else { continue }
            let rawPoints = (item["points"] as? [[Any]]) ?? (item["polygon"] as? [[Any]]) ?? (item["line"] as? [[Any]]) ?? []
            var pts: [Point2] = []
            for pair in rawPoints.prefix(200) {
                guard pair.count >= 2, let x = number(pair[0]), let y = number(pair[1]) else { continue }
                let px = min(max(x * sentScale + offset.x, 0), wide), py = min(max(y * sentScale + offset.y, 0), tall)
                pts.append(grid.plan(px: px, py: py))
            }
            let label = (item["label"] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : String($0.prefix(30)) }
            let wantsLine = kind == .fence || kind == .retainingWall || (item["shape"] as? String) == "line"
            var made: SiteFeature?
            if kind == .tree {
                made = tree(pts, item: item, grid: grid, sentScale: sentScale, offset: offset)
            } else if wantsLine {
                made = line(pts, kind: kind, uprights: uprights)
            } else {
                made = area(pts, kind: kind)
            }
            guard var f = made else { continue }
            f.label = label
            f.isManual = false
            f.check = confidence < 0.6 ? true : nil
            out.append(f)
        }
        return out
    }

    static func tree(_ pts: [Point2], item: [String: Any], grid: MosaicGrid, sentScale: Double, offset: Point2) -> SiteFeature? {
        var centre: Point2?
        var radius = 1.5
        if let c = item["center"] as? [Any], c.count >= 2, let x = number(c[0]), let y = number(c[1]) {
            centre = grid.plan(px: x * sentScale + offset.x, py: y * sentScale + offset.y)
            if let r = number(item["radius"]) { radius = r * sentScale * grid.scale }
        } else if !pts.isEmpty {
            let c = Point2(pts.map(\.x).reduce(0, +) / Double(pts.count), pts.map(\.y).reduce(0, +) / Double(pts.count))
            centre = c
            if pts.count >= 3 { radius = pts.map { $0.distance(to: c) }.reduce(0, +) / Double(pts.count) }
        }
        guard let centre else { return nil }
        return SiteFeature(kind: .tree, center: centre, radius: min(max(radius, 0.4), 8))
    }

    static func line(_ pts: [Point2], kind: SiteFeatureKind, uprights: [(a: Point2, b: Point2)]) -> SiteFeature? {
        var p = ShapeRecognizer.simplify(ShapeRecognizer.dedupe(pts), tolerance: 0.12)
        guard p.count >= 2 else { return nil }
        // Pull each point onto a fence or wall the laser measured, when one is within half a metre.
        if !uprights.isEmpty {
            p = p.map { q in
                var best = (d: 0.5, at: q)
                for u in uprights {
                    let ab = u.b - u.a
                    let len2 = ab.dot(ab)
                    guard len2 > 1e-9 else { continue }
                    let t = min(1, max(0, (q - u.a).dot(ab) / len2))
                    let on = u.a + ab * t
                    let d = on.distance(to: q)
                    if d < best.d { best = (d, on) }
                }
                return best.at
            }
        }
        var f = SiteFeature.make(kind: kind, points: p, line: true)
        guard f.lineLength >= 0.8 else { return nil }
        f.isManual = false
        return f
    }

    static func area(_ pts: [Point2], kind: SiteFeatureKind) -> SiteFeature? {
        var p = ShapeRecognizer.dedupe(pts)
        if p.count > 2, p.first!.distance(to: p.last!) < 0.05 { p.removeLast() }
        guard p.count >= 3 else { return nil }
        // Thin the outline: 8 cm is finer than anything worth drawing.
        var s = ShapeRecognizer.simplify(p + [p[0]], tolerance: 0.08)
        if s.count > 1 { s.removeLast() }
        guard s.count >= 3, Geometry.area(s) >= 0.3 else { return nil }
        // A near-rectangle becomes a true one, so it can be stretched by its sides.
        if s.count == 4, case .rect(let c, let w, let h, let turn)? = ShapeRecognizer.rectangle(s) {
            return SiteFeature.make(kind: kind, form: .rect, center: c, width: w, height: h, turn: turn)
        }
        return SiteFeature.make(kind: kind, points: ShapeRecognizer.squareUp(s), line: false)
    }

    /// Puts newly read shapes into a site, keeping everything the user made or changed, and dropping
    /// a new shape that lands on one the user already has of the same kind.
    public static func merge(_ new: [SiteFeature], into existing: [SiteFeature]) -> [SiteFeature] {
        let kept = existing.filter { $0.isManual }
        var out = kept
        for f in new {
            let clash = kept.contains { k in k.kind == f.kind && (k.hit(f.middle) || f.hit(k.middle)) }
            if !clash { out.append(f) }
        }
        return out
    }

    /// The reply to a typed description of a selected area, when the words weren't known on the phone:
    /// {"kind": "...", "shape": "rect|ellipse|circle|polygon", "border": metres, "label": "..."}.
    public static func described(_ reply: String) -> YardWords.Match? {
        guard let root = object(in: reply), let type = (root["kind"] as? String)?.lowercased(),
              let kind = kinds[type] ?? SiteFeatureKind(rawValue: type) else { return nil }
        let form = (root["shape"] as? String).flatMap { ShapeForm(rawValue: $0.lowercased() == "oval" ? "ellipse" : $0.lowercased()) }
        let border = number(root["border"]).map { min(max($0, 0), 2) }
        let label = (root["label"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(30)) }
        return YardWords.Match(kind: kind, label: label, form: form, border: border)
    }
}
