import XCTest
@testable import FloorPlanCore

/// The spoken coach's timing, Undo instead of "Are you sure?", and Practice keeping nothing.
final class CoachVoiceTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    func testFirstLineIsSaidAtOnce() {
        var s = CoachVoiceScheduler()
        XCTAssertEqual(s.offer("Step back a little", now: at(0)), "Step back a little")
    }

    func testNeverTwoLinesWithinSixSeconds() {
        var s = CoachVoiceScheduler()
        XCTAssertNotNil(s.offer("Step back a little", now: at(0)))
        XCTAssertNil(s.offer("Show me the ceiling", now: at(2)))
        XCTAssertNil(s.tick(now: at(5.9)))
        // It waited, and is said once the gap has passed.
        XCTAssertEqual(s.tick(now: at(6)), "Show me the ceiling")
        XCTAssertNil(s.tick(now: at(7)))
    }

    func testNoRepeatWithinSixtySeconds() {
        var s = CoachVoiceScheduler()
        XCTAssertNotNil(s.offer("Slow down", now: at(0)))
        XCTAssertNil(s.offer("Slow down", now: at(10)))
        XCTAssertNil(s.offer("Slow down", now: at(59)))
        XCTAssertEqual(s.offer("Slow down", now: at(61)), "Slow down")
    }

    func testQuietWhileUserIsSpeaking() {
        var s = CoachVoiceScheduler()
        s.userStarted()
        XCTAssertNil(s.offer("Step back a little", now: at(0)))
        XCTAssertNil(s.tick(now: at(3)))
        XCTAssertFalse(s.canSpeak(now: at(100)))
        s.userStopped(now: at(4))
        // A short pause after the note before the coach speaks again.
        XCTAssertNil(s.tick(now: at(4.5)))
        XCTAssertEqual(s.tick(now: at(6.5)), "Step back a little")
    }

    func testLongNoteDropsStaleLine() {
        var s = CoachVoiceScheduler()
        s.userStarted()
        XCTAssertNil(s.offer("Step back a little", now: at(0)))
        s.userStopped(now: at(20))
        // The line waited more than eight seconds: no longer on the screen, so never said.
        XCTAssertNil(s.tick(now: at(30)))
        XCTAssertNil(s.pending)
    }

    func testHeatLineIsNotPushedOutByATip() {
        var s = CoachVoiceScheduler()
        XCTAssertNotNil(s.offer("Step back a little", now: at(0)))
        XCTAssertNil(s.offer("Phone is very hot, paused and saved", now: at(1)))
        XCTAssertNil(s.offer("Show me the ceiling", now: at(2)))
        XCTAssertEqual(s.tick(now: at(6)), "Phone is very hot, paused and saved")
    }

    func testNewerTipReplacesWaitingTip() {
        var s = CoachVoiceScheduler()
        XCTAssertNotNil(s.offer("Slow down", now: at(0)))
        XCTAssertNil(s.offer("Step back a little", now: at(1)))
        XCTAssertNil(s.offer("Show me the ceiling", now: at(2)))
        XCTAssertEqual(s.tick(now: at(6)), "Show me the ceiling")
    }

    func testSpokenLinesComeFromTheScreenLines() {
        XCTAssertEqual(CoachVoiceLines.spoken(for: ScanCue.stepBack.rawValue), "Step back a little")
        XCTAssertEqual(CoachVoiceLines.spoken(for: ThermalPolicy.criticalLine), "Phone is very hot, paused and saved")
        XCTAssertEqual(CoachVoiceLines.spoken(for: CoachCopy.ceiling), "Show me the ceiling")
        XCTAssertEqual(CoachVoiceLines.spoken(for: CaptureCoach.areaTip), "Move closer and hold")
        XCTAssertEqual(CoachVoiceLines.spoken(for: "Now scanning First floor"), "Now scanning First floor")
        XCTAssertEqual(CoachVoiceLines.spoken(for: "Finish where you started on this floor."), "Finish where you started on this floor")
        XCTAssertEqual(CoachVoiceLines.floorDone(goUp: true), "Floor done, head upstairs")
        // A paragraph is never read out.
        XCTAssertNil(CoachVoiceLines.spoken(for: "Everything so far is kept and what you scan next is lined up with it automatically and each floor stays separate"))
        XCTAssertNil(CoachVoiceLines.spoken(for: "  "))
        // Every screen line in the table has a short spoken form.
        for line in CoachVoiceLines.table.values {
            XCTAssertLessThanOrEqual(line.split(separator: " ").count, 9, line)
        }
    }
}

