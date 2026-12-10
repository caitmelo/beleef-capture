import XCTest
@testable import FloorPlanCore

/// Reading the walk-through quickly: one request an area, short replies, close-ups from the stills
/// beside the ones read, waiting when the service is busy, and the progress ring's words.
final class FastReadTests: XCTestCase {
    /// A still every 1.25 s for `seconds`, starting at `start`, indexes from `first`.
    func footage(_ seconds: Double, start: Double = 0, first: Int = 0) -> [(index: Int, time: Double, marked: Bool)] {
        var out: [(index: Int, time: Double, marked: Bool)] = []
        var t = start
        var i = first
        while t < start + seconds {
            out.append((i, t, false))
            i += 1
            t += FrameSampling.keyFrameEvery
        }
        return out
    }

    // MARK: One request an area

    func testATypicalAreaIsOneRequestOfTwentyStillsSpreadThroughItsFootage() {
        // A 7-minute walk-through of 11 areas: about 38 s an area.
        var frames = footage(38)
        frames.append((900, 20.3, true))
        let cap = FrameSampling.perRoom(filmedRooms: 11)
        let plan = FrameSampling.areaRead(frames, cap: cap)
        XCTAssertEqual(plan.full.count, 20)
        XCTAssertTrue(plan.extra.isEmpty, "one request")
        XCTAssertTrue(plan.full.contains(900), "marked stills are always read")
        let times = plan.full.compactMap { k in frames.first { $0.index == k }?.time }
        XCTAssertEqual(times.first ?? -1, 0, accuracy: 0.01)
        XCTAssertGreaterThan(times.last ?? 0, 35)
        XCTAssertEqual(times, times.sorted())
    }

    func testAShortAreaSendsEveryStill() {
        let frames = footage(15)
        let plan = FrameSampling.areaRead(frames, cap: 40)
        XCTAssertEqual(plan.full, frames.map(\.index))
        XCTAssertTrue(plan.extra.isEmpty)
    }

    func testALongAreaGetsASecondRequestWithTheStillsBetween() {
        // A kitchen filmed for 40 s, left, and filmed again for 40 s.
        var frames = footage(40) + footage(40, start: 100, first: 500)
        frames.append((999, 110.2, true))
        let plan = FrameSampling.areaRead(frames, cap: 40)
        XCTAssertEqual(plan.full.count, 20)
        XCTAssertEqual(plan.extra.count, 20)
        XCTAssertTrue(Set(plan.full).isDisjoint(with: plan.extra))
        XCTAssertTrue(plan.full.contains(999), "the marked still is in the request that answers the whole form")
        let fullTimes = plan.full.compactMap { k in frames.first { $0.index == k }?.time }
        XCTAssertTrue(fullTimes.contains { $0 < 40 } && fullTimes.contains { $0 >= 100 }, "both visits in the first request")
        let extraTimes = plan.extra.compactMap { k in frames.first { $0.index == k }?.time }
        XCTAssertTrue(extraTimes.contains { $0 < 40 } && extraTimes.contains { $0 >= 100 }, "and in the second")
        // Never more than two requests, however long the footage.
        let huge = FrameSampling.areaRead(footage(400), cap: 40)
        XCTAssertLessThanOrEqual(huge.full.count, 20)
        XCTAssertLessThanOrEqual(huge.extra.count, 20)
    }

    func testWithManyAreasNoAreaGetsASecondRequest() {
        let cap = FrameSampling.perRoom(filmedRooms: 30)
        let plan = FrameSampling.areaRead(footage(120), cap: cap)
        XCTAssertLessThanOrEqual(plan.full.count, cap)
        XCTAssertTrue(plan.extra.isEmpty)
    }

    func testStillsThePhoneThoughtUnusualAreReadToo() {
        let frames = footage(60)
        // Two stills next to each other that an even spread of 20 would step over.
        let odd: Set<Int> = [13, 14]
        let plain = Set(FrameSampling.sample(frames, cap: 20))
        XCTAssertFalse(odd.isSubset(of: plain))
        let picked = FrameSampling.sample(frames, cap: 20, prefer: odd)
        XCTAssertEqual(picked.count, 20)
        XCTAssertTrue(odd.isSubset(of: Set(picked)))
        // Never more than a quarter of the cap: the footage is still read from start to end.
        let all = Set(frames.map(\.index))
        let mostly = FrameSampling.sample(frames, cap: 20, prefer: all)
        let times = mostly.compactMap { k in frames.first { $0.index == k }?.time }
        XCTAssertEqual(mostly.count, 20)
        XCTAssertLessThan(times.first ?? 99, 3)
        XCTAssertGreaterThan(times.last ?? 0, 55)
    }

