import AVFoundation
import CoreImage
import CoreMotion
import SwiftUI
import UIKit
import Vision

/// Films the walk-through, watches each frame for things worth telling the agent, and keeps stills.
final class InspectionRecorder: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureFileOutputRecordingDelegate {
    // Shown on screen. Only changed on the main thread.
    @Published var cue: InspectionCue = .none
    @Published var room = ""
    @Published var elapsed: Double = 0
    @Published var damageBox: CGRect?
    /// What the live check thinks is damaged, in a word or two.
    @Published var damageWhat = ""
    @Published var marks = 0
    /// Damage recorded with Mark on the prompt: when, and what it was. Put on its row when filming ends.
    private(set) var damageMarks: [DamageNote] = []
    @Published var torchOn = false
    @Published var denied = false
    @Published var roomIsManual = false
    /// The room the picture says this is, while on Auto. Shown on its chip.
    @Published var autoRoom = ""
    /// Zoom as the Camera app shows it: 0.5 is the ultra-wide, 1 the main lens.
    @Published var zoom: CGFloat = 1
    @Published var hasUltraWide = false
    @Published var maxZoom: CGFloat = 1
    /// videoZoomFactor that shows as 1×: above 1 on a camera that includes the ultra-wide.
    private var zoomBase: CGFloat = 1