final class UndoDeleteTests: XCTestCase {
    func testRemovedRoomComesBackWithUndo() {
        var report = ConditionReport(kind: .ingoing, address: "1 Test St")
        report.rooms = [ReportRoom(name: "Kitchen", items: [ReportItem(name: "walls")]),
                        ReportRoom(name: "Bedroom 1", items: [])]
        let original = report
        var shelf = UndoShelf<ConditionReport>()
        let now = Date()
        let before = report.removeRoomKeepingUndo(report.rooms[0].id)
        shelf.keep(UndoLabels.removed("Kitchen"), before: before, now: now)
        XCTAssertEqual(report.rooms.map(\.name), ["Bedroom 1"])
        XCTAssertEqual(shelf.offer?.label, "Kitchen removed")
        guard let back = shelf.take(now: now.addingTimeInterval(4)) else { return XCTFail("Undo should be live") }
        report = back
        XCTAssertEqual(report, original)
        XCTAssertNil(shelf.offer)
    }

    func testUndoGoneAfterFiveSeconds() {
        var shelf = UndoShelf<Int>()
        let now = Date()
        shelf.keep("Wall removed", before: 1, now: now)
        shelf.expire(now: now.addingTimeInterval(3))
        XCTAssertNotNil(shelf.offer)
        shelf.expire(now: now.addingTimeInterval(5.1))
        XCTAssertNil(shelf.offer)
        shelf.keep("Wall removed", before: 1, now: now)
        XCTAssertNil(shelf.take(now: now.addingTimeInterval(6)))
    }

    func testLatestDeleteIsTheOneUndone() {
        var shelf = UndoShelf<String>()
        let now = Date()
        shelf.keep("Door removed", before: "a", now: now)
        shelf.keep("Wall removed", before: "b", now: now)
        XCTAssertEqual(shelf.take(now: now), "b")
        XCTAssertNil(shelf.take(now: now))
    }

    func testDeletedWallRestoredFromSnapshot() {
        var floor = Floor(name: "Ground")
        guard let id = floor.addWall(from: Point2(0, 0), to: Point2(4, 0)) else { return XCTFail("no wall") }
        var shelf = UndoShelf<Floor>()
        shelf.keep(UndoLabels.removed("wall"), before: floor)
        floor.deleteWall(id)
        XCTAssertFalse(floor.walls.contains { $0.id == id })
        if let back = shelf.take() { floor = back }
        XCTAssertTrue(floor.walls.contains { $0.id == id })
    }

    func testLabels() {
        XCTAssertEqual(UndoLabels.removed("photo"), "Photo removed")
        XCTAssertEqual(UndoLabels.removed(""), "Removed")
    }
}

final class PracticeTests: XCTestCase {
    func testPracticeHomeIsNeverKeptSentOrLinked() {
        let practice = PracticeRun.project(floors: [Floor(name: "Ground")])
        XCTAssertTrue(practice.isPractice)
        XCTAssertFalse(PracticeRun.mayKeep(practice))
        XCTAssertFalse(PracticeRun.maySend(practice))
        let real = Project(addressLine1: "1 Test St")
        XCTAssertTrue(PracticeRun.mayKeep(real))
        XCTAssertTrue(PracticeRun.maySend(real))
        XCTAssertEqual(PracticeRun.linkable([practice, real]).map(\.id), [real.id])
        XCTAssertEqual(PracticeRun.leftovers([practice, real]), [practice.id])
    }

    func testPracticeTagSurvivesEncodingAndOldHomesAreNotPractice() throws {
        let practice = PracticeRun.project(floors: [])
        let data = try JSONEncoder().encode(practice)
        let back = try JSONDecoder().decode(Project.self, from: data)
        XCTAssertTrue(back.isPractice)
        // A home saved before Practice existed has no tag.
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Project(addressLine1: "2 Old St"))) as? [String: Any] ?? [:]
        old.removeValue(forKey: "practice")
        let decoded = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertFalse(decoded.isPractice)
    }

    func testStepsOnEachPhone() {
        XCTAssertEqual(PracticeRun.steps(canScan: true), [.start, .capture, .check, .ready, .send])
        XCTAssertEqual(PracticeRun.steps(canScan: false), [.start, .capture, .ready, .send])
        XCTAssertEqual(PracticeRun.Step.capture.title(canScan: false), "Film one room")
    }
}
