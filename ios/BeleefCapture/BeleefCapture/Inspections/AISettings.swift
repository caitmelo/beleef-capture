import SwiftUI
import UIKit

/// The "AI analysis" rows for a settings form: the API key, the model and live cues.
/// The key is typed or pasted here and goes straight to the Keychain. It is never shown again.
struct AIKeySection: View {
    @EnvironmentObject private var store: InspectionStore
    @State private var entry = ""
    @State private var testing = false
    @State private var result: String?

    var body: some View {
        Section {
            if store.hasAIKey {
                LabeledContent("Claude API key", value: "Saved on this iPhone")
                Button(testing ? "Checking…" : "Test key") { test() }
                    .disabled(testing)
                Button("Remove key", role: .destructive) {
                    store.removeAIKey()
                    result = nil
                }
            } else {
                SecureField("Claude API key", text: $entry)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.password)
                HStack {
                    Button("Paste") {
                        if let text = UIPasteboard.general.string { entry = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                    }
                    .buttonStyle(.borderless)
                    Spacer()
                    Button("Save key") {
                        store.setAIKey(entry)
                        entry = ""
                        result = store.hasAIKey ? nil : "The key couldn't be saved."
                    }
                    .buttonStyle(.borderless)
                    .disabled(entry.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if let result {
                Text(result).font(.footnote).foregroundStyle(result == "Key works" ? Theme.ink : Color.red)
            }
            TextField("Model", text: $store.aiModel, prompt: Text(ClaudeAPI.defaultModel))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Toggle("Live damage cues while filming", isOn: $store.liveCues)
                .disabled(!store.hasAIKey)
        } header: {
            Text("AI analysis")
        } footer: {
            Text("With a key, stills from the inspection video are sent to Anthropic's Claude API to fill in the report. The key is kept in this iPhone's Keychain and is never put in a report or export. Live cues send one still every few seconds while you film, which uses the key more. Get a key at console.anthropic.com.")
        }
    }

    private func test() {
        guard let key = InspectionAI.key else { return }
        testing = true
        result = nil
        let model = InspectionAI.model
        Task {
            let answer = await ClaudeAPI.test(key: key, model: model)
            await MainActor.run {
                result = answer
                testing = false
            }
        }
    }
}
