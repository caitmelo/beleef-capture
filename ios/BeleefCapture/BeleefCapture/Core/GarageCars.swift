import Foundation

// Listing plans draw the cars in the garage, with or without the rest of the furniture.

extension Floor {
    /// How many cars a garage of this size is drawn with, and whether they point along the page's
    /// x axis. Nil when the space is too small for a car.
    public static func garageParking(width: Double, height: Double) -> (count: Int, alongX: Bool)? {
        let alongX = width > height
        let along = max(width, height), across = min(width, height)
        guard along >= 4.6, across >= 2.6 else { return nil }
        return (across >= 5.0 ? 2 : 1, alongX)
    }

    /// Puts a car (two in a double garage) in each garage that has none. They are pinned, so they
    /// show even with Furniture switched off, and can be deleted like anything else.
    public mutating func parkCarsInGarages() {
        for room in rooms where room.kind == .garage && !room.isVoid {
            let poly = polygon(of: room)
            guard poly.count >= 3 else { continue }
            let hasCar = icons.contains { $0.symbol == "car.fill" && Geometry.contains(poly, $0.position) }
            if hasCar { continue }
            let xs = poly.map(\.x), ys = poly.map(\.y)
            guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { continue }
            guard let parking = Floor.garageParking(width: maxX - minX, height: maxY - minY) else { continue }
            let midX = (minX + maxX) / 2, midY = (minY + maxY) / 2
            let across = parking.alongX ? maxY - minY : maxX - minX
            var offsets: [Double] = [0]
            if parking.count == 2 { offsets = [-across / 4, across / 4] }
            for off in offsets {
                let spot = parking.alongX ? Point2(midX, midY + off) : Point2(midX + off, midY)
                guard Geometry.contains(poly, spot) else { continue }
                var car = PlacedIcon(symbol: "car.fill", position: spot, rotation: parking.alongX ? Double.pi / 2 : 0,
                                     width: 1.9, depth: 4.3)
                car.pinned = true
                icons.append(car)
            }
        }
    }
}
