import SwiftUI

/// The type bar along the bottom of the editor: type a change in plain English and it happens.
struct CommandBar: View {
    @ObservedObject var model: EditorModel
    @State private var text = ""
    @FocusState private var focused: Bool

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(spacing: 8) {
            if focused && isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(CommandParser.suggestions, id: \.self) { suggestion in
                            Button { text = suggestion } label: {
                                Text(suggestion)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.ink)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .background(Color.white, in: Capsule())
                                    .overlay(Capsule().stroke(Color(white: 0.87)))
                            }
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .transition(.opacity)
            }
            HStack(spacing: 8) {
                TextField("Type a change, e.g. rename Bed 3 to Study", text: $text)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.ink)
                    .focused($focused)
                    .submitLabel(.done)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit(run)
                    .accessibilityLabel("Type a change to the plan")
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
        .animation(.easeInOut(duration: 0.15), value: focused && isEmpty)
    }

    private func run() {
        guard !isEmpty else { return }
        if model.run(text) {
            text = ""
            focused = false
        }
    }
}
