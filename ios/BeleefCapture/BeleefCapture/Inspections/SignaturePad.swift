import PencilKit
import SwiftUI

/// Sign with a finger or Apple Pencil. Calls `done` with the signature, or nil to clear it.
@MainActor
struct SignatureSheet: View {
    var title: String
    var done: (UIImage?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var canvas = PKCanvasView()

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Text("Sign inside the box").font(.footnote).foregroundStyle(Theme.muted)
                SignatureCanvas(canvas: canvas)
                    .frame(height: 220)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line))
                HStack(spacing: 10) {
                    Button("Clear") { canvas.drawing = PKDrawing() }.buttonStyle(SecondaryButton())
                    Button("Save") {
                        let drawing = canvas.drawing
                        if drawing.strokes.isEmpty {
                            done(nil)
                        } else {
                            let bounds = drawing.bounds.insetBy(dx: -12, dy: -12)
                            done(drawing.image(from: bounds, scale: 3))
                        }
                        dismiss()
                    }
                    .buttonStyle(PrimaryButton())
                }
                Spacer()
            }
            .padding(20)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct SignatureCanvas: UIViewRepresentable {
    let canvas: PKCanvasView

    func makeUIView(context: Context) -> PKCanvasView {
        canvas.drawingPolicy = .anyInput
        canvas.tool = PKInkingTool(.pen, color: .black, width: 3)
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.overrideUserInterfaceStyle = .light
        return canvas
    }

    func updateUIView(_ view: PKCanvasView, context: Context) {}
}
