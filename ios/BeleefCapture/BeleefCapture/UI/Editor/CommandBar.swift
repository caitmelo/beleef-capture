import SwiftUI

/// The type bar along the bottom of the editor: type a change in plain English and it happens.
/// The text and focus are owned by the editor, so the suggestions and the internal size line can sit
/// in the same stack as the bar without ever overlapping it.
struct CommandBar: View {
    @ObservedObject var model: EditorModel
    @Binding var text: String
    var focused: FocusState<Bool>.Binding

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        HStack(spacing: 8) {
            TextField(model.area != nil ? "What goes here?" : "Tap anything to edit, or type a change", text: $text)
                .font(.system(size: 15))
                .foregroundStyle(Theme.ink)
                .focused(focused)
                .submitLabel(.done)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit(run)
                .accessibilityLabel("Type a change to the plan")
            // Everything that can be added: wall, divider, section, door, window, label, fixture.
            Button {
                focused.wrappedValue = false
                model.toggleTools()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 38, height: 38)
                    .background(Color(white: 0.93), in: Circle())
            }
            .accessibilityLabel("Add to the plan")
            Button(action: run) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(isEmpty ? Color(white: 0.74) : Theme.ink, in: Circle())
            }
            .disabled(isEmpty)
            .accessibilityLabel("Do it")
        }
        .padding(.leading, 18)
        .padding(.trailing, 6)
        .frame(height: 52)
        .background(Color.white, in: Capsule())
        .overlay(Capsule().stroke(Color(white: 0.84)))
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
    }

    private func run() {
        guard !isEmpty else { return }
        if model.run(text) {
            text = ""
            focused.wrappedValue = false
        }
    }
}

/// What the type bar shows when it isn't sure: a question, and answers to tap.
struct HelpCard: View {
    @ObservedObject var model: EditorModel
    var help: CommandHelp

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Text(help.text)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { model.help = nil } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 24, height: 24)
                        .background(Color(white: 0.93), in: Circle())
                }
                .accessibilityLabel("Close")
            }
            FlowLayout(spacing: 6) {
                ForEach(help.options) { option in
                    Button { model.run(option.command) } label: {
                        Text(option.label)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                            .padding(.horizontal, 11)
                            .frame(height: 30)
                            .background(Color.white, in: Capsule())
                            .overlay(Capsule().stroke(Theme.ink))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color(white: 0.88)))
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
    }
}

/// Example commands, shown while the type bar is focused and empty. They wrap onto new lines
/// rather than scrolling sideways, so nothing hides behind the screen edge.
struct SuggestionChips: View {
    @Binding var text: String

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(CommandParser.suggestions, id: \.self) { suggestion in
                Button { text = suggestion } label: {
                    Text(suggestion)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .padding(.horizontal, 11)
                        .frame(height: 30)
                        .background(Color.white, in: Capsule())
                        .overlay(Capsule().stroke(Color(white: 0.87)))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Lays children out left to right, starting a new line when the next one won't fit.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews, width: width)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        let used = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? used, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var items: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            let needed = row.items.isEmpty ? size.width : row.width + spacing + size.width
            if !row.items.isEmpty && needed > width {
                rows.append(row)
                row = Row()
            }
            row.width = row.items.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.items.append(i)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}
