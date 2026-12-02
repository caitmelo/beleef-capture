import Foundation

/// Gets a home's lot outline from the public NSW land records (NSW Spatial Services cadastre).
/// Nothing here can break the app: every failure comes back as `nil`, and the screen shows one plain message.
enum LotBoundary {
    /// The land records' "Lot" layers, tried in order. Both are public ArcGIS REST services and need no key.
    static let endpoints = [
        "https://maps.six.nsw.gov.au/arcgis/rest/services/public/NSW_Cadastre/MapServer/9/query",
        "https://portal.spatial.nsw.gov.au/server/rest/services/NSW_Land_Parcel_Property_Theme/FeatureServer/8/query",
    ]

    /// What the user sees when the lot can't be fetched, whatever the reason.
    static let failureMessage = "Couldn't get the lot boundary. Use satellite or drone instead."

    /// Seconds to wait for each service before giving up on it.
    static let timeout: TimeInterval = 12

    /// The lot at this spot, in metres east and south of it, or nil.
    static func fetch(latitude: Double, longitude: Double) async -> [Point2]? {
        guard LotGeometry.isInNSW(latitude: latitude, longitude: longitude) else { return nil }
        let origin = LonLat(longitude: longitude, latitude: latitude)
        for endpoint in endpoints {
            guard let url = queryURL(endpoint, origin: origin) else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = timeout
            request.cachePolicy = .reloadIgnoringLocalCacheData
            guard let (data, response) = try? await URLSession.shared.data(for: request) else { continue }
            if let http = response as? HTTPURLResponse, http.statusCode != 200 { continue }
            let lots = LotGeometry.rings(fromJSON: data).map { LotGeometry.metres(ring: $0, around: origin) }
            if let lot = LotGeometry.best(lots) { return lot }
        }
        return nil
    }

    /// Asks for every lot touching a small box around the point: an address is sometimes pinned at the
    /// kerb, just outside its own lot.
    static func queryURL(_ endpoint: String, origin: LonLat) -> URL? {
        guard var parts = URLComponents(string: endpoint) else { return nil }
        let dLat = 12.0 / 111_320.0
        let dLon = 12.0 / (111_320.0 * max(0.2, cos(origin.latitude * Double.pi / 180)))
        let box = String(format: "%.7f,%.7f,%.7f,%.7f", origin.longitude - dLon, origin.latitude - dLat,
                         origin.longitude + dLon, origin.latitude + dLat)
        parts.queryItems = [
            URLQueryItem(name: "geometry", value: box),
            URLQueryItem(name: "geometryType", value: "esriGeometryEnvelope"),
            URLQueryItem(name: "inSR", value: "4326"),
            URLQueryItem(name: "spatialRel", value: "esriSpatialRelIntersects"),
            URLQueryItem(name: "outFields", value: "*"),
            URLQueryItem(name: "returnGeometry", value: "true"),
            URLQueryItem(name: "outSR", value: "4326"),
            URLQueryItem(name: "f", value: "geojson"),
        ]
        return parts.url
    }
}
