import XCTest
@testable import FloorPlanCore

final class SignOffRulesTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Australia/Sydney")!
        return c
    }()

    private func day(_ d: Int, _ h: Int = 10, month: Int = 12) -> Date {
        cal.date(from: DateComponents(year: 2026, month: month, day: d, hour: h))!
    }

    private func report(_ kind: InspectionKind = .ingoing) -> ConditionReport {
        ConditionReport(kind: kind, address: "14 Short Street, Waterloo NSW 2017")
    }

    func testTheTenantHasSevenDays() {
        let by = SignOffRules.replyBy(sent: day(1, 17), calendar: cal)
        XCTAssertTrue(cal.isDate(by, inSameDayAs: day(8)))
        let from = SignOffRules.reminderFrom(replyBy: by, calendar: cal)
        XCTAssertEqual(from, cal.startOfDay(for: day(9)))
        // Across the end of the month.
        XCTAssertTrue(cal.isDate(SignOffRules.replyBy(sent: day(28, 9, month: 11), calendar: cal), inSameDayAs: day(5)))
    }

    func testTheReminderShowsOnceTheSevenDaysHavePassed() {
        var r = report()
        XCTAssertTrue(r.markSentToTenant(at: day(1), calendar: cal))
        XCTAssertFalse(SignOffRules.showsReminder(r, now: day(8, 23), calendar: cal))
        XCTAssertTrue(SignOffRules.showsReminder(r, now: day(9, 0), calendar: cal))
        XCTAssertEqual(SignOffRules.lockReason(r, now: day(9), calendar: cal), .periodPassed)
        XCTAssertNil(SignOffRules.lockReason(r, now: day(5), calendar: cal))
        // A reply stops the reminder and counts as signed.
        XCTAssertTrue(r.recordTenantReply(at: day(6), file: "tenant-reply.pdf"))
        XCTAssertFalse(SignOffRules.showsReminder(r, now: day(20), calendar: cal))
        XCTAssertEqual(SignOffRules.lockReason(r, now: day(6), calendar: cal), .signed)
        XCTAssertEqual(r.tenantSend?.replyFiles, ["tenant-reply.pdf"])
        XCTAssertTrue(SignOffRules.sentLine(r.tenantSend!).contains("reply recorded"))
    }

    func testPeriodicReportsAreNeverSent() {
        var r = report(.periodic)
        XCTAssertFalse(SignOffRules.canSendToTenant(r))
        XCTAssertFalse(r.markSentToTenant(at: day(1), calendar: cal))
        XCTAssertNil(r.tenantSend)
        XCTAssertNil(SignOffRules.lockReason(r, now: day(30), calendar: cal))
        XCTAssertTrue(SignOffRules.canSendToTenant(report(.outgoing)))
    }

    func testSignedOnThePhoneMayBeLocked() {
        var r = report()
        XCTAssertNil(SignOffRules.lockReason(r))
        XCTAssertFalse(r.lock(.signed, at: day(2), hash: { _ in "x" }))
        r.startTenant = ReportSignature(fileName: "signature-start-tenant.png", date: "02/12/2026")
        XCTAssertEqual(SignOffRules.lockReason(r), .signed)
        XCTAssertTrue(r.lock(.signed, at: day(2), hash: { _ in "abc" }))
        XCTAssertTrue(r.isLocked)
        XCTAssertEqual(r.lockReason, .signed)
        XCTAssertEqual(r.finalHash, "abc")
        XCTAssertFalse(r.lock(.signed, at: day(3), hash: { _ in "again" }))
        XCTAssertFalse(SignOffRules.canSendToTenant(r))
    }

    func testAddendaComeAfterLockingAndLeaveTheStampAlone() {
        var r = report(.outgoing)
        XCTAssertNil(r.addAddendum("Too early", at: day(1)))
        r.endTenant = ReportSignature(fileName: "signature-end-tenant.png", date: "02/12/2026")
        XCTAssertTrue(r.lock(.signed, at: day(2), hash: { String($0.sealData().count) }))
        let sealed = r.sealData()
        XCTAssertNil(r.addAddendum("   ", at: day(3)))
        XCTAssertNotNil(r.addAddendum("Tenant called: the oven door was already loose.", by: "Sam", at: day(4, 14)))
        r.setLockedPDF("locked-20261202-1000.pdf")
        XCTAssertEqual(r.sealData(), sealed)
        XCTAssertEqual(r.addendumLines, ["Addendum 4 Dec 2026 (Sam): Tenant called: the oven door was already loose."])
        // A copy to edit is a new version of its own.
        let copy = r.editableCopy()
        XCTAssertTrue(copy.addenda.isEmpty)
        XCTAssertNil(copy.lockedPDF)
        XCTAssertNil(copy.lockReason)
        XCTAssertFalse(copy.isLocked)
    }

    func testTheSealOfAnOldReportIsUnchanged() {
        // Nothing new is written for a report that never used sign-off, so finalised reports keep their stamp.
        let r = report()
        let text = String(decoding: r.sealData(), as: UTF8.self)
        XCTAssertFalse(text.contains("addenda"))
        XCTAssertFalse(text.contains("tenantSend"))
    }

    func testTheMessageGivesTheDate() {
        let r = report()
        let text = SignOffRules.tenantMessage(report: r, sent: Date())
        XCTAssertTrue(text.contains("within 7 days, by "))
        XCTAssertTrue(text.contains("ingoing condition report for 14 Short Street"))
    }
}
