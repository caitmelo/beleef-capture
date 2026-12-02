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
        var duration: Double = 0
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
    private var sidecar = Sidecar()
    private var markRequested = false

    // Live damage check, when the agent asked for an inspection too.
    private var live: InspectionAI.LiveCheck?
    private var liveEvery: Double = 4
    private var lastLive: Double = -10
    private var liveBusy = false
    private var liveTask: Task<Void, Never>?
    private let ciContext = CIContext()
    /// Called on the main thread when a frame looks like it shows damage.
    var onDamage: (() -> Void)?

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
            self.liveEvery = checker?.every ?? 4
        }
    }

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
        let stamp = frame.timestamp
        guard stamp != lastStamp else { return }
        if let last = lastStamp, stamp - last > 1 {
            // The scan was paused. Close the gap.
            offset += stamp - last - 1.0 / 15
        }
        if lastStamp == nil { offset = stamp }
        lastStamp = stamp
        let t = max(0, stamp - offset)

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
            sidecar.poses.append(RoomLocator.Pose(time: t, x: Double(m.columns.3.x), y: Double(m.columns.3.z), heading: atan2(fx, -fz)))
        }
        if markRequested {
            markRequested = false
            sidecar.marks.append(t)
        }
        maybeCheck(buffer, time: t)
    }

    private func startWriter(_ buffer: CVPixelBuffer) -> Bool {
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        guard width > 0, height > 0, let writer = try? AVAssetWriter(outputURL: Self.pendingVideoURL, fileType: .mov) else { return false }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        // The camera's picture is landscape; the phone is held upright.
        input.transform = CGAffineTransform(rotationAngle: .pi / 2)
        guard writer.canAdd(input) else { return false }
        writer.add(input)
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
                DispatchQueue.main.async { notify?() }
            }
        }
    }
}
