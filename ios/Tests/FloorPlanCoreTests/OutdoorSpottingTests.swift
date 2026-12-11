import XCTest
@testable import FloorPlanCore

/// Outside, the app names what it sees by itself: the model's reply, where each feature is placed, the same
/// feature from several frames, the fixed rule that names or asks, the answers, and when frames may be sent.
final class OutdoorSpottingTests: XCTestCase {
    private func outside() -> OutdoorSpotter {
        var s = OutdoorSpotter()
        s.beginVisit()
        return s
    }

    private func at(_ x: Double, _ z: Double) -> Vec3 { Vec3(x, 0, z) }

    // MARK: The list and the reply

    func testNamesOnTheListOnlyAndNeverTheHouse() {
        XCTAssertEqual(OutdoorSpotting.canonical("swimming pool"), "Pool")
        XCTAssertEqual(OutdoorSpotting.canonical("Hills Hoist"), "Clothesline")
        XCTAssertEqual(OutdoorSpotting.canonical("patio/alfresco"), "Patio / alfresco")
        XCTAssertEqual(OutdoorSpotting.canonical("Granny flat / studio"), "Granny flat / studio")
        XCTAssertEqual(OutdoorSpotting.canonical("AC unit"), "Air conditioner unit")
        XCTAssertEqual(OutdoorSpotting.canonical("hot-water system"), "Hot water system")
        // The house's own walls, windows and doors are not outdoor features.
        for word in ["Window", "Wall", "House", "Door", "Roof", "Fence", ""] {
            XCTAssertNil(OutdoorSpotting.canonical(word), word)
        }
        XCTAssertEqual(OutdoorSpotting.vocabulary.count, 27)
    }