    let session = AVCaptureSession()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let dataOutput = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "inspection.session")
    private let frameQueue = DispatchQueue(label: "inspection.frames")
    private let motion = CMMotionManager()
    private let ciContext = CIContext()
    private var device: AVCaptureDevice?

    private let inspectionID: UUID
    /// The report's areas. Touched on frameQueue; areas can be added or removed while filming.
    private var roomNames: [String]
    private let live: InspectionAI.LiveCheck?
    private let liveEvery: Double
    private var liveTask: Task<Void, Never>?

    // Touched only on frameQueue.
    /// Video seconds for each camera frame, carried on across pauses and interruptions.
    private var clock: FilmingClock
    private var lastReading: Double = -10
    private var lastKeyFrame: Double = -10
    private var lastLive: Double = -10
    private var lastGrid: [Float] = []
    private var picker = CuePicker()
    private var frames: [KeyFrame] = []
    private var currentRoom: String
    private var roomSince: Double = 0
    private var manualRoom: String?
    /// The agent has tapped an area (or is filming guided). Until then the first area is only where
    /// filming starts, and the stills are sorted into rooms from what they show.
    @Published private(set) var pickedByHand = false
    /// The main thing in view, named as you walk: the phone's own guess at once, the live check's when it answers.
    @Published var liveItem = ""
    /// "Film the sticker on the oven, and any service tag": once per kind of appliance, shown for a few seconds.
    @Published var applianceCue: ApplianceKind?
    /// Touched on frameQueue: which appliances have been asked about, and what the detectors named lately.
    private var appliancePicker = ApplianceCuePicker()
    private var applianceLabels = Set<String>()
    private var liveAppliance = ""
    private var liveApplianceAt: Double = -10
    /// How many rows the live check has named so far.
    @Published var liveNamed = 0
    /// What the live check named, sure of it, while filming. Touched on frameQueue.
    private var sightings: [LiveSighting] = []
    private var sightingKeys = Set<String>()
    /// Smoke alarms and meters the live check named. Touched on frameQueue.
    private var safetySeen: [(kind: SafetySighting.Kind, time: Double, frame: Int?, reading: String?)] = []
    private var lastNamedAt: Double = -10
    private var markRequested = false
    /// Touched on frameQueue: the area in use was picked by the agent.
    private var chosenFQ = false
    private var lastAim: String?
    private var damageUntil: Double = -10
    private var liveBusy = false

    private let lock = NSLock()
    private var rotationRate: Double = 0
    /// Gravity along the axis out of the screen: which way the camera points (floor, wall, ceiling).
    private var gravityZ: Double = 0
    /// Gravity across and up the screen: how far the picture is turned from level.
    private var gravityX: Double = 0
    private var gravityY: Double = -1

    // Guidance and what is kept about each area. Touched only on frameQueue.
    private var coach = CaptureCoach()
    private var tracker = AreaStatsTracker()
    /// The latest on-device guess of the area, and how many checks in a row it has differed from the area picked.
    private var lastGuess: String?
    private var guessStreak = 0
    private var suggestOn = false
    private var pausedFQ = false
    /// Parts of the area (windows, doors) the classifier saw since the last reading.
    private var pendingLabels = Set<CoveragePart>()
    /// "Move closer" or "Hold still". Shown under the cues; never stops filming.
    @Published var coachPrompt: CoachPrompt = .none
    /// Auto as a suggestion only: "Looks like Kitchen — confirm?". Off until the agent turns it on.
    @Published var suggestionsOn = false
    @Published var suggestion = ""
    /// When Pause was pressed, for "Paused 1:23".
    @Published var pausedAt: Date?
    private var finish: (([KeyFrame], Double) -> Void)?

    /// Filming picks up where an earlier stretch ended: this many seconds in, after this many stills.
    private let resumeFrom: Double
    private let frameOffset: Int
    private let continuing: Bool
    /// Stills from an earlier stretch that have not been read yet. Kept in the list saved beside them.
    private let earlierFrames: [KeyFrame]
    /// Filming was cut off (a call, the screen locking) and has not picked up again yet.
    @Published var interrupted = false
    // Touched only on sessionQueue.
    private var cancelled = false
    private var clipNumber = 0
    // Touched only on frameQueue.
    private var recordingLive = true
    /// A new clip has been asked for; frames count again once it has really started.
    private var waitingForClip = false
    /// Paused with the Pause button: nothing is filmed until Resume. Shown on screen.
    @Published var paused = false
    // Touched only on sessionQueue.
    private var pauseRequested = false
    private var stoppingForPause = false
    /// Filming has ended for good: no clip starts after this.
    private var ended = false

    init(inspectionID: UUID, roomNames: [String], server: String, resumeFrom: Double = 0, frameOffset: Int = 0,
         continuing: Bool = false, earlierFrames: [KeyFrame] = []) {
        self.resumeFrom = resumeFrom
        self.frameOffset = frameOffset
        self.continuing = continuing
        self.earlierFrames = earlierFrames
        self.clock = FilmingClock(offset: resumeFrom)
        self.inspectionID = inspectionID
        self.roomNames = roomNames
        // The user's key if live cues are on, otherwise the analysis server if one is set.
        let checker = InspectionAI.liveChecker(server: server)
        self.live = checker?.check
        self.liveEvery = checker?.every ?? 3
        self.currentRoom = roomNames.first ?? "General"
        // The agent picks the area: the first one on the list is picked to start with. The picture's
        // own guess is only ever a suggestion to confirm.
        self.manualRoom = roomNames.first
        super.init()
        self.room = currentRoom
        self.roomIsManual = !roomNames.isEmpty
    }

    // MARK: Start and stop

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            guard let self else { return }
            guard granted else {
                DispatchQueue.main.async { self.denied = true }
                return
            }
            self.sessionQueue.async { self.configureAndRun() }
        }
    }

    /// The back camera, with the ultra-wide in it when the phone has one, so 0.5× works.
    private static func backCamera() -> AVCaptureDevice? {
        for type in [AVCaptureDevice.DeviceType.builtInTripleCamera, .builtInDualWideCamera] {
            if let d = AVCaptureDevice.default(type, for: .video, position: .back) { return d }
        }
        return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    }

    private func configureAndRun() {
        guard let camera = Self.backCamera(),
              let input = try? AVCaptureDeviceInput(device: camera) else {
            DispatchQueue.main.async { self.denied = true }
            return
        }
        device = camera
        // On a camera with the ultra-wide, zoom factor 1 is the ultra-wide and the main lens starts at the
        // first switch-over: that is "1×".
        let switchOver = camera.virtualDeviceSwitchOverVideoZoomFactors.first.map { CGFloat(truncating: $0) } ?? 1
        let ultra = camera.constituentDevices.contains { $0.deviceType == .builtInUltraWideCamera } && switchOver > 1
        let base: CGFloat = ultra ? switchOver : 1
        zoomBase = base
        let top = min(camera.maxAvailableVideoZoomFactor, base * 10) / base
        DispatchQueue.main.async {
            self.hasUltraWide = ultra
            self.maxZoom = max(1, top)
        }
        session.beginConfiguration()
        session.sessionPreset = .high
        if session.canAddInput(input) { session.addInput(input) }
        if session.canAddOutput(movieOutput) { session.addOutput(movieOutput) }
        dataOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        dataOutput.alwaysDiscardsLateVideoFrames = true
        dataOutput.setSampleBufferDelegate(self, queue: frameQueue)
        if session.canAddOutput(dataOutput) { session.addOutput(dataOutput) }
        for output in [movieOutput, dataOutput] as [AVCaptureOutput] {
            if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
        }
        session.commitConfiguration()
        session.startRunning()
        applyZoom(1)

        // The first stretch is the video itself. A later one is a clip, joined onto it when filming ends.
        var url = InspectionStore.videoURL(inspectionID)
        if continuing {
            url = nextClipURL()
        } else {
            try? FileManager.default.removeItem(at: url)
        }
        // The file is closed off every few seconds as it grows, so it still plays if the app is closed while filming.
        movieOutput.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)
        movieOutput.startRecording(to: url, recordingDelegate: self)
        NotificationCenter.default.addObserver(self, selector: #selector(pickUpAgain), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(pickUpAgain), name: AVCaptureSession.interruptionEndedNotification, object: session)

        if motion.isDeviceMotionAvailable {
            motion.deviceMotionUpdateInterval = 0.1
            motion.startDeviceMotionUpdates(to: OperationQueue()) { [weak self] data, _ in
                guard let self, let r = data?.rotationRate else { return }
                let magnitude = (r.x * r.x + r.y * r.y + r.z * r.z).squareRoot()
                let z = data?.gravity.z ?? 0
                self.lock.lock()
                self.rotationRate = magnitude
                self.gravityZ = z
                self.gravityX = data?.gravity.x ?? 0
                self.gravityY = data?.gravity.y ?? -1
                self.lock.unlock()
            }
        }
        DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = true }
    }

    /// Stops filming. `done` gets the stills and the length of the video, on the main thread.
    func stop(_ done: @escaping ([KeyFrame], Double) -> Void) {
        frameQueue.async { self.liveTask?.cancel() }
        sessionQueue.async {
            self.finish = done
            if self.movieOutput.isRecording {
                self.movieOutput.stopRecording()
            } else {
                self.finished()
            }
        }
    }

    /// The next unused clip file for this report. Called on sessionQueue.
    private func nextClipURL() -> URL {
        var n = max(clipNumber, 1)
        while FileManager.default.fileExists(atPath: InspectionStore.clipURL(inspectionID, n).path) { n += 1 }
        clipNumber = n + 1
        return InspectionStore.clipURL(inspectionID, n)
    }

    /// After a call or the screen locking: start a new clip so filming carries on in the same report.
    @objc private func pickUpAgain() {
        sessionQueue.async {
            guard !self.pauseRequested else { return }
            self.startNextClip()
        }
    }

    /// Starts the next clip of the same video. Called on sessionQueue.
    private func startNextClip() {
        guard !cancelled, !ended, finish == nil, device != nil, !movieOutput.isRecording else { return }
        if !session.isRunning { session.startRunning() }
        guard session.isRunning else { return }
        frameQueue.sync {
            // The clock carries on from the last moment filmed, so the gap is not in the video's time.
            self.clock.endStretch()
            self.recordingLive = false
            self.waitingForClip = true
        }
        movieOutput.startRecording(to: nextClipURL(), recordingDelegate: self)
        DispatchQueue.main.async { self.interrupted = false }
    }

    /// Pause: filming stops (nothing is recorded) until Resume. The room can be changed meanwhile.
    func pause() {
        guard !paused else { return }
        paused = true
        pausedAt = Date()
        cue = .none
        coachPrompt = .none
        suggestion = ""
        damageBox = nil
        // Nothing is read while paused: the frame in flight to the AI is dropped and no new one is sent.
        frameQueue.async {
            self.damageUntil = -10
            self.pausedFQ = true
            self.liveTask?.cancel()
            self.liveBusy = false
            self.markRequested = false
            self.coach.reset()
        }
        sessionQueue.async {
            self.pauseRequested = true
            if self.movieOutput.isRecording {
                self.stoppingForPause = true
                self.movieOutput.stopRecording()
            } else {
                self.frameQueue.async { self.recordingLive = false }
            }
        }
    }

    /// Resume: a new clip of the same video, in the room on the chips.
    func resume() {
        guard paused else { return }
        paused = false
        pausedAt = nil
        frameQueue.async {
            self.pausedFQ = false
            self.lastLive = self.lastReading
        }
        sessionQueue.async {
            self.pauseRequested = false
            // Still closing the last clip: the next one starts as soon as it has closed.
            if self.stoppingForPause { return }
            self.startNextClip()
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        frameQueue.async {
            guard self.waitingForClip else { return }
            self.waitingForClip = false
            self.recordingLive = true
        }
    }

    func cancel() {
        frameQueue.async { self.liveTask?.cancel() }
        sessionQueue.async {
            self.cancelled = true
            self.finish = nil
            if self.movieOutput.isRecording { self.movieOutput.stopRecording() }
            self.shutDown()
        }
    }

    private func shutDown() {
        NotificationCenter.default.removeObserver(self)
        motion.stopDeviceMotionUpdates()
        if session.isRunning { session.stopRunning() }
        DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func finished() {
        guard !ended else { return }
        ended = true
        shutDown()
        let done = finish
        finish = nil
        let id = inspectionID
        frameQueue.async {
            let frames = self.frames
            let length = frames.last?.time ?? 0
            // Clips from a second go, or from after an interruption, are joined onto the video first.
            Task {
                await ClipJoiner.joinClips(id)
                await MainActor.run { done?(frames, max(length, self.elapsed)) }
            }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        sessionQueue.async {
            if self.ended { return }
            if self.finish != nil {
                self.finished()
            } else if self.stoppingForPause {
                self.stoppingForPause = false
                self.frameQueue.async { self.recordingLive = false }
                if !self.pauseRequested { self.startNextClip() }
            } else if !self.cancelled {
                // Cut off by a call or the screen locking. What was filmed is kept; a new clip starts when the app is back.
                self.frameQueue.async { self.recordingLive = false }
                DispatchQueue.main.async { self.interrupted = true }
            }
        }
    }

    // MARK: Controls

    func toggleTorch() {
        sessionQueue.async {
            guard let device = self.device, device.hasTorch, (try? device.lockForConfiguration()) != nil else { return }
            let on = device.torchMode != .on
            device.torchMode = on ? .on : .off
            device.unlockForConfiguration()
            DispatchQueue.main.async { self.torchOn = on }
        }
    }

    /// Zooms to `value` as the Camera app counts it (0.5 is the ultra-wide). Both the video and the stills
    /// are of what is on screen.
    func setZoom(_ value: CGFloat) {
        let low: CGFloat = hasUltraWide ? 0.5 : 1
        let wanted = min(max(value, low), maxZoom)
        zoom = wanted
        sessionQueue.async { self.applyZoom(wanted) }
    }

    /// Called on sessionQueue.
    private func applyZoom(_ value: CGFloat) {
        guard let device, (try? device.lockForConfiguration()) != nil else { return }
        let factor = value * zoomBase
        device.videoZoomFactor = min(max(factor, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
        device.unlockForConfiguration()
    }

    /// Keeps the next frame as a marked still.
    func markThis() {
        frameQueue.async { self.markRequested = true }
        marks += 1
    }

    /// Mark on the damage prompt: the still is kept, and what looked damaged goes with it.
    func markDamage() {
        damageMarks.append(DamageNote(time: elapsed, item: damageWhat))
        notingMark = damageMarks.count - 1
        markedWhat = damageWhat
        markThis()
    }

    /// The Mark button with no prompt showing: a still of what the agent saw, with room for a note.
    func markManual() {
        damageMarks.append(DamageNote(time: elapsed, item: ""))
        notingMark = damageMarks.count - 1
        markedWhat = ""
        markThis()
    }

    /// The mark a note can still be added to, while its "Photo saved" card is up.
    @Published var notingMark: Int?
    @Published var markedWhat = ""

    /// The optional note typed after Mark. It goes on the row with the photo.
    func finishNote(_ text: String) {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = notingMark, damageMarks.indices.contains(i), !said.isEmpty { damageMarks[i].note = said }
        notingMark = nil
    }

    /// How long each room was filmed, and how much of that was too dark to see. Touched on frameQueue.
    private var roomSeconds: [String: Double] = [:]
    private var darkSeconds: [String: Double] = [:]

    /// Rooms that were too dark for most of their footage. Read after filming has stopped.
    func darkRooms() -> [String] {
        frameQueue.sync { ReportDarkness.darkRooms(filmed: roomSeconds, dark: darkSeconds) }
    }

    /// "Dismiss" on the damage prompt: the box and the prompt go until something else is seen.
    func dismissDamage() {
        frameQueue.async { self.damageUntil = -10 }
        damageBox = nil
        if cue == .damage { cue = .none }
    }

    /// The agent says which room this is. `nil` goes back to working it out from the picture.
    /// `picked` false only names where filming starts: the stills are still sorted from what they show.
    func setRoom(_ name: String?, picked: Bool = true) {
        roomIsManual = name != nil
        if picked { pickedByHand = name != nil }
        let changed = name != nil && name != room
        if let name = name { room = name } else { autoRoom = room }
        suggestion = ""
        if changed { showAreaTip() }
        frameQueue.async {
            self.manualRoom = name
            self.chosenFQ = picked && name != nil
            self.guessStreak = 0
            if let name, name != self.currentRoom {
                // Leaving an area: what of it was seen, said once and never in the way.
                let note = AreaCoverage.leavingText(self.tracker.stats(for: self.currentRoom))
                self.currentRoom = name
                self.roomSince = self.lastReading
                self.coach.reset()
                if let note { DispatchQueue.main.async { self.showLeaving(note) } }
            }
        }
    }

    /// "Move closer to walls, floors and ceilings and hold for a moment", for a few seconds as an area starts.
    @Published var areaTip = false
    /// What was seen of the area just left ("Kitchen: floor, walls and ceiling seen. Not seen yet: doors.").
    @Published var leavingNote = ""

    /// Areas the camera has been in, so one that was filmed can't be taken off the list.
    @Published private(set) var filmedAreas = Set<String>()

    func areaWasFilmed(_ name: String) -> Bool { filmedAreas.contains(name) }

    func showAreaTip() {
        areaTip = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.areaTip = false }
    }

    private func showLeaving(_ text: String) {
        leavingNote = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            if self?.leavingNote == text { self?.leavingNote = "" }
        }
    }

    /// Areas added or taken off while filming.
    func updateRooms(_ names: [String]) {
        frameQueue.async { self.roomNames = names }
    }

    /// Turns the "Looks like Kitchen — confirm?" suggestions on or off.
    func setSuggestions(_ on: Bool) {
        suggestionsOn = on
        if !on { suggestion = "" }
        frameQueue.async {
            self.suggestOn = on
            self.guessStreak = 0
        }
    }

    /// "Confirm" on the suggestion: that area is picked.
    func acceptSuggestion() {
        let name = suggestion
        guard !name.isEmpty else { return }
        setRoom(name)
    }

    /// How each area was filmed. Read after filming has stopped.
    func areaStats() -> [AreaCaptureStats] {
        frameQueue.sync { tracker.stats }
    }

    // MARK: Frames

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let stamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        guard recordingLive, !pausedFQ else { return }
        let t = clock.time(forStamp: stamp)

        let wantsMark = markRequested
        if wantsMark || t - lastKeyFrame >= FrameSampling.keyFrameEvery {
            markRequested = false
            if !wantsMark { lastKeyFrame = t }
            saveKeyFrame(buffer, time: t, marked: wantsMark)
        }

        guard t - lastReading >= 0.5 else { return }
        lastReading = t
        guard let stats = Self.measure(buffer, previous: lastGrid) else { return }
        lastGrid = stats.grid

        // The picture's own guess of the area, every two seconds: it moves the area only on the old
        // Auto; otherwise it is kept beside each still and, when asked for, offered as a suggestion.
        if Int(t * 2) % 4 == 0 {
            let seen = classifyRoom(buffer)
            lastGuess = seen.room
            pendingLabels.formUnion(CoveragePart.parts(fromLabels: seen.labels))
            applianceLabels = Set(seen.labels)
            // The phone's own name for the main thing in view, until the live check names it.
            if t - lastNamedAt > 4 {
                let named = LiveNaming.item(forClassifierLabels: seen.labels) ?? ""
                DispatchQueue.main.async { if self.liveItem != named, !self.paused { self.liveItem = named } }
            }
            if manualRoom == nil, let guess = seen.room, guess != currentRoom {
                currentRoom = guess
                roomSince = t
                DispatchQueue.main.async { self.autoRoom = guess }
            } else if manualRoom != nil {
                if let guess = seen.room, guess != currentRoom { guessStreak += 1 } else { guessStreak = 0 }
                let offer = suggestOn && guessStreak >= 2 ? (seen.room ?? "") : ""
                DispatchQueue.main.async { if self.suggestion != offer, !self.paused { self.suggestion = offer } }
            }
        }
        maybeAskServer(buffer, time: t)

        lock.lock()
        let rotation = rotationRate
        let gz = gravityZ
        lock.unlock()
        let lens = device.map { Double($0.lensPosition) }
        let sample = CaptureSample(rotation: rotation, change: stats.change, sharpness: stats.sharpness, lensPosition: lens,
                                   aim: CoveragePart.aim(gravityZ: gz), labels: pendingLabels)
        pendingLabels = []
        tracker.add(sample, area: currentRoom, seconds: 0.5)
        lastAim = sample.aim?.rawValue
        let prompt = coach.update(sample, time: t)
        let reading = FrameReading(brightness: stats.brightness, sharpness: stats.sharpness, contrast: stats.contrast,
                                   rotation: rotation, change: stats.change, possibleDamage: t < damageUntil,
                                   room: currentRoom, secondsInRoom: t - roomSince)
        let next = picker.update(reading, time: t)
        // An appliance seen for the first time in a kitchen, laundry, bathroom or outside: film its plate.
        var named = applianceLabels
        if t - liveApplianceAt < 6, !liveAppliance.isEmpty { named.insert(liveAppliance) }
        var area = RoomMatcher.family(of: currentRoom)
        if !ApplianceCuePicker.areaWanted(area), let guess = lastGuess { area = RoomMatcher.family(of: guess) }
        let appliance = next == .damage ? nil : appliancePicker.update(seen: named, area: area, time: t)
        let roomNow = currentRoom
        roomSeconds[roomNow, default: 0] += 0.5
        if next == .lights || stats.brightness < ReportDarkness.darkBelow { darkSeconds[roomNow, default: 0] += 0.5 }
        let showBox = t < damageUntil
        DispatchQueue.main.async {
            self.elapsed = t
            if !self.filmedAreas.contains(roomNow) { self.filmedAreas.insert(roomNow) }
            if self.cue != next { self.cue = next }
            if self.applianceCue != appliance { self.applianceCue = appliance }
            if self.coachPrompt != prompt { self.coachPrompt = prompt }
            if !self.roomIsManual, self.room != roomNow { self.room = roomNow }
            if !showBox, self.damageBox != nil { self.damageBox = nil }
        }
    }

    private func saveKeyFrame(_ buffer: CVPixelBuffer, time: Double, marked: Bool) {
        let index = frameOffset + frames.count
        let image = CIImage(cvPixelBuffer: buffer)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let data = ciContext.jpegRepresentation(of: image, colorSpace: space, options: [:]) else { return }
        try? data.write(to: InspectionStore.frameURL(inspectionID, index), options: .atomic)
        lock.lock()
        let (gx, gy, gz) = (gravityX, gravityY, gravityZ)
        lock.unlock()
        var still = KeyFrame(index: index, time: time, room: currentRoom, marked: marked, chosen: manualRoom != nil && chosenFQ,
                             guess: lastGuess, aim: lastAim)
        still.roll = FrameLevel.roll(gravityX: gx, gravityY: gy, gravityZ: gz)
        frames.append(still)
        // The list of stills is kept beside them as it grows, so a report can still be made if the app closes.
        if marked || frames.count % 5 == 0 {
            PendingAnalysis.save(PendingAnalysis(frames: earlierFrames + frames, positions: [:], homeID: nil), for: inspectionID)
        }
    }

    private func maybeAskServer(_ buffer: CVPixelBuffer, time: Double) {
        guard let live, !liveBusy, time - lastLive >= liveEvery else { return }
        lastLive = time
        // A hot phone does less: no live checks at serious and above, as on a scan.
        guard InspectionAI.coolEnough else { return }
        let stillIndex = frames.last.map(\.index)
        guard let cg = ciContext.createCGImage(CIImage(cvPixelBuffer: buffer), from: CIImage(cvPixelBuffer: buffer).extent),
              let jpeg = ServerAnalyzer.smallJPEG(UIImage(cgImage: cg)) else { return }
        liveBusy = true
        let room = currentRoom
        liveTask = Task { [weak self] in
            let reply = await live(room, jpeg)
            guard let self, !Task.isCancelled else { return }
            self.frameQueue.async {
                self.liveBusy = false
                guard !self.pausedFQ, let reply else { return }
                self.noteSighting(reply, time: time, frame: stillIndex)
                guard reply.damage else { return }
                // Long enough to move closer and tap Mark.
                self.damageUntil = self.lastReading + 10
                self.markRequested = true
                let box = reply.box
                let what = reply.what ?? ""
                DispatchQueue.main.async {
                    self.damageWhat = what
                    if let b = box, b.count == 4 {
                        self.damageBox = CGRect(x: b[0], y: b[1], width: b[2], height: b[3])
                    } else {
                        self.damageBox = nil
                    }
                }
            }
        }
    }

    /// What the live check named goes onto its row when filming ends; smoke alarms and meters onto
    /// the Checks card. Called on frameQueue.
    private func noteSighting(_ reply: ServerAnalyzer.LiveReply, time: Double, frame: Int?) {
        guard var seen = reply.sighting else { return }
        seen.time = time
        seen.frameIndex = frame
        lastNamedAt = lastReading
        if ApplianceKind(word: seen.item) != nil {
            liveAppliance = seen.item
            liveApplianceAt = lastReading
        }
        let name = seen.item.prefix(1).uppercased() + seen.item.dropFirst()
        if let kind = SafetySighting.Kind(word: seen.item), seen.sure {
            safetySeen.append((kind, time, frame, reply.reading))
        }
        if seen.sure, seen.clean != nil || seen.undamaged != nil {
            sightings.append(seen)
            sightingKeys.insert(currentRoom + "|" + ConditionReport.normalise(seen.item))
        }
        let count = sightingKeys.count
        DispatchQueue.main.async {
            if !self.paused { self.liveItem = name }
            self.liveNamed = count
        }
    }

    /// What the live check named while filming. Read after filming has stopped.
    func liveSightings() -> [LiveSighting] { frameQueue.sync { sightings } }

    /// Smoke alarms and meters named while filming, as sightings in `report`'s rooms.
    func liveSafety(in report: ConditionReport) -> [SafetySighting] {
        let list = frameQueue.sync { safetySeen }
        return list.compactMap { s in
            guard let room = report.room(at: s.time) else { return nil }
            return SafetySighting(kind: s.kind, room: room, frameIndex: s.frame, reading: s.reading, sure: true)
        }
    }

    // MARK: Which room

    /// The area the picture looks like, and the classifier's labels (for windows and doors seen).
    private func classifyRoom(_ buffer: CVPixelBuffer) -> (room: String?, labels: [String]) {
        let request = VNClassifyImageRequest()
        guard (try? VNImageRequestHandler(cvPixelBuffer: buffer, options: [:]).perform([request])) != nil,
              let results = request.results else { return (nil, []) }
        let labels = results.prefix(20).filter { $0.confidence > 0.2 }.map(\.identifier)
        for result in results.prefix(8) where result.confidence > 0.25 {
            if let kind = Self.roomKind(result.identifier), let name = bestRoom(for: kind) { return (name, labels) }
        }
        return (nil, labels)
    }

    static func roomKind(_ identifier: String) -> String? {
        let id = identifier.lowercased()
        let table: [(String, [String])] = [
            ("kitchen", ["kitchen", "oven", "stove", "refrigerator", "dishwasher"]),
            ("bath", ["bathroom", "bathtub", "shower", "toilet"]),
            ("laundry", ["laundry", "washing_machine", "dryer"]),
            ("bed", ["bedroom", "bed"]),
            ("dining", ["dining"]),
            ("lounge", ["living_room", "sofa", "couch", "television", "fireplace"]),
            ("entrance", ["hallway", "corridor", "entryway", "foyer", "door"]),
            ("general", ["outdoor", "garden", "yard", "patio", "garage", "lawn", "grass", "fence", "driveway", "pool", "sky"]),
        ]
        return table.first { $0.1.contains { id.contains($0) } }?.0
    }

    /// The report's room for a kind of space, by any of its names ("Formal living" is a lounge).
    /// Stays in the current room if it already fits.
    private func bestRoom(for kind: String) -> String? {
        let families: [String]
        switch kind {
        case "bath": families = ["bathroom", "ensuite", "toilet"]
        case "bed": families = ["bedroom"]
        case "general": families = ["outside", "garage"]
        default: families = [kind]
        }
        let matches = roomNames.filter { families.contains(RoomMatcher.family(of: $0) ?? "") }
        if matches.contains(currentRoom) { return currentRoom }
        return matches.first
    }

    // MARK: Measuring a frame

    struct Stats {
        var brightness: Double
        var contrast: Double
        var change: Double
        var sharpness: Double
        var grid: [Float]
    }

    /// Reads the brightness plane only. Cheap enough to run twice a second.
    static func measure(_ buffer: CVPixelBuffer, previous: [Float]) -> Stats? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0), height = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        guard width > 64, height > 64 else { return nil }
        let pixels = base.assumingMemoryBound(to: UInt8.self)

        // A coarse grid for brightness, contrast and how much the picture moved.
        let gw = 32, gh = 32
        var grid = [Float](repeating: 0, count: gw * gh)
        var sum = 0.0, sumSquares = 0.0
        for gy in 0..<gh {
            for gx in 0..<gw {
                let x = (gx * 2 + 1) * width / (gw * 2), y = (gy * 2 + 1) * height / (gh * 2)
                let v = Float(pixels[y * stride + x]) / 255
                grid[gy * gw + gx] = v
                sum += Double(v)
                sumSquares += Double(v) * Double(v)
            }
        }
        let n = Double(gw * gh)
        let mean = sum / n
        let contrast = max(0, sumSquares / n - mean * mean).squareRoot()
        var change = 0.0
        if previous.count == grid.count {
            for i in grid.indices { change += Double(abs(grid[i] - previous[i])) }
            change /= n
        }

        // Sharpness: how much fine detail there is in the middle of the frame.
        let sw = 120, sh = 120
        let x0 = width / 2 - sw, y0 = height / 2 - sh
        var lapSum = 0.0, lapSquares = 0.0, count = 0.0
        var y = 1
        while y < sh * 2 - 1 {
            var x = 1
            while x < sw * 2 - 1 {
                let p = (y0 + y) * stride + (x0 + x)
                let centre = Double(pixels[p]) * 4
                let around = Double(pixels[p - 2]) + Double(pixels[p + 2]) + Double(pixels[p - 2 * stride]) + Double(pixels[p + 2 * stride])
                let lap = (centre - around) / 255
                lapSum += lap
                lapSquares += lap * lap
                count += 1
                x += 2
            }
            y += 2
        }
        let lapMean = lapSum / max(count, 1)
        let sharpness = max(0, lapSquares / max(count, 1) - lapMean * lapMean)
        return Stats(brightness: mean, contrast: contrast, change: change, sharpness: sharpness, grid: grid)
    }
}

