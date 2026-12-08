import SwiftUI

/// What the app picks up from the video, and what the agent should note themselves.
enum InspectionTips {
    static let seenKey = "inspectionTipsSeen"

    static let whatToNote = "The app picks up condition, damage, cleanliness and photos from the video by itself, and writes the comments. Note yourself only what the camera can't show: smells, what the tenant told you, appliances you tested, and keys and remotes."
}

/// Shown once, before the first inspection is filmed, and again from "What to note" while filming.
struct InspectionTipsView: View {
    var startTitle: String
    var start: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Before you film").font(Theme.title(26)).foregroundStyle(Theme.ink)
                tip("figure.walk", "Walk slowly through every room",
                    "Point at the walls, ceiling, floor and fittings. Open cupboards, the oven and wardrobes.")
                tip("square.grid.2x2", "Tap the room you're in",
                    "The room names are along the top. Tap one as you walk in, or leave it on Auto and the app works the rooms out from the video.")
                tip("camera.fill", "Mark anything damaged",
                    "Tap Mark to keep a photo of it. Add a note if the camera can't show what's wrong.")
                tip("plus.magnifyingglass", "Zoom in on small things",
                    "Pinch the picture, or tap 0.5×, 1× or 2×.")
                VStack(alignment: .leading, spacing: 8) {
                    Text("What to note").font(.system(size: 17, weight: .semibold))
                    Text(InspectionTips.whatToNote).font(.system(size: 15))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Theme.ink)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle()
                Button(startTitle) { start() }
                    .buttonStyle(PrimaryButton())
                    .padding(.top, 4)
            }
            .padding(24)
        }
        .background(Theme.paper.ignoresSafeArea())
    }

    private func tip(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.system(size: 18, weight: .semibold)).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 16, weight: .semibold))
                Text(detail).font(.system(size: 14)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(Theme.ink)
    }
}

/// Pinch to zoom in, drag to look around while zoomed, double-tap to go back. For photos and the video.
struct PinchZoom: ViewModifier {
    var maxScale: CGFloat = 5
    /// Double-tap to go back to the whole picture. Off where a tap means something else.
    var doubleTap = true
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    private var zoomed: Bool { scale > 1.01 }

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale)
            .offset(offset)
            .simultaneousGesture(magnify)
            .simultaneousGesture(pan, including: zoomed ? .all : .subviews)
            .simultaneousGesture(TapGesture(count: 2).onEnded { reset() }, including: doubleTap ? .all : .subviews)
            .clipped()
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                scale = min(max(lastScale * value.magnification, 1), maxScale)
            }
            .onEnded { _ in
                lastScale = scale
                if !zoomed { reset() }
            }
    }

    private var pan: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard zoomed else { return }
                offset = CGSize(width: lastOffset.width + value.translation.width, height: lastOffset.height + value.translation.height)
            }
            .onEnded { _ in lastOffset = offset }
    }

    private func reset() {
        withAnimation(.easeOut(duration: 0.2)) {
            scale = 1
            lastScale = 1
            offset = .zero
            lastOffset = .zero
        }
    }
}

extension View {
    func pinchToZoom(max: CGFloat = 5, doubleTap: Bool = true) -> some View { modifier(PinchZoom(maxScale: max, doubleTap: doubleTap)) }

    /// No Writing Tools button on a comment box: it showed as a coloured mark on the room cards.
    @ViewBuilder func plainTextEntry() -> some View {
        if #available(iOS 18.0, *) {
            self.writingToolsBehavior(.disabled)
        } else {
            self
        }
    }
}
