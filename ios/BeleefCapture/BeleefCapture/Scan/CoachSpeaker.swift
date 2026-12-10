import AVFoundation
import SwiftUI

/// The coach, out loud: the short line on the screen, said quietly in an Australian voice if the
/// phone has one, with other audio ducked while it speaks. The rules for when it may speak are in
/// `CoachVoiceScheduler` (Core), so they are tested without a phone.
@MainActor
final class CoachSpeaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = CoachSpeaker()
    static let onKey = "coachVoiceOn"

    /// Set once this version has turned the coach on for everyone: a phone where it had been left off by
    /// an older build starts with it on again. The speaker button still turns it off, and that is remembered.
    static let turnedOnKey = "coachVoiceOnSince202612"

    /// The speaker button on the scan and filming screens. On unless turned off; remembered.
    @Published var on = CoachSpeaker.startsOn() {
        didSet {
            UserDefaults.standard.set(on, forKey: Self.onKey)
            if !on { stop() }
        }
    }

    /// On for new installs, and on again once after this update; after that, whatever the user chose.
    static func startsOn() -> Bool {
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: turnedOnKey) {
            defaults.set(true, forKey: turnedOnKey)
            defaults.set(true, forKey: onKey)
            return true
        }
        return defaults.object(forKey: onKey) as? Bool ?? true
    }

    private let synth = AVSpeechSynthesizer()
    private var scheduler = CoachVoiceScheduler()
    private var clock: Timer?
    private var sessionActive = false

    override init() {
        super.init()
        synth.delegate = self
    }

    /// A line is on the screen now. Said now, a little later, or not at all (see the scheduler).
    func offer(_ screenLine: String?) {
        guard on, let screenLine, let line = CoachVoiceLines.spoken(for: screenLine) else { return }
        if let now = scheduler.offer(line, now: Date()) { say(now) }
        startClock()
    }

    /// Something to say that isn't a screen line (a floor finished, a question card).
    func offerSpoken(_ line: String) {
        guard on else { return }
        if let now = scheduler.offer(line, now: Date()) { say(now) }
        startClock()
    }

    /// The user is talking (a spoken note, naming something). The coach stops at once and waits.
    func userSpeaking(_ speaking: Bool) {
        if speaking {
            scheduler.userStarted()
            if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        } else {
            scheduler.userStopped(now: Date())
        }
    }

    /// Leaving the scan or filming screen.
    func stop() {
        clock?.invalidate()
        clock = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        scheduler = CoachVoiceScheduler()
        release()
    }

    private func startClock() {
        guard clock == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    private func tick() {
        guard on else { return }
        if let line = scheduler.tick(now: Date()) { say(line) }
    }

    private func say(_ line: String) {
        guard !scheduler.userSpeaking, !synth.isSpeaking else { return }
        let session = AVAudioSession.sharedInstance()
        // Spoken notes use the microphone with their own category; the coach never takes it from them while
        // they listen. (They put the category back when they stop, so the coach is never silenced for good.)
        guard session.category != .record || !SpokenNoteTaker.anyListening else { return }
        do {
            try session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .mixWithOthers])
            try session.setActive(true)
            sessionActive = true
        } catch {
            return
        }
        let utterance = AVSpeechUtterance(string: line)
        utterance.voice = Self.voice
        utterance.volume = 0.6
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synth.speak(utterance)
    }

    private static let voice: AVSpeechSynthesisVoice? = {
        AVSpeechSynthesisVoice(language: "en-AU") ?? AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
    }()

    /// Other audio comes back to full volume once the line has been said.
    private func release() {
        guard sessionActive, !synth.isSpeaking else { return }
        sessionActive = false
        let session = AVAudioSession.sharedInstance()
        guard session.category == .playback else { return }
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.release() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.release() }
    }
}

/// The speaker button: the coach talks, or stays quiet. Remembered.
struct CoachVoiceButton: View {
    @ObservedObject private var speaker = CoachSpeaker.shared

    var body: some View {
        FloatingIconButton(system: speaker.on ? "speaker.wave.2.fill" : "speaker.slash.fill",
                           label: speaker.on ? "Coach voice on" : "Coach voice off") {
            speaker.on.toggle()
        }
    }
}

/// Hooks a screen up to the spoken coach: says the screen's main line as it changes, keeps quiet
/// while the user is talking, and stops when the screen goes.
struct CoachVoiceHook: ViewModifier {
    var line: String?
    var talking: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: line) { _, now in CoachSpeaker.shared.offer(now) }
            .onChange(of: talking) { _, now in CoachSpeaker.shared.userSpeaking(now) }
            .onAppear {
                CoachSpeaker.shared.userSpeaking(talking)
                CoachSpeaker.shared.offer(line)
            }
            .onDisappear { CoachSpeaker.shared.stop() }
    }
}

extension View {
    func coachVoice(_ line: String?, talking: Bool) -> some View {
        modifier(CoachVoiceHook(line: line, talking: talking))
    }
}
