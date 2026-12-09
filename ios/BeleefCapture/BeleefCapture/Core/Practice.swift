import Foundation

/// "Practice (2 min)": the whole flow once, on one room, with nothing kept.
///
/// Start → scan one room with the coach (or, on a phone without LiDAR, film one room) → check →
/// Ready → a pretend Send. The plan made on the way is a practice home: it is never written to disk,
/// never sent, never linked to a property record, and thrown away at the end.
public enum PracticeRun {
    /// The first-run offer has been seen (tapped or closed).
    public static let offeredKey = "practiceOffered"
    public static let title = "Practice (2 min)"
    public static let address = "Practice room"

    /// The steps, in order. A phone that can't scan films one room instead, as for an inspection.
    public enum Step: Int, CaseIterable, Sendable {
        case start, capture, check, ready, send

        public func title(canScan: Bool) -> String {
            switch self {
            case .start: return "Start"
            case .capture: return canScan ? "Scan one room" : "Film one room"
            case .check: return "Check"
            case .ready: return "Ready"
            case .send: return "Send"
            }
        }
    }

    /// The steps a practice goes through on this phone. Filming has no separate check.
    public static func steps(canScan: Bool) -> [Step] {
        canScan ? Step.allCases : [.start, .capture, .ready, .send]
    }

    /// The practice home made from the room just scanned. Only ever held in memory.
    public static func project(floors: [Floor]) -> Project {
        var p = Project(addressLine1: address, floors: floors)
        p.practice = true
        return p
    }

    /// May this home be written to disk (and backed up)? Never a practice one.
    public static func mayKeep(_ project: Project) -> Bool { !project.isPractice }

    /// May this home be sent by email or shared? Never a practice one: Send is pretend.
    public static func maySend(_ project: Project) -> Bool { !project.isPractice }

    /// The homes that may be linked to property records: practice homes never are.
    public static func linkable(_ projects: [Project]) -> [Project] { projects.filter(mayKeep) }

    /// Practice homes still in a list (there should never be any): deleted at the end of a practice and at launch.
    public static func leftovers(_ projects: [Project]) -> [UUID] { projects.filter(\.isPractice).map(\.id) }

    /// The words on the pretend Send screen.
    public static let sentLine = "Sent! That was practice, so nothing was sent or kept."
}
