import XCTest
@testable import FloorPlanCore

/// A report from a video chosen from the phone's library: stills at the same moments as filming in the
/// app, the picture the right way up, photo stamps from when it was filmed, and plain limits.
final class VideoUploadTests: XCTestCase {
    func testStillsEveryKeyFrameStepFromHalfASecond() {
        let times = VideoUpload.stillTimes(duration: 5)
        XCTAssertEqual(times, [0.5, 1.75, 3.0, 4.25])
        XCTAssertEqual(FrameSampling.keyFrameEvery, 1.25)
    }

    func testStillScheduleEdges() {
        XCTAssertEqual(VideoUpload.stillTimes(duration: 0), [])
        XCTAssertEqual(VideoUpload.stillTimes(duration: -3), [])
        XCTAssertEqual(VideoUpload.stillTimes(duration: .nan), [])
        XCTAssertEqual(VideoUpload.stillTimes(duration: 0.5), [])
        XCTAssertEqual(VideoUpload.stillTimes(duration: 0.6), [0.5])
        // Thirty minutes: one still every 1.25 s, never past the end.
        let long = VideoUpload.stillTimes(duration: 1800)
        XCTAssertEqual(long.count, 1440)
        XCTAssertLessThan(long.last ?? 0, 1800)
        XCTAssertEqual(long.first, 0.5)
    }

    func testQuarterTurnsFromTransform() {
        // Landscape, no turn.
        XCTAssertEqual(VideoUpload.quarterTurns(a: 1, b: 0, c: 0, d: 1), 0)
        // An iPhone held upright: 90°.
        XCTAssertEqual(VideoUpload.quarterTurns(a: 0, b: 1, c: -1, d: 0), 1)
        // Upside down landscape.
        XCTAssertEqual(VideoUpload.quarterTurns(a: -1, b: 0, c: 0, d: -1), 2)
        // Upright the other way.
        XCTAssertEqual(VideoUpload.quarterTurns(a: 0, b: -1, c: 1, d: 0), 3)
    }

    func testShownSizeSwapsForPortrait() {
        let portrait = VideoUpload.shownSize(width: 3840, height: 2160, a: 0, b: 1, c: -1, d: 0)
        XCTAssertEqual(portrait.width, 2160)
        XCTAssertEqual(portrait.height, 3840)
        let landscape = VideoUpload.shownSize(width: 1920, height: 1080, a: 1, b: 0, c: 0, d: 1)
        XCTAssertEqual(landscape.width, 1920)
        XCTAssertEqual(landscape.height, 1080)
    }

    func testStillSizeMatchesInAppStills() {
        // A 4K portrait video gives stills the size the app films at: 1080 × 1920.
        let fourK = VideoUpload.stillSize(width: 3840, height: 2160, a: 0, b: 1, c: -1, d: 0)
        XCTAssertEqual(fourK.width, 1080)
        XCTAssertEqual(fourK.height, 1920)
        // A small video is never made bigger.
        let small = VideoUpload.stillSize(width: 1280, height: 720, a: 1, b: 0, c: 0, d: 1)
        XCTAssertEqual(small.width, 1280)
        XCTAssertEqual(small.height, 720)
    }

    func testFilmedAtPrefersMetadataThenFileDate() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let filmed = now.addingTimeInterval(-3 * 86_400)
        let file = now.addingTimeInterval(-60)
        XCTAssertEqual(VideoUpload.filmedAt(metadata: filmed, file: file, now: now), filmed)
        XCTAssertEqual(VideoUpload.filmedAt(metadata: nil, file: file, now: now), file)
        XCTAssertEqual(VideoUpload.filmedAt(metadata: nil, file: nil, now: now), now)
        // A camera with no clock set (1970), or a date in the future, is not believed.
        XCTAssertEqual(VideoUpload.filmedAt(metadata: Date(timeIntervalSince1970: 0), file: file, now: now), file)
        XCTAssertEqual(VideoUpload.filmedAt(metadata: now.addingTimeInterval(10 * 86_400), file: nil, now: now), now)
    }

    func testMetadataDateText() {
        let d = VideoUpload.date(fromMetadata: "2026-11-03T10:15:42+1100")
        XCTAssertEqual(d, ISO8601DateFormatter().date(from: "2026-11-02T23:15:42Z"))
        XCTAssertNotNil(VideoUpload.date(fromMetadata: "2026-11-03T10:15:42Z"))
        XCTAssertNil(VideoUpload.date(fromMetadata: ""))
        XCTAssertNil(VideoUpload.date(fromMetadata: "yesterday"))
    }

    func testPhotoStampCountsFromFilmingStart() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(VideoUpload.takenAt(start: start, seconds: 90), start.addingTimeInterval(90))
        XCTAssertEqual(VideoUpload.takenAt(start: start, seconds: nil), start)
        XCTAssertEqual(VideoUpload.takenAt(start: start, seconds: -2), start)
    }

    func testLimitsSaidInOneLine() {
        XCTAssertNil(VideoUpload.problem(seconds: 600, bytes: 1_000_000_000, freeBytes: 20_000_000_000))
        XCTAssertNil(VideoUpload.problem(seconds: nil, bytes: nil, freeBytes: nil))
        XCTAssertNil(VideoUpload.problem(seconds: 1800, bytes: nil, freeBytes: nil))
        XCTAssertEqual(VideoUpload.problem(seconds: 1900, bytes: nil, freeBytes: nil), VideoUpload.tooLong)
        XCTAssertEqual(VideoUpload.problem(seconds: 600, bytes: 5_000_000_000, freeBytes: 4_000_000_000), VideoUpload.noSpace)
        for line in [VideoUpload.tooLong, VideoUpload.noSpace, VideoUpload.unreadable, VideoUpload.noStills] {
            XCTAssertFalse(line.contains("\n"))
        }
    }

    func testVideoSourceRoundTrips() throws {
        let s = VideoSource(uploaded: true, filmedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let back = try JSONDecoder().decode(VideoSource.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
    }
}
