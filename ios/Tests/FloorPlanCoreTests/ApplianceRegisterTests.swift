import XCTest
@testable import FloorPlanCore

/// The appliance register: matching units between inspections, ages and "how long ago" from what
/// the plates and tags say, never keeping a guessed serial, and old reports still opening.
final class ApplianceRegisterTests: XCTestCase {
    func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        var c = DateComponents()
        c.year = y
        c.month = m
        c.day = d
        c.hour = 12
        return Calendar(identifier: .gregorian).date(from: c)!
    }

    var today: Date { day(2026, 12, 10) }

    func oven(serial: String = "", brand: String = "Chef", model: String = "CFG503", room: String = "Kitchen", made: String = "") -> ApplianceRecord {
        ApplianceRecord(kind: .oven, brand: PlateField(brand, source: .plate), model: PlateField(model, source: .plate),
                        serial: PlateField(serial, source: serial.isEmpty ? nil : .plate),
                        made: PlateField(made, source: made.isEmpty ? nil : .plate), location: room)
    }

    // MARK: Matching

    func testSerialMatchesAfterNormalising() {
        XCTAssertEqual(ApplianceMatch.normalisedSerial("ab-12 O3/4"), "AB12034")
        let then = oven(serial: "WF0-123 456")
        let now = oven(serial: "wfo123456")
        let lines = ApplianceMatch.compare(current: [now], baseline: [then])
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].status, .sameUnit)
        XCTAssertEqual(lines[0].basis, .serial)
    }

    func testDifferentSerialIsReplaced() {
        let lines = ApplianceMatch.compare(current: [oven(serial: "NEW999", model: "CFG503")], baseline: [oven(serial: "OLD111", model: "CFG503")])
        XCTAssertEqual(lines.map(\.status), [.replaced])
    }

    func testFallsBackToBrandModelAndLocation() {
        let then = oven(serial: "", model: "WFE914SA")
        var now = oven(serial: "", model: "WFE 914SA")
        now.serial = .notReadable
        let lines = ApplianceMatch.compare(current: [now], baseline: [then])
        XCTAssertEqual(lines[0].status, .sameUnit)
        XCTAssertEqual(lines[0].basis, .model)

        let other = ApplianceMatch.compare(current: [oven(model: "ABC1")], baseline: [oven(model: "XYZ2")])
        XCTAssertEqual(other[0].status, .replaced)
        let brand = ApplianceMatch.compare(current: [oven(brand: "Bosch", model: "")], baseline: [oven(brand: "Chef", model: "")])
        XCTAssertEqual(brand[0].status, .replaced)
    }

    func testNothingReadableIsNotConfirmed() {
        let a = ApplianceRecord(kind: .hotWater, location: "Laundry")
        let b = ApplianceRecord(kind: .hotWater, location: "Laundry")
        XCTAssertEqual(ApplianceMatch.compare(current: [a], baseline: [b])[0].status, .unconfirmed)
    }

    func testMissingAndNew() {
        let dishwasher = ApplianceRecord(kind: .dishwasher, location: "Kitchen")
        let rangehood = ApplianceRecord(kind: .rangehood, location: "Kitchen")
        let lines = ApplianceMatch.compare(current: [rangehood], baseline: [dishwasher])
        XCTAssertEqual(lines.map(\.status), [.new, .missing])
        XCTAssertEqual(lines[1].baseline?.id, dishwasher.id)
    }

    func testTwoSplitSystemsPairByRoom() {
        let b1 = ApplianceRecord(kind: .splitAirCon, brand: PlateField("Daikin", source: .plate), location: "Bedroom 1")
        let b2 = ApplianceRecord(kind: .splitAirCon, brand: PlateField("Daikin", source: .plate), location: "Lounge room")
        let now = ApplianceRecord(kind: .splitAirCon, brand: PlateField("Mitsubishi", source: .typed), location: "Lounge room")
        let lines = ApplianceMatch.compare(current: [now], baseline: [b1, b2])
        XCTAssertEqual(lines[0].baseline?.id, b2.id)
        XCTAssertEqual(lines[0].status, .replaced)
        XCTAssertEqual(lines[1].status, .missing)
    }

    func testOutgoingComparesWithTheIngoingRegister() {
        var ingoing = ConditionReport(kind: .ingoing, address: "14 Short St Waterloo", now: day(2024, 3, 12))
        ingoing.appliances = [oven(serial: "A1B2C3", made: "2005")]
        var outgoing = ConditionReport.outgoing(from: ingoing, now: today)
        XCTAssertNil(outgoing.appliances, "the register is what is seen now")
        XCTAssertEqual(outgoing.applianceBaseline?.reportID, ingoing.id)
        outgoing.appliances = [oven(serial: "A1B2C3")]
        let line = outgoing.applianceLines[0]
        XCTAssertEqual(line.status, .sameUnit)
        XCTAssertTrue(outgoing.applianceStatusText(line).contains("12 Mar 2024"))
        XCTAssertTrue(outgoing.applianceStatusText(line).contains("serial matches"))
    }

    func testPeriodicFindsTheIngoingForItsAddress() {
        let ingoing = ConditionReport(kind: .ingoing, address: "14 Short Street, Waterloo NSW 2017", now: day(2024, 3, 12))
        let elsewhere = ConditionReport(kind: .ingoing, address: "16 Short Street, Waterloo NSW 2017", now: day(2025, 1, 1))
        var periodic = ConditionReport(kind: .periodic, address: "14 short st waterloo", now: today)
        XCTAssertEqual(periodic.applianceBaselineSource(among: [elsewhere, ingoing, periodic])?.id, ingoing.id)
        XCTAssertTrue(periodic.refreshApplianceBaseline(among: [elsewhere, ingoing], now: today))
        XCTAssertFalse(periodic.refreshApplianceBaseline(among: [elsewhere, ingoing], now: today))
        XCTAssertNil(ingoing.applianceBaselineSource(among: [ingoing]))
    }

    // MARK: Ages and dates

    func testAgeFromManufactureDate() {
        XCTAssertEqual(oven(made: "2005").madeText(asOf: today), "Made 2005 · 21 years old")
        XCTAssertEqual(oven(made: "MFD 2005.03").madeText(asOf: today), "Made Mar 2005 · 21 years old")
        XCTAssertEqual(oven(made: "01/2026").madeText(asOf: today), "Made Jan 2026 · under a year old")
        XCTAssertEqual(oven(made: "12/2025").madeText(asOf: today), "Made Dec 2025 · 1 year old")
        XCTAssertEqual(oven(made: "11/2025").madeText(asOf: today), "Made Nov 2025 · 1 year old")
        XCTAssertEqual(oven(made: "0512").madeText(asOf: today), "Made: 0512 (date code)")
        var unread = oven()
        unread.made = .notReadable
        XCTAssertEqual(unread.madeText(asOf: today), "Made: not readable")
        XCTAssertEqual(oven().madeText(asOf: today), "")
    }

    func testPlateDates() {
        XCTAssertEqual(ApplianceDates.parse("12/03/2023", asOf: today), PlateDate(year: 2023, month: 3))
        XCTAssertEqual(ApplianceDates.parse("2023-03", asOf: today), PlateDate(year: 2023, month: 3))
        XCTAssertEqual(ApplianceDates.parse("March 2023", asOf: today), PlateDate(year: 2023, month: 3))
        XCTAssertEqual(ApplianceDates.parse("2023", asOf: today), PlateDate(year: 2023, month: nil))
        XCTAssertNil(ApplianceDates.parse("03/05", asOf: today), "a two-digit year is never guessed")
        XCTAssertNil(ApplianceDates.parse("2091", asOf: today))
    }

    func testServiceAndSafetyCheckHowLongAgo() {
        var r = ApplianceRecord(kind: .hotWater)
        XCTAssertEqual(r.serviceText(asOf: today), "No service record seen")
        XCTAssertEqual(r.safetyText(asOf: today), "No safety check sticker seen")
        r.lastService = PlateField("03/2025", source: .plate)
        r.serviceBy = PlateField("ABC Plumbing", source: .plate)
        XCTAssertEqual(r.serviceText(asOf: today), "Serviced Mar 2025 · 1 yr 9 mo ago · by ABC Plumbing")
        r.safetyCheck = PlateField("15/06/2023", source: .plate)
        r.safetyCheckType = "Gas"
        XCTAssertEqual(r.safetyText(asOf: today), "Gas safety check Jun 2023 · 3 yr 6 mo ago")
        r.lastService = PlateField("2024", source: .typed)
        r.serviceBy = PlateField()
        XCTAssertEqual(r.serviceText(asOf: today), "Serviced 2024 · about 2 yr ago")
        r.lastService = PlateField("12/2026", source: .typed)
        XCTAssertEqual(r.serviceText(asOf: today), "Serviced Dec 2026 · this month")
    }

    // MARK: Reading the video

    func testParserNeverKeepsAGuessedSerial() {
        let reply = """
        {"findings": [], "appliances": [
          {"type": "oven", "fuel": "gas", "photo": 1, "plateSeen": true, "plate": {"photos": [2], "boxes": {"2": [0.4, 0.4, 0.2, 0.1]}},
           "brand": "Chef", "model": "CFG503WALP", "serial": "12?456", "made": "2005", "unreadable": [],
           "service": {"date": "03/2023", "by": "ABC Gas"}, "safetyCheck": {"type": "gas", "date": null, "by": null}},
          {"type": "hot water system", "plateSeen": true, "brand": "Rheem", "model": null, "serial": null, "made": null, "unreadable": ["made"]},
          {"type": "toaster"}
        ]}
        """
        let list = FindingParser.appliances(from: reply, room: "Kitchen", photoIndexes: [10, 11])
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list[0].kind, .oven)
        XCTAssertEqual(list[0].fuel, .gas)
        XCTAssertEqual(list[0].frameIndex, 10)
        XCTAssertEqual(list[0].plateFrames, [11])
        XCTAssertNotNil(list[0].plateBoxes[11])
        XCTAssertEqual(list[0].model, PlateField("CFG503WALP", source: .plate))
        XCTAssertTrue(list[0].serial.isNotReadable, "a serial with a guess in it is not readable")
        XCTAssertEqual(list[0].lastService.value, "03/2023")
        XCTAssertEqual(list[0].serviceBy.value, "ABC Gas")
        XCTAssertEqual(list[0].safetyCheckType, "Gas")
        XCTAssertTrue(list[0].safetyCheck.isBlank)
        XCTAssertEqual(list[1].kind, .hotWater)
        XCTAssertTrue(list[1].serial.isNotReadable, "a plate seen with no serial: not readable, never guessed")
        XCTAssertTrue(list[1].made.isNotReadable)
        XCTAssertEqual(list[1].brand.value, "Rheem")
    }

    func testCloseUpReadingWinsAndSightingsMerge() {
        var a = ApplianceSighting(kind: .oven, room: "Kitchen", frameIndex: 3)
        a.brand = PlateField("Chef", source: .plate)
        a.serial = .notReadable
        var b = ApplianceSighting(kind: .oven, room: "Kitchen", plateFrames: [5])
        b.made = PlateField("2005", source: .plate)
        let merged = ApplianceSighting.merge([a, b])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].made.value, "2005")
        XCTAssertEqual(merged[0].plateFrames, [5])
        var m = merged[0]
        var close = PlateReading()
        close.serial = PlateField("WF12345", source: .plate)
        close.made = .notReadable
        m.adopt(close)
        XCTAssertEqual(m.serial.value, "WF12345")
        XCTAssertTrue(m.made.isNotReadable)
        XCTAssertEqual(m.brand.value, "Chef")
    }

    func testApplyingTheVideoNeverReplacesWhatWasTyped() {
        var r = ConditionReport(kind: .ingoing, address: "1 Test St")
        var typed = ApplianceRecord(kind: .oven, location: "Kitchen")
        typed.serial = PlateField("TYPED1", source: .typed)
        r.appliances = [typed]
        var s = ApplianceSighting(kind: .oven, room: "Kitchen", frameIndex: 2)
        s.serial = PlateField("TYPED1", source: .plate)
        s.brand = PlateField("Chef", source: .plate)
        var dish = ApplianceSighting(kind: .dishwasher, room: "Kitchen")
        dish.brand = PlateField("Bosch", source: .plate)
        let added = r.applyAppliances([s, dish], time: { Double($0) }) { _, _, _ in (nil, nil) }
        XCTAssertEqual(added, 1)
        XCTAssertEqual(r.applianceList.count, 2)
        XCTAssertEqual(r.applianceList[0].serial.source, .typed)
        XCTAssertEqual(r.applianceList[0].brand.value, "Chef")
        XCTAssertEqual(r.applianceList[0].time, 2)
        XCTAssertTrue(r.applianceList[1].fromVideo)
    }

    func testReadingLaterKeepsWhatWasTypedMeanwhile() {
        let before = ConditionReport(kind: .ingoing, address: "1 Test St")
        var filled = before
        filled.appliances = [ApplianceRecord(kind: .oven, location: "Kitchen")]
        var current = before
        current.additionalComments = "typed while reading"
        let out = ConditionReport.merging(filled, onto: current, since: before)
        XCTAssertEqual(out.applianceList.count, 1)
        XCTAssertEqual(out.additionalComments, "typed while reading")
    }

    func testSharpestPlateFrame() {
        XCTAssertEqual(ApplianceFrames.sharpest([4, 7, 9], boxed: [4, 7], sharpness: [4: 0.01, 7: 0.05, 9: 0.9]), 7)
        XCTAssertEqual(ApplianceFrames.sharpest([4, 7], boxed: [], sharpness: [:]), 4)
        XCTAssertNil(ApplianceFrames.sharpest([], boxed: [], sharpness: [:]))
        let crop = ApplianceFrames.cropBox([0.9, 0.9, 0.1, 0.1])
        XCTAssertLessThanOrEqual(crop[0] + crop[2], 1.0001)
        XCTAssertLessThanOrEqual(crop[1] + crop[3], 1.0001)
    }

    func testKindsFromWords() {
        XCTAssertEqual(ApplianceKind(word: "washerDryer"), .washingMachine)
        XCTAssertEqual(ApplianceKind(word: "Hot water system"), .hotWater)
        XCTAssertEqual(ApplianceKind(word: "heat pump hot water"), .hotWater)
        XCTAssertEqual(ApplianceKind(word: "stove"), .oven)
        XCTAssertEqual(ApplianceKind(word: "stove top"), .cooktop)
        XCTAssertEqual(ApplianceKind(word: "range_hood"), .rangehood)
        XCTAssertEqual(ApplianceKind(word: "dishwasher"), .dishwasher)
        XCTAssertEqual(ApplianceKind(word: "air_conditioner"), .splitAirCon)
        XCTAssertEqual(ApplianceKind(word: "microwave oven"), .microwave)
        XCTAssertNil(ApplianceKind(word: "sofa"))
    }

    // MARK: The coach

    func testCoachAsksOncePerApplianceInTheRightRooms() {
        var p = ApplianceCuePicker()
        XCTAssertNil(p.update(seen: ["oven"], area: "bedroom", time: 0), "not in a bedroom")
        XCTAssertEqual(p.update(seen: ["oven", "dishwasher"], area: "kitchen", time: 1), .oven)
        XCTAssertEqual(p.update(seen: ["oven", "dishwasher"], area: "kitchen", time: 3), .oven, "held for its four seconds")
        XCTAssertNil(p.update(seen: ["oven", "dishwasher"], area: "kitchen", time: 6), "then quiet")
        XCTAssertNil(p.update(seen: ["oven", "dishwasher"], area: "kitchen", time: 12))
        XCTAssertEqual(p.update(seen: ["oven", "dishwasher"], area: "kitchen", time: 17), .dishwasher)
        XCTAssertNil(p.update(seen: ["oven", "dishwasher", "refrigerator"], area: "kitchen", time: 40), "each asked about once; never the fridge")
        XCTAssertEqual(p.update(seen: [], area: "laundry", time: 60), .hotWater, "a laundry: the hot water system")
        XCTAssertEqual(ApplianceCuePicker.text(.hotWater), "Film the hot water system's sticker, and any service tag")
        XCTAssertEqual(ApplianceCuePicker.text(.oven), "Film the sticker on the oven, and any service tag")
    }

    // MARK: Old reports and the outputs

    func testOldReportWithoutARegisterStillDecodes() throws {
        let r = ConditionReport(kind: .ingoing, address: "1 Test St")
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(r)) as! [String: Any]
        object.removeValue(forKey: "appliances")
        object.removeValue(forKey: "applianceBaseline")
        let data = try JSONSerialization.data(withJSONObject: object)
        let back = try JSONDecoder().decode(ConditionReport.self, from: data)
        XCTAssertNil(back.appliances)
        XCTAssertTrue(back.applianceLines.isEmpty)

        let bare = try JSONDecoder().decode(ApplianceRecord.self, from: Data(#"{"kind": "oven"}"#.utf8))
        XCTAssertEqual(bare.kind, .oven)
        XCTAssertTrue(bare.serial.isBlank)
        let odd = try JSONDecoder().decode(ApplianceRecord.self, from: Data(#"{"kind": "jetpack", "serial": {"value": "X1"}}"#.utf8))
        XCTAssertEqual(odd.kind, .other)
        XCTAssertEqual(odd.serial.value, "X1")
    }

    func testRegisterRoundTripsAndReachesTheWebPage() throws {
        var ingoing = ConditionReport(kind: .ingoing, address: "14 Short St Waterloo", now: day(2024, 3, 12))
        ingoing.appliances = [oven(serial: "A1B2C3", made: "2005")]
        var outgoing = ConditionReport.outgoing(from: ingoing, now: today)
        outgoing.appliances = [oven(serial: "Z9Y8X7")]
        let data = try JSONEncoder().encode(outgoing)
        XCTAssertEqual(try JSONDecoder().decode(ConditionReport.self, from: data), outgoing)

        let e = InspectionExport.make(report: outgoing, property: nil, changes: [], now: today)
        XCTAssertEqual(e.report.appliances?.lines.first?.status, .replaced)
        XCTAssertEqual(e.report.appliances?.lines.first?.ingoing?.madeText, "Made 2005 · 21 years old")
        let html = ReportWebPage.html(e) { _ in nil }
        XCTAssertTrue(html.contains("Appliance register"))
        XCTAssertTrue(html.contains("Replaced"))
        XCTAssertTrue(ReportWebPage.searchIndex(e).contains { $0.text.contains("z9y8x7") })
    }
}
