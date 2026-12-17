import SwiftUI

/// The black "+" floating over the bottom right of the plan: everything that can be added.
/// The same things stay under More › Advanced editing.
struct AddMenuButton: View {
    @ObservedObject var model: EditorModel
    /// Opens the fixtures and furniture library.
    var openLibrary: () -> Void
    /// The button's width and height.
    static let size: CGFloat = 56

    var body: some View {
        Menu {
            drawItems
            placeItems
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: Self.size, height: Self.size)
                .background(Theme.ink, in: Circle())
                .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
        }
        .accessibilityLabel("Add to the plan")
    }

    @ViewBuilder private var drawItems: some View {
        Section {
            Button("Room", systemImage: "rectangle.dashed") {
                model.sectionName = "Room"
                start(.section)
            }
            Button("Wall", systemImage: "line.diagonal") { start(.wall) }
            Button("Door", systemImage: "door.left.hand.open") { start(.door) }
            Button("Window", systemImage: "window.vertical.closed") { start(.window) }
            Button("Opening", systemImage: "rectangle.portrait") { start(.opening) }
        }
    }

    @ViewBuilder private var placeItems: some View {
        Section {
            Menu {
                Button("Robe") { place("robe.builtin") }
                Button("Pantry") { place("pantry.builtin") }
                Button("Linen") { place("linen.builtin") }
                Button("Cupboard") { place("cabinet.fill") }
            } label: {
                Label("Built-in", systemImage: "archivebox")
            }
            Button("Fixtures and furniture", systemImage: "sofa") {
                model.closePanel()
                model.tool = .select
                model.addPoint = model.planCentre
                model.popoverAnchor = .zero
                openLibrary()
            }
            Button("Stairs", systemImage: "stairs") { place("stairs") }
            Button("Text", systemImage: "textformat") {
                let at = model.planCentre
                model.closePanel()
                model.tool = .select
                model.add(.text, at: at, anchor: .zero)
            }
            Button("Measure", systemImage: "ruler") { start(.measure) }
        }
    }

    private func start(_ tool: EditorTool) {
        model.closePanel()
        model.help = nil
        model.tool = tool
    }

    /// Puts it in the middle of the plan, selected, ready to drag into place.
    private func place(_ symbol: String) {
        let at = model.planCentre
        model.closePanel()
        model.tool = .select
        model.add(.fixture(symbol), at: at, anchor: .zero)
    }
}