// MARK: - Screen

private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        if let layer = view.layer as? AVCaptureVideoPreviewLayer {
            layer.session = session
            layer.videoGravity = .resizeAspectFill
        }
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}
}

/// Films the home, then fills in the report. Calls `done` with the saved report, or nil if cancelled.
struct InspectionRecordView: View {
    let report: ConditionReport
    var done: (ConditionReport?) -> Void
    @EnvironmentObject private var store: InspectionStore
    @StateObject private var recorder: InspectionRecorder
    @State private var analysing = false
    @State private var step = "Sorting the video into rooms…"
    @State private var confirmCancel = false
    /// Spoken notes, if the agent turns the microphone on.
    @StateObject private var speech = SpokenNoteTaker()
    /// Guided filming: one room at a time, in the order of the form.
    private let guided: Bool
    @State private var guideStep = 0
    @State private var skipped: Set<Int> = []
    /// The first time: what the app picks up and what to note, before filming starts.
    @AppStorage(InspectionTips.seenKey) private var tipsSeen = false
    @State private var showTips = false
    @State private var showNoteHelp = false
    @State private var started = false
    @State private var pinchFrom: CGFloat?
    /// Spoken notes were on when filming was paused: they come back on at Resume.
    @State private var speechWasOn = false
    /// The report as filming goes: areas can be added or taken off on the way round.
    @State private var draft: ConditionReport
    @State private var addingArea = false
    /// An area just taken off the list, for Undo.
    @State private var areaUndo = UndoShelf<ConditionReport>()

