import SwiftUI

/// RoomPlan needs a LiDAR device (iPhone 12 Pro or later, or an iPad Pro).
/// A photo-only capture cannot hold the 90% accuracy bar, so non-LiDAR devices stop here.
struct FallbackView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Beleef")
                .font(.custom("Times New Roman", size: 36))
            Text("This iPhone can't scan a floor plan.")
                .font(.title2)
            Text("RoomPlan uses the LiDAR scanner. Photo-only capture isn't accurate enough to publish, and this app won't ask you to draw the plan by hand.")
                .foregroundStyle(.secondary)
            Text("Scan on an iPhone 12 Pro or newer, or an iPad Pro with LiDAR, then open the plan on your Mac.")
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white)
    }
}
