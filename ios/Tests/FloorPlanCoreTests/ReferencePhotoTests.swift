import XCTest
@testable import FloorPlanCore

/// The owner's reference reports: three to six close-ups of every item the video saw (walls up to
/// ten), cropped to the item when it is small in the picture, never a photo under a row it doesn't
/// show, and a PDF that stays small enough to send with 400 photos in it.
final class ReferencePhotoTests: XCTestCase {
    private func still(_ i: Int, view: String? = nil, aim: String? = "walls", faces: Int = 0, room: String = "Bedroom") -> PhotoCandidate {
        var q = FrameQuality(mean: 0.5, spread: 0.2, sharpness: 0.01, hash: UInt64(i + 1) &* 0x9E3779B97F4A7C15)
        q.faces = faces
        return PhotoCandidate(index: i, time: Double(i) * 2, room: room, quality: q, view: view, aim: aim)
    }

    // MARK: Crops

    func testASmallBoxIsCroppedWithAMarginAndALargeOneIsNot() {
        let light = [0.45, 0.05, 0.1, 0.06]
        let crop = CloseUp.crop(box: light)
        XCTAssertNotNil(crop)
        if let c = crop {
            XCTAssertEqual(c.count, 4)
            // Inside the picture, never smaller than the minimum, and the whole box in it.
            XCTAssertGreaterThanOrEqual(c[0], 0)
            XCTAssertGreaterThanOrEqual(c[1], 0)
            XCTAssertLessThanOrEqual(c[0] + c[2], 1.0001)
            XCTAssertLessThanOrEqual(c[1] + c[3], 1.0001)
            XCTAssertGreaterThanOrEqual(c[2], CloseUp.minSide - 0.0001)
            XCTAssertGreaterThanOrEqual(c[3], CloseUp.minSide - 0.0001)
            XCTAssertLessThanOrEqual(c[0], light[0])
            XCTAssertLessThanOrEqual(c[1], light[1])
            XCTAssertGreaterThanOrEqual(c[0] + c[2], light[0] + light[2])
            XCTAssertGreaterThanOrEqual(c[1] + c[3], light[1] + light[3])
        }
        XCTAssertNil(CloseUp.crop(box: [0.1, 0.1, 0.8, 0.6]), "a wardrobe filling the picture is printed whole")
        XCTAssertNil(CloseUp.crop(box: [0.1, 0.1]), "an unreadable box")
        // A long thin box (a blind's pelmet) is never cut to a sliver.
        if let c = CloseUp.crop(box: [0.0, 0.4, 0.9, 0.1]) {
            XCTAssertLessThanOrEqual(c[2] / c[3], CloseUp.maxStretch + 0.001)
        } else {
            XCTFail("a thin box is cropped")
        }
        let px = CloseUp.pixelRect([0.33, 0, 0.34, 0.34], width: 1000, height: 1000)
        XCTAssertEqual(px?.x, 330)
        XCTAssertEqual(px?.width, 340)
    }

    // MARK: Close-ups of every item

    func testEveryItemGetsSeveralCloseUpsFromTheStillsItWasBoxedIn() {
        var planner = PhotoPlanner(frames: (0..<8).map { still($0) })
        planner.window = 1.0
        let lights = UUID(), power = UUID()
        let lightBox = [0.45, 0.05, 0.1, 0.06]
        let items = [
            ItemPhotoRequest(id: lights, key: "lights", asked: [1, 3, 5], name: "Lights/Fixtures",
                             boxes: [1, 3, 5, 7].map { FrameBox(frame: $0, box: lightBox) }
                                 + [FrameBox(frame: 6, box: [0.4, 0.85, 0.1, 0.1])]),   // a "light" on the floor
            ItemPhotoRequest(id: power, key: "powerpoints", asked: [1], name: "Powerpoints/Fixtures",
                             boxes: [FrameBox(frame: 1, box: [0.7, 0.6, 0.08, 0.06]), FrameBox(frame: 3, box: [0.7, 0.6, 0.08, 0.06])]),
        ]
        let plan = planner.planItemShots(room: "Bedroom", items: items, target: 0)
        let lightShots = plan[lights] ?? []
        XCTAssertEqual(Set(lightShots.map(\.index)), [1, 3, 5, 7], "every still the light was boxed in")
        XCTAssertFalse(lightShots.contains { $0.index == 6 }, "never the one where the box is on the floor")
        XCTAssertTrue(lightShots.allSatisfy { $0.crop != nil }, "a small light is cropped to")
        XCTAssertTrue(lightShots.allSatisfy { $0.verdict == .verified })
        XCTAssertGreaterThanOrEqual(lightShots.count, 3)
        XCTAssertLessThanOrEqual(lightShots.count, 6)
        // The same still gives the power point its own close-up.
        let powerShots = plan[power] ?? []
        XCTAssertEqual(Set(powerShots.map(\.index)), [1, 3])
        XCTAssertTrue(powerShots.allSatisfy { $0.crop != nil })
        XCTAssertNotEqual(powerShots.first { $0.index == 1 }?.crop, lightShots.first { $0.index == 1 }?.crop)
    }

