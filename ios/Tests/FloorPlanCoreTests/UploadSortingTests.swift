import XCTest
@testable import FloorPlanCore

/// An uploaded video of commercial premises sorted into the report's areas (164A Belmore Rd, 11 Dec:
/// 7 min 15 s of footage, a still every 1.25 s; the report came back with photos from only the first
/// and last seconds, and offices, a meeting room, the kitchenette and the amenities blank).
final class UploadSortingTests: XCTestCase {
    /// What the sorter said, stretch by stretch, as that video shows: time ranges in seconds.
    private let walk: [(from: Double, to: Double, label: String, floor: String?, things: [String])] = [
        (0, 30, "Reception", nil, []),
        (30, 75, "Open office", nil, ["desk"]),
        (75, 100, "Glass meeting room", nil, []),
        (100, 115, "Store room", nil, []),
        (115, 125, "Stairs", nil, []),
        (125, 170, "Private office", "first", ["desk"]),
        (170, 240, "Male toilet", nil, ["toilet"]),
        (240, 300, "Shower room", nil, ["shower"]),
        (300, 345, "Kitchen", nil, ["stove", "rangehood"]),
        (345, 420, "Upstairs open office", nil, ["desk"]),
        (420, 428, "Stairs", nil, []),
        (428, 435.1, "Open plan", nil, []),
    ]

    private struct Still { var index: Int; var time: Double; var label: PhotoLabel? }

    private func stills(failing: ClosedRange<Double>? = nil) -> [Still] {
        var out: [Still] = []
        var t = 0.0
        var i = 0
        while t < 435 {
            let part = walk.first { t >= $0.from && t < $0.to }!
            let failed = failing.map { $0.contains(t) } ?? false
            out.append(Still(index: i, time: t, label: failed ? nil : PhotoLabel(room: part.label, view: "wide", things: part.things, floor: part.floor)))
            t += FrameSampling.keyFrameEvery
            i += 1
        }
        return out
    }

    /// The stills put into the report's areas, as `InspectionAnalysis.placeInRooms` does for an
    /// uploaded video: each still's room is the phone's guess (Reception, then General once it saw the
    /// sky through the shopfront), nothing picked by hand, the sorter's labels with their floor.
    private func sort(_ list: [Still], report: inout ConditionReport) -> [String] {
        let filmed = list.map { $0.time < 27 ? "Reception" : "General" }
        return report.frameRooms(filmed: filmed, chosen: list.map { _ in false },
                                 labels: list.map { $0.label?.roomWithFloor }, things: list.map { $0.label?.things ?? [] }, byFloor: true)
    }

    private func areas(_ names: [String], _ list: [Still]) -> [String: [Double]] {
        var out: [String: [Double]] = [:]
        for (k, n) in names.enumerated() { out[n, default: []].append(list[k].time) }
        return out
    }

    func testTheSortersWordsLandOnTheCommercialAreas() {
        let r = ConditionReport.commercialReport(kind: .ingoing, address: "164A Belmore Rd")
        func area(_ label: String) -> String? { r.matchRoom(named: label).map { r.rooms[$0].name } }
        XCTAssertEqual(area("Kitchen"), "Kitchenette")
        XCTAssertEqual(area("Staff kitchen"), "Kitchenette")
        XCTAssertEqual(area("Male toilet"), "Amenities")
        XCTAssertEqual(area("Bathroom"), "Amenities")
        XCTAssertEqual(area("Shower"), "Amenities")
        XCTAssertEqual(area("WC"), "Amenities")
        XCTAssertEqual(area("Office"), "Offices")
        XCTAssertEqual(area("Private office"), "Offices")
        XCTAssertEqual(area("Meeting room"), "Meeting rooms")
        XCTAssertEqual(area("Boardroom"), "Meeting rooms")
        XCTAssertEqual(area("Conference room"), "Meeting rooms")
        XCTAssertEqual(area("Workspace"), "Open plan")
        XCTAssertEqual(area("Upstairs open office"), "Open plan", "open office outweighs office")
        XCTAssertEqual(area("Office kitchen"), "Kitchenette")
        XCTAssertEqual(area("Entry"), "Reception")
        XCTAssertEqual(area("Shopfront"), "External / signage")
        XCTAssertEqual(area("Front exterior"), "External / signage", "outside is the shopfront, never General")
        XCTAssertEqual(area("Server room"), "Comms room")
        XCTAssertEqual(area("Storage"), "Store")
        XCTAssertNil(area("Stairs"), "the form has no stairs: an area of its own")
        XCTAssertNil(area("Unknown"))
        // The sorter is never offered General.
        XCTAssertFalse(RoomMatcher.sortingNames(r.rooms.map(\.name)).contains("General"))
        // A home is matched as before.
        let home = ConditionReport(kind: .ingoing, address: "8 Short St")
        XCTAssertEqual(home.matchRoom(named: "Outside").map { home.rooms[$0].name }, "General")
        XCTAssertEqual(home.matchRoom(named: "Living room").map { home.rooms[$0].name }, "Lounge room")
        XCTAssertFalse(CommercialAreas.looksCommercial(home.rooms.map(\.name)))
        XCTAssertTrue(CommercialAreas.looksCommercial(r.rooms.map(\.name)))
    }

