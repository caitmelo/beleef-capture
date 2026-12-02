import CoreGraphics
import Foundation

/// Asks the AI what is in the overhead picture of the yard. The AI names things and outlines them
/// in the picture; where they are and how big comes from the picture's own scale.
enum YardTracer {
    enum Failure: LocalizedError {
        case offline, noKey, nothing

        var errorDescription: String? {
            switch self {
            case .offline: return "Yard is waiting for internet"
            case .noKey: return "Reading the yard needs AI analysis, which isn't in this version. Add things with Select area."
            case .nothing: return "Nothing could be made out in the yard. Add things with Select area."
            }
        }
    }

    static let system = """
    You read an overhead picture of a house yard for a real-estate site plan. The picture was stitched from a \
    phone walk, so it is patchy: white areas were not seen and mean nothing. Reply with one JSON object only.
    """

    /// What to send with a picture. Everything is in the sent picture's pixels.
    static func prompt(width: Int, height: Int, metresPerPixel: Double, marks: [(String, Point2)],
                       lines: [(kind: String, height: Double, a: Point2, b: Point2)], house: [Point2]) -> String {
        var s = "The picture is \(width) by \(height) pixels, north-up is not assumed, and one pixel is \(String(format: "%.3f", metresPerPixel)) m of ground.\n"
        if house.count >= 2 {
            let xs = house.map(\.x), ys = house.map(\.y)
            s += String(format: "The house (already drawn, do not report it) covers about x %.0f–%.0f, y %.0f–%.0f.\n",
                        xs.min() ?? 0, xs.max() ?? 0, ys.min() ?? 0, ys.max() ?? 0)
        }
        if !marks.isEmpty {
            s += "The person named these as they walked past (pixel positions): "
            s += marks.map { String(format: "%@ at (%.0f, %.0f)", $0.0, $0.1.x, $0.1.y) }.joined(separator: "; ") + ".\n"
        }
        if !lines.isEmpty {
            s += "A laser measured these straight things (pixel ends): "
            s += lines.prefix(40).map { l in
                String(format: "%@ %.1f m high from (%.0f, %.0f) to (%.0f, %.0f)", l.kind == "step" ? "step in the ground" : "upright surface",
                       l.height, l.a.x, l.a.y, l.b.x, l.b.y)
            }.joined(separator: "; ") + ". Uprights 1–2.2 m high along an edge are usually fences.\n"
        }
        s += """
        List what is on the ground. Types allowed: \(YardParser.typeList).
        Reply exactly as {"features":[{"type":"pool","points":[[x,y],...],"confidence":0.0-1.0,"label":"optional short name"}]}.
        Rules: points are picture pixels, clockwise, 3 to 16 per outline, following the real edge. For a fence or \
        retaining wall give the line's points in order and add "shape":"line". For a tree give "center":[x,y] and \
        "radius" in pixels and no points. Report lawn and paving as large areas only where you can see them. \
        Do not guess into white areas. Use lower confidence when unsure. At most 40 features. No other text.
        """
        return s
    }

    /// Reads the whole picture, in tiles if it is large. Throws `Failure.offline` with no connection.
    static func trace(image: CGImage, grid: MosaicGrid, track: OutdoorTrack, transform: PlanTransform,
                      house: [Point2]) async throws -> [SiteFeature] {
        guard let key = InspectionAI.key else { throw Failure.noKey }
        guard Connectivity.isOnline else { throw Failure.offline }
        let marksPlan = track.marks.map { ($0.kind, transform.apply(Point2($0.x, $0.z))) }
        let linesPlan = track.lines.map { (kind: $0.kind, height: $0.height, a: transform.apply(Point2($0.ax, $0.az)), b: transform.apply(Point2($0.bx, $0.bz))) }
        let uprights = linesPlan.filter { $0.kind == "upright" }.map { (a: $0.a, b: $0.b) }

        // One picture when it fits; otherwise a 2 × 2 set of tiles that overlap a little.
        let big = max(image.width, image.height) > 2000
        let n = big ? 2 : 1
        let tw = image.width / n, th = image.height / n
        let lap = big ? 80 : 0
        var all: [SiteFeature] = []
        var failed: Error?
        for ty in 0..<n {
            for tx in 0..<n {
                let x0 = max(0, tx * tw - lap), y0 = max(0, ty * th - lap)
                let x1 = min(image.width, (tx + 1) * tw + lap), y1 = min(image.height, (ty + 1) * th + lap)
                let crop = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
                guard let sent = GroundMosaic.jpeg(image, crop: big ? crop : nil) else { continue }
                let offset = Point2(Double(x0), Double(y0))
                func toSent(_ p: Point2) -> Point2 {
                    let q = grid.pixel(p)
                    return Point2((q.x - offset.x) / sent.scale, (q.y - offset.y) / sent.scale)
                }
                let sw = Int(Double(x1 - x0) / sent.scale), sh = Int(Double(y1 - y0) / sent.scale)
                func inTile(_ p: Point2) -> Bool { p.x >= 0 && p.y >= 0 && p.x <= Double(sw) && p.y <= Double(sh) }
                let marks = marksPlan.map { ($0.0, toSent($0.1)) }.filter { inTile($0.1) }
                let lines = linesPlan.map { (kind: $0.kind, height: $0.height, a: toSent($0.a), b: toSent($0.b)) }
                    .filter { inTile($0.a) || inTile($0.b) }
                let text = prompt(width: sw, height: sh, metresPerPixel: grid.scale * sent.scale, marks: marks, lines: lines,
                                  house: house.map(toSent))
                do {
                    let reply = try await ClaudeAPI.send(key: key, model: ClaudeAPI.defaultModel, system: system,
                                                         parts: [.jpeg(sent.data), .text(text)], maxTokens: 4000, timeout: 90)
                    all += YardParser.features(from: reply, grid: grid, sentScale: sent.scale, offset: offset, uprights: uprights)
                } catch {
                    failed = error
                }
            }
        }
        if all.isEmpty, let failed { throw failed }
        return dedupe(all)
    }

    /// Tiles overlap, so the same thing can come back twice: keep the bigger of two of a kind that
    /// cover each other's middle.
    static func dedupe(_ features: [SiteFeature]) -> [SiteFeature] {
        var out: [SiteFeature] = []
        for f in features.sorted(by: { Geometry.area($0.polygon) > Geometry.area($1.polygon) }) {
            let twin = out.contains { o in o.kind == f.kind && !f.isLine && !o.isLine && (o.hit(f.middle) || f.hit(o.middle)) }
            if !twin { out.append(f) }
        }
        return out
    }

    /// For words the phone didn't know: what is this selected area? Returns nil on any failure.
    static func describe(_ text: String) async -> YardWords.Match? {
        guard let key = InspectionAI.key, Connectivity.isOnline else { return nil }
        let ask = """
        Someone selected an area on a house plan and typed: "\(text.prefix(200))".
        Reply with one JSON object only: {"kind": one of [\(YardParser.typeList), other], "shape": "rect" | "ellipse" | "circle" | "polygon" or null, \
        "border": metres or null, "label": short name to print}.
        """
        guard let reply = try? await ClaudeAPI.send(key: key, model: ClaudeAPI.liveModel, system: nil, parts: [.text(ask)],
                                                    maxTokens: 200, timeout: 20) else { return nil }
        if let m = YardParser.described(reply) { return m }
        return nil
    }
}
