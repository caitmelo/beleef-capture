import SwiftUI

/// The "AI analysis" rows for a settings form. There is no key to enter: it is built into the app.
struct AIKeySection: View {
    @EnvironmentObject private var store: InspectionStore

    var body: some View {
        Section {
            LabeledContent("Fill reports in from the video", value: store.analysisOn ? "On" : "Not available")
            Toggle("Live damage cues while filming", isOn: $store.liveCues)
                .disabled(!store.hasAIKey)
            NeedsInternetNote(queued: "A report filmed offline is filled in when you're back online. Live cues only work with a connection.")
        } header: {
            Text("AI analysis")
        } footer: {
            Text(store.analysisOn
                 ? "Stills from the inspection video are sent to Anthropic's Claude to fill in the report. Live cues name what is in view and point out damage while you film, sending one still every few seconds; they pause while the phone is hot."
                 : "This version of the app can't fill reports in automatically. You can still fill them in by hand.")
        }
    }
}