    func testEveryAreaFilmedGetsItsStillsAndIsReadNothingInGeneral() {
        var r = ConditionReport.commercialReport(kind: .ingoing, address: "164A Belmore Rd")
        let list = stills()
        let names = sort(list, report: &r)
        let by = areas(names, list)
        XCTAssertNil(by["General"], "nothing filmed is put in General")
        XCTAssertFalse((by["Reception"] ?? []).contains { t in t > 40 }, "Reception keeps only the entry")
        // Each place filmed is in its own area, across all of its footage.
        func span(_ area: String) -> ClosedRange<Double>? {
            guard let t = by[area], let a = t.min(), let b = t.max() else { return nil }
            return a...b
        }
        XCTAssertEqual(span("Kitchenette").map { $0.lowerBound >= 299 && $0.upperBound < 345 }, true)
        XCTAssertEqual(span("Amenities").map { $0.lowerBound >= 169 && $0.upperBound < 300 }, true, "toilet and shower are Amenities")
        XCTAssertEqual(span("Offices").map { $0.lowerBound >= 124 && $0.upperBound < 170 }, true)
        XCTAssertEqual(span("Meeting rooms").map { $0.lowerBound >= 74 && $0.upperBound < 100 }, true)
        XCTAssertNotNil(span("Store"))
        XCTAssertNotNil(span("Stairs"), "the stairs are an area of their own")
        XCTAssertTrue(r.rooms.contains { $0.name == "Stairs" && $0.items.contains { $0.name == "balustrade/handrails" } })
        // Open plan downstairs and up are two areas.
        let ground = CommercialAreas.name("Open plan", floor: 0), first = CommercialAreas.name("Open plan", floor: 1)
        XCTAssertEqual(ground, "Open plan \u{2013} Ground floor")
        XCTAssertEqual(span(first).map { $0.lowerBound >= 344 && $0.upperBound < 420 }, true)
        XCTAssertEqual(by[ground]?.contains { $0 < 75 }, true)
        XCTAssertEqual(by[ground]?.contains { $0 > 428 }, true, "back down the stairs is the ground floor again")
        XCTAssertFalse(r.rooms.contains { $0.name == "Open plan" })
        XCTAssertEqual(r.rooms.firstIndex { $0.name == first }, (r.rooms.firstIndex { $0.name == ground } ?? -9) + 1)
        XCTAssertEqual(r.rooms.first { $0.name == first }?.items.map(\.name), r.rooms.first { $0.name == ground }?.items.map(\.name))
        // No area is left out: every one with stills is read in one go.
        let frames = list.indices.map { (index: list[$0].index, time: list[$0].time, room: names[$0]) }
        var counts: [(room: String, stills: Int)] = []
        for room in r.rooms { counts.append((room.name, frames.filter { $0.room == room.name }.count)) }
        let filmedAreas = counts.filter { $0.stills > 0 }
        XCTAssertEqual(filmedAreas.count, 9)
        let plan = ConditionReport.roomsWithinBudget(counts, perRoom: FrameSampling.perRoom(filmedRooms: filmedAreas.count),
                                                     budget: FrameSampling.budget)
        XCTAssertEqual(plan.unread, [])
        XCTAssertEqual(Set(plan.read), Set(filmedAreas.map(\.room)))
    }

