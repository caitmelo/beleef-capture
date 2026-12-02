import Foundation

/// The example home that comes with the app, so there is a plan to open before the first scan.
/// Built in code: a single-level home, 12 m by 9 m, with eight rooms.
public enum SampleHome {
    public static func project() -> Project {
        var p = Project(addressLine1: "Sample home", addressLine2: "An example to explore", floors: [floor()])
        p.sample = true
        return p
    }

    public static func floor() -> Floor {
        var f = Floor(name: Floor.defaultName(level: 0))
        // Every wall is added corner to corner, so walls that meet share a corner.
        across(&f, y: 0, xs: [0, 5, 8, 12])
        across(&f, y: 4, xs: [0, 5, 8, 12])
        across(&f, y: 5.2, xs: [0, 3.8, 7.2, 9.4, 12])
        across(&f, y: 9, xs: [0, 3.8, 7.2, 9.4, 12])
        down(&f, x: 0, ys: [0, 4, 5.2, 9])
        down(&f, x: 12, ys: [0, 4, 5.2, 9])
        down(&f, x: 5, ys: [0, 4])
        down(&f, x: 8, ys: [0, 4])
        down(&f, x: 3.8, ys: [5.2, 9])
        down(&f, x: 7.2, ys: [5.2, 9])
        down(&f, x: 9.4, ys: [5.2, 9])

        f.addRoom(at: Point2(2.5, 2), kind: .living)
        f.addRoom(at: Point2(6.5, 2), kind: .kitchen)
        f.addRoom(at: Point2(10, 2), kind: .dining)
        f.addRoom(at: Point2(6, 4.6), kind: .hallway)
        f.addRoom(at: Point2(1.9, 7), kind: .bedroom)
        f.addRoom(at: Point2(5.5, 7), kind: .bedroom)
        f.addRoom(at: Point2(8.3, 7), kind: .bathroom)
        f.addRoom(at: Point2(10.7, 7), kind: .laundry)
        f.renumberRooms()

        f.addOpening(.door, near: Point2(0, 4.6))
        f.addOpening(.opening, near: Point2(2.5, 4))
        f.addOpening(.opening, near: Point2(5, 2))
        f.addOpening(.opening, near: Point2(8, 2))
        f.addOpening(.door, near: Point2(1.9, 5.2))
        f.addOpening(.door, near: Point2(5.5, 5.2))
        f.addOpening(.door, near: Point2(8.3, 5.2))
        f.addOpening(.door, near: Point2(10.7, 5.2))
        f.addOpening(.slidingDoor, near: Point2(12, 2))
        f.addOpening(.window, near: Point2(2.5, 0))
        f.addOpening(.window, near: Point2(6.5, 0))
        f.addOpening(.window, near: Point2(1.9, 9))
        f.addOpening(.window, near: Point2(5.5, 9))
        f.addOpening(.window, near: Point2(10.7, 9))

        place(&f, "sofa.fill", 2.5, 0.65)
        place(&f, "tv.fill", 2.5, 3.75)
        place(&f, "stove.fill", 6.2, 0.45)
        place(&f, "sink.fill", 7.0, 0.4)
        place(&f, "refrigerator.fill", 7.45, 3.5)
        place(&f, "table.furniture.fill", 10, 2)
        place(&f, "bed.double.fill", 1.9, 7.85)
        place(&f, "bed.double.fill", 5.5, 7.85)
        place(&f, "bathtub.fill", 8.3, 8.5)
        place(&f, "toilet.fill", 7.6, 7.3)
        place(&f, "sink.fill", 9.1, 6.9)
        place(&f, "washer.fill", 11.55, 8.55)
        return f
    }

    private static func across(_ f: inout Floor, y: Double, xs: [Double]) {
        for i in 1..<xs.count { f.addWall(from: Point2(xs[i - 1], y), to: Point2(xs[i], y), snap: 0.05) }
    }

    private static func down(_ f: inout Floor, x: Double, ys: [Double]) {
        for i in 1..<ys.count { f.addWall(from: Point2(x, ys[i - 1]), to: Point2(x, ys[i]), snap: 0.05) }
    }

    private static func place(_ f: inout Floor, _ symbol: String, _ x: Double, _ y: Double) {
        let item = FixtureSymbols.item(symbol)
        f.icons.append(PlacedIcon(symbol: symbol, position: Point2(x, y),
                                  width: item?.width ?? 0.6, depth: item?.depth ?? 0.6))
    }
}
