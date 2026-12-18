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
                .environmentObject(Connectivity.shared)
                .tint(Theme.ink)
                // Text follows the iPhone's text-size setting, up to a size the cards and buttons still fit.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                // The app is drawn light. Without this, the phone's dark mode turns the text white on the light pages.
                .preferredColorScheme(.light)
                // Scans whose video couldn't be looked through for built-in features (no connection) are tried again.
                .task { store.recoverOnLaunch() }
                .task { FeatureSpotter.shared.runWaiting(store: store) }
                // Plans waiting for the AI check are checked as soon as there is signal, with no reminder.
                .task { PlanAICheck.shared.start(store: store) }
                // Shown once if the AI account stops working; the app carries on by hand.
                .overlay(alignment: .top) { AIPausedBanner() }
                // Paused last time: one quiet try this launch.
                .task { await AIStatus.shared.checkOnLaunch() }
        }
    }
}

enum Device {
    /// RoomPlan needs LiDAR (iPhone 12 Pro or later, or an iPad Pro).
    static var canScan: Bool { RoomCaptureSession.isSupported }
}
