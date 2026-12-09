import XCTest
@testable import FloorPlanCore

/// The one Start button: which inspection an address needs, what a repeat visit starts with, and
/// who gets which document.
final class QuickStartTests: XCTestCase {
    private let day: TimeInterval = 86_400
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func report(_ kind: InspectionKind, _ address: String = "12 Smith Street, Bondi", daysAgo: Double,
                        tenants: [String] = [], landlordEmail: String = "", rent: String = "") -> ConditionReport {
        var r = ConditionReport(kind: kind, address: address, now: now.addingTimeInterval(-daysAgo * day))
        var data = r.routineData
        data.landlordEmail = landlordEmail
        data.rentAmount = rent
        data.tenancyStart = rent.isEmpty ? "" : "01/02/2026"
        r.routine = data
        if !tenants.isEmpty { r.editEdge { $0.tenants = tenants.map { TenantParty(name: $0) } } }
        return r
    }

    private func property(_ reports: [ConditionReport]) -> PropertyRecord? {
        PropertyLinker.link(existing: [], reports: reports.map(LinkableReport.init), now: now).first
    }

    // MARK: Kind

    func testNoPreviousInspectionIsIngoing() {
        let guess = StartInference.kind(for: nil, now: now)
        XCTAssertEqual(guess.kind, .ingoing)
        XCTAssertTrue(guess.alternatives.isEmpty, "nothing to ask")
        // A property with only a floor plan has no inspection yet either.
        var plain = PropertyRecord(address: "12 Smith Street", now: now)
        plain.floorPlanIDs = [UUID()]
        XCTAssertEqual(StartInference.kind(for: plain, now: now).kind, .ingoing)
    }

    func testOpenTenancyIsPeriodicWithOutgoingBeside() {
        let p = property([report(.ingoing, daysAgo: 200)])
        let guess = StartInference.kind(for: p, now: now)
        XCTAssertEqual(guess.kind, .periodic)
        XCTAssertEqual(guess.alternatives, [.outgoing])
    }

    func testTenancyEndingSoonIsOutgoing() {
        var r = report(.ingoing, daysAgo: 360)
        var data = r.routineData
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_AU_POSIX")
        f.timeZone = TimeZone(identifier: "Australia/Sydney")
        f.dateFormat = "dd/MM/yyyy"
        data.tenancyEnd = f.string(from: now.addingTimeInterval(5 * day))
        r.routine = data
        let guess = StartInference.kind(for: property([r]), now: now)
        XCTAssertEqual(guess.kind, .outgoing)
        XCTAssertEqual(guess.alternatives, [.periodic])
    }

    func testEndedTenancyStartsANewIngoing() {
        let ingoing = report(.ingoing, daysAgo: 400)
        var outgoing = report(.outgoing, daysAgo: 10)
        outgoing.comparedWith = ingoing.id
        let guess = StartInference.kind(for: property([ingoing, outgoing]), now: now)
        XCTAssertEqual(guess.kind, .ingoing)
    }

    func testRecentAddressesMatchEveryTypedWordNewestFirst() {
        let a = PropertyRecord(address: "12 Smith Street, Bondi", now: now)
        let b = PropertyRecord(address: "4 Ocean Road, Bondi", now: now)
        let c = PropertyRecord(address: "9 Smith Lane, Manly", now: now)
        XCTAssertEqual(StartInference.recentAddresses([a, b, c]), [a.address, b.address, c.address])
        XCTAssertEqual(StartInference.recentAddresses([a, b, c], matching: "smith bon"), [a.address])
        XCTAssertEqual(StartInference.recentAddresses([a, b, c], limit: 2).count, 2)
    }

    // MARK: Repeat visit

    func testRepeatVisitCarriesTenancyLandlordAndLayout() {
        let ingoing = report(.ingoing, daysAgo: 200, tenants: ["Sam Lee", "Jo Lee"], landlordEmail: "owner@example.com", rent: "650")
        var layout = PropertyLayout()
        layout.set(.bedroom, 3)
        layout.set(.kitchen, 1)
        var p = property([ingoing])
        p?.landlordName = "Pat Owner"
        let fill = RepeatVisit.prefill(address: "12 Smith St Bondi", kind: .periodic, property: p, reports: [ingoing],
                                       rememberedLayout: layout, inspector: "Alex")
        XCTAssertTrue(fill.isRepeat)
        XCTAssertTrue(fill.skipsLayout)
        XCTAssertEqual(fill.tenants, ["Sam Lee", "Jo Lee"])
        XCTAssertEqual(fill.rent, "650")
        XCTAssertEqual(fill.tenancyStart, "01/02/2026")
        XCTAssertEqual(fill.landlordEmail, "owner@example.com")
        XCTAssertEqual(fill.landlordName, "Pat Owner")
        XCTAssertEqual(fill.inspectedBy, "Alex")

        var next = ConditionReport(kind: .outgoing, address: "12 Smith St Bondi", now: now)
        next.applyPrefill(fill)
        XCTAssertEqual(next.rooms.map(\.name), layout.areaNames)
        XCTAssertEqual(next.tenants.map(\.name), ["Sam Lee", "Jo Lee"])
        XCTAssertEqual(next.routineData.landlordEmail, "owner@example.com")
        XCTAssertEqual(next.routineData.rentAmount, "650")
        XCTAssertEqual(next.edgeData.inspectedBy, "Alex")
        XCTAssertEqual(next.edgeData.landlordName, "Pat Owner")
    }