    /// Adding to a report that already has a video: nothing already there is replaced or deleted.
    private let continuing: Bool
    /// Stills from before that are still waiting to be read.
    private let earlier: [KeyFrame]

    init(report: ConditionReport, server: String, guided: Bool = false, continuing: Bool = false, done: @escaping (ConditionReport?) -> Void) {
        self.report = report
        self.done = done
        _draft = State(initialValue: report)
        self.guided = guided && !report.rooms.isEmpty
        let adding = continuing && report.hasVideo
        self.continuing = adding
        let waiting = adding ? (PendingAnalysis.load(report.id)?.frames ?? []) : []
        self.earlier = waiting
        _recorder = StateObject(wrappedValue: InspectionRecorder(
            inspectionID: report.id, roomNames: report.rooms.map(\.name), server: server,
            resumeFrom: adding ? report.videoSeconds : 0,
            frameOffset: adding ? ClipJoiner.stillCount(report.id) : 0,
            continuing: adding, earlierFrames: waiting))
    }

    var body: some View {
        ZStack {
            if analysing {
                analysingView
            } else if recorder.denied {
                deniedView
            } else {
                CameraPreview(session: recorder.session).ignoresSafeArea()
                    .gesture(pinch)
                GeometryReader { geo in
                    if let box = recorder.damageBox {
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.white, lineWidth: 2)
                            .shadow(color: .white.opacity(0.8), radius: 14)
                            .frame(width: box.width * geo.size.width, height: box.height * geo.size.height)
                            .position(x: box.midX * geo.size.width, y: box.midY * geo.size.height)
                        // The flag sits on the box's corner, so it is plain what was seen.
                        Image(systemName: "flag.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(Color(red: 0.85, green: 0.25, blue: 0.2), in: Circle())
                            .position(x: box.minX * geo.size.width, y: box.minY * geo.size.height)
                    }
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
                chrome
                if showTips {
                    InspectionTipsView(startTitle: "Start filming") {
                        tipsSeen = true
                        showTips = false
                        begin()
                    }
                    .transition(.opacity)
                }
            }
        }
        .statusBarHidden(!analysing)
        .coachVoice(analysing ? nil : filmVoiceLine, talking: speech.listening || recorder.notingMark != nil)
        .onChange(of: recorder.applianceCue) { _, kind in
            // Said once: the picker asks about each kind of appliance only once.
            if let kind = kind, !analysing { CoachSpeaker.shared.offerSpoken(ApplianceCuePicker.text(kind)) }
        }
        .undoToast(areaUndo.offer?.label, id: areaUndo.offer?.id, alignment: .center,
                   undo: undoRemoveArea, expire: { areaUndo.expire() })
        .onAppear {
            let filming = recorder
            speech.now = { (filming.elapsed, filming.room) }
            // The first inspection starts with the tips; filming waits for "Start filming".
            if !tipsSeen && !continuing { showTips = true } else { begin() }
        }
        .sheet(isPresented: $showNoteHelp) {
            InspectionTipsView(startTitle: "Back to filming") { showNoteHelp = false }
        }
        .onDisappear { speech.stop() }
        .confirmationDialog(continuing ? "Stop filming?" : "Stop this inspection?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button(continuing ? "Discard what was just filmed" : "Discard video", role: .destructive) {
                speech.stop()
                recorder.cancel()
                if continuing {
                    // The report and its earlier video stay exactly as they were.
                    ClipJoiner.discardClips(report.id)
                    done(report)
                } else {
                    store.delete(report.id)
                    done(nil)
                }
            }
            Button("Keep filming", role: .cancel) {}
        }
    }

