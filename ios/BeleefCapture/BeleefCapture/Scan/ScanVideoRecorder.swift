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

    /// Frames a second to record at, from the heat ladder; 0 pauses the video until the phone cools.
    func setFrameRate(_ fps: Int) {
        queue.async {
            self.maxFPS = fps
            self.pausedForHeat = fps <= 0
            self.lowPower = fps < 24
            if fps < 15 { self.live = nil }  // serious or hotter: no live damage checks
        }
    }

    private var lowPower = false
    private var pausedForHeat = false
    /// Set when live damage checks are on: the scan is for an inspection, so video is kept even when warm.
    private var forInspection = false
    /// Video is written at no more than this many frames a second (24 when cool).
    private var maxFPS = 24
    private var lastWritten: Double?
    private var skipNext = false

    /// Starts, or carries on after a pause.
    func start(session: ARSession) {
        queue.async {
            guard !self.failed, !self.finished, self.timer == nil else { return }
            self.session = session
            if self.writer == nil {
                try? FileManager.default.removeItem(at: Self.pendingVideoURL)
                try? FileManager.default.removeItem(at: Self.pendingSidecarURL)
            }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(66), leeway: .milliseconds(10))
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
        if let last = lastWritten, stamp > last, stamp - last < 1.0 / Double(max(1, maxFPS) + 1) { return }
        lastWritten = stamp
        guard stamp != lastStamp else { return }
        if let last = lastStamp, stamp - last > 1 {
            // The scan was paused. Close the gap.
            offset += stamp - last - 1.0 / 15
        }
        if lastStamp == nil { offset = stamp }
        lastStamp = stamp
        let t = max(0, stamp - offset)
        if t - lastSidecarSave >= 20 {
            lastSidecarSave = t
            var copy = sidecar
            copy.duration = videoTime
            if let data = try? JSONEncoder().encode(copy) { try? data.write(to: Self.pendingSidecarURL, options: .atomic) }
        }

        let buffer = frame.capturedImage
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
        // If the encoder is busy, this frame is skipped rather than held.
        if input.isReadyForMoreMediaData, t > videoTime || videoTime == 0 {
            if adaptor.append(buffer, withPresentationTime: CMTime(seconds: t, preferredTimescale: 600)) {
                videoTime = t
            }
        }

        if t - lastPose >= 0.5 {
            lastPose = t
            let m = frame.camera.transform
            // Forward is the camera's −Z axis. Heading is clockwise from the scan's −Z, seen from above.
            let fx = -Double(m.columns.2.x), fz = -Double(m.columns.2.z)
            sidecar.poses.append(RoomLocator.Pose(time: t, x: Double(m.columns.3.x), y: Double(m.columns.3.z), heading: atan2(fx, -fz),
                                                  height: Double(m.columns.3.y)))
        }
        if t - lastCamera >= 0.1 {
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

    private func startWriter(_ buffer: CVPixelBuffer) -> Bool {
        let sourceWidth = CVPixelBufferGetWidth(buffer), sourceHeight = CVPixelBufferGetHeight(buffer)
        // Recorded at 1280 across at most, in H.264: far less work for the phone than the camera's
        // full picture, and plenty for room-by-room playback. The aspect is kept, so positions on the
        // picture (pins, marks) still line up.
        let shrink = min(1.0, 1280.0 / Double(max(sourceWidth, sourceHeight)))
        let width = Int((Double(sourceWidth) * shrink / 2).rounded()) * 2
        let height = Int((Double(sourceHeight) * shrink / 2).rounded()) * 2
        guard width > 0, height > 0, let writer = try? AVAssetWriter(outputURL: Self.pendingVideoURL, fileType: .mov) else { return false }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 3_000_000,
                                              AVVideoExpectedSourceFrameRateKey: 24,
                                              AVVideoMaxKeyFrameIntervalKey: 48],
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