    func testTheStillsReadComeFromTheWholeVideoNotItsFirstAndLastSeconds() {
        var r = ConditionReport.commercialReport(kind: .ingoing, address: "164A Belmore Rd")
        let list = stills()
        let names = sort(list, report: &r)
        let filmed = Set(names).count
        let perRoom = FrameSampling.perRoom(filmedRooms: filmed)
        var read: [Double] = []
        for room in Set(names) {
            let mine = list.indices.filter { names[$0] == room }.map { (index: list[$0].index, time: list[$0].time, marked: false) }
            let picked = FrameSampling.areaRead(mine, cap: perRoom)
            let times = (picked.full + picked.extra).compactMap { i in list.first { $0.index == i }?.time }
            XCTAssertFalse(times.isEmpty, "\(room) is read")
            // Spread through all of the area's footage: its first and last moments both near a still read.
            if let a = mine.map(\.time).min(), let b = mine.map(\.time).max(), let lo = times.min(), let hi = times.max() {
                XCTAssertLessThanOrEqual(lo - a, 6, room)
                XCTAssertLessThanOrEqual(b - hi, 6, room)
            }
            read += times
        }
        // Every minute of the video has stills read; none of it goes unread.
        for minute in 0..<7 {
            let from = Double(minute) * 60
            XCTAssertTrue(read.contains { $0 >= from && $0 < from + 60 }, "minute \(minute)")
        }
        XCTAssertGreaterThan(read.filter { $0 > 40 && $0 < 400 }.count, read.count * 2 / 3, "most stills read are from the middle")
    }

    func testAStretchTheSorterCouldNotReadIsSharedNotDumpedInGeneral() {
        var r = ConditionReport.commercialReport(kind: .ingoing, address: "164A Belmore Rd")
        // Its requests for 1:40 to 5:00 failed: no labels there, the phone's own guess is "General".
        let list = stills(failing: 100...300)
        let names = sort(list, report: &r)
        XCTAssertFalse(names.contains("General"))
        let middle = list.indices.filter { list[$0].time >= 100 && list[$0].time <= 300 }
        XCTAssertEqual(names[middle.first! - 1], "Meeting rooms")
        XCTAssertEqual(names[middle.last! + 1], "Kitchenette")
        let before = middle.filter { names[$0] == names[middle.first! - 1] }.count
        XCTAssertGreaterThan(before, middle.count / 3)
        XCTAssertLessThan(before, middle.count * 2 / 3, "half to the area before, half to the area after")
        // A short gap (a doorway) still takes the area before it.
        let filled = RoomGaps.fill(["Kitchen", "Unknown", "Unknown", "Lounge room"], fallback: ["a", "b", "c", "d"], sorted: true)
        XCTAssertEqual(filled, ["Kitchen", "Kitchen", "Kitchen", "Lounge room"])
        let long = RoomGaps.fill(["A"] + Array(repeating: "Unknown", count: 10) + ["B"], fallback: Array(repeating: "x", count: 12), sorted: true)
        XCTAssertEqual(long, ["A"] + Array(repeating: "A", count: 5) + Array(repeating: "B", count: 5) + ["B"])
        // Without the sorter, the room the phone was in stands as before.
        XCTAssertEqual(RoomGaps.fill(["Unknown", "Unknown"], fallback: ["Kitchen", "Kitchen"], sorted: false), ["Kitchen", "Kitchen"])
    }