    func testAPhotoThatDoesNotShowTheItemIsDropped() {
        // The phone was tilted up, but the AI saw the floor: never printed as the ceiling.
        var frames = (0..<6).map { still($0, view: "floor", aim: "ceiling") }
        frames[4] = still(4, view: "ceiling", aim: "ceiling")
        var planner = PhotoPlanner(frames: frames)
        planner.window = 1.0
        let ceiling = UUID(), robes = UUID()
        let items = [ItemPhotoRequest(id: ceiling, key: "ceiling", asked: [2], name: "Ceiling/Light Fittings"),
                     // Listed by the AI but never boxed: not clearly seen, so no photo under its name.
                     ItemPhotoRequest(id: robes, key: "robes", asked: [3], name: "Built-in Robes")]
        let plan = planner.planItemShots(room: "Bedroom", items: items)
        XCTAssertEqual(plan[ceiling]?.map(\.index), [4])
        XCTAssertNil(plan[robes])
        XCTAssertTrue(ItemPhotoQuota.shows(surface: "walls", view: "wide room", aim: nil))
        XCTAssertFalse(ItemPhotoQuota.shows(surface: "ceiling", view: "floor", aim: "ceiling"))
        XCTAssertTrue(ItemPhotoQuota.shows(surface: "floor", view: nil, aim: "floor"))
        XCTAssertFalse(ItemPhotoQuota.shows(surface: "walls", view: nil, aim: nil))
    }

    func testPeopleAreLeftOutWhenAnotherStillShowsTheItem() {
        var planner = PhotoPlanner(frames: [still(1, faces: 2), still(3), still(5)])
        planner.window = 1.0
        let oven = UUID()
        let box = [0.2, 0.4, 0.5, 0.4]
        let req = ItemPhotoRequest(id: oven, key: "oven", asked: [1, 3, 5], name: "Oven",
                                   boxes: [1, 3, 5].map { FrameBox(frame: $0, box: box) })
        let plan = planner.planItemShots(room: "Kitchen", items: [req], target: 0)
        // The kitchen's stills were all filmed in "Bedroom" here; use the right room.
        XCTAssertNil(plan[oven])
        var kitchen = PhotoPlanner(frames: [still(1, faces: 2, room: "Kitchen"), still(3, room: "Kitchen"), still(5, room: "Kitchen")])
        kitchen.window = 1.0
        let shots = kitchen.planItemShots(room: "Kitchen", items: [req], target: 0)[oven] ?? []
        XCTAssertEqual(Set(shots.map(\.index)), [3, 5])
    }

    func testWallsGetUpToTen() {
        var planner = PhotoPlanner(frames: (0..<14).map { still($0, view: "wall") })
        planner.window = 1.0
        let walls = UUID()
        let req = ItemPhotoRequest(id: walls, key: "walls", asked: Array(0..<14), name: "Walls")
        let shots = planner.planItemShots(room: "Bedroom", items: [req])[walls] ?? []
        XCTAssertEqual(shots.count, 10)
        XCTAssertEqual(ItemPhotoQuota.want(forKey: "walls"), 10)
        for key in ["floor", "lights", "blinds", "robes", "powerpoints", "door"] {
            XCTAssertGreaterThanOrEqual(ItemPhotoQuota.want(forKey: key), 3, key)
            XCTAssertLessThanOrEqual(ItemPhotoQuota.most(forKey: key), 6, key)
        }
    }

    // MARK: Size of the PDF

    func testFourHundredPhotosStayUnderTwentyFiveMegabytes() {
        XCTAssertEqual(PhotoCompression.settings(photoCount: 100).side, 1200)
        XCTAssertEqual(PhotoCompression.settings(photoCount: 100).quality, 0.6)
        for count in [400, 470, 800] {
            XCTAssertLessThan(PhotoCompression.estimatedBytes(photoCount: count, pages: 140), 25_000_000, "\(count) photos")
            XCTAssertGreaterThanOrEqual(PhotoCompression.settings(photoCount: count).side, PhotoCompression.smallestSide)
        }
        XCTAssertLessThan(PhotoCompression.settings(photoCount: 800).side, PhotoCompression.settings(photoCount: 400).side)
    }
}
