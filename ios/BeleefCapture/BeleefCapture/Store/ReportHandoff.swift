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

    func clear() {
        homeID = nil
        preparing = false
        ready = nil
    }
}