    // MARK: The short reply

    let compact = """
    ```json
    {"f": [{"i": "Walls", "c": 1, "u": 0, "d": ["scuff"], "n": "Scuff near the door frame.", "p": [2, 1], "b": {"2": [10, 20, 30, 40], "1": [0, 0, 50, 50]}},
           {"i": "Ceiling", "c": 1, "u": 1, "p": [3]},
           {"i": "Light fittings", "c": 1, "u": 1, "w": 1, "p": [3], "b": {"3": [40, 5, 10, 8]}, "lo": 1}],
     "ns": ["Blinds"],
     "a": ["Dishwasher"],
     "o": {"c": 1, "u": 0, "n": "Clean, one scuffed wall"},
     "sa": [{"p": 3, "l": "hallway ceiling", "b": [45, 2, 6, 5], "on": 1}],
     "me": [{"t": "water", "p": 1, "r": "01234.5", "su": 0}],
     "ap": [{"t": "oven", "fu": "gas", "pl": "under the cooktop", "p": 2, "b": [20, 50, 40, 40], "ps": 1, "pp": [3], "pb": {"3": [30, 60, 20, 10]}, "br": "Chef", "ur": ["serial"], "co": "fair"}]}
    ```
    """
    let items = ["Walls", "Ceiling", "Light fittings", "Blinds", "Dishwasher"]
    let photos = [100, 101, 102]

    func testShortRepliesAreReadLikeLongOnes() {
        let found = FindingParser.findings(from: compact, room: "Kitchen", items: items, photoIndexes: photos)
        XCTAssertEqual(found.map(\.item), ["Walls", "Ceiling", "Light fittings"], "rows not seen give no finding")
        let walls = found[0]
        XCTAssertEqual(walls.clean, true)
        XCTAssertEqual(walls.undamaged, false)
        XCTAssertEqual(walls.defects, ["scuff"])
        XCTAssertEqual(walls.comment?.hasPrefix("Scuff near the door frame"), true)
        XCTAssertEqual(walls.frameIndex, 101)
        XCTAssertEqual(walls.frames, [101, 100])
        XCTAssertEqual(walls.box ?? [], [0.1, 0.2, 0.3, 0.4])
        XCTAssertEqual(Set((walls.itemBoxes ?? []).map(\.frame)), [100, 101])
        // Ticks only: no comment, nothing made up.
        let ceiling = found[1]
        XCTAssertEqual(ceiling.clean, true)
        XCTAssertEqual(ceiling.undamaged, true)
        XCTAssertNil(ceiling.comment)
        XCTAssertEqual(ceiling.frameIndex, 102)
        XCTAssertEqual(found[2].lowConfidence, true)
        XCTAssertEqual(found[2].working, true)

        let impression = FindingParser.impression(from: compact, items: items)
        XCTAssertEqual(impression?.absent, ["Dishwasher"])
        XCTAssertEqual(impression?.clean, true)
        XCTAssertEqual(impression?.undamaged, false)
        XCTAssertEqual(impression?.comment, "Clean, one scuffed wall")

        let safety = FindingParser.safety(from: compact, room: "Kitchen", photoIndexes: photos)
        XCTAssertEqual(safety.count, 2)
        XCTAssertEqual(safety[0].kind, .smokeAlarm)
        XCTAssertEqual(safety[0].frameIndex, 102)
        XCTAssertEqual(safety[0].lightOn, true)
        XCTAssertTrue(safety[0].sure)
        XCTAssertEqual(safety[0].box ?? [], [0.45, 0.02, 0.06, 0.05])
        XCTAssertEqual(safety[1].reading, "01234.5")
        XCTAssertFalse(safety[1].sure)

        let appliances = FindingParser.appliances(from: compact, room: "Kitchen", photoIndexes: photos)
        XCTAssertEqual(appliances.count, 1)
        XCTAssertEqual(appliances[0].frameIndex, 101)
        XCTAssertEqual(appliances[0].plateFrames, [102])
        XCTAssertEqual(appliances[0].plateBoxes[102] ?? [], [0.3, 0.6, 0.2, 0.1])
        XCTAssertEqual(appliances[0].brand.trimmed, "Chef")
        XCTAssertTrue(appliances[0].serial.isNotReadable)
        XCTAssertEqual(appliances[0].condition, "Fair")
    }

