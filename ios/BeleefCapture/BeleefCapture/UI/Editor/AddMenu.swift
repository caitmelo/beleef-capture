import SwiftUI

/// Everything that can be added to the plan, listed at the top of the editor's one Edit menu
/// (EditorScreen.editMenu). It used to be a separate floating "+" beside a separate "More" menu; Caitlin,
/// 18 Dec: two menus was too complicated, so it is one menu now, with nothing taken away.
struct AddMenuItems: View {
    @ObservedObject var model: EditorModel
    /// Opens the fixtures and furniture library.
    var openLibrary: () -> Void

    var body: some View {
        drawItems
        placeItems
    }

    @ViewBuilder private var drawItems: some View {
        Group {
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
        Group {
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
