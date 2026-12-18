import SwiftUI
import UIKit

enum Theme {
    static let paper = Color(red: 0.965, green: 0.957, blue: 0.941)
    static let card = Color.white
    static let ink = Color(red: 0.07, green: 0.07, blue: 0.08)
    static let muted = Color(red: 0.45, green: 0.45, blue: 0.47)
    static let line = Color.black.opacity(0.08)
    /// The app is monochrome. Colour only appears on the plans themselves.
    static let accent = ink

    /// Screen titles (26–34 pt at the standard text size). They grow and shrink with the iPhone's text-size
    /// setting like every other piece of text.
    static func title(_ size: CGFloat = 28) -> Font {
        Font(UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: .systemFont(ofSize: size, weight: .semibold)))
    }

    // Text sizes: the app uses Apple's own text styles only, so every screen has the same few sizes and
    // they follow Settings › Display & Brightness › Text Size (capped at the root, BeleefCaptureApp):
    //   .caption 12 (the smallest, for stamps and small print) · .footnote 13 (hints, notes under a row)
    //   .subheadline 15 (rows, chips, list text) · .callout 16 · .body 17 (buttons, main text)
    //   .title3 20 · .title2 22 (card headings) · Theme.title (screen titles).
    // No hand-set sizes under 30 pt and nothing under caption size (11 pt is too small to read on site);
    // TypeScaleTests keeps it that way. Plan drawings and PDFs keep their own fixed sizes.
}

struct PrimaryButton: ButtonStyle {
    var tint: Color = Theme.ink
    var height: CGFloat = 54
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(tint.opacity(configuration.isPressed ? 0.8 : 1), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct SecondaryButton: ButtonStyle {
    var height: CGFloat = 54
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body, weight: .semibold))
            .foregroundStyle(Theme.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(Color.white.opacity(configuration.isPressed ? 0.7 : 1), in: Capsule())
            .overlay(Capsule().stroke(Theme.line))
    }
}

/// Round dark button that sits over the camera or the plan.
struct FloatingIconButton: View {
    var system: String
    var label: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.55), in: Circle())
        }
        .accessibilityLabel(label)
    }
}

extension View {
    func cardStyle() -> some View {
        self.background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.line))
    }
}

/// Decimal text field for metres that accepts "3.42", "3,42" or "3420" (millimetres).
struct MetresField: View {
    var title: String
    @Binding var value: Double
    /// Opens the keyboard straight away.
    var autofocus = false
    /// Updates `value` on every keystroke, so a button next to the field reads what is typed.
    var live = false
    /// Smaller type and no unit, for two fields side by side.
    var compact = false
    var onCommit: () -> Void = {}
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            TextField(title, text: $text)
                .keyboardType(.decimalPad)
                .font(.system(size: compact ? 17 : 20, weight: .semibold).monospacedDigit())
                .focused($focused)
                .onSubmit(commit)
            if !compact { Text("m").foregroundStyle(Theme.muted) }
        }
        .padding(.horizontal, compact ? 10 : 14)
        .frame(height: compact ? 42 : 48)
        .background(Theme.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear {
            text = String(format: "%.3f", value)
            if autofocus {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    focused = true
                }
            }
        }
        .onChange(of: value) { _, v in if !focused { text = String(format: "%.3f", v) } }
        .onChange(of: text) { _, t in if live, focused, let v = Self.parse(t) { value = v } }
        .onChange(of: focused) { _, f in if !f { commit() } }
    }

    private func commit() {
        if let v = Self.parse(text) {
            value = v
            onCommit()
        }
        text = String(format: "%.3f", value)
    }

    /// Whole numbers of 100 or more are read as millimetres.
    static func parse(_ s: String) -> Double? {
        let cleaned = s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let v = Double(cleaned), v > 0 else { return nil }
        if !cleaned.contains("."), v >= 100 { return v / 1000 }
        return v
    }
}

/// The red box listing rooms the scanner couldn't complete. Each name can be tapped.
struct ApproximateBox: View {
    var rooms: [(id: UUID, floor: Int, name: String)]
    /// "11 rooms found", when it helps to check none is missing.
    var roomCount: Int?
    var tap: (UUID, Int) -> Void

    private static let red = Color(red: 0.84, green: 0.16, blue: 0.13)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ApproximateText.summary(rooms.map(\.name)))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Self.red)
                .fixedSize(horizontal: false, vertical: true)
            FlowLayout(spacing: 8) {
                ForEach(rooms, id: \.id) { room in
                    Button(room.name) { tap(room.id, room.floor) }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Self.red)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Color.white, in: Capsule())
                        .overlay(Capsule().stroke(Self.red.opacity(0.5)))
                }
            }
            if let roomCount {
                Text("\(roomCount) room\(roomCount == 1 ? "" : "s") found. Tap a room to scan just that room or type its size.")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Self.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Self.red.opacity(0.6)))
    }
}