    func testLongRepliesAreReadAsBefore() {
        let long = """
        {"findings": [{"item": "Walls", "seen": true, "present": true, "clean": true, "undamaged": true, "comment": "Walls appear clean and in good condition.", "frameIndex": 1, "photos": [1], "box": [0.1, 0.1, 0.5, 0.5]}],
         "overall": {"clean": true, "undamaged": true, "comment": ""}, "absent": []}
        """
        XCTAssertEqual(FindingParser.expandCompact(long), long)
        let found = FindingParser.findings(from: long, room: "Kitchen", items: items, photoIndexes: photos)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].frameIndex, 100)
        XCTAssertEqual(found[0].box ?? [], [0.1, 0.1, 0.5, 0.5])
        // A list reply (an older shape) is left as it was too.
        XCTAssertEqual(FindingParser.expandCompact("[{\"item\": \"Walls\"}]"), "[{\"item\": \"Walls\"}]")
    }

    // MARK: Close-ups from the stills beside the ones read

    func still(_ i: Int, _ t: Double, room: String = "Kitchen", level: Int? = 0, hash: UInt64? = nil) -> NeighbourShots.Still {
        NeighbourShots.Still(index: i, time: t, room: room, level: level, hash: hash)
    }

    func testAStillBesideAReadOneTakesTheSameBox() {
        let stills = [still(1, 0), still(2, 1.25), still(3, 2.5), still(4, 3.75), still(5, 5.0, room: "Lounge room")]
        let boxes = [FrameBox(frame: 3, box: [0.4, 0.4, 0.1, 0.1])]
        let out = NeighbourShots.extend(boxes, stills: stills, read: [1, 3, 5])
        XCTAssertEqual(out.first, boxes[0], "the AI's own boxes first")
        XCTAssertEqual(out.map(\.frame), [3, 2, 4], "the unread stills either side; never one read, never far off")
        XCTAssertTrue(out.allSatisfy { $0.sure })
        let grown = out[1].box
        XCTAssertLessThan(grown[0], 0.4)
        XCTAssertGreaterThan(grown[2], 0.1)
        // An unsure box stays unsure on its neighbour.
        let unsure = NeighbourShots.extend([FrameBox(frame: 3, box: [0.4, 0.4, 0.1, 0.1], sure: false)], stills: stills, read: [3])
        XCTAssertTrue(unsure.allSatisfy { !$0.sure })
    }

    func testNoBoxCrossesIntoAnotherRoomLevelOrView() {
        let boxes = [FrameBox(frame: 1, box: [0.4, 0.4, 0.1, 0.1])]
        // Another room a moment later.
        XCTAssertEqual(NeighbourShots.extend(boxes, stills: [still(1, 0), still(2, 1.25, room: "Hall")], read: [1]).count, 1)
        // Another floor (on the stairs).
        XCTAssertEqual(NeighbourShots.extend(boxes, stills: [still(1, 0), still(2, 1.25, level: 1)], read: [1]).count, 1)
        // The picture changed a lot: the camera turned.
        let turned = [still(1, 0, hash: 0), still(2, 1.25, hash: UInt64.max)]
        XCTAssertEqual(NeighbourShots.extend(boxes, stills: turned, read: [1]).count, 1)
        let steady = [still(1, 0, hash: 0), still(2, 1.25, hash: 0b1111)]
        XCTAssertEqual(NeighbourShots.extend(boxes, stills: steady, read: [1]).count, 2)
        // The tracked camera walked half a metre, or turned 20 degrees.
        var a = still(1, 0), b = still(2, 1.25)
        a.position = Vec3(0, 1.4, 0)
        b.position = Vec3(0.5, 1.4, 0)
        XCTAssertEqual(NeighbourShots.extend(boxes, stills: [a, b], read: [1]).count, 1)
        b.position = Vec3(0.05, 1.4, 0)
        a.facing = Vec3(0, 0, 1)
        b.facing = Vec3(sin(20 * Double.pi / 180), 0, cos(20 * Double.pi / 180))
        XCTAssertEqual(NeighbourShots.extend(boxes, stills: [a, b], read: [1]).count, 1)
        b.facing = Vec3(sin(3 * Double.pi / 180), 0, cos(3 * Double.pi / 180))
        XCTAssertEqual(NeighbourShots.extend(boxes, stills: [a, b], read: [1]).count, 2)
        // Too long after.
        XCTAssertEqual(NeighbourShots.extend(boxes, stills: [still(1, 0), still(2, 2.5)], read: [1]).count, 1)
    }

    // MARK: Busy

    func testBusyRequestsWaitBrieflyAndLonger() {
        XCTAssertEqual(BusyRetry.delay(afterAttempt: 1), 2)
        XCTAssertEqual(BusyRetry.delay(afterAttempt: 2), 4)
        XCTAssertEqual(BusyRetry.delay(afterAttempt: 3), 8)
        XCTAssertEqual(BusyRetry.delay(afterAttempt: 9), 8)
        XCTAssertEqual(BusyRetry.delay(afterAttempt: 1, retryAfter: 12), 12)
        XCTAssertEqual(BusyRetry.delay(afterAttempt: 1, retryAfter: 600), 20)
        XCTAssertEqual(BusyRetry.delay(afterAttempt: 1, spread: 0.5), 2.5)
        XCTAssertGreaterThanOrEqual(BusyRetry.attempts, 3)
    }

    // MARK: The progress ring

    func testTheRingReadsOldAndNewWords() {
        XCTAssertEqual(ProgressWords.fraction(for: "Read 3 of 12 batches across 6 rooms…") ?? 0, 0.25 + 0.70 * 0.25, accuracy: 0.001)
        XCTAssertEqual(ProgressWords.fraction(for: "Read 11 of 11 areas…") ?? 0, 0.95, accuracy: 0.001)
        XCTAssertEqual(ProgressWords.fraction(for: "Reading the kitchen: room 2 of 6…") ?? 0, 0.25 + 0.70 / 6, accuracy: 0.001)
        XCTAssertEqual(ProgressWords.fraction(for: "Sorting the video into rooms…") ?? 0, 0.15, accuracy: 0.001)
        XCTAssertEqual(ProgressWords.fraction(for: "Sorting the video into rooms: 11 of 22 parts…") ?? 0, 0.20, accuracy: 0.001)
        XCTAssertEqual(ProgressWords.fraction(for: "Choosing a photo for every row…") ?? 0, 0.95, accuracy: 0.001)
        XCTAssertNil(ProgressWords.fraction(for: "Reading the appliance plates…"))
        let line = ProgressWords.readingLine(areas: 11, done: 3, share: 0.456)
        XCTAssertEqual(line, "Reading 11 areas at once: 3 done (45%)…")
        XCTAssertEqual(ProgressWords.fraction(for: line) ?? 0, 0.25 + 0.70 * 0.45, accuracy: 0.001)
        XCTAssertEqual(ProgressWords.readingLine(areas: 1, done: 0, share: 0), "Reading 1 area at once: 0 done (0%)…")
    }

    func testTheRingMovesWhileEveryAreaIsStillOut() {
        // Eleven areas sent at once; none has answered yet, but time passes.
        var last = -1.0
        for second in stride(from: 0.0, through: 180, by: 3) {
            let share = ProgressWords.readingShare(done: 0, total: 11, elapsed: second)
            XCTAssertGreaterThanOrEqual(share, last)
            XCTAssertLessThan(share, 0.9, "never looks finished before it is")
            last = share
        }
        XCTAssertGreaterThan(ProgressWords.readingShare(done: 0, total: 11, elapsed: 30), 0.3)
        // Answers move it on, and it is full only when every request is in.
        XCTAssertGreaterThan(ProgressWords.readingShare(done: 6, total: 11, elapsed: 60),
                             ProgressWords.readingShare(done: 0, total: 11, elapsed: 60))
        XCTAssertLessThan(ProgressWords.readingShare(done: 10, total: 11, elapsed: 600), 1)
        XCTAssertEqual(ProgressWords.readingShare(done: 11, total: 11, elapsed: 60), 1)
    }
}
