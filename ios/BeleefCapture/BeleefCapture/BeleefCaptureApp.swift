import RoomPlan
import SwiftUI

@main
struct BeleefCaptureApp: App {
    @StateObject private var store = ProjectStore()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(store)
                .tint(Theme.ink)
        }
    }
}

enum Device {
    /// RoomPlan needs LiDAR (iPhone 12 Pro or later, or an iPad Pro).
    static var canScan: Bool { RoomCaptureSession.isSupported }
}
