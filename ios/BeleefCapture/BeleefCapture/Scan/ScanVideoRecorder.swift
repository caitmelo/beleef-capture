import ARKit
import AVFoundation
import CoreImage
import UIKit

/// Saves a video of the scan from the same camera frames RoomPlan is using, so one walk gives both
/// a floor plan and an inspection. It only reads the session's latest frame on its own queue and
/// never touches the session's delegate, so the scan carries on whatever happens here.
final class ScanVideoRecorder {
    /// What is saved beside the video: where the camera was (in the scan's own coordinates until the
    /// home is made, then on the plan), and the moments the agent marked.
    struct Sidecar: Codable {
        var poses: [RoomLocator.Pose] = []
        var marks: [Double] = []
        /// Damage recorded with Mark, with what it was and any note typed. Optional so older tracks load.
        var damageNotes: [DamageNote]?
        var duration: Double = 0
        /// The camera's full position and direction, ten times a second, so bubbles on the video can
        /// follow what they were put on. Optional so videos recorded before this existed still load.
        var cameras: [CameraSample]?
        var intrinsics: CameraIntrinsics?
        /// Height of each level's floor in the same coordinates, filled in when the scan is saved.
        var floors: [Double]?
        /// What the app saw outside (the pool, the hot water system, the gas meter), with when in the video:
        /// an inspection from the same walk can use them. Optional so older tracks load.
        var outdoorSightings: [OutdoorSightingNote]?

        /// The position track with the phone's height on every sample. Tracks saved before heights
        /// were recorded take them from the full camera record, when there is one.
        var posesWithHeights: [RoomLocator.Pose] {
            guard poses.contains(where: { $0.height == nil }), let cameras, !cameras.isEmpty else { return poses }
            var out = poses
            var k = 0
            for i in out.indices where out[i].height == nil {
                while k + 1 < cameras.count, abs(cameras[k + 1].time - out[i].time) <= abs(cameras[k].time - out[i].time) { k += 1 }
                if abs(cameras[k].time - out[i].time) <= 1 { out[i].height = cameras[k].position.y }
            }
            return out
        }
    }

    private let queue = DispatchQueue(label: "scan.video")
    private let clockLock = NSLock()
    private var clockNow: Double = 0
    /// Seconds into the scan video right now, pauses taken out: when each thing was seen.
    var currentTime: Double {
        clockLock.lock()
        defer { clockLock.unlock() }
        return clockNow
    }
    private weak var session: ARSession?
    private var timer: DispatchSourceTimer?
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var failed = false
    private var finished = false
    private var lastStamp: TimeInterval?
    /// Subtracted from frame times so pauses don't leave holes in the video.
    private var offset: TimeInterval = 0
    private var videoTime: Double = 0
    private var lastPose: Double = -10
    private var lastCamera: Double = -10
    private var sidecar = Sidecar()
    private var markRequested = false
    /// When the camera record was last written beside the video, in case the app is closed mid-scan.
    private var lastSidecarSave: Double = 0

    // Live damage check, when the agent asked for an inspection too.
    private var live: InspectionAI.LiveCheck?
    private var liveEvery: Double = 4
    private var lastLive: Double = -10
    private var liveBusy = false
    private var liveTask: Task<Void, Never>?
    private let ciContext = CIContext()
    /// Called on the main thread when a frame looks like it shows damage.
    var onDamage: (() -> Void)?
    /// A frame looked damaged: what it is in a word or two, and where in the upright picture
    /// (x, y, width, height as fractions from the top left), when the check said.
    var onDamageSeen: ((String, [Double]?) -> Void)?
    private var markItem: String?

