import RoomPlan
import SwiftUI

@main
struct BeleefCaptureApp: App {
    @StateObject private var store = ProjectStore()

    init() {
        // Fonts fetched or uploaded for a brand's plan style are available from the first frame.
        FontLibrary.registerSaved()
    }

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