    private func begin() {
        guard !started else { return }
        started = true
        recorder.start()
        // Filming starts in the first area; until the agent taps one, the video is sorted into rooms
        // from what it shows. Guided filming picks each area as it goes.
        if let first = report.rooms.first { recorder.setRoom(first.name, picked: guided) }
        recorder.showAreaTip()
    }

    /// Pinch the picture to zoom, as in the Camera app.
    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let from = pinchFrom ?? recorder.zoom
                if pinchFrom == nil { pinchFrom = from }
                recorder.setZoom(from * value.magnification)
            }
            .onEnded { _ in pinchFrom = nil }
    }

    /// 0.5×, 1× and 2×; the one in use shows the zoom exactly.
    private var zoomButtons: some View {
        let stops: [CGFloat] = (recorder.hasUltraWide ? [0.5] : []) + [1, 2].filter { $0 <= recorder.maxZoom + 0.01 }
        let current = stops.last { $0 <= recorder.zoom + 0.01 } ?? stops.first ?? 1
        return HStack(spacing: 4) {
            ForEach(stops, id: \.self) { stop in
                let on = stop == current
                Button { recorder.setZoom(stop) } label: {
                    Text(on ? Self.zoomText(recorder.zoom) + "×" : Self.zoomText(stop))
                        .font(.system(size: on ? 13 : 12, weight: .bold)).monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(width: on ? 42 : 34, height: on ? 42 : 34)
                        .background(Color.black.opacity(on ? 0.75 : 0.45), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Zoom \(Self.zoomText(stop)) times")
            }
        }
        .padding(4)
        .background(Color.black.opacity(0.25), in: Capsule())
    }

    static func zoomText(_ z: CGFloat) -> String {
        if abs(z - z.rounded()) < 0.05 { return String(Int(z.rounded())) }
        return z < 1 ? String(format: ".%d", Int((z * 10).rounded())) : String(format: "%.1f", z)
    }

    /// The room names, big enough to hit while walking, with a line saying what they are for.
    private var roomPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(pickerLine)
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .lineLimit(2)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Color.black.opacity(0.6), in: Capsule())
                Spacer(minLength: 0)
                Button { showNoteHelp = true } label: {
                    Text("What to note").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Color.black.opacity(0.6), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if let next = nextArea {
                            nextChip(next).id("next-chip")
                        }
                        ForEach(draft.rooms) { room in
                            roomChip(room.name, selected: recorder.roomIsManual && recorder.room == room.name,
                                     guessed: !recorder.roomIsManual && recorder.room == room.name) { recorder.setRoom(room.name) }
                                .id(room.name)
                                .contextMenu { removeAreaButton(room) }
                        }
                        addAreaChip
                        suggestChip
                    }
                    .padding(.horizontal, 20)
                }
                // On Auto, the chip of the room the picture says this is lights up and comes into view.
                .onChange(of: recorder.room) { _, name in
                    withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(name, anchor: .center) }
                }
            }
        }
    }

    private var pickerLine: String {
        if !recorder.pickedByHand { return "Just film. Rooms are sorted from the video, or tap an area." }
        return recorder.roomIsManual ? "In the \(recorder.room). Tap the next area as you walk in." : "Tap the area you're in"
    }

    /// The main thing in view, named as you walk, and how many rows are filled so far.
    @ViewBuilder
    private var liveChip: some View {
        if !recorder.liveItem.isEmpty, !recorder.paused {
            HStack(spacing: 6) {
                Image(systemName: "tag.fill").font(.system(size: 11, weight: .semibold))
                Text(recorder.liveItem).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if recorder.liveNamed > 0 {
                    Text("· \(recorder.liveNamed) filled").font(.system(size: 12, weight: .medium)).opacity(0.8)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10).frame(height: 28)
            .background(Color.black.opacity(0.55), in: Capsule())
            .accessibilityLabel("In view: \(recorder.liveItem)")
            .transition(.opacity)
        }
    }

    /// The area after the one being filmed, for "Next area". Nil at the end of the list.
    private var nextArea: String? {
        ConditionReport.name(after: recorder.room, in: draft.rooms.map(\.name))
    }

    /// "Next: Bedroom 2 ›": one tap to start the next area on the list.
    private func nextChip(_ name: String) -> some View {
        Button { recorder.setRoom(name) } label: {
            HStack(spacing: 4) {
                Text("Next: \(name)").font(.system(size: 15, weight: .bold))
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 16)
            .frame(height: 42)
            .background(Color.yellow, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Next area, \(name)")
    }

    /// "+ Area": one more bedroom, bathroom, toilet or any other area, added to the list while filming.
    private var addAreaChip: some View {
        Menu {
            ForEach(AreaType.allCases.filter { $0 != .other }) { type in
                Button(type.baseName) { addArea(type) }
            }
        } label: {
            Label("Area", systemImage: "plus")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 42)
                .background(Color.black.opacity(0.55), in: Capsule())
        }
        .accessibilityLabel("Add an area")
    }

    /// Auto is only ever a suggestion to confirm, and only when turned on here.
    private var suggestChip: some View {
        Button { recorder.setSuggestions(!recorder.suggestionsOn) } label: {
            Label(recorder.suggestionsOn ? "Suggest on" : "Suggest", systemImage: "sparkles")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(recorder.suggestionsOn ? Color.black : Color.white)
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(recorder.suggestionsOn ? Color.white : Color.black.opacity(0.45), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(recorder.suggestionsOn ? "Stop suggesting the area" : "Suggest the area from the picture")
    }

    @ViewBuilder
    private func removeAreaButton(_ room: ReportRoom) -> some View {
        let filmed = recorder.room == room.name || recorder.areaWasFilmed(room.name)
        if !filmed, !ConditionReport.hasContent(room) {
            Button("Remove \(room.name)", systemImage: "trash", role: .destructive) { removeArea(room.name) }
        }
    }

    private func addArea(_ type: AreaType) {
        let name = draft.addArea(type)
        areasChanged()
        recorder.setRoom(name)
    }

    private func removeArea(_ name: String) {
        let before = draft
        guard draft.removeArea(named: name) else { return }
        areaUndo.keep(UndoLabels.removed(name), before: before)
        areasChanged()
    }

    private func undoRemoveArea() {
        guard let before = areaUndo.take() else { return }
        draft = before
        areasChanged()
    }

    /// The new list goes to the recorder and is saved, so it is there if the app closes.
    private func areasChanged() {
        recorder.updateRooms(draft.rooms.map(\.name))
        if let layout = draft.capture?.layout { LayoutMemory.remember(layout, for: draft.address) }
        store.save(draft)
    }

    /// "Looks like Kitchen — confirm?", when suggestions are on and the picture says another area.
    private var suggestionCard: some View {
        HStack(spacing: 10) {
            Text("Looks like \(recorder.suggestion). Confirm?")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button("Not now") { recorder.suggestion = "" }
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
            Button("Confirm") { recorder.acceptSuggestion() }
                .font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                .padding(.horizontal, 14).frame(height: 36)
                .background(.black, in: Capsule())
        }
        .buttonStyle(.plain)
        .padding(12)
        .background(.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 20)
    }

    /// A tip as each area starts, and what was seen of the one just left. Neither stops anything.
    @ViewBuilder
    private var areaNotes: some View {
        if recorder.areaTip {
            infoCapsule(CaptureCoach.areaTip, symbol: "viewfinder")
        }
        if !recorder.leavingNote.isEmpty {
            infoCapsule(recorder.leavingNote, symbol: "checklist")
        }
    }

    private func infoCapsule(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 20)
            .transition(.opacity)
    }

    /// "Now film the kitchen: benches, oven, sink", with the way on to the next room.
    private var guideCard: some View {
        let steps = draft.guidedSteps
        let finished = guideStep >= steps.count
        return VStack(alignment: .leading, spacing: 10) {
            ProgressView(value: Double(min(guideStep, steps.count)), total: Double(max(steps.count, 1)))
                .tint(.white)
            Text(finished ? "All rooms filmed" : "Room \(guideStep + 1) of \(steps.count)")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
            Text(finished ? "Tap Finish inspection, or go back to a room you missed." : steps[guideStep].prompt)
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if guideStep > 0 {
                    guideButton("Back") { goTo(guideStep - 1) }
                }
                if !finished {
                    guideButton("Skip room") {
                        skipped.insert(guideStep)
                        goTo(guideStep + 1)
                    }
                    guideButton(guideStep == steps.count - 1 ? "Done with rooms" : "Next room", strong: true) { goTo(guideStep + 1) }
                }
            }
        }
        .padding(14)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 20)
    }

    private func guideButton(_ title: String, strong: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(strong ? Color.black : Color.white)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(strong ? Color.white : Color.white.opacity(0.18), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// Frames filmed from now on belong to that room.
    private func goTo(_ step: Int) {
        let rooms = draft.rooms
        guideStep = max(0, min(step, rooms.count))
        if rooms.indices.contains(guideStep) { recorder.setRoom(rooms[guideStep].name) }
    }

    /// The line the coach says out loud while filming: the same as the main line on the screen.
    private var filmVoiceLine: String? {
        guard !recorder.paused else { return nil }
        if recorder.cue == .damage { return "Looks damaged. Move closer and hold" }
        if recorder.cue == .none, recorder.coachPrompt != .none { return recorder.coachPrompt.text }
        if recorder.cue != .none { return recorder.cue.text }
        if recorder.areaTip { return CaptureCoach.areaTip }
        if guided, draft.guidedSteps.indices.contains(guideStep) { return draft.guidedSteps[guideStep].prompt }
        return nil
    }

    private var chrome: some View {
        VStack(spacing: 12) {
            HStack {
                FloatingIconButton(system: "xmark", label: "Stop") { confirmCancel = true }
                Spacer()
                HStack(spacing: 8) {
                    if recorder.paused {
                        Image(systemName: "pause.fill").font(.system(size: 10, weight: .bold))
                    } else {
                        Circle().fill(Color.red).frame(width: 8, height: 8)
                    }
                    Text("\(recorder.paused ? "Paused" : timeText) · \(recorder.room)\(recorder.roomIsManual || guided ? "" : " (auto)")").monospacedDigit().lineLimit(1)
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(.black.opacity(0.55), in: Capsule())
                Spacer()
                CoachVoiceButton()
                FloatingIconButton(system: speech.listening ? "mic.fill" : "mic.slash", label: speech.listening ? "Stop spoken notes" : "Spoken notes") { speech.toggle() }
                FloatingIconButton(system: recorder.torchOn ? "flashlight.on.fill" : "flashlight.off.fill", label: "Torch") { recorder.toggleTorch() }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)

            if guided {
                guideCard
            } else {
                roomPicker
            }
            if !recorder.paused {
                areaNotes
                if !recorder.suggestion.isEmpty { suggestionCard }
            }

            Spacer()

            if speech.listening {
                Text(speech.heard.isEmpty ? "Listening. Say what you see." : speech.heard)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, 20)
            }
            if recorder.paused {
                pausedBanner
            } else if recorder.interrupted {
                Text("Filming was interrupted. What you filmed is kept, and filming carries on here.")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Color.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, 20)
            }
            if recorder.notingMark != nil {
                MarkNoteCard(what: recorder.markedWhat, room: recorder.room) { text in recorder.finishNote(text) }
                    .padding(.horizontal, 20)
            } else if recorder.cue == .damage {
                // A small flag, never a card: what the live check thinks is damaged. A still is already kept;
                // one tap marks it for the report. It goes by itself, and filming never stops for it.
                DamageFlag(what: recorder.damageWhat) {
                    recorder.markDamage()
                    recorder.dismissDamage()
                }
                .padding(.horizontal, 20)
            } else if let kind = recorder.applianceCue, !recorder.paused {
                // The plate is the evidence of the appliance's age: asked for once, on first sighting.
                Text(ApplianceCuePicker.text(kind))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(Color.black.opacity(0.6), in: Capsule())
                    .padding(.horizontal, 20)
            } else if recorder.cue == .none, recorder.coachPrompt != .none, !recorder.paused {
                // "Move closer" or "Hold still": a nudge, never a stop.
                Text(recorder.coachPrompt.text)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(Color.yellow, in: Capsule())
            } else if recorder.cue != .none {
                Text(recorder.cue.text)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(Color.black.opacity(0.6), in: Capsule())
            }
            liveChip
            if !recorder.paused { zoomButtons }
            bottomButtons
        }
    }

    /// Pause or Resume, Mark, and Finish, big enough to hit while walking.
    private var bottomButtons: some View {
        HStack(spacing: 10) {
            Button { togglePause() } label: {
                Label(recorder.paused ? "Resume" : "Pause", systemImage: recorder.paused ? "record.circle" : "pause.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(recorder.paused ? Color.black : Color.white)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(recorder.paused ? Color.white : Color.black.opacity(0.6), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(recorder.paused ? "Resume filming" : "Pause filming")
            if !recorder.paused {
                Button { recorder.markManual() } label: {
                    Label(recorder.marks == 0 ? "Mark" : "Mark (\(recorder.marks))", systemImage: "camera.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(.black.opacity(0.6), in: Capsule())
                }
            }
            Button("Finish") { finish() }
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(recorder.paused ? Color.white : Color.black)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(recorder.paused ? Color.black.opacity(0.6) : Color.white, in: Capsule())
                .accessibilityLabel("Finish inspection")
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    /// While paused: nothing is filmed or read, and the room can be changed before carrying on.
    private var pausedBanner: some View {
        VStack(spacing: 8) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text("Paused \(pausedText(at: context.date)). Nothing is being filmed.").font(.system(size: 16, weight: .semibold))
                    .monospacedDigit()
            }
            Text("Walk to the next area, then Resume, or tap Next area. Going back to an area adds to it.")
                .font(.system(size: 13)).opacity(0.85)
                .fixedSize(horizontal: false, vertical: true)
            if let next = nextArea {
                Button { nextAreaFromPause(next) } label: {
                    Text("Next area: \(next)").font(.system(size: 15, weight: .bold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.yellow, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 20)
    }

    private func pausedText(at now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(recorder.pausedAt ?? now)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "Next area" on the paused card: that area is picked and filming carries on in it.
    private func nextAreaFromPause(_ name: String) {
        recorder.setRoom(name)
        togglePause()
    }

    private func togglePause() {
        if recorder.paused {
            recorder.resume()
            if speechWasOn { speech.start() }
            speechWasOn = false
        } else {
            speechWasOn = speech.listening
            speech.stop()
            recorder.pause()
        }
    }

    /// `guessed`: on Auto, the room the picture says this is. Outlined, with "auto" beside the name.
    private func roomChip(_ title: String, selected: Bool, guessed: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 15, weight: .semibold))
                if guessed { Text("auto").font(.system(size: 11, weight: .semibold)).opacity(0.8) }
            }
            .foregroundStyle(selected ? Color.black : Color.white)
            .padding(.horizontal, 16)
            .frame(height: 42)
            .background(selected ? Color.white : Color.black.opacity(guessed ? 0.75 : 0.55), in: Capsule())
            .overlay(Capsule().stroke(Color.white, lineWidth: guessed ? 2 : 0))
            .scaleEffect(guessed ? 1.06 : 1)
            .animation(.easeInOut(duration: 0.3), value: guessed)
        }
        .buttonStyle(.plain)
    }

    private var timeText: String {
        let s = Int(recorder.elapsed)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private var analysingView: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Filling in the report").font(Theme.title(26))
            Text(step).foregroundStyle(Theme.muted)
            ProgressView().tint(Theme.ink)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Theme.paper.ignoresSafeArea())
    }

    private var deniedView: some View {
        VStack(spacing: 14) {
            Text("The camera is switched off for this app").font(.headline)
            Text("Turn it on in Settings, then start the inspection again.").foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(SecondaryButton())
            Button("Close") {
                if continuing {
                    done(report)
                } else {
                    store.delete(report.id)
                    done(nil)
                }
            }
            .buttonStyle(PrimaryButton())
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper.ignoresSafeArea())
    }

    @MainActor private func finish() {
        let server = store.analysisServer
        if store.analysisOn { step = "Checking walls, floors and fittings…" }
        analysing = true
        let base = draft
        let filmedAreas = recorder.areaStats()
        let store = self.store
        let done = self.done
        speech.stop()
        let said = speech.notes
        recorder.finishNote("")
        let damaged = recorder.damageMarks
        let dark = recorder.darkRooms()
        let named = recorder.liveSightings()
        let adding = continuing
        let waiting = earlier
        let stepText = $step
        let progress: (String) -> Void = { text in DispatchQueue.main.async { stepText.wrappedValue = text } }
        recorder.stop { frames, seconds in
            Task { @MainActor in
                var started = base
                if adding {
                    // A second go: what was said and filmed before stays, and the new stretch is added.
                    if !said.isEmpty { started.spokenNotes = (started.spokenNotes ?? []) + said }
                } else {
                    started.spokenNotes = said.isEmpty ? nil : said
                }
                started.hasVideo = true
                // How each area was filmed, and how the picture's own guess compared with the area picked.
                started.recordCapture(areas: filmedAreas, picks: frames.filter { $0.chosen == true }.map { (chosen: $0.room, guess: $0.guess) })
                started.addClip(endingAt: seconds)
                started.videoSeconds = max(seconds, base.videoSeconds)
                InspectionStore.recordClips(of: started)
                var read = started
                var note: String?
                if adding {
                    // Rows already filled in are kept; the new footage fills in what is still blank.
                    (read, note) = await InspectionAnalysis.run(report: started, frames: waiting + frames, server: server, keepFilled: true,
                                                                addFindings: true,
                                                                timeLimit: ScanInspection.waitingTimeLimit, progress: progress)
                    // The new stretch's rooms as the reading sorted them, after the rooms filmed before.
                    let from = frames.map(\.time).min() ?? .infinity
                    let sorted = (read.roomSpans ?? []).filter { $0.start >= from - 0.01 }
                    let newSpans = sorted.isEmpty ? ConditionReport.spans(from: frames.map { (time: $0.time, room: $0.room) }) : sorted
                    read.roomSpans = (base.roomSpans ?? []).filter { $0.start < from } + newSpans
                } else {
                    (read, note) = await InspectionAnalysis.run(report: started, frames: frames, server: server,
                                                                timeLimit: ScanInspection.waitingTimeLimit, progress: progress)
                }
                var filled = read
                // What was named while filming fills rows the video's reading left blank, and smoke
                // alarms and meters it named go on the Checks card.
                let fid = filled.id, fphase = filled.phase
                let early = filled.liveFindings(named)
                if !early.isEmpty {
                    let before = filled
                    filled.apply(early, keepFilled: true) { index in
                        guard let still = frames.first(where: { $0.index == index }), let image = StillLevel.still(fid, still) else { return nil }
                        return InspectionStore.addPhoto(image, to: fid, time: still.time, phase: fphase)
                    }
                    filled.markAIFilled(since: before)
                }
                let alarms = recorder.liveSafety(in: filled)
                if !alarms.isEmpty {
                    filled.applySafety(alarms, time: { index in frames.first { $0.index == index }?.time }) { index in
                        guard let still = frames.first(where: { $0.index == index }), let image = StillLevel.still(fid, still) else { return nil }
                        return InspectionStore.addPhoto(image, to: fid, time: still.time, phase: fphase)?.fileName
                    }
                }
                // Damage recorded with Mark goes on its row with the still taken at that moment.
                for damage in damaged {
                    let frame = frames.filter(\.marked).min { abs($0.time - damage.time) < abs($1.time - damage.time) }
                        ?? frames.min { abs($0.time - damage.time) < abs($1.time - damage.time) }
                    var fresh: ReportPhoto?
                    if let frame, abs(frame.time - damage.time) <= 2.5,
                       let image = StillLevel.still(filled.id, frame) {
                        fresh = InspectionStore.addPhoto(image, to: filled.id, time: frame.time, phase: filled.phase)
                    }
                    let count = filled.photoCount
                    var timed = damage
                    if let frame { timed.time = frame.time }
                    // The room the video was in at that moment, as worked out when it was read.
                    let room = frame.flatMap { filled.room(at: $0.time) } ?? frame?.room ?? filled.rooms.first?.name ?? ""
                    filled.applyDamage(timed, room: room, photo: fresh)
                    if let fresh, filled.photoCount == count { try? FileManager.default.removeItem(at: InspectionStore.photoURL(filled.id, fresh.fileName)) }
                }
                // A room that was too dark for most of its footage is marked, so blanks there aren't read as "fine".
                filled.markNotVisible(roomsNamed: dark)
                store.save(filled)
                if let note { UserDefaults.standard.set(note, forKey: "inspectionNote-\(filled.id.uuidString)") }
                done(filled)
            }
        }
    }
}

/// What the live check thinks is damaged, as a small flag at the bottom of the camera: tap it to mark it
/// for the report. No buttons to dismiss: it goes by itself.
private struct DamageFlag: View {
    let what: String
    let mark: () -> Void

    var body: some View {
        Button(action: mark) {
            HStack(spacing: 8) {
                Image(systemName: "flag.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color(red: 0.85, green: 0.25, blue: 0.2))
                Text(what.isEmpty ? "Looks damaged" : what.prefix(1).uppercased() + what.dropFirst())
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text("Tap to mark")
                    .font(.system(size: 13))
                    .foregroundStyle(Color(white: 0.4))
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
            .background(.white, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel((what.isEmpty ? "Looks damaged" : what) + ". Tap to mark it for the report")
    }
}