    func testNewTenancyKeepsLandlordButNotTheOldTenants() {
        let ingoing = report(.ingoing, daysAgo: 400, tenants: ["Old Tenant"], landlordEmail: "owner@example.com", rent: "600")
        var outgoing = report(.outgoing, daysAgo: 20)
        outgoing.comparedWith = ingoing.id
        let p = property([ingoing, outgoing])
        let fill = RepeatVisit.prefill(address: ingoing.address, kind: .ingoing, property: p, reports: [ingoing, outgoing],
                                       rememberedLayout: nil)
        XCTAssertTrue(fill.tenants.isEmpty)
        XCTAssertEqual(fill.rent, "")
        XCTAssertEqual(fill.landlordEmail, "owner@example.com")
        XCTAssertFalse(fill.skipsLayout)
    }

    func testPrefillNeverOverwritesWhatIsTyped() {
        var fill = VisitPrefill()
        fill.landlordEmail = "old@example.com"
        fill.inspectedBy = "Alex"
        var r = ConditionReport(kind: .periodic, address: "1 Test St", now: now)
        var data = r.routineData
        data.landlordEmail = "new@example.com"
        r.routine = data
        r.editEdge { $0.inspectedBy = "Kim" }
        r.applyPrefill(fill)
        XCTAssertEqual(r.routineData.landlordEmail, "new@example.com")
        XCTAssertEqual(r.edgeData.inspectedBy, "Kim")
    }

    func testUnknownAddressIsNotARepeat() {
        let other = report(.ingoing, "4 Ocean Road", daysAgo: 30, landlordEmail: "x@example.com")
        let fill = RepeatVisit.prefill(address: "12 Smith Street", kind: .ingoing, property: nil, reports: [other], rememberedLayout: nil)
        XCTAssertFalse(fill.isRepeat)
        XCTAssertEqual(fill.landlordEmail, "")
    }

    // MARK: Sending

    func testPeriodicGoesToTheLandlordOnlyWithSummaryAndReport() {
        let rows = SendPlanner.rows(kind: .periodic, hasPlan: false, landlordName: "Pat", landlordEmail: "pat@example.com",
                                    tenants: ["Sam"], tenantEmail: "sam@example.com", uploadReady: false)
        XCTAssertEqual(rows.map(\.target), [.landlord, .beleef, .share], "a periodic report never goes to the tenant")
        XCTAssertEqual(rows[0].title, "Send to landlord (Pat)")
        XCTAssertEqual(rows[0].documents, [.landlordSummary, .fullReport])
        XCTAssertEqual(rows[0].email, "pat@example.com")
        XCTAssertFalse(rows[1].enabled)
        XCTAssertEqual(rows[1].note, "Coming soon")
    }

    func testIngoingGoesToLandlordAndTenantAsTheFullReport() {
        let rows = SendPlanner.rows(kind: .ingoing, hasPlan: true, landlordName: "", landlordEmail: "",
                                    tenants: ["Sam Lee", "Jo Lee"], tenantEmail: "", uploadReady: true)
        XCTAssertEqual(rows.map(\.target), [.landlord, .tenant, .beleef, .share])
        XCTAssertEqual(rows[0].title, "Send to landlord")
        XCTAssertEqual(rows[0].documents, [.fullReport, .floorPlan])
        XCTAssertEqual(rows[1].title, "Send to tenant (Sam Lee, Jo Lee)")
        XCTAssertEqual(rows[1].documents, [.fullReport])
        XCTAssertTrue(rows[2].enabled)
    }

    func testOutgoingLandlordGetsTheSummaryToo() {
        XCTAssertEqual(SendPlanner.documents(for: .landlord, kind: .outgoing, hasPlan: false), [.landlordSummary, .fullReport])
        XCTAssertEqual(SendPlanner.documents(for: .tenant, kind: .outgoing, hasPlan: true), [.fullReport])
    }

    func testFloorPlanOnlySendsThePlanAndHasNoTenantRow() {
        let rows = SendPlanner.rows(kind: nil, hasPlan: true, landlordName: "", landlordEmail: "", tenants: [], tenantEmail: "", uploadReady: false)
        XCTAssertEqual(rows.map(\.target), [.landlord, .beleef, .share])
        XCTAssertEqual(rows[0].documents, [.floorPlan])
    }

    // MARK: Progress

    func testProgressOnlyReaches100WhenNothingIsLeft() {
        XCTAssertEqual(ProgressPercent.of(done: 0, left: 0), 100)
        XCTAssertEqual(ProgressPercent.of(done: 199, left: 1), 99)
        XCTAssertEqual(ProgressPercent.plan(rooms: 24, openQuestions: 1), 96)
        XCTAssertEqual(ProgressPercent.plan(rooms: 8, openQuestions: 0), 100)
    }

    func testStartJobs() {
        XCTAssertTrue(StartJob.both.scans && StartJob.both.inspects)
        XCTAssertFalse(StartJob.inspection.scans)
        XCTAssertFalse(StartJob.floorPlan.inspects)
    }
}
