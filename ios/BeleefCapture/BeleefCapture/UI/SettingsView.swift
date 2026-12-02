import PhotosUI
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: ProjectStore
    @EnvironmentObject private var inspections: InspectionStore
    @Environment(\.dismiss) private var dismiss
    @State private var brandActions = BrandActions()
    @AppStorage("tenantMode") private var tenantMode = false

    var body: some View {
        NavigationStack {
            Form {
                BrandsSection(actions: $brandActions)

                AIKeySection()

                Section {
                    Toggle("Tenant mode", isOn: $tenantMode).tint(Theme.ink)
                } footer: {
                    Text("For a tenant doing their own inspection. The app shows only the inspection: filming with a guide, the report, signing and sharing.")
                }

                Section {
                    NavigationLink("Help") { HelpScreen() }
                } footer: {
                    Text("How to scan, and answers to common questions.")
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
            .brandActions($brandActions, store: store)
        }
    }
}
