import Foundation

// Pure maths behind the "Lot boundary (NSW)" site plan: reading the land records' answer, turning
// longitude and latitude into metres around the home, and placing that outline on the plan.
// No Apple-only frameworks, so it is tested with `swift test`.

/// A point on the ground, in degrees.
public struct LonLat: Hashable, Sendable {
    public var longitude: Double
    public var latitude: Double

    public init(longitude: Double, latitude: Double) {
        self.longitude = longitude
        self.latitude = latitude
    }
}

public enum LotGeometry {
    /// Roughly New South Wales. The land records simply have no lot for a point outside the state.
    public static func isInNSW(latitude: Double, longitude: Double) -> Bool {
        latitude >= -37.6 && latitude <= -28.0 && longitude >= 140.9 && longitude <= 153.7
    }

    /// What the typed address says about the state: true for NSW, false for another state, nil if it doesn't say.
    public static func addressIsNSW(_ address: String) -> Bool? {
        let words = address.uppercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        if words.contains("NSW") { return true }
        let joined = words.joined(separator: " ")
        if joined.contains("NEW SOUTH WALES") { return true }
        for other in ["VIC", "QLD", "TAS", "ACT", "SA", "WA", "NT", "VICTORIA", "QUEENSLAND", "TASMANIA"] where words.contains(other) {
            return false
        }
        for other in ["SOUTH AUSTRALIA", "WESTERN AUSTRALIA", "NORTHERN TERRITORY", "AUSTRALIAN CAPITAL TERRITORY"]
        where joined.contains(other) {
            return false
        }
        return nil
    }

    /// Metres east (x) and south (y) of `origin` for every corner. South is positive because the page's y runs down.
    public static func metres(ring: [LonLat], around origin: LonLat) -> [Point2] {
        let metresPerDegreeLatitude = 111_320.0
        let metresPerDegreeLongitude = 111_320.0 * cos(origin.latitude * Double.pi / 180)
        return ring.map { p in
            Point2((p.longitude - origin.longitude) * metresPerDegreeLongitude,
                   -(p.latitude - origin.latitude) * metresPerDegreeLatitude)
        }
    }

    /// The outline on the plan: turned by `rotation` (radians, clockwise on the page) and moved so the
    /// origin of the local metres sits at `center`. The same convention as the site photo.
    public static func plan(local: [Point2], center: Point2, rotation: Double) -> [Point2] {
        let cs = cos(rotation), sn = sin(rotation)
        return local.map { p in center + Point2(p.x * cs - p.y * sn, p.x * sn + p.y * cs) }
    }

    /// Outer rings of every lot in the land records' answer. Reads GeoJSON, and the service's own
    /// "rings" format in case it answers in that instead.
    public static func rings(fromJSON data: Data) -> [[LonLat]] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let features = root["features"] as? [[String: Any]] else { return [] }
        var out: [[LonLat]] = []
        for feature in features {
            guard let geometry = feature["geometry"] as? [String: Any] else { continue }
            if let rings = geometry["rings"] as? [[[Double]]] {
                for ring in rings { append(ring, to: &out) }
                continue
            }
            let type = geometry["type"] as? String ?? ""
            if type == "Polygon", let polygon = geometry["coordinates"] as? [[[Double]]] {
                if let outer = polygon.first { append(outer, to: &out) }
            } else if type == "MultiPolygon", let many = geometry["coordinates"] as? [[[[Double]]]] {
                for polygon in many {
                    if let outer = polygon.first { append(outer, to: &out) }
                }
            }
        }
        return out
    }

    private static func append(_ raw: [[Double]], to out: inout [[LonLat]]) {
        var ring: [LonLat] = []
        for pair in raw where pair.count >= 2 {
            ring.append(LonLat(longitude: pair[0], latitude: pair[1]))
        }
        // GeoJSON repeats the first corner at the end.
        if ring.count > 1, ring.first == ring.last { ring.removeLast() }
        if ring.count >= 3 { out.append(ring) }
    }

    /// The lot the home is on: the one containing the origin, otherwise the one whose edge is nearest.
    public static func best(_ lots: [[Point2]]) -> [Point2]? {
        let usable = lots.filter { $0.count >= 3 && Geometry.area($0) > 20 }
        if let inside = usable.filter({ Geometry.contains($0, .zero) }).min(by: { Geometry.area($0) < Geometry.area($1) }) {
            return inside
        }
        func distance(_ ring: [Point2]) -> Double {
            var best = Double.greatestFiniteMagnitude
            for i in ring.indices {
                best = min(best, Geometry.distance(from: .zero, toSegment: ring[i], ring[(i + 1) % ring.count]))
            }
            return best
        }
        return usable.min { distance($0) < distance($1) }
    }
}
