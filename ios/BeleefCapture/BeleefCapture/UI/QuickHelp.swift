import SwiftUI

/// A small "?" beside a short label. Tapping it shows the longer explanation that used to sit under
/// the button, so the screen itself stays to a few words.
struct HelpDot: View {
    var text: String
    /// On the camera (white on dark) rather than on paper.
    var onDark = false
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            Image(systemName: "questionmark.circle")
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(onDark ? Color.white : Theme.muted)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("More about this")
        .accessibilityHint(text)
        .popover(isPresented: $open) {
            Text(text)
                .font(.system(.subheadline))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(idealWidth: 280, maxWidth: 320, alignment: .leading)
                .padding(16)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// "Room removed   Undo": shown for five seconds after a delete that can be taken back.
struct UndoToastBar: View {
    var label: String
    var undo: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Text(label)
                .font(.system(.subheadline, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("Undo", action: undo)
                .font(.system(.subheadline, weight: .bold))
                .buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .frame(minHeight: 48)
        .background(Color.black.opacity(0.92), in: Capsule())
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

extension View {
    /// Puts the undo toast along the bottom while `label` is set. `expire` runs after five seconds.
    func undoToast(_ label: String?, id: UUID?, alignment: Alignment = .bottom,
                   undo: @escaping () -> Void, expire: @escaping () -> Void) -> some View {
        overlay(alignment: alignment) {
            if let label {
                UndoToastBar(label: label, undo: undo)
                    .task(id: id) {
                        try? await Task.sleep(nanoseconds: UInt64(UndoOffer<Int>.life * 1_000_000_000))
                        if !Task.isCancelled { expire() }
                    }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: id)
    }
}

/// A section title with its "?" at the end, in place of a footer paragraph.
struct HelpHeader: View {
    var title: String
    var help: String

    var body: some View {
        HStack(spacing: 2) {
            Text(title)
            Spacer(minLength: 0)
            HelpDot(text: help).textCase(nil)
        }
    }
}