    static var pendingVideoURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("pending-scan-video.mov")
    }

    static var pendingSidecarURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("pending-scan-video.json")
    }

    /// This walk is also an inspection: video is kept at 24 fps instead of 15. No live AI check runs
    /// while scanning; the inspection's checks run after Finish.
    func setInspection(_ on: Bool) {
        queue.async { self.forInspection = on }
    }

    /// The video of a scan carried on after the app closed is kept beside the new one, not deleted.
    static var earlierVideoURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("pending-scan-video-earlier.mov")
    }

    static var earlierSidecarURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("pending-scan-video-earlier.json")
    }

    /// Called before a scan carried on after the app closed starts: the earlier video is moved aside, not deleted.
    func keepEarlierVideo() {
        queue.async { self.keepsEarlierVideo = true }
    }

    private var keepsEarlierVideo = false

    /// Turns on the damage check for this scan.
    func setLive(_ checker: (check: InspectionAI.LiveCheck, every: Double)?) {
        queue.async {
            self.live = checker?.check
            if checker != nil { self.forInspection = true }
            self.liveEvery = checker?.every ?? 4
        }
    }

    /// A warm phone stops the live damage checks. A floor-plan scan also stops recording video until
    /// the phone cools, so the scan itself can carry on; an inspection keeps every other frame.
    func setLowPower(_ on: Bool) {
        queue.async {
            self.lowPower = on
            self.pausedForHeat = on && !self.forInspection
            if on { self.live = nil }
        }
    }

    /// True while video is not being recorded because the phone is warm.
    var isPausedForHeat: Bool { queue.sync { pausedForHeat } }
    /// True when live damage checks are on, so this walk is also an inspection.
    var isForInspection: Bool { queue.sync { forInspection } }

    /// Frames a second to record at, from the heat ladder: 15 (24 for an inspection) while cool, one or
    /// two stills a second while hot, 0 pauses the video until the phone cools.
    func setFrameRate(_ fps: Int) {
        queue.async {
            self.maxFPS = fps
            self.pausedForHeat = fps <= 0
            self.lowPower = fps < ThermalPolicy.planVideoFPS
            if fps < ThermalPolicy.planVideoFPS { self.live = nil }
        }
    }

    /// What the video is doing now, for the heat log.
    var mode: String {
        queue.sync {
            if failed { return "video failed" }
            if pausedForHeat || maxFPS <= 0 { return "video paused" }
            let size = writerSize.map { "\($0.width)x\($0.height)" } ?? "\(ThermalPolicy.videoShortSide)p"
            return maxFPS <= 2 ? "stills \(maxFPS)/s \(size)" : "video \(size) \(maxFPS) fps H.264"
        }
    }

    private var writerSize: (width: Int, height: Int)?

    private var lowPower = false
    private var pausedForHeat = false
    /// Set when live damage checks are on: the scan is for an inspection, so video is kept even when warm.
    private var forInspection = false
    /// Video is written at no more than this many frames a second (15, or 24 for an inspection, when cool).
    private var maxFPS = ThermalPolicy.planVideoFPS
    private var lastWritten: Double?
    private var skipNext = false
    /// When the camera's picture went black, while it still is.
    private var blackSince: TimeInterval?

    /// Starts, or carries on after a pause.
    func start(session: ARSession) {
        queue.async {
            guard !self.failed, !self.finished, self.timer == nil else { return }
            self.session = session
            if self.writer == nil {
                let fm = FileManager.default
                if self.keepsEarlierVideo, fm.fileExists(atPath: Self.pendingVideoURL.path) {
                    // Carrying on after the app closed: what was filmed before is kept, not overwritten.
                    try? fm.removeItem(at: Self.earlierVideoURL)
                    try? fm.removeItem(at: Self.earlierSidecarURL)
                    try? fm.moveItem(at: Self.pendingVideoURL, to: Self.earlierVideoURL)
                    try? fm.moveItem(at: Self.pendingSidecarURL, to: Self.earlierSidecarURL)
                }
                self.keepsEarlierVideo = false
                try? fm.removeItem(at: Self.pendingVideoURL)
                try? fm.removeItem(at: Self.pendingSidecarURL)
            }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            // Polled a little faster than the video's frame rate: 15 fps for a floor plan, 24 for an inspection.
            timer.schedule(deadline: .now(), repeating: .milliseconds(self.forInspection ? 40 : 66), leeway: .milliseconds(10))
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            self.timer = timer
        }
    }

    func pause() {
        queue.async {
            self.timer?.cancel()
            self.timer = nil
        }
    }

    /// Remembers this moment as one the agent wants in the report.
    func mark() {
        queue.async { self.markRequested = true }
    }

    /// Records damage at this moment: the still for the report comes from this point of the video.
    func markDamage(item: String) {
        queue.async {
            self.markItem = item
            self.markRequested = true
        }
    }

    /// Keeps what the app saw outside beside the video (replacing the last list).
    func noteOutdoor(_ notes: [OutdoorSightingNote]) {
        queue.async { self.sidecar.outdoorSightings = notes.isEmpty ? nil : notes }
    }

    /// Adds what the user typed to the damage just marked.
    func noteLastDamage(_ text: String) {
        queue.async {
            guard var notes = self.sidecar.damageNotes, !notes.isEmpty else { return }
            notes[notes.count - 1].note = text
            self.sidecar.damageNotes = notes
        }
    }

    /// Closes the video file. `done` runs on the main thread with whether a video was saved.
    func finish(_ done: @escaping (Bool) -> Void) {
        queue.async {
            self.timer?.cancel()
            self.timer = nil
            self.liveTask?.cancel()
            guard let writer = self.writer, !self.failed, !self.finished, writer.status == .writing else {
                self.finished = true
                DispatchQueue.main.async { done(false) }
                return
            }
            self.finished = true
            self.sidecar.duration = self.videoTime
            let sidecar = self.sidecar
            self.input?.markAsFinished()
            writer.finishWriting {
                let ok = writer.status == .completed
                if ok, let data = try? JSONEncoder().encode(sidecar) {
                    try? data.write(to: Self.pendingSidecarURL, options: .atomic)
                }
                DispatchQueue.main.async { done(ok) }
            }
        }
    }

    /// Stops and deletes what was recorded.
    func discard() {
        queue.async {
            self.timer?.cancel()
            self.timer = nil
            self.liveTask?.cancel()
            self.finished = true
            self.writer?.cancelWriting()
            try? FileManager.default.removeItem(at: Self.pendingVideoURL)
            try? FileManager.default.removeItem(at: Self.pendingSidecarURL)
        }
    }

    // MARK: Frames

    private func tick() {
        guard !failed, !finished, let frame = session?.currentFrame else { return }
        if pausedForHeat { return }
        let stamp = frame.timestamp
        guard stamp != lastStamp else { return }
        // A frame goes into the video only when one is due; the camera's position is still sampled every tick.
        var due = true
        if let last = lastWritten, stamp > last, stamp - last < 0.9 / Double(max(1, maxFPS)) { due = false }
        if due { lastWritten = stamp }
        if let last = lastStamp, stamp - last > 1 {
            // The scan was paused. Close the gap.
            offset += stamp - last - 1.0 / 15
        }
        if lastStamp == nil { offset = stamp }
        lastStamp = stamp
        let t = max(0, stamp - offset)
        clockLock.lock()
        clockNow = t
        clockLock.unlock()
        if t - lastSidecarSave >= 20 {
            lastSidecarSave = t
            var copy = sidecar
            copy.duration = videoTime
            if let data = try? JSONEncoder().encode(copy) { try? data.write(to: Self.pendingSidecarURL, options: .atomic) }
        }

        let buffer = frame.capturedImage
        // The camera restarting (a new room or floor, a new camera format) gives a few black frames:
        // they are left out, so the video never flashes black. Their time is closed up like a pause.
        // A room that is really dark stays in the video: only a second and a half of black is left out.
        if Self.isBlack(buffer) {
            let since = blackSince ?? stamp
            blackSince = since
            if stamp - since < 1.5 {
                lastStamp = stamp
                return
            }
        } else {
            blackSince = nil
        }
        if writer == nil, !startWriter(buffer) {
            failed = true
            return
        }
        guard let writer, let input, let adaptor else { return }
        if writer.status == .failed {
            // Give up on the video. The scan itself is untouched.
            failed = true
            timer?.cancel()
            timer = nil
            return
        }
        // If the encoder is busy, this frame is skipped rather than held. The camera's own buffer goes
        // straight to the hardware encoder, which scales it to 720p: no copy is made here.
        if due, input.isReadyForMoreMediaData, t > videoTime || videoTime == 0 {
            if adaptor.append(buffer, withPresentationTime: CMTime(seconds: t, preferredTimescale: 600)) {
                videoTime = t
            }
        }

        // Where the camera was is only kept while it knows where it is: a camera finding its place
        // (on the stairs, after a pause) would put the walk in the wrong spot.
        var tracking = false
        if case .normal = frame.camera.trackingState { tracking = true }
        if tracking, t - lastPose >= 0.5 {
            lastPose = t
            let m = frame.camera.transform
            // Forward is the camera's −Z axis. Heading is clockwise from the scan's −Z, seen from above.
            let fx = -Double(m.columns.2.x), fz = -Double(m.columns.2.z)
            sidecar.poses.append(RoomLocator.Pose(time: t, x: Double(m.columns.3.x), y: Double(m.columns.3.z), heading: atan2(fx, -fz),
                                                  height: Double(m.columns.3.y)))
        }
        if tracking, t - lastCamera >= 0.1 {
            lastCamera = t
            let m = frame.camera.transform
            func v(_ c: SIMD4<Float>) -> Vec3 { Vec3(Double(c.x), Double(c.y), Double(c.z)) }
            var cameras = sidecar.cameras ?? []
            cameras.append(CameraSample(time: t, position: v(m.columns.3), right: v(m.columns.0), up: v(m.columns.1), back: v(m.columns.2)))
            sidecar.cameras = cameras
            if sidecar.intrinsics == nil {
                let k = frame.camera.intrinsics
                let size = frame.camera.imageResolution
                sidecar.intrinsics = CameraIntrinsics(fx: Double(k.columns.0.x), fy: Double(k.columns.1.y),
                                                      cx: Double(k.columns.2.x), cy: Double(k.columns.2.y),
                                                      width: Double(size.width), height: Double(size.height))
            }
        }
        if markRequested {
            markRequested = false
            sidecar.marks.append(t)
            if let item = markItem {
                markItem = nil
                var notes = sidecar.damageNotes ?? []
                notes.append(DamageNote(time: t, item: item))
                sidecar.damageNotes = notes
            }
        }
        maybeCheck(buffer, time: t)
    }

    /// True when the camera's picture is all but black: 64 brightness samples from the middle of the
    /// picture, a few microseconds of work. Only a picture with a brightness plane is read.
    static func isBlack(_ buffer: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetPlaneCount(buffer) >= 1 else { return false }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return false }
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0), height = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        guard width > 16, height > 16 else { return false }
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var total = 0
        for i in 0..<8 {
            for j in 0..<8 {
                let x = width / 8 * i + width / 16
                let y = height / 8 * j + height / 16
                total += Int(bytes[y * row + x])
            }
        }
        return total / 64 < 8
    }

    private func startWriter(_ buffer: CVPixelBuffer) -> Bool {
        let sourceWidth = CVPixelBufferGetWidth(buffer), sourceHeight = CVPixelBufferGetHeight(buffer)
        // Recorded at 720p (720 on the short side) in H.264 on the hardware encoder: far less work for
        // the phone than the camera's full picture, and plenty for room-by-room playback. The aspect is
        // kept, so positions on the picture (pins, marks) still line up.
        let shrink = min(1.0, Double(ThermalPolicy.videoShortSide) / Double(max(1, min(sourceWidth, sourceHeight))))
        let width = Int((Double(sourceWidth) * shrink / 2).rounded()) * 2
        let height = Int((Double(sourceHeight) * shrink / 2).rounded()) * 2
        guard width > 0, height > 0, let writer = try? AVAssetWriter(outputURL: Self.pendingVideoURL, fileType: .mov) else { return false }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: forInspection ? 2_500_000 : 1_600_000,
                                              AVVideoExpectedSourceFrameRateKey: max(1, maxFPS),
                                              AVVideoMaxKeyFrameIntervalKey: max(2, maxFPS) * 2],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        // The camera's picture is landscape; the phone is held upright.
        input.transform = CGAffineTransform(rotationAngle: .pi / 2)
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        // The file is closed off every few seconds as it grows, so it still plays if the app is closed mid-scan.
        writer.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)
        self.writer = writer
        self.input = input
        self.adaptor = adaptor
        self.writerSize = (width, height)
        return true
    }

    private func maybeCheck(_ buffer: CVPixelBuffer, time: Double) {
        guard let live, !liveBusy, time - lastLive >= liveEvery else { return }
        lastLive = time
        let image = CIImage(cvPixelBuffer: buffer).oriented(.right)
        guard let cg = ciContext.createCGImage(image, from: image.extent),
              let jpeg = ServerAnalyzer.smallJPEG(UIImage(cgImage: cg)) else { return }
        liveBusy = true
        liveTask = Task { [weak self] in
            let reply = await live("", jpeg)
            guard let self, !Task.isCancelled else { return }
            self.queue.async {
                self.liveBusy = false
                guard let reply, reply.damage else { return }
                self.sidecar.marks.append(self.videoTime)
                let notify = self.onDamage
                let seen = self.onDamageSeen
                let what = reply.what ?? ""
                let box = reply.box
                DispatchQueue.main.async {
                    notify?()
                    seen?(what, box)
                }
            }
        }
    }
}
