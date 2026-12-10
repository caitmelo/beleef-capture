import Foundation

/// The inspection report chosen before a scan, while it is being made and until it has been opened.
/// The home list starts it; whichever screen the user is on when the floor plan is finished opens it.
final class ReportHandoff: ObservableObject {
    static let shared = ReportHandoff()

    struct Ref: Identifiable, Hashable {
        var id: UUID
        var homeID: UUID
    }

    /// The home the report is for.
    @Published var homeID: UUID?
    @Published var preparing = false
    /// Set once the report exists.
    @Published var ready: Ref?
    /// How far the report is, 0...1. Never goes backwards while one report is being made.
    @Published var fraction: Double = 0
    /// What is being done now, in a few words: "Reading 11 areas at once: 3 done (45%)…".
    @Published var step: String = ""
    /// When making the report started, for the time left.
    @Published var started: Date?

    /// Starts the progress for a new report.
    func begin() {
        fraction = 0
        step = "Getting ready…"
        started = Date()
    }

    /// Moves the progress on. A lower fraction than the last one keeps the last one (and its words);
    /// a negative value changes only the words.
    func advance(_ value: Double, step text: String) {
        if value < 0 {
            if !text.isEmpty { step = text }
            return
        }
        let clamped = min(1, value)
        guard clamped >= fraction else { return }
        fraction = clamped
        if !text.isEmpty { step = text }
    }

    /// "about 3 min left", once enough is done to say; nil before that.
    func timeLeft(now: Date = Date()) -> String? {
        guard let started, fraction >= 0.05, fraction < 1 else { return nil }
        let elapsed = now.timeIntervalSince(started)
        let left = elapsed / fraction * (1 - fraction)
        return ReportHandoff.timeLeftText(seconds: left)
    }

    static func timeLeftText(seconds: Double) -> String {
        if seconds < 60 { return "less than a minute left" }
        let minutes = Int((seconds / 60).rounded())
        return "about \(max(1, minutes)) min left"
    }

    /// The analysis's own words mapped onto the ring: frames 0–15%, sorting 15–25%, rooms 25–95%,
    /// finishing 95–100% (see `ProgressWords`, tested with the plan tests).
    static func fraction(for message: String) -> Double? { ProgressWords.fraction(for: message) }

    /// "Read 3 of 12 batches across 6 rooms…" or "Read 3 of 11 areas…" → (3, 12).
    static func batchCount(in message: String) -> (Int, Int)? { ProgressWords.readCount(in: message) }

    /// "room 2 of 6" → (2, 6).
    static func roomCount(in message: String) -> (Int, Int)? { ProgressWords.roomCount(in: message) }

    func clear() {
        homeID = nil
        preparing = false
        ready = nil
        fraction = 0
        step = ""
        started = nil
    }
}