    func testTheReplyKeepsOnlySureNamesOnTheListWithABox() {
        let text = """
        Sure! {"features":[{"name":"Swimming pool","box":[0.1,0.5,0.6,0.3],"confidence":0.92},
        {"name":"House wall","box":[0,0,1,0.5],"confidence":0.99},{"name":"Shed","box":[0.7,0.2,0.2,0.3],"confidence":0.3},
        {"name":"Hills hoist","box":[0.5,0.1,0.1,0.4],"confidence":"0.7"},{"name":"BBQ","box":[0.5],"confidence":0.9}]}
        """
        let seen = OutdoorSpotting.read(text)
        XCTAssertEqual(seen?.map(\.kind), ["Pool", "Clothesline"])
        XCTAssertEqual(seen?.first?.confidence ?? 0, 0.92, accuracy: 1e-9)
        XCTAssertEqual(OutdoorSpotting.read(#"{"features":[]}"#), [])
        XCTAssertNil(OutdoorSpotting.read("I can't tell"), "no JSON is a failed answer, not an empty yard")
        let many = (0..<6).map { _ in #"{"name":"Gate","box":[0.1,0.1,0.2,0.2],"confidence":0.9}"# }.joined(separator: ",")
        XCTAssertEqual(OutdoorSpotting.read(#"{"features":["# + many + "]}")?.count, OutdoorSpotting.mostPerFrame)
    }

    // MARK: Placing

    func testGroundFallbackAlongTheCameraRay() {
        let eye = Vec3(0, 1.5, 0)
        let hit = OutdoorSpotting.groundPoint(origin: eye, direction: Vec3(0, -1, -1), groundY: 0)
        XCTAssertEqual(hit?.z ?? 0, -1.5, accuracy: 1e-9)
        XCTAssertEqual(hit?.y ?? 1, 0, accuracy: 1e-9)
        XCTAssertNil(OutdoorSpotting.groundPoint(origin: eye, direction: Vec3(0, 0.1, -1), groundY: 0), "looking up never meets the ground")
        XCTAssertNil(OutdoorSpotting.groundPoint(origin: eye, direction: Vec3(0, -0.03, -1), groundY: 0), "50 m away is too far to trust")
        XCTAssertTrue(OutdoorSpotting.usable(hit: Vec3(0, 0, -5), from: eye))
        XCTAssertFalse(OutdoorSpotting.usable(hit: Vec3(0, 0, -40), from: eye))
    }

    func testFlatThingsArePlacedByTheirMiddleUprightOnesByTheirFoot() {
        let pool = OutdoorSpotting.anchor("Pool", box: [0.2, 0.4, 0.6, 0.2])
        XCTAssertEqual(pool.x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(pool.y, 0.5, accuracy: 1e-9)
        let shed = OutdoorSpotting.anchor("Shed", box: [0.2, 0.2, 0.4, 0.5])
        XCTAssertEqual(shed.x, 0.4, accuracy: 1e-9)
        XCTAssertEqual(shed.y, 0.66, accuracy: 1e-9)
    }

    // MARK: The same feature from several frames

    func testThePoolSeenFromBothEndsIsOnePool() {
        var s = outside()
        let a = s.see("Pool", at: at(0, -3), confidence: 0.9, now: 0)
        let b = s.see("Pool", at: at(5, -3), confidence: 0.85, now: 3)
        XCTAssertNotNil(a)
        XCTAssertEqual(a, b)
        XCTAssertEqual(s.sightings.count, 1)
        XCTAssertEqual(s.sightings[0].frames, 2)
        XCTAssertEqual(s.sightings[0].confidence, 0.9, accuracy: 1e-9)
        XCTAssertGreaterThan(s.sightings[0].x, 0, "the place is the average of both")
    }

    func testTwoWaterTanksFiveMetresApartAreTwo() {
        var s = outside()
        s.see("Water tank", at: at(0, 0), confidence: 0.9, now: 0)
        s.see("Water tank", at: at(5, 0), confidence: 0.9, now: 0)
        XCTAssertEqual(s.sightings.count, 2)
        s.see("Water tank", at: at(1, 0.5), confidence: 0.9, now: 3)
        XCTAssertEqual(s.sightings.count, 2)
        XCTAssertEqual(s.sightings[0].frames, 2)
    }

    func testTwoBoxesInOneFrameAreNotTwoFrames() {
        var s = outside()
        s.see("Pool", at: at(0, -3), confidence: 0.9, now: 0)
        s.see("Pool", at: at(2, -3), confidence: 0.9, now: 0)
        XCTAssertEqual(s.sightings.first?.frames, 1)
        XCTAssertNil(s.next(now: 0.5, cardOpen: false), "one frame is not enough to name it")
    }

    func testUnsureAndInsideAreIgnored() {
        var s = OutdoorSpotter()
        XCTAssertNil(s.see("Pool", at: at(0, 0), confidence: 0.95, now: 0), "inside (a pool through a window) is never seen")
        s.beginVisit()
        XCTAssertNil(s.see("Pool", at: at(0, 0), confidence: 0.4, now: 0))
        XCTAssertNil(s.see("Window", at: at(0, 0), confidence: 0.95, now: 0))
        XCTAssertTrue(s.sightings.isEmpty)
    }

    // MARK: The rule

    func testSeenTwiceAndSureIsNamedWithNoCard() {
        var s = outside()
        s.see("Pool", at: at(0, -5), confidence: 0.9, now: 0)
        s.see("Pool", at: at(1, -5), confidence: 0.85, now: 3)
        guard case .name(let named, let quiet)? = s.next(now: 3, cardOpen: false) else { return XCTFail("not named") }
        XCTAssertEqual(named.kind, "Pool")
        XCTAssertFalse(quiet)
        XCTAssertTrue(named.auto)
        XCTAssertEqual(OutdoorSpotting.foundLine(named.kind), "Pool found")
        XCTAssertNil(s.next(now: 20, cardOpen: false), "never named or asked twice")
    }

    func testSeenOnceWaitsForASecondFrameThenAsks() {
        var s = outside()
        s.see("Shed", at: at(0, -4), confidence: 0.9, now: 0)
        XCTAssertNil(s.next(now: 1, cardOpen: false))
        guard case .ask(let q)? = s.next(now: 6.5, cardOpen: false) else { return XCTFail("not asked") }
        XCTAssertEqual(q.text, "Is this a shed?")
        XCTAssertEqual(q.choices, ["Shed", "Garage", "Granny flat / studio", "Carport"])
        XCTAssertFalse(q.property)
        XCTAssertNil(s.next(now: 30, cardOpen: false), "never asked twice")
    }

    func testMediumConfidenceAsksEvenWhenSeenTwice() {
        var s = outside()
        s.see("Water tank", at: at(0, -4), confidence: 0.6, now: 0)
        s.see("Water tank", at: at(0, -4), confidence: 0.65, now: 3)
        guard case .ask(let q)? = s.next(now: 3, cardOpen: false) else { return XCTFail("not asked") }
        XCTAssertEqual(q.text, "Is this a water tank?")
    }

    func testOnlyAskedWhileStillInView() {
        var s = outside()
        s.see("BBQ", at: at(0, -4), confidence: 0.6, now: 0)
        XCTAssertNil(s.next(now: 9, cardOpen: false), "last seen 9 s ago: the phone has moved on")
        XCTAssertEqual(s.leftovers.map(\.kind), ["BBQ"], "kept for the review")
    }

    func testOneCardAtATimeTenSecondsApart() {
        var s = outside()
        s.see("Water tank", at: at(0, 0), confidence: 0.6, now: 0)
        s.see("Water tank", at: at(0, 0), confidence: 0.6, now: 1)
        s.see("BBQ", at: at(20, 0), confidence: 0.6, now: 0)
        s.see("BBQ", at: at(20, 0), confidence: 0.6, now: 1)
        guard case .ask(let first)? = s.next(now: 1, cardOpen: false) else { return XCTFail("not asked") }
        XCTAssertEqual(first.kind, "Water tank")
        XCTAssertNil(s.next(now: 5, cardOpen: false), "10 s apart")
        s.see("BBQ", at: at(20, 0), confidence: 0.6, now: 10)
        XCTAssertNil(s.next(now: 10.5, cardOpen: true), "never over another card")
        guard case .ask(let second)? = s.next(now: 11.5, cardOpen: false) else { return XCTFail("not asked") }
        XCTAssertEqual(second.kind, "BBQ")
    }

    func testSureOnesAreNamedEvenWithACardUp() {
        var s = outside()
        s.see("Pool", at: at(0, -5), confidence: 0.9, now: 0)
        s.see("Pool", at: at(0, -5), confidence: 0.9, now: 3)
        s.see("Water tank", at: at(10, 0), confidence: 0.6, now: 3)
        s.see("Water tank", at: at(10, 0), confidence: 0.6, now: 3.5)
        guard case .name? = s.next(now: 4, cardOpen: true) else { return XCTFail("not named") }
        XCTAssertNil(s.next(now: 4, cardOpen: true))
    }

    func testAtMostEightCardsAVisitThenANewVisitAsksAgain() {
        var s = outside()
        var asked = 0
        for k in 0..<9 {
            let t = 100 + Double(k) * 10
            s.see("Water tank", at: at(Double(k) * 10, 0), confidence: 0.6, now: t - 1)
            s.see("Water tank", at: at(Double(k) * 10, 0), confidence: 0.6, now: t)
            if case .ask? = s.next(now: t, cardOpen: false) { asked += 1 }
        }
        XCTAssertEqual(asked, OutdoorSpotting.mostPerVisit)
        XCTAssertEqual(s.leftovers.count, 9, "eight asked and unanswered, one never asked")
        s.endVisit(open: nil)
        s.beginVisit()
        s.see("Shed", at: at(0, 50), confidence: 0.6, now: 300)
        s.see("Shed", at: at(0, 50), confidence: 0.6, now: 301)
        guard case .ask(let q)? = s.next(now: 301, cardOpen: false) else { return XCTFail("a new visit has its own cards") }
        XCTAssertEqual(q.kind, "Shed")
    }

    func testLawnDrivewayAndGardenBedsAreNamedQuietlyNeverAsked() {
        var s = outside()
        s.see("Lawn", at: at(0, -6), confidence: 0.6, now: 0)
        XCTAssertNil(s.next(now: 20, cardOpen: false), "seen once and unsure: nothing")
        XCTAssertTrue(s.leftovers.isEmpty, "never asked on the review either")
        s.see("Lawn", at: at(1, -6), confidence: 0.6, now: 21)
        guard case .name(let lawn, let quiet)? = s.next(now: 21, cardOpen: false) else { return XCTFail("not named") }
        XCTAssertEqual(lawn.kind, "Lawn")
        XCTAssertTrue(quiet)
        s.see("Driveway", at: at(20, 0), confidence: 0.9, now: 22)
        guard case .name(_, let q2)? = s.next(now: 22, cardOpen: false) else { return XCTFail("not named") }
        XCTAssertTrue(q2)
        for kind in ["Lawn", "Driveway", "Garden bed"] { XCTAssertTrue(OutdoorSpotting.silent.contains(kind)) }
    }

    func testAShedAndAGarageInOnePlaceAreAskedNotNamed() {
        var s = outside()
        s.see("Shed", at: at(0, 0), confidence: 0.9, now: 0)
        s.see("Shed", at: at(0, 0), confidence: 0.9, now: 3)
        s.see("Garage", at: at(1, 0), confidence: 0.85, now: 0)
        s.see("Garage", at: at(1, 0), confidence: 0.85, now: 3)
        guard case .ask(let q)? = s.next(now: 3, cardOpen: false) else { return XCTFail("not asked") }
        XCTAssertEqual(q.kind, "Shed")
        XCTAssertEqual(Array(q.choices.prefix(2)), ["Shed", "Garage"])
        XCTAssertEqual(s.answer(q.id, "Shed"), .mark("Shed"))
        XCTAssertNil(s.next(now: 30, cardOpen: false))
        XCTAssertTrue(s.leftovers.isEmpty, "the garage was the shed")
    }

    // MARK: The lot boundary

    func testOnPropertyNeedsALotBoundary() {
        let lot = [Point2(-10, -10), Point2(10, -10), Point2(10, 10), Point2(-10, 10)]
        XCTAssertNil(OutdoorSpotting.onProperty(Point2(50, 0), boundary: nil))
        XCTAssertNil(OutdoorSpotting.onProperty(Point2(50, 0), boundary: [Point2(0, 0), Point2(1, 1)]))
        XCTAssertEqual(OutdoorSpotting.onProperty(Point2(0, 0), boundary: lot), true)
        XCTAssertEqual(OutdoorSpotting.onProperty(Point2(10.3, 0), boundary: lot), true, "on the line is on the lot")
        XCTAssertEqual(OutdoorSpotting.onProperty(Point2(15, 0), boundary: lot), false)
    }

    func testTheNeighboursPoolIsAskedAboutNotNamed() {
        let lot = [Point2(-10, -10), Point2(10, -10), Point2(10, 10), Point2(-10, 10)]
        var s = outside()
        s.see("Pool", at: at(18, 0), confidence: 0.95, now: 0)
        s.see("Pool", at: at(18, 0), confidence: 0.95, now: 3)
        let step = s.next(now: 3, cardOpen: false) { OutdoorSpotting.onProperty($0, boundary: lot) }
        guard case .ask(let q)? = step else { return XCTFail("a pool over the fence is not named by itself") }
        XCTAssertTrue(q.property)
        XCTAssertEqual(q.text, "Is this a pool on this property?")
        XCTAssertEqual(q.choices, [OutdoorSpotting.yesHere, OutdoorSpotting.nextDoor])
        XCTAssertEqual(s.answer(q.id, OutdoorSpotting.nextDoor), .notThere)
        XCTAssertNil(s.see("Pool", at: at(19, 0), confidence: 0.95, now: 10), "next door stays next door")

        var t = outside()
        t.see("Pool", at: at(18, 0), confidence: 0.95, now: 0)
        t.see("Pool", at: at(18, 0), confidence: 0.95, now: 3)
        guard case .ask(let q2)? = t.next(now: 3, cardOpen: false, onProperty: { OutdoorSpotting.onProperty($0, boundary: lot) }) else {
            return XCTFail("not asked")
        }
        XCTAssertEqual(t.answer(q2.id, OutdoorSpotting.yesHere), .mark("Pool"))
    }

    // MARK: Answers

    func testAnswersBecomeMarks() {
        var s = outside()
        s.see("Pool", at: at(0, -4), confidence: 0.7, now: 0)
        s.see("Pool", at: at(0, -4), confidence: 0.7, now: 1)
        guard case .ask(let q)? = s.next(now: 1, cardOpen: false) else { return XCTFail("not asked") }
        XCTAssertEqual(q.choices, ["Pool", "Spa", "Pond", "Patio / alfresco"])
        XCTAssertEqual(s.answer(q.id, "Spa"), .mark("Spa"), "another choice names it that")
        XCTAssertEqual(s.sighting(q.id)?.name, "Spa")
        XCTAssertEqual(s.sighting(q.id)?.state, .named)

        var t = outside()
        let id = t.see("Clothesline", at: at(0, 0), confidence: 0.6, now: 0) ?? UUID()
        XCTAssertEqual(t.answer(id, "hills hoist"), .mark("Clothesline"), "typed words on the list become the list's name")
        let other = t.see("Shed", at: at(20, 0), confidence: 0.6, now: 0) ?? UUID()
        XCTAssertEqual(t.answer(other, "Chook pen"), .mark("Chook pen"), "anything else is kept as typed")
        XCTAssertEqual(t.answer(other, "   "), OutdoorAnswer.none)
        XCTAssertEqual(t.answer(UUID(), "Shed"), OutdoorAnswer.none)
    }

    func testNotThereKeepsThatKindAwayFromThatPlace() {
        var s = outside()
        let id = s.see("Shed", at: at(0, 0), confidence: 0.7, now: 0) ?? UUID()
        XCTAssertEqual(s.answer(id, OutdoorSpotting.notThere), .notThere)
        XCTAssertNil(s.see("Shed", at: at(1, 1), confidence: 0.95, now: 5))
        XCTAssertNotNil(s.see("Water tank", at: at(1, 1), confidence: 0.9, now: 5), "another kind there is still seen")
        XCTAssertNotNil(s.see("Shed", at: at(10, 0), confidence: 0.9, now: 5), "a shed somewhere else is still seen")
        XCTAssertFalse(s.leftovers.contains { $0.id == id })
    }

    // MARK: Going in and out

    func testWalkingInsideWithACardUpLeavesItForTheReview() {
        var s = outside()
        s.see("Water tank", at: at(0, 0), confidence: 0.6, now: 0)
        s.see("Water tank", at: at(0, 0), confidence: 0.6, now: 1)
        guard case .ask(let q)? = s.next(now: 1, cardOpen: false) else { return XCTFail("not asked") }
        s.endVisit(open: q.id)
        XCTAssertFalse(s.outside)
        XCTAssertNil(s.next(now: 2, cardOpen: false), "nothing happens inside")
        XCTAssertNil(s.see("Pool", at: at(5, 5), confidence: 0.99, now: 3), "nothing is seen inside")
        s.beginVisit()
        XCTAssertNil(s.next(now: 30, cardOpen: false), "never asked twice")
        XCTAssertEqual(s.leftovers.map(\.id), [q.id])
        let review = OutdoorSpotter.reviewQuestion(s.leftovers[0])
        XCTAssertEqual(review.text, "Outside: is this a water tank?")
        XCTAssertEqual(review.choices.first, "Water tank", "one tap confirms the guess")
    }

    func testImInsideForgetsThatVisit() {
        var s = outside()
        s.see("Pool", at: at(0, -5), confidence: 0.9, now: 0)
        s.see("Pool", at: at(0, -5), confidence: 0.9, now: 3)
        _ = s.next(now: 3, cardOpen: false)
        s.see("Shed", at: at(10, 0), confidence: 0.6, now: 3)
        let named = s.forgetVisit()
        XCTAssertEqual(named.map(\.kind), ["Pool"], "its mark comes off too")
        XCTAssertTrue(s.sightings.isEmpty)
        XCTAssertFalse(s.outside)
    }

    // MARK: When frames are sent

    func testFramesOnlyOutsideAndPacedByHeat() {
        var g = OutdoorAIGate()
        XCTAssertEqual(g.wait(now: 0, outside: false, heat: .nominal, online: true, hasKey: true, busy: false), .inside)
        XCTAssertEqual(g.wait(now: 0, outside: true, heat: .critical, online: true, hasKey: true, busy: false), .hot)
        XCTAssertEqual(g.wait(now: 0, outside: true, heat: .nominal, online: true, hasKey: false, busy: false), .noKey)
        XCTAssertEqual(g.wait(now: 0, outside: true, heat: .nominal, online: false, hasKey: true, busy: false), .offline)
        XCTAssertNil(g.wait(now: 0, outside: true, heat: .nominal, online: true, hasKey: true, busy: false))
        g.sending(now: 0)
        XCTAssertEqual(g.wait(now: 1, outside: true, heat: .nominal, online: true, hasKey: true, busy: true), .busy)
        XCTAssertEqual(g.wait(now: 2, outside: true, heat: .nominal, online: true, hasKey: true, busy: false), .tooSoon)
        XCTAssertNil(g.wait(now: 3, outside: true, heat: .nominal, online: true, hasKey: true, busy: false), "one every 3 s")
        XCTAssertEqual(g.wait(now: 5, outside: true, heat: .serious, online: true, hasKey: true, busy: false), .tooSoon)
        XCTAssertNil(g.wait(now: 8, outside: true, heat: .serious, online: true, hasKey: true, busy: false), "one every 8 s when hot")
        XCTAssertEqual(ThermalPolicy.settings(.nominal, inspection: false).outdoorAIEvery, 3)
        XCTAssertEqual(ThermalPolicy.settings(.fair, inspection: true).outdoorAIEvery, 3)
        XCTAssertEqual(ThermalPolicy.settings(.serious, inspection: false).outdoorAIEvery, 8)
        XCTAssertNil(ThermalPolicy.settings(.critical, inspection: false).outdoorAIEvery)
    }

    func testAFailingOrMissingAIFallsBackToTapPlus() {
        var g = OutdoorAIGate()
        XCTAssertTrue(g.working(heat: .nominal, online: true, hasKey: true))
        XCTAssertFalse(g.working(heat: .nominal, online: true, hasKey: false))
        XCTAssertFalse(g.working(heat: .nominal, online: false, hasKey: true))
        XCTAssertFalse(g.working(heat: .critical, online: true, hasKey: true))
        g.sending(now: 0)
        g.failed(now: 1)
        XCTAssertEqual(g.wait(now: 10, outside: true, heat: .nominal, online: true, hasKey: true, busy: false), .failed)
        XCTAssertNil(g.wait(now: 17, outside: true, heat: .nominal, online: true, hasKey: true, busy: false))
        g.failed(now: 17)
        g.failed(now: 40)
        XCTAssertFalse(g.working(heat: .nominal, online: true, hasKey: true), "three failures in a row: not working")
        g.worked()
        XCTAssertTrue(g.working(heat: .nominal, online: true, hasKey: true))
        XCTAssertEqual(OutdoorSpotting.coachLine(aiWorking: true),
                       "You're outside. Walk past the pool, shed and clothesline — the app will name them. Tap + for anything it misses.")
        XCTAssertEqual(OutdoorSpotting.coachLine(aiWorking: false), "You're outside. At the pool, shed or clothesline, tap + and name it.")
    }

    // MARK: Words, inspections and the site plan

    func testQuestionsReadWell() {
        XCTAssertEqual(OutdoorSpotting.question(for: "Air conditioner unit"), "Is this an air conditioner unit?")
        XCTAssertEqual(OutdoorSpotting.question(for: "Patio / alfresco"), "Is this a patio or alfresco?")
        XCTAssertEqual(OutdoorSpotting.question(for: "BBQ"), "Is this a BBQ?")
        XCTAssertEqual(OutdoorSpotting.question(for: "Outdoor tap"), "Is this an outdoor tap?")
        XCTAssertEqual(OutdoorSpotting.choices(for: "Shed", rival: "Garage"), ["Shed", "Garage", "Granny flat / studio", "Carport"])
        for kind in OutdoorSpotting.vocabulary {
            let c = OutdoorSpotting.choices(for: kind)
            XCTAssertEqual(c.first, kind)
            XCTAssertLessThanOrEqual(c.count, 4)
            XCTAssertEqual(Set(c).count, c.count, kind)
        }
    }

    func testHotWaterAndAirConditionersReachTheApplianceRegister() {
        XCTAssertEqual(OutdoorSpotting.appliance("Hot water system"), .hotWater)
        XCTAssertEqual(OutdoorSpotting.appliance("Air conditioner unit"), .splitAirCon)
        XCTAssertNil(OutdoorSpotting.appliance("Gas meter"))
        XCTAssertEqual(OutdoorSpotting.applianceWords(["Hot water system", "Gas meter", "Air conditioner unit", "Pool"]),
                       ["Hot water system", "Air conditioner unit"])
        XCTAssertEqual(ApplianceCuePicker.kinds(in: OutdoorSpotting.applianceWords(["Hot water system", "Air conditioner unit"])),
                       [.hotWater, .splitAirCon])
        for kind in ["Gas meter", "Electricity meter", "Water meter", "Hot water system"] {
            XCTAssertTrue(OutdoorSpotting.forInspection.contains(kind))
        }
    }

    func testYardMarksOnTheSitePlan() {
        XCTAssertNil(OutdoorSpotting.siteLabel(kind: "Pool", unsure: false, auto: true, onProperty: true))
        XCTAssertNil(OutdoorSpotting.siteLabel(kind: "Pool", unsure: false, auto: false, onProperty: false), "the user's own word stands")
        XCTAssertEqual(OutdoorSpotting.siteLabel(kind: "Pool", unsure: false, auto: true, onProperty: false), "Pool (next door?)")
        XCTAssertEqual(OutdoorSpotting.siteLabel(kind: "Shed", unsure: true, auto: true, onProperty: nil), "Shed?")
        XCTAssertEqual(YardWords.match("Pool gate")?.kind, .fence, "a pool gate is not a pool")
        XCTAssertEqual(YardWords.match("Pool fence")?.kind, .fence)
        XCTAssertEqual(YardWords.match("Pool")?.kind, .pool)
        XCTAssertEqual(YardWords.match("Granny flat / studio")?.kind, .building)
        XCTAssertEqual(YardWords.match("Patio / alfresco")?.kind, .paving)
        // A mark from a sighting keeps its id, so a later answer replaces it; older tracks still load.
        let old = #"{"kind":"Pool","x":1,"z":2}"#.data(using: .utf8) ?? Data()
        let mark = try? JSONDecoder().decode(OutdoorTrack.Mark.self, from: old)
        XCTAssertEqual(mark?.kind, "Pool")
        XCTAssertNil(mark?.id)
        XCTAssertNil(mark?.unsure)
    }
}
