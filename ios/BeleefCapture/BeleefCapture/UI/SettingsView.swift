import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @State private var accent = Theme.accent

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Agency name", text: $store.agencyName)
                    ColorPicker("Accent colour", selection: $accent, supportsOpacity: false)
                        .onChange(of: accent) { _, c in store.accentHex = UIColor(c).hexString }
                } header: {
                    Text("Your branding")
                } footer: {
                    Text("Printed on new plans. You can change it on any plan before you export.")
                }
                Section("New plans") {
                    Picker("Template", selection: $store.defaultTemplateRaw) {
                        ForEach(PlanTemplate.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                }
                Section("About") {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
                    LabeledContent("Scanning", value: Device.canScan ? "LiDAR available" : "Not available on this device")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { accent = Color(uiColor: UIColor(hex: store.accentHex) ?? .systemTeal) }
        }
    }
}
