import AVFoundation
import Combine
import Foundation
import Speech

/// Listens while the agent films and writes down what they say, on the phone. Each sentence is kept
/// with the moment it started and the room being filmed. If the microphone or speech recognition
/// isn't allowed, or anything fails, it simply stays off.
final class SpokenNoteTaker: ObservableObject {
    // Changed on the main thread only.
    @Published var listening = false
    @Published var heard = ""
    private(set) var notes: [SpokenNote] = []

    /// Where the recording is up to and which room it is in, asked when a sentence starts.
    var now: () -> (time: Double, room: String) = { (0, "") }

    /// Hands microphone audio to the current request from the audio thread.
    private final class Feed {
        private let lock = NSLock()
        private var request: SFSpeechAudioBufferRecognitionRequest?

        func set(_ new: SFSpeechAudioBufferRecognitionRequest?) {
            lock.lock()
            request = new
            lock.unlock()
        }

        func append(_ buffer: AVAudioPCMBuffer) {
            lock.lock()
            request?.append(buffer)
            lock.unlock()
        }

        /// Tells the recogniser the sentence is over, so it sends its final answer.
        func end() {
            lock.lock()
            request?.endAudio()
            request = nil
            lock.unlock()
        }
    }

    private let feed = Feed()
    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var timer: Timer?
    private var current = ""
    private var startedAt = 0.0
    private var startedRoom = ""
    private var lastChange = Date()
    private var turnBegan = Date()
    private var turn = 0
    private var quickFails = 0
    private var tapInstalled = false

    func toggle() {
        if listening { stop() } else { start() }
    }

    /// Asks for permission the first time, then starts listening. Does nothing if refused.
    func start() {
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            guard status == .authorized else { return }
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                guard granted else { return }
                DispatchQueue.main.async { self?.begin() }
            }
        }
    }

    private func begin() {
        guard !listening else { return }
        let found = SFSpeechRecognizer(locale: Locale(identifier: "en-AU")) ?? SFSpeechRecognizer()
        guard let found, found.isAvailable else { return }
        recognizer = found
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { return }
            let feed = self.feed
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                feed.append(buffer)
            }
            tapInstalled = true
            engine.prepare()
            try engine.start()
        } catch {
            tearDown()
            return
        }
        Self.listeners.insert(ObjectIdentifier(self))
        listening = true
        quickFails = 0
        listen()
        let clock = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.checkPause() }
        RunLoop.main.add(clock, forMode: .common)
        timer = clock
    }

    /// Starts on the next sentence.
    private func listen() {
        guard let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // Keep the audio on the phone wherever the phone can do it.
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        current = ""
        turn += 1
        turnBegan = Date()
        let mine = turn
        feed.set(request)
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let done = (result?.isFinal ?? false) || error != nil
            DispatchQueue.main.async { self?.took(text, done: done, turn: mine) }
        }
    }

    private func took(_ text: String?, done: Bool, turn mine: Int) {
        guard listening, mine == turn else { return }
        if let text, !text.isEmpty, text != current {
            if current.isEmpty {
                let moment = now()
                startedAt = moment.time
                startedRoom = moment.room
            }
            current = text
            heard = text
            lastChange = Date()
            quickFails = 0
        }
        guard done else { return }
        if current.isEmpty, Date().timeIntervalSince(turnBegan) < 1 { quickFails += 1 }
        commit()
        task = nil
        if quickFails >= 3 {
            // Recognition keeps failing straight away: give up quietly.
            stop()
        } else {
            listen()
        }
    }

    /// A pause of a couple of seconds ends the sentence.
    private func checkPause() {
        guard listening, !current.isEmpty, Date().timeIntervalSince(lastChange) > 2.5 else { return }
        lastChange = Date()
        feed.end()
    }

    private func commit() {
        let text = current.trimmingCharacters(in: .whitespacesAndNewlines)
        current = ""
        heard = ""
        guard !text.isEmpty else { return }
        notes.append(SpokenNote(room: startedRoom, time: startedAt, text: text.prefix(1).uppercased() + text.dropFirst()))
    }

    /// Stops listening and keeps whatever was being said.
    func stop() {
        guard listening else { return }
        listening = false
        commit()
        turn += 1
        tearDown()
    }

    private func tearDown() {
        timer?.invalidate()
        timer = nil
        feed.end()
        task?.cancel()
        task = nil
        if engine.isRunning { engine.stop() }
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        Self.listeners.remove(ObjectIdentifier(self))
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        // The record-only category is put back to the ordinary one: left as it was, the spoken coach
        // (and any other sound) stayed silent for the rest of the app's life.
        if session.category == .record, Self.listeners.isEmpty { try? session.setCategory(.ambient) }
    }

    /// Note takers listening now (main thread only), so the coach knows the microphone is in use.
    private static var listeners = Set<ObjectIdentifier>()
    static var anyListening: Bool { !listeners.isEmpty }
}