    func testAreasNotFilmedAreOneLineAndOneTapToRemove() {
        var r = ConditionReport.commercialReport(kind: .ingoing, address: "164A Belmore Rd")
        let list = stills()
        let names = sort(list, report: &r)
        let marked = r.markNotFilmed(filmed: Set(names))
        XCTAssertEqual(Set(marked), ["Comms room", "External / signage"])
        XCTAssertFalse(marked.contains("General"), "a section of the whole building")
        XCTAssertFalse(marked.contains("Fire and services"))
        let comms = r.rooms.first { $0.name == "Comms room" }!
        XCTAssertTrue(r.isNotFilmed(comms))
        XCTAssertTrue(r.roomIsSettled(comms), "not counted as rows left to do")
        XCTAssertFalse(r.applicableRooms.contains { $0.id == comms.id })
        // Anything filled in on it brings its rows back.
        var touched = r
        let c = touched.rooms.firstIndex { $0.id == comms.id }!
        touched.rooms[c].items[0].start.clean = .yes
        XCTAssertFalse(touched.isNotFilmed(touched.rooms[c]))
        // Tap to add.
        var added = r
        added.setNotFilmed(false, room: comms.id)
        XCTAssertFalse(added.isNotFilmed(comms))
        // One go takes them all off.
        let before = r.rooms.count
        XCTAssertEqual(r.removeNotFilmed(), 2)
        XCTAssertEqual(r.rooms.count, before - 2)
        XCTAssertNil(r.edge?.notFilmedRooms)
    }

    func testAppliancesGoUnderTheAreaTheyWereSeenIn() {
        var r = ConditionReport.commercialReport(kind: .ingoing, address: "164A Belmore Rd")
        let list = stills()
        let names = sort(list, report: &r)
        var areaOf: [Int: String] = [:]
        for (k, s) in list.enumerated() { areaOf[s.index] = names[k] }
        let ovenStill = list.first { $0.time >= 308 }!.index
        // Read under General (as on 11 Dec), seen in a kitchen still: the Kitchenette.
        let oven = ApplianceSighting(kind: .oven, room: "General", frameIndex: ovenStill)
        XCTAssertEqual(r.applianceArea(oven, stillAreas: areaOf), "Kitchenette")
        // A cooktop read under General with no still known still goes to the kitchen.
        XCTAssertEqual(r.applianceArea(ApplianceSighting(kind: .cooktop, room: "General"), stillAreas: [:]), "Kitchenette")
        // An air conditioner stays where it was seen.
        let ac = ApplianceSighting(kind: .splitAirCon, room: "Store", frameIndex: list.first { $0.time >= 150 }!.index)
        XCTAssertEqual(r.applianceArea(ac, stillAreas: areaOf), "Offices")
    }

    func testFloorWordsAndTheSortersFloor() {
        XCTAssertEqual(CommercialAreas.floor(of: "Upstairs open office"), 1)
        XCTAssertEqual(CommercialAreas.floor(of: "Ground floor reception"), 0)
        XCTAssertEqual(CommercialAreas.floor(of: "Level 2 office"), 2)
        XCTAssertNil(CommercialAreas.floor(of: "Open plan"))
        XCTAssertEqual(PhotoLabel(room: "Open plan", floor: "first").roomWithFloor, "Open plan \u{2013} first floor")
        XCTAssertEqual(PhotoLabel(room: "Upstairs office", floor: "first").roomWithFloor, "Upstairs office", "already says its floor")
        XCTAssertEqual(PhotoLabel(room: "Kitchen").roomWithFloor, "Kitchen")
        let parsed = FindingParser.photoLabels(from: #"[{"photo": 1, "room": "Open plan", "view": "wide", "floor": "first", "things": ["desk"]}]"#)
        XCTAssertEqual(parsed[1]?.floor, "first")
    }

    func testAHomeIsSortedAsBefore() {
        var r = ConditionReport(kind: .ingoing, address: "8 Short St")
        let labels: [String?] = ["Kitchen", "Kitchen", "Kitchen", "Living room", "Living room", "Living room"]
        let got = r.frameRooms(filmed: Array(repeating: "Kitchen", count: 6), chosen: Array(repeating: false, count: 6), labels: labels)
        XCTAssertEqual(got, ["Kitchen", "Kitchen", "Kitchen", "Lounge room", "Lounge room", "Lounge room"])
        XCTAssertFalse(r.rooms.contains { $0.name.contains("\u{2013}") }, "no floors split on a home")
    }
}
